import SwiftUI
import QuickLook
#if canImport(FirebaseAuth)
import FirebaseAuth
#endif

// MARK: - 아카이브 탭 (송도청 드라이브)
// AWS·개인 구글 드라이브 화면은 ArchiveView.swift에 남겨 두었고 탭에서만 뺐다.
struct ChurchArchiveView: View {
    @StateObject private var archive = ChurchArchive(client: ChurchDriveClient(token: Self.tokenForCurrentUser()))
    @EnvironmentObject private var googleDrive: GoogleDriveService
    @EnvironmentObject private var photoManager: PhotoManager
    @EnvironmentObject private var auth: AuthService

    @State private var picker: Picker?
    @State private var backgroundTask = UIBackgroundTaskIdentifier.invalid

    private enum Picker: String, CaseIterable, Identifiable {
        case album = "앨범", photos = "사진", videos = "영상", documents = "문서"
        var id: Self { self }
        var icon: String {
            switch self {
            case .album: "photo.on.rectangle.angled"
            case .photos: "photo.stack"
            case .videos: "video.fill"
            case .documents: "doc.fill"
            }
        }
    }

    // 실제 허용 여부는 서버가 다시 확인한다. 여기서는 안내만 한다.
    private var isSongdo: Bool {
        ["송도청", "songdo"].contains(auth.currentUser?.department ?? "")
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PremiumBackground(style: .warm)
                ScrollView {
                    VStack(spacing: 16) {
                        if isSongdo {
                            uploadCard
                            if !archive.queue.isEmpty { queueCard }
                            eventsCard
                        } else {
                            departmentNotice
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 20)
                }
                .refreshable { if isSongdo { await archive.loadEvents() } }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("아카이브")
                        .font(AppTheme.Typography.headline.weight(.bold))
                        .foregroundStyle(AppTheme.textPrimary)
                }
            }
            .navigationDestination(for: ChurchEvent.self) { event in
                ChurchEventView(event: event, client: archive.client)
            }
        }
        .preferredColorScheme(.dark)
        .task(id: isSongdo) { if isSongdo { await archive.loadEvents() } }
        // 화면이 꺼지면 업로드가 멈추므로 올리는 동안에는 켜 둔다.
        .onChange(of: archive.isUploading) { _, uploading in
            UIApplication.shared.isIdleTimerDisabled = uploading
            if uploading { keepRunning() } else { stopKeepingRunning() }
        }
        .sheet(item: $picker) { picker in
            Group {
                switch picker {
                case .album: AlbumPickerView(destination: .church(archive))
                case .photos: PhotoSelectionView(destination: .church(archive))
                case .videos: VideoPickerView(destination: .church(archive))
                case .documents: DocumentPickerView(destination: .church(archive))
                }
            }
            .environmentObject(photoManager)
            .environmentObject(googleDrive)
            .environmentObject(auth)
        }
    }

    /// 다른 앱으로 잠깐 나가도 올리던 파일을 마칠 시간(약 30초)을 받는다.
    private func keepRunning() {
        stopKeepingRunning()
        backgroundTask = UIApplication.shared.beginBackgroundTask { stopKeepingRunning() }
    }

    private func stopKeepingRunning() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    /// 업로드를 시작한 사람이 아직 로그인해 있을 때만 토큰을 준다.
    /// 계정을 바꾸면 401로 목록이 멈춰, 앞사람의 파일이 다음 사람 이름으로 올라가지 않는다.
    private static func tokenForCurrentUser() -> @Sendable () async throws -> String {
        #if canImport(FirebaseAuth)
        let uid = Auth.auth().currentUser?.uid
        return {
            if let user = Auth.auth().currentUser, user.uid == uid { return try await user.getIDToken() }
            throw ChurchDriveError(status: 401, message: "로그인이 필요합니다.")
        }
        #else
        return { throw ChurchDriveError(status: 401, message: "로그인이 필요합니다.") }
        #endif
    }

    // MARK: - 올리기

    private var uploadCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            cardTitle("송도청 드라이브에 올리기", icon: "arrow.up.circle.fill")
            Text("원본 화질로 연도와 행사별 폴더에 저장됩니다.")
                .font(AppTheme.Typography.caption)
                .foregroundStyle(AppTheme.textSecondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2), spacing: 10) {
                ForEach(Picker.allCases) { item in
                    Button {
                        if item == .album { photoManager.fetchAlbums() }
                        picker = item
                    } label: {
                        Label(item.rawValue, systemImage: item.icon)
                            .font(AppTheme.Typography.body.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous))
                    }
                }
            }
        }
        .modifier(ArchiveCard())
    }

    private var queueCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                cardTitle(archive.isUploading ? "올리는 중" : archive.hasFailures ? "올리지 못한 항목이 있습니다" : "모두 올렸습니다", icon: "tray.and.arrow.up.fill")
                Spacer()
                Text("\(archive.doneCount) / \(archive.queue.count)")
                    .font(AppTheme.Typography.caption.monospacedDigit())
                    .foregroundStyle(AppTheme.accent)
            }
            ProgressView(value: archive.queue.reduce(0) { $0 + $1.progress }, total: Double(archive.queue.count))
                .tint(AppTheme.accent)
            if archive.isUploading {
                Text("끝날 때까지 ZAKAR를 열어 두세요.")
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            ForEach(visibleItems) { item in queueRow(item) }
            if !archive.isUploading {
                HStack(spacing: 10) {
                    if archive.hasFailures {
                        actionButton("다시 시도", primary: true) { Task { await archive.retryFailed() } }
                    }
                    if archive.doneCount > 0 {
                        actionButton("완료 목록 지우기", primary: false) { archive.clearCompleted() }
                    }
                }
            }
        }
        .modifier(ArchiveCard())
    }

    /// 지금 올리는 것과 실패한 것을 먼저 보여 준다.
    private var visibleItems: [ChurchArchive.Item] {
        let failed = archive.queue.filter { if case .failed = $0.status { true } else { false } }
        return Array((archive.queue.filter { $0.status == .uploading } + failed).prefix(5))
    }

    private func queueRow(_ item: ChurchArchive.Item) -> some View {
        HStack(alignment: .top, spacing: 10) {
            if case .failed(let reason) = item.status {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(AppTheme.destructive)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).foregroundStyle(AppTheme.textPrimary).lineLimit(1)
                    Text(reason).foregroundStyle(AppTheme.textSecondary)
                }
            } else {
                Image(systemName: "arrow.up").foregroundStyle(AppTheme.accent)
                Text(item.name).foregroundStyle(AppTheme.textPrimary).lineLimit(1)
                Spacer()
                Text(item.progress, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.textSecondary)
            }
        }
        .font(AppTheme.Typography.caption)
    }

    // MARK: - 행사 목록

    private var eventsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            cardTitle("행사별 자료", icon: "folder.fill")
            if let message = archive.errorMessage {
                Text(message)
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(AppTheme.destructive)
                actionButton("다시 불러오기", primary: false) { Task { await archive.loadEvents() } }
            } else if !archive.hasLoadedEvents {
                ProgressView().tint(AppTheme.accent).frame(maxWidth: .infinity, minHeight: 80)
            } else if archive.events.isEmpty {
                Text("아직 올린 자료가 없습니다.")
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 60)
            }
            ForEach(Dictionary(grouping: archive.events, by: \.year).sorted { $0.key > $1.key }, id: \.key) { year, events in
                Text(verbatim: "\(year)년")
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                ForEach(events) { event in
                    NavigationLink(value: event) {
                        HStack {
                            Text(event.name)
                                .font(AppTheme.Typography.headline)
                                .foregroundStyle(AppTheme.textPrimary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(AppTheme.Typography.caption)
                                .foregroundStyle(AppTheme.textTertiary)
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 48)
                        .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous))
                    }
                }
            }
        }
        .modifier(ArchiveCard())
    }

    private var departmentNotice: some View {
        VStack(spacing: 10) {
            Image(systemName: "person.2.slash")
                .font(.title)
                .foregroundStyle(AppTheme.textTertiary)
            Text("송도청 전용 아카이브입니다")
                .font(AppTheme.Typography.headline.weight(.bold))
                .foregroundStyle(AppTheme.textPrimary)
            Text("부서가 송도청인 승인된 사용자만 올리고 볼 수 있습니다.\n부서가 잘못되었으면 관리자에게 알려 주세요.")
                .font(AppTheme.Typography.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 160)
        .modifier(ArchiveCard())
    }

    // MARK: - 조각

    private func cardTitle(_ title: String, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(AppTheme.accent)
            Text(title).foregroundStyle(AppTheme.textPrimary)
        }
        .font(AppTheme.Typography.headline.weight(.bold))
    }

    private func actionButton(_ title: String, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(AppTheme.Typography.body.weight(.semibold))
                .foregroundStyle(primary ? AppTheme.onAccent : AppTheme.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(primary ? AppTheme.accent : AppTheme.elevated,
                            in: RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous))
        }
    }
}

