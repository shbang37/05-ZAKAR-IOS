import Foundation
import Combine
import Photos
import UniformTypeIdentifiers

// ============================================================
// ChurchArchive — 송도청 드라이브 아카이브 상태 (업로드 큐 · 행사 · 사진 목록)
// 저장 위치: ZAKAR 사진/연도/행사. 원본 화질 그대로 올린다.
// ============================================================

@MainActor
final class ChurchArchive: ObservableObject {
    enum Source {
        case asset(PHAsset)
        case document(URL)
    }

    struct Item: Identifiable {
        enum Status: Equatable { case waiting, uploading, done, failed(String) }
        let id = UUID()
        let source: Source
        let eventName: String
        let year: Int
        var name: String
        var progress = 0.0
        var status = Status.waiting
    }

    @Published private(set) var queue: [Item] = []
    @Published private(set) var isUploading = false
    @Published private(set) var events: [ChurchEvent] = []
    @Published private(set) var isLoadingEvents = false
    @Published private(set) var hasLoadedEvents = false
    @Published var errorMessage: String?

    let client: ChurchDriveClient

    init(client: ChurchDriveClient) {
        self.client = client
    }

    var doneCount: Int { queue.filter { $0.status == .done }.count }
    var hasFailures: Bool { queue.contains { if case .failed = $0.status { true } else { false } } }

    /// 행사 연도는 올리는 날이 아니라 가장 먼저 찍은 사진의 연도를 쓴다.
    static func eventYear(for assets: some Sequence<PHAsset>) -> Int {
        Calendar(identifier: .gregorian).component(.year, from: assets.compactMap(\.creationDate).min() ?? Date())
    }

    static func folderPreview(eventName: String, year: Int) -> String {
        "송도청 드라이브 / ZAKAR 사진 / \(String(year)) / \(eventName.isEmpty ? "행사 이름" : eventName)"
    }

    // MARK: - 목록

    func loadEvents() async {
        guard !isLoadingEvents else { return }
        isLoadingEvents = true
        defer { isLoadingEvents = false }
        do {
            events = try await client.events()
            hasLoadedEvents = true
            errorMessage = nil
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - 업로드

    func upload(assets: [PHAsset], eventName: String) async {
        let year = Self.eventYear(for: assets)
        let sorted = assets.sorted { ($0.creationDate ?? .distantPast) < ($1.creationDate ?? .distantPast) }
        queue += sorted.map { asset in
            Item(source: .asset(asset), eventName: eventName, year: year,
                 name: asset.mediaType == .video ? "영상" : "사진")
        }
        await run()
    }

    func upload(documents: [URL], eventName: String) async {
        let year = Calendar(identifier: .gregorian).component(.year, from: Date())
        queue += documents.map {
            Item(source: .document($0), eventName: eventName, year: year, name: $0.lastPathComponent)
        }
        await run()
    }

    func retryFailed() async {
        for index in queue.indices {
            if case .failed = queue[index].status {
                queue[index].status = .waiting
                queue[index].progress = 0
            }
        }
        await run()
    }

    func clearCompleted() {
        queue.removeAll { $0.status == .done }
    }

    /// 한 번에 하나씩 올린다. 올리는 중에 추가된 항목도 이어서 처리한다.
    private func run() async {
        guard !isUploading else { return }
        isUploading = true
        defer { isUploading = false }
        errorMessage = nil
        var eventIDs: [String: String] = [:]

        while let item = queue.first(where: { $0.status == .waiting }) {
            update(item.id) { $0.status = .uploading }
            do {
                let key = "\(item.year)/\(item.eventName)"
                let eventID: String
                if let known = eventIDs[key] {
                    eventID = known
                } else {
                    eventID = try await client.createEvent(name: item.eventName, year: item.year).id
                    eventIDs[key] = eventID
                }
                try await upload(item, to: eventID)
                update(item.id) { $0.status = .done; $0.progress = 1 }
            } catch {
                update(item.id) { $0.status = .failed(error.localizedDescription) }
                if (error as? ChurchDriveError)?.stopsQueue == true {
                    for index in queue.indices where queue[index].status == .waiting {
                        queue[index].status = .failed(error.localizedDescription)
                    }
                    errorMessage = error.localizedDescription
                }
            }
        }
        if errorMessage == nil { await loadEvents() }
    }

    private func upload(_ item: Item, to eventID: String) async throws {
        let id = item.id
        let progress: @Sendable (Double) -> Void = { [weak self] value in
            Task { @MainActor [weak self] in self?.update(id) { $0.progress = max($0.progress, value) } }
        }
        switch item.source {
        case .asset(let asset):
            let original = try await Self.exportOriginal(asset)
            defer { try? FileManager.default.removeItem(at: original.url) }
            update(id) { $0.name = original.name }
            try await client.upload(fileURL: original.url, name: original.name, contentType: original.contentType,
                                    takenAt: asset.creationDate, eventID: eventID, progress: progress)
        case .document(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            try await client.upload(fileURL: url, name: url.lastPathComponent, contentType: type,
                                    takenAt: nil, eventID: eventID, progress: progress)
        }
    }

    private func update(_ id: UUID, _ change: (inout Item) -> Void) {
        guard let index = queue.firstIndex(where: { $0.id == id }) else { return }
        change(&queue[index])
    }

    // MARK: - 원본 꺼내기

    private struct Original { let url: URL; let name: String; let contentType: String }

    /// 변환 없이 파일 그대로 꺼낸다. 편집한 사진은 편집된 전체 화질본을 쓴다.
    private static func exportOriginal(_ asset: PHAsset) async throws -> Original {
        let resources = PHAssetResource.assetResources(for: asset)
        let isVideo = asset.mediaType == .video
        let original = resources.first { $0.type == (isVideo ? .video : .photo) }
        let edited = resources.first { $0.type == (isVideo ? .fullSizeVideo : .fullSizePhoto) }
        guard let resource = edited ?? original else {
            throw ChurchDriveError(status: 0, message: "사진의 원본을 찾지 못했습니다.")
        }
        let type = UTType(resource.uniformTypeIdentifier)
        let ext = type?.preferredFilenameExtension ?? (resource.originalFilename as NSString).pathExtension
        let base = ((original ?? resource).originalFilename as NSString).deletingPathExtension

        // 촬영 시각을 앞에 붙여 여러 휴대폰의 사진도 시간순으로 놓이게 한다.
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyyMMdd_HHmmss"
        let prefix = asset.creationDate.map { stamp.string(from: $0) + "_" } ?? ""

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true  // iCloud에만 있는 원본도 받는다
        do {
            try await PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        return Original(url: url, name: "\(prefix)\(base).\(ext)",
                        contentType: type?.preferredMIMEType ?? (isVideo ? "video/quicktime" : "image/jpeg"))
    }
}
