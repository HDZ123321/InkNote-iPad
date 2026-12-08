import SwiftUI
import UniformTypeIdentifiers

struct MindMapPopoverView: View {
    let onCreateOnCanvas: () -> Void
    let onImportMarkdownText: (String) -> Void
    let onClose: () -> Void

    @State private var isShowingMarkdownSheet = false
    @State private var markdownInput: String = """
    # 核心主题
    - 分支一
      - 关键点 1
      - 关键点 2
    - 分支二
      - 案例说明
    - 分支三
    """
    @State private var isPickingFile = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("思维导图")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            Button {
                onCreateOnCanvas()
                onClose()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "plus")
                        .font(.body.weight(.semibold))
                        .frame(width: 22)
                    Text("在画布上新建")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                }
                .foregroundStyle(.primary)
            }
            .buttonStyle(.plain)

            Divider()

            Button {
                isShowingMarkdownSheet = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "folder")
                        .font(.body)
                        .frame(width: 22)
                    Text("导入 Markdown 或文本...")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                }
                .foregroundStyle(.primary)
            }
            .buttonStyle(.plain)
        }
        .padding(18)
        .frame(width: 230)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: .black.opacity(0.14), radius: 16, y: 8)
        .sheet(isPresented: $isShowingMarkdownSheet) {
            NavigationStack {
                VStack(alignment: .leading, spacing: 12) {
                    Text("粘贴 Markdown 标题（# / ##）或缩进列表（-），将自动解析为画布思维导图：")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    TextEditor(text: $markdownInput)
                        .font(.system(.body, design: .monospaced))
                        .padding(8)
                        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))

                    HStack {
                        Button {
                            isPickingFile = true
                        } label: {
                            Label("从「文件」选择 .md / .txt", systemImage: "doc")
                        }
                        Spacer()
                    }
                }
                .padding()
                .navigationTitle("导入为思维导图")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { isShowingMarkdownSheet = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("生成导图") {
                            onImportMarkdownText(markdownInput)
                            isShowingMarkdownSheet = false
                            onClose()
                        }
                        .bold()
                    }
                }
            }
            .fileImporter(
                isPresented: $isPickingFile,
                allowedContentTypes: [.plainText, .utf8PlainText],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first {
                    let accessing = url.startAccessingSecurityScopedResource()
                    defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                    if let content = try? String(contentsOf: url, encoding: .utf8) {
                        markdownInput = content
                    }
                }
            }
        }
    }
}
