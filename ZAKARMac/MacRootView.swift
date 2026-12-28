import SwiftUI
import Photos
import AppKit

// ============================================================
// MacRootView — 앱 셸 (NavigationSplitView)
// 사이드바(236pt) + detail. 시작 시 사진 권한 확보 후 라이브러리·앨범·
// 휴지통 로드 및 유사 분석을 트리거한다.
// ============================================================

struct MacRootView: View {
    @EnvironmentObject var photoManager: PhotoManager
    @EnvironmentObject var appState: MacAppState
    @EnvironmentObject private var auth: MacAuthService
    @StateObject private var flyController = FlyToTrashController()
    @State private var authStatus: PHAuthorizationStatus =
        PHPhotoLibrary.authorizationStatus(for: .readWrite)

    var body: some View {
        ZStack {
            NavigationSplitView {
                SidebarView(selection: $appState.selection)
                    .navigationSplitViewColumnWidth(min: 216, ideal: 236, max: 300)
            } detail: {
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(AppTheme.background.ignoresSafeArea())
            }
            .navigationTitle("ZAKAR")
            .background(albumShortcuts)   // ⌘1~9 앨범 네비게이션 (숨김 버튼)

            // 흡입 애니메이션 전용 최상위 레이어 (SplitView 간 단일 좌표계)
            FlyToTrashLayer(controller: flyController)

            // Space 확대 — 사이드바까지 덮는 창 전체 미리보기 (detail .overlay는 detail에 갇힌다)
            if appState.quickLook != nil {
                QuickLookOverlay(
                    assets: appState.quickLook?.assets ?? [],
                    index: Binding(get: { appState.quickLook?.index ?? 0 },
                                   set: { appState.quickLook?.index = $0 }),
                    onClose: { appState.quickLook = nil }
                )
                .transition(.opacity)
                .zIndex(10)
            }
        }
        .coordinateSpace(name: "root")
        .environmentObject(flyController)
        .task { await ensureAccessAndLoad() }
        // 사진 앱 등에서 사진을 추가·삭제하고 돌아오면 반영 (전체 장수가 달라졌을 때만 다시 읽음)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            photoManager.refreshIfLibraryChanged()
        }
        .sheet(isPresented: $appState.showNewAlbum) {
            NewAlbumSheet().environmentObject(photoManager)
        }
        .sheet(item: $appState.archiveRequest) { request in
            ArchiveUploadSheet(request: request).environmentObject(auth.archive).environmentObject(appState)
        }
        .confirmationDialog("로그아웃할까요?", isPresented: $appState.confirmSignOut) {
            Button("로그아웃", role: .destructive) { auth.signOut() }
            Button("취소", role: .cancel) {}
        } message: {
            Text(auth.archive.isUploading ? "지금 올리는 파일까지만 올라가고 나머지는 멈춥니다." : "다시 쓰려면 로그인해야 합니다.")
        }
        .overlay(alignment: .bottom) {
            if let toast = appState.toast {
                Text(toast)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(AppTheme.textPrimary)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(AppTheme.elevated))
                    .overlay(Capsule().stroke(AppTheme.accent.opacity(0.5), lineWidth: 1))
                    .padding(.bottom, 110)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: appState.toast)
    }

    /// ⌘1~9로 앞쪽 9개 앨범으로 이동 (사이드바 ⌘n 힌트와 일치)
    private var albumShortcuts: some View {
        ForEach(Array(photoManager.albums.prefix(9).enumerated()), id: \.element.id) { index, album in
            Button("") { appState.selection = .album(id: album.id) }
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                .hidden()
        }
    }

    @ViewBuilder
    private var detail: some View {
        if appState.selection == .archive {
            MacArchiveView()   // 파일 올리기와 보기는 사진 접근 권한이 없어도 된다
        } else if authStatus == .denied || authStatus == .restricted {
            MacPlaceholderView(systemImage: "lock.shield",
                               title: "사진 접근이 필요합니다",
                               subtitle: "시스템 설정 → 개인정보 보호 및 보안 → 사진에서 ZAKAR Mac을 허용해 주세요.")
        } else {
            switch appState.selection ?? .allPhotos {
            case .allPhotos, .review:
                if appState.isReviewing {
                    ReviewView(session: appState.reviewSession)
                } else {
                    AllPhotosGridView()
                }
            case .similarGroups:
                GroupCompareView(session: appState.groupSession)
            case .favorites:
                FavoritesView()
            case .album(let id):
                if let album = photoManager.albums.first(where: { $0.id == id }) {
                    AlbumDetailView(album: album)
                } else {
                    MacPlaceholderView(systemImage: "folder",
                                       title: "앨범을 찾을 수 없습니다",
                                       subtitle: "사진 앱에서 삭제되었을 수 있습니다.")
                }
            case .trash:
                TrashView()
            case .archive:
                MacArchiveView()
            }
        }
    }

    private func ensureAccessAndLoad() async {
        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined {
            status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        authStatus = status
        print("[ZAKAR Mac] 사진 권한: \(status.rawValue)")
        guard status == .authorized || status == .limited else { return }

        photoManager.fetchPhotos()
        photoManager.fetchUserAlbumsForMac()   // 빈 앨범도 ⌘1~9 대상이 되도록 Mac 전용 로더 사용
        photoManager.loadTrash()
        appState.refreshFavoriteIDs()
        photoManager.analyzeSimilaritiesIfNeeded()
    }
}
