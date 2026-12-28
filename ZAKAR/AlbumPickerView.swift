import SwiftUI
import Photos

struct AlbumPickerView: View {
    let destination: ArchiveView.UploadDestination

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var photoManager: PhotoManager
    @EnvironmentObject private var googleDrive: GoogleDriveService
    @EnvironmentObject private var auth: AuthService
    
    @State private var selectedAlbum: AlbumInfo?
    @State private var eventName: String = ""
    @State private var isUploading = false
    @State private var uploadProgress: Double = 0
    @State private var currentUploadIndex = 0
    @State private var totalUploadCount = 0
    
    var body: some View {
        NavigationView {
            ZStack {
                // 배경 (차콜 단색)
                PremiumBackground(style: .cool)
                    .ignoresSafeArea()
                
                ScrollView {
                        VStack(spacing: 16) {
                            // 안내 카드
                            instructionCard
                            
                            // 앨범 목록
                            if photoManager.albums.isEmpty {
                                emptyStateView
                            } else {
                                albumListSection
                            }
                            
                            Spacer(minLength: 30)
                        }
                        .padding()
                    }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("앨범 선택")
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
            }
        }
        .preferredColorScheme(.dark)
        .sheet(item: $selectedAlbum) { album in
            albumDetailView(album: album)
        }
    }
    
    // MARK: - 안내 카드
    private var instructionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "info.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(AppTheme.textSecondary)
                Text("업로드 방식")
                    .font(AppTheme.Typography.body.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
            }
            
