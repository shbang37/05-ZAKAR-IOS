import SwiftUI
import Photos
import Combine
#if canImport(FirebaseAuth)
import FirebaseAuth
#endif

// MARK: - 통합 아카이브 탭
struct ArchiveView: View {
    @StateObject private var aws = AWSService()
    @EnvironmentObject private var googleDrive: GoogleDriveService
    @EnvironmentObject private var photoManager: PhotoManager
    @EnvironmentObject private var auth: AuthService

    // MARK: UI 상태
    @State private var selectedProvider: ArchiveProvider = .aws
    @State private var uploadMode: UploadMode = .album
    // AWS 전용 picker 표시 State
    @State private var awsShowAlbumPicker    = false
    @State private var awsShowPhotoPicker    = false
    @State private var awsShowVideoPicker    = false
    @State private var awsShowDocumentPicker = false
    // Google Drive 전용 picker 표시 State
    @State private var gdriveShowAlbumPicker    = false
    @State private var gdriveShowPhotoPicker    = false
    @State private var gdriveShowVideoPicker    = false
    @State private var gdriveShowDocumentPicker = false
    @State private var eventNameInput: String = ""
    @State private var showEventNameSheet = false
    @State private var pendingAssets: [PHAsset] = []
    @State private var pendingFileType: UploadMode = .album
    @State private var selectedFile: AWSArchiveFile?
    @State private var viewURL: String?
    @State private var showFileViewer = false
    @State private var fileActionError: String?

    enum UploadMode {
        case album, photos, videos, documents
        var fileType: String {
            switch self {
            case .album, .photos: return "photo"
            case .videos:         return "video"
            case .documents:      return "document"
            }
        }
        var contentType: String {
            switch self {
            case .album, .photos: return "image/heic"
            case .videos:         return "video/mp4"
            case .documents:      return "application/pdf"
            }
        }
    }

    enum ArchiveProvider: String, CaseIterable {
        case aws         = "AWS"
        case googleDrive = "Google Drive"

        var icon: String {
            switch self {
            case .aws:         return "cloud.fill"
            case .googleDrive: return "arrow.up.to.line.compact"
            }
        }
    }

    /// 업로드 목적지 — picker 뷰에 전달하여 AWS / Google Drive 중 하나를 선택
    enum UploadDestination {
        case aws(service: AWSService, department: String, userId: String)
        case googleDrive
        case church(ChurchArchive)
    }

    // MARK: - 현재 사용자 부서 정보
    private var userDepartment: String {
        auth.currentUser?.department ?? "shared"
    }
    private var userDeptKey: String {
        AWSService.s3Key(for: userDepartment)
    }
    private var userRole: String {
        auth.currentUser?.role.rawValue ?? "member"
    }
    private var userId: String {
        auth.currentUser?.id ?? "unknown"
    }

    // MARK: - body
    var body: some View {
        NavigationView {
            ZStack {
                PremiumBackground(style: .warm)

                ScrollView {
                    VStack(spacing: 20) {
                        providerPicker
                            .padding(.horizontal)
                            .padding(.top, 8)

                        if selectedProvider == .aws {
                            awsPanel
                        } else {
                            googleDrivePanel
                        }

                        Spacer(minLength: 30)
                    }
                    .padding(.vertical, 12)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("아카이브")
                        .font(AppTheme.Typography.headline.weight(.bold))
                        .foregroundStyle(AppTheme.textPrimary)
                }
            }
        }
        .preferredColorScheme(.dark)
        // AWS 인증: 앱 시작 시 Firebase 토큰으로 자동 인증
        .task {
            await authenticateAWS()
        }
        // 이벤트명 입력 Sheet
        .sheet(isPresented: $showEventNameSheet) {
            eventNameSheet
        }
        // 파일 뷰어 Sheet
        .sheet(isPresented: $showFileViewer) {
            if let urlStr = viewURL, let url = URL(string: urlStr) {
                SafariViewWrapper(url: url)
            }
        }
        // 파일 액션 오류 알림
        .alert("오류", isPresented: Binding(
            get: { fileActionError != nil },
            set: { if !$0 { fileActionError = nil } }
        )) {
            Button("확인", role: .cancel) { fileActionError = nil }
        } message: {
            Text(fileActionError ?? "")
        }
    }

    // MARK: - AWS 인증
    private func authenticateAWS() async {
        guard !aws.isAuthenticated else { return }
        guard auth.authState == .approved else { return }

        #if canImport(FirebaseAuth)
        if let firebaseUser = Auth.auth().currentUser {
            do {
                let token = try await firebaseUser.getIDToken()
                await aws.authenticate(
                    firebaseToken: token,
                    department:    userDepartment,
                    role:          userRole
                )
                if aws.isAuthenticated {
                    await aws.fetchFiles(department: userDepartment)
                }
            } catch {
                aws.errorMessage = "Firebase 토큰 오류: \(error.localizedDescription)"
            }
        }
        #else
        // Firebase 미설치 시 — 데모 모드로 인증 스킵
        print("[AWSService] Firebase 미설치: 인증 생략 (데모 모드)")
        #endif
    }

