import SwiftUI
import UniformTypeIdentifiers

// MARK: - 문서 선택 뷰
struct DocumentPickerView: View {
    let destination: ArchiveView.UploadDestination

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var googleDrive: GoogleDriveService
    @EnvironmentObject private var auth: AuthService
    
    @State private var selectedURLs: [URL] = []
    @State private var eventName: String = ""
    @State private var showPicker = false
    @State private var showUploadConfirmation = false
    
    var body: some View {
        NavigationView {
            ZStack {
                PremiumBackground(style: .warm)
                    .ignoresSafeArea()
                
                VStack(spacing: 16) {
                    if selectedURLs.isEmpty {
                        emptyStateView
                    } else {
                        selectedFilesView
                    }
                    
                    Spacer()
                }
                .padding()
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("문서 선택")
                        .font(AppTheme.Typography.headline.weight(.bold))
                        .foregroundStyle(AppTheme.textPrimary)
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    if !selectedURLs.isEmpty {
                        Button {
                            showUploadConfirmation = true
                        } label: {
                            Text("다음")
                                .font(AppTheme.Typography.headline.weight(.semibold))
                                .foregroundStyle(AppTheme.accent)
                        }
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showPicker) {
            DocumentPicker(selectedURLs: $selectedURLs)
        }
        .sheet(isPresented: $showUploadConfirmation) {
            uploadConfirmationView
        }
        .onAppear {
            showPicker = true
        }
    }
    
    private var emptyStateView: some View {
        VStack(spacing: 20) {
            Spacer()
            
            Image(systemName: "doc.badge.plus")
                .font(.system(size: 64))
                .foregroundStyle(AppTheme.textTertiary)
            
            Text("문서를 선택하세요")
                .font(AppTheme.Typography.headline.weight(.semibold))
                .foregroundStyle(AppTheme.textSecondary)
            
            Button {
                showPicker = true
            } label: {
                Text("문서 선택")
                    .font(AppTheme.Typography.headline.weight(.semibold))
                    .foregroundStyle(AppTheme.onAccent)
                    .padding(.horizontal, 24)
                    .frame(minHeight: 44)
                    .background(AppTheme.accent)
                    .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous))
            }
            
            Spacer()
        }
    }
    