            VStack(alignment: .leading, spacing: 6) {
                Text("1. 앨범을 선택하면 앨범명 기반 행사 이름이 자동 생성됩니다")
                Text("2. 폴더 경로: 송도청 드라이브 / ZAKAR 사진 / 연도 / 행사 이름")
                Text("3. 파일명: 촬영시각_원본명.확장자 (원본 화질)")
            }
            .font(AppTheme.Typography.caption)
            .foregroundStyle(AppTheme.textSecondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GlassCard(cornerRadius: AppTheme.Radius.card))
    }
    
    // MARK: - 앨범 목록
    private var albumListSection: some View {
        VStack(spacing: 12) {
            ForEach(photoManager.albums) { album in
                albumRow(album: album)
            }
        }
    }
    
    private func albumRow(album: AlbumInfo) -> some View {
        Button {
            selectedAlbum = album
        } label: {
            HStack(spacing: 12) {
                // 앨범 썸네일
                albumThumbnail(album: album)
                
                // 앨범 정보
                VStack(alignment: .leading, spacing: 4) {
                    Text(album.title)
                        .font(AppTheme.Typography.body.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                    
                    HStack(spacing: 4) {
                        Image(systemName: "photo.on.rectangle")
                            .font(.system(size: 10))
                        Text("\(album.assetCount)장")
                            .font(AppTheme.Typography.caption)
                    }
                    .foregroundStyle(AppTheme.textSecondary)
                    
                    if let date = album.endDate {
                        Text(date, style: .date)
                            .font(AppTheme.Typography.badge)
                            .foregroundStyle(AppTheme.textTertiary)
                    }
                }
                
                Spacer()
                
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppTheme.textTertiary)
            }
            .padding(14)
            .background(GlassCard(cornerRadius: AppTheme.Radius.card))
            .contentShape(Rectangle())
        }
    }
    
    private func albumThumbnail(album: AlbumInfo) -> some View {
        let assets = PHAsset.fetchAssets(in: album.collection, options: nil)
        let asset = assets.firstObject
        
        return Group {
            if let asset = asset {
                AsyncImage(asset: asset)
                    .frame(width: 60, height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.thumbnail, style: .continuous))
                    .allowsHitTesting(false) // 칸 밖으로 넘친 이미지가 옆 칸의 터치를 가로채지 않게 한다
            } else {
                RoundedRectangle(cornerRadius: AppTheme.Radius.thumbnail, style: .continuous)
                    .fill(AppTheme.elevated)
                    .frame(width: 60, height: 60)
                    .overlay(
                        Image(systemName: "photo")
                            .foregroundStyle(AppTheme.textTertiary)
                    )
            }
        }
    }
    
    // MARK: - 빈 상태
    private var emptyStateView: some View {
        VStack(spacing: 12) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 48))
                .foregroundStyle(AppTheme.textTertiary)
            Text("앨범이 없습니다")
                .font(AppTheme.Typography.headline)
                .foregroundStyle(AppTheme.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }
    
    // MARK: - 앨범 상세 (행사 이름 입력 및 확인)
    private func albumDetailView(album: AlbumInfo) -> some View {
        NavigationView {
            ZStack {
                PremiumBackground(style: .cool)
                
                ScrollView {
                    VStack(spacing: 20) {
                        // 앨범 정보
                        albumInfoCard(album: album)
                        
                        // 행사 이름 입력
                        eventNameInputCard(album: album)
                        
                        // 업로드 경로 미리보기
                        uploadPathPreview(album: album)
                        
                        // 업로드 버튼
                        uploadButton(album: album)
                        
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
                        selectedAlbum = nil
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            eventName = generateEventName(from: album)
        }
    }
    
    private func albumInfoCard(album: AlbumInfo) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                Text("선택된 앨범")
                    .font(AppTheme.Typography.body.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
            }
            
            Text(album.title)
                .font(AppTheme.Typography.headline)
                .foregroundStyle(AppTheme.textPrimary)
            
            HStack(spacing: 16) {
                Label("\(album.assetCount)장", systemImage: "photo.stack")
                if let date = album.endDate {
                    Label(date.formatted(date: .abbreviated, time: .omitted), systemImage: "calendar")
                }
            }
            .font(AppTheme.Typography.caption)
            .foregroundStyle(AppTheme.textSecondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GlassCard(cornerRadius: AppTheme.Radius.card))
    }
    
    private func eventNameInputCard(album: AlbumInfo) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "pencil")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                Text("행사 이름")
                    .font(AppTheme.Typography.body.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
            }
            
            TextField("행사 이름 입력", text: $eventName)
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
    
    private func uploadPathPreview(album: AlbumInfo) -> some View {
        let year = Calendar(identifier: .gregorian).component(.year, from: album.startDate ?? Date())
        let folderPath = ChurchArchive.folderPreview(eventName: eventName, year: year)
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
        .frame(maxWidth: .infinity, alignment: .leading)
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
    
    private func uploadButton(album: AlbumInfo) -> some View {
        Button {
            Task {
                await startUpload(album: album)
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "arrow.up.to.line")
                    .font(.system(size: 15, weight: .semibold))
                Text("\(album.assetCount)장 업로드 시작")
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
                        .monospacedDigit()
                    Text("\(currentUploadIndex) / \(totalUploadCount)")
                        .font(AppTheme.Typography.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .monospacedDigit()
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
    private func generateEventName(from album: AlbumInfo) -> String {
        // 앨범명만 반환 (날짜는 GoogleDriveService에서 폴더명에 추가함)
        return album.title
    }
    
    private func startUpload(album: AlbumInfo) async {
        // 앨범에서 PHAsset 가져오기
        let assets = PHAsset.fetchAssets(in: album.collection, options: nil)
        var assetArray: [PHAsset] = []
        assets.enumerateObjects { asset, _, _ in
            assetArray.append(asset)
        }
        guard !assetArray.isEmpty else { return }

        switch destination {
        case .church(let archive):
            // ── 송도청 드라이브 업로드 (서버 경유, 원본) ───────────
            selectedAlbum = nil
            dismiss()
            await archive.upload(assets: assetArray, eventName: eventName)

        case .aws(let awsService, let department, let userId):
            // ── AWS S3 업로드 ─────────────────────────────────────
            print("[AlbumPicker→AWS] dept=\(department), event=\(eventName)")
            selectedAlbum = nil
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
            print("[AlbumPicker→GDrive] dept=\(department), event=\(eventName)")
            Task {
                do {
                    try await googleDrive.uploadAssets(
                        assetArray,
                        department: department,
                        eventName: eventName
                    )
                } catch {
                    print("[AlbumPicker→GDrive] Upload failed: \(error)")
                }
            }
            selectedAlbum = nil
            dismiss()
        }
    }
}

// MARK: - PHAsset 비동기 이미지 로더
struct AsyncImage: View {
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
                    .fill(AppTheme.elevated)
                    .overlay(
                        ProgressView()
                            .tint(AppTheme.textSecondary)
                            .scaleEffect(0.7)
                    )
            }
        }
        .onAppear {
            loadImage()
        }
    }
    
    private func loadImage() {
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
