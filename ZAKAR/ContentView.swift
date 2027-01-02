import SwiftUI
import Photos

struct ContentView: View {
    @EnvironmentObject private var photoManager: PhotoManager
    @State private var selectedTab = 0
    
    // Optional filters for year/month navigation
    private let filterYear: Int?
    private let filterMonth: Int?
    
    private let initialTabParam: Int
    
    @State private var showTrashView = false
    @State private var isCleanModeActive = false
    @State private var selectedPhotosForClean: [PHAsset] = []
    @State private var startPosition: Int = 0
    @State private var currentGroupIndex: Int = 0
    @State private var cleanModeID = UUID()  // fullScreenCover 강제 재생성용
    /// 유사 그룹에서 연 정리인지 — 모든 사진에서 연 정리는 끝에 닿으면 그냥 닫혀야 한다
    @State private var isGroupCleanMode = false
    @State private var pendingCleanModeRetry: (photoIndex: Int, groupIndex: Int?)? = nil  // 재시도용

    @State private var showCreateAlbumSheet = false
    @State private var newAlbumName: String = ""
    
    @State private var showTutorialOverlay = false
    @State private var showAutoCleanDialog = false
    /// '대표만 남기기' 결과 안내 — 끝났는지, 몇 장이 휴지통으로 갔는지 알려 준다
    @State private var autoCleanResult: (kept: Int, removed: Int)?
    /// 처음 나타날 때만 시작 탭을 맞춘다 — 정리 화면을 닫을 때마다 onAppear가 다시 불려 보던 탭이 바뀌던 문제
    @State private var didSetInitialTab = false

    // 스크롤 방향 썸네일 프리페치 — 그리드와 유사 리스트는 썸네일 크기가 달라
    // (캐시 키가 targetSize를 포함) 각각 독립 인스턴스를 쓴다
    @Environment(\.displayScale) private var displayScale
    @StateObject private var gridPrefetcher = ThumbnailPrefetcher()
    @StateObject private var groupPrefetcher = ThumbnailPrefetcher()

    init(initialTab: Int = 0, year: Int? = nil, month: Int? = nil) {
        self._selectedTab = State(initialValue: initialTab)
        self.filterYear = year
        self.filterMonth = month
        self.initialTabParam = initialTab
    }
    
    @ViewBuilder
    private var mainContent: some View {
        if photoManager.isAccessDenied {
            PhotoAccessNotice().frame(maxHeight: .infinity)
        } else if photoManager.isLoadingList {
            loadingView
        } else {
            ScrollView {
                Color.clear.frame(height: 10)
                
                if selectedTab == 0 {
                    similarPhotosContent
                } else {
                    allPhotosContent
                }
            }
        }
    }
    