private struct ArchiveCard: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .background(GlassCard(cornerRadius: AppTheme.Radius.card))
    }
}

// MARK: - 행사 안의 사진

private struct ChurchEventView: View {
    let event: ChurchEvent
    let client: ChurchDriveClient

    @State private var files: [ChurchFile] = []
    @State private var nextPageToken: String?
    @State private var isLoading = false
    @State private var hasLoaded = false
    @State private var openingID: String?
    @State private var preview: URL?
    @State private var errorMessage: String?
    @State private var errorTitle = "자료를 열지 못했습니다"
    @State private var isSelecting = false
    @State private var selection: Set<String> = []
    @State private var confirmsDelete = false
    @State private var isDeleting = false

    private var canSelect: Bool { files.contains { $0.canDelete == true } }
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 3), count: 3)

    var body: some View {
        ZStack {
            PremiumBackground(style: .warm)
            ScrollView {
                LazyVGrid(columns: columns, spacing: 3) {
                    ForEach(files) { file in
                        Button {
                            if isSelecting { selection.formSymmetricDifference([file.id]) } else { Task { await open(file) } }
                        } label: {
                            ChurchThumbnail(file: file, client: client, isOpening: openingID == file.id)
                                .opacity(isSelecting && file.canDelete != true ? 0.35 : 1)
                                .overlay(alignment: .topTrailing) {
                                    if isSelecting && file.canDelete == true { selectionMark(selection.contains(file.id)) }
                                }
                        }
                        .disabled(openingID != nil || isDeleting || (isSelecting && file.canDelete != true))
                        .accessibilityLabel(file.name)
                        .accessibilityAddTraits(selection.contains(file.id) ? .isSelected : [])
                    }
                    if nextPageToken != nil {
                        ProgressView().tint(AppTheme.accent).frame(height: 80).task { await loadMore() }
                    }
                }
                .padding(3)
                if hasLoaded && files.isEmpty {
                    Text("이 행사에는 아직 자료가 없습니다.")
                        .font(AppTheme.Typography.body)
                        .foregroundStyle(AppTheme.textSecondary)
                        .padding(.top, 60)
                } else if !hasLoaded {
                    ProgressView().tint(AppTheme.accent).padding(.top, 60)
                }
            }
            .refreshable { await reload() }
        }
        .navigationTitle(event.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if canSelect || isSelecting {
                Button(isSelecting ? "취소" : "선택") {
                    isSelecting.toggle()
                    selection = []
                }
                .disabled(isDeleting)
            }
        }
        .safeAreaInset(edge: .bottom) { if isSelecting { deleteBar } }
        .alert("\(selection.count)개를 지울까요?", isPresented: $confirmsDelete) {
            Button("지우기", role: .destructive) { Task { await deleteSelected() } }
            Button("취소", role: .cancel) {}
        } message: {
            Text(ChurchDriveClient.deleteNotice)
        }
        .task { if !hasLoaded { await reload() } }
        // 시스템 미리보기: 크게 보기와 공유·저장을 함께 제공한다.
        .quickLookPreview($preview)
        .onChange(of: preview) { old, new in
            if new == nil, let old { try? FileManager.default.removeItem(at: old.deletingLastPathComponent()) }
        }
        .alert(errorTitle, isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("확인", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func selectionMark(_ isOn: Bool) -> some View {
        Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
            .font(.title3)
            .foregroundStyle(isOn ? AppTheme.onAccent : .white, isOn ? AppTheme.accent : .white)
            .shadow(radius: 2)
            .padding(6)
    }

    private var deleteBar: some View {
        VStack(spacing: 8) {
            Text("내가 올린 자료만 고를 수 있습니다. 관리자는 모두 고를 수 있습니다.")
                .font(AppTheme.Typography.caption)
                .foregroundStyle(AppTheme.textSecondary)
            Button { confirmsDelete = true } label: {
                Group {
                    if isDeleting { ProgressView().tint(AppTheme.textPrimary) }
                    else { Text(selection.isEmpty ? "지울 자료를 고르세요" : "\(selection.count)개 지우기") }
                }
                .font(AppTheme.Typography.body.weight(.semibold))
                .foregroundStyle(selection.isEmpty ? AppTheme.textSecondary : AppTheme.destructive)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous))
            }
            .disabled(selection.isEmpty || isDeleting)
        }
        .padding(16)
        .background(AppTheme.background)
    }

    private func deleteSelected() async {
        isDeleting = true
        defer { isDeleting = false }
        let result = await client.delete(files.filter { selection.contains($0.id) })
        files.removeAll { result.deleted.contains($0.id) }
        selection.subtract(result.deleted)
        if let failure = result.failure {
            errorTitle = "모두 지우지 못했습니다"
            errorMessage = failure
        } else {
            isSelecting = false
        }
    }

    private func reload() async {
        await load(pageToken: nil)
        hasLoaded = true
    }

    private func loadMore() async {
        guard let nextPageToken else { return }
        await load(pageToken: nextPageToken)
    }

    private func load(pageToken: String?) async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await client.files(eventID: event.id, pageToken: pageToken)
            files = pageToken == nil ? page.files : files + page.files
            nextPageToken = page.nextPageToken
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            nextPageToken = nil  // 같은 요청을 끝없이 되풀이하지 않는다. 당겨서 새로고침하면 다시 시작한다.
            errorTitle = "자료를 열지 못했습니다"
            errorMessage = error.localizedDescription
        }
    }

    private func open(_ file: ChurchFile) async {
        openingID = file.id
        defer { openingID = nil }
        do {
            preview = try await client.download(file)
        } catch {
            errorTitle = "자료를 열지 못했습니다"
            errorMessage = error.localizedDescription
        }
    }
}

