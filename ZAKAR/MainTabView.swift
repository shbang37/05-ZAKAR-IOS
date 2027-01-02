import SwiftUI

struct MainTabView: View {
    @EnvironmentObject private var auth: AuthService
    @EnvironmentObject private var photoManager: PhotoManager
    @StateObject private var members = MemberApprovalService()
    @StateObject private var archive = ChurchArchive(client: ChurchDriveClient(token: ChurchArchiveView.tokenForCurrentUser()))
    @State private var selectedTab = 0
    @State private var showOnboarding = false
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // 탭바: 카드 면 + 위쪽 옅은 선, 선택 골드 · 나머지 보조 글자 색 (다크 규칙)
        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = UIColor(AppTheme.card)
        appearance.shadowColor = UIColor(AppTheme.hairline)
        let normal = UIColor(AppTheme.textSecondary)
        for layout in [appearance.stackedLayoutAppearance, appearance.inlineLayoutAppearance, appearance.compactInlineLayoutAppearance] {
            layout.normal.badgeBackgroundColor = UIColor(AppTheme.accent)
            layout.normal.badgeTextAttributes = [.foregroundColor: UIColor(AppTheme.onAccent)]
            layout.normal.iconColor = normal
            layout.normal.titleTextAttributes = [.foregroundColor: normal]
        }
        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
    }

    var body: some View {
        ZStack {
            TabView(selection: $selectedTab) {
                HomeView()
                    .tabItem {
                        Image(systemName: "house.fill")
                        Text("홈")
                    }
                    .tag(0)

                AlbumsView()
                    .tabItem {
                        Image(systemName: "folder")
                        Text("앨범")
                    }
                    .tag(1)

                ChurchArchiveView(archive: archive)
                    .tabItem {
                        Image(systemName: "externaldrive.connected.to.line.below")
                        Text("아카이브")
                    }
                    .badge(archive.isUploading ? archive.remainingCount : 0)  // 다른 탭에서도 남은 개수가 보인다
                    .tag(2)

                // 내 정보 / 로그아웃 탭
                ProfileView(members: members, archive: archive)
                    .tabItem {
                        Image(systemName: "person.crop.circle")
                        Text("내 정보")
                    }
                    .badge(members.pending.count)  // 관리자에게만 목록이 채워진다
                    .tag(3)
            }
            .tint(AppTheme.accent)
            .preferredColorScheme(.dark)
            
            // 온보딩 화면이 표시될 때까지 로딩 인디케이터 표시
            if showOnboarding {
                AppTheme.background
                    .ignoresSafeArea()
                    .overlay(
                        ProgressView()
                            .tint(AppTheme.textSecondary)
                            .scaleEffect(1.2)
                    )
            }
        }
        .modifier(UploadKeeper(archive: archive))
        .toastHost(bottom: 64)
        .task {
            // task는 비동기로 실행되므로 UI 블로킹 방지
            showOnboarding = !LocalDB.shared.isOnboardingCompleted()
            
            // 온보딩이 완료된 경우에만 사진 로드
            if !showOnboarding {
                print("🟢 ZAKAR Log: Onboarding completed - loading photos")
                await loadPhotosAsync()
            }
        }
        // 관리자로 로그인한 동안만 가입 신청을 실시간으로 받는다
        .task(id: auth.currentUser?.isApprovedAdmin) {
            if auth.currentUser?.isApprovedAdmin == true { members.start() } else { members.stop() }
        }
        // 앱을 백그라운드에 둔 사이 찍거나 지운 사진을 반영 (돌아올 때 전체 장수가 달라졌으면 다시 읽음)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, !showOnboarding { photoManager.refreshIfLibraryChanged() }
        }
        .fullScreenCover(isPresented: $showOnboarding) {
            OnboardingView {
                LocalDB.shared.setOnboardingCompleted(true)
                showOnboarding = false
                
                // 온보딩 완료 후 사진 로드
                print("🟢 ZAKAR Log: Onboarding finished - loading photos")
                Task {
                    await loadPhotosAsync()
                }
            }
        }
    }
    
    // 비동기 사진 로딩 함수
    private func loadPhotosAsync() async {
        photoManager.fetchPhotos()
        try? await Task.sleep(nanoseconds: 1_000_000_000)  // 1초 대기
        photoManager.analyzeSimilaritiesIfNeeded()
    }
}

#Preview {
    MainTabView()
        .environmentObject(AuthService())
        .environmentObject(PhotoManager())
}
