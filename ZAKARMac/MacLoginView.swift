import SwiftUI
import AppKit

// ============================================================
// MacGateView — 승인된 사용자만 앱 안으로 들여보낸다.
// 로그인 전에는 MacRootView를 만들지 않으므로 사진 접근도 묻지 않는다.
// ============================================================

struct MacGateView: View {
    @EnvironmentObject private var auth: MacAuthService
    @EnvironmentObject private var appState: MacAppState

    var body: some View {
        Group {
            switch auth.state {
            case .approved:
                MacRootView().environmentObject(auth.archive)
            case .signedOut:
                MacLoginView()
            case .pending:
                notice(icon: "hourglass", title: "승인을 기다리고 있습니다",
                       text: "관리자가 승인하면 ZAKAR를 쓸 수 있습니다.\n급하면 담당자에게 직접 알려 주세요.", canRefresh: true)
            case .rejected:
                notice(icon: "person.crop.circle.badge.xmark", title: "승인되지 않은 계정입니다",
                       text: "자세한 내용은 관리자에게 문의해 주세요.", canRefresh: false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.background.ignoresSafeArea())
        // 앱으로 돌아올 때마다 승인 상태를 다시 확인한다.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await auth.refreshUser() }
        }
        .onChange(of: auth.user?.id) { _, _ in appState.resetForAccountChange() }
    }

    private func notice(icon: String, title: String, text: String, canRefresh: Bool) -> some View {
        VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(AppTheme.accent)
            Text(title).font(.title2.weight(.semibold)).foregroundStyle(AppTheme.textPrimary)
            Text(text).font(.callout).foregroundStyle(AppTheme.textSecondary)
            if let email = auth.user?.email {
                Text(email).font(.caption).foregroundStyle(AppTheme.textTertiary)
            }
            HStack(spacing: 10) {
                if canRefresh {
                    Button("승인 확인") { Task { await auth.refreshUser() } }.buttonStyle(MacActionButtonStyle())
                }
                Button("로그아웃") { auth.signOut() }.buttonStyle(MacActionButtonStyle(primary: false))
            }
            .padding(.top, 8)
            Text("계정 삭제는 휴대폰 앱의 내 정보에서 할 수 있습니다.")
                .font(.caption).foregroundStyle(AppTheme.textSecondary)
        }
    }
}

struct MacLoginView: View {
    @EnvironmentObject private var auth: MacAuthService

    @State private var isSigningUp = false
    @State private var email = ""
    @State private var password = ""
    @State private var confirmation = ""
    @State private var name = ""
    @State private var department = ""
    @State private var departments: [String] = []
    @State private var isLoadingDepartments = false
    @FocusState private var focus: Field?

    private enum Field { case name, email, password, confirmation }

    private var trimmedEmail: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isValid: Bool {
        guard trimmedEmail.contains("@"), password.count >= 6 else { return false }
        return !isSigningUp || (!trimmedName.isEmpty && !department.isEmpty && password == confirmation)
    }

    var body: some View {
        VStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 84, height: 84)
                .accessibilityHidden(true)
            Text("ZAKAR").font(.title.weight(.bold)).foregroundStyle(AppTheme.textPrimary)
            Text("교회 공동체의 소중한 순간을 함께 기록합니다")
                .font(.callout).foregroundStyle(AppTheme.textSecondary)

            VStack(spacing: 10) {
                if isSigningUp {
                    TextField("이름 (실명)", text: $name).focused($focus, equals: .name)
                        .modifier(LoginField(isFocused: focus == .name))
                    departmentPicker
                }
                TextField("이메일", text: $email).focused($focus, equals: .email)
                    .textContentType(.username)
                    .modifier(LoginField(isFocused: focus == .email))
                SecureField("비밀번호 (6자 이상)", text: $password).focused($focus, equals: .password)
                    .textContentType(.password)
                    .modifier(LoginField(isFocused: focus == .password))
                if isSigningUp {
                    SecureField("비밀번호 확인", text: $confirmation).focused($focus, equals: .confirmation)
                        .modifier(LoginField(isFocused: focus == .confirmation))
                }
            }
            .onSubmit(submit)
            .padding(.top, 8)

