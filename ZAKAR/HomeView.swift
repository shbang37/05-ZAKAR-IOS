import SwiftUI
import Photos

struct HomeView: View {
    @EnvironmentObject private var photoManager: PhotoManager
    @State private var metadata: AppMetadata = LocalDB.shared.loadMetadata()

    var body: some View {
        NavigationStack {
            ZStack {
                AppTheme.background.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 24) {
                        headerSection

                        Group {
                            summarySection
                            recentPhotoSection
                            navigationSections
                            monthlyCleanupSection
                        }
                        .padding(.horizontal)

                        Spacer(minLength: 20)
                    }
                    .padding(.vertical, 16)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("홈")
                        .font(AppTheme.Typography.headline.weight(.bold))
                        .foregroundStyle(AppTheme.textPrimary)
                }
            }
            // NavigationStack 내부 콘텐츠에 onAppear을 붙여야
            // NavigationLink 자식 뷰에서 뒤로 돌아왔을 때도 호출됨
            .onAppear {
                print("ZAKAR Log: HomeView - onAppear, resetting filters and reloading all photos")
                
                // 1. 필터 상태 및 캐시 명시적 초기화
                photoManager.resetAnalysisState()
                
                // 2. 전체 사진 로드 (필터 없음) - 필터된 뷰에서 복귀 시에도 올바르게 전체 로드
                photoManager.fetchPhotos(year: nil, month: nil)
                
                // 3. 메타데이터 로드
                metadata = LocalDB.shared.loadMetadata()
                
                // 4. 휴지통 동기화: @MainActor 보장하며 호출
                Task { @MainActor in photoManager.loadTrash() }
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Sub Views
    
    // 1. 상단 로고 및 타이틀 분리 (은혜의 새벽 테마)
    private var headerSection: some View {
        VStack(spacing: 8) {
            Image("AppLogo")
                .resizable()
                .scaledToFit()
                .frame(width: 68, height: 68)
                .clipShape(Circle())
                .overlay(
                    Circle()
                        .stroke(AppTheme.goldenPurpleGradient, lineWidth: 3)
                )
                .shadow(color: AppTheme.goldenRoseShadow(opacity: 0.3), radius: 15, x: 0, y: 5)
                .shadow(color: AppTheme.goldenShadow(opacity: 0.2), radius: 10, x: 0, y: 0)
                .accessibilityLabel("ZAKAR 로고")

            Text("ZAKAR")
                .font(.system(size: 22, weight: .black, design: .rounded))
                .foregroundStyle(AppTheme.goldenPurpleGradient)

            Text("모든 은혜를 기억합니다")
                .font(.system(size: 15, weight: .medium, design: .rounded))
                .foregroundColor(AppTheme.pureWhite.opacity(0.85))
        }
        .padding(.top, 12)
    }

    // 2. 요약 카드 섹션 분리
    private var summarySection: some View {
        HomeSummaryCard(
            groupsCount: photoManager.groupedPhotos.count,
            lastCleanupDate: metadata.lastCleanupDate,
            estimatedSavedMB: metadata.estimatedSavedMB
        )
    }

    // 3. 최근 사진 섹션
    private var recentPhotoSection: some View {
        RecentPhotoCard(photoManager: photoManager)
    }

    // 4. 정리 메뉴 — 한 장의 카드 안에 두 줄
    private var navigationSections: some View {
        VStack(spacing: 0) {
            NavigationLink(destination: ContentView(initialTab: 0)) {
                HomeMenuRow(
                    title: "유사 사진",
                    subtitle: "비슷한 사진을 묶어 한 번에 정리",
                    icon: "square.on.square",
                    countText: photoManager.groupedPhotos.isEmpty ? nil : "\(photoManager.groupedPhotos.count)그룹",
                    isLoading: photoManager.isAnalyzing
                )
            }

            HomeRowDivider()

            NavigationLink(destination: ContentView(initialTab: 1)) {
                HomeMenuRow(
                    title: "모든 사진",
                    subtitle: "한 장씩 넘기며 정리",
                    icon: "photo",
                    countText: photoManager.allPhotos.isEmpty ? nil : "\(photoManager.allPhotos.count.formatted())장",
                    isLoading: photoManager.isLoadingList
                )
            }
        }
        .buttonStyle(.plain)
        .background(GlassCard(cornerRadius: AppTheme.Radius.card))
    }
    
    // 5. 월별 정리 섹션
    private var monthlyCleanupSection: some View {
        MonthlyCleanupSection(photoManager: photoManager)
    }
}

// MARK: - 최근 사진 카드
private struct RecentPhotoCard: View {
    @ObservedObject var photoManager: PhotoManager
    @State private var recentPhoto: PHAsset?
    @State private var thumbnail: UIImage?
    @State private var showCleanUpView = false
    @State private var showTrashView = false
    @State private var isLoading = false
    