    @ViewBuilder
    private var loadingView: some View {
        VStack(spacing: 12) {
            ProgressView().tint(AppTheme.textSecondary)
            Text("사진 목록 불러오는 중...")
                .font(AppTheme.Typography.caption)
                .foregroundStyle(AppTheme.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    
    @ViewBuilder
    private var similarPhotosContent: some View {
        if photoManager.isAnalyzing {
            HStack(spacing: 8) {
                ProgressView().tint(AppTheme.textSecondary)
                Text("유사 사진 분석 중...")
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            .padding(.bottom, 8)
        }
        
        if photoManager.groupedPhotos.isEmpty && !photoManager.isAnalyzing {
            VStack(spacing: 10) {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(AppTheme.accent)
                Text("유사 사진이 없습니다")
                    .font(AppTheme.Typography.body)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(40)
        } else {
            similarGroupsList
        }
    }
    
    @ViewBuilder
    private var similarGroupsList: some View {
        let snapshot = photoManager.groupedPhotos
        LazyVStack(spacing: 12) {
            ForEach(Array(snapshot.enumerated()), id: \.element.first?.localIdentifier) { groupIndex, group in
                SimilarityGroupRow(group: group) { photoIndex in
                    openCleanMode(at: photoIndex, groupIndex: groupIndex)
                }
                // 행 단위 프리페치 — 앞쪽 그룹들의 썸네일을 평탄화해 미리 디코드
                .onAppear {
                    groupPrefetcher.update(
                        window: ThumbnailPrefetcher.groupWindow(snapshot, around: groupIndex),
                        size: ThumbnailCache.rowSize,
                        scale: displayScale
                    )
                }
            }
        }
        .padding(.horizontal)
        // 아래 '대표만 남기고 정리' 버튼에 마지막 그룹이 가리지 않도록
        .padding(.bottom, 84)
        // 재분석으로 그룹 목록이 교체되면 이전 목록 기준 캐싱을 버린다
        .onChange(of: snapshot.count) { _, _ in groupPrefetcher.stopAll() }
        .onDisappear { groupPrefetcher.stopAll() }
    }
    
    @ViewBuilder
    private var allPhotosContent: some View {
        if photoManager.allPhotos.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(AppTheme.textTertiary)
                Text("사진이 없습니다")
                    .font(AppTheme.Typography.body)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(40)
        } else {
            photoGrid
        }
    }
    
    private var photoGrid: some View {
        let snapshot = photoManager.allPhotos
        // id를 offset(위치)이 아닌 localIdentifier(사진 고유값)로 지정해야
        // 필터 변경/삭제로 목록이 바뀔 때 셀이 이전 사진을 재사용하지 않음
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 2)], spacing: 2) {
            ForEach(Array(snapshot.enumerated()), id: \.element.localIdentifier) { photoIndex, asset in
                Button {
                    openCleanMode(at: photoIndex, groupIndex: nil)
                } label: {
                    // 셀 단위 소프트 그림자 금지 — 셀마다 오프스크린 렌더링을 강제해
                    // 그리드 스크롤 프레임 드랍의 주범 (2pt 간격이라 시각 효과도 미미)
                    AssetThumbnail(asset: asset, size: ThumbnailCache.gridSize)
                        .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.photo, style: .continuous))
                }
                .buttonStyle(.pressPhoto)
                .accessibilityLabel(asset.spokenName)
                // 이 셀이 보이면 스크롤 방향 앞쪽 썸네일을 미리 디코드해둔다
                .onAppear {
                    gridPrefetcher.update(
                        window: ThumbnailPrefetcher.window(snapshot, around: photoIndex),
                        size: ThumbnailCache.gridSize,
                        scale: displayScale
                    )
                }
            }
        }
        // 월별 필터 변경 등으로 목록이 교체되면 이전 목록 기준 캐싱을 버린다
        .onChange(of: snapshot.count) { _, _ in gridPrefetcher.stopAll() }
        .onDisappear { gridPrefetcher.stopAll() }
    }

    var body: some View {
        ZStack {
                AppTheme.background.ignoresSafeArea()

                // 바깥 유리 패널 없이 바탕 위에 바로 — 카드는 그룹 한 겹만
                VStack(spacing: 0) {
                    mainContent
                }
                
                if showTutorialOverlay {
                    Color.black.opacity(0.6).ignoresSafeArea()
                        .overlay(
                            VStack(spacing: 16) {
                                Text("유사 사진 정리 튜토리얼")
                                    .font(AppTheme.Typography.headline.weight(.bold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text("위로 밀면 휴지통 · 아래로 밀면 즐겨찾기 · 좌우로 넘기기")
                                    .font(AppTheme.Typography.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .multilineTextAlignment(.center)
                                Button {
                                    withAnimation(AppTheme.Motion.quick) { showTutorialOverlay = false }
                                } label: {
                                    Text("알겠어요")
                                        .font(AppTheme.Typography.headline.weight(.bold))
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 52)
                                        .background(AppTheme.accent)
                                        .foregroundStyle(AppTheme.onAccent)
                                        .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous))
                                }
                                .accessibilityLabel("튜토리얼 닫기")
                            }
                            .padding(20)
                            .background(RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous).fill(AppTheme.elevated))
                            .padding()
                        )
                        .transition(.opacity)
                }
                
                // 플로팅 자동 정리 버튼 (유사 사진 탭에서만 표시)
                if selectedTab == 0 && !photoManager.groupedPhotos.isEmpty && !photoManager.isAnalyzing {
                    VStack {
                        Spacer()
                        
                        Button {
                            showAutoCleanDialog = true
                        } label: {
                            HStack(spacing: 8) {
                                if photoManager.isAutoCleaning {
                                    ProgressView()
                                        .tint(AppTheme.onAccent)
                                        .scaleEffect(0.8)
                                }
                                Text(photoManager.isAutoCleaning ? "대표 사진 고르는 중..." : "대표만 남기고 정리")
                                    .font(AppTheme.Typography.headline.weight(.bold))
                            }
                            .foregroundStyle(AppTheme.onAccent)
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .background(
                                RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous)
                                    .fill(AppTheme.accent)
                            )
                        }
                        .buttonStyle(.press)
                        .padding(.horizontal)
                        .padding(.bottom, 16)
                        .accessibilityLabel("대표 사진만 자동 선택")
                        .disabled(photoManager.isAutoCleaning)
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("보기", selection: $selectedTab) {
                        Text("유사 사진").tag(0)
                        Text("모든 사진").tag(1)
                    }
                    .pickerStyle(SegmentedPickerStyle())
                    .frame(width: 220)
                }
                

                
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showCreateAlbumSheet = true
                    } label: {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 17, weight: .medium))
                            .frame(width: 44, height: 44)
                    }
                    .foregroundStyle(AppTheme.textPrimary)
                    .accessibilityLabel("새 앨범 만들기")
                }

                ToolbarItem(placement: .navigationBarTrailing) {
                    // [연결] trashAssets 개수를 버튼에 반영
                    TrashBucketButton(count: photoManager.trashAssets.count) {
                        print("ZAKAR Log: ContentView - Opening trash view, trashAssets count: \(photoManager.trashAssets.count)")
                        showTrashView = true
                    }
                }
            }
            // [해결] CleanUpView에 [PHAsset] 타입의 trashAssets 전달
            .fullScreenCover(isPresented: $isCleanModeActive) {
                CleanUpView(photos: selectedPhotosForClean,
                            startIndex: startPosition,
                            isPresented: $isCleanModeActive,
                            trashAlbum: Binding(
                                get: { photoManager.trashAssets },
                                set: { photoManager.trashAssets = $0; photoManager.saveTrash() }
                            ),
                            photoManager: photoManager,
                            // 그룹 정리일 때만 끝에서 다음 그룹으로. 모든 사진은 끝에 닿으면 닫는다
                            // (넘기면 관계없는 유사 그룹이 갑자기 열리던 문제)
                            onFinishGroup: isGroupCleanMode ? { moveToNextGroup() } : nil,
                            onOpenTrash: { showTrashView = true })
                .id(cleanModeID)  // ID로 강제 재생성
            }
            // [해결] TrashView 생성자 에러 수정: trashAssets 바인딩과 photoManager 주입
            .sheet(isPresented: $showTrashView) {
                // 삭제 성공 시 photoManager를 통해 목록을 새로고침하는 콜백 추가
                TrashView(
                    trashAssets: Binding(
                        get: { photoManager.trashAssets },
                        set: { photoManager.trashAssets = $0; photoManager.saveTrash() }
                    ),
                    photoManager: photoManager
                ) {
                    photoManager.fetchPhotos(force: true)
                }
            }
            .sheet(isPresented: $showCreateAlbumSheet) {
                NavigationView {
                    VStack(spacing: 16) {
                        Text("새 앨범 만들기").font(.headline)
                        TextField("앨범 이름", text: $newAlbumName)
                            .textFieldStyle(.roundedBorder)
                            .padding(.horizontal)
                        HStack {
                            Button("취소") { showCreateAlbumSheet = false }
                                .foregroundColor(.secondary)
                            Spacer()
                            Button("생성") {
                                let name = newAlbumName.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !name.isEmpty else { return }
                                showCreateAlbumSheet = false
                                guard photoManager.findAlbum(named: name) == nil else {
                                    ToastCenter.shared.show("'\(name)' 앨범은 이미 있어요")
                                    return
                                }
                                photoManager.fetchOrCreateAlbum(named: name) { album in
                                    if album == nil {
                                        ToastCenter.shared.show("앨범을 만들지 못했습니다", isFailure: true)
                                    } else {
                                        newAlbumName = ""
                                        ToastCenter.shared.show("'\(name)' 앨범을 만들었어요")
                                    }
                                }
                            }
                            .bold()
                        }
                        .padding(.horizontal)
                        Spacer()
                    }
                    .padding()
                    .navigationBarTitleDisplayMode(.inline)
                }
            }
            .alert("대표 사진 자동 선택 완료", isPresented: Binding(
                get: { autoCleanResult != nil },
                set: { if !$0 { autoCleanResult = nil } }
            )) {
                Button("확인", role: .cancel) { }
            } message: {
                if let r = autoCleanResult {
                    Text(r.removed == 0
                         ? "휴지통으로 옮길 사진이 없었습니다."
                         : "대표 사진 \(r.kept)장을 남기고 \(r.removed)장을 휴지통으로 옮겼어요.\n즐겨찾기한 사진은 그대로 두었고, 휴지통에서 다시 복원할 수 있어요.")
                }
            }
            .alert("대표 사진 자동 선택", isPresented: $showAutoCleanDialog) {
                Button("취소", role: .cancel) { }
                Button("휴지통으로 옮기기", role: .destructive) {
                    performAutoClean()
                }
            } message: {
                let groupCount = photoManager.groupedPhotos.count
                let totalPhotos = photoManager.groupedPhotos.flatMap { $0 }.count
                let estimatedRemoved = totalPhotos - groupCount
                
                Text("""
                \(groupCount)개 그룹에서 대표 사진을 자동으로 선택합니다.
                
                • 유지: 약 \(groupCount)장
                • 휴지통 이동: 약 \(estimatedRemoved)장
                
                선택 기준:
                1. 즐겨찾기 우선
                2. 학습된 사용자 취향
                3. 고화질 & 최신 사진
                """)
            }
            .onAppear {
                if !didSetInitialTab {
                    self.selectedTab = initialTabParam
                    didSetInitialTab = true
                }

                // 연/월 필터가 있으면 무조건 새로 fetch
                if filterYear != nil || filterMonth != nil {
                    photoManager.fetchPhotos(year: filterYear, month: filterMonth)
                } else {
                    // 필터 없는 경우 항상 fetch 시도
                    // (PhotoManager 내부 최적화로 이미 전체 사진이 올바르게 로드된 경우 자동 스킵)
                    photoManager.fetchPhotos()
                }

                // 유사 사진 탭으로 시작하거나, 사진이 이미 있으면 즉시 분석 시도
                if initialTabParam == 0 || !photoManager.allPhotos.isEmpty {
                    photoManager.analyzeSimilaritiesIfNeeded()
                }

                let hasShown = UserDefaults.standard.bool(forKey: "ZAKAR_TutorialShown")
                if !hasShown {
                    showTutorialOverlay = true
                    UserDefaults.standard.set(true, forKey: "ZAKAR_TutorialShown")
                }
                Task { @MainActor in photoManager.loadTrash() }
            }
            .onChange(of: selectedTab) { _, newValue in
                if newValue == 0 {
                    photoManager.analyzeSimilaritiesIfNeeded()
                }
            }
            .onChange(of: isCleanModeActive) { oldValue, newValue in
                // CleanUpView가 닫혔을 때 재시도 체크
                if oldValue == true && newValue == false {
                    if let retry = pendingCleanModeRetry {
                        print("ZAKAR Log: Auto-retry detected - photoIndex: \(retry.photoIndex), groupIndex: \(String(describing: retry.groupIndex))")
                        
                        // 0.3초 후 재시도 (데이터 로딩 대기)
                        Task {
                            try? await Task.sleep(nanoseconds: 300_000_000)
                            self.pendingCleanModeRetry = nil
                            self.openCleanMode(at: retry.photoIndex, groupIndex: retry.groupIndex)
                        }
                    }
                }
            }
            .preferredColorScheme(.dark)
    }

    private func openCleanMode(at photoIndex: Int, groupIndex: Int? = nil) {
        print("ZAKAR Log: openCleanMode called - photoIndex: \(photoIndex), groupIndex: \(String(describing: groupIndex))")
        print("ZAKAR Log: selectedTab: \(selectedTab)")
        print("ZAKAR Log: photoManager.allPhotos.count: \(photoManager.allPhotos.count)")
        print("ZAKAR Log: photoManager.groupedPhotos.count: \(photoManager.groupedPhotos.count)")
        
        // 재시도 정보 저장 (사진이 없을 경우 자동 재시도)
        pendingCleanModeRetry = (photoIndex, groupIndex)
        
        // photoManager에서 직접 가져오기
        let photoList: [PHAsset]
        let actualGroupIndex: Int
        
        if let gIndex = groupIndex {
            // 유사 사진 탭 - groupIndex 지정됨
            guard gIndex < photoManager.groupedPhotos.count else {
                print("ZAKAR Log: ERROR - groupIndex \(gIndex) out of range!")
                pendingCleanModeRetry = nil
                return
            }
            photoList = photoManager.groupedPhotos[gIndex]
            actualGroupIndex = gIndex
            isGroupCleanMode = true
            print("ZAKAR Log: Using groupedPhotos[\(gIndex)] - count: \(photoList.count)")
        } else {
            // 모든 사진 탭
            photoList = photoManager.allPhotos
            actualGroupIndex = 0
            isGroupCleanMode = false
            print("ZAKAR Log: Using allPhotos - count: \(photoList.count)")
        }
        
        // 빈 배열 체크
        guard !photoList.isEmpty else {
            print("ZAKAR Log: FATAL - photoList is empty! Will auto-retry...")
            // pendingCleanModeRetry는 유지 (자동 재시도)
            return
        }
        
        // 인덱스 범위 체크
        guard photoList.indices.contains(photoIndex) else {
            print("ZAKAR Log: ERROR - photoIndex \(photoIndex) out of range (list size: \(photoList.count))!")
            pendingCleanModeRetry = nil
            return
        }
        
        // 성공적으로 열림 - 재시도 정보 클리어
        pendingCleanModeRetry = nil
        
        self.selectedPhotosForClean = photoList
        self.startPosition = photoIndex
        self.currentGroupIndex = actualGroupIndex
        self.cleanModeID = UUID()  // 매번 새로운 ID로 View 강제 재생성
        
        // Pre-fetch first image before opening CleanUpView
        let asset = photoList[photoIndex]
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.isNetworkAccessAllowed = true
        options.isSynchronous = false
        
        print("ZAKAR Log: Pre-fetching first image before opening CleanUpView - photoIndex: \(photoIndex)")
        
        PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: 600, height: 600),
            contentMode: .aspectFit,
            options: options
        ) { img, info in
            if let img = img {
                print("ZAKAR Log: Pre-fetch completed - size: \(img.size)")
            } else {
                print("ZAKAR Log: Pre-fetch failed or returned nil")
            }
            // Open CleanUpView after pre-fetch completes (or fails)
            Task { @MainActor in
                self.isCleanModeActive = true
            }
        }
    }
    
    /// CleanUpView 종료 시 다음 그룹으로 자동 이동
    private func moveToNextGroup() {
        // 다음 그룹이 있는지 확인
        let nextIndex = currentGroupIndex + 1
        
        print("ZAKAR Log: moveToNextGroup() - 현재 그룹: \(currentGroupIndex), 다음 그룹: \(nextIndex), 전체 그룹: \(photoManager.groupedPhotos.count)")
        
        if nextIndex < photoManager.groupedPhotos.count {
            // 현재 CleanUpView 닫기
            isCleanModeActive = false
            
            print("ZAKAR Log: 다음 그룹 사진 개수: \(photoManager.groupedPhotos[nextIndex].count)")
            
            // 짧은 delay 후 다음 그룹 열기
            Task {
                try? await Task.sleep(nanoseconds: 200_000_000)
                // openCleanMode를 사용하여 다음 그룹 열기
                self.openCleanMode(at: 0, groupIndex: nextIndex)
            }
        } else {
            // 마지막 그룹이었으면 CleanUpView 닫기
            print("ZAKAR Log: 마지막 그룹 완료, CleanUpView 닫기")
            isCleanModeActive = false
        }
    }
    
    /// 모든 유사 그룹에서 대표 사진 자동 선택 (품질 분석 포함, 백그라운드 실행)
    private func performAutoClean() {
        Task {
            let result = await photoManager.autoCleanAllGroups()

            await MainActor.run {
                // 휴지통 목록 및 사진 목록 새로고침
                photoManager.loadTrash()
                photoManager.fetchPhotos()
                autoCleanResult = (result.keptCount, result.removedCount)
            }

            print("ZAKAR Log: Auto-clean completed - kept: \(result.keptCount), removed: \(result.removedCount)")
        }
    }
}

