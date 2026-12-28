import SwiftUI

/// 계정 삭제 확인(비밀번호)과 실행. 내 정보·승인 대기·승인 거절 화면이 함께 쓴다.
struct AccountDeletion: ViewModifier {
    @Binding var isPresented: Bool
    @EnvironmentObject private var auth: AuthService
    @EnvironmentObject private var drive: GoogleDriveService
    @State private var password = ""
    @State private var errorMessage: String?

    func body(content: Content) -> some View {
        content
            .alert("계정 삭제", isPresented: $isPresented) {
                SecureField("비밀번호", text: $password)
                Button("취소", role: .cancel) { password = "" }
                Button("삭제", role: .destructive) {
                    let entered = password
                    password = ""
                    Task { await delete(password: entered) }
                }
            } message: {
                Text("이름·이메일·부서와 로그인 계정이 영구적으로 삭제되고 되돌릴 수 없습니다.\n\n송도청 드라이브에 올린 자료는 남습니다. 지우려면 관리자에게 알려 주세요.\n\n계속하려면 비밀번호를 입력하세요.")
            }
            .alert("계정을 삭제하지 못했습니다", isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
            )) { Button("확인", role: .cancel) {} } message: { Text(errorMessage ?? "") }
    }

    private func delete(password: String) async {
        do {
            try await auth.deleteAccount(password: password)
            // 계정이 지워진 뒤에만 기기에 저장한 기록을 지운다.
            drive.unlink()
            LocalDB.clearAll()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// 승인 전·거절된 사람도 계정을 지울 수 있게 하는 글자 버튼
struct DeleteAccountLink: View {
    @EnvironmentObject private var auth: AuthService
    @State private var isConfirming = false

    var body: some View {
        Button(auth.isLoading ? "삭제 중…" : "계정 삭제") { isConfirming = true }
            .font(AppTheme.Typography.caption)
            .foregroundStyle(AppTheme.textSecondary)
            .frame(minHeight: 44)
            .disabled(auth.isLoading)
            .modifier(AccountDeletion(isPresented: $isConfirming))
    }
}
