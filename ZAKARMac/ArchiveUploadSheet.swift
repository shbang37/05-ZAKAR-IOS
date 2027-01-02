import SwiftUI
import Photos
import AppKit
import CoreTransferable

// ============================================================
// ArchiveUploadSheet — 올릴 사진·파일의 행사 이름과 연도를 정한다.
// 모든 사진 · 앨범 · 사이드바 드롭 · 아카이브 화면이 이 시트 하나로 모인다.
// ============================================================

struct ArchiveUploadRequest: Identifiable {
    let id = UUID()
    var assets: [PHAsset] = []
    /// Finder에서 고르거나 끌어온 파일과 폴더
    var urls: [URL] = []
    var suggestedName = ""
}

/// Finder 파일과 앱 안에서 끄는 사진(id 문자열)을 한 곳에서 함께 받는다.
nonisolated enum ArchiveDrop: Transferable, Sendable {
    case file(URL)
    case assetIDs(String)

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(importing: { (url: URL) in ArchiveDrop.file(url) })
        ProxyRepresentation(importing: { (text: String) in ArchiveDrop.assetIDs(text) })
    }
}

extension ArchiveUploadRequest {
    init?(drops: [ArchiveDrop]) {
        var ids: [String] = []
        for drop in drops {
            switch drop {
            case .file(let url): if url.isFileURL { urls.append(url) }
            case .assetIDs(let text): ids += text.split(separator: "\n").map(String.init)
            }
        }
        if !ids.isEmpty {
            var found: [PHAsset] = []
            PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { asset, _, _ in found.append(asset) }
            assets = found
        }
        if assets.isEmpty && urls.isEmpty { return nil }
    }

    @MainActor
    static func chooseFromFinder() -> ArchiveUploadRequest? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "선택"
        panel.message = "올릴 사진·영상·문서나 폴더를 고르세요."
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return nil }
        return ArchiveUploadRequest(urls: panel.urls)
    }
}

/// 폴더를 풀어 실제로 올릴 파일만 모은 결과
nonisolated struct ArchiveFileList: Sendable {
    var files: [URL] = []
    var skipped = 0
    var year: Int?

    /// 서버가 받는 형식 (Backend/functions/src/api.js의 TYPES와 같은 범위)
    private static func isSupported(_ url: URL) -> Bool {
        let type = ChurchArchive.contentType(of: url)
        if type.hasPrefix("image/") { return !type.hasPrefix("image/svg") }
        if type.hasPrefix("video/") { return true }
        return ["text/plain", "application/pdf", "application/msword", "application/zip", "application/x-hwp"].contains(type)
            || ["application/vnd.hancom.", "application/vnd.ms-", "application/vnd.openxmlformats-officedocument."]
                .contains { type.hasPrefix($0) }
    }

    @concurrent static func collect(_ urls: [URL]) async -> ArchiveFileList {
        var list = ArchiveFileList()
        var seen = Set<URL>()
        for url in urls {
            // 고르거나 끌어온 항목의 접근 권한은 앱을 끌 때까지 유지한다 (업로드가 나중에 읽는다).
            _ = url.startAccessingSecurityScopedResource()
            for file in expand(url) where seen.insert(file.standardizedFileURL).inserted {
                let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                if size > 0, isSupported(file) { list.files.append(file) } else { list.skipped += 1 }
            }
        }
        list.files.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }

        // 가장 먼저 찍은 사진의 연도. 시계가 초기화된 카메라의 날짜는 믿지 않는다.
        for file in list.files {
            guard let date = await ChurchArchive.takenDate(of: file) else { continue }
            let year = Calendar(identifier: .gregorian).component(.year, from: date)
            if year > 2000 { list.year = min(list.year ?? year, year) }
        }
        return list
    }

    private static func expand(_ url: URL) -> [URL] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isRegularFileKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return [url] }
        guard values.isDirectory == true, values.isPackage != true else { return [url] }
        let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys),
                                                    options: [.skipsHiddenFiles, .skipsPackageDescendants])
        return (walker?.allObjects as? [URL] ?? []).filter {
            let values = try? $0.resourceValues(forKeys: keys)
            return values?.isRegularFile == true || values?.isPackage == true
        }
    }
}

struct ArchiveUploadSheet: View {
    let request: ArchiveUploadRequest

    @EnvironmentObject private var archive: ChurchArchive
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var year = Calendar(identifier: .gregorian).component(.year, from: Date())
    @State private var list: ArchiveFileList?
    @FocusState private var nameFocused: Bool

    private let thisYear = Calendar(identifier: .gregorian).component(.year, from: Date())
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var count: Int { request.assets.count + (list?.files.count ?? 0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("송도청 드라이브에 올리기")
                .font(.title3.weight(.semibold))
                .foregroundStyle(AppTheme.textPrimary)

            summary

            HStack(spacing: 10) {
                TextField("행사 이름 (예: 여름 수련회)", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .focused($nameFocused)
                    .onSubmit(start)
                Picker("연도", selection: $year) {
                    ForEach((2000...thisYear + 1).reversed(), id: \.self) { Text(verbatim: "\($0)년").tag($0) }
                }
                .labelsHidden()
                .frame(width: 100)
            }

            if !archive.events.isEmpty {
                Menu("있는 행사에 더하기") {
                    ForEach(archive.events) { event in
                        Button("\(String(event.year)) · \(event.name)") { name = event.name; year = event.year }
                    }
                }
                .fixedSize()
            }

            Text(ChurchArchive.folderPreview(eventName: trimmedName, year: year, events: archive.events))
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)

            Text(ChurchArchive.sharingNotice)
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("취소") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("원본 \(count)개 올리기", action: start)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canStart)
            }
        }
        .padding(24)
        .frame(width: 440)
        .background(AppTheme.elevated)
        .onAppear {
            name = request.suggestedName
            if !request.assets.isEmpty { year = max(2000, ChurchArchive.eventYear(for: request.assets)) }
            nameFocused = true
        }
        .task {
            if !archive.hasLoadedEvents { await archive.loadEvents() }
        }
        .task {
            let found = await ArchiveFileList.collect(request.urls)
            if request.assets.isEmpty, let foundYear = found.year, foundYear <= thisYear + 1 { year = foundYear }
            list = found
        }
    }

    private var canStart: Bool {
        list != nil && count > 0 && !trimmedName.isEmpty && trimmedName.count <= ChurchArchive.maxEventName
    }

    @ViewBuilder
    private var summary: some View {
        if let list {
            VStack(alignment: .leading, spacing: 4) {
                Text(count == 0 ? "올릴 수 있는 파일이 없습니다." : "\(count)개를 원본 화질로 올립니다.")
                    .foregroundStyle(count == 0 ? AppTheme.destructive : AppTheme.textPrimary)
                if list.skipped > 0 {
                    Text("사진·영상·문서가 아니거나 빈 파일 \(list.skipped)개는 뺐습니다.")
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .font(.callout)
        } else {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("파일을 확인하는 중…").font(.callout).foregroundStyle(AppTheme.textSecondary)
            }
        }
    }

    private func start() {
        guard canStart, let files = list?.files else { return }
        let (archive, assets, name, year) = (archive, request.assets, trimmedName, year)
        // 먼저 시작한 쪽이 목록 전체를 올리므로 둘 다 바로 넣는다.
        if !assets.isEmpty { Task { await archive.upload(assets: assets, eventName: name, year: year) } }
        if !files.isEmpty { Task { await archive.upload(documents: files, eventName: name, year: year) } }
        appState.selection = .archive
        dismiss()
    }
}
