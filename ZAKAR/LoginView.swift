import SwiftUI

// MARK: - 로그인 / 회원가입 화면
struct LoginView: View {
    @EnvironmentObject private var auth: AuthService
    @State private var mode: Mode = .signIn
    @State private var email = ""
    @State private var password = ""
    @State private var name = ""
    @State private var confirmPassword = ""
    @State private var selectedDepartment = ""
    @State private var departments: [String] = []
    @State private var isLoadingDepartments = false
    @State private var appear = false
    @FocusState private var focusField: Field?

    enum Mode { case signIn, signUp }
    enum Field { case name, email, password, confirmPassword }

    var body: some View {
        print("🔵 ZAKAR Log: LoginView.body - Rendering LoginView")
        return ZStack {
            // Premium background
            PremiumBackground(style: .warm)

            ScrollView {
                VStack(spacing: 0) {
                    Spacer().frame(height: 60)

                    // 로고
                    logoSection

                    Spacer().frame(height: 40)

                    // 탭 전환
                    modePicker
                        .padding(.horizontal, 24)

                    Spacer().frame(height: 28)

                    // 입력 폼
                    formSection
                        .padding(.horizontal, 24)

                    Spacer().frame(height: 20)

                    // 에러 메시지
                    if let error = auth.errorMessage {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .foregroundStyle(AppTheme.destructive)
                                .font(.system(size: 14))
                            Text(error)
                                .font(AppTheme.Typography.caption)
                                .foregroundStyle(AppTheme.destructive)
                        }
                        .padding(.horizontal, 24)
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    Spacer().frame(height: 20)

                    // 액션 버튼
                    actionButton
                        .padding(.horizontal, 24)

                    Spacer().frame(height: 40)

                    // 안내 문구
                    footerNote
                        .padding(.horizontal, 32)

                    Spacer().frame(height: 40)
                }
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .preferredColorScheme(.dark)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = false // 올리는 중에 로그아웃해도 화면이 다시 꺼지게 한다
            print("🔵 ZAKAR Log: LoginView.onAppear - LoginView appeared")
            withAnimation(AppTheme.Motion.appear) { appear = true }
        }
        .animation(.easeInOut(duration: 0.25), value: mode)
        .animation(.easeInOut(duration: 0.2), value: auth.errorMessage)
    }

    // MARK: - 로고
    private var logoSection: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(.ultraThinMaterial)
                    .frame(width: 80, height: 80)
                    .overlay(Circle().stroke(Color.white.opacity(0.15), lineWidth: 1))
                Image("AppLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 52, height: 52)
                    .clipShape(Circle())
            }
            .scaleEffect(appear ? 1 : 0.7)
            .opacity(appear ? 1 : 0)

            // 로고·워드마크 — 로고 재디자인 대상이라 그대로 둔다
            Text("ZAKAR")
                .font(.system(size: 28, weight: .black, design: .rounded))
                .foregroundColor(.white)
                .tracking(4)
                .opacity(appear ? 1 : 0)

            Text("교회 공동체의 소중한 순간을 함께 기록합니다")
                .font(AppTheme.Typography.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .multilineTextAlignment(.center)
                .opacity(appear ? 1 : 0)
        }
    }

