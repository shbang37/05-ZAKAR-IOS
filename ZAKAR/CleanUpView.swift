import SwiftUI
import Photos
import UIKit

private enum DragIntent { case undecided, horizontal, vertical, trash }

struct CleanUpView: View {
    let photos: [PHAsset]
    let startIndex: Int
    @Binding var isPresented: Bool
    
    // [수정] UIImage 대신 PHAsset을 바인딩으로 받습니다.
    @Binding var trashAlbum: [PHAsset]
    let photoManager: PhotoManager
    var onFinishGroup: (() -> Void)? = nil
    /// 이 화면이 닫힌 뒤, 연 화면이 휴지통을 띄운다
    let onOpenTrash: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    
    @State private var currentIndex: Int
    @State private var currentUIImage: UIImage?
    @State private var offset: CGSize = .zero
    @State private var isImportant: Bool = false
    /// 즐겨찾기를 직접 바꿨을 때만 하트가 튀게 하는 횟수 (다른 사진으로 넘어갈 때는 튀지 않는다)
    @State private var heartBounce = 0
    /// 카드가 휴지통으로 날아가 다음 카드가 자리 잡을 때까지 true — 이 사이 입력을 막아
    /// 날아간 사진 대신 다음 사진이 휴지통에 들어가는 일을 막는다
    @State private var isTransitioning = false
    /// 이번 화면에서 바꾼 즐겨찾기 값 (PHAsset.isFavorite은 불러온 시점 값이라 바뀌지 않는다)
    @State private var favoriteOverrides: [String: Bool] = [:]
    /// 사진을 불러오지 못한 인덱스 (iCloud 오프라인·삭제된 사진) — 무한 로딩 대신 안내를 보여 준다
    @State private var failedIndices: Set<Int> = []
    @State private var isPullingDown: Bool = false
    @State private var hapticThresholdTriggered = false
    @State private var dragIntent: DragIntent = .undecided

    // 다음 카드 뒤에서 나타나기 애니메이션용
    @State private var nextCardUIImage: UIImage? = nil
    @State private var nextCardVisible: Bool = false
    @State private var nextCardScale: CGFloat = 0.88
    @State private var nextCardOpacity: Double = 0.6

    // Album quick-add state
    @State private var lastUsedAlbum: PHAssetCollection?
    @State private var showAlbumActionSheet = false
    @State private var draggedAlbum: PHAssetCollection?
    
    @State private var imageOpacity: Double = 1.0
    @State private var imageScale: CGFloat = 1.0
    // 휴지통 방향 진행도: 0.0(원위치) → 1.0(임계 거리 도달)
    // 드래그 중 테두리 색·회전·축소·버튼 반응의 강도를 결정
    @State private var trashProgress: CGFloat = 0.0
    // 릴리즈 시 카드가 날아갈 목적지 계산용 (global 좌표)
    @State private var trashButtonCenter: CGPoint = .zero
    @State private var cardRestCenter: CGPoint = .zero
    
    // 줌 제스처 상태
    @State private var currentZoom: CGFloat = 1.0
    @State private var totalZoom: CGFloat = 1.0

    // 인접 사진 프리로드 캐시: key=index, value=UIImage
    @State private var imageCache: [Int: UIImage] = [:]
    // 현재 진행 중인 이미지 요청 ID (중복 요청 취소용)
    @State private var currentRequestID: PHImageRequestID?

    @Environment(\.displayScale) var displayScale

    // MARK: - Share Sheet State
    @State private var showAddToAlbumAlert = false
    @State private var tempAlbumName: String = ""
    @State private var showShareSheet = false
    @State private var shareItems: [Any] = []
    
    @State private var userAlbums: [PHAssetCollection] = []

    // [수정] init 메서드의 trashAlbum 타입 변경
    init(photos: [PHAsset], startIndex: Int, isPresented: Binding<Bool>, trashAlbum: Binding<[PHAsset]>, photoManager: PhotoManager, onFinishGroup: (() -> Void)? = nil, onOpenTrash: @escaping () -> Void) {
        self.photos = photos
        self.startIndex = startIndex
        self._isPresented = isPresented
        self._trashAlbum = trashAlbum
        self.photoManager = photoManager
        self.onFinishGroup = onFinishGroup
        self.onOpenTrash = onOpenTrash
        self._currentIndex = State(initialValue: photos.indices.contains(startIndex) ? startIndex : 0)
    }

