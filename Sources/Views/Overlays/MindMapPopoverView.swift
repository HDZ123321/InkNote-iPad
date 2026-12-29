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

                    ZStack(alignment: .topLeading) {
                        TextEditor(text: $markdownInput)
                            .font(.system(.body, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .padding(8)
                        if markdownInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text("# 核心主题\n- 分支一\n  - 关键点")
                                .font(.system(.body, design: .monospaced))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 16)
                                .allowsHitTesting(false)
                        }
                    }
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
                    Task {
                        let decodedResult: (text: String?, error: String?) = await Task.detached(priority: .userInitiated) {
                            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                            let resourceSize = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
                            let fallbackSize = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue
                            if let fileSize = resourceSize ?? fallbackSize, fileSize > 2 * 1024 * 1024 {
                                return (nil, "所选文本文件超过 2MB，请精简后再导入为思维导图。")
                            }
                            if let content = Self.decodeText(from: url) {
                                return (content, nil)
                            }
                            return (nil, "无法识别所选文件的文本编码，请确认是 UTF-8/GBK 文本文件。")
                        }.value
                        await MainActor.run {
                            if let text = decodedResult.text {
                                markdownInput = text
                                importErrorText = nil
                            } else {
                                importErrorText = decodedResult.error
                            }
                        }
                    }
                case .failure(let err):
                    importErrorText = "读取文件失败：\(err.localizedDescription)"
                }
            }
        }
    }

    nonisolated private static func decodeText(from url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        // Check UTF-16 BOM explicitly before trying UTF-8 / GB18030 so raw GBK text is never mis-decoded as UTF-16
        if data.count >= 2 {
            let b0 = data[data.startIndex]
            let b1 = data[data.index(after: data.startIndex)]
            if (b0 == 0xFF && b1 == 0xFE) || (b0 == 0xFE && b1 == 0xFF) {
                if let utf16 = String(data: data, encoding: .utf16) { return utf16 }
            }
        }
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        let gbk = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        if let decoded = String(data: data, encoding: gbk) { return decoded }
        if let utf16 = String(data: data, encoding: .utf16) { return utf16 }
        return nil
    }
}
