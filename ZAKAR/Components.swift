import SwiftUI
import Photos
import Combine   // ThumbnailPrefetcher의 ObservableObject 기본 구현

// MARK: - 1. 유사 사진 그룹 카드
struct SimilarityGroupRow: View {
    let group: [PHAsset]
    var onImageTap: (Int) -> Void

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ko_KR")
        f.dateFormat = "yyyy년 M월 d일"
        return f
    }()

    private var title: String {
        guard let date = group.first?.creationDate else { return "유사 사진" }
        return Self.dateFormatter.string(from: date)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 화살표가 있는 줄이므로 줄 전체가 눌린다 — 첫 사진부터 정리
            Button { onImageTap(0) } label: {
                HStack(spacing: 8) {
                    Text(title)
                        .font(AppTheme.Typography.headline)
                        .foregroundStyle(AppTheme.textPrimary)

                    Spacer()

                    Text("\(group.count)장")
                        .font(AppTheme.Typography.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .monospacedDigit()

                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppTheme.textTertiary)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .accessibilityLabel("\(title), \(group.count)장 정리하기")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(group.enumerated()), id: \.element.localIdentifier) { index, asset in
                        // 썸네일 개별 그림자 금지 — 행당 썸네일 수 × 행 수만큼
                        // 오프스크린 렌더링이 쌓여 리스트 스크롤이 끊김
                        Button { onImageTap(index) } label: {
                            AssetThumbnail(asset: asset, size: ThumbnailCache.rowSize)
                                .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.thumbnail, style: .continuous))
                        }
                        .buttonStyle(.pressPhoto)
                        .accessibilityLabel(asset.spokenName)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 16)
        // GlassCard(Material 블러 + 그림자)는 행마다 오프스크린 렌더링을 강제해
        // 그룹이 수십 개일 때 스크롤이 끊김 — 불투명 카드 면 한 겹으로
        .background(
            RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous)
                .fill(AppTheme.card)
                .overlay(
                    RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous)
                        .stroke(AppTheme.hairline, lineWidth: 1)
                )
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(title), 유사 사진 \(group.count)장")
    }
}

// MARK: - 2. 애니메이션 휴지통 버튼
struct TrashBucketButton: View {
    let count: Int
    var action: () -> Void
    @State private var scale: CGFloat = 1.0

    var body: some View {
        Button(action: {
            print("ZAKAR Log: TrashBucketButton clicked, count: \(count)")
            action()
        }) {
            // 카드 면 위 휴지통 + 개수 배지 (삭제 색은 배지에만)
            Image(systemName: "trash")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(AppTheme.textPrimary)
                .frame(width: 44, height: 44)
                .background(
                    RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous)
                        .fill(AppTheme.card)
                )
                .overlay(alignment: .topTrailing) {
                    if count > 0 {
                        Text("\(count)")
                            .font(AppTheme.Typography.badge.weight(.bold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .foregroundStyle(AppTheme.onAccent)
                            .padding(.horizontal, 5)
                            .frame(minWidth: 20, minHeight: 20)
                            .background(Capsule().fill(AppTheme.destructive))
                            .offset(x: 6, y: -6)
                    }
                }
                .scaleEffect(scale)
        }
        .accessibilityLabel(count > 0 ? "휴지통 열기, \(count)장" : "휴지통 열기")
        .onChange(of: count) { _, _ in
            withAnimation(.spring(response: 0.28, dampingFraction: 0.45)) { scale = 1.22 }
            Task {
                try? await Task.sleep(nanoseconds: 120_000_000)
                withAnimation(.spring(response: 0.2, dampingFraction: 0.6)) { scale = 1.0 }
            }
        }
    }
}

// ThumbnailCache / ThumbnailPrefetcher 는 공유 코어로 이전됨:
// ZAKARShared/ThumbnailCaching.swift (iOS·macOS 공용, 순수 PhotoKit)

// MARK: - 3. 개별 사진 썸네일
struct AssetThumbnail: View {
    let asset: PHAsset
    let size: CGFloat
    @State private var image: UIImage?
    @State private var requestID: PHImageRequestID?
    @Environment(\.displayScale) var displayScale

    var body: some View {
        ZStack {
            if let img = image {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity.animation(.easeIn(duration: 0.2)))
            } else {
                // 로딩 플레이스홀더에 ProgressView 금지 — 빠른 스크롤 시
                // 수십 개의 스피너 애니메이션이 동시에 돌며 프레임을 잡아먹음
                Rectangle()
                    .fill(AppTheme.card)
            }
        }
        .frame(width: size, height: size)
        .clipped()
        // scaledToFill로 프레임 밖까지 퍼진 이미지가 옆 셀의 터치를 가로채지 않도록
        // 터치 영역을 셀 프레임으로 제한 (.clipped()는 그리기만 자르고 히트테스트는 안 자름)
        .contentShape(Rectangle())
        .onAppear { requestThumbnail() }
        // 셀이 재사용되어 다른 asset이 들어오면 즉시 새 썸네일 로드
        .onChange(of: asset.localIdentifier) { _, _ in
            image = nil
            requestThumbnail()
        }
        .onDisappear {
            if let rid = requestID {
                ThumbnailCache.manager.cancelImageRequest(rid)
                requestID = nil
            }
        }
    }

