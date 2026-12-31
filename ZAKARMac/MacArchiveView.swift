import SwiftUI
import Photos
import PhotosUI
import QuickLook
import AppKit

// ============================================================
// MacArchiveView — 송도청 드라이브 아카이브
// 올리기(사진 보관함 · 앨범 · Finder 드래그) · 진행 상황 · 행사별 자료 보기와 저장
// ============================================================

struct MacArchiveView: View {
    @EnvironmentObject private var auth: MacAuthService
    @EnvironmentObject private var archive: ChurchArchive
    @EnvironmentObject private var appState: MacAppState
    @EnvironmentObject private var photoManager: PhotoManager

    @State private var openEvent: ChurchEvent?
    @State private var isPickingPhotos = false
    @State private var pickedItems: [PhotosPickerItem] = []
    @State private var isDropTarget = false

    var body: some View {
        if !auth.canArchive {
            MacPlaceholderView(systemImage: "person.2.slash", title: "송도청 전용 아카이브입니다",
                               subtitle: "부서가 송도청인 승인된 사용자만 올리고 볼 수 있습니다.")
        } else if let openEvent {
            MacEventFilesView(event: openEvent, client: archive.client) { self.openEvent = nil }
        } else {
            overview
        }
    }

    private var overview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text("송도청 아카이브").font(.title3.weight(.semibold)).foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    Button { Task { await archive.loadEvents() } } label: { Label("새로고침", systemImage: "arrow.clockwise") }
                        .disabled(archive.isLoadingEvents)
                }
                uploadArea
                if !archive.queue.isEmpty { queueCard }
                eventsSection
            }
            .padding(24)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .task { if !archive.hasLoadedEvents { await archive.loadEvents() } }
        .photosPicker(isPresented: $isPickingPhotos, selection: $pickedItems, matching: .any(of: [.images, .videos]),
                      photoLibrary: .shared())
        .onChange(of: pickedItems) { _, items in
            guard !items.isEmpty else { return }
            pickedItems = []
            let ids = items.compactMap(\.itemIdentifier).joined(separator: "\n")
            appState.archiveRequest = ArchiveUploadRequest(drops: [.assetIDs(ids)])
            if appState.archiveRequest == nil { appState.showToast("고른 사진을 읽지 못했습니다") }
        }
    }

    // MARK: - 올리기

    private var uploadArea: some View {
        VStack(spacing: 14) {
            Image(systemName: "arrow.up.doc.on.clipboard").font(.system(size: 30, weight: .light)).foregroundStyle(AppTheme.accent)
            Text("Finder에서 사진·영상·문서나 폴더를 끌어다 놓으세요")
                .font(.headline).foregroundStyle(AppTheme.textPrimary)
            Text("원본 화질로 연도와 행사별 폴더에 저장됩니다.").font(.callout).foregroundStyle(AppTheme.textSecondary)
            HStack(spacing: 10) {
                Button("사진 보관함에서") { isPickingPhotos = true }.buttonStyle(MacActionButtonStyle())
                Menu("앨범 전체") {
                    ForEach(photoManager.albums) { album in
                        Button("\(album.title) (\(album.assetCount))") { requestAlbum(album) }
                    }
                }
                .fixedSize()
                .disabled(photoManager.albums.isEmpty)
                Button("파일 선택…") {
                    if let request = ArchiveUploadRequest.chooseFromFinder() { appState.archiveRequest = request }
                }
                .buttonStyle(MacActionButtonStyle(primary: false))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .background(isDropTarget ? AppTheme.elevated : AppTheme.card,
                    in: RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous)
            .strokeBorder(isDropTarget ? AppTheme.accent : AppTheme.hairline, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
        .contentShape(Rectangle())
        .dropDestination(for: ArchiveDrop.self) { drops, _ in
            guard let request = ArchiveUploadRequest(drops: drops) else { return false }
            appState.archiveRequest = request
            return true
        } isTargeted: { isDropTarget = $0 }
    }

    private func requestAlbum(_ album: AlbumInfo) {
        var assets: [PHAsset] = []
        PHAsset.fetchAssets(in: album.collection, options: nil).enumerateObjects { asset, _, _ in assets.append(asset) }
        guard !assets.isEmpty else { return appState.showToast("‘\(album.title)’ 앨범이 비어 있습니다") }
        appState.archiveRequest = ArchiveUploadRequest(assets: assets, suggestedName: album.title)
    }

    private var queueCard: some View {
        let failures = archive.queue.compactMap { item -> (id: UUID, name: String, reason: String)? in
            if case .failed(let reason) = item.status { (item.id, item.name, reason) } else { nil }
        }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(archive.isUploading ? "올리는 중" : failures.isEmpty ? "모두 올렸습니다" : "올리지 못한 항목이 있습니다")
                    .font(.headline).foregroundStyle(AppTheme.textPrimary)
                Spacer()
                Text("\(archive.doneCount) / \(archive.queue.count)").font(.callout.monospacedDigit()).foregroundStyle(AppTheme.accent)
            }
            ProgressView(value: archive.queue.reduce(0) { $0 + $1.progress }, total: Double(archive.queue.count)).tint(AppTheme.accent)
            ForEach(archive.queue.filter { $0.status == .uploading }) { current in
                HStack {
                    Text(current.name).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(current.progress, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                }
                .font(.callout).foregroundStyle(AppTheme.textSecondary)
            }
            if archive.isUploading {
                Text("다른 화면을 써도 계속 올라갑니다. Mac 덮개는 열어 두세요.").font(.caption).foregroundStyle(AppTheme.textTertiary)
            }
            ForEach(failures.prefix(5), id: \.id) { failure in
                VStack(alignment: .leading, spacing: 2) {
                    Text(failure.name).foregroundStyle(AppTheme.textPrimary).lineLimit(1)
                    Text(failure.reason).foregroundStyle(AppTheme.destructive)
                }
                .font(.callout)
            }
            if failures.count > 5 {
                Text("그 밖에 \(failures.count - 5)개").font(.caption).foregroundStyle(AppTheme.textSecondary)
            }
            if !archive.isUploading {
                HStack(spacing: 10) {
                    if !failures.isEmpty {
                        Button("다시 시도") { Task { await archive.retryFailed() } }.buttonStyle(MacActionButtonStyle())
                    }
                    if archive.doneCount > 0 {
                        Button("완료 목록 지우기") { archive.clearCompleted() }.buttonStyle(MacActionButtonStyle(primary: false))
                    }
                }
            }
        }
        .padding(18)
        .background(AppTheme.card, in: RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous))
    }

    // MARK: - 행사 목록

    @ViewBuilder
    private var eventsSection: some View {
        Text("행사별 자료").font(.headline).foregroundStyle(AppTheme.textPrimary)
        if let message = archive.errorMessage {
            Text(message).font(.callout).foregroundStyle(AppTheme.destructive)
        } else if !archive.hasLoadedEvents {
            ProgressView().tint(AppTheme.accent).frame(maxWidth: .infinity, minHeight: 80)
        } else if archive.events.isEmpty {
            Text("아직 올린 자료가 없습니다.").font(.callout).foregroundStyle(AppTheme.textSecondary)
        }
        ForEach(Dictionary(grouping: archive.events, by: \.year).sorted { $0.key > $1.key }, id: \.key) { year, events in
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: "\(year)년").font(.callout).foregroundStyle(AppTheme.textSecondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 10)], spacing: 10) {
                    ForEach(events) { event in
                        Button { openEvent = event } label: {
                            HStack {
                                Image(systemName: "folder").foregroundStyle(AppTheme.accent)
                                Text(event.name).foregroundStyle(AppTheme.textPrimary).lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, 14)
                            .frame(minHeight: 46)
                            .background(AppTheme.card, in: RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

// MARK: - 행사 안의 자료

private struct MacEventFilesView: View {
    let event: ChurchEvent
    let client: ChurchDriveClient
    let onBack: () -> Void

    @EnvironmentObject private var appState: MacAppState
    @State private var files: [ChurchFile] = []
    @State private var nextPageToken: String?
    @State private var isLoading = false
    @State private var hasLoaded = false
    @State private var deleting: [ChurchFile] = []
    @State private var selection: Set<String> = []
    @State private var openingID: String?
    @State private var preview: URL?
    @State private var saveProgress: String?
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(AppTheme.hairline)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160, maximum: 160), spacing: 6)], spacing: 6) {
                    ForEach(files) { file in cell(file) }
                    if nextPageToken != nil {
                        ProgressView().frame(height: 80).task(id: nextPageToken) { await load(pageToken: nextPageToken) }
                    }
                }
                .padding(16)
                if !hasLoaded {
                    ProgressView().tint(AppTheme.accent).padding(.top, 60)
                } else if files.isEmpty {
                    Text("이 행사에는 아직 자료가 없습니다.").foregroundStyle(AppTheme.textSecondary).padding(.top, 60)
                }
            }
        }
        .task { await reload() }
        .quickLookPreview($preview)
        .onChange(of: preview) { old, new in
            if new == nil, let old { try? FileManager.default.removeItem(at: old.deletingLastPathComponent()) }
        }
        .alert("자료를 처리하지 못했습니다", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) { Button("확인", role: .cancel) {} } message: { Text(errorMessage ?? "") }
        .alert("\(deleting.count)개를 지울까요?", isPresented: Binding(
            get: { !deleting.isEmpty }, set: { if !$0 { deleting = [] } }
        )) {
            let targets = deleting
            Button("지우기", role: .destructive) { Task { await delete(targets) } }
            Button("취소", role: .cancel) {}
        } message: { Text(ChurchDriveClient.deleteNotice) }
    }

    /// 고른 자료 가운데 지울 수 있는 것 (올린 사람과 관리자만)
    private var deletable: [ChurchFile] { files.filter { selection.contains($0.id) && $0.canDelete == true } }

    private func delete(_ targets: [ChurchFile]) async {
        guard saveProgress == nil else { return }
        saveProgress = "지우는 중…"
        defer { saveProgress = nil }
        let result = await client.delete(targets)
        files.removeAll { result.deleted.contains($0.id) }
        selection.subtract(result.deleted)
        if let failure = result.failure { errorMessage = failure } else { appState.showToast("\(targets.count)개를 지웠습니다") }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button(action: onBack) { Label("아카이브", systemImage: "chevron.left") }
                .disabled(saveProgress != nil)
            Text(event.name).font(.title3.weight(.semibold)).foregroundStyle(AppTheme.textPrimary).lineLimit(1)
            Text(verbatim: "\(event.year)년").font(.callout).foregroundStyle(AppTheme.textSecondary)
            Spacer()
            if let saveProgress {
                ProgressView().controlSize(.small)
                Text(saveProgress).font(.callout).foregroundStyle(AppTheme.textSecondary)
            } else {
                Button { Task { await reload() } } label: { Label("새로고침", systemImage: "arrow.clockwise") }
                    .disabled(isLoading)
                if !selection.isEmpty {
                    Button("\(deletable.count)개 지우기…") { deleting = deletable }
                        .disabled(deletable.isEmpty)
                        .help("올린 사람과 관리자만 지울 수 있습니다")
                }
                Button(selection.isEmpty ? "모두 저장…" : "\(selection.count)개 저장…") {
                    let chosen = selection
                    Task { await save(onlyIDs: chosen.isEmpty ? nil : chosen) }
                }
                .buttonStyle(MacActionButtonStyle())
                .disabled(files.isEmpty)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private func cell(_ file: ChurchFile) -> some View {
        let isSelected = selection.contains(file.id)
        return MacChurchThumbnail(file: file, client: client, isOpening: openingID == file.id)
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(isSelected ? AppTheme.accent : AppTheme.hairline, lineWidth: isSelected ? 3 : 1)
            }
            .onTapGesture(count: 2) { Task { await open(file) } }
            .simultaneousGesture(TapGesture().onEnded {
                if NSEvent.modifierFlags.contains(.command) {
                    if isSelected { selection.remove(file.id) } else { selection.insert(file.id) }
                } else {
                    selection = [file.id]
                }
            })
            .contextMenu {
                Button("열기") { Task { await open(file) } }
                Button("저장…") { Task { await save(onlyIDs: [file.id]) } }.disabled(saveProgress != nil)
                if file.canDelete == true {
                    Divider()
                    let targets = isSelected ? deletable : [file]
                    Button("\(targets.count)개 지우기…", role: .destructive) { deleting = targets }.disabled(saveProgress != nil)
                }
            }
            .help("\(file.name)\n더블클릭하면 크게 봅니다")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(file.name)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { Task { await open(file) } }
    }

    private func reload() async {
        selection = []
        await load(pageToken: nil)
        hasLoaded = true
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
            nextPageToken = nil  // 같은 요청을 끝없이 되풀이하지 않는다.
            errorMessage = error.localizedDescription
        }
    }

    private func open(_ file: ChurchFile) async {
        guard openingID == nil else { return }
        openingID = file.id
        defer { openingID = nil }
        do { preview = try await client.download(file) } catch { errorMessage = error.localizedDescription }
    }

    /// 고른 폴더에 원본을 저장한다. 같은 이름이 있으면 덮어쓰지 않고 번호를 붙인다.
    private func save(onlyIDs ids: Set<String>?) async {
        guard saveProgress == nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "여기에 저장"
        guard panel.runModal() == .OK, let folder = panel.url else { return }

        saveProgress = "목록 확인 중…"
        defer { saveProgress = nil }
        var targets = files
        if let ids {
            targets = files.filter { ids.contains($0.id) }
        } else {
            // 화면 목록은 뒤쪽을 불러오다 실패했을 수 있어 처음부터 다시 읽는다.
            do {
                targets = []
                var next: String?
                repeat {
                    let page = try await client.files(eventID: event.id, pageToken: next)
                    targets += page.files
                    next = page.nextPageToken
                } while next != nil
            } catch {
                errorMessage = error.localizedDescription
                return
            }
        }

        var failures: [String] = []
        for (index, file) in targets.enumerated() {
            saveProgress = "저장 중 \(index + 1) / \(targets.count)"
            do {
                let temp = try await client.download(file)
                defer { try? FileManager.default.removeItem(at: temp.deletingLastPathComponent()) }
                try FileManager.default.moveItem(at: temp, to: Self.freeURL(for: temp.lastPathComponent, in: folder))
            } catch {
                failures.append("\(file.name): \(error.localizedDescription)")
                if (error as? ChurchDriveError)?.stopsQueue == true { break }
            }
        }
        if failures.isEmpty {
            appState.showToast("\(targets.count)개를 저장했습니다")
        } else {
            errorMessage = "저장하지 못한 자료가 있습니다.\n" + failures.prefix(5).joined(separator: "\n")
        }
    }

    private static func freeURL(for name: String, in folder: URL) -> URL {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var url = folder.appendingPathComponent(name)
        var number = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent(ext.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(ext)")
            number += 1
        }
        return url
    }
}