    // MARK: - 제공자 선택 피커
    private var providerPicker: some View {
        HStack(spacing: 0) {
            ForEach(ArchiveProvider.allCases, id: \.self) { provider in
                Button {
                    withAnimation(AppTheme.Motion.quick) {
                        selectedProvider = provider
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: provider.icon)
                            .font(.system(size: 13, weight: .medium))
                        Text(provider.rawValue)
                            .font(AppTheme.Typography.body.weight(.semibold))
                    }
                    .foregroundStyle(selectedProvider == provider ? AppTheme.textPrimary : AppTheme.textTertiary)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 44)
                    .background(
                        // 선택된 쪽만 한 단계 밝은 면으로 띄운다
                        RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous)
                            .fill(selectedProvider == provider
                                  ? AppTheme.elevated
                                  : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
            }
        }
        .padding(4)
        .background(GlassCard(cornerRadius: AppTheme.Radius.card))
    }

    // =========================================================
    // MARK: - AWS 패널
    // =========================================================
    private var awsPanel: some View {
        VStack(spacing: 16) {
            awsStatusCard

            if aws.isAuthenticated {
                uploadModeSelector
                awsUploadActionCard

                if !aws.uploadQueue.isEmpty {
                    awsQueueCard
                }
            } else if aws.errorMessage != nil {
                awsErrorCard
            } else {
                awsLoadingCard
            }
        }
        .padding(.horizontal)
    }

    // ── 연결 상태 카드 ─────────────────────────────────────────
    private var awsStatusCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            // 헤더
            HStack {
                ZStack {
                    Circle()
                        .fill(AppTheme.elevated)
                        .frame(width: 36, height: 36)
                    Image(systemName: "cloud.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(aws.isAuthenticated ? AppTheme.accent : AppTheme.textSecondary)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("은혜의 교회 아카이브")
                        .font(AppTheme.Typography.headline.weight(.bold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(aws.isAuthenticated
                         ? "연결됨 · AWS S3 (서울)"
                         : (aws.errorMessage != nil ? "연결 실패" : "연결 중..."))
                        .font(AppTheme.Typography.caption)
                        .foregroundStyle(aws.isAuthenticated
                                         ? AppTheme.accent
                                         : (aws.errorMessage != nil ? AppTheme.destructive : AppTheme.textTertiary))
                }

                Spacer()

                if aws.isAuthenticated {
                    Circle()
                        .fill(AppTheme.accent)
                        .frame(width: 9, height: 9)
                } else if aws.errorMessage != nil {
                    Circle()
                        .fill(AppTheme.destructive)
                        .frame(width: 9, height: 9)
                } else {
                    ProgressView().tint(AppTheme.textSecondary).scaleEffect(0.75)
                }
            }

            // 부서 & 권한 정보
            if aws.isAuthenticated, let creds = aws.credentials {
                HStack(spacing: 12) {
                    infoChip(
                        icon: "person.2.fill",
                        label: AWSService.displayName(for: creds.department),
                        color: AppTheme.accent
                    )
                    infoChip(
                        icon: "key.fill",
                        label: creds.role == "admin" ? "관리자" : (creds.role == "leader" ? "리더" : "일반"),
                        color: AppTheme.textSecondary
                    )
                    if creds.canDownload {
                        infoChip(icon: "arrow.down.circle.fill", label: "다운로드", color: AppTheme.textSecondary)
                    }
                    Spacer()
                }

                // 마지막 동기화
                if let lastSync = aws.lastSyncAt {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 10))
                            .foregroundStyle(AppTheme.textTertiary)
                        Text("마지막 동기화: \(lastSync, style: .relative) 전")
                            .font(AppTheme.Typography.badge)
                            .foregroundStyle(AppTheme.textTertiary)
                    }
                }
            }