    private func requestThumbnail() {
        if let rid = requestID {
            ThumbnailCache.manager.cancelImageRequest(rid)
        }
        let targetSize = ThumbnailCache.targetSize(for: size, scale: displayScale)
        // 요청 시점의 asset을 기억해서, 늦게 도착한 콜백이 교체된 셀을 덮어쓰지 않게 함
        let requestedID = asset.localIdentifier
        // 공유 캐싱 매니저 — 프리페치로 이미 디코드된 썸네일이면 캐시에서 즉시 반환된다
        requestID = ThumbnailCache.manager.requestImage(
            for: asset,
            targetSize: targetSize,
            contentMode: ThumbnailCache.contentMode,
            options: ThumbnailCache.requestOptions()
        ) { img, _ in
            Task { @MainActor in
                guard self.asset.localIdentifier == requestedID else { return }
                self.image = img
            }
        }
    }
}

// MARK: - 4. 임시 휴지통 뷰
struct TrashView: View {
    @Binding var trashAssets: [PHAsset]
    @ObservedObject var photoManager: PhotoManager
    var onDeleteSuccess: () -> Void
    @Environment(\.dismiss) var dismiss
    // PHAsset 포인터 동일성 문제를 피하기 위해 localIdentifier로 선택 상태 관리
    @State private var selectedIDs: Set<String> = []
    @State private var showDeleteError = false

