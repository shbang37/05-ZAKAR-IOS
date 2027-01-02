import SwiftUI

// MARK: - 승인 대기 화면
struct PendingApprovalView: View {
    @EnvironmentObject private var auth: AuthService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulseScale: CGFloat = 1.0
    @State private var appear = false

    var body: some View {
        ZStack {
            PremiumBackground(style: .warm)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer()

                // 아이콘 (맥박 애니메이션)
                ZStack {
                    Circle()
                        .stroke(AppTheme.accent.opacity(0.15), lineWidth: 1)
                        .frame(width: 130, height: 130)
                        .scaleEffect(pulseScale)
                        .opacity(2.0 - pulseScale)

                    // 글로우 없이 카드 면 + 골드 테두리
                    Circle()
                        .fill(AppTheme.card)
                        .frame(width: 96, height: 96)
                        .overlay(Circle().stroke(AppTheme.accent.opacity(0.4), lineWidth: 1.5))

                    Image(systemName: "clock.badge")
                        .font(.system(size: 38, weight: .semibold))
                        .foregroundStyle(AppTheme.accent)
                }
                .scaleEffect(appear ? 1 : 0.7)
                .opacity(appear ? 1 : 0)
                .animation(AppTheme.Motion.appear, value: appear)

                Spacer().frame(height: 32)

                // 텍스트
                VStack(spacing: 10) {
                    Text("승인 대기 중")
                        .font(AppTheme.Typography.title)
                        .foregroundStyle(AppTheme.textPrimary)

                    Text("공동체 관리자의 승인 후 이용하실 수 있습니다.\n급하면 담당자에게 직접 알려 주세요.")
                        .font(AppTheme.Typography.body)
                        .foregroundStyle(AppTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(4)
                        .padding(.horizontal, 40)
                }
                .opacity(appear ? 1 : 0)
                .animation(AppTheme.Motion.appear.delay(0.2), value: appear)

                Spacer().frame(height: 36)

                // 사용자 정보 카드
                if let user = auth.currentUser {
                    userInfoCard(user: user)
                        .padding(.horizontal, 28)
                        .opacity(appear ? 1 : 0)
                        .animation(AppTheme.Motion.appear.delay(0.35), value: appear)
                }

                Spacer().frame(height: 24)

                // 안내 스텝
                waitingSteps
                    .padding(.horizontal, 28)
                    .opacity(appear ? 1 : 0)
                    .animation(AppTheme.Motion.appear.delay(0.45), value: appear)

                Spacer()

                // 로그아웃 버튼
                Button {
                    auth.signOut()
                } label: {
                    // 보조 버튼 — 떠 있는 면
                    Text("다른 계정으로 로그인")
                        .font(AppTheme.Typography.body.weight(.medium))
                        .foregroundStyle(AppTheme.textPrimary)
                        .padding(.horizontal, 24)
                        .frame(minHeight: 44)
                        .background(AppTheme.elevated)
                        .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous))
                }
                .buttonStyle(.press)
                .padding(.bottom, 8)
                .opacity(appear ? 1 : 0)
                .animation(AppTheme.Motion.appear.delay(0.55), value: appear)

                DeleteAccountLink()
                    .padding(.bottom, 24)
            }
        }
        .preferredColorScheme(.dark)
        .stillWhenMotionReduced()
        .onAppear {
            appear = true
            startPulse()
            // 승인 상태 실시간 리스닝
            if let uid = auth.currentUser?.id {
                auth.listenForApprovalChange(uid: uid)
            }
        }
    }

    private func userInfoCard(user: UserRecord) -> some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(AppTheme.elevated)
                    .frame(width: 44, height: 44)
                Text(String(user.name.prefix(1)))
                    .font(AppTheme.Typography.headline.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(user.name)
                    .font(AppTheme.Typography.body.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Text(user.email)
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            Spacer()
            Text(user.role.displayName)
                .font(AppTheme.Typography.badge.weight(.bold))
                .foregroundStyle(AppTheme.accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(AppTheme.accent.opacity(0.15))
                .clipShape(Capsule())
        }
        .padding(16)
        .background(GlassCard(cornerRadius: AppTheme.Radius.card))
    }

    private var waitingSteps: some View {
        VStack(alignment: .leading, spacing: 12) {
            stepRow(number: "1", text: "가입 신청이 접수되었습니다", done: true)
            stepRow(number: "2", text: "관리자 검토 및 승인 중", done: false, isActive: true)
            stepRow(number: "3", text: "승인 완료 시 자동으로 앱이 열립니다", done: false)
        }
        .padding(16)
        .background(GlassCard(cornerRadius: AppTheme.Radius.card))
    }

    private func stepRow(number: String, text: String, done: Bool, isActive: Bool = false) -> some View {
        HStack(spacing: 12) {
            ZStack {
                // 완료 = 골드 면, 진행 중 = 골드 테두리, 대기 = 떠 있는 면
                Circle()
                    .fill(done ? AppTheme.accent : AppTheme.elevated)
                    .overlay(Circle().stroke(isActive ? AppTheme.accent : Color.clear, lineWidth: 1.5))
                    .frame(width: 24, height: 24)
                if done {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(AppTheme.onAccent)
                } else {
                    Text(number)
                        .font(AppTheme.Typography.badge.weight(.bold))
                        .foregroundStyle(isActive ? AppTheme.accent : AppTheme.textTertiary)
                }
            }
            Text(text)
                .font(AppTheme.Typography.caption.weight(isActive ? .semibold : .regular))
                .foregroundStyle(isActive ? AppTheme.textPrimary : (done ? AppTheme.textSecondary : AppTheme.textTertiary))
        }
    }

    private func startPulse() {
        guard !reduceMotion else { return }
        withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: false)) {
            pulseScale = 1.5
        }
    }
}