            // 새로고침 버튼 — 보조 버튼 (떠 있는 면 + 기본 글자)
            if aws.isAuthenticated {
                Button {
                    Task { await aws.fetchFiles(department: userDepartment) }
                } label: {
                    HStack(spacing: 6) {
                        if aws.isLoadingFiles {
                            ProgressView().tint(AppTheme.textPrimary).scaleEffect(0.75)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        Text(aws.isLoadingFiles ? "불러오는 중..." : "파일 목록 새로고침")
                            .font(AppTheme.Typography.body.weight(.semibold))
                    }
                    .foregroundStyle(AppTheme.textPrimary)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 44)
                    .background(
                        RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous)
                            .fill(AppTheme.elevated)
                    )
                }
                .disabled(aws.isLoadingFiles)
            }
        }
        .padding(18)
        .background(GlassCard(cornerRadius: AppTheme.Radius.card))
    }

    // ── 파일 브라우저 카드 ─────────────────────────────────────
    private var awsFileBrowserCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "folder.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                Text("\(AWSService.displayName(for: userDeptKey)) 파일")
                    .font(AppTheme.Typography.headline.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                Text("\(aws.files.count)개")
                    .font(AppTheme.Typography.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(AppTheme.textTertiary)
            }

            if aws.isLoadingFiles {
                HStack {
                    Spacer()
                    ProgressView()
                        .tint(AppTheme.accent)
                        .scaleEffect(0.9)
                    Spacer()
                }
                .padding(.vertical, 20)

            } else if aws.files.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 32))
                        .foregroundStyle(AppTheme.textTertiary)
                    Text("업로드된 파일이 없습니다")
                        .font(AppTheme.Typography.caption)
                        .foregroundStyle(AppTheme.textTertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)

            } else {
                // 최근 10개 파일 목록
                VStack(spacing: 8) {
                    ForEach(aws.files.prefix(10)) { file in
                        AWSFileRow(
                            file: file,
                            canDownload: aws.credentials?.canDownload ?? false
                        ) { action in
                            Task { await handleFileAction(action, file: file) }
                        }
                    }
                }

                if aws.files.count > 10 {
                    Text("외 \(aws.files.count - 10)개 파일...")
                        .font(AppTheme.Typography.caption)
                        .foregroundStyle(AppTheme.textTertiary)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
        }
        .padding(16)
        .background(GlassCard(cornerRadius: AppTheme.Radius.card))
    }

    // ── 오류 카드 ──────────────────────────────────────────────
    private var awsErrorCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 28))
                .foregroundStyle(AppTheme.destructive)
            Text("AWS 연결 실패")
                .font(AppTheme.Typography.headline.weight(.bold))
                .foregroundStyle(AppTheme.textPrimary)
            Text(aws.errorMessage ?? "")
                .font(AppTheme.Typography.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .multilineTextAlignment(.center)

            Button {
                Task { await authenticateAWS() }
            } label: {
                Text("재연결")
                    .font(AppTheme.Typography.body.weight(.semibold))
                    .foregroundStyle(AppTheme.onAccent)
                    .padding(.horizontal, 24)
                    .frame(minHeight: 44)
                    .background(AppTheme.accent)
                    .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .background(GlassCard(cornerRadius: AppTheme.Radius.card))
    }

    // ── 로딩 카드 ──────────────────────────────────────────────
    private var awsLoadingCard: some View {
        VStack(spacing: 12) {
            ProgressView()
                .tint(AppTheme.accent)
                .scaleEffect(1.2)
            Text("AWS 연결 중...")
                .font(AppTheme.Typography.caption)
                .foregroundStyle(AppTheme.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(28)
        .background(GlassCard(cornerRadius: AppTheme.Radius.card))
    }

    // ── 업로드 모드 선택 ───────────────────────────────────────
    private var uploadModeSelector: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("업로드 방식 선택")
                .font(AppTheme.Typography.body.weight(.semibold))
                .foregroundStyle(AppTheme.textSecondary)
                .padding(.horizontal, 4)

            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    modeButton(icon: "photo.on.rectangle.angled", title: "앨범",  subtitle: "앨범 선택",  mode: .album,     isSelected: uploadMode == .album)
                    modeButton(icon: "photo.stack",               title: "사진",  subtitle: "개별 선택",  mode: .photos,    isSelected: uploadMode == .photos)
                }
                HStack(spacing: 10) {
                    modeButton(icon: "video.fill",                title: "영상",  subtitle: "영상 선택",  mode: .videos,    isSelected: uploadMode == .videos)
                    modeButton(icon: "doc.fill",                  title: "문서",  subtitle: "문서 선택",  mode: .documents, isSelected: uploadMode == .documents)
                }
            }
        }
        .padding(16)
        .background(GlassCard(cornerRadius: AppTheme.Radius.card))
    }

    private func modeButton(icon: String, title: String, subtitle: String,
                            mode: UploadMode, isSelected: Bool) -> some View {
        // 모드별 색 구분 대신 선택 여부만 골드로 표시 (카드 안이라 선택 칸만 떠 있는 면)
        Button {
            withAnimation(AppTheme.Motion.quick) { uploadMode = mode }
        } label: {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(isSelected ? AppTheme.accent : AppTheme.textSecondary)
                VStack(spacing: 2) {
                    Text(title)
                        .font(AppTheme.Typography.caption.weight(.semibold))
                        .foregroundStyle(isSelected ? AppTheme.textPrimary : AppTheme.textSecondary)
                    Text(subtitle)
                        .font(AppTheme.Typography.badge)
                        .foregroundStyle(isSelected ? AppTheme.accent : AppTheme.textTertiary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(isSelected ? AppTheme.elevated : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous)
                    .stroke(isSelected ? AppTheme.accent : AppTheme.hairline, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
    }

    // ── AWS 업로드 액션 카드 ───────────────────────────────────
    private var awsUploadActionCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            awsUploadSection
        }
        .padding(18)
        .background(GlassCard(cornerRadius: AppTheme.Radius.card))
    }

    private var awsUploadSection: some View {
        let (icon, title, btnLabel): (String, String, String) = {
            switch uploadMode {
            case .album:     return ("photo.on.rectangle.angled", "앨범 업로드",        "앨범 선택하기")
            case .photos:    return ("photo.stack",               "개별 사진 업로드",   "사진 선택하기")
            case .videos:    return ("video.fill",                "영상 업로드",        "영상 선택하기")
            case .documents: return ("doc.fill",                  "문서 업로드",        "문서 선택하기")
            }
        }()

        return VStack(alignment: .leading, spacing: 12) {
            // 제목
            HStack {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                Text(title)
                    .font(AppTheme.Typography.headline.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
            }

            // 경로 안내
            VStack(alignment: .leading, spacing: 6) {
                infoRow(icon: "folder",   text: "zakar/\(userDeptKey)/\(Calendar.current.component(.year, from: Date()))/이벤트명/")
                infoRow(icon: "doc.text", text: "ZAKAR_날짜_001.heic")
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous)
                    .fill(AppTheme.elevated)
            )

            // 선택 버튼
            Button {
                switch uploadMode {
                case .album:     photoManager.fetchAlbums(); awsShowAlbumPicker    = true
                case .photos:    awsShowPhotoPicker    = true
                case .videos:    awsShowVideoPicker    = true
                case .documents: awsShowDocumentPicker = true
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                    Text(btnLabel)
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
            .disabled(aws.isUploading)
        }
        // AWS 업로드용 Sheet — destination: .aws 전달
        .sheet(isPresented: $awsShowAlbumPicker) {
            AlbumPickerView(
                destination: .aws(service: aws, department: userDeptKey, userId: userId)
            )
            .environmentObject(photoManager)
            .environmentObject(googleDrive)
            .environmentObject(auth)
        }
        .sheet(isPresented: $awsShowPhotoPicker) {
            PhotoSelectionView(
                destination: .aws(service: aws, department: userDeptKey, userId: userId)
            )
            .environmentObject(photoManager)
            .environmentObject(googleDrive)
            .environmentObject(auth)
        }
        .sheet(isPresented: $awsShowVideoPicker) {
            VideoPickerView(
                destination: .aws(service: aws, department: userDeptKey, userId: userId)
            )
            .environmentObject(photoManager)
            .environmentObject(googleDrive)
            .environmentObject(auth)
        }
        .sheet(isPresented: $awsShowDocumentPicker) {
            // 문서: AWS는 현재 준비 중 — GoogleDrive destination으로 임시 처리
            DocumentPickerView(destination: .googleDrive)
                .environmentObject(googleDrive)
                .environmentObject(auth)
        }
    }

    // ── AWS 업로드 큐 카드 ─────────────────────────────────────
    private var awsQueueCard: some View {
        let doneCount  = aws.uploadQueue.filter { $0.status == .done }.count
        let total      = aws.uploadQueue.count
        let totalProg  = Double(doneCount) / Double(max(total, 1))

        return VStack(alignment: .leading, spacing: 12) {
            // 헤더
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(AppTheme.accent)
                    Text("업로드 현황")
                        .font(AppTheme.Typography.headline.weight(.bold))
                        .foregroundStyle(AppTheme.textPrimary)
                }
                Spacer()
                HStack(spacing: 4) {
                    if aws.isUploading {
                        ProgressView().tint(AppTheme.accent).scaleEffect(0.7)
                    }
                    Text("\(doneCount) / \(total)")
                        .font(AppTheme.Typography.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(AppTheme.accent)
                }
            }

            // 전체 진행률 바
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4).fill(AppTheme.elevated).frame(height: 6)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(AppTheme.accent)
                        .frame(width: geo.size.width * totalProg, height: 6)
                        .animation(.easeInOut(duration: 0.3), value: totalProg)
                }
            }
            .frame(height: 6)

            Rectangle().fill(AppTheme.hairline).frame(height: 1)

            ForEach(aws.uploadQueue.prefix(5)) { item in
                AWSUploadRow(item: item)
            }
            if aws.uploadQueue.count > 5 {
                Text("외 \(aws.uploadQueue.count - 5)개 항목...")
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(AppTheme.textTertiary)
                    .padding(.leading, 30)
            }

            if aws.uploadQueue.contains(where: { $0.status == .done }) {
                Button {
                    withAnimation(AppTheme.Motion.quick) { aws.clearCompleted() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "trash")
                            .font(.system(size: 13, weight: .semibold))
                        Text("완료 항목 정리")
                            .font(AppTheme.Typography.body.weight(.semibold))
                    }
                    .foregroundStyle(AppTheme.textPrimary)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 44)
                    .background(
                        RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous)
                            .fill(AppTheme.elevated)
                    )
                }
            }
        }
        .padding(16)
        .background(GlassCard(cornerRadius: AppTheme.Radius.card))
    }

    // MARK: - 파일 액션 처리
    enum FileAction { case view, download }

    private func handleFileAction(_ action: FileAction, file: AWSArchiveFile) async {
        do {
            switch action {
            case .view:
                let url = try await aws.getViewURL(fileId: file.fileId, userId: userId)
                viewURL = url
                showFileViewer = true
            case .download:
                let url = try await aws.getDownloadURL(fileId: file.fileId, userId: userId)
                if let urlObj = URL(string: url) {
                    await UIApplication.shared.open(urlObj)
                }
            }
        } catch {
            fileActionError = error.localizedDescription
        }
    }

    // MARK: - 이벤트명 입력 Sheet
    private var eventNameSheet: some View {
        NavigationView {
            ZStack {
                // 시트는 떠 있는 면, 입력칸은 한 단계 어두운 카드 면으로 구분
                AppTheme.elevated.ignoresSafeArea()
                VStack(spacing: 20) {
                    Text("이벤트명을 입력하세요")
                        .font(AppTheme.Typography.headline.weight(.bold))
                        .foregroundStyle(AppTheme.textPrimary)
                    TextField("예: 수련회, 주일예배, 창립기념", text: $eventNameInput)
                        .font(AppTheme.Typography.body)
                        .foregroundStyle(AppTheme.textPrimary)
                        .tint(AppTheme.accent)
                        .padding(14)
                        .background(GlassCard(cornerRadius: AppTheme.Radius.button))
                    Button {
                        showEventNameSheet = false
                        let assets   = pendingAssets
                        let evtName  = eventNameInput.isEmpty ? "general" : eventNameInput
                        Task {
                            await aws.enqueueAndUpload(
                                assets:     assets,
                                department: userDepartment,
                                eventName:  evtName,
                                userId:     userId
                            )
                        }
                        eventNameInput = ""
                        pendingAssets  = []
                    } label: {
                        Text("업로드 시작")
                            .font(AppTheme.Typography.headline.weight(.bold))
                            .foregroundStyle(AppTheme.onAccent)
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .background(AppTheme.accent)
                            .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous))
                    }
                    Spacer()
                }
                .padding(24)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") {
                        showEventNameSheet = false
                        pendingAssets = []
                        eventNameInput = ""
                    }
                    .foregroundStyle(AppTheme.textPrimary)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    // =========================================================
    // MARK: - Google Drive 패널 (기존 유지)
    // =========================================================
    private var googleDrivePanel: some View {
        VStack(spacing: 16) {
            googleDriveStatusCard
            if googleDrive.isLinked {
                uploadModeSelector
                googleDriveUploadActionCard

                if !googleDrive.uploadQueue.isEmpty {
                    driveQueueCard
                }
            } else {
                googleDriveGuideCard
            }
        }
        .padding(.horizontal)
        .alert("연결 오류", isPresented: Binding(
            get: { googleDrive.linkError != nil },
            set: { if !$0 { googleDrive.linkError = nil } }
        )) {
            Button("확인", role: .cancel) { googleDrive.linkError = nil }
        } message: {
            Text(googleDrive.linkError ?? "")
        }
        // Google Drive 업로드용 Sheet — destination: .googleDrive 전달
        .sheet(isPresented: $gdriveShowAlbumPicker) {
            AlbumPickerView(destination: .googleDrive)
                .environmentObject(photoManager)
                .environmentObject(googleDrive)
                .environmentObject(auth)
        }
        .sheet(isPresented: $gdriveShowPhotoPicker) {
            PhotoSelectionView(destination: .googleDrive)
                .environmentObject(photoManager)
                .environmentObject(googleDrive)
                .environmentObject(auth)
        }
        .sheet(isPresented: $gdriveShowVideoPicker) {
            VideoPickerView(destination: .googleDrive)
                .environmentObject(photoManager)
                .environmentObject(googleDrive)
                .environmentObject(auth)
        }
        .sheet(isPresented: $gdriveShowDocumentPicker) {
            DocumentPickerView(destination: .googleDrive)
                .environmentObject(googleDrive)
                .environmentObject(auth)
        }
    }

    private var googleDriveStatusCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "g.circle.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(googleDrive.isLinked ? AppTheme.accent : AppTheme.textSecondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Google Drive")
                        .font(AppTheme.Typography.headline.weight(.bold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(googleDrive.isLinked ? "계정 연결됨" : (googleDrive.isLinking ? "연결 중..." : "연결되지 않음"))
                        .font(AppTheme.Typography.caption)
                        .foregroundStyle(googleDrive.isLinked ? AppTheme.accent : AppTheme.textTertiary)
                }
                Spacer()
                if googleDrive.isLinking {
                    ProgressView().tint(AppTheme.textSecondary).scaleEffect(0.75)
                } else {
                    Circle()
                        .fill(googleDrive.isLinked ? AppTheme.accent : AppTheme.textTertiary)
                        .frame(width: 9, height: 9)
                }
            }

            if let lastSync = googleDrive.lastSyncAt, googleDrive.isLinked {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 11))
                        .foregroundStyle(AppTheme.textTertiary)
                    Text("마지막 동기화: \(lastSync, style: .relative) 전")
                        .font(AppTheme.Typography.caption)
                        .foregroundStyle(AppTheme.textTertiary)
                }
            }

            // Drive 열기 — 보조 버튼
            if googleDrive.isLinked {
                Button {
                    if let url = URL(string: "https://drive.google.com/drive/folders/root") {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.up.forward.square")
                            .font(.system(size: 14, weight: .semibold))
                        Text("Google Drive 열기")
                            .font(AppTheme.Typography.body.weight(.semibold))
                    }
                    .foregroundStyle(AppTheme.textPrimary)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 44)
                    .background(
                        RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous)
                            .fill(AppTheme.elevated)
                    )
                }
            }

            // 연결 = 주요 버튼(골드), 연결 해제 = 삭제 버튼(빨강)
            Button {
                Task {
                    if googleDrive.isLinked { googleDrive.unlink() }
                    else { await googleDrive.link() }
                }
            } label: {
                HStack(spacing: 6) {
                    if googleDrive.isLinking {
                        ProgressView().tint(AppTheme.onAccent).scaleEffect(0.75)
                    } else {
                        Image(systemName: googleDrive.isLinked ? "link.badge.minus" : "link")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    Text(googleDrive.isLinking ? "Google 로그인 중..." :
                         (googleDrive.isLinked ? "연결 해제" : "Google 계정 연결"))
                        .font(AppTheme.Typography.headline.weight(.bold))
                }
                .foregroundStyle(AppTheme.onAccent)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(googleDrive.isLinked ? AppTheme.destructive : AppTheme.accent)
                .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous))
            }
            .disabled(googleDrive.isLinking)
        }
        .padding(18)
        .background(GlassCard(cornerRadius: AppTheme.Radius.card))
    }

    private var googleDriveUploadActionCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch uploadMode {
            case .album:     albumUploadSection
            case .photos:    photosUploadSection
            case .videos:    videosUploadSection
            case .documents: documentsUploadSection
            }
        }
        .padding(18)
        .background(GlassCard(cornerRadius: AppTheme.Radius.card))
    }

    private var albumUploadSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(AppTheme.accent)
                Text("앨범 선택 업로드")
                    .font(AppTheme.Typography.headline.weight(.bold)).foregroundStyle(AppTheme.textPrimary)
            }
            Text("사진 앨범을 선택하면 자동으로 폴더명이 생성되고 파일명이 변환됩니다.")
                .font(AppTheme.Typography.caption).foregroundStyle(AppTheme.textSecondary).lineSpacing(3)
            Button { photoManager.fetchAlbums(); gdriveShowAlbumPicker = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "photo.on.rectangle.angled").font(.system(size: 14, weight: .semibold))
                    Text("앨범 선택하기").font(AppTheme.Typography.headline.weight(.bold))
                }
                .foregroundStyle(AppTheme.onAccent).frame(maxWidth: .infinity).frame(height: 52)
                .background(RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous).fill(AppTheme.accent))
            }
        }
    }

    private var photosUploadSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "photo.stack").font(.system(size: 14, weight: .semibold)).foregroundStyle(AppTheme.accent)
                Text("개별 사진 선택 업로드").font(AppTheme.Typography.headline.weight(.bold)).foregroundStyle(AppTheme.textPrimary)
            }
            Text("원하는 사진만 선택하여 업로드합니다.")
                .font(AppTheme.Typography.caption).foregroundStyle(AppTheme.textSecondary).lineSpacing(3)
            Button { gdriveShowPhotoPicker = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "photo.stack").font(.system(size: 14, weight: .semibold))
                    Text("사진 선택하기").font(AppTheme.Typography.headline.weight(.bold))
                }
                .foregroundStyle(AppTheme.onAccent).frame(maxWidth: .infinity).frame(height: 52)
                .background(RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous).fill(AppTheme.accent))
            }
        }
    }

    private var videosUploadSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "video.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(AppTheme.accent)
                Text("영상 선택 업로드").font(AppTheme.Typography.headline.weight(.bold)).foregroundStyle(AppTheme.textPrimary)
            }
            Text("MP4, MOV 등의 영상 파일을 지원합니다.")
                .font(AppTheme.Typography.caption).foregroundStyle(AppTheme.textSecondary).lineSpacing(3)
            Button { gdriveShowVideoPicker = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "video.fill").font(.system(size: 14, weight: .semibold))
                    Text("영상 선택하기").font(AppTheme.Typography.headline.weight(.bold))
                }
                .foregroundStyle(AppTheme.onAccent).frame(maxWidth: .infinity).frame(height: 52)
                .background(RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous).fill(AppTheme.accent))
            }
        }
    }

    private var documentsUploadSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "doc.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(AppTheme.accent)
                Text("문서 선택 업로드").font(AppTheme.Typography.headline.weight(.bold)).foregroundStyle(AppTheme.textPrimary)
            }
            Text("PDF, Word, Excel, PowerPoint 등을 지원합니다.")
                .font(AppTheme.Typography.caption).foregroundStyle(AppTheme.textSecondary).lineSpacing(3)
            Button { gdriveShowDocumentPicker = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "doc.fill").font(.system(size: 14, weight: .semibold))
                    Text("문서 선택하기").font(AppTheme.Typography.headline.weight(.bold))
                }
                .foregroundStyle(AppTheme.onAccent).frame(maxWidth: .infinity).frame(height: 52)
                .background(RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous).fill(AppTheme.accent))
            }
        }
    }

    private var googleDriveGuideCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("연동 설정 안내", systemImage: "info.circle")
                .font(AppTheme.Typography.caption.weight(.semibold)).foregroundStyle(AppTheme.textSecondary)
            VStack(alignment: .leading, spacing: 6) {
                guideStep(num: "1", text: "Google Cloud Console → 새 프로젝트 생성")
                guideStep(num: "2", text: "OAuth 2.0 클라이언트 ID → iOS 앱 선택")
                guideStep(num: "3", text: "번들 ID: 앱과 동일하게 입력")
                guideStep(num: "4", text: "발급된 Client ID를 GoogleDriveService.swift에 입력")
            }
        }
        .padding(16)
        .background(GlassCard(cornerRadius: AppTheme.Radius.card))
    }

    private func guideStep(num: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(num)
                .font(AppTheme.Typography.badge.weight(.bold).monospacedDigit())
                .foregroundStyle(AppTheme.textSecondary)
                .frame(width: 16, height: 16)
                .background(AppTheme.elevated)
                .clipShape(Circle())
            Text(text)
                .font(AppTheme.Typography.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(2)
        }
    }

    private var driveQueueCard: some View {
        let doneCount    = googleDrive.uploadQueue.filter { $0.status == .done }.count
        let uploadingCnt = googleDrive.uploadQueue.filter { $0.status == .uploading }.count
        let totalProg    = Double(doneCount) / Double(max(googleDrive.uploadQueue.count, 1))

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 16, weight: .semibold)).foregroundStyle(AppTheme.accent)
                    Text("업로드 현황")
                        .font(AppTheme.Typography.headline.weight(.bold)).foregroundStyle(AppTheme.textPrimary)
                }
                Spacer()
                HStack(spacing: 4) {
                    if uploadingCnt > 0 { ProgressView().tint(AppTheme.accent).scaleEffect(0.7) }
                    Text("\(doneCount) / \(googleDrive.uploadQueue.count)")
                        .font(AppTheme.Typography.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(AppTheme.accent)
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4).fill(AppTheme.elevated).frame(height: 6)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(AppTheme.accent)
                        .frame(width: geo.size.width * totalProg, height: 6)
                        .animation(.easeInOut(duration: 0.3), value: totalProg)
                }
            }
            .frame(height: 6)
            Rectangle().fill(AppTheme.hairline).frame(height: 1)
            ForEach(googleDrive.uploadQueue.prefix(5)) { item in DriveUploadRow(item: item) }
            if googleDrive.uploadQueue.count > 5 {
                Text("외 \(googleDrive.uploadQueue.count - 5)개 항목...")
                    .font(AppTheme.Typography.caption).foregroundStyle(AppTheme.textTertiary).padding(.leading, 30)
            }
            if googleDrive.uploadQueue.contains(where: { $0.status == .done }) {
                Button {
                    withAnimation(AppTheme.Motion.quick) { googleDrive.clearCompletedUploads() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "trash").font(.system(size: 13, weight: .semibold))
                        Text("완료 항목 정리").font(AppTheme.Typography.body.weight(.semibold))
                    }
                    .foregroundStyle(AppTheme.textPrimary)
                    .frame(maxWidth: .infinity).frame(minHeight: 44)
                    .background(RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous)
                        .fill(AppTheme.elevated))
                }
            }
        }
        .padding(16)
        .background(GlassCard(cornerRadius: AppTheme.Radius.card))
    }

    // MARK: - 공통 유틸 뷰
    /// 카드 안 칩 — 떠 있는 면 + 옅은 테두리, 의미는 글자색(color)으로만 구분
    private func infoChip(icon: String, label: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(color)
            Text(label)
                .font(AppTheme.Typography.badge.weight(.semibold))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(AppTheme.elevated)
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous)
                .stroke(AppTheme.hairline, lineWidth: 1)
        )
    }

    private func infoRow(icon: String, text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 10))
                .foregroundStyle(AppTheme.textTertiary)
                .frame(width: 14)
            Text(text)
                .font(AppTheme.Typography.badge.monospaced())
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(1)
        }
    }
}

