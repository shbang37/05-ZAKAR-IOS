import Foundation
import Combine
import Security

// ============================================================
// MacAuthService — Mac 앱 로그인 (iOS와 같은 ZAKAR 계정)
// macOS에서 Firebase SDK는 키체인 오류를 일으켜 REST로 직접 통신한다 (ZAKARAdmin과 같은 방식).
// 로그인 정보는 키체인에만 저장한다. 비밀번호는 저장하지 않는다.
// 승인받은 적이 있으면 인터넷이 없어도 사진 정리는 쓸 수 있다. 드라이브는 서버가 매번 다시 확인한다.
// ============================================================

@MainActor
final class MacAuthService: ObservableObject {
    enum State { case signedOut, pending, rejected, approved }

    @Published private(set) var state = State.signedOut
    @Published private(set) var user: UserRecord?
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?
    /// 로그인한 사람마다 새로 만든다 — 앞사람의 업로드 목록이 다음 사람에게 넘어가지 않게.
    @Published private(set) var archive = ChurchArchive(client: ChurchDriveClient(token: { throw AuthError.signedOut }))

    /// 화면 안내용. 실제 허용 여부는 서버가 다시 확인한다.
    var canArchive: Bool { state == .approved && ["송도청", "songdo"].contains(user?.department ?? "") }

    private struct Session: Codable {
        var refreshToken: String
        var user: UserRecord
    }

    private enum AuthError: LocalizedError {
        case signedOut, disabled, noRecord, server(String)
        var errorDescription: String? {
            switch self {
            case .signedOut: "로그인이 만료되었습니다. 다시 로그인해 주세요."
            case .disabled: "사용이 중지된 계정입니다. 관리자에게 문의해 주세요."
            case .noRecord: "가입 신청 정보를 찾지 못했습니다. 관리자에게 알려 주세요."
            case .server(let message): message
            }
        }
    }

    private var refreshToken: String?
    private var token: (value: String, expires: Date)?
    private var uploadWatch: AnyCancellable?
    private var awake: (any NSObjectProtocol)?

    private let apiKey: String
    private let projectID: String

    init() {
        let config = Bundle.main.url(forResource: "GoogleService-Info", withExtension: "plist")
            .flatMap { NSDictionary(contentsOf: $0) as? [String: Any] } ?? [:]
        apiKey = config["API_KEY"] as? String ?? ""
        projectID = config["PROJECT_ID"] as? String ?? ""

        if let session = Self.loadSession() {
            refreshToken = session.refreshToken
            apply(session.user)
            Task { await refreshUser() }
        }
    }

    // MARK: - 로그인 · 가입

    func signIn(email: String, password: String) async {
        await perform {
            let reply = try await self.account("signInWithPassword", [
                "email": email, "password": password, "returnSecureToken": true,
            ])
            let user = try await self.fetchUser(uid: reply.uid, token: reply.idToken)
            self.start(reply, user: user)
        }
    }

    func signUp(email: String, password: String, name: String, department: String) async {
        await perform {
            let reply = try await self.account("signUp", [
                "email": email, "password": password, "returnSecureToken": true,
            ])
            let user = UserRecord(id: reply.uid, email: email, name: name, department: department,
                                  role: .member, status: .pending, requestedAt: Date(), approvedAt: nil)
            do {
                try await self.createUser(user, token: reply.idToken)
            } catch {
                // 신청 정보 없이 계정만 남으면 같은 이메일로 다시 신청할 수 없다.
                _ = try? await self.account("delete", ["idToken": reply.idToken])
                throw error
            }
            self.start(reply, user: user)
        }
    }

    func signOut() {
        refreshToken = nil
        token = nil
        user = nil
        state = .signedOut
        Self.deleteSession()
        makeArchive()
    }

