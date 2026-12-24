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
    @State private var importErrorText: String? = nil

    private var allowedMarkdownTypes: [UTType] {
        var types: [UTType] = [.plainText, .utf8PlainText]
        if let md = UTType(filenameExtension: "md"), !types.contains(md) { types.append(md) }
        if let markdown = UTType(filenameExtension: "markdown"), !types.contains(markdown) { types.append(markdown) }
        return types
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("思维导图")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.caption2.bold())
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.07), in: Circle())
                }
                .buttonStyle(.plain)
            }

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
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Divider()

            Button {
                importErrorText = nil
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
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(18)
        .frame(width: 236)
        .liquidGlassCard(cornerRadius: 26)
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

                    if let importErrorText {
                        Text(importErrorText)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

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
                            let clean = markdownInput.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !clean.isEmpty else { return }
                            onImportMarkdownText(clean)
                            isShowingMarkdownSheet = false
                            onClose()
                        }
                        .bold()
                        .disabled(markdownInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .fileImporter(
                isPresented: $isPickingFile,
                allowedContentTypes: allowedMarkdownTypes,
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    let accessing = url.startAccessingSecurityScopedResource()
                    defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                    if let content = Self.decodeText(from: url) {
                        markdownInput = content
                        importErrorText = nil
                    } else {
                        importErrorText = "无法识别所选文件的文本编码，请确认是 UTF-8/GBK 文本文件。"
                    }
                case .failure(let err):
                    importErrorText = "读取文件失败：\(err.localizedDescription)"
                }
            }
        }
    }

    private static func decodeText(from url: URL) -> String? {
        if let utf8 = try? String(contentsOf: url, encoding: .utf8) { return utf8 }
        if let utf16 = try? String(contentsOf: url, encoding: .utf16) { return utf16 }
        let gbk = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        if let decoded = try? String(contentsOf: url, encoding: gbk) { return decoded }
        var used: String.Encoding = .utf8
        return try? String(contentsOf: url, usedEncoding: &used)
    }
}
