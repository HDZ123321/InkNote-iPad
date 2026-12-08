import SwiftUI
import UniformTypeIdentifiers

struct ShareableFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct ActivityShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct ContentView: View {
    @EnvironmentObject private var store: NoteStore
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var isImportingBackup = false
    @State private var backupShareFile: ShareableFile?
    @State private var alertMessage: String?

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(
                onExportBackup: exportBackup,
                onImportBackup: { isImportingBackup = true }
            )
        } content: {
            NoteListView()
        } detail: {
            if let noteId = store.selectedNoteId, store.note(for: noteId) != nil {
                HybridNoteEditorView(noteId: noteId)
            } else {
                ContentUnavailableView {
                    Label("选择或新建一篇笔记", systemImage: "square.and.pencil")
                } description: {
                    Text("支持 Apple Pencil 原生手写与键盘混排，所有数据纯本地离线保存。")
                } actions: {
                    Button {
                        store.createNote()
                    } label: {
                        Label("新建笔记", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .sheet(item: $backupShareFile) { file in
            ActivityShareSheet(url: file.url)
        }
        .fileImporter(
            isPresented: $isImportingBackup,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            handleImportResult(result)
        }
        .alert("提示", isPresented: Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "")
        }
    }

    private func exportBackup() {
        do {
            let url = try store.exportBackupJSON()
            backupShareFile = ShareableFile(url: url)
        } catch {
            alertMessage = "导出备份失败：\(error.localizedDescription)"
        }
    }

    private func handleImportResult(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                let count = try store.importBackupJSON(from: url)
                alertMessage = "备份导入成功，共合并 \(count) 篇笔记。"
            } catch {
                alertMessage = "导入失败，请确认文件为有效的 InkNote JSON 备份：\(error.localizedDescription)"
            }
        case .failure(let error):
            alertMessage = "选择文件失败：\(error.localizedDescription)"
        }
    }
}
