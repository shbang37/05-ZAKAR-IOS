import Foundation
import Combine
import Photos
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

// ============================================================
// ChurchArchive — 송도청 드라이브 아카이브 상태 (업로드 큐 · 행사 · 사진 목록)
// 저장 위치: 송도청 공유 폴더의 분류/연도별 행사. 어느 분류인지는 서버가 정한다. 원본 화질 그대로 올린다.
// ============================================================

@MainActor
final class ChurchArchive: ObservableObject {
    enum Source {
        case asset(PHAsset)
        case document(URL)
    }

    struct Item: Identifiable {
        enum Status: Equatable { case waiting, uploading, done, failed(String) }
        /// 올리는 중(uploading)의 세부 단계 — 0%에서 멈춘 것처럼 보이지 않게 글로 알려 준다
        enum Stage { case preparing, sending, reconnecting, stopping }
        let id = UUID()
        let source: Source
        let eventName: String
        let year: Int
        var name: String
        var progress = 0.0
        var status = Status.waiting
        var stage = Stage.preparing
        /// iCloud에서 원본을 받은 정도 (기기에 있는 원본이면 0에 머문다)
        var prepared = 0.0

        var stageText: String {
            switch stage {
            case .preparing: prepared > 0 ? "원본 받는 중 \(Int(prepared * 100))%" : "원본 준비 중"
            case .sending: "올리는 중 \(Int(progress * 100))%"
            case .reconnecting: "다시 연결하는 중"
            case .stopping: "멈추는 중"
            }
        }

        var eventKey: String { "\(year)/\(eventName)" }
        /// 같은 행사에 올리는 같은 파일이면 같은 값
        var fileKey: String {
            switch source {
            case .asset(let asset): "\(eventKey)/\(asset.localIdentifier)"
            case .document(let url): "\(eventKey)/\(url.path)"
            }
        }
    }

    @Published private(set) var queue: [Item] = []
    @Published private(set) var isUploading = false
    /// 이번 올리기를 사용자가 멈췄는지
    private(set) var wasStopped = false
    @Published private(set) var events: [ChurchEvent] = []
    @Published private(set) var isLoadingEvents = false
    @Published private(set) var hasLoadedEvents = false
    @Published var errorMessage: String?
    /// 행사 목록을 불러오지 못한 이유만 담는다 (errorMessage에는 올리기 실패도 담긴다)
    @Published private(set) var eventsError: String?

    let client: ChurchDriveClient

    init(client: ChurchDriveClient) {
        self.client = client
    }

    var doneCount: Int { queue.filter { $0.status == .done }.count }
    var remainingCount: Int { queue.filter { $0.status == .waiting || $0.status == .uploading }.count }
    var hasFailures: Bool { queue.contains { if case .failed = $0.status { true } else { false } } }

    /// 행사 연도는 올리는 날이 아니라 가장 먼저 찍은 사진의 연도를 쓴다.
    /// 시계가 틀린 카메라의 날짜(2000년 이전이나 먼 미래)는 믿지 않는다.
    static func eventYear(for assets: some Sequence<PHAsset>) -> Int {
        let calendar = Calendar(identifier: .gregorian)
        let thisYear = calendar.component(.year, from: Date())
        return assets.compactMap(\.creationDate).map { calendar.component(.year, from: $0) }
            .filter { $0 > 2000 && $0 <= thisYear + 1 }.min() ?? thisYear
    }

    /// 서버가 받는 행사 이름의 최대 글자 수
    static let maxEventName = 60
    /// 올리기 전 화면에 늘 보여 준다 (모든 플랫폼이 같은 문장).
    static let sharingNotice = "송도청 사용자 모두가 볼 수 있습니다. 잘못 올린 자료는 올린 사람과 관리자가 행사별 자료에서 지울 수 있습니다."

