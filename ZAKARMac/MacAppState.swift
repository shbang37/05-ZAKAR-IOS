import SwiftUI
import Combine
import Photos
import AppKit

// ============================================================
// MacAppState — 앱 전역 UI 상태 (사이드바 선택 등)
// 메뉴바 Commands·⌘단축키가 사이드바 선택을 구동할 수 있도록 공유한다.
// ============================================================

/// 확대 미리보기 대상 — 리뷰는 전체 사진, 그룹 비교는 그 그룹의 사진.
struct QuickLookRequest {
    var assets: [PHAsset]
    var index: Int
}

@MainActor
final class MacAppState: ObservableObject {
    @Published var selection: MacDestination? = .allPhotos {
        didSet {
            if selection != .allPhotos { isReviewing = false }   // 다른 화면에 갔다 오면 격자부터
            if selection != oldValue { quickLook = nil }          // 확대 보기가 새 화면 위에 남지 않게
        }
    }

    // MARK: - 리뷰 (모든 사진 안의 한 장씩 보기)
    // 리뷰는 사이드바 항목이 아니라 "모든 사진"의 다른 보기다.
    // 더블클릭·⏎·리뷰 시작 버튼으로 들어가고, Esc·← 모든 사진으로 나온다.

    @Published private(set) var isReviewing = false
    /// 격자와 리뷰가 함께 쓰는 위치 — 들어갈 때 시작 사진, 나올 때 격자가 보여 줄 사진.
    /// 화살표마다 바뀌므로 발행하지 않는다 (루트 전체가 다시 그려지지 않도록).
    var reviewIndex = 0
    /// 리뷰에서 막 나왔을 때 격자가 스크롤·선택할 사진. 격자가 한 번 쓰고 비운다.
    var pendingGridFocus: Int?

    /// 진행 상태를 화면이 아니라 앱이 들고 있어야 화면을 오가도 이어지고,
    /// 화면을 떠난 뒤에도 ⌘Z가 대상(세션)을 잃지 않는다.
    let reviewSession = ReviewSession()
    let groupSession = GroupCompareSession()

    init() {
        // 그룹 비교가 즐겨찾기한 사진을 기본 "유지"로 시작하도록 (앱 전체가 보는 즐겨찾기 집합 하나를 공유)
        groupSession.isFavorite = { [weak self] id in self?.favoriteIDs.contains(id) ?? false }
    }

    func startReview(at index: Int) {
        reviewIndex = max(0, index)
        selection = .allPhotos
        isReviewing = true
    }

    func endReview() {
        guard isReviewing else { return }
        quickLook = nil
        pendingGridFocus = reviewIndex
        isReviewing = false
    }

    /// 앱이 직접 소유하는 UndoManager.
    /// `@Environment(\.undoManager)`는 해당 뷰가 first responder 체인에 있을 때만 유효한데,
    /// NavigationSplitView의 detail 뷰는 사이드바가 포커스를 쥔 채 진입하면 nil이 되어
    /// 리뷰·그룹비교의 ⌘Z가 무반응이 된다. 소유권을 앱으로 옮겨 포커스와 분리한다.
    let undo = UndoManager()
    /// ⌘N 새 앨범 시트 (메뉴바 Commands → 루트 뷰)
    @Published var showNewAlbum = false
    @Published var confirmSignOut = false
    /// 송도청 드라이브에 올릴 사진·파일 (행사 이름을 정하는 시트 → 루트 뷰)
    @Published var archiveRequest: ArchiveUploadRequest?

    /// 로그인한 사람이 바뀌면 앞사람이 열어 둔 화면과 되돌리기 기록을 남기지 않는다.
    func resetForAccountChange() {
        archiveRequest = nil
        showNewAlbum = false
        confirmSignOut = false
        quickLook = nil
        undo.removeAllActions()
        selection = .allPhotos
    }

    /// 화면 하단 임시 안내 (앨범 없음 등). 표시 후 자동 소멸.
    @Published var toast: String?

    /// Space 확대 미리보기. detail 뷰가 아니라 **루트**에서 그려야
    /// 사이드바까지 덮는 창 전체 확대가 된다 (detail의 .overlay는 detail 영역에 갇힌다).
    @Published var quickLook: QuickLookRequest?
    /// 앨범 추가·제거, 즐겨찾기 변경 때마다 증가.
    /// 앨범 상세·즐겨찾기 화면이 이걸 보고 목록을 다시 읽는다.
    @Published var libraryRevision = 0

    /// 즐겨찾기된 사진 id 집합 — **모든 화면이 이 하나를 본다**.
    /// 화면마다 따로 조회하면 같은 사진이 어디선 하트가 있고 어디선 없는 상태가 된다.
    /// PHAsset.isFavorite은 페치 시점 스냅샷이라 신뢰할 수 없어 여기서 갱신해 쓴다.
    @Published private(set) var favoriteIDs: Set<String> = []

    func isFavorite(_ id: String) -> Bool { favoriteIDs.contains(id) }

    /// 라이브러리가 바뀌었음을 알린다 (앨범·즐겨찾기 화면 갱신 + 즐겨찾기 집합 재조회)
    func bumpLibrary() {
        libraryRevision += 1
        refreshFavoriteIDs()
    }

