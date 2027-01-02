import Foundation

// ============================================================
// ChurchDriveClient — 송도청 드라이브 서버(Firebase Functions) 통신
// 사용자는 구글에 로그인하지 않는다. ZAKAR 로그인 토큰만 보내고
// 승인·부서 확인과 구글 권한은 서버(Backend/)가 맡는다.
// ============================================================

nonisolated struct ChurchEvent: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let year: Int
    /// 이 행사가 들어 있는 분류 폴더 (예전 서버는 보내지 않는다)
    var category: String?
}

nonisolated struct ChurchFile: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let contentType: String
    let size: Int64
    let takenAt: String?
    let uploadedAt: String
    let hasThumbnail: Bool
    /// 올린 사람과 관리자만 true (예전 서버는 보내지 않는다)
    let canDelete: Bool?

    var isVideo: Bool { contentType.hasPrefix("video/") }
}

nonisolated struct ChurchDriveError: LocalizedError, Sendable {
    let status: Int
    let message: String
    var errorDescription: String? { message }

    /// 다음 파일을 시도해도 똑같이 실패할 오류 (로그인·권한·폴더 공개·연결 끊김·용량 부족)
    var stopsQueue: Bool { [401, 403, 503, 507].contains(status) }
}

nonisolated struct ChurchDriveClient: Sendable {
    static let productionURL = URL(string: "https://asia-northeast3-zakar-c99ab.cloudfunctions.net/drive")!

    var baseURL = ChurchDriveClient.productionURL
    var session = URLSession.shared
    let token: @Sendable () async throws -> String

    struct FilePage: Decodable, Sendable {
        let files: [ChurchFile]
        let nextPageToken: String?
    }

    func events() async throws -> [ChurchEvent] {
        struct Body: Decodable { let events: [ChurchEvent] }
        return try await json("events", as: Body.self).events
    }

    func createEvent(name: String, year: Int) async throws -> ChurchEvent {
        struct Request: Encodable { let name: String; let year: Int }
        struct Body: Decodable { let event: ChurchEvent }
        return try await json("events", post: Request(name: name, year: year), as: Body.self).event
    }

    func files(eventID: String, pageToken: String?) async throws -> FilePage {
        var query = [URLQueryItem(name: "eventId", value: eventID)]
        if let pageToken { query.append(URLQueryItem(name: "pageToken", value: pageToken)) }
        return try await json("files", query: query, as: FilePage.self)
    }

    func thumbnail(fileID: String) async throws -> Data {
        let (data, response) = try await session.data(for: try await request("files/\(fileID)/thumbnail"))
        try Self.check(response, data)
        return data
    }

    /// 원본을 임시 폴더에 내려받는다. 다 쓴 뒤 상위 폴더째 지우면 된다.
    func download(_ file: ChurchFile, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> URL {
        let (temp, response) = try await session.download(
            for: try await request("files/\(file.id)/content"), delegate: DownloadProgress(size: file.size, progress)
        )
        if (response as? HTTPURLResponse)?.statusCode != 200 {
            let data = try? Data(contentsOf: temp)
            try? FileManager.default.removeItem(at: temp)
            try Self.check(response, data ?? Data())
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(file.name.replacingOccurrences(of: "/", with: "-"))
        try FileManager.default.moveItem(at: temp, to: target)
        // 서버가 중간에 끊겨도 성공처럼 보일 수 있어 크기를 확인한다.
        let received = try FileManager.default.attributesOfItem(atPath: target.path)[.size] as? Int64
        guard file.size == 0 || received == file.size else {
            try? FileManager.default.removeItem(at: folder)
            throw ChurchDriveError(status: 0, message: "파일을 끝까지 받지 못했습니다. 다시 시도해 주세요.")
        }
        return target
    }

    static let deleteNotice = "송도청 모두에게서 사라집니다. 30일 안에는 관리자가 드라이브 휴지통에서 되살릴 수 있습니다."

    /// 드라이브 휴지통으로 보낸다. 하나라도 실패하면 거기서 멈추고, 지운 것과 이유를 함께 알려 준다.
    func delete(_ files: [ChurchFile]) async -> (deleted: Set<String>, failure: String?) {
        struct Body: Decodable {}
        var deleted: Set<String> = []
        for file in files {
            do {
                _ = try await json("files/\(file.id)", method: "DELETE", as: Body.self)
            } catch let error as ChurchDriveError where error.status == 404 {
                // 다른 사람이 먼저 지웠다
            } catch {
                return (deleted, "\(files.count)개 가운데 \(deleted.count)개를 지웠습니다.\n\(error.localizedDescription)")
            }
            deleted.insert(file.id)
        }
        return (deleted, nil)
    }

    /// 서버에서 일회용 주소를 받아 원본 파일을 구글에 직접 올린다.
    func upload(
        fileURL: URL, name: String, contentType: String, takenAt: Date?, eventID: String,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        struct Request: Encodable {
            let eventId: String, filename: String, contentType: String, size: Int64, takenAt: String?
        }
        struct Body: Decodable { let uploadUrl: URL? }

        let size = try FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int64 ?? 0
        let body = try await json("uploads", post: Request(
            eventId: eventID, filename: name, contentType: contentType, size: size,
            takenAt: takenAt?.ISO8601Format()
        ), as: Body.self)
        guard let uploadURL = body.uploadUrl else { return progress(1) }  // 이미 올라가 있는 파일

        // 일회용 주소에는 ZAKAR 로그인 토큰을 보내지 않는다.
        var request = URLRequest(url: uploadURL, timeoutInterval: 120)
        request.httpMethod = "PUT"
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        let (_, response) = try await session.upload(for: request, fromFile: fileURL, delegate: UploadProgress(progress))
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200...201).contains(status) else {
            throw ChurchDriveError(status: 0, message: "업로드가 끝나지 않았습니다. 다시 시도해 주세요.")
        }
    }

    // MARK: - 공통

    private func request(_ path: String, query: [URLQueryItem] = []) async throws -> URLRequest {
        var url = baseURL.appending(path: path)
        if !query.isEmpty { url.append(queryItems: query) }
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        return request
    }

    private func json<T: Decodable>(
        _ path: String, query: [URLQueryItem] = [], method: String = "GET", post body: (any Encodable)? = nil, as type: T.Type
    ) async throws -> T {
        var request = try await request(path, query: query)
        request.httpMethod = method
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await session.data(for: request)
        try Self.check(response, data)
        return try JSONDecoder().decode(T.self, from: data)
    }

    private static func check(_ response: URLResponse, _ data: Data) throws {
        struct Failure: Decodable { let message: String }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status != 200 else { return }
        let message = (try? JSONDecoder().decode(Failure.self, from: data))?.message
        throw ChurchDriveError(status: status, message: message ?? "드라이브 서버에 연결하지 못했습니다. (\(status))")
    }
}

/// async 내려받기는 didWriteData를 부르지 않으므로 받은 크기를 직접 지켜본다.
private nonisolated final class DownloadProgress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let size: Int64
    private let report: @Sendable (Double) -> Void
    private var observation: NSKeyValueObservation?

    init(size: Int64, _ report: @escaping @Sendable (Double) -> Void) {
        self.size = size
        self.report = report
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        guard size > 0 else { return }
        observation = task.observe(\.countOfBytesReceived) { [size, report] task, _ in
            report(min(Double(task.countOfBytesReceived) / Double(size), 1))
        }
    }
}

private nonisolated final class UploadProgress: NSObject, URLSessionTaskDelegate, Sendable {
    private let report: @Sendable (Double) -> Void
    init(_ report: @escaping @Sendable (Double) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        report(Double(totalBytesSent) / Double(totalBytesExpectedToSend))
    }
}