// MARK: - AWS 파일 행
struct AWSFileRow: View {
    let file: AWSArchiveFile
    let canDownload: Bool
    let onAction: (ArchiveView.FileAction) -> Void

    var body: some View {
        HStack(spacing: 12) {
            // 파일 타입 아이콘
            ZStack {
                Circle()
                    .fill(AppTheme.elevated)
                    .frame(width: 34, height: 34)
                Image(systemName: file.fileIcon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(iconColor)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(file.originalName)
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                HStack(spacing: 8) {
                    Text(file.eventName.isEmpty ? "일반" : file.eventName)
                        .font(AppTheme.Typography.badge)
                        .foregroundStyle(AppTheme.textTertiary)
                    Text("·")
                        .font(AppTheme.Typography.badge)
                        .foregroundStyle(AppTheme.textTertiary)
                    Text(file.uploadedDate)
                        .font(AppTheme.Typography.badge)
                        .foregroundStyle(AppTheme.textTertiary)
                }
            }

            Spacer()

            // 버튼 — 보이는 원은 32pt, 누르는 영역은 44pt
            HStack(spacing: 0) {
                // 보기
                Button { onAction(.view) } label: {
                    Image(systemName: "eye.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppTheme.accent)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(AppTheme.elevated))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }

                // 다운로드 (권한 있을 때만)
                if canDownload {
                    Button { onAction(.download) } label: {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(AppTheme.elevated))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                }
            }
        }
        .padding(.vertical, 2)
        .padding(.horizontal, 4)
    }

    private var iconColor: Color {
        switch file.fileType {
        case "photo":    return AppTheme.accent
        case "video":    return AppTheme.textSecondary
        case "document": return AppTheme.textSecondary
        default:         return AppTheme.textTertiary
        }
    }
}

// MARK: - AWS 업로드 항목 행
struct AWSUploadRow: View {
    let item: AWSUploadItem

    var statusColor: Color {
        switch item.status {
        case .waiting:   return AppTheme.textTertiary
        case .uploading: return AppTheme.accent
        case .done:      return AppTheme.accent
        case .failed:    return AppTheme.destructive
        }
    }

    var statusIcon: String {
        switch item.status {
        case .waiting:   return "clock"
        case .uploading: return "arrow.up.circle.fill"
        case .done:      return "checkmark.circle.fill"
        case .failed:    return "xmark.circle.fill"
        }
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(AppTheme.elevated).frame(width: 32, height: 32)
                    Image(systemName: statusIcon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(statusColor)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.filename)
                        .font(AppTheme.Typography.caption)
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(item.size)
                            .font(AppTheme.Typography.badge).foregroundStyle(AppTheme.textTertiary)
                        if item.status == .uploading {
                            Text("•").font(AppTheme.Typography.badge).foregroundStyle(AppTheme.textTertiary)
                            Text("\(Int(item.progress * 100))%")
                                .font(AppTheme.Typography.badge.weight(.semibold).monospacedDigit())
                                .foregroundStyle(AppTheme.accent)
                        }
                    }
                }

                Spacer()

                Image(systemName: statusIcon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(statusColor)
            }

            // 진행률 바
            if item.status == .uploading || item.status == .done {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 2.5).fill(AppTheme.elevated).frame(height: 4)
                        RoundedRectangle(cornerRadius: 2.5)
                            .fill(AppTheme.accent)
                            .frame(width: geo.size.width * item.progress, height: 4)
                            .animation(.easeInOut(duration: 0.2), value: item.progress)
                    }
                }
                .frame(height: 4)
                .padding(.leading, 42)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
    }
}

