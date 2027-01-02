import SwiftUI

enum AppLinks {
    static let privacyPolicy = URL(string: "https://github.com/shbang37/05-ZAKAR-IOS/blob/main/PRIVACY_POLICY.md")!
}

// MARK: - 내 정보 화면 (일반 사용자)
struct ProfileView: View {
    @EnvironmentObject private var auth: AuthService
    @EnvironmentObject private var drive: GoogleDriveService
    @ObservedObject var members: MemberApprovalService
    let archive: ChurchArchive
    @State private var showSignOutAlert = false
    @State private var showDriveError = false
    @State private var showDeleteAccountAlert = false

    var body: some View {
        NavigationView {
            ZStack {
                PremiumBackground(style: .deep)
                    .ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 20) {
                        // 프로필 카드
                        profileCard

                        if auth.currentUser?.isApprovedAdmin == true {
                            MemberApprovalCard(service: members)
                        }

                        // 구글 드라이브 연결 카드
                        // 개인 구글 드라이브 연결은 쓰지 않는다 — 송도청 드라이브는 ZAKAR 로그인만으로 쓴다 (driveConnectionCard 보존)

                        // 아카이브 안내
                        roleInfoCard

                        Spacer(minLength: 20)

                        // 로그아웃 버튼
                        signOutButton
                        
                        Link("개인정보 처리방침", destination: AppLinks.privacyPolicy)
                            .font(AppTheme.Typography.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                            .frame(minHeight: 44)

                        // 되돌릴 수 없는 일이라 로그아웃과 떼어 맨 아래에 작게 둔다
                        deleteAccountButton
                            .padding(.top, 12)
                            .padding(.bottom, 24)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 16)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("내 정보")
                        .font(AppTheme.Typography.headline.weight(.bold))
                        .foregroundStyle(AppTheme.textPrimary)
                }
            }
        }
        .alert("로그아웃", isPresented: $showSignOutAlert) {
            Button("취소", role: .cancel) {}
            Button("로그아웃", role: .destructive) { auth.signOut() }
        } message: {
            Text(archive.isUploading ? "지금 올리는 파일까지만 올라가고 나머지는 멈춥니다." : "로그아웃 하시겠습니까?")
        }
        .modifier(AccountDeletion(isPresented: $showDeleteAccountAlert))
    }

    // MARK: - 프로필 카드
    private var profileCard: some View {
        VStack(spacing: 16) {
            // 아바타 — 떠 있는 면 위 골드 이니셜 (그라데이션·글로우 대신)
            ZStack {
                Circle()
                    .fill(AppTheme.elevated)
                    .frame(width: 72, height: 72)
                    .overlay(
                        Circle()
                            .stroke(AppTheme.accent, lineWidth: 2)
                    )
                Text(auth.currentUser?.name.prefix(1).uppercased() ?? "?")
                    .font(AppTheme.Typography.largeTitle)
                    .foregroundStyle(AppTheme.accent)
            }

            VStack(spacing: 6) {
                Text(auth.currentUser?.name ?? "사용자")
                    .font(AppTheme.Typography.title)
                    .foregroundStyle(AppTheme.textPrimary)
                Text(auth.currentUser?.department ?? "")
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }

            // 역할 및 상태 배지
            if let user = auth.currentUser {
                HStack(spacing: 8) {
                    roleBadge(user.role)
                    statusBadge(user.status)
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .background(GlassCard(cornerRadius: AppTheme.Radius.card))
    }

    private func roleBadge(_ role: UserRecord.UserRole) -> some View {
        // 관리자만 골드 강조, 나머지 역할은 보조 글자색
        let color: Color = role == .admin ? AppTheme.accent : AppTheme.textSecondary
        return Text(role.displayName)
            .font(AppTheme.Typography.badge.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Capsule().fill(AppTheme.elevated))
    }

    private func statusBadge(_ status: UserRecord.UserStatus) -> some View {
        // 승인=골드, 대기=보조, 그 외(거절 등)=삭제 색 — 초록·주황 금지
        let color: Color = status == .approved ? AppTheme.accent : (status == .pending ? AppTheme.textSecondary : AppTheme.destructive)
        return Text(status.displayName)
            .font(AppTheme.Typography.badge.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Capsule().fill(AppTheme.elevated))
    }

    // MARK: - 구글 드라이브 연결 카드
    private var driveConnectionCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "cloud.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                Text("구글 드라이브 연동")
                    .font(AppTheme.Typography.body.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                if drive.isLinked {
                    Circle()
                        .fill(AppTheme.accent)
                        .frame(width: 8, height: 8)
                }
            }

            if drive.isLinked {
                // 연결됨 상태
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(AppTheme.accent)
                        Text("연결됨")
                            .font(AppTheme.Typography.caption)
                            .foregroundStyle(AppTheme.textPrimary)
                    }
                    if let email = drive.linkedEmail {
                        Text(email)
                            .font(AppTheme.Typography.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    Button {
                        drive.unlink()
                    } label: {
                        Text("연결 해제")
                            .font(AppTheme.Typography.caption)
                            .foregroundStyle(AppTheme.destructive)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 44)
                            .background(
                                RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous)
                                    .fill(AppTheme.elevated)
                            )
                    }
                    .padding(.top, 4)
                }
            } else {
                // 미연결 상태
                VStack(alignment: .leading, spacing: 8) {
                    Text("구글 드라이브에 연결하여\n사진을 자동으로 백업하세요.")
                        .font(AppTheme.Typography.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineSpacing(3)
                    
                    Button {
                        Task {
                            await drive.link()
                            if drive.linkError != nil {
                                showDriveError = true
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if drive.isLinking {
                                ProgressView()
                                    .scaleEffect(0.8)
                                    .tint(AppTheme.onAccent)
                            } else {
                                Image(systemName: "link")
                                    .font(.system(size: 13, weight: .semibold))
                                Text("지금 연결하기")
                                    .font(AppTheme.Typography.body.weight(.semibold))
                            }
                        }
                        .foregroundStyle(AppTheme.onAccent)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .background(
                            RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous)
                                .fill(AppTheme.accent)
                        )
                    }
                    .disabled(drive.isLinking)
                    .padding(.top, 4)
                }
            }
        }
        .padding(16)
        .background(GlassCard(cornerRadius: AppTheme.Radius.card))
        .alert("연결 오류", isPresented: $showDriveError) {
            Button("확인", role: .cancel) {}
        } message: {
            Text(drive.linkError ?? "알 수 없는 오류")
        }
    }

    // MARK: - 아카이브 안내 카드
    private var roleInfoCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("아카이브 안내", systemImage: "info.circle")
                .font(AppTheme.Typography.caption.weight(.semibold))
                .foregroundStyle(AppTheme.textSecondary)

            Text("승인된 송도청 사용자는 올리고 볼 수 있습니다.")
                .font(AppTheme.Typography.caption)
                .foregroundStyle(AppTheme.textPrimary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GlassCard(cornerRadius: AppTheme.Radius.card))
    }

    // MARK: - 로그아웃 버튼
    private var signOutButton: some View {
        Button {
            showSignOutAlert = true
        } label: {
            // 다시 로그인하면 되는 일이라 삭제 색을 쓰지 않는다
            HStack(spacing: 8) {
                Image(systemName: "rectangle.portrait.and.arrow.right")
                    .font(.system(size: 15, weight: .semibold))
                Text("로그아웃")
                    .font(AppTheme.Typography.body.weight(.semibold))
            }
            .foregroundStyle(AppTheme.textPrimary)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(GlassCard(cornerRadius: AppTheme.Radius.button))
        }
        .buttonStyle(.press)
    }
    
    // MARK: - 계정 삭제 버튼
    private var deleteAccountButton: some View {
        Button {
            showDeleteAccountAlert = true
        } label: {
            HStack(spacing: 8) {
                if auth.isLoading { ProgressView().tint(AppTheme.textSecondary).scaleEffect(0.8) }
                Text(auth.isLoading ? "삭제 중..." : "계정 삭제")
                    .font(AppTheme.Typography.caption)
            }
            .foregroundStyle(AppTheme.destructive)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .disabled(auth.isLoading)
    }
}

#Preview {
    ProfileView(members: MemberApprovalService(), archive: ChurchArchive(client: ChurchDriveClient(token: { "" })))
        .environmentObject(AuthService())
        .environmentObject(GoogleDriveService(userID: "preview"))
}