    var body: some View {
        ZStack {
            AppTheme.background.ignoresSafeArea()
            
            // 사진이 없는 경우 자동 재시도
            if photos.isEmpty {
                VStack(spacing: 20) {
                    ProgressView()
                        .tint(AppTheme.textSecondary)
                        .scaleEffect(1.5)
                    Text("사진 불러오는 중...")
                        .foregroundStyle(AppTheme.textSecondary)
                        .font(AppTheme.Typography.body)
                }
                .onAppear {
                    // 0.5초 후 자동으로 닫기 (상위 View에서 재시도하도록)
                    Task {
                        try? await Task.sleep(nanoseconds: 500_000_000)
                        print("ZAKAR Log: CleanUpView - photos empty, auto-closing for retry")
                        isPresented = false
                    }
                }
            } else {
            
            VStack {
                // 1. 상단 정보 헤더
                HStack(alignment: .center) {
                    Button { isPresented = false } label: {
                        Text("닫기")
                            .font(AppTheme.Typography.headline)
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)
                            .fixedSize()
                            .frame(minWidth: 60, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    
                    Spacer()
                    
                    VStack(spacing: 2) {
                        if photos.indices.contains(currentIndex), let date = photos[currentIndex].creationDate {
                            Text(formatDate(date))
                                .font(AppTheme.Typography.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                        Text("\(currentIndex + 1) / \(photos.count)")
                            .font(AppTheme.Typography.body.weight(.medium))
                            .foregroundStyle(AppTheme.textPrimary)
                            .monospacedDigit()
                    }
                    
                    Spacer()
                    
                    // 눌러도 즐겨찾기가 바뀌도록 버튼으로 — 스와이프가 어려운 사람·VoiceOver 사용자도 쓸 수 있게
                    Button { toggleFavorite() } label: {
                        Image(systemName: isImportant ? "heart.fill" : "heart")
                            .font(.system(size: 20, weight: .medium))
                            .symbolEffect(.bounce, value: reduceMotion ? 0 : heartBounce)
                            .foregroundStyle(AppTheme.accent)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .disabled(isTransitioning)
                    .accessibilityLabel(isImportant ? "즐겨찾기 해제" : "즐겨찾기")

                    Button {
                        Task { await exportCurrentPhotoForSharing() }
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(AppTheme.textSecondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("공유")
                    
                    // 상단 헤더의 가장 오른쪽에 배치
                    TrashBucketButton(count: trashAlbum.count) {
                        isPresented = false
                        Task {
                            try? await Task.sleep(for: .milliseconds(400))  // 닫히는 중에는 다른 화면을 띄울 수 없다
                            onOpenTrash()
                        }
                    }
                    // 카드가 날아갈 목적지 좌표 캡처
                    .background(
                        GeometryReader { geo in
                            Color.clear
                                .onAppear {
                                    let f = geo.frame(in: .global)
                                    trashButtonCenter = CGPoint(x: f.midX, y: f.midY)
                                }
                        }
                    )
                    // 휴지통 방향 드래그 중 "받을 준비" 반응: 진행도에 따라 커짐
                    .scaleEffect(isTrashThreshold ? 1.22 : (dragIntent == .trash ? 1.0 + trashProgress * 0.12 : 1.0))
                    .animation(AppTheme.Motion.quick, value: isTrashThreshold)
                }
                .padding(.horizontal)
                .padding(.top, 10)

                Spacer(minLength: 12)

                // 2. 메인 사진 카드 영역
                ZStack {
                    guideIcons

                    // 다음 카드 (현재 카드 뒤에서 나타나는 애니메이션용)
                    if nextCardVisible, let nextImg = nextCardUIImage {
                        Image(uiImage: nextImg)
                            .resizable()
                            .scaledToFit()
                            .frame(minWidth: 0, maxWidth: 340, minHeight: 0, maxHeight: 500)
                            .background(AppTheme.card)
                            .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.cleanCard, style: .continuous))
                            .scaleEffect(nextCardScale)
                            .opacity(nextCardOpacity)
                    }

                    if let image = currentUIImage {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(minWidth: 0, maxWidth: 340, minHeight: 0, maxHeight: 500)
                            .background(AppTheme.card)
                            .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.cleanCard, style: .continuous))
                            .overlay(
                                ZStack {
                                    // 드래그 방향에 따른 테두리 색 — 평소 옅은 선, 휴지통 쪽 삭제 색, 즐겨찾기 쪽 골드
                                    RoundedRectangle(cornerRadius: AppTheme.Radius.cleanCard, style: .continuous)
                                        .stroke(cardBorderColor, lineWidth: 1.5)

                                    // 휴지통 임계값 도달 아이콘 (카드 상단 오버레이)
                                    thresholdBadge(systemName: "trash.fill",
                                                   fill: AppTheme.destructive,
                                                   ink: AppTheme.textPrimary,
                                                   isOn: isTrashThreshold)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                                        .padding(.top, 20)

                                    // 즐겨찾기 임계값 도달 아이콘 (카드 하단 오버레이)
                                    thresholdBadge(systemName: "heart.fill",
                                                   fill: AppTheme.accent,
                                                   ink: AppTheme.onAccent,
                                                   isOn: isFavoriteThreshold)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                                        .padding(.bottom, 20)
                                }
                            )
                            // 글로우 대신 아래로 떨어지는 옅은 그림자 하나 — 바탕에서 카드가 떠 보이게
                            .shadow(color: .black.opacity(0.3), radius: 8, y: 8)
                            .opacity(imageOpacity)
                            .scaleEffect(cardScaleEffect)            // 진행도에 따라 살짝 축소
                            .offset(offset)                          // 손가락 1:1 추적
                            .rotationEffect(.degrees(dragRotation))  // 던지는 듯한 시계방향 기울기
                            .gesture(
                                MagnificationGesture()
                                    .onChanged { value in
                                        currentZoom = value
                                    }
                                    .onEnded { value in
                                        totalZoom *= value
                                        currentZoom = 1.0
                                        totalZoom = min(max(totalZoom, 0.5), 3.0)
                                    }
                                    .simultaneously(with:
                                        DragGesture()
                                            .onChanged { gesture in
                                                guard !isTransitioning else { return }
                                                let h = gesture.translation.width
                                                let v = gesture.translation.height
                                                let dist = sqrt(h * h + v * v)

                                                // 30pt 데드존: 방향 확정 전까지 카드 미동
                                                if dragIntent == .undecided {
                                                    guard dist > 30 else { return }
                                                    if v < -20 {
                                                        dragIntent = .trash      // 위쪽 → 휴지통
                                                    } else if abs(h) > abs(v) {
                                                        dragIntent = .horizontal
                                                    } else if v > 0 {
                                                        dragIntent = .vertical
                                                    } else {
                                                        dragIntent = .trash
                                                    }
                                                }

                                                // 의도 확정 후 축 고정 + 65% 댐핑 적용
                                                switch dragIntent {
                                                case .horizontal:
                                                    offset = CGSize(width: h * 0.65, height: 0)
                                                    isPullingDown = false
                                                case .vertical:
                                                    let down = max(0, v)
                                                    offset = CGSize(width: 0, height: down * 0.65)
                                                    isPullingDown = down > 0
                                                case .trash:
                                                    // 휴지통 버튼으로 가는 레일 위를 따라감 — 레일 방향은 손가락 1:1,
                                                    // 옆으로 벗어나는 움직임만 줄여 카드가 이리저리 흔들리지 않게
                                                    offset = railedTrashOffset(h: h, v: v)
                                                    // 위쪽+오른쪽 성분으로 진행도 계산 (회전·축소·색상·버튼 반응용)
                                                    let upward    = max(0, -v)
                                                    let rightward = max(0, h) * 0.4
                                                    trashProgress = min((upward + rightward) / 200.0, 1.0)
                                                    isPullingDown = false
                                                case .undecided:
                                                    break
                                                }

                                                // 진행도 55% 도달 시 임계값 햅틱 (1회만)
                                                if trashProgress > 0.55 && !hapticThresholdTriggered {
                                                    hapticThresholdTriggered = true
                                                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                                } else if trashProgress <= 0.55 {
                                                    hapticThresholdTriggered = false
                                                }
                                            }
                                            .onEnded(handleGesture)
                                    )
                            )
                            // 손으로 밀기 어려운 사람을 위한 VoiceOver 동작 (위로 밀기·아래로 밀기·좌우와 같은 일)
                            .accessibilityElement()
                            .accessibilityLabel(cardAccessibilityLabel)
                            .accessibilityHint("위로 쓸어 올리면 휴지통, 아래로 내리면 즐겨찾기입니다. 동작 메뉴에서도 고를 수 있어요.")
                            .accessibilityAction(named: isInTrash ? "휴지통에서 꺼내기" : "휴지통으로") {
                                if isInTrash { takeOutOfTrash() } else { flyToTrash() }
                            }
                            .accessibilityAction(named: isImportant ? "즐겨찾기 해제" : "즐겨찾기") { toggleFavorite() }
                            .accessibilityAction(named: "다음 사진") { changePhoto(next: true) }
                            .accessibilityAction(named: "이전 사진") { changePhoto(next: false) }
                    } else if failedIndices.contains(currentIndex) {
                        // 불러오지 못한 사진에서 멈추지 않도록 — 넘겨서 계속 정리할 수 있게
                        VStack(spacing: 14) {
                            Image(systemName: "icloud.slash")
                                .font(.system(size: 40, weight: .light))
                                .foregroundStyle(AppTheme.textSecondary)
                            Text("이 사진을 불러올 수 없어요")
                                .font(AppTheme.Typography.headline)
                                .foregroundStyle(AppTheme.textPrimary)
                            Text("인터넷 연결을 확인하거나 다음 사진으로 넘어가세요")
                                .font(AppTheme.Typography.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                                .multilineTextAlignment(.center)
                            HStack(spacing: 12) {
                                Button("이전") { changePhoto(next: false) }
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .disabled(currentIndex == 0)
                                Button("다음 사진") { changePhoto(next: true) }
                                    .buttonStyle(.borderedProminent)
                                    .tint(AppTheme.accent)
                                    .foregroundStyle(AppTheme.onAccent)
                            }
                            .font(AppTheme.Typography.body.weight(.medium))
                            .padding(.top, 4)
                        }
                        .padding(.horizontal, 24)
                        .frame(minWidth: 0, maxWidth: 340, minHeight: 0, maxHeight: 500)
                        .background(
                            RoundedRectangle(cornerRadius: AppTheme.Radius.cleanCard, style: .continuous)
                                .fill(AppTheme.card)
                        )
                    } else {
                        ProgressView().tint(AppTheme.textSecondary)
                    }
                }
                // 카드 원위치 중심 캡처 (offset/scale은 렌더 변환이라 layout frame은 고정)
                .background(
                    GeometryReader { geo in
                        Color.clear
                            .onAppear {
                                let f = geo.frame(in: .global)
                                cardRestCenter = CGPoint(x: f.midX, y: f.midY)
                            }
                    }
                )
                // 화면이 작으면 카드가 줄어들고, 안내·앨범 줄은 카드에 겹치지 않고 그대로 남는다
                .layoutPriority(1)

                Spacer(minLength: 12)

                // 하단: 조작 안내 + 앨범에 넣기
                VStack(spacing: 12) {
                    Group {
                        if isInTrash {
                            HStack(spacing: 4) {
                                Image(systemName: "trash.fill").foregroundStyle(AppTheme.destructive)
                                Text("휴지통에 넣은 사진이에요")
                                Button(action: takeOutOfTrash) {
                                    Text("꺼내기")
                                        .fontWeight(.bold)
                                        .foregroundStyle(AppTheme.accent)
                                        .padding(.horizontal, 8)
                                        .frame(minHeight: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.press)
                                .disabled(isTransitioning)
                            }
                        } else {
                            Text("위로 밀면 휴지통 · 아래로 밀면 즐겨찾기 · 좌우로 넘기기")
                                .multilineTextAlignment(.center)
                                .accessibilityHidden(true)  // 카드의 VoiceOver 힌트가 같은 내용을 알려 준다
                        }
                    }
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(minHeight: 44)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("앨범에 넣기")
                            .font(AppTheme.Typography.caption)
                            .foregroundStyle(AppTheme.textTertiary)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(userAlbums, id: \.localIdentifier) { album in
                                    Button {
                                        addCurrentPhoto(to: album)
                                    } label: {
                                        albumChip(title: album.localizedTitle ?? "앨범",
                                                  isLastUsed: album.localIdentifier == lastUsedAlbum?.localIdentifier)
                                    }
                                    .buttonStyle(.press)
                                    .onDrag {
                                        // 드래그 시작
                                        self.draggedAlbum = album
                                        return NSItemProvider(object: album.localIdentifier as NSString)
                                    }
                                    .onDrop(of: [.text], delegate: AlbumDropDelegate(
                                        album: album,
                                        albums: $userAlbums,
                                        draggedAlbum: $draggedAlbum
                                    ))
                                }

                                Button {
                                    presentAddToAlbumPrompt()
                                } label: {
                                    Image(systemName: "plus")
                                        .font(.system(size: 17, weight: .medium))
                                        .foregroundStyle(AppTheme.textSecondary)
                                        .frame(width: 44, height: 44)
                                        .background(
                                            RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous)
                                                .fill(AppTheme.card)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous)
                                                .stroke(AppTheme.hairline, lineWidth: 1)
                                        )
                                }
                                .buttonStyle(.press)
                                .accessibilityLabel("새 앨범에 넣기")
                            }
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 20)
            }
            // 안내 줄 자리에 떠서 앨범 버튼을 가리지 않는다
            .toastHost(bottom: 100)
            } // else (photos not empty)
        }
        .alert("앨범에 추가", isPresented: $showAddToAlbumAlert) {
            TextField("앨범 이름", text: $tempAlbumName)
            Button("취소", role: .cancel) {}
            Button("추가") {
                let name = tempAlbumName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, photos.indices.contains(currentIndex) else { return }
                let asset = photos[currentIndex]
                photoManager.fetchOrCreateAlbum(named: name) { collection in
                    guard let collection = collection else {
                        ToastCenter.shared.show("앨범을 만들지 못했습니다", isFailure: true)
                        return
                    }
                    if !self.userAlbums.contains(where: { $0.localIdentifier == collection.localIdentifier }) {
                        self.userAlbums.insert(collection, at: 0)
                    }
                    add(asset, to: collection)
                }
            }
        } message: {
            Text("앨범명을 입력하세요")
        }
        .sheet(isPresented: $showShareSheet) {
            ShareSheet(items: shareItems)
        }
        .onAppear {
            print("ZAKAR Log: CleanUpView onAppear - currentIndex: \(currentIndex), photos.count: \(photos.count)")
            
            // 약간의 지연 후 이미지 로드 (SwiftUI 초기화 대기)
            Task {
                try? await Task.sleep(nanoseconds: 50_000_000)
                print("ZAKAR Log: Starting initial image load after delay")
                self.loadImgWithPreview(at: self.currentIndex)
                self.preloadAdjacent(around: self.currentIndex)
                self.updateStarStatus()
                self.fetchUserAlbums()
                
                // 타임아웃 체크: 2초 후에도 이미지가 없으면 재시도
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if self.currentUIImage == nil {
                    print("ZAKAR Log: Image load timeout! Retrying...")
                    self.loadImgWithPreview(at: self.currentIndex)
                }
            }
        }
        .onChange(of: currentIndex) { _, newIndex in
            print("ZAKAR Log: currentIndex changed to \(newIndex)")
            // 인덱스가 변경될 때도 동일한 로직 적용
            if imageCache[newIndex] == nil && currentUIImage == nil {
                loadImgWithPreview(at: newIndex)
                preloadAdjacent(around: newIndex)
            }
            updateStarStatus()
        }
    } // body

    // MARK: - 드래그 피드백 계산

    /// 릴리즈 시 카드가 날아갈 목적지: 실제 헤더 휴지통 버튼 중심
    /// (좌표 캡처 전이면 우상단 근사값으로 폴백)
    private var flyTargetOffset: CGSize {
        guard trashButtonCenter != .zero, cardRestCenter != .zero else {
            return CGSize(width: 150, height: -330)
        }
        return CGSize(width: trashButtonCenter.x - cardRestCenter.x,
                      height: trashButtonCenter.y - cardRestCenter.y)
    }

    /// 휴지통 레일에서 옆으로 벗어난 움직임을 얼마나 남길지 (0 = 레일에 고정, 1 = 손가락 그대로)
    private static let trashRailSideFollow: CGFloat = 0.3
    /// 레일 옆으로 벗어날 수 있는 최대 거리 (pt)
    private static let trashRailMaxSide: CGFloat = 36

    /// 휴지통 방향 드래그를 카드 중심 → 휴지통 버튼 직선(레일)에 붙인다.
    /// 손가락 이동을 레일 방향 성분과 옆 성분으로 나눠, 레일 방향은 그대로 두고 옆 성분만 줄인다.
    private func railedTrashOffset(h: CGFloat, v: CGFloat) -> CGSize {
        let target = flyTargetOffset
        let length = sqrt(target.width * target.width + target.height * target.height)
        guard length > 1 else { return CGSize(width: h, height: v) }
        let ux = target.width / length, uy = target.height / length
        let along = h * ux + v * uy                     // 레일 방향 (휴지통 쪽 +)
        let sideX = h - along * ux, sideY = v - along * uy
        let sideLength = sqrt(sideX * sideX + sideY * sideY)
        let keptSide = min(sideLength * Self.trashRailSideFollow, Self.trashRailMaxSide)
        let sideScale = sideLength > 0 ? keptSide / sideLength : 0
        return CGSize(width: along * ux + sideX * sideScale,
                      height: along * uy + sideY * sideScale)
    }

    /// 현재 카드의 실제 스케일
    /// 드래그 중엔 진행도에 따라 살짝만 축소(들어올린 느낌), 흡입 애니메이션은 imageScale이 담당
    private var cardScaleEffect: CGFloat {
        let trashShrink: CGFloat = 1.0 - trashProgress * 0.12
        return imageScale * trashShrink * (isPullingDown ? 0.95 : 1.0) * currentZoom * totalZoom
    }

    /// 휴지통 방향 진행 시 던지는 듯한 시계방향 기울기
    private var dragRotation: Double {
        guard trashProgress > 0, !reduceMotion else { return 0 }
        return Double(trashProgress) * 14.0
    }

    /// 진행도 55% 이상이면 휴지통 임계값 도달
    private var isTrashThreshold: Bool {
        trashProgress > 0.55
    }

    /// 즐겨찾기 방향 임계값 도달 여부 (수직 의도 확정 후에만)
    private var isFavoriteThreshold: Bool {
        dragIntent == .vertical && offset.height > 100
    }

    /// 드래그 의도에 따른 카드 테두리 색 — 휴지통 쪽은 삭제 색, 즐겨찾기 쪽은 골드, 평소엔 옅은 선
    private var cardBorderColor: Color {
        if isInTrash && !isTransitioning { return AppTheme.destructive.opacity(0.8) }
        if trashProgress > 0 {
            return AppTheme.destructive.opacity(0.15 + trashProgress * 0.65)
        }
        let v = offset.height
        if dragIntent == .vertical && v > 20 {
            let progress = min(v / 100.0, 1.0)
            return AppTheme.accent.opacity(0.15 + progress * 0.65)
        }
        return AppTheme.hairline
    }

    /// 임계 거리에 닿았을 때 카드 위에 뜨는 원형 표시 (휴지통·즐겨찾기)
    private func thresholdBadge(systemName: String, fill: Color, ink: Color, isOn: Bool) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 40, weight: .semibold))
            .foregroundStyle(ink)
            .padding(18)
            .background(Circle().fill(fill))
            .opacity(isOn ? 1.0 : 0.0)
            .scaleEffect(isOn ? 1.0 : 0.5)
            .animation(AppTheme.Motion.quick, value: isOn)
            .id(currentIndex)  // 사라지는 움직임이 다음 사진 위로 이어지지 않게 한다
    }

    /// 앨범 버튼 — 마지막에 넣은 앨범만 골드로 표시
    private func albumChip(title: String, isLastUsed: Bool) -> some View {
        Text(title)
            .font(AppTheme.Typography.body.weight(.medium))
            .lineLimit(1)
            .foregroundStyle(isLastUsed ? AppTheme.accent : AppTheme.textPrimary)
            .padding(.horizontal, 16)
            .frame(height: 44)
            .background(
                RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous)
                    .fill(isLastUsed ? AppTheme.accent.opacity(0.12) : AppTheme.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous)
                    .stroke(isLastUsed ? AppTheme.accent.opacity(0.55) : AppTheme.hairline, lineWidth: 1)
            )
    }

    // MARK: - 방향 힌트 아이콘 (카드 뒤 배경)
    // 휴지통 힌트는 실제 헤더 버튼이 진행도에 반응하므로 별도 아이콘 없음
    private var guideIcons: some View {
        Group {
            // 아래 방향 힌트
            Image(systemName: "heart.circle.fill")
                .font(.system(size: 52))
                .foregroundStyle(AppTheme.accent)
                .opacity({
                    if isFavoriteThreshold { return 0.65 }
                    if dragIntent == .vertical && offset.height > 25 { return 0.25 }
                    return 0
                }())
                .scaleEffect(isFavoriteThreshold ? 1.15 : 1.0)
                .offset(y: 260)
                .animation(AppTheme.Motion.quick, value: isFavoriteThreshold)
        }
    }

    private func handleGesture(_ gesture: DragGesture.Value) {
        guard !isTransitioning else { dragIntent = .undecided; return }
        hapticThresholdTriggered = false
        let intent = dragIntent
        dragIntent = .undecided

        let h = gesture.translation.width
        let v = gesture.translation.height

        switch intent {
        case .trash:
            // 느린 드래그: trashProgress 기반 확정
            // 빠른 플릭: predictedEnd로 추정 progress 계산 후 max 적용
            let pUp    = max(0, -gesture.predictedEndTranslation.height)
            let pRight = max(0, gesture.predictedEndTranslation.width) * 0.4
            let predictedProgress = min((pUp + pRight) / 200.0, 1.0)
            let effectiveProgress = max(trashProgress, predictedProgress)

            if effectiveProgress > 0.42 {
                flyToTrash(velocity: gesture.velocity)
            } else {
                resetPosition()
            }

        case .horizontal:
            // 좌/우: 정확한 수평 임계값 판단
            if h < -80 {
                changePhoto(next: true)
            } else if h > 80 {
                changePhoto(next: false)
            } else {
                resetPosition()
            }

        case .vertical:
            // 아래: 즐겨찾기 임계값 판단
            if v > 100 {
                toggleFavorite()
                resetPosition()
            } else {
                resetPosition()
            }

        case .undecided:
            resetPosition()
        }
    }

    // ... [중략: changePhoto, resetPosition, loadImg, updateStarStatus, formatDate 로직은 동일] ...
    
    private func changePhoto(next: Bool) {
        // 다음 인덱스 계산
        let nextIndex: Int
        if next {
            guard currentIndex < photos.count - 1 else {
                isTransitioning = false
                if let onFinish = onFinishGroup { onFinish() } else { isPresented = false }
                return
            }
            nextIndex = currentIndex + 1
        } else {
            guard currentIndex > 0 else { isTransitioning = false; return }
            nextIndex = currentIndex - 1
        }

        // 캐시에 다음 사진이 있으면 뒤에서 나타나는 카드로 미리 표시
        if let cached = imageCache[nextIndex] {
            nextCardUIImage = cached
            nextCardScale = restScale
            nextCardOpacity = 0.6
            nextCardVisible = true
        }

        // 현재 카드 퇴장 + 뒤 카드 등장 동시 애니메이션
        withAnimation(.easeIn(duration: 0.18)) {
            imageOpacity = 0.0
            imageScale = reduceMotion ? 1 : 0.85
            if nextCardVisible {
                nextCardScale = 1.0
                nextCardOpacity = 1.0
            }
        }

        Task {
            try? await Task.sleep(nanoseconds: 180_000_000)
            await MainActor.run { commitPhoto(at: nextIndex) }
        }
    }

    /// 다음 사진을 현재 카드로 확정한다. 뒤에서 올라온 카드가 있으면 그 자리 그대로 이어받는다.
    private func commitPhoto(at nextIndex: Int) {
        currentIndex = nextIndex

        if let cached = imageCache[currentIndex] {
            currentUIImage = cached
        } else {
            currentUIImage = nil
            loadImgWithPreview(at: currentIndex)
        }
        preloadAdjacent(around: currentIndex)
        updateStarStatus()
        isTransitioning = false   // 다음 카드가 자리 잡았으니 다시 입력을 받는다

        // 다음 카드 오버레이 해제
        nextCardVisible = false
        nextCardUIImage = nil
        nextCardScale = 0.88
        nextCardOpacity = 0.6

        // 위치/의도 리셋 (애니메이션 없이 즉시)
        offset = .zero
        isPullingDown = false
        dragIntent = .undecided
        currentZoom = 1.0
        totalZoom = 1.0

        if currentUIImage != nil {
            // 캐시 히트: 오버레이 카드가 이미 등장 애니메이션을 마치고 완전히 보이는 상태.
            // 메인 카드가 opacity 0에서 다시 페이드인하면 같은 사진이
            // "나타남→꺼짐→재등장"으로 깜빡이므로, 그대로 이어받는다.
            imageOpacity = 1.0
            imageScale = 1.0
        } else {
            // 로딩 대기: 빈 상태로 페이드인하지 않고,
            // 이미지 도착 시점에 loadImgWithPreview가 등장 애니메이션을 실행
            imageOpacity = 0.0
            imageScale = restScale
        }
    }

    /// 기다리는 다음 카드의 크기 — '동작 줄이기'에서는 커지지 않고 흐려지며 나타난다
    private var restScale: CGFloat { reduceMotion ? 1 : 0.88 }

    private func resetPosition() {
        dragIntent = .undecided
        // trashProgress → 0 도 spring으로 부드럽게 복귀 (포물선 역방향)
        withAnimation(AppTheme.Motion.cardMove) {
            trashProgress = 0.0
            offset = .zero
            isPullingDown = false
            currentZoom = 1.0
            totalZoom = 1.0
        }
    }

    // MARK: - 제스처 확정 애니메이션

    /// 휴지통 확정: 손을 뗀 지점에서 플릭 속도를 이어받아
    /// 실제 헤더 휴지통 버튼으로 빨려 들어가며 축소
    private func flyToTrash(velocity: CGSize = .zero) {
        guard photos.indices.contains(currentIndex), !isTransitioning else { return }
        // 손을 뗀 순간의 사진을 기억한다 — 0.34초 뒤의 "현재 사진"은 그사이 바뀌어 있을 수 있다
        let asset = photos[currentIndex]
        isTransitioning = true
        // 릴리즈 순간: 가벼운 시작 햅틱
        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        let target = flyTargetOffset

        // 손을 뗀 순간의 플릭 속도를 목적지 방향 성분으로 투영해
        // 스프링 초기 속도로 전달 → 던진 기세 그대로 날아감
        let dx = target.width - offset.width
        let dy = target.height - offset.height
        let distance = max(sqrt(dx * dx + dy * dy), 1)
        let velocityAlongPath = max(0, (velocity.width * dx + velocity.height * dy) / distance)
        // interpolatingSpring의 initialVelocity는 (초당 이동량 / 전체 거리) 정규화 단위
        let initialVelocity = min(velocityAlongPath / distance, 10)

        // 날아가는 동안 다음 사진이 뒤에서 함께 올라온다 — 다 들어간 뒤에 나오던 0.18초 빈틈을 없앤다
        // (미리 불러온 사진이 있을 때만. 없으면 예전처럼 도착 뒤 넘김)
        let thrownIndex = currentIndex
        let nextIndex = currentIndex + 1
        let nextRises = photos.indices.contains(nextIndex) && imageCache[nextIndex] != nil
        if nextRises, let cached = imageCache[nextIndex] {
            nextCardUIImage = cached
            nextCardScale = reduceMotion ? 1 : 0.94
            nextCardOpacity = 0.7
            nextCardVisible = true
            withAnimation(AppTheme.Motion.cardMove) {
                nextCardScale = 1.0
                nextCardOpacity = 1.0
            }
        }

        if reduceMotion {
            withAnimation(.easeOut(duration: 0.2)) { imageOpacity = 0 }
        } else {
            withAnimation(AppTheme.Motion.flyToTrash(initialVelocity: initialVelocity)) {
                offset = target
                trashProgress = 1.0
                imageScale = 0.05
            }
            // 이동 후반부에 페이드아웃 (버튼 안으로 사라지는 느낌)
            withAnimation(.easeIn(duration: 0.15).delay(0.18)) {
                imageOpacity = 0
            }
        }

        Task {
            try? await Task.sleep(for: AppTheme.Motion.flyToTrashArrival)
            await MainActor.run {
                // 도착 순간: 묵직한 햅틱 + trashAlbum 증가로 버튼 팝 애니메이션 발동
                UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
                if !trashAlbum.contains(where: { $0.localIdentifier == asset.localIdentifier }) {
                    trashAlbum.append(asset)
                    ToastCenter.shared.show("휴지통으로 옮겼어요", actionTitle: "되돌리기") { undoTrash(asset, at: thrownIndex) }
                } else {
                    ToastCenter.shared.show("이미 휴지통에 있는 사진이에요")
                }
                // 상태 초기화 후 다음 사진으로
                trashProgress = 0.0
                imageScale = 1.0
                offset = .zero
                if nextRises {
                    commitPhoto(at: nextIndex)
                } else {
                    changePhoto(next: true)
                }
            }
        }
    }

    private var isInTrash: Bool {
        guard photos.indices.contains(currentIndex) else { return false }
        let id = photos[currentIndex].localIdentifier
        return trashAlbum.contains { $0.localIdentifier == id }
    }

    private func takeOutOfTrash() {
        guard photos.indices.contains(currentIndex), !isTransitioning else { return }
        let id = photos[currentIndex].localIdentifier
        trashAlbum.removeAll { $0.localIdentifier == id }
        ToastCenter.shared.show("휴지통에서 꺼냈어요")
    }

    /// 휴지통에서 꺼내고 그 사진으로 돌아간다 — 휴지통 버튼에서 카드 자리로 되돌아 나온다.
    /// 그룹이 끝나 이 화면이 이미 닫혔다면 휴지통에서 꺼내기만 한다.
    private func undoTrash(_ asset: PHAsset, at index: Int) {
        trashAlbum.removeAll { $0.localIdentifier == asset.localIdentifier }
        ToastCenter.shared.show("되돌렸어요")
        guard isPresented, photos.indices.contains(index), !isTransitioning else { return }

        commitPhoto(at: index)
        guard currentUIImage != nil else { return }  // 아직 불러오는 중이면 도착할 때 나타난다
        isTransitioning = true
        imageOpacity = 0
        if !reduceMotion {
            offset = flyTargetOffset
            imageScale = 0.05
        }
        Task {
            try? await Task.sleep(for: .milliseconds(30))  // 시작 위치가 먼저 그려지게 한다
            withAnimation(AppTheme.Motion.cardMove) {
                offset = .zero
                imageScale = 1
                imageOpacity = 1
            }
            try? await Task.sleep(for: .milliseconds(300))
            isTransitioning = false
        }
    }

    /// 즐겨찾기 확정: 아래로 가속하며 사라졌다가 제자리에서 페이드인
    private func flyToFavorite() {
        guard photos.indices.contains(currentIndex) else { return }
        // 유지 확정 햅틱 (soft)
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()

        withAnimation(.easeIn(duration: 0.22)) {
            offset = CGSize(width: 0, height: 700)
            imageOpacity = 0
        }

        Task {
            try? await Task.sleep(nanoseconds: 210_000_000)
            await MainActor.run {
                toggleFavorite()
                // 같은 사진 유지: 위치 리셋 후 fade in
                offset = .zero
                withAnimation(AppTheme.Motion.cardMove) {
                    imageOpacity = 1.0
                }
            }
        }
    }

    // MARK: - 이미지 로딩 (2단계: 저해상도 즉시 → 고해상도 교체)

    /// 현재 인덱스 사진을 로드합니다.
    /// 1단계: 썸네일(400px) 즉시 표시 → 2단계: 전체 해상도로 교체
    private func loadImgWithPreview(at index: Int) {
        guard photos.indices.contains(index) else { 
            print("ZAKAR Log: loadImgWithPreview - index \(index) out of range")
            return 
        }
        let asset = photos[index]
        print("ZAKAR Log: loadImgWithPreview - Loading index \(index), localIdentifier: \(asset.localIdentifier)")

        // 캐시 히트 시 즉시 반환
        if let cached = imageCache[index] {
            print("ZAKAR Log: loadImgWithPreview - Cache hit for index \(index)")
            if index == currentIndex {
                currentUIImage = cached
                if imageOpacity == 0 {
                    withAnimation(AppTheme.Motion.cardMove) {
                        imageOpacity = 1.0
                        imageScale = 1.0
                    }
                }
            }
            return
        }
        
        print("ZAKAR Log: loadImgWithPreview - Requesting image for index \(index)")

        // opportunistic 한 번으로 저화질 프리뷰 → 최종 고화질까지 순차 배달됨.
        // (기존에는 같은 크기로 highQualityFormat을 한 번 더 요청해 화면 교체가
        //  한 번 더 일어났음 — 중복 요청 제거)
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.isNetworkAccessAllowed = true
        options.isSynchronous = false
        options.resizeMode = .exact  // 정확한 리사이징으로 품질 향상

        let reqID = PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: 340 * displayScale, height: 500 * displayScale),  // 표시 크기에 맞춤
            contentMode: .aspectFit,
            options: options
        ) { img, info in
            if let img = img {
                let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                print("ZAKAR Log: Preview callback - index \(index), isDegraded: \(isDegraded), size: \(img.size)")
                Task { @MainActor in
                    if index == self.currentIndex {
                        // 저화질은 빈 화면일 때만 채우고, 최종본은 항상 반영
                        if self.currentUIImage == nil || !isDegraded {
                            self.currentUIImage = img
                        }
                        // 로딩을 기다리던 카드: 이미지가 도착한 시점에 등장 애니메이션
                        // (advanceToNext가 opacity 0으로 대기시켜 둠)
                        if self.imageOpacity == 0, self.currentUIImage != nil {
                            withAnimation(AppTheme.Motion.cardMove) {
                                self.imageOpacity = 1.0
                                self.imageScale = 1.0
                            }
                        }
                    }
                    // 최종본(isDegraded=false)이면 캐시에 저장 — 현재 위치 근처만 (멀어진 사진은 메모리만 차지)
                    if !isDegraded, abs(index - self.currentIndex) <= Self.cacheRadius {
                        self.imageCache[index] = img
                    }
                    self.failedIndices.remove(index)
                }
            } else {
                print("ZAKAR Log: Preview callback - index \(index), img is nil, info: \(String(describing: info))")
                // 저화질 단계가 아니라 최종 실패일 때만 (취소된 요청은 실패로 보지 않는다)
                let cancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
                if !cancelled {
                    Task { @MainActor in
                        if self.currentUIImage == nil || index != self.currentIndex {
                            self.failedIndices.insert(index)
                            if index == self.currentIndex { self.imageOpacity = 1.0; self.imageScale = 1.0 }
                        }
                    }
                }
            }
        }

        if index == currentIndex { currentRequestID = reqID }
    }

    /// 캐시에 남길 범위 (현재 사진 앞뒤 몇 장). 한 장이 약 6MB라 무제한으로 쌓으면
    /// 수백 장 넘긴 뒤 메모리가 GB 단위로 늘어 iOS가 앱을 강제로 끈다.
    private static let cacheRadius = 3

    /// 현재 인덱스 앞뒤 각 2장을 미리 캐시에 로드합니다. 범위 밖 캐시는 비웁니다.
    private func preloadAdjacent(around index: Int) {
        imageCache = imageCache.filter { abs($0.key - index) <= Self.cacheRadius }
        // 앞 2장, 뒤 2장
        let targets = [index - 2, index - 1, index + 1, index + 2]
        for i in targets where photos.indices.contains(i) && imageCache[i] == nil {
            let asset = photos[i]
            let opts = PHImageRequestOptions()
            opts.deliveryMode = .opportunistic  // 품질 향상
            opts.resizeMode = .exact  // 정확한 리사이징
            opts.isNetworkAccessAllowed = true
            opts.isSynchronous = false
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: 340 * displayScale, height: 500 * displayScale),
                contentMode: .aspectFit,
                options: opts
            ) { img, info in
                guard let img else { return }
                let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if !isDegraded {
                    Task { @MainActor in
                        if abs(i - self.currentIndex) <= Self.cacheRadius { self.imageCache[i] = img }
                    }
                }
            }
        }
    }
    
    private func updateStarStatus() {
        if photos.indices.contains(currentIndex) {
            let asset = photos[currentIndex]
            isImportant = favoriteOverrides[asset.localIdentifier] ?? asset.isFavorite
        }
    }

    /// 화면에 보이는 값(isImportant)의 반대로 정한다 — PHAsset.isFavorite은 불러온 시점 값이라
    /// 그걸 기준으로 뒤집으면 두 번째부터는 해제가 안 된다
    private func toggleFavorite() {
        guard photos.indices.contains(currentIndex) else { return }
        let asset = photos[currentIndex]
        let newValue = !isImportant
        PHPhotoLibrary.shared().performChanges({
            PHAssetChangeRequest(for: asset).isFavorite = newValue
        }) { success, _ in
            if success {
                Task { @MainActor in
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    self.heartBounce += 1
                    self.favoriteOverrides[asset.localIdentifier] = newValue
                    if self.photos.indices.contains(self.currentIndex),
                       self.photos[self.currentIndex].localIdentifier == asset.localIdentifier {
                        self.isImportant = newValue
                    }
                }
            } else {
                Task { @MainActor in
                    ToastCenter.shared.show("즐겨찾기를 바꾸지 못했습니다", isFailure: true)
                }
            }
        }
    }

    /// 화면이 다시 그려질 때마다(카드를 끄는 동안 매 프레임) 새로 만들지 않도록 하나만 쓴다
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy년 MM월 dd일"
        return formatter
    }()

    private func formatDate(_ date: Date) -> String {
        Self.dateFormatter.string(from: date)
    }

    private var cardAccessibilityLabel: String {
        var parts = ["사진 \(currentIndex + 1) / \(photos.count)"]
        if photos.indices.contains(currentIndex), let date = photos[currentIndex].creationDate {
            parts.append(formatDate(date))
        }
        if isImportant { parts.append("즐겨찾기") }
        if isInTrash { parts.append("휴지통에 있음") }
        return parts.joined(separator: ", ")
    }
    
    // MARK: - Add to Album Flow

    private func presentAddToAlbumPrompt() {
        tempAlbumName = ""
        showAddToAlbumAlert = true
    }
    
    private func addCurrentPhotoToLastAlbum() {
        guard let album = lastUsedAlbum, photos.indices.contains(currentIndex), !isTransitioning else { return }
        let asset = photos[currentIndex]
        photoManager.addAssets([asset], toAlbum: album) { success in
            if success {
                Task { @MainActor in
                    self.changePhoto(next: true)
                }
            }
        }
    }
    
    private func fetchUserAlbums() {
        var result: [PHAssetCollection] = []
        let collections = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
        collections.enumerateObjects { collection, _, _ in
            result.append(collection)
        }
        self.userAlbums = result
    }
    
    private func addCurrentPhoto(to album: PHAssetCollection) {
        guard photos.indices.contains(currentIndex), !isTransitioning else { return }
        add(photos[currentIndex], to: album)
    }

    private func add(_ asset: PHAsset, to album: PHAssetCollection) {
        let name = album.localizedTitle ?? "앨범"
        photoManager.addAssets([asset], toAlbum: album) { success in
            guard success else {
                ToastCenter.shared.show("'\(name)' 앨범에 넣지 못했습니다", isFailure: true)
                return
            }
            self.lastUsedAlbum = album
            ToastCenter.shared.show("'\(name)' 앨범에 넣었어요")
            // 넣는 사이 다른 사진으로 넘어갔으면 한 장 더 넘기지 않는다
            guard !self.isTransitioning, self.photos.indices.contains(self.currentIndex),
                  self.photos[self.currentIndex].localIdentifier == asset.localIdentifier else { return }
            self.changePhoto(next: true)
        }
    }
    
    // MARK: - Share Sheet Helpers

    private func buildFileName(original: String, albumName: String?, createdAt: Date?) -> String {
        let df = DateFormatter(); df.dateFormat = "yyyyMMdd"
        let stamp = (createdAt != nil) ? df.string(from: createdAt!) : df.string(from: Date())
        let base = (original as NSString).deletingPathExtension
        let ext = ((original as NSString).pathExtension.isEmpty ? "jpg" : (original as NSString).pathExtension)
        let album = (lastUsedAlbum?.localizedTitle ?? "Album").replacingOccurrences(of: " ", with: "_")
        return "\(album)_\(stamp)_\(base).\(ext)"
    }

    private func exportCurrentPhotoForSharing() async {
        guard photos.indices.contains(currentIndex) else { return }
        let asset = photos[currentIndex]
        let opts = PHImageRequestOptions()
        opts.isNetworkAccessAllowed = true
        opts.deliveryMode = .highQualityFormat
        let exportedURL: URL? = await withCheckedContinuation { (cont: CheckedContinuation<URL?, Never>) in
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: opts) { data, uti, _, info in
                guard let data = data else { cont.resume(returning: nil); return }
                let original = (info?["PHImageFileURLKey"] as? URL)?.lastPathComponent ?? "photo.jpg"
                let fileName = self.buildFileName(original: original, albumName: self.lastUsedAlbum?.localizedTitle, createdAt: asset.creationDate)
                let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
                do {
                    try data.write(to: tmpURL, options: .atomic)
                    cont.resume(returning: tmpURL)
                } catch {
                    print("Export write error: \(error)")
                    cont.resume(returning: nil)
                }
            }
        }
        // @State writes must happen on the main actor; after await we're back on the caller's context
        if let url = exportedURL {
            self.shareItems = [url]
            self.showShareSheet = true
        } else {
            ToastCenter.shared.show("사진을 꺼내지 못했습니다. 인터넷 연결을 확인해 주세요.", isFailure: true)
        }
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - 앨범 드래그 앤 드롭 Delegate
struct AlbumDropDelegate: DropDelegate {
    let album: PHAssetCollection
    @Binding var albums: [PHAssetCollection]
    @Binding var draggedAlbum: PHAssetCollection?
    
    func performDrop(info: DropInfo) -> Bool {
        draggedAlbum = nil
        return true
    }
    
    func dropEntered(info: DropInfo) {
        guard let draggedAlbum = draggedAlbum,
              draggedAlbum.localIdentifier != album.localIdentifier,
              let from = albums.firstIndex(where: { $0.localIdentifier == draggedAlbum.localIdentifier }),
              let to = albums.firstIndex(where: { $0.localIdentifier == album.localIdentifier })
        else { return }
        
        withAnimation {
            albums.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        }
    }
}