    /// 이미 있는 행사면 그 분류를 보여 준다. 새 행사의 분류는 서버가 이름을 보고 고르므로 미리 단정하지 않는다.
    static func folderPreview(eventName: String, year: Int, events: [ChurchEvent]) -> String {
        let name = eventName.trimmingCharacters(in: .whitespacesAndNewlines)
        let category = events.first { $0.name == name && $0.year == year }?.category
        return "송도청 드라이브 / \(category ?? "이름에 맞는 분류") / \(String(year))년 \(name.isEmpty ? "행사 이름" : name)"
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
            eventsError = nil
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            errorMessage = error.localizedDescription
            eventsError = errorMessage
        }
    }

    // MARK: - 업로드

    /// year를 주지 않으면 가장 먼저 찍은 사진의 연도를 쓴다.
    func upload(assets: [PHAsset], eventName: String, year: Int? = nil) async {
        let year = year ?? Self.eventYear(for: assets)
        let sorted = assets.sorted { ($0.creationDate ?? .distantPast) < ($1.creationDate ?? .distantPast) }
        queue += sorted.map { asset in
            Item(source: .asset(asset), eventName: eventName, year: year,
                 name: asset.mediaType == .video ? "영상" : "사진")
        }
        await run()
    }

    func upload(documents: [URL], eventName: String, year: Int? = nil) async {
        let year = year ?? Calendar(identifier: .gregorian).component(.year, from: Date())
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

    /// 아직 올리지 않은 것을 목록에서 빼고, 올리던 것도 멈춘다. 이미 올라간 것은 그대로 둔다.
    func stopRemaining() {
        guard isUploading else { return }
        wasStopped = true
        queue.removeAll { $0.status == .waiting }
        for (id, task) in running {
            update(id) { $0.stage = .stopping }
            task.cancel()
        }
    }

    func clearCompleted() {
        queue.removeAll { $0.status == .done }
    }

    /// 끝난 것과 올리지 못한 것을 모두 목록에서 뺀다. 드라이브와 휴대폰의 자료는 그대로 둔다.
    func clearQueue() {
        guard !isUploading else { return }
        queue = []
        errorMessage = eventsError
    }

    /// 동시에 올리는 파일 수 (모든 플랫폼이 같다). 더 늘리면 큰 영상에서 느린 회선이 끊긴다.
    private static let parallelUploads = 3
    /// 연결이 잠깐 끊기거나 앱이 멈췄다 돌아온 것으로 실패하지 않게 다시 해 보는 간격
    private static let retryDelays: [Duration] = [.seconds(3), .seconds(10)]
    private var workers = 0
    private var inFlight: Set<String> = []
    private var running: [UUID: Task<Void, Error>] = [:]
    private var eventIDs: [String: Task<String, Error>] = [:]

    /// 여러 개를 함께 올린다. 올리는 중에 추가된 항목도 이어서 처리한다.
    private func run() async {
        if workers == 0 {
            isUploading = true
            wasStopped = false
            errorMessage = nil
            eventIDs = [:]
        }
        let added = Self.parallelUploads - workers
        guard added > 0 else { return }
        workers += added
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<added { group.addTask { await self.work() } }
        }
    }

    private func work() async {
        // 같은 파일을 두 번 고른 경우 동시에 올리면 서버가 중복을 알아채지 못한다. 앞의 것이 끝난 뒤 올린다.
        while let item = queue.first(where: { $0.status == .waiting && !inFlight.contains($0.fileKey) }) {
            inFlight.insert(item.fileKey)
            update(item.id) { $0.status = .uploading; $0.stage = .preparing; $0.prepared = 0 }
            let task = Task { try await upload(item) }
            running[item.id] = task
            do {
                try await task.value
                update(item.id) { $0.status = .done; $0.progress = 1 }
            } catch where task.isCancelled {
                queue.removeAll { $0.id == item.id }
            } catch {
                update(item.id) { $0.status = .failed(error.localizedDescription) }
                if (error as? ChurchDriveError)?.stopsQueue == true || error is URLError {
                    for index in queue.indices where queue[index].status == .waiting {
                        queue[index].status = .failed(error.localizedDescription)
                    }
                    errorMessage = error.localizedDescription
                }
            }
            running[item.id] = nil
            inFlight.remove(item.fileKey)
        }
        workers -= 1
        guard workers == 0 else { return }
        isUploading = false
        if errorMessage == nil { await loadEvents() }
    }

    /// 함께 올리는 파일들이 행사 폴더를 한 번만 요청하게 한다.
    private func eventID(for item: Item) async throws -> String {
        let key = item.eventKey
        let task = eventIDs[key] ?? Task { try await client.createEvent(name: item.eventName, year: item.year).id }
        eventIDs[key] = task
        do {
            return try await task.value
        } catch {
            if eventIDs[key] == task { eventIDs[key] = nil }
            throw error
        }
    }

    private func withRetry(_ id: UUID, _ operation: () async throws -> Void) async throws {
        setStage(.sending, id)
        for delay in Self.retryDelays {
            do {
                return try await operation()
            } catch let error as URLError where error.code != .cancelled {
                setStage(.reconnecting, id)
                try await Task.sleep(for: delay)
                update(id) { $0.progress = 0 }  // 처음부터 다시 보낸다
                setStage(.sending, id)
            }
        }
        try await operation()
    }

    /// 멈추는 중으로 바뀐 항목은 그대로 둔다
    private func setStage(_ stage: Item.Stage, _ id: UUID) {
        update(id) { if $0.stage != .stopping { $0.stage = stage } }
    }

    private func upload(_ item: Item) async throws {
        let id = item.id
        let progress: @Sendable (Double) -> Void = { [weak self] value in
            Task { @MainActor [weak self] in
                // 1%씩만 알린다. 전송 조각마다 알리면 화면 전체가 계속 다시 그려진다.
                guard let self, let current = self.queue.first(where: { $0.id == id })?.progress,
                      value - current >= 0.01 || (value >= 1 && current < 1) else { return }
                self.update(id) { $0.progress = value }
            }
        }
        switch item.source {
        case .asset(let asset):
            let original = try await Self.exportOriginal(asset) { [weak self] value in
                Task { @MainActor [weak self] in
                    self?.update(id) { if value - $0.prepared >= 0.01 { $0.prepared = value } }
                }
            }
            defer { try? FileManager.default.removeItem(at: original.url) }
            update(id) { $0.name = original.name }
            try await withRetry(id) {
                try await client.upload(fileURL: original.url, name: original.name, contentType: original.contentType,
                                        takenAt: asset.creationDate, eventID: try await eventID(for: item), progress: progress)
            }
        case .document(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let takenAt = await Self.takenDate(of: url)
            try await withRetry(id) {
                try await client.upload(fileURL: url, name: url.lastPathComponent, contentType: Self.contentType(of: url),
                                        takenAt: takenAt, eventID: try await eventID(for: item), progress: progress)
            }
        }
    }

    private func update(_ id: UUID, _ change: (inout Item) -> Void) {
        guard let index = queue.firstIndex(where: { $0.id == id }) else { return }
        change(&queue[index])
    }

    // MARK: - 파일 정보

    nonisolated static func contentType(of url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "hwp": "application/x-hwp"  // 한글이 설치되지 않은 기기는 형식을 모른다
        case "hwpx": "application/vnd.hancom.hwpx"
        case let ext: UTType(filenameExtension: ext)?.preferredMIMEType ?? "application/octet-stream"
        }
    }

    /// 사진·영상 파일 안에 적힌 촬영 시각. 문서이거나 기록이 없으면 nil.
    nonisolated static func takenDate(of url: URL) async -> Date? {
        let type = contentType(of: url)
        if type.hasPrefix("image/") {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let exif = info[kCGImagePropertyExifDictionary] as? [CFString: Any],
                  let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
            let format = DateFormatter()
            format.locale = Locale(identifier: "en_US_POSIX")
            format.dateFormat = "yyyy:MM:dd HH:mm:ss"
            return format.date(from: text)
        }
        if type.hasPrefix("video/") {
            guard let item = try? await AVURLAsset(url: url).load(.creationDate) else { return nil }
            return try? await item.load(.dateValue)
        }
        return nil
    }

    // MARK: - 원본 꺼내기

    private struct Original { let url: URL; let name: String; let contentType: String }

    /// 변환 없이 파일 그대로 꺼낸다. 편집한 사진은 편집된 전체 화질본을 쓴다.
    private static func exportOriginal(_ asset: PHAsset, progress: @escaping @Sendable (Double) -> Void) async throws -> Original {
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
        do {
            try await ResourceExport().write(resource, to: url, progress: progress)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        return Original(url: url, name: "\(prefix)\(base).\(ext)",
                        contentType: type?.preferredMIMEType ?? (isVideo ? "video/quicktime" : "image/jpeg"))
    }
}