            if let message = auth.errorMessage {
                Text(message).font(.callout).foregroundStyle(AppTheme.destructive)
            } else if isSigningUp, !confirmation.isEmpty, password != confirmation {
                Text("비밀번호가 서로 다릅니다.").font(.callout).foregroundStyle(AppTheme.destructive)
            }

            Button(action: submit) {
                Group {
                    if auth.isLoading { ProgressView().controlSize(.small) } else { Text(isSigningUp ? "승인 요청하기" : "로그인") }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(MacActionButtonStyle())
            .disabled(!isValid || auth.isLoading)

            Button(isSigningUp ? "이미 계정이 있습니다 — 로그인" : "처음이신가요? — 동역자 등록") {
                isSigningUp.toggle()
                auth.errorMessage = nil
            }
            .buttonStyle(.plain)
            .font(.callout)
            .foregroundStyle(AppTheme.textSecondary)

            Text(isSigningUp ? "관리자 승인이 끝나면 쓸 수 있습니다."
                 : "휴대폰 ZAKAR와 같은 계정을 씁니다.\n비밀번호를 잊으셨나요? 관리자에게 문의해 주세요.")
                .font(.caption).foregroundStyle(AppTheme.textSecondary).multilineTextAlignment(.center)
            Link("개인정보 처리방침", destination: URL(string: "https://shbang37.github.io/zakar-privacy/")!)
                .font(.caption)
        }
        .frame(width: 320)
        .onAppear { focus = .email }
        .task(id: isSigningUp) { if isSigningUp { await loadDepartments() } }
    }

    @ViewBuilder
    private var departmentPicker: some View {
        if departments.isEmpty {
            HStack {
                Text(isLoadingDepartments ? "부서 목록을 불러오는 중…" : "부서 목록을 불러오지 못했습니다")
                    .foregroundStyle(AppTheme.textSecondary)
                Spacer()
                if isLoadingDepartments { ProgressView().controlSize(.small) } else {
                    Button("다시 시도") { Task { await loadDepartments() } }
                }
            }
            .modifier(LoginField(isFocused: false))
        } else {
            Picker("부서", selection: $department) {
                Text("선택해 주세요").tag("")
                ForEach(departments, id: \.self) { Text($0).tag($0) }
            }
            .modifier(LoginField(isFocused: false))
        }
    }

    private func loadDepartments() async {
        guard departments.isEmpty, !isLoadingDepartments else { return }
        isLoadingDepartments = true
        departments = await auth.departments()
        isLoadingDepartments = false
    }

    private func submit() {
        guard isValid, !auth.isLoading else { return }
        Task {
            if isSigningUp {
                await auth.signUp(email: trimmedEmail, password: password, name: trimmedName, department: department)
            } else {
                await auth.signIn(email: trimmedEmail, password: password)
            }
        }
    }
}

private struct LoginField: ViewModifier {
    let isFocused: Bool

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(.body)
            .foregroundStyle(AppTheme.textPrimary)
            .padding(.horizontal, 14)
            .frame(minHeight: 42)
            .background(AppTheme.card, in: RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous)
                .stroke(isFocused ? AppTheme.accent.opacity(0.6) : AppTheme.hairline, lineWidth: 1))
    }
}

/// 골드(주) · 떠 있는 면(보조) 버튼
struct MacActionButtonStyle: ButtonStyle {
    var primary = true
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(!isEnabled ? AppTheme.textTertiary : primary ? AppTheme.onAccent : AppTheme.textPrimary)
            .padding(.horizontal, 16)
            .frame(minHeight: 36)
            .background(primary && isEnabled ? AppTheme.accent : AppTheme.elevated,
                        in: RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(Rectangle())
    }
}