    var body: some View {
        Button {
            if recentPhoto != nil {
                showCleanUpView = true
            }
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("최근 사진")
                        .font(AppTheme.Typography.headline.weight(.bold))
                        .foregroundStyle(AppTheme.textPrimary)

                    Spacer()

                    Text("정리하기")
                        .font(AppTheme.Typography.body)
                        .foregroundStyle(AppTheme.accent)
                }

                // 썸네일 이미지 (화면 너비에 맞게 크게)
                if let thumbnail = thumbnail {
                    Color.clear
                        .frame(maxWidth: .infinity)
                        .frame(height: 200)
                        .overlay(
                            Image(uiImage: thumbnail)
                                .resizable()
                                .scaledToFill()
                        )
                        .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous)
                        .fill(AppTheme.card)
                        .frame(maxWidth: .infinity)
                        .frame(height: 200)
                        .overlay(
                            VStack(spacing: 8) {
                                ProgressView()
                                    .tint(AppTheme.textSecondary)
                                Text("사진 불러오는 중...")
                                    .font(AppTheme.Typography.caption)
                                    .foregroundStyle(AppTheme.textTertiary)
                            }
                        )
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel("최근 사진 정리하기")
        .buttonStyle(.plain)
        .onAppear {
            loadRecentPhoto()
        }
        .onChange(of: photoManager.allPhotos.count) { _, _ in
            // PhotoManager가 사진을 로드하면 자동으로 다시 시도
            if thumbnail == nil {
                loadRecentPhoto()
            }
        }
        .fullScreenCover(isPresented: $showCleanUpView) {
            // 열리는 시점의 allPhotos 스냅샷 사용 (인덱스 불일치 방지)
            let snapshot = photoManager.allPhotos
            if let photo = recentPhoto,
               !snapshot.isEmpty,
               let index = snapshot.firstIndex(of: photo) {
                CleanUpView(
                    photos: snapshot,
                    startIndex: index,
                    isPresented: $showCleanUpView,
                    trashAlbum: Binding(
                        get: { photoManager.trashAssets },
                        set: { photoManager.trashAssets = $0; photoManager.saveTrash() }
                    ),
                    photoManager: photoManager
                )
            } else {
                // 사진 데이터 없을 때 안전하게 닫기
                Color.clear.onAppear { showCleanUpView = false }
            }
        }
        // 임시 휴지통 시트: CleanUpView의 휴지통 버튼에서 OpenTrash 알림 수신 시 표시
        .sheet(isPresented: $showTrashView) {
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
        // CleanUpView에서 보낸 OpenTrash 신호 수신
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("OpenTrash"))) { _ in
            Task {
                try? await Task.sleep(nanoseconds: 300_000_000)
                self.showTrashView = true
            }
        }
    }
    
    private func loadRecentPhoto() {
        guard !photoManager.allPhotos.isEmpty else {
            print("ZAKAR Log: RecentPhoto - allPhotos is empty, waiting...")
            return
        }
        
        print("ZAKAR Log: RecentPhoto - allPhotos has \(photoManager.allPhotos.count) photos")
        
        // 가장 최근 사진 (첫 번째)
        recentPhoto = photoManager.allPhotos.first
        
        guard let asset = recentPhoto else {
            print("ZAKAR Log: RecentPhoto - Failed to get first asset")
            return
        }
        
        print("ZAKAR Log: RecentPhoto - Starting image request for asset: \(asset.localIdentifier)")
        
        isLoading = true
        
        // 1단계: 매우 작은 썸네일로 초고속 로드
        let manager = PHImageManager.default()
        let fastOptions = PHImageRequestOptions()
        fastOptions.deliveryMode = .fastFormat  // 가장 빠른 모드
        fastOptions.resizeMode = .fast
        fastOptions.isNetworkAccessAllowed = true  // iCloud 사진도 로드 가능
        fastOptions.isSynchronous = false
        
        manager.requestImage(
            for: asset,
            targetSize: CGSize(width: 300, height: 200),  // 작은 크기로 먼저
            contentMode: .aspectFill,
            options: fastOptions
        ) { image, info in
            print("ZAKAR Log: RecentPhoto - Image callback received")
            
            if let image = image {
                Task { @MainActor in
                    self.thumbnail = image
                    self.isLoading = false
                    print("ZAKAR Log: RecentPhoto - Fast thumbnail loaded successfully!")
                }
                
                // 2단계: 고화질 로드 (백그라운드)
                self.loadHighQualityImage(for: asset, manager: manager)
            } else {
                print("ZAKAR Log: RecentPhoto - Image is nil, info: \(String(describing: info))")
            }
        }
    }
    
    private func loadHighQualityImage(for asset: PHAsset, manager: PHImageManager) {
        let hqOptions = PHImageRequestOptions()
        hqOptions.deliveryMode = .opportunistic
        hqOptions.isNetworkAccessAllowed = true
        hqOptions.isSynchronous = false
        
        manager.requestImage(
            for: asset,
            targetSize: CGSize(width: 800, height: 600),
            contentMode: .aspectFill,
            options: hqOptions
        ) { image, info in
            if let image = image {
                Task { @MainActor in
                    self.thumbnail = image
                    print("ZAKAR Log: High quality thumbnail loaded")
                }
            }
        }
    }
}

