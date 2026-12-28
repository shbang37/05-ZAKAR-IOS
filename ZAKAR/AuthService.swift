import SwiftUI
import Combine

// ============================================================
// MARK: - AuthService
// Firebase Auth + Firestore 기반 사용자 인증/승인 서비스
//
// 의존성: FirebaseAuth, FirebaseFirestore
// → Xcode > File > Add Package Dependencies >
//   https://github.com/firebase/firebase-ios-sdk
//   (FirebaseAuth + FirebaseFirestore 체크)
//
// GoogleService-Info.plist를 ZAKAR 타겟에 추가 필요
// ============================================================

// Firebase 패키지 추가 전까지 빌드가 가능하도록
// 실제 Firebase 호출은 #if canImport 블록 안에 작성합니다.

@MainActor
final class AuthService: ObservableObject {

    // MARK: - Published State
    @Published var authState: AuthState = .loading
    @Published var currentUser: UserRecord?
    @Published var isLoading: Bool = false
    @Published var errorMessage: String?
    fileprivate var isSigningUp = false

    enum AuthState: Equatable {
        case loading            // 앱 시작 시 상태 확인 중
        case unauthenticated    // 로그인 필요
        case pendingApproval    // 로그인됨, 관리자 승인 대기
        case rejected           // 로그인됨, 승인 거절됨
        case approved           // 로그인됨, 승인됨 → 앱 사용 가능
    }

    init() {}

    // MARK: - 세션 확인 (앱 시작 시) — ZAKARApp의 .task {} 에서 호출
    func checkCurrentSession() {
        #if canImport(FirebaseAuth)
        checkCurrentSessionFirebase()
        #else
        // Firebase 미설치 시 → 로그인 화면으로
        authState = .unauthenticated
        #endif
    }

    // MARK: - 회원가입
    func signUp(email: String, password: String, name: String, department: String) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        #if canImport(FirebaseAuth)
        await signUpFirebase(email: email, password: password, name: name, department: department)
        #else
        errorMessage = "Firebase 패키지를 먼저 추가해주세요."
        #endif
    }

    // MARK: - 부서 목록 조회 (Firestore REST — 로그인 전 접근 가능하도록 공개 규칙 필요)
    /// Firestore `departments` 컬렉션에서 부서 목록을 가져옵니다.
    /// 문서에 `key` 필드가 있으면 AWSService 동적 맵에 반영하여
    /// ZAKARAdmin에서 추가/수정된 부서가 자동으로 S3 경로에 사용됩니다.
    func fetchDepartments() async -> [String] {
        guard let url = Bundle.main.url(forResource: "GoogleService-Info", withExtension: "plist"),
              let dict = NSDictionary(contentsOf: url) as? [String: Any],
              let pid = dict["PROJECT_ID"] as? String,
              let apiKey = dict["API_KEY"] as? String else { return [] }

        let urlStr = "https://firestore.googleapis.com/v1/projects/\(pid)/databases/(default)/documents/departments?key=\(apiKey)"
        guard let reqURL = URL(string: urlStr) else { return [] }

        do {
            let (data, _) = try await URLSession.shared.data(from: reqURL)
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let docs = json["documents"] as? [[String: Any]] else { return [] }

            var newKeyMap:     [String: String] = [:]  // 한글명 → S3 키
            var newDisplayMap: [String: String] = [:]  // S3 키  → 한글명

            let names: [String] = docs.compactMap { doc -> String? in
                guard let fields = doc["fields"] as? [String: Any] else { return nil }
                let name = (fields["name"] as? [String: Any])?["stringValue"] as? String
                let key  = (fields["key"]  as? [String: Any])?["stringValue"] as? String

                // key 필드가 있으면 동적 맵에 등록 (ZAKARAdmin에서 관리)
                if let n = name, let k = key, !k.isEmpty {
                    newKeyMap[n] = k
                    newDisplayMap[k] = n
                }
                return name
            }.sorted()

            // Firestore에서 읽은 매핑으로 AWSService 동적 맵 갱신
            if !newKeyMap.isEmpty {
                AWSService.dynamicKeyMap     = newKeyMap
                AWSService.dynamicDisplayMap = newDisplayMap
                print("✅ [AuthService] 부서 동적 매핑 업데이트: \(newKeyMap)")
            }

            return names
        } catch {
            return []
        }
    }

    // MARK: - 로그인
    func signIn(email: String, password: String) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        #if canImport(FirebaseAuth)
        await signInFirebase(email: email, password: password)
        #else
        errorMessage = "Firebase 패키지를 먼저 추가해주세요."
        #endif
    }

    // MARK: - 로그아웃
    func signOut() {
        #if canImport(FirebaseAuth)
        signOutFirebase()
        #else
        currentUser = nil
        authState = .unauthenticated
        #endif
    }

    // MARK: - 계정 삭제
    /// 비밀번호를 먼저 확인한다. 확인 없이 지우면 회원 정보만 지워지고 로그인 계정이 남을 수 있다.
    func deleteAccount(password: String) async throws {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        #if canImport(FirebaseAuth)
        try await deleteAccountFirebase(password: password)
        #else
        throw NSError(domain: "AuthService", code: -1, userInfo: [NSLocalizedDescriptionKey: "Firebase 패키지를 먼저 추가해주세요."])
        #endif
    }

    // MARK: - 실시간 승인 상태 리스닝 (Firebase 없을 때 no-op)
    func listenForApprovalChange(uid: String) {
        #if canImport(FirebaseAuth)
        listenForApprovalChangeFirebase(uid: uid)
        #endif
    }
}