    func refreshFavoriteIDs() {
        Task {
            let ids: Set<String> = await Task.detached(priority: .utility) {
                let options = PHFetchOptions()
                options.predicate = NSPredicate(format: "favorite == YES")
                let result = PHAsset.fetchAssets(with: options)
                var set: Set<String> = []
                result.enumerateObjects { asset, _, _ in set.insert(asset.localIdentifier) }
                return set
            }.value
            favoriteIDs = ids
        }
    }

    /// 즐겨찾기 설정·해제. 쓰기가 성공한 뒤에만 상태를 갱신한다.
    /// ⌘Z로 되돌릴 수 있다 — 되돌리기 안에서 다시 이 함수를 부르므로 다시 실행(⌘⇧Z)도 자동으로 쌓인다.
    func setFavorite(_ id: String, to value: Bool) {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return }
        // 되돌리기 중엔 "되돌림" 안내가 이미 떠 있으므로 덮어쓰지 않는다
        let quiet = undo.isUndoing || undo.isRedoing
        undo.registerUndo(withTarget: self) { s in s.setFavorite(id, to: !value) }
        undo.setActionName(value ? "즐겨찾기" : "즐겨찾기 해제")
        PHPhotoLibrary.shared().performChanges({
            PHAssetChangeRequest(for: asset).isFavorite = value
        }, completionHandler: { success, error in
            Task { @MainActor in
                guard success else {
                    self.showToast("즐겨찾기를 바꾸지 못했습니다")
                    print("ZAKAR Log: 즐겨찾기 실패 - \(error?.localizedDescription ?? "알 수 없음")")
                    return
                }
                if value { self.favoriteIDs.insert(id) } else { self.favoriteIDs.remove(id) }
                self.libraryRevision += 1
                if !quiet { self.showToast(value ? "즐겨찾기에 추가" : "즐겨찾기 해제") }
            }
        })
    }

    /// 현재 값의 반대로 토글
    func toggleFavorite(_ id: String) { setFavorite(id, to: !isFavorite(id)) }

    // MARK: - 키 처리 (앱 전체 단일 NSEvent 모니터)
    // 화면별로 핸들러를 등록하고 현재 선택된 화면의 것만 호출한다.
    // 뷰마다 모니터를 달면 죽은 화면의 핸들러가 키를 계속 삼킬 수 있다.

    private var keyHandlers: [MacDestination: (MacKey, NSEvent.ModifierFlags) -> Bool] = [:]
    private var keyMonitor: Any?

    func registerKeys(for destination: MacDestination,
                      handler: @escaping (MacKey, NSEvent.ModifierFlags) -> Bool) {
        keyHandlers[destination] = handler
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return event }
                if event.window?.firstResponder is NSTextView { return event }   // 텍스트 편집 중엔 양보
                guard let key = MacKey(keyCode: event.keyCode) else { return event }
                return self.dispatchKey(key, event.modifierFlags) ? nil : event
            }
        }
    }

    func unregisterKeys(for destination: MacDestination) {
        keyHandlers[destination] = nil
    }

    private func dispatchKey(_ key: MacKey, _ mods: NSEvent.ModifierFlags) -> Bool {
        guard showNewAlbum == false, archiveRequest == nil else { return false }   // 시트가 떠 있으면 시트가 우선
        // ⌘Z/⌘⇧Z는 어느 화면에서든 여기서 처리 — 메뉴 단축키는 문자 기반이라 한글 입력기에서 흔들린다.
        // ⌃Z도 같은 뜻으로 받는다 (Windows 습관으로 컨트롤을 누르는 사용자)
        if key == .letterZ, mods.zakarIsCommandOnly || mods.zakarIsControlOnly {
            mods.contains(.shift) ? performRedo() : performUndo()
            return true
        }
        guard let selected = selection else { return false }
        // 리뷰는 "모든 사진" 안에 있지만 키는 따로 받는다 (격자의 ⏎와 리뷰의 ⌫·F가 섞이지 않게)
        let destination: MacDestination = (selected == .allPhotos && isReviewing) ? .review : selected
        guard let handler = keyHandlers[destination] else { return false }
        return handler(key, mods)
    }

    // MARK: - 실행 취소 (모든 화면 공용)

    /// 되돌린 내용을 화면에 알린다 — 사진이 다른 화면에서 돌아오면 됐는지 알 수 없으므로.
    func performUndo() {
        guard undo.canUndo else { showToast("되돌릴 작업이 없습니다"); return }
        let name = undo.undoActionName
        undo.undo()
        showToast(name.isEmpty ? "실행 취소" : "실행 취소 — \(name)")
    }

    func performRedo() {
        guard undo.canRedo else { showToast("다시 실행할 작업이 없습니다"); return }
        let name = undo.redoActionName
        undo.redo()
        showToast(name.isEmpty ? "다시 실행" : "다시 실행 — \(name)")
    }

    private var toastToken = 0

    func showToast(_ message: String, seconds: Double = 2.4) {
        toast = message
        toastToken += 1
        let token = toastToken
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, self.toastToken == token else { return }
            self.toast = nil
        }
    }
}
