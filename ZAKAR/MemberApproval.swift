import SwiftUI
import Combine
import FirebaseFirestore

// ============================================================
// MARK: - MemberApprovalService
// 관리자 iPhone에서 가입 신청을 보고 승인·거절한다.
// 회원 목록을 읽고 고치는 권한은 Backend/firestore.rules가 관리자에게만 준다 — 화면을 숨기는 것은 보조 수단이다.
// 관리자 지정·부서 변경·계정 삭제는 맥의 ZAKAR Admin에서만 한다.
// ============================================================

@MainActor
final class MemberApprovalService: ObservableObject {
    @Published private(set) var members: [UserRecord] = []
    @Published private(set) var isLoaded = false
    @Published private(set) var loadError: String?
    @Published private(set) var savingIDs: Set<String> = []

    private var listener: ListenerRegistration?

    /// 먼저 신청한 사람이 위
    var pending: [UserRecord] {
        members.filter { $0.status == .pending }.sorted { $0.requestedAt < $1.requestedAt }
    }

    func start() {
        stop()
        listener = Firestore.firestore().collection("users").addSnapshotListener { [weak self] snapshot, error in
            Task { @MainActor in
                guard let self, self.listener != nil else { return }
                if let error {
                    print("🔴 ZAKAR Log: 회원 목록 오류: \(error.localizedDescription)")
                    self.loadError = "가입자 목록을 불러오지 못했습니다. 인터넷 연결을 확인하고 다시 시도해 주세요."
                    return
                }
                guard let snapshot else { return }
                self.members = snapshot.documents.compactMap { UserRecord(firestoreData: $0.data(), id: $0.documentID) }
                self.loadError = nil
                self.isLoaded = true
            }
        }
    }

    func stop() {
        listener?.remove()
        listener = nil
        members = []
        isLoaded = false
        loadError = nil
    }

    /// 이름이 같은 다른 가입자 (동명이인을 중복 가입으로 착각하지 않도록 알려 준다)
    func sameName(as member: UserRecord) -> [UserRecord] {
        let name = member.name.trimmingCharacters(in: .whitespaces)
        return members.filter { $0.id != member.id && $0.name.trimmingCharacters(in: .whitespaces) == name }
    }

    /// 화면에서 본 상태 그대로일 때만 바꾼다. 그사이 본인이 탈퇴했거나 다른 관리자가 처리했으면 알린다.
    /// 이미 저장하는 중이면 아무것도 하지 않고 false를 돌려준다.
    func setStatus(_ status: UserRecord.UserStatus, for member: UserRecord) async throws -> Bool {
        guard savingIDs.insert(member.id).inserted else { return false }
        defer { savingIDs.remove(member.id) }

        let db = Firestore.firestore()
        let ref = db.collection("users").document(member.id)
        do {
            _ = try await db.runTransaction { transaction, errorPointer in
                do {
                    let data = try transaction.getDocument(ref).data()
                    guard data?["status"] as? String == member.status.rawValue,
                          data?["email"] as? String == member.email,
                          data?["role"] as? String != UserRecord.UserRole.admin.rawValue else {
                        errorPointer?.pointee = NSError(domain: "MemberApproval", code: 1)
                        return nil
                    }
                    transaction.updateData([
                        "status": status.rawValue,
                        "approvedAt": status == .approved ? FieldValue.serverTimestamp() : NSNull()
                    ], forDocument: ref)
                } catch {
                    errorPointer?.pointee = error as NSError
                }
                return nil
            }
            return true
        } catch let error as NSError {
            print("🔴 ZAKAR Log: 승인 상태 저장 오류: \(error.localizedDescription)")
            let message = error.domain == "MemberApproval"
                ? "그사이 이 가입자의 상태가 바뀌었습니다. 목록을 다시 확인해 주세요."
                : "저장하지 못했습니다. 인터넷 연결을 확인하고 다시 시도해 주세요."
            throw NSError(domain: "MemberApproval", code: error.code, userInfo: [NSLocalizedDescriptionKey: message])
        }
    }
}

extension UserRecord {
    var isApprovedAdmin: Bool { role == .admin && status == .approved }
}

// MARK: - 내 정보의 관리자 카드

struct MemberApprovalCard: View {
    @ObservedObject var service: MemberApprovalService

