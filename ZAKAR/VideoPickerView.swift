import SwiftUI
import Photos
import PhotosUI

// MARK: - 영상 선택 뷰
struct VideoPickerView: View {
    let destination: ArchiveView.UploadDestination

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var photoManager: PhotoManager
    @EnvironmentObject private var googleDrive: GoogleDriveService
    @EnvironmentObject private var auth: AuthService
    
    @State private var selectedAssets: Set<PHAsset> = []
    @State private var eventName: String = ""
    @State private var showUploadConfirmation = false
    @State private var isLoadingVideos = false
    @State private var videoAssets: [PHAsset] = []
    
    private let columns = [
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4)
    ]
    
    var body: some View {
        NavigationView {
            ZStack {
                PremiumBackground(style: .warm)
                    .ignoresSafeArea()
                
                VStack(spacing: 0) {
                    headerSection
                    
                    if isLoadingVideos {
                        ProgressView("영상 불러오는 중...")
                            .tint(AppTheme.textSecondary)
                            .foregroundStyle(AppTheme.textSecondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if videoAssets.isEmpty {
                        emptyStateView
                    } else {
                        videoGridSection
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("영상 선택")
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
            loadVideos()
        }
        .sheet(isPresented: $showUploadConfirmation) {
            uploadConfirmationView
        }
    }
    
    // MARK: - 헤더 섹션
    private var headerSection: some View {
        VStack(spacing: 12) {
            HStack {
                Image(systemName: "info.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(AppTheme.textSecondary)
                Text("업로드할 영상을 선택하세요")
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(selectedAssets.isEmpty ? AppTheme.textTertiary : AppTheme.accent)
                    Text("\(selectedAssets.count)개 선택됨")
                        .font(AppTheme.Typography.body.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                }
                
                Spacer()
                
                if !videoAssets.isEmpty {
                    Button {
                        if selectedAssets.count == videoAssets.count {
                            selectedAssets.removeAll()
                        } else {
                            selectedAssets = Set(videoAssets)
                        }
                    } label: {
                        Text(selectedAssets.count == videoAssets.count ? "전체 해제" : "전체 선택")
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
    
    // MARK: - 영상 그리드
    private var videoGridSection: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(videoAssets, id: \.localIdentifier) { asset in
                    videoCell(asset: asset)
                }
            }
            .padding(8)
        }
    }
    
    private func videoCell(asset: PHAsset) -> some View {
        let isSelected = selectedAssets.contains(asset)
        
        return Button {
            if isSelected {
                selectedAssets.remove(asset)
            } else {
                selectedAssets.insert(asset)
            }
        } label: {
            ZStack(alignment: .topTrailing) {
                // 영상 썸네일
                VideoThumbnail(asset: asset)
                    .frame(width: 120, height: 120)
                    .clipped()
                    .allowsHitTesting(false) // 칸 밖으로 넘친 이미지가 옆 칸의 터치를 가로채지 않게 한다
                
                // 재생 시간 표시
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        // 사진 위 글자라 어두운 덮개는 유지
                        Text(formatDuration(asset.duration))
                            .font(AppTheme.Typography.badge.weight(.semibold).monospacedDigit())
                            .foregroundStyle(AppTheme.textPrimary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.7))
                            .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.photo, style: .continuous))
                            .padding(4)
                    }
                }
                
                // 선택 시 골드 2pt 테두리 (색 덮개 대신)
                if isSelected {
                    Rectangle()
                        .strokeBorder(AppTheme.accent, lineWidth: 2)
                        .frame(width: 120, height: 120)
                    
                    // 체크마크
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(AppTheme.accent)
                        .background(
                            // 체크 글리프가 비치는 자리 — 골드 위 어두운 체크
                            Circle()
                                .fill(AppTheme.onAccent)
                                .frame(width: 20, height: 20)
                        )
                        .padding(6)
                }
                
                // 선택 안 된 상태 원형 테두리
                if !isSelected {
                    Circle()
                        .strokeBorder(AppTheme.textPrimary.opacity(0.75), lineWidth: 2)
                        .frame(width: 24, height: 24)
                        .padding(6)
                }
            }
            .contentShape(Rectangle())
        }
        .clipShape(Rectangle())
    }
    
    // MARK: - 빈 상태
    private var emptyStateView: some View {
        VStack(spacing: 12) {
            Image(systemName: "video.slash")
                .font(.system(size: 48))
                .foregroundStyle(AppTheme.textTertiary)
            Text("영상이 없습니다")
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
                        selectionInfoCard
                        eventNameInputCard
                        uploadPathPreviewCard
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
                Image(systemName: "video.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                Text("선택된 영상")
                    .font(AppTheme.Typography.body.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
            }
            
            Label("\(selectedAssets.count)개", systemImage: "checkmark.circle.fill")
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
        let sampleFileName = "20260801_143022_IMG_1234.mov"
        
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
                Text("\(selectedAssets.count)개 업로드 시작")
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
    
    // MARK: - Helper Functions
    private func loadVideos() {
        isLoadingVideos = true
        
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        
        let fetchResult = PHAsset.fetchAssets(with: .video, options: options)
        var videos: [PHAsset] = []
        
        fetchResult.enumerateObjects { asset, _, _ in
            videos.append(asset)
        }
        
        self.videoAssets = videos
        isLoadingVideos = false
    }
    
    private func formatDuration(_ duration: TimeInterval) -> String {
        let minutes = Int(duration) / 60
        let seconds = Int(duration) % 60
        return String(format: "%d:%02d", minutes, seconds)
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
            print("[VideoPicker→AWS] dept=\(department), event=\(eventName)")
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
            print("[VideoPicker→GDrive] dept=\(department), event=\(eventName)")
            Task {
                do {
                    try await googleDrive.uploadAssets(
                        assetArray,
                        department: department,
                        eventName: eventName
                    ) { completed, total in
                        print("[VideoPicker→GDrive] \(completed)/\(total)")
                    }
                } catch {
                    print("[VideoPicker→GDrive] Upload failed: \(error)")
                }
            }
            selectedAssets.removeAll()
            dismiss()
        }
    }
}

// MARK: - 영상 썸네일 뷰
struct VideoThumbnail: View {
    let asset: PHAsset
    @State private var image: UIImage?
    
    var body: some View {
        Group {
            if let image = image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Rectangle()
                    .fill(AppTheme.card)
                    .overlay(
                        ZStack {
                            ProgressView()
                                .tint(AppTheme.textSecondary)
                                .scaleEffect(0.7)
                            
                            Image(systemName: "video.fill")
                                .font(.system(size: 20))
                                .foregroundStyle(AppTheme.textTertiary)
                        }
                    )
            }
        }
        .onAppear {
            loadThumbnail()
        }
    }
    
    private func loadThumbnail() {
        let manager = PHImageManager.default()
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.isSynchronous = false
        
        manager.requestImage(
            for: asset,
            targetSize: CGSize(width: 120, height: 120),
            contentMode: .aspectFill,
            options: options
        ) { result, _ in
            if let result = result {
                DispatchQueue.main.async {
                    self.image = result
                }
            }
        }
    }
}