private struct ChurchThumbnail: View {
    let file: ChurchFile
    let client: ChurchDriveClient
    let isOpening: Bool

    @State private var image: UIImage?
    private static let cache = NSCache<NSString, UIImage>()

    var body: some View {
        AppTheme.elevated
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: file.isVideo ? "video.fill" : file.contentType.hasPrefix("image/") ? "photo" : "doc.fill")
                        Text(file.name).font(AppTheme.Typography.badge).lineLimit(2)
                    }
                    .foregroundStyle(AppTheme.textTertiary)
                    .padding(6)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if file.isVideo && image != nil {
                    Image(systemName: "play.fill").font(.caption2).foregroundStyle(.white).padding(6)
                }
            }
            .overlay {
                if isOpening {
                    AppTheme.background.opacity(0.6)
                    ProgressView().tint(AppTheme.accent)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.photo, style: .continuous))
            .contentShape(Rectangle())
            .task(id: file.id) {
                guard file.hasThumbnail, image == nil else { return }
                if let cached = Self.cache.object(forKey: file.id as NSString) { image = cached; return }
                guard let data = try? await client.thumbnail(fileID: file.id), let loaded = UIImage(data: data) else { return }
                Self.cache.setObject(loaded, forKey: file.id as NSString)
                image = loaded
            }
    }
}