private struct MacChurchThumbnail: View {
    let file: ChurchFile
    let client: ChurchDriveClient
    let isOpening: Bool

    @State private var image: NSImage?
    private static let cache = NSCache<NSString, NSImage>()

    var body: some View {
        AppTheme.elevated
            .frame(width: 160, height: 160)
            .overlay {
                if let image {
                    Image(nsImage: image).resizable().scaledToFill().allowsHitTesting(false)
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: file.isVideo ? "video.fill" : file.contentType.hasPrefix("image/") ? "photo" : "doc.fill")
                            .font(.title2)
                        Text(file.name).font(.caption).lineLimit(3).multilineTextAlignment(.center)
                    }
                    .foregroundStyle(AppTheme.textSecondary)
                    .padding(8)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if file.isVideo && image != nil { Image(systemName: "play.fill").foregroundStyle(.white).padding(8) }
            }
            .overlay {
                if isOpening { AppTheme.background.opacity(0.6); ProgressView().controlSize(.small) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
            .task(id: file.id) {
                guard file.hasThumbnail, image == nil else { return }
                if let cached = Self.cache.object(forKey: file.id as NSString) { image = cached; return }
                guard let data = try? await client.thumbnail(fileID: file.id), let loaded = NSImage(data: data) else { return }
                Self.cache.setObject(loaded, forKey: file.id as NSString)
                image = loaded
            }
    }
}
