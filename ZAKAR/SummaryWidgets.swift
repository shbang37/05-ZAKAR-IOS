import SwiftUI

// MARK: - 홈 요약 카드
struct HomeSummaryCard: View {
    /// nil = 아직 세는 중이거나 셀 수 없음
    var groupsCount: Int?
    var lastCleanupDate: Date?
    var estimatedSavedMB: Double?

    var body: some View {
        // 한 장의 카드에 숫자 세 칸 — 정리할 그룹만 골드로 강조
        HStack(spacing: 0) {
            summaryItem(
                title: "정리할 그룹",
                value: groupsCount.map { "\($0)" } ?? "—",
                isHighlighted: (groupsCount ?? 0) > 0
            )

            summaryDivider

            summaryItem(title: "최근 정리", value: lastCleanupText)

            summaryDivider

            summaryItem(title: "절감(추정)", value: savedText)
        }
        .fixedSize(horizontal: false, vertical: true)  // 구분선이 글자 높이만큼만
        .padding(.vertical, 16)
        .background(GlassCard(cornerRadius: AppTheme.Radius.card))
    }

    private var summaryDivider: some View {
        Rectangle()
            .fill(AppTheme.hairline)
            .frame(width: 1)
    }

    private var lastCleanupText: String {
        guard let date = lastCleanupDate else { return "없음" }
        let daysAgo = Calendar.current.dateComponents([.day], from: date, to: Date()).day ?? 0
        if daysAgo == 0 { return "오늘" }
        if daysAgo <= 7 { return "\(daysAgo)일 전" }
        let f = DateFormatter()
        f.dateFormat = "MM/dd"
        return f.string(from: date)
    }

    private var savedText: String {
        guard let mb = estimatedSavedMB, mb > 0 else { return "—" }
        return mb >= 1024
            ? String(format: "%.1fGB", mb / 1024)
            : String(format: "%.0fMB", mb)
    }

    private func summaryItem(title: String, value: String, isHighlighted: Bool = false) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(AppTheme.Typography.title)
                .foregroundStyle(isHighlighted ? AppTheme.accent : AppTheme.textPrimary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            Text(title)
                .font(AppTheme.Typography.caption)
                .foregroundStyle(AppTheme.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    ZStack {
        AppTheme.background.ignoresSafeArea()
        HomeSummaryCard(groupsCount: 12, lastCleanupDate: .now, estimatedSavedMB: 320)
            .padding()
    }
}
