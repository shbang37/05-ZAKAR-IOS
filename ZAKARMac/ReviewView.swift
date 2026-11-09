import SwiftUI
import Photos
import AppKit

// ============================================================
// ReviewView — 리뷰 (키보드 대량 선별). "모든 사진" 안의 한 장씩 보기.
// 대형 프리뷰(2단계 로드+프리페치) + 필름스트립 + 첫 실행 단축키 안내.
// 키: ↑·⌫ 휴지통 · ↓ 휴지통에서 살리기 · F 즐겨찾기 · ⌘1~9 앨범 · ←→ 이동 · Space 확대 · Esc 모든 사진으로.
// 위 = 버림, 아래 = 살림 — 방향키만으로 정리할 수 있게 (유사 그룹도 같은 뜻).
// 들어가기: 격자 더블클릭·⏎·리뷰 시작 버튼 (MacAppState.startReview)
// ============================================================

struct ReviewView: View {
    @EnvironmentObject var photoManager: PhotoManager
    @EnvironmentObject var appState: MacAppState
    @EnvironmentObject var flyController: FlyToTrashController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 포커스와 무관하게 동작하도록 앱 소유 UndoManager 사용 (MacAppState 주석 참고)
    private var undoManager: UndoManager { appState.undo }
    /// 앱(MacAppState)이 소유 — 격자로 나갔다 와도 ⌘Z가 대상을 잃지 않는다
    @ObservedObject var session: ReviewSession

    @FocusState private var focused: Bool
    /// 지금 미리 받아 두는 사진들 — 다음에 바뀔 때 범위를 벗어난 것은 캐시에서 내린다
    @State private var prefetched: [PHAsset] = []
    /// 날짜·크기·용량 한 줄 — 용량 조회(PHAssetResource)가 무거워 사진이 바뀔 때 한 번만 계산
    @State private var metadataText = ""
    @AppStorage("reviewGuideShown") private var guideShown = false
    @State private var showGuide = false

    var body: some View {
        Group {
            if photoManager.allPhotos.isEmpty {
                MacPlaceholderView(systemImage: "eye",
                                   title: photoManager.isLoadingList ? "사진 불러오는 중…" : "사진이 없습니다",
                                   subtitle: "리뷰할 사진이 없습니다.")
            } else {
                content
            }
        }
        .onAppear {
            session.configure(photoManager, flyController)
            session.onLibraryChanged = {
                photoManager.fetchUserAlbumsForMac()   // 사이드바 앨범 장수
                appState.bumpLibrary()                 // 앨범·즐겨찾기 화면 다시 읽기
            }
            session.jump(to: appState.reviewIndex)   // 더블클릭한 사진부터
            if !guideShown { showGuide = true }
        }
        .onChange(of: session.currentIndex) { _, i in appState.reviewIndex = i }   // 나갈 때 격자가 이 사진을 보여 준다
    }