/// 사진 원본을 파일로 쓴다. 시스템의 writeData는 시작하면 멈출 수 없어
/// (큰 iCloud 영상이면 몇 분) 조각으로 받아 직접 쓴다.
private nonisolated final class ResourceExport: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var request: PHAssetResourceDataRequestID?
    private var isCancelled = false

    func write(_ resource: PHAssetResource, to url: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try Data().write(to: url)
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }

        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true  // iCloud에만 있는 원본도 받는다
        options.progressHandler = { progress($0) }

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.withLock { self.continuation = continuation }
                let request = PHAssetResourceManager.default().requestData(for: resource, options: options) { data in
                    do { try file.write(contentsOf: data) } catch { self.finish(error) }  // 저장 공간 부족 등
                } completionHandler: { error in
                    self.finish(error)
                }
                let alreadyCancelled = lock.withLock { self.request = request; return isCancelled }
                if alreadyCancelled { cancel() }
            }
        } onCancel: {
            cancel()
        }
    }

    private func cancel() {
        let request = lock.withLock { isCancelled = true; return self.request }
        if let request { PHAssetResourceManager.default().cancelDataRequest(request) }
        finish(CancellationError())
    }

    /// 완료·실패·취소 가운데 먼저 온 하나만 전한다
    private func finish(_ error: Error?) {
        let waiting = lock.withLock { defer { continuation = nil }; return continuation }
        if let error { waiting?.resume(throwing: error) } else { waiting?.resume() }
    }
}