    // MARK: - 모드 피커
    private var modePicker: some View {
        HStack(spacing: 0) {
            ForEach([Mode.signIn, Mode.signUp], id: \.self) { m in
                Button {
                    withAnimation { mode = m; auth.errorMessage = nil }
                } label: {
                    // 선택된 탭은 떠 있는 면 — 카드 면 위 한 단계 밝게
                    Text(m == .signIn ? "로그인" : "동역자 등록")
                        .font(AppTheme.Typography.body.weight(.semibold))
                        .foregroundStyle(mode == m ? AppTheme.textPrimary : AppTheme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                        .background(mode == m ? AppTheme.elevated : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous))
                }
            }
        }
        .padding(4)
        .background(AppTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous)
            .stroke(AppTheme.hairline, lineWidth: 1))
    }

    // MARK: - 입력 폼
    private var formSection: some View {
        VStack(spacing: 12) {
            if mode == .signUp {
                inputField(
                    icon: "person.fill",
                    placeholder: "이름 (실명)",
                    text: $name,
                    field: .name
                )
                .transition(.move(edge: .top).combined(with: .opacity))

                // 부서 선택 드롭다운
                departmentPicker
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            inputField(
                icon: "envelope.fill",
                placeholder: "이메일",
                text: $email,
                field: .email,
                keyboardType: .emailAddress
            )

            inputField(
                icon: "lock.fill",
                placeholder: "비밀번호 (6자 이상)",
                text: $password,
                field: .password,
                isSecure: true
            )

            if mode == .signUp {
                inputField(
                    icon: "lock.fill",
                    placeholder: "비밀번호 확인",
                    text: $confirmPassword,
                    field: .confirmPassword,
                    isSecure: true
                )
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .task(id: mode) { if mode == .signUp { await loadDepartments() } }
    }

    // MARK: - 부서 피커
    private var departmentPicker: some View {
        HStack(spacing: 12) {
            Image(systemName: "building.2.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppTheme.textTertiary)
                .frame(width: 20)

            if departments.isEmpty {
                HStack {
                    if isLoadingDepartments { ProgressView().scaleEffect(0.7).tint(AppTheme.textSecondary) }
                    Text(isLoadingDepartments ? "부서 목록 불러오는 중..." : "부서 목록을 불러오지 못했습니다")
                        .font(AppTheme.Typography.body)
                        .foregroundStyle(AppTheme.textSecondary)
                    Spacer()
                    if !isLoadingDepartments {
                        Button("다시 시도") { Task { await loadDepartments() } }
                            .font(AppTheme.Typography.body.weight(.semibold))
                            .foregroundStyle(AppTheme.accent)
                    }
                }
            } else {
                Menu {
                    ForEach(departments, id: \.self) { dept in
                        Button(dept) { selectedDepartment = dept }
                    }
                } label: {
                    HStack {
                        Text(selectedDepartment.isEmpty ? "부서 선택" : selectedDepartment)
                            .font(AppTheme.Typography.body)
                            .foregroundStyle(selectedDepartment.isEmpty ? AppTheme.textTertiary : AppTheme.textPrimary)
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(AppTheme.textTertiary)
                    }
                }
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .background(AppTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous)
                .stroke(AppTheme.hairline, lineWidth: 1)
        )
    }

    private func inputField(
        icon: String,
        placeholder: String,
        text: Binding<String>,
        field: Field,
        keyboardType: UIKeyboardType = .default,
        isSecure: Bool = false
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppTheme.textTertiary)
                .frame(width: 20)

            if isSecure {
                SecureField(placeholder, text: text)
                    .focused($focusField, equals: field)
                    .font(AppTheme.Typography.body)
                    .foregroundStyle(AppTheme.textPrimary)
                    .tint(AppTheme.accent)
                    .submitLabel(field == .confirmPassword || (mode == .signIn && field == .password) ? .done : .next)
                    .onSubmit { advanceFocus(from: field) }
            } else {
                TextField(placeholder, text: text)
                    .focused($focusField, equals: field)
                    .font(AppTheme.Typography.body)
                    .foregroundStyle(AppTheme.textPrimary)
                    .tint(AppTheme.accent)
                    .keyboardType(keyboardType)
                    .autocapitalization(.none)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .onSubmit { advanceFocus(from: field) }
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .background(AppTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous))
        .overlay(
            // 포커스된 칸만 골드 테두리
            RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous)
                .stroke(focusField == field ? AppTheme.accent.opacity(0.6) : AppTheme.hairline, lineWidth: 1)
        )
    }

    private func advanceFocus(from field: Field) {
        switch field {
        case .name:            focusField = .email
        case .email:           focusField = .password
        case .password:        focusField = mode == .signUp ? .confirmPassword : nil
        case .confirmPassword: focusField = nil
        }
    }

    // MARK: - 액션 버튼
    private var actionButton: some View {
        Button {
            focusField = nil
            Task { await performAction() }
        } label: {
            ZStack {
                if auth.isLoading {
                    ProgressView().tint(AppTheme.onAccent).scaleEffect(0.9)
                } else {
                    Text(mode == .signIn ? "로그인" : "승인 요청하기")
                        .font(AppTheme.Typography.headline.weight(.bold))
                        .foregroundStyle(isFormValid ? AppTheme.onAccent : AppTheme.textTertiary)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            // 입력이 덜 됐으면 떠 있는 면 + 약한 글자로 비활성 표시
            .background(isFormValid ? AppTheme.accent : AppTheme.elevated)
            .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous))
        }
        .buttonStyle(.press)
        .disabled(!isFormValid || auth.isLoading)
    }

    // MARK: - 하단 안내
    private var footerNote: some View {
        VStack(spacing: 4) {
            if mode == .signUp {
                Text("등록 후 관리자 승인이 완료되면\n앱을 사용할 수 있습니다.")
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(AppTheme.textTertiary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
            } else {
                Text("ZAKAR는 은혜의 교회 동역자 전용 앱입니다.")
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(AppTheme.textTertiary)
                Text("비밀번호를 잊으셨나요? 관리자에게 문의해 주세요.")
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            Link("개인정보 처리방침", destination: AppLinks.privacyPolicy)
                .font(AppTheme.Typography.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .frame(minHeight: 44)
        }
    }

    private func loadDepartments() async {
        guard departments.isEmpty, !isLoadingDepartments else { return }
        isLoadingDepartments = true
        departments = await auth.fetchDepartments()
        isLoadingDepartments = false
    }

    // MARK: - 유효성
    private var isFormValid: Bool {
        let emailOK = email.contains("@") && email.contains(".")
        let pwOK    = password.count >= 6
        if mode == .signIn { return emailOK && pwOK }
        return emailOK && pwOK && password == confirmPassword
            && !name.trimmingCharacters(in: .whitespaces).isEmpty
            && !selectedDepartment.isEmpty
    }

    private func performAction() async {
        if mode == .signIn {
            await auth.signIn(email: email.lowercased().trimmingCharacters(in: .whitespaces),
                              password: password)
        } else {
            guard password == confirmPassword else {
                auth.errorMessage = "비밀번호가 일치하지 않습니다."
                return
            }
            await auth.signUp(
                email: email.lowercased().trimmingCharacters(in: .whitespaces),
                password: password,
                name: name.trimmingCharacters(in: .whitespaces),
                department: selectedDepartment
            )
        }
    }
}

#Preview {
    LoginView()
        .environmentObject(AuthService())
}