    private var content: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(AppTheme.hairline)
            preview
            FilmstripView(session: session)
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onAppear { focused = true }
        .macKeys(for: .review, handleKey)   // keyCode 기반 — 한글 입력기·포커스 무관
        .overlay {
            if showGuide {
                KeyGuideOverlay(onClose: { showGuide = false; guideShown = true; focused = true })
            }
        }
    }

    private var header: some View {
        HStack {
            Button { appState.endReview() } label: {
                Label("모든 사진", systemImage: "chevron.left")
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Capsule().fill(AppTheme.elevated))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .foregroundStyle(AppTheme.accent)
            .help("모든 사진으로 돌아가기 (Esc)")
            .padding(.trailing, 6)

            Text("리뷰")
                .font(.title3.weight(.semibold))
                .foregroundStyle(AppTheme.textPrimary)
            Text("\(session.currentIndex + 1) / \(photoManager.allPhotos.count)")
                .font(.callout)
                .foregroundStyle(AppTheme.textSecondary)
            if let asset = session.current, appState.isFavorite(asset.localIdentifier) {
                Label("즐겨찾기", systemImage: "heart.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.accent)
            }
            if let asset = session.current, isInTrash(asset) {
                // ←로 돌아왔을 때 ↓로 살릴 수 있는 사진인지 바로 알 수 있게
                Label("휴지통에 있음 · ↓ 살리기", systemImage: "trash.fill")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(AppTheme.destructive.opacity(0.18)))
                    .foregroundStyle(AppTheme.destructive)
            }
            Spacer()
            Text("↑ 휴지통 · ↓ 살리기 · ←→ 이동 · F 즐겨찾기 · ⌘1~9 앨범 · Space 확대 · ⌘Z 되돌리기 · Esc 돌아가기")
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary.opacity(0.7))
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }

    @ViewBuilder
    private var preview: some View {
        if let asset = session.current {
            VStack(spacing: 10) {
                MacLargeImage(asset: asset)
                    .reportCardFrame(id: asset.localIdentifier, to: flyController)   // 흡입 시작 위치
                Text(metadataText)
                    .font(.callout)
                    .foregroundStyle(AppTheme.textSecondary)
                    .task(id: asset.localIdentifier) { metadataText = metadataLine(asset) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(20)
            .onChange(of: session.currentIndex) { _, _ in prefetchNext() }
            .onAppear { prefetchNext() }
        } else {
            Color.clear
        }
    }

    /// 키 처리 — 오버레이가 떠 있으면 오버레이가 우선.
    /// ⌘1~9는 "현재 사진을 앨범으로 이동"이며, 로컬 모니터가 먼저 잡으므로
    /// 루트의 ⌘1~9(앨범 화면 이동)보다 우선한다.
    private func handleKey(_ key: MacKey, _ mods: NSEvent.ModifierFlags) -> Bool {
        if showGuide {
            showGuide = false
            guideShown = true
            focused = true
            return true
        }
        if let ql = appState.quickLook {
            switch key {
            case .leftArrow:
                if ql.index > 0 { appState.quickLook?.index = ql.index - 1; session.jump(to: ql.index - 1) }
            case .rightArrow:
                if ql.index < photoManager.allPhotos.count - 1 {
                    appState.quickLook?.index = ql.index + 1
                    session.jump(to: ql.index + 1)
                }
            case .space, .escape:
                appState.quickLook = nil
                focused = true
            default:
                break
            }
            return true   // 확대 중에는 뒤쪽 키 동작을 막는다
        }
        // ⌥·⌃가 섞인 조합은 넘긴다 — 안 그러면 ⌘⌥1~3(모드 전환)이
        // ⌘1~9(앨범 이동)로 오인되어 사진이 조용히 앨범에 들어간다
        if mods.zakarIsCommandOnly {
            // ⌘Z/⌘⇧Z는 MacAppState가 앱 전체에서 먼저 처리한다
            guard case .digit(let n) = key else { return false }
            guard photoManager.albums.indices.contains(n - 1) else {
                appState.showToast(photoManager.albums.isEmpty
                                   ? "이동할 앨범이 없습니다 — ⌘N으로 새 앨범을 만드세요"
                                   : "⌘\(n)에 지정된 앨범이 없습니다")
                return true
            }
            let title = photoManager.albums[n - 1].title
            session.moveCurrentToAlbum(n - 1, undoManager: undoManager) { success in
                guard success else {
                    appState.showToast("‘\(title)’ 앨범에 넣지 못했습니다")
                    return
                }
                appState.showToast("‘\(title)’ 앨범에 넣었습니다")   // 장수 갱신은 onLibraryChanged가 한다
            }
            return true
        }
        guard mods.zakarIsPlainKey else { return false }
        switch key {
        case .upArrow, .delete:
            session.deleteCurrent(reduceMotion: reduceMotion, undoManager: undoManager)
        case .downArrow:
            if session.restoreCurrent(undoManager: undoManager) {
                appState.showToast("휴지통에서 살렸습니다")
            } else {
                appState.showToast("휴지통에 없는 사진입니다")
            }
        case .leftArrow:  session.back()
        case .rightArrow: session.advance()
        case .letterF:
            if let asset = session.current { appState.toggleFavorite(asset.localIdentifier) }
        case .escape:     appState.endReview()   // 확대 중이면 위에서 확대가 먼저 닫힌다
        case .space:
            appState.quickLook = QuickLookRequest(assets: photoManager.allPhotos,
                                                  index: session.currentIndex)
        default: return false
        }
        return true
    }

    private func isInTrash(_ asset: PHAsset) -> Bool {
        photoManager.trashAssets.contains { $0.localIdentifier == asset.localIdentifier }
    }

    /// 다음 3장 원본 프리페치.
    /// 캐시가 맞으려면 MacLargeImage의 실제 요청과 매니저·크기·옵션이 같아야 한다 (ReviewImageSpec).
    /// 지나간 사진은 캐시에서 내려 큰 이미지가 메모리에 쌓이지 않게 한다.
    private func prefetchNext() {
        let assets = photoManager.allPhotos
        let start = session.currentIndex + 1
        let end = min(assets.count, start + 3)
        let next = start < end ? Array(assets[start..<end]) : []
        let nextIDs = Set(next.map(\.localIdentifier))
        let stale = prefetched.filter { !nextIDs.contains($0.localIdentifier) }
        if !stale.isEmpty {
            ThumbnailCache.manager.stopCachingImages(for: stale, targetSize: ReviewImageSpec.targetSize,
                                                     contentMode: .aspectFit, options: ReviewImageSpec.options())
        }
        if !next.isEmpty {
            ThumbnailCache.manager.startCachingImages(for: next, targetSize: ReviewImageSpec.targetSize,
                                                      contentMode: .aspectFit, options: ReviewImageSpec.options())
        }
        prefetched = next
    }

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy.MM.dd"
        return df
    }()

    private func metadataLine(_ asset: PHAsset) -> String {
        let date = asset.creationDate.map { Self.dateFormatter.string(from: $0) } ?? "—"
        let dims = "\(asset.pixelWidth)×\(asset.pixelHeight)"
        let mb = fileSizeMB(asset)
        return mb.map { "\(date) · \(dims) · \(String(format: "%.1f", $0))MB" } ?? "\(date) · \(dims)"
    }

    private func fileSizeMB(_ asset: PHAsset) -> Double? {
        let resources = PHAssetResource.assetResources(for: asset)
        guard let res = resources.first,
              let bytes = res.value(forKey: "fileSize") as? Int64 else { return nil }
        return Double(bytes) / 1_048_576.0
    }
}

