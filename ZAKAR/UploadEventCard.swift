import SwiftUI

/// 올리기 전 화면의 행사 이름·연도·저장 위치. 앨범·사진·영상·문서 화면이 함께 쓴다.
struct UploadEventCard: View {
    let destination: ArchiveView.UploadDestination
    @Binding var eventName: String
    /// 사용자가 고른 연도. 고르지 않았으면 suggestedYear를 쓴다.
    @Binding var pickedYear: Int?
    let suggestedYear: Int
    var fileExample: String?

    private var year: Int { pickedYear ?? suggestedYear }
    private var events: [ChurchEvent] {
        if case .church(let archive) = destination { archive.events } else { [] }
    }
    private var years: [Int] {
        let last = Calendar(identifier: .gregorian).component(.year, from: Date()) + 1
        return Set(2000...last).union([year]).sorted(by: >)
    }

    var body: some View {
        VStack(spacing: 20) {
            card(icon: "pencil", title: "행사 이름") {
                if case .church(let archive) = destination {
                    ExistingEventMenu(archive: archive) { event in
                        eventName = event.name
                        pickedYear = event.year
                    }
                }

                TextField("예: 주일예배, 수련회, 크리스마스", text: $eventName)
                    .onChange(of: eventName) { _, name in
                        if name.count > ChurchArchive.maxEventName { eventName = String(name.prefix(ChurchArchive.maxEventName)) }
                    }
                    .font(AppTheme.Typography.body)
                    .foregroundStyle(AppTheme.textPrimary)
                    .tint(AppTheme.accent)
                    .padding(12)
                    .frame(minHeight: 44)
                    .background(AppTheme.elevated)
                    .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous)
                            .stroke(AppTheme.hairline, lineWidth: 1)
                    )

                HStack {
                    Text("연도")
                        .font(AppTheme.Typography.body)
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    Picker("연도", selection: Binding(get: { year }, set: { pickedYear = $0 })) {
                        ForEach(years, id: \.self) { Text(verbatim: "\($0)년").tag($0) }
                    }
                    .labelsHidden()
                    .tint(AppTheme.accent)
                }
                .frame(minHeight: 44)
            }

            card(icon: "folder.badge.gearshape", title: "업로드 경로 미리보기") {
                VStack(alignment: .leading, spacing: 8) {
                    pathRow(label: "폴더", value: ChurchArchive.folderPreview(eventName: eventName, year: year, events: events))
                    if let fileExample { pathRow(label: "파일 예시", value: fileExample) }
                }
                Text(ChurchArchive.sharingNotice)
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(AppTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func card(icon: String, title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                Text(title)
                    .font(AppTheme.Typography.body.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GlassCard(cornerRadius: AppTheme.Radius.card))
    }

    private func pathRow(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(AppTheme.Typography.badge.weight(.semibold))
                .foregroundStyle(AppTheme.textTertiary)
            Text(value)
                .font(AppTheme.Typography.caption.monospaced())
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(2)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.elevated)
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.thumbnail, style: .continuous))
    }
}

/// 이미 있는 행사 고르기. 이름을 조금 다르게 써서 폴더가 나뉘는 일을 막는다.
private struct ExistingEventMenu: View {
    @ObservedObject var archive: ChurchArchive
    let onPick: (ChurchEvent) -> Void

    var body: some View {
        Group {
            if archive.events.isEmpty {
                Text(archive.isLoadingEvents ? "있는 행사를 불러오는 중…" : "행사 이름을 입력하세요")
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            } else {
                Text("있는 행사에 더하려면 고르고, 새 행사면 이름을 입력하세요")
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Menu {
                    ForEach(archive.events) { event in
                        Button("\(String(event.year)) · \(event.name)") { onPick(event) }
                    }
                } label: {
                    HStack {
                        Text("있는 행사에 더하기")
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 13, weight: .semibold))
                    }
                    .font(AppTheme.Typography.body.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(AppTheme.elevated)
                    .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous))
                }
            }
        }
        .task { if !archive.hasLoadedEvents { await archive.loadEvents() } }
    }
}

/// 행사 이름이 있어야 켜지는 올리기 버튼. 잠겨 있으면 무엇을 해야 하는지 버튼이 말한다.
struct UploadStartButton: View {
    let title: String
    @Binding var eventName: String
    let action: () async -> Void

    /// 서버가 빈 이름으로 보는 것 — 빈칸뿐이거나 점뿐인 이름
    private var name: String {
        let trimmed = eventName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.allSatisfy { $0 == "." } ? "" : trimmed
    }

    var body: some View {
        Button {
            eventName = name
            Task { await action() }
        } label: {
            HStack(spacing: 8) {
                if !name.isEmpty {
                    Image(systemName: "arrow.up.to.line").font(.system(size: 15, weight: .semibold))
                }
                Text(name.isEmpty ? "행사 이름을 입력하세요" : title)
                    .font(AppTheme.Typography.headline.weight(.semibold))
            }
            // 잠겼을 땐 흐린 골드 대신 떠 있는 면 + 보조 글자
            .foregroundStyle(name.isEmpty ? AppTheme.textSecondary : AppTheme.onAccent)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(name.isEmpty ? AppTheme.elevated : AppTheme.accent,
                        in: RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous))
        }
        .buttonStyle(.press)
        .disabled(name.isEmpty)
    }
}