    var body: some View {
        NavigationLink {
            MemberApprovalView(service: service)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "person.badge.clock")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                Text("가입 승인")
                    .font(AppTheme.Typography.body.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                Text(summary)
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(service.pending.isEmpty ? AppTheme.textSecondary : AppTheme.accent)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppTheme.textTertiary)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(GlassCard(cornerRadius: AppTheme.Radius.card))
        }
        .buttonStyle(.press)
        .accessibilityIdentifier("memberApproval")
    }

    private var summary: String {
        if service.loadError != nil { return "불러오지 못함" }
        guard service.isLoaded else { return "확인 중" }
        return service.pending.isEmpty ? "대기 없음" : "\(service.pending.count)명 대기"
    }
}

// MARK: - 상태를 바꾸기 전 확인

private struct StatusChange: Identifiable {
    let member: UserRecord
    let status: UserRecord.UserStatus
    var id: String { member.id + status.rawValue }

    var title: String {
        switch status {
        case .approved: return "\(member.name) 님을 승인할까요?"
        case .rejected: return "\(member.name) 님의 신청을 거절할까요?"
        case .pending:  return "\(member.name) 님을 대기로 되돌릴까요?"
        }
    }
    var button: String {
        switch status {
        case .approved: return "승인"
        case .rejected: return "거절"
        case .pending:  return "대기로 변경"
        }
    }
    var done: String {
        switch status {
        case .approved: return "\(member.name) 님을 승인했습니다"
        case .rejected: return "\(member.name) 님의 신청을 거절했습니다"
        case .pending:  return "\(member.name) 님을 대기로 되돌렸습니다"
        }
    }
    var message: String {
        let who = "\(member.department) · \(member.email)"
        switch status {
        case .approved: return who + "\n승인하면 바로 앱을 사용할 수 있습니다."
        case .rejected: return who + "\n거절해도 가입자 목록에서 다시 승인할 수 있습니다."
        case .pending:  return who + "\n다시 승인할 때까지 송도청 자료를 올리거나 볼 수 없습니다."
        }
    }
}

private struct StatusChangeAlerts: ViewModifier {
    let service: MemberApprovalService
    @Binding var change: StatusChange?
    @State private var errorMessage: String?

    func body(content: Content) -> some View {
        content
            .alert(change?.title ?? "", isPresented: Binding(get: { change != nil }, set: { if !$0 { change = nil } }),
                   presenting: change) { change in
                Button("취소", role: .cancel) {}
                Button(change.button, role: change.status == .approved ? nil : .destructive) {
                    Task {
                        do {
                            if try await service.setStatus(change.status, for: change.member) {
                                ToastCenter.shared.show(change.done)
                            }
                        }
                        catch { errorMessage = error.localizedDescription }
                    }
                }
            } message: { Text($0.message) }
            .alert("바꾸지 못했습니다", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("확인", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
    }
}

// MARK: - 가입 승인 화면

struct MemberApprovalView: View {
    @ObservedObject var service: MemberApprovalService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var change: StatusChange?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let error = service.loadError {
                    VStack(spacing: 12) {
                        Text(error)
                            .font(AppTheme.Typography.body)
                            .foregroundStyle(AppTheme.textSecondary)
                            .multilineTextAlignment(.center)
                        Button("다시 시도") { service.start() }
                            .font(AppTheme.Typography.body.weight(.semibold))
                            .foregroundStyle(AppTheme.accent)
                            .frame(minHeight: 44)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
                } else if !service.isLoaded {
                    ProgressView()
                        .tint(AppTheme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 48)
                } else {
                    if service.pending.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "checkmark.circle")
                                .font(.system(size: 32))
                                .foregroundStyle(AppTheme.accent)
                            Text("기다리는 가입 신청이 없습니다")
                                .font(AppTheme.Typography.body)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                    } else {
                        Text("승인 대기 \(service.pending.count)")
                            .font(AppTheme.Typography.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                        ForEach(service.pending) {
                            pendingCard($0)
                                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .trailing)))
                        }
                    }