// MARK: - 대형 프리뷰 (2단계 로드)

/// 리뷰 큰 이미지 요청 규격 — 미리 받기(prefetchNext)와 실제 요청이 같은 값을 써야 캐시가 맞는다
private enum ReviewImageSpec {
    static var targetSize: CGSize {
        let scale = NSScreen.main?.backingScaleFactor ?? 2.0
        return CGSize(width: 1400 * scale, height: 1400 * scale)
    }
    static func options() -> PHImageRequestOptions {
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic   // 저화질 즉시 → 고화질 교체 (2단계)
        options.isNetworkAccessAllowed = true
        return options
    }
}

private struct MacLargeImage: View {
    let asset: PHAsset
    @State private var image: NSImage?
    @State private var requestID: PHImageRequestID?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                ProgressView().tint(AppTheme.accent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { load() }
        .onChange(of: asset.localIdentifier) { _, _ in image = nil; load() }
        .onDisappear { if let rid = requestID { ThumbnailCache.manager.cancelImageRequest(rid) } }
    }

    private func load() {
        if let rid = requestID { ThumbnailCache.manager.cancelImageRequest(rid) }
        let requested = asset.localIdentifier
        // 미리 받아 둔 캐시를 맞히려고 같은 매니저(ThumbnailCache.manager)·같은 규격으로 요청
        requestID = ThumbnailCache.manager.requestImage(
            for: asset, targetSize: ReviewImageSpec.targetSize, contentMode: .aspectFit,
            options: ReviewImageSpec.options()
        ) { img, _ in
            Task { @MainActor in
                guard self.asset.localIdentifier == requested, let img else { return }
                self.image = img
            }
        }
    }
}

// MARK: - 필름스트립

private struct FilmstripView: View {
    @ObservedObject var session: ReviewSession
    @EnvironmentObject var photoManager: PhotoManager
    @EnvironmentObject var appState: MacAppState