    var body: some View {
        NavigationView {
            ZStack {
                AppTheme.background.ignoresSafeArea()

                VStack(spacing: 0) {
                    Group {
                        if trashAssets.isEmpty {
                            emptyState
                        } else {
                            photoGrid
                        }
                    }
                    .frame(maxHeight: .infinity)
                    .toastHost(bottom: 12)

                    if !trashAssets.isEmpty {
                        Text("아직 휴대폰에 남아 있어요. '완전히 삭제'를 눌러야 지워집니다.")
                            .font(AppTheme.Typography.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                        actionBar
                    }
                }
            }
            .navigationTitle("휴지통")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(AppTheme.card, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("닫기") { dismiss() }
                        .foregroundStyle(AppTheme.textPrimary)
                }
                if !trashAssets.isEmpty {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button(selectedIDs.count == trashAssets.count ? "전체 해제" : "전체 선택") {
                            if selectedIDs.count == trashAssets.count {
                                selectedIDs.removeAll()
                            } else {
                                selectedIDs = Set(trashAssets.map { $0.localIdentifier })
                            }
                        }
                        .font(AppTheme.Typography.body)
                        .foregroundStyle(AppTheme.accent)
                    }
                }
            }
            .alert("삭제 실패", isPresented: $showDeleteError) {
                Button("확인", role: .cancel) { }
            } message: {
                Text("사진을 삭제하지 못했습니다. 사진 라이브러리 접근 권한을 확인해주세요.")
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "trash.slash")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(AppTheme.textTertiary)
            Text("휴지통이 비어 있습니다")
                .font(AppTheme.Typography.body)
                .foregroundStyle(AppTheme.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var photoGrid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 4)], spacing: 4) {
                ForEach(trashAssets, id: \.localIdentifier) { asset in
                    // localIdentifier 기반 선택 체크 (포인터 동일성 문제 방지)
                    let isSelected = selectedIDs.contains(asset.localIdentifier)
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            if isSelected { selectedIDs.remove(asset.localIdentifier) }
                            else { selectedIDs.insert(asset.localIdentifier) }
                        }
                    } label: {
                        ZStack(alignment: .topTrailing) {
                            AssetThumbnail(asset: asset, size: 110)
                                .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.photo, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: AppTheme.Radius.photo, style: .continuous)
                                        .stroke(isSelected ? AppTheme.accent : Color.clear, lineWidth: 2)
                                )
                                .opacity(isSelected ? 0.75 : 1.0)

                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(isSelected ? AppTheme.accent : AppTheme.textPrimary.opacity(0.7))
                                .shadow(color: .black.opacity(0.5), radius: 3)
                                .padding(6)
                        }
                    }
                    .buttonStyle(.pressPhoto)
                    .accessibilityLabel(asset.spokenName)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(8)
        }
    }

    private var actionBar: some View {
        HStack(spacing: 10) {
            let hasSelection = !selectedIDs.isEmpty
            let restoreLabel = hasSelection ? "\(selectedIDs.count)장 복원" : "모두 복원"

            Button {
                restore(hasSelection ? selectedIDs : Set(trashAssets.map(\.localIdentifier)))
            } label: {
                actionLabel(restoreLabel, color: AppTheme.textPrimary, fill: AppTheme.elevated)
            }
            .buttonStyle(.press)

            let deleteLabel = hasSelection ? "\(selectedIDs.count)장 완전히 삭제" : "모두 완전히 삭제"
            Button {
                // 탭 시점에 현재 trashAssets 기준으로 대상 재계산
                let targets = hasSelection
                    ? trashAssets.filter { selectedIDs.contains($0.localIdentifier) }
                    : trashAssets
                let targetIDs = Set(targets.map { $0.localIdentifier })

                guard !targets.isEmpty else { return }
                print("ZAKAR Log: TrashView - Delete \(targets.count)장 시작")

                photoManager.deleteAssets(targets) { (outcome: PhotoManager.DeleteOutcome) in
                    print("ZAKAR Log: TrashView - Delete result: \(outcome)")
                    switch outcome {
                    case .cancelled:
                        break   // 확인창에서 '취소'를 누른 것 — 오류가 아니므로 아무것도 띄우지 않는다
                    case .failed:
                        showDeleteError = true
                    case .deleted:
                        // localIdentifier 기반 제거 (PHAsset 포인터 동일성 무관)
                        trashAssets.removeAll { targetIDs.contains($0.localIdentifier) }
                        selectedIDs.removeAll()
                        // 휴지통 DB 동기화
                        Task { @MainActor in photoManager.loadTrash() }
                        onDeleteSuccess()
                        if trashAssets.isEmpty { dismiss() }
                    }
                }
            } label: {
                actionLabel(deleteLabel, color: AppTheme.onAccent, fill: AppTheme.destructive)
            }
            .buttonStyle(.press)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(AppTheme.card)
    }

    /// 크기와 면을 버튼 안에 두어 글자뿐 아니라 보이는 면 전체가 눌리게 한다
    private func actionLabel(_ title: String, color: Color, fill: Color) -> some View {
        Text(title)
            .font(AppTheme.Typography.body.weight(.medium))
            .multilineTextAlignment(.center)
            .foregroundStyle(color)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(fill, in: RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous))
    }

    private func restore(_ ids: Set<String>) {
        let before = trashAssets
        trashAssets.removeAll { ids.contains($0.localIdentifier) }
        selectedIDs.removeAll()
        let trash = $trashAssets
        ToastCenter.shared.show("\(ids.count)장을 휴지통에서 꺼냈어요", actionTitle: "되돌리기") {
            // 그사이 완전히 지우거나 새로 넣은 사진은 그대로 두고, 꺼낸 것만 제자리에 돌려놓는다
            let now = trash.wrappedValue
            let nowIDs = Set(now.map(\.localIdentifier)), beforeIDs = Set(before.map(\.localIdentifier))
            trash.wrappedValue = before.filter { ids.contains($0.localIdentifier) || nowIDs.contains($0.localIdentifier) }
                + now.filter { !beforeIDs.contains($0.localIdentifier) }
        }
    }
}

// MARK: - 4. Premium Background Gradient
// AppTheme의 View 확장 중 PremiumBackground(iOS 전용 컴포넌트) 의존 메서드.
// 공유 코어 AppTheme.swift에서 분리해 이 파일(iOS 타깃 전용)에 둔다.
extension View {
    /// 프리미엄 배경 적용
    func premiumBackground(style: PremiumBackground.BackgroundStyle = .deep) -> some View {
        self.background(PremiumBackground(style: style))
    }
}

struct PremiumBackground: View {
    var style: BackgroundStyle = .warm

    /// 예전 그라데이션 종류. 다크 규칙(차콜 단색 바탕)으로 바꾸면서 모두 같은 바탕을 쓴다 — 호출부 호환용으로 남김
    enum BackgroundStyle {
        case warm
        case cool
        case deep
    }

    var body: some View {
        AppTheme.background.ignoresSafeArea()
    }
}

// MARK: - 5. Premium Liquid Glass Card
struct GlassCard: View {
    var cornerRadius: CGFloat = AppTheme.Radius.card
    var style: GlassStyle = .premium

    /// 예전 유리 질감 종류. 다크 규칙(그림자·블러 대신 밝기 단계)으로 바꾸면서
    /// 모두 카드 면 + 옅은 테두리 한 겹으로 그린다 — 호출부 호환용으로 남김
    enum GlassStyle {
        case premium
        case cool
        case subtle
    }

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(AppTheme.card)
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(AppTheme.hairline, lineWidth: 1)
            )
    }
}
