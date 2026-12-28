import SwiftUI
import Photos

struct PhotoSelectionView: View {
    let destination: ArchiveView.UploadDestination

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var photoManager: PhotoManager
    @EnvironmentObject private var googleDrive: GoogleDriveService
    @EnvironmentObject private var auth: AuthService
    
    @State private var selectedAssets: Set<PHAsset> = []
    @State private var eventName: String = ""
    @State private var showUploadConfirmation = false
    @State private var isUploading = false
    @State private var uploadProgress: Double = 0
    @State private var currentUploadIndex = 0
    @State private var isLoadingPhotos = false
    
    // 3열 고정 그리드 (간격 3pt)
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 3), count: 3)
    // 셀 크기: 화면 너비에서 좌우 패딩(3*2) + 셀 간격(3*2) 제외 후 3등분
    private var cellSize: CGFloat {
        (UIScreen.main.bounds.width - 3 * 2 - 3 * 2) / 3
    }
    
    var body: some View {
        NavigationView {
            ZStack {
                // 차콜 단색 바탕
                PremiumBackground(style: .warm)
                
                VStack(spacing: 0) {
                        // 상단 안내 및 선택 카운트
                        headerSection
                        
                        // 사진 그리드
                        if isLoadingPhotos {
                            ProgressView("사진 불러오는 중...")
                                .tint(AppTheme.textSecondary)
                                .foregroundStyle(AppTheme.textSecondary)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else if photoManager.allPhotos.isEmpty {
                            emptyStateView
                        } else {
                            photoGridSection
                        }
                    }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("사진 선택")
                        .font(AppTheme.Typography.headline.weight(.bold))
                        .foregroundStyle(AppTheme.textPrimary)
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    if !selectedAssets.isEmpty {
                        Button {
                            showUploadConfirmation = true
                        } label: {
                            Text("다음")
                                .font(AppTheme.Typography.headline.weight(.semibold))
                                .foregroundStyle(AppTheme.accent)
                        }
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            loadPhotos()
        }
        .sheet(isPresented: $showUploadConfirmation) {
            uploadConfirmationView
        }
    }
    
    // MARK: - 헤더 섹션
    private var headerSection: some View {
        VStack(spacing: 12) {
            // 안내 카드
            HStack {
                Image(systemName: "info.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(AppTheme.textSecondary)
                Text("업로드할 사진을 선택하세요")
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            
            // 선택 카운트 및 전체 선택/해제
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(selectedAssets.isEmpty ? AppTheme.textTertiary : AppTheme.accent)
                    Text("\(selectedAssets.count)장 선택됨")
                        .font(AppTheme.Typography.body.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                }
                
                Spacer()
                
                if !photoManager.allPhotos.isEmpty {
                    Button {
                        if selectedAssets.count == photoManager.allPhotos.count {
                            selectedAssets.removeAll()
                        } else {
                            selectedAssets = Set(photoManager.allPhotos)
                        }
                    } label: {
                        Text(selectedAssets.count == photoManager.allPhotos.count ? "전체 해제" : "전체 선택")
                            .font(AppTheme.Typography.caption)
                            .foregroundStyle(AppTheme.accent)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
        .background(AppTheme.card)
    }
    
    // MARK: - 사진 그리드
    private var photoGridSection: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 3) {
                ForEach(photoManager.allPhotos, id: \.localIdentifier) { asset in
                    photoCell(asset: asset)
                }
            }
            .padding(.horizontal, 3)
            .padding(.top, 3)
        }
    }

    private func photoCell(asset: PHAsset) -> some View {
        let isSelected = selectedAssets.contains(asset)
        let size = cellSize

        return Button {
            if isSelected {
                selectedAssets.remove(asset)
            } else {
                selectedAssets.insert(asset)
            }
        } label: {
            ZStack(alignment: .topTrailing) {
                // 썸네일: 정사각형 고정 프레임
                AsyncImage(asset: asset)
                    .frame(width: size, height: size)
                    .clipped()
                    .allowsHitTesting(false) // 칸 밖으로 넘친 이미지가 옆 칸의 터치를 가로채지 않게 한다

                // 선택 시 골드 2pt 테두리 (색 덮개 대신)
                if isSelected {
                    RoundedRectangle(cornerRadius: AppTheme.Radius.photo, style: .continuous)
                        .strokeBorder(AppTheme.accent, lineWidth: 2)
                        .frame(width: size, height: size)
                }

                // 체크마크 / 미선택 원형 테두리
                ZStack {
                    if isSelected {
                        // 체크 글리프가 비치는 자리 — 골드 위 어두운 체크
                        Circle()
                            .fill(AppTheme.onAccent)
                            .frame(width: 20, height: 20)
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(AppTheme.accent)
                    } else {
                        Circle()
                            .strokeBorder(AppTheme.textPrimary.opacity(0.75), lineWidth: 1.5)
                            .frame(width: 22, height: 22)
                    }
                }
                .padding(7)
            }
            .frame(width: size, height: size)
            // 그리드 사진 모서리 (디자인 규칙 photo 4)
            .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.photo, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    
    // MARK: - 빈 상태
    private var emptyStateView: some View {
        VStack(spacing: 12) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 48))
                .foregroundStyle(AppTheme.textTertiary)
            Text("사진이 없습니다")
                .font(AppTheme.Typography.headline)
                .foregroundStyle(AppTheme.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    
    // MARK: - 업로드 확인 뷰
    private var uploadConfirmationView: some View {
        NavigationView {
            ZStack {
                PremiumBackground(style: .warm)
                
                ScrollView {
                    VStack(spacing: 20) {
                        // 선택 정보
                        selectionInfoCard
                        
                        // 행사 이름 입력
                        eventNameInputCard
                        
                        // 업로드 경로 미리보기
                        uploadPathPreviewCard
                        
                        // 업로드 버튼
                        uploadButtonCard
                        
                        Spacer(minLength: 30)
                    }
                    .padding()
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("업로드 확인")
                        .font(AppTheme.Typography.headline.weight(.bold))
                        .foregroundStyle(AppTheme.textPrimary)
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        showUploadConfirmation = false
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
    
    private var selectionInfoCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "photo.stack")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                Text("선택된 사진")
                    .font(AppTheme.Typography.body.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
            }
            
            Label("\(selectedAssets.count)장", systemImage: "checkmark.circle.fill")
                .font(AppTheme.Typography.headline)
                .foregroundStyle(AppTheme.textPrimary)
        }
        .padding(16)
        .background(GlassCard(cornerRadius: AppTheme.Radius.card))
    }
    
    private var eventNameInputCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "pencil")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                Text("행사 이름")
                    .font(AppTheme.Typography.body.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
            }
            
            Text("업로드할 폴더의 행사 이름을 입력하세요")
                .font(AppTheme.Typography.caption)
                .foregroundStyle(AppTheme.textSecondary)
            
            TextField("예: 주일예배, 수련회, 크리스마스", text: $eventName)
                .onChange(of: eventName) { _, name in
                    if name.count > ChurchArchive.maxEventName { eventName = String(name.prefix(ChurchArchive.maxEventName)) }
                }
                .font(AppTheme.Typography.body)
                .foregroundStyle(AppTheme.textPrimary)
                .tint(AppTheme.accent)
                .padding(12)
                .frame(minHeight: 44)
                .background(AppTheme.elevated)
                .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous)
                        .stroke(AppTheme.hairline, lineWidth: 1)
                )
        }
        .padding(16)
        .background(GlassCard(cornerRadius: AppTheme.Radius.card))
    }
    
    private var uploadPathPreviewCard: some View {
        let folderPath = ChurchArchive.folderPreview(eventName: eventName, year: ChurchArchive.eventYear(for: selectedAssets))
        let sampleFileName = "20260801_143022_IMG_1234.heic"
        
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "folder.badge.gearshape")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                Text("업로드 경로 미리보기")
                    .font(AppTheme.Typography.body.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
            }
            
            VStack(alignment: .leading, spacing: 8) {
                pathRow(label: "폴더", value: folderPath)
                pathRow(label: "파일 예시", value: sampleFileName)
            }
            Text(ChurchArchive.sharingNotice)
                .font(AppTheme.Typography.caption)
                .foregroundStyle(AppTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .background(GlassCard(cornerRadius: AppTheme.Radius.card))
    }
    
    private func pathRow(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(AppTheme.Typography.badge.weight(.semibold))
                .foregroundStyle(AppTheme.textTertiary)
            Text(value)
                .font(AppTheme.Typography.caption.monospaced())
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(2)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.elevated)
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.thumbnail, style: .continuous))
    }
    
    private var uploadButtonCard: some View {
        Button {
            Task {
                await startUpload()
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "arrow.up.to.line")
                    .font(.system(size: 15, weight: .semibold))
                Text("\(selectedAssets.count)장 업로드 시작")
                    .font(AppTheme.Typography.headline.weight(.semibold))
            }
            // 비활성일 땐 흐린 골드 대신 떠 있는 면 + 약한 글자
            .foregroundStyle(eventName.isEmpty ? AppTheme.textTertiary : AppTheme.onAccent)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(eventName.isEmpty ? AppTheme.elevated : AppTheme.accent)
            .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous))
        }
        .disabled(eventName.isEmpty)
    }
    
    // MARK: - 업로드 진행률 화면
    private var uploadProgressView: some View {
        VStack(spacing: 24) {
            Spacer()
            
            // 진행률 원형
            ZStack {
                Circle()
                    .stroke(AppTheme.elevated, lineWidth: 12)
                    .frame(width: 140, height: 140)
                
                Circle()
                    .trim(from: 0, to: uploadProgress)
                    .stroke(
                        AppTheme.accent,
                        style: StrokeStyle(lineWidth: 12, lineCap: .round)
                    )
                    .frame(width: 140, height: 140)
                    .rotationEffect(.degrees(-90))
                    .animation(.easeInOut, value: uploadProgress)
                
                VStack(spacing: 4) {
                    Text("\(Int(uploadProgress * 100))%")
                        .font(AppTheme.Typography.largeTitle)
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("\(currentUploadIndex) / \(selectedAssets.count)")
                        .font(AppTheme.Typography.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            
            VStack(spacing: 8) {
                Text("업로드 중...")
                    .font(AppTheme.Typography.headline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Text("Google Drive에 사진을 업로드하고 있습니다")
                    .font(AppTheme.Typography.body)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.background)
    }
    
    // MARK: - Helper Functions
    private func loadPhotos() {
        isLoadingPhotos = true
        photoManager.fetchPhotos()
        
        // PhotoManager의 로딩 완료 대기
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            isLoadingPhotos = false
        }
    }
    
    private func startUpload() async {
        guard !selectedAssets.isEmpty else { return }

        showUploadConfirmation = false
        let assetArray = Array(selectedAssets)

        switch destination {
        case .church(let archive):
            // ── 송도청 드라이브 업로드 (서버 경유, 원본) ───────────
            selectedAssets.removeAll()
            dismiss()
            await archive.upload(assets: assetArray, eventName: eventName)

        case .aws(let awsService, let department, let userId):
            // ── AWS S3 업로드 ─────────────────────────────────────
            print("[PhotoSelection→AWS] dept=\(department), event=\(eventName)")
            selectedAssets.removeAll()
            dismiss()
            await awsService.enqueueAndUpload(
                assets:     assetArray,
                department: department,
                eventName:  eventName.isEmpty ? "general" : eventName,
                userId:     userId
            )

        case .googleDrive:
            // ── Google Drive 업로드 ───────────────────────────────
            let department = auth.currentUser?.department ?? "미분류"
            print("[PhotoSelection→GDrive] dept=\(department), event=\(eventName)")
            Task {
                do {
                    try await googleDrive.uploadAssets(
                        assetArray,
                        department: department,
                        eventName: eventName
                    )
                } catch {
                    print("[PhotoSelection→GDrive] Upload failed: \(error)")
                }
            }
            selectedAssets.removeAll()
            dismiss()
        }
    }
}