    private let cell: CGFloat = 68

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                let trashIDs = Set(photoManager.trashAssets.map(\.localIdentifier))
                LazyHStack(spacing: 6) {
                    ForEach(Array(photoManager.allPhotos.enumerated()), id: \.element.localIdentifier) { i, asset in
                        cellView(asset: asset, index: i, inTrash: trashIDs.contains(asset.localIdentifier))
                            .id(i)
                            .onTapGesture { session.jump(to: i) }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            .frame(height: cell + 20)
            .background(AppTheme.card)
            .onChange(of: session.currentIndex) { _, i in
                withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(i, anchor: .center) }
            }
        }
    }

    /// 휴지통 표시는 세션 기록이 아니라 실제 휴지통 기준 — ↓로 살리면 바로 사라지고, 지난번에 버린 사진도 보인다
    private func cellView(asset: PHAsset, index: Int, inTrash: Bool) -> some View {
        let isCurrent = index == session.currentIndex
        return MacAssetThumbnail(asset: asset, size: cell)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(isCurrent ? AppTheme.accent : AppTheme.hairline,
                                  lineWidth: isCurrent ? 3 : 1)
            }
            .overlay(alignment: .topTrailing) { statusIcon(asset, inTrash: inTrash) }
            .opacity(inTrash ? 0.4 : 1)
            .draggable(asset.localIdentifier)   // 앨범/휴지통으로 드래그
    }

    /// 즐겨찾기는 세션 이력이 아니라 **실제 라이브러리 상태**를 본다.
    /// 이력만 보면 지난 세션에 즐겨찾기한 사진에는 하트가 안 뜬다.
    @ViewBuilder
    private func statusIcon(_ asset: PHAsset, inTrash: Bool) -> some View {
        if inTrash {
            icon("trash.fill", AppTheme.destructive)
        } else {
            nonTrashIcon(asset)
        }
    }

    @ViewBuilder
    private func nonTrashIcon(_ asset: PHAsset) -> some View {
        switch session.history[asset.localIdentifier] {
        case .deleted:
            EmptyView()   // 기록은 삭제지만 휴지통에 없음 = 살렸거나 휴지통에서 복원함
        case .moved:
            icon("folder.fill", AppTheme.textSecondary)
        case .favorited, .none:
            if appState.isFavorite(asset.localIdentifier) {
                icon("heart.fill", AppTheme.accent)
            }
        }
    }

    private func icon(_ name: String, _ color: Color) -> some View {
        Image(systemName: name)
            .font(.caption2)
            .foregroundStyle(color)
            .padding(3)
            .background(Circle().fill(.black.opacity(0.5)))
            .padding(3)
    }
}

// MARK: - 첫 실행 단축키 안내

private struct KeyGuideOverlay: View {
    let onClose: () -> Void
    @FocusState private var focused: Bool
    /// 지금 미리 받아 두는 사진들 — 다음에 바뀔 때 범위를 벗어난 것은 캐시에서 내린다
    @State private var prefetched: [PHAsset] = []
    /// 날짜·크기·용량 한 줄 — 용량 조회(PHAssetResource)가 무거워 사진이 바뀔 때 한 번만 계산
    @State private var metadataText = ""

    private let rows: [(String, String)] = [
        ("↑  또는  ⌫", "휴지통으로 이동"),
        ("↓", "휴지통에서 살리기"),
        ("F", "즐겨찾기 토글"),
        ("⌘1 ~ ⌘9", "지정 앨범에 넣기"),
        ("← →", "이전 / 다음 사진"),
        ("Space", "크게 보기"),
        ("⌘Z", "되돌리기 (⇧ 함께 = 다시 실행)"),
        ("Esc", "모든 사진으로 돌아가기"),
    ]

    var body: some View {
        ZStack {
            Color.black.opacity(0.75).ignoresSafeArea().onTapGesture { onClose() }
            VStack(alignment: .leading, spacing: 16) {
                Text("리뷰 모드 단축키")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
                ForEach(rows, id: \.0) { key, desc in
                    HStack(spacing: 16) {
                        Text(key)
                            .font(.system(.body, design: .monospaced).weight(.semibold))
                            .foregroundStyle(AppTheme.accent)
                            .frame(width: 100, alignment: .leading)
                        Text(desc).foregroundStyle(.white.opacity(0.9))
                    }
                }
                Text("아무 키나 눌러 시작하세요")
                    .font(.callout)
                    .foregroundStyle(AppTheme.textSecondary)
                    .padding(.top, 4)
            }
            .padding(32)
            .background(RoundedRectangle(cornerRadius: 16).fill(AppTheme.elevated))
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onAppear { focused = true }
        .onKeyPress { _ in onClose(); return .handled }
    }
}