    private var selectedFilesView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(selectedURLs.count)개 파일 선택됨")
                .font(AppTheme.Typography.headline.weight(.bold))
                .foregroundStyle(AppTheme.textPrimary)
            
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(selectedURLs, id: \.self) { url in
                        fileRow(url: url)
                    }
                }
            }
            
            Button {
                showPicker = true
            } label: {
                HStack {
                    Image(systemName: "plus.circle.fill")
                    Text("파일 추가")
                }
                // 보조 버튼 — 떠 있는 면 + 기본 글자
                .font(AppTheme.Typography.body.weight(.semibold))
                .foregroundStyle(AppTheme.textPrimary)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 44)
                .background(AppTheme.elevated)
                .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous))
            }
        }
    }
    
    private func fileRow(url: URL) -> some View {
        HStack(spacing: 12) {
            Image(systemName: iconForFile(url))
                .font(.system(size: 24))
                .foregroundStyle(AppTheme.accent)
                .frame(width: 40)
            
            VStack(alignment: .leading, spacing: 2) {
                Text(url.lastPathComponent)
                    .font(AppTheme.Typography.body.weight(.medium))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                
                if let size = fileSize(url: url) {
                    Text(size)
                        .font(AppTheme.Typography.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            
            Spacer()
            
            Button {
                selectedURLs.removeAll { $0 == url }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(AppTheme.textTertiary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
        }
        .padding(.vertical, 4)
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .background(GlassCard(cornerRadius: AppTheme.Radius.card))
    }
    
    private var uploadConfirmationView: some View {
        NavigationView {
            ZStack {
                PremiumBackground(style: .warm)
                
                ScrollView {
                    VStack(spacing: 20) {
                        eventNameInputCard
                        uploadPathPreview
                        uploadButton
                        
                        Spacer(minLength: 30)
                    }
                    .padding()
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("업로드 확인")
                        .font(AppTheme.Typography.headline.weight(.bold))
                        .foregroundStyle(AppTheme.textPrimary)
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        showUploadConfirmation = false
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
    
    private var eventNameInputCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "pencil")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                Text("행사 이름")
                    .font(AppTheme.Typography.body.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
            }
            
            Text("업로드할 폴더의 행사 이름을 입력하세요")
                .font(AppTheme.Typography.caption)
                .foregroundStyle(AppTheme.textSecondary)
            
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
        }
        .padding(16)
        .background(GlassCard(cornerRadius: AppTheme.Radius.card))
    }
    
    private var uploadPathPreview: some View {
        let folderPath = ChurchArchive.folderPreview(eventName: eventName, year: Calendar(identifier: .gregorian).component(.year, from: Date()))
        
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "folder.badge.gearshape")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                Text("업로드 경로 미리보기")
                    .font(AppTheme.Typography.body.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
            }
            
            VStack(alignment: .leading, spacing: 4) {
                Text("폴더")
                    .font(AppTheme.Typography.badge.weight(.semibold))
                    .foregroundStyle(AppTheme.textTertiary)
                Text(folderPath)
                    .font(AppTheme.Typography.caption.monospaced())
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(2)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.elevated)
            .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.thumbnail, style: .continuous))
            Text(ChurchArchive.sharingNotice)
                .font(AppTheme.Typography.caption)
                .foregroundStyle(AppTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .background(GlassCard(cornerRadius: AppTheme.Radius.card))
    }
    
    private var uploadButton: some View {
        Button {
            Task {
                await startUpload()
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "arrow.up.to.line")
                    .font(.system(size: 15, weight: .semibold))
                Text("\(selectedURLs.count)개 파일 업로드 시작")
                    .font(AppTheme.Typography.headline.weight(.semibold))
            }
            // 비활성일 땐 흐린 골드 대신 떠 있는 면 + 약한 글자
            .foregroundStyle(eventName.isEmpty ? AppTheme.textTertiary : AppTheme.onAccent)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(eventName.isEmpty ? AppTheme.elevated : AppTheme.accent)
            .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.button, style: .continuous))
        }
        .disabled(eventName.isEmpty)
    }
    
    private func iconForFile(_ url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "pdf": return "doc.fill"
        case "doc", "docx": return "doc.text.fill"
        case "xls", "xlsx": return "tablecells.fill"
        case "ppt", "pptx": return "play.rectangle.fill"
        case "txt": return "text.alignleft"
        default: return "doc.fill"
        }
    }
    
    private func fileSize(url: URL) -> String? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? Int64 else {
            return nil
        }
        
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: size)
    }
    
    private func startUpload() async {
        guard !selectedURLs.isEmpty else { return }

        showUploadConfirmation = false
        let urlsToUpload = selectedURLs

        switch destination {
        case .church(let archive):
            // ── 송도청 드라이브 업로드 (서버 경유, 원본) ───────────
            selectedURLs.removeAll()
            dismiss()
            await archive.upload(documents: urlsToUpload, eventName: eventName)

        case .aws:
            // AWS 문서 업로드는 추후 지원 예정 — 현재는 Google Drive로 fallback
            // (AWSService에 enqueueAndUploadFiles(urls:) 추가 후 전환)
            print("[DocumentPicker→AWS] 문서 AWS 업로드 미지원 — GDrive fallback")
            fallthrough

        case .googleDrive:
            let department = auth.currentUser?.department ?? "미분류"
            print("[DocumentPicker→GDrive] dept=\(department), event=\(eventName), files=\(urlsToUpload.count)")
            Task {
                do {
                    try await googleDrive.uploadFiles(
                        urlsToUpload,
                        department: department,
                        eventName: eventName
                    ) { completed, total in
                        print("[DocumentPicker→GDrive] \(completed)/\(total)")
                    }
                } catch {
                    print("[DocumentPicker→GDrive] Upload failed: \(error)")
                }
            }
            selectedURLs.removeAll()
            dismiss()
        }
    }
}

// MARK: - UIDocumentPickerViewController Wrapper
struct DocumentPicker: UIViewControllerRepresentable {
    @Binding var selectedURLs: [URL]
    
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [
                .pdf,
                .text,
                UTType(filenameExtension: "doc")!,
                UTType(filenameExtension: "docx")!,
                UTType(filenameExtension: "xls")!,
                UTType(filenameExtension: "xlsx")!,
                UTType(filenameExtension: "ppt")!,
                UTType(filenameExtension: "pptx")!
            ],
            asCopy: true
        )
        picker.allowsMultipleSelection = true
        picker.delegate = context.coordinator
        return picker
    }
    
    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}
    
    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: DocumentPicker
        
        init(_ parent: DocumentPicker) {
            self.parent = parent
        }
        
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            parent.selectedURLs.append(contentsOf: urls)
        }
    }
}