// MARK: - Google Drive 업로드 행 (기존 유지)
struct DriveUploadRow: View {
    let item: DriveUploadItem

    var statusColor: Color {
        switch item.status {
        case .waiting:   return AppTheme.textTertiary
        case .uploading: return AppTheme.accent
        case .done:      return AppTheme.accent
        case .failed:    return AppTheme.destructive
        }
    }

    var statusIcon: String {
        switch item.status {
        case .waiting:   return "clock"
        case .uploading: return "arrow.up.circle.fill"
        case .done:      return "checkmark.circle.fill"
        case .failed:    return "xmark.circle.fill"
        }
    }

    var fileIcon: String {
        let ext = (item.filename as NSString).pathExtension.lowercased()
        switch ext {
        case "jpg", "jpeg", "png", "heic", "heif": return "photo.fill"
        case "mp4", "mov", "m4v":                  return "video.fill"
        case "pdf":                                 return "doc.fill"
        case "doc", "docx":                        return "doc.text.fill"
        case "xls", "xlsx":                        return "tablecells.fill"
        case "ppt", "pptx":                        return "play.rectangle.fill"
        default:                                    return "doc.fill"
        }
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(AppTheme.elevated).frame(width: 32, height: 32)
                    Image(systemName: fileIcon)
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(statusColor)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.filename)
                        .font(AppTheme.Typography.caption).foregroundStyle(AppTheme.textPrimary).lineLimit(1)
                    HStack(spacing: 6) {
                        Text(item.size).font(AppTheme.Typography.badge).foregroundStyle(AppTheme.textTertiary)
                        if item.status == .uploading {
                            Text("•").font(AppTheme.Typography.badge).foregroundStyle(AppTheme.textTertiary)
                            Text("\(Int(item.progress * 100))%")
                                .font(AppTheme.Typography.badge.weight(.semibold).monospacedDigit())
                                .foregroundStyle(AppTheme.accent)
                        }
                    }
                }
                Spacer()
                Image(systemName: statusIcon)
                    .font(.system(size: 16, weight: .semibold)).foregroundStyle(statusColor)
                    .symbolEffect(.pulse, options: .repeating, value: item.status == .uploading)
            }
            if item.status == .uploading || item.status == .done {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 2.5).fill(AppTheme.elevated).frame(height: 4)
                        RoundedRectangle(cornerRadius: 2.5)
                            .fill(AppTheme.accent)
                            .frame(width: geo.size.width * item.progress, height: 4)
                            .animation(.easeInOut(duration: 0.2), value: item.progress)
                    }
                }
                .frame(height: 4).padding(.leading, 42)
            }
        }
        .padding(.vertical, 8).padding(.horizontal, 6)
    }
}

// MARK: - Safari View (파일 뷰어용)
import SafariServices

struct SafariViewWrapper: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }
    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}

#Preview {
    ArchiveView()
        .environmentObject(PhotoManager())
        .environmentObject(GoogleDriveService(userID: "preview-user"))
        .environmentObject(AuthService())
}