    /// 승인 상태를 다시 읽는다. 인터넷이 없으면 마지막 상태를 그대로 둔다.
    func refreshUser() async {
        guard let uid = user?.id else { return }
        do {
            let latest = try await fetchUser(uid: uid, token: try await idToken(for: uid))
            guard user?.id == uid, let refreshToken else { return }
            apply(latest)
            Self.save(Session(refreshToken: refreshToken, user: latest))
        } catch let error as AuthError {
            guard user?.id == uid else { return }
            if case .server = error { return }
            signOut()
            errorMessage = error.localizedDescription
        } catch {}
    }

    func departments() async -> [String] {
        guard let url = URL(string: "\(documents)/departments?key=\(apiKey)"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["documents"] as? [[String: Any]] else { return [] }
        return list.compactMap { Self.string("name", in: $0) }.sorted()
    }

    // MARK: - 상태

    private func perform(_ work: () async throws -> Void) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            try await work()
        } catch is URLError {
            errorMessage = "인터넷에 연결하지 못했습니다. 연결을 확인해 주세요."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func start(_ reply: Reply, user: UserRecord) {
        refreshToken = reply.refreshToken
        token = (reply.idToken, reply.expires)
        Self.save(Session(refreshToken: reply.refreshToken, user: user))
        apply(user)
    }

    private func apply(_ latest: UserRecord) {
        let changedUser = user?.id != latest.id
        user = latest
        state = switch latest.status {
        case .pending: .pending
        case .approved: .approved
        case .rejected: .rejected
        }
        if changedUser { makeArchive() }
    }

    private func makeArchive() {
        let uid = user?.id
        let archive = ChurchArchive(client: ChurchDriveClient(token: { [weak self] in
            guard let self, let uid else { throw ChurchDriveError(status: 401, message: "로그인이 필요합니다.") }
            do {
                return try await self.idToken(for: uid)
            } catch let error as AuthError {
                throw ChurchDriveError(status: 401, message: error.localizedDescription)
            }
        }))
        self.archive = archive
        // 올리는 동안 Mac이 저절로 잠들지 않게 한다. 창을 닫아도 유지된다.
        uploadWatch = archive.$isUploading.removeDuplicates().sink { [weak self] uploading in
            guard let self else { return }
            if let awake { ProcessInfo.processInfo.endActivity(awake) }
            awake = uploading
                ? ProcessInfo.processInfo.beginActivity(options: [.userInitiated], reason: "송도청 드라이브에 올리는 중")
                : nil
        }
    }

    // MARK: - 토큰

    /// 요청한 사람이 아직 로그인해 있을 때만 토큰을 준다.
    private func idToken(for uid: String) async throws -> String {
        guard user?.id == uid, let refreshToken else { throw AuthError.signedOut }
        if let token, token.expires > Date().addingTimeInterval(120) { return token.value }

        struct Body: Decodable { let id_token: String; let refresh_token: String; let expires_in: String }
        var request = URLRequest(url: URL(string: "https://securetoken.googleapis.com/v1/token?key=\(apiKey)")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [URLQueryItem(name: "grant_type", value: "refresh_token"),
                           URLQueryItem(name: "refresh_token", value: refreshToken)]
        request.httpBody = form.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        let body = try JSONDecoder().decode(Body.self, from: try await send(request))

        guard user?.id == uid, let user else { throw AuthError.signedOut }
        token = (body.id_token, Date().addingTimeInterval(Double(body.expires_in) ?? 3600))
        if body.refresh_token != self.refreshToken {
            self.refreshToken = body.refresh_token
            Self.save(Session(refreshToken: body.refresh_token, user: user))
        }
        return body.id_token
    }

    // MARK: - Firebase REST

    private struct Reply { let uid, idToken, refreshToken: String; let expires: Date }

    private func account(_ action: String, _ body: [String: Any]) async throws -> Reply {
        var request = URLRequest(url: URL(string: "https://identitytoolkit.googleapis.com/v1/accounts:\(action)?key=\(apiKey)")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let json = try JSONSerialization.jsonObject(with: try await send(request)) as? [String: Any]
        let seconds = (json?["expiresIn"] as? String).flatMap(Double.init) ?? 3600
        return Reply(uid: json?["localId"] as? String ?? "", idToken: json?["idToken"] as? String ?? "",
                     refreshToken: json?["refreshToken"] as? String ?? "", expires: Date().addingTimeInterval(seconds))
    }

    private var documents: String {
        "https://firestore.googleapis.com/v1/projects/\(projectID)/databases/(default)/documents"
    }

    private func fetchUser(uid: String, token: String) async throws -> UserRecord {
        var request = URLRequest(url: URL(string: "\(documents)/users/\(uid)")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let json = try JSONSerialization.jsonObject(with: try await send(request)) as? [String: Any] ?? [:]
        guard let email = Self.string("email", in: json), let name = Self.string("name", in: json),
              let role = Self.string("role", in: json).flatMap(UserRecord.UserRole.init),
              let status = Self.string("status", in: json).flatMap(UserRecord.UserStatus.init) else { throw AuthError.noRecord }
        return UserRecord(id: uid, email: email, name: name, department: Self.string("department", in: json) ?? "",
                          role: role, status: status, requestedAt: Date(), approvedAt: nil)
    }

    private func createUser(_ user: UserRecord, token: String) async throws {
        var request = URLRequest(url: URL(string: "\(documents)/users?documentId=\(user.id)")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["fields": [
            "email": ["stringValue": user.email], "name": ["stringValue": user.name],
            "department": ["stringValue": user.department], "role": ["stringValue": user.role.rawValue],
            "status": ["stringValue": user.status.rawValue],
            "requestedAt": ["timestampValue": user.requestedAt.ISO8601Format()],
        ]])
        _ = try await send(request)
    }

    private func send(_ request: URLRequest) async throws -> Data {
        var request = request
        request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status != 200 else { return data }
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let error = json?["error"] as? [String: Any]
        if status == 404, error?["status"] as? String == "NOT_FOUND" { throw AuthError.noRecord }
        throw Self.failure(error?["message"] as? String ?? "", status: status)
    }

    private static func failure(_ code: String, status: Int) -> AuthError {
        // 코드 뒤에 " : 설명"이 붙어 오기도 한다.
        switch code.split(separator: " ").first ?? "" {
        case "TOKEN_EXPIRED", "INVALID_REFRESH_TOKEN", "USER_NOT_FOUND": .signedOut
        case "USER_DISABLED": .disabled
        case "INVALID_LOGIN_CREDENTIALS", "EMAIL_NOT_FOUND", "INVALID_PASSWORD": .server("이메일이나 비밀번호가 올바르지 않습니다.")
        case "INVALID_EMAIL": .server("올바른 이메일 형식이 아닙니다.")
        case "EMAIL_EXISTS": .server("이미 등록된 이메일입니다. 로그인해 주세요.")
        case "WEAK_PASSWORD": .server("비밀번호는 6자 이상이어야 합니다.")
        case "TOO_MANY_ATTEMPTS_TRY_LATER": .server("여러 번 실패해 잠시 막혔습니다. 조금 뒤에 다시 시도해 주세요.")
        default: .server("로그인 서버에서 오류가 났습니다. (\(status))")
        }
    }

    private static func string(_ key: String, in document: [String: Any]) -> String? {
        ((document["fields"] as? [String: Any])?[key] as? [String: Any])?["stringValue"] as? String
    }

    // MARK: - 키체인

    private static let keychainItem: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "com.zakar.app.mac.session",
        kSecAttrAccount: "zakar",
    ]

    private static func loadSession() -> Session? {
        var query = keychainItem
        query[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Session.self, from: data)
    }

    private static func save(_ session: Session) {
        guard let data = try? JSONEncoder().encode(session) else { return }
        var status = SecItemUpdate(keychainItem as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = keychainItem
            item[kSecValueData] = data
            item[kSecAttrLabel] = "ZAKAR Mac 로그인"
            status = SecItemAdd(item as CFDictionary, nil)
        }
        if status != errSecSuccess { print("ZAKAR Log: 로그인 정보를 저장하지 못함 - \(status)") }
    }

    private static func deleteSession() {
        SecItemDelete(keychainItem as CFDictionary)
    }
}
