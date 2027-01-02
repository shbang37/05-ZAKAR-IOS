import SwiftUI
import Combine
import Photos

// ============================================================
// 짧은 알림(토스트) · 동작 줄이기 · 사진 접근 안내 — 여러 화면이 함께 쓰는 피드백
// ============================================================

/// 화면 아래에 잠깐 뜨는 한 줄 알림. 앱 전체에 하나뿐이라, 정리 화면이 닫히거나
/// 다음 그룹으로 바뀌어도 '되돌리기'가 사라지지 않고 이어서 보인다.
@MainActor
final class ToastCenter: ObservableObject {
    static let shared = ToastCenter()

    struct Toast: Identifiable {
        let id = UUID()
        let text: String
        let isFailure: Bool
        let actionTitle: String?
        let action: (() -> Void)?
    }

    @Published private(set) var current: Toast?
    private var hiding: Task<Void, Never>?

    func show(_ text: String, isFailure: Bool = false, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        current = Toast(text: text, isFailure: isFailure, actionTitle: actionTitle, action: action)
        AccessibilityNotification.Announcement(actionTitle.map { "\(text), \($0) 버튼이 있습니다" } ?? text).post()
        if isFailure { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
        // VoiceOver로는 버튼까지 가는 데 시간이 걸려 더 오래 둔다
        let seconds = UIAccessibility.isVoiceOverRunning ? 12.0 : 4.0
        hiding?.cancel()
        hiding = Task {
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { current = nil }
        }
    }

    func dismiss() {
        hiding?.cancel()
        current = nil
    }
}

private struct ToastHost: ViewModifier {
    @ObservedObject private var center = ToastCenter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let bottom: CGFloat

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            ZStack {
                if let toast = center.current {
                    bar(toast)
                        .id(toast.id)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, bottom)
            .animation(reduceMotion ? .easeOut(duration: 0.2) : AppTheme.Motion.quick, value: center.current?.id)
        }
    }

    private func bar(_ toast: ToastCenter.Toast) -> some View {
        HStack(spacing: 12) {
            if toast.isFailure {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(AppTheme.destructive)
            }
            Text(toast.text)
                .foregroundStyle(AppTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if let title = toast.actionTitle, let action = toast.action {
                Spacer(minLength: 8)
                Button(title) {
                    center.dismiss()
                    action()
                }
                .fontWeight(.bold)
                .foregroundStyle(AppTheme.accent)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
        }
        .font(AppTheme.Typography.body)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .background(AppTheme.elevated, in: RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous).stroke(AppTheme.hairline, lineWidth: 1))
    }
}

/// 아이폰 설정의 '동작 줄이기'가 켜져 있으면 이 화면 안의 움직임을 끈다 (내용은 바로 보인다)
private struct StillWhenReduced: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.transaction {
            guard reduceMotion else { return }
            $0.animation = nil
            $0.disablesAnimations = true
        }
    }
}

extension View {
    /// 전체 화면으로 덮는 화면은 아래 화면의 알림을 가리므로 각자 붙인다
    func toastHost(bottom: CGFloat) -> some View { modifier(ToastHost(bottom: bottom)) }
    func stillWhenMotionReduced() -> some View { modifier(StillWhenReduced()) }
}

// MARK: - 사진 접근이 꺼져 있을 때

struct PhotoAccessNotice: View {
    @EnvironmentObject private var photoManager: PhotoManager

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "lock")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(AppTheme.textSecondary)
            Text("사진 접근이 꺼져 있어요")
                .font(AppTheme.Typography.headline.weight(.bold))
                .foregroundStyle(AppTheme.textPrimary)
            Text("허용하면 사진을 정리하고 올릴 수 있습니다.\n행사 자료는 지금도 아카이브에서 볼 수 있어요.")
                .font(AppTheme.Typography.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .multilineTextAlignment(.center)
            Button(action: allow) {
                Text("사진 접근 허용하기")
                    .font(AppTheme.Typography.body.weight(.semibold))
                    .foregroundStyle(AppTheme.onAccent)
                    .padding(.horizontal, 20)
                    .frame(minHeight: 44)
                    .background(AppTheme.accent, in: RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous))
            }
            .buttonStyle(.press)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(20)
    }

    /// 한 번 거부하면 iOS가 다시 묻지 않으므로 설정으로 보낸다
    private func allow() {
        if PHPhotoLibrary.authorizationStatus(for: .readWrite) == .notDetermined {
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { _ in
                Task { @MainActor in photoManager.refreshIfLibraryChanged() }
            }
        } else if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
}