// MARK: - 승인 거절 화면
struct RejectedView: View {
    @EnvironmentObject private var auth: AuthService
    @State private var appear = false

    var body: some View {
        ZStack {
            PremiumBackground(style: .warm)

            VStack(spacing: 0) {
                Spacer()

                ZStack {
                    Circle()
                        .fill(AppTheme.card)
                        .frame(width: 96, height: 96)
                        .overlay(Circle().stroke(AppTheme.destructive.opacity(0.4), lineWidth: 1.5))
                    Image(systemName: "xmark.shield.fill")
                        .font(.system(size: 40, weight: .semibold))
                        .foregroundStyle(AppTheme.destructive)
                }
                .scaleEffect(appear ? 1 : 0.7)
                .opacity(appear ? 1 : 0)
                .animation(AppTheme.Motion.appear, value: appear)

                Spacer().frame(height: 28)

                VStack(spacing: 10) {
                    Text("접근이 거절되었습니다")
                        .font(AppTheme.Typography.title)
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("관리자에 의해 접근이 거절되었습니다.\n담당 사역자에게 문의해주세요.")
                        .font(AppTheme.Typography.body)
                        .foregroundStyle(AppTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(4)
                        .padding(.horizontal, 40)
                }
                .opacity(appear ? 1 : 0)
                .animation(AppTheme.Motion.appear.delay(0.2), value: appear)

                Spacer()

                // 보조 버튼 — 떠 있는 면
                Button { auth.signOut() } label: {
                    Text("로그아웃")
                        .font(AppTheme.Typography.headline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(AppTheme.elevated)
                        .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous))
                }
                .buttonStyle(.press)
                .padding(.horizontal, 28)
                .padding(.bottom, 8)
                .opacity(appear ? 1 : 0)
                .animation(AppTheme.Motion.appear.delay(0.4), value: appear)

                DeleteAccountLink()
                    .padding(.bottom, 24)
            }
        }
        .preferredColorScheme(.dark)
        .stillWhenMotionReduced()
        .onAppear { appear = true }
    }
}

#Preview {
    PendingApprovalView()
        .environmentObject(AuthService())
}