// MARK: - Firebase 구현 (패키지 추가 후 활성화)
#if canImport(FirebaseAuth)
import FirebaseAuth
import FirebaseFirestore

// nonisolated storage for the Firebase Auth listener handle
private var _authListenerHandle: AuthStateDidChangeListenerHandle?

extension AuthService {

    private var db: Firestore { Firestore.firestore() }

    func checkCurrentSessionFirebase() {
        print("🟢 ZAKAR Log: checkCurrentSessionFirebase - registering auth listener")
        
        // 타임아웃 설정: 5초 내에 Auth 상태 확인 안 되면 unauthenticated로 전환
        var hasResponded = false
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 5_000_000_000) // 5초
            if !hasResponded {
                print("⚠️ ZAKAR Log: Auth listener timeout - forcing unauthenticated")
                self.authState = .unauthenticated
                self.currentUser = nil
            }
        }
        
        _authListenerHandle = Auth.auth().addStateDidChangeListener { [weak self] _, firebaseUser in
            print("🟢 ZAKAR Log: Auth state changed - user: \(firebaseUser?.uid ?? "nil")")
            Task { @MainActor in
                guard let self else { return }
                hasResponded = true  // 타임아웃 방지
                
                guard let firebaseUser else {
                    print("🟡 ZAKAR Log: No Firebase user - setting unauthenticated")
                    self.authState = .unauthenticated
                    self.currentUser = nil
                    return
                }
                guard !self.isSigningUp, Auth.auth().currentUser?.uid == firebaseUser.uid else { return }  // 신청 정보를 아직 저장하는 중
                print("🟢 ZAKAR Log: Firebase user found - fetching user record")
                await self.fetchAndApplyUserRecord(uid: firebaseUser.uid)
            }
        }
    }

    func signUpFirebase(email: String, password: String, name: String, department: String) async {
        isSigningUp = true
        defer { isSigningUp = false }
        do {
            let user: User
            var isNewAccount = true
            do {
                user = try await Auth.auth().createUser(withEmail: email, password: password).user
            } catch let error as NSError where error.code == AuthErrorCode.emailAlreadyInUse.rawValue {
                // 신청 정보 없이 로그인 계정만 남은 사람은 같은 비밀번호로 신청을 마저 끝낼 수 있다.
                guard let existing = try? await Auth.auth().signIn(withEmail: email, password: password).user else { throw error }
                guard let doc = try? await db.collection("users").document(existing.uid).getDocument(), !doc.exists else {
                    signOutFirebase()
                    throw error
                }
                user = existing
                isNewAccount = false
            }

            // Firestore에 사용자 문서 생성 (status: pending)
            let record = UserRecord(id: user.uid, email: email, name: name, department: department,
                                    role: .member, status: .pending, requestedAt: Date(), approvedAt: nil)
            do {
                try await db.collection("users").document(user.uid).setData(record.firestoreData)
            } catch {
                // 신청 정보 없이 계정만 남지 않게 되돌린다.
                if isNewAccount { try? await user.delete() }
                signOutFirebase()
                errorMessage = "가입 신청을 저장하지 못했습니다. 인터넷 연결을 확인하고 다시 시도해 주세요."
                return
            }
            currentUser = record
            authState = .pendingApproval
        } catch {
            errorMessage = authErrorMessage(error)
        }
    }

    func signInFirebase(email: String, password: String) async {
        do {
            let result = try await Auth.auth().signIn(withEmail: email, password: password)
            await fetchAndApplyUserRecord(uid: result.user.uid)
        } catch {
            errorMessage = authErrorMessage(error)
        }
    }

    func signOutFirebase() {
        try? Auth.auth().signOut()
        currentUser = nil
        authState = .unauthenticated
    }

    func deleteAccountFirebase(password: String) async throws {
        guard let user = Auth.auth().currentUser, let email = user.email else {
            throw NSError(domain: "AuthService", code: -1, userInfo: [NSLocalizedDescriptionKey: "로그인된 사용자가 없습니다."])
        }

        let uid = user.uid
        do {
            try await user.reauthenticate(with: EmailAuthProvider.credential(withEmail: email, password: password))
        } catch let error as NSError where [AuthErrorCode.wrongPassword.rawValue, AuthErrorCode.invalidCredential.rawValue].contains(error.code) {
            throw NSError(domain: "AuthService", code: error.code, userInfo: [NSLocalizedDescriptionKey: "비밀번호가 올바르지 않습니다."])
        } catch {
            throw NSError(domain: "AuthService", code: -1, userInfo: [NSLocalizedDescriptionKey: authErrorMessage(error)])
        }

        do {
            // 1. Firestore 사용자 문서 삭제  2. Firebase Authentication 계정 삭제 (다시 눌러도 이어서 지워진다)
            try await db.collection("users").document(uid).delete()
            try await user.delete()
        } catch {
            throw NSError(domain: "AuthService", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "계정이 아직 다 지워지지 않았습니다. 인터넷 연결을 확인하고 다시 시도해 주세요."])
        }

        // 3. 로컬 상태 초기화
        currentUser = nil
        authState = .unauthenticated
    }

    /// Firestore에서 사용자 문서를 읽어 authState에 반영
    func fetchAndApplyUserRecord(uid: String) async {
        print("🟢 ZAKAR Log: fetchAndApplyUserRecord for uid: \(uid)")
        do {
            let doc = try await db.collection("users").document(uid).getDocument()
            guard Auth.auth().currentUser?.uid == uid else { return }  // 그사이 로그아웃했다
            guard let data = doc.data(), let record = UserRecord(firestoreData: data, id: uid) else {
                print("🔴 ZAKAR Log: User document not found or invalid - setting unauthenticated")
                signOutFirebase()
                errorMessage = "가입 신청 정보가 없습니다. '동역자 등록'에서 같은 이메일과 비밀번호로 다시 신청해 주세요."
                return
            }
            currentUser = record
            print("🟢 ZAKAR Log: User record loaded - status: \(record.status)")
            switch record.status {
            case .pending:  authState = .pendingApproval
            case .approved: authState = .approved
            case .rejected: authState = .rejected
            }
        } catch {
            guard Auth.auth().currentUser?.uid == uid else { return }
            print("🔴 ZAKAR Log: Error fetching user record: \(error.localizedDescription)")
            errorMessage = "회원 정보를 불러오지 못했습니다. 인터넷 연결을 확인해 주세요."
            authState = .unauthenticated
        }
    }

    // MARK: - Firestore 실시간 승인 상태 리스닝
    /// 승인 대기 화면에서 호출 → 관리자가 승인하면 즉시 메인 화면으로 전환
    func listenForApprovalChangeFirebase(uid: String) {
        db.collection("users").document(uid).addSnapshotListener { [weak self] snapshot, _ in
            Task { @MainActor in
                guard let self, Auth.auth().currentUser?.uid == uid, let data = snapshot?.data(),
                      let record = UserRecord(firestoreData: data, id: uid) else { return }
                self.currentUser = record
                switch record.status {
                case .pending:  self.authState = .pendingApproval
                case .approved: self.authState = .approved
                case .rejected: self.authState = .rejected
                }
            }
        }
    }

    private func authErrorMessage(_ error: Error) -> String {
        let nsError = error as NSError
        print("🔴 AuthError domain=\(nsError.domain) code=\(nsError.code)")
        switch AuthErrorCode(rawValue: nsError.code) {
        case .emailAlreadyInUse: return "이미 등록된 이메일입니다. 로그인해 주세요."
        case .invalidEmail: return "올바른 이메일 형식이 아닙니다."
        case .weakPassword: return "비밀번호는 6자 이상이어야 합니다."
        case .wrongPassword, .userNotFound, .invalidCredential: return "이메일이나 비밀번호가 올바르지 않습니다."
        case .networkError: return "인터넷 연결을 확인해 주세요."
        case .tooManyRequests: return "여러 번 실패해 잠시 막혔습니다. 조금 뒤에 다시 시도해 주세요."
        case .userDisabled: return "사용이 중지된 계정입니다. 관리자에게 문의해 주세요."
        default: return "로그인 서버에서 오류가 났습니다. 잠시 후 다시 시도해 주세요. (\(nsError.code))"
        }
    }
}

// MARK: - UserRecord ↔ Firestore 변환
extension UserRecord {
    var firestoreData: [String: Any] {
        var d: [String: Any] = [
            "email": email,
            "name": name,
            "department": department,
            "role": role.rawValue,
            "status": status.rawValue,
            "requestedAt": Timestamp(date: requestedAt)
        ]
        if let approvedAt { d["approvedAt"] = Timestamp(date: approvedAt) }
        return d
    }

    init?(firestoreData data: [String: Any], id: String) {
        guard
            let email = data["email"] as? String,
            let name = data["name"] as? String,
            let roleRaw = data["role"] as? String,
            let statusRaw = data["status"] as? String,
            let role = UserRole(rawValue: roleRaw),
            let status = UserStatus(rawValue: statusRaw),
            let requestedTS = data["requestedAt"] as? Timestamp
        else { return nil }

        self.id = id
        self.email = email
        self.name = name
        self.department = data["department"] as? String ?? ""
        self.role = role
        self.status = status
        self.requestedAt = requestedTS.dateValue()
        if let approvedTS = data["approvedAt"] as? Timestamp {
            self.approvedAt = approvedTS.dateValue()
        }
    }
}
#endif