                    NavigationLink {
                        MemberListView(service: service)
                    } label: {
                        HStack {
                            Text("가입자")
                                .foregroundStyle(AppTheme.textPrimary)
                            Spacer()
                            Text("\(service.members.count)")
                                .foregroundStyle(AppTheme.textSecondary)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(AppTheme.textTertiary)
                        }
                        .font(AppTheme.Typography.body.weight(.semibold))
                        .padding(.horizontal, 16)
                        .frame(minHeight: 52)
                        .background(GlassCard(cornerRadius: AppTheme.Radius.card))
                    }
                    .buttonStyle(.press)
                }
            }
            .padding(20)
            .animation(reduceMotion ? .easeOut(duration: 0.2) : AppTheme.Motion.cardMove, value: service.pending.map(\.id))
        }
        .background(AppTheme.background.ignoresSafeArea())
        .navigationTitle("가입 승인")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(StatusChangeAlerts(service: service, change: $change))
    }

    private func pendingCard(_ member: UserRecord) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            MemberInfo(member: member, sameName: service.sameName(as: member))
            if service.savingIDs.contains(member.id) {
                HStack(spacing: 8) {
                    ProgressView().tint(AppTheme.textSecondary)
                    Text("저장하는 중")
                        .font(AppTheme.Typography.body)
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
            } else {
                HStack(spacing: 10) {
                    actionButton("거절", color: AppTheme.destructive, fill: AppTheme.elevated) {
                        change = StatusChange(member: member, status: .rejected)
                    }
                    .accessibilityLabel("\(member.name) 거절")
                    actionButton("승인", color: AppTheme.onAccent, fill: AppTheme.accent) {
                        change = StatusChange(member: member, status: .approved)
                    }
                    .accessibilityLabel("\(member.name) 승인")
                }
            }
        }
        .padding(16)
        .background(GlassCard(cornerRadius: AppTheme.Radius.card))
    }

    private func actionButton(_ title: String, color: Color, fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(AppTheme.Typography.body.weight(.semibold))
                .foregroundStyle(color)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous).fill(fill))
        }
        .buttonStyle(.press)
    }
}

// MARK: - 전체 가입자

struct MemberListView: View {
    @ObservedObject var service: MemberApprovalService
    @State private var search = ""
    @State private var change: StatusChange?

    private var shown: [UserRecord] {
        let sorted = service.members.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
        let word = search.trimmingCharacters(in: .whitespaces)
        guard !word.isEmpty else { return sorted }
        return sorted.filter { [$0.name, $0.department, $0.email].contains { $0.localizedCaseInsensitiveContains(word) } }
    }

    var body: some View {
        List {
            ForEach([UserRecord.UserStatus.pending, .approved, .rejected], id: \.self) { status in
                let group = shown.filter { $0.status == status }
                if !group.isEmpty {
                    Section("\(status.displayName) \(group.count)") {
                        ForEach(group) { row($0) }
                    }
                    .listRowBackground(AppTheme.card)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppTheme.background.ignoresSafeArea())
        .overlay {
            if shown.isEmpty {
                Text("찾는 가입자가 없습니다")
                    .font(AppTheme.Typography.body)
                    .foregroundStyle(AppTheme.textSecondary)
            }
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "이름, 부서, 이메일")
        .navigationTitle("가입자")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(StatusChangeAlerts(service: service, change: $change))
    }

    private func row(_ member: UserRecord) -> some View {
        HStack {
            MemberInfo(member: member, sameName: service.sameName(as: member))
            Spacer(minLength: 8)
            if service.savingIDs.contains(member.id) {
                ProgressView()
            } else if member.role == .admin {
                // 관리자가 스스로 막히지 않도록 여기서는 바꿀 수 없다.
                Text("관리자")
                    .font(AppTheme.Typography.badge)
                    .foregroundStyle(AppTheme.accent)
            } else {
                Menu {
                    if member.status != .approved {
                        Button("승인") { change = StatusChange(member: member, status: .approved) }
                    }
                    if member.status != .pending {
                        Button("대기로 변경") { change = StatusChange(member: member, status: .pending) }
                    }
                    if member.status != .rejected {
                        Button("거절", role: .destructive) { change = StatusChange(member: member, status: .rejected) }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 20))
                        .foregroundStyle(AppTheme.textSecondary)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("\(member.name) 상태 변경")
            }
        }
    }
}

// MARK: - 이름 · 부서 · 이메일 · 신청 시각

private struct MemberInfo: View {
    let member: UserRecord
    let sameName: [UserRecord]

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ko_KR")
        f.dateStyle = .medium
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(member.department.isEmpty ? member.name : "\(member.name) · \(member.department)")
                .font(AppTheme.Typography.headline)
                .foregroundStyle(AppTheme.textPrimary)
            Text(member.email)
                .font(AppTheme.Typography.caption)
                .foregroundStyle(AppTheme.textSecondary)
            Text("신청 \(Self.dateFormatter.string(from: member.requestedAt))")
                .font(AppTheme.Typography.caption)
                .foregroundStyle(AppTheme.textTertiary)
            if !sameName.isEmpty {
                Label("같은 이름이 있습니다: " + sameName.map { "\($0.email) (\($0.status.displayName))" }.joined(separator: ", "),
                      systemImage: "person.2")
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(AppTheme.accent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}