/// 홈 카드 안의 한 줄 — 골드 아이콘, 제목·설명, 오른쪽 개수
private struct HomeMenuRow: View {
    let title: String
    let subtitle: String
    let icon: String
    var countText: String? = nil
    var isLoading: Bool = false
    var iconColor: Color = AppTheme.accent

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(iconColor)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(AppTheme.Typography.headline)
                    .foregroundStyle(AppTheme.textPrimary)
                Text(subtitle)
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }

            Spacer()

            if isLoading {
                ProgressView()
                    .tint(AppTheme.textSecondary)
                    .scaleEffect(0.7)
            } else if let countText {
                Text(countText)
                    .font(AppTheme.Typography.body)
                    .foregroundStyle(AppTheme.textSecondary)
                    .monospacedDigit()
            }

            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppTheme.textTertiary)
        }
        .padding(16)
        .contentShape(Rectangle())
    }
}

/// 카드 안 줄 사이 구분선 (아이콘 뒤부터)
private struct HomeRowDivider: View {
    var body: some View {
        Rectangle()
            .fill(AppTheme.hairline)
            .frame(height: 1)
            .padding(.leading, 56)
    }
}

// MARK: - 월별 데이터 모델
struct MonthData: Identifiable {
    var id: String { "\(year)-\(month)" }
    let year: Int
    let month: Int
    let photoCount: Int
    let isCurrentMonth: Bool
    
    var displayText: String {
        return "\(year)년 \(month)월"
    }
}

// MARK: - 월별 정리 섹션
private struct MonthlyCleanupSection: View {
    @ObservedObject var photoManager: PhotoManager
    @State private var monthlyData: [MonthData] = []
    @State private var shouldReload: Bool = false
    /// 월별 목록 펼침 여부 — 달이 많으면 홈이 길어지므로 기본은 접어 두고, 마지막 상태를 기억한다
    @AppStorage("homeMonthsExpanded") private var isExpanded = false

    var body: some View {
        Group {
        if !monthlyData.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                // 제목 줄 전체를 누르면 접기/펼치기
                Button {
                    withAnimation(AppTheme.Motion.quick) { isExpanded.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        Text("월별로 보기")
                            .font(AppTheme.Typography.headline.weight(.bold))
                            .foregroundStyle(AppTheme.textPrimary)

                        Spacer()

                        Text("\(monthlyData.count)개월")
                            .font(AppTheme.Typography.body)
                            .foregroundStyle(AppTheme.textSecondary)
                            .monospacedDigit()

                        Image(systemName: "chevron.down")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(AppTheme.textTertiary)
                            .rotationEffect(.degrees(isExpanded ? 0 : -90))
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("월별로 보기, \(monthlyData.count)개월")
                .accessibilityValue(isExpanded ? "펼쳐짐" : "접힘")
                .accessibilityHint(isExpanded ? "누르면 목록을 접습니다" : "누르면 목록을 펼칩니다")

                if isExpanded {
                    // 한 장의 카드 안에 달마다 한 줄
                    VStack(spacing: 0) {
                        ForEach(Array(monthlyData.enumerated()), id: \.element.id) { index, data in
                            if index > 0 { HomeRowDivider() }
                            MonthCard(data: data)
                        }
                    }
                    .background(GlassCard(cornerRadius: AppTheme.Radius.card))
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
        }
        .onAppear {
            // 항상 최신 데이터로 재로드
            Task {
                try? await Task.sleep(nanoseconds: 200_000_000)
                loadMonthlyData()
            }
        }
        .onChange(of: photoManager.allPhotos.count) { _, newCount in
            // 사진 수가 변경되었을 때만 재로드
            // 단, 전체 사진이 로드되었을 때(필터 해제) 확실히 재로드
            if newCount > 100 || monthlyData.isEmpty {
                loadMonthlyData()
            }
        }
    }
    
    private func loadMonthlyData() {
        print("ZAKAR Log: MonthlyCleanupSection - Loading monthly data from \(photoManager.allPhotos.count) photos")
        monthlyData = photoManager.getMonthlyPhotoData()
        print("ZAKAR Log: MonthlyCleanupSection - Loaded \(monthlyData.count) months")
    }
}

// MARK: - 개별 월 줄 (홈 카드 안의 한 줄)
private struct MonthCard: View {
    let data: MonthData
    
    var body: some View {
        NavigationLink(destination: ContentView(initialTab: 1, year: data.year, month: data.month)) {
            HomeMenuRow(
                title: data.displayText,
                subtitle: formatMonthSubtitle(data),
                icon: "calendar",
                countText: data.photoCount > 0 ? "\(data.photoCount.formatted())장" : nil,
                iconColor: AppTheme.textSecondary
            )
        }
        .buttonStyle(.plain)
    }
    
    private func formatMonthSubtitle(_ data: MonthData) -> String {
        let months = ["", "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let monthName = months[data.month]
        return data.isCurrentMonth ? "이번 달 사진 보기" : "\(monthName) \(data.year)"
    }
}

