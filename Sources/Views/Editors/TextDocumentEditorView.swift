import SwiftUI

struct TextDocumentEditorView: View {
    @EnvironmentObject private var store: DraftStore
    let draftId: UUID
    let onBack: () -> Void

    @State private var title: String = ""
    @State private var markdown: String = ""
    @State private var showOutline = true
    @State private var isPreviewMode = false
    @State private var showFindReplace = false
    @State private var findQuery = ""
    @State private var replaceText = ""
    @State private var showAI = false
    @State private var hasActivatedAI = false
    @State private var showAISettings = false
    @State private var isLoadingDocument = false
    @State private var shareFile: ShareableFile?
    @State private var alertMessage: String?

    private var draft: Draft {
        store.draft(for: draftId) ?? Draft(id: draftId, kind: .document)
    }

    private struct HeadingItem: Identifiable {
        let id = UUID()
        let level: Int
        let text: String
    }

    private var headings: [HeadingItem] {
        markdown
            .components(separatedBy: .newlines)
            .compactMap { line -> HeadingItem? in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("#") else { return nil }
                let level = trimmed.prefix(while: { $0 == "#" }).count
                let text = trimmed.dropFirst(level).trimmingCharacters(in: .whitespaces)
                return text.isEmpty ? nil : HeadingItem(level: min(level, 4), text: text)
            }
    }

    private var characterCount: Int {
        markdown.replacingOccurrences(of: "\n", with: "").count
    }

    private var readingMinutes: Int {
        max(1, Int(ceil(Double(characterCount) / 350.0)))
    }

    var body: some View {
        HStack(spacing: 0) {
            if showOutline {
                outlineSidebar
                    .frame(width: 240)
                    .background(Color(uiColor: .secondarySystemBackground))
                Divider()
            }

            GeometryReader { geo in
                ZStack {
                    VStack(spacing: 0) {
                        topBar
                        Divider()

                        if showFindReplace {
                            findReplaceBar
                            Divider()
                        }

                        if !isPreviewMode {
                            formattingBar
                            Divider()
                        }

                        if isPreviewMode {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 14) {
                                    Text(title.isEmpty ? "未命名文稿" : title)
                                        .font(.largeTitle.bold())
                                        .tracking(-0.6)
                                        .padding(.bottom, 6)

                                    ForEach(Array(markdown.components(separatedBy: "\n\n").enumerated()), id: \.offset) { _, block in
                                        renderMarkdownBlock(block)
                                    }
                                }
                                .frame(maxWidth: 780, alignment: .leading)
                                .padding(36)
                                .frame(maxWidth: .infinity)
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 0) {
                                TextField("输入文稿标题...", text: $title)
                                    .font(.system(size: 30, weight: .bold))
                                    .textFieldStyle(.plain)
                                    .padding(.horizontal, 40)
                                    .padding(.top, 26)
                                    .padding(.bottom, 10)
                                    .onChange(of: title) { _, _ in persistChanges() }

                                TextEditor(text: $markdown)
                                    .font(.system(size: 17))
                                    .lineSpacing(7)
                                    .padding(.horizontal, 36)
                                    .onChange(of: markdown) { _, _ in persistChanges() }
                            }
                            .frame(maxWidth: 840)
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .background(Color(uiColor: .systemBackground))

                    if hasActivatedAI || showAI {
                        VStack {
                            HStack {
                                Spacer()
                                AIAssistantPopoverView(
                                    settings: store.settings,
                                    aiMode: Binding(
                                        get: { store.settings.preferredAIMode },
                                        set: { store.settings.preferredAIMode = $0 }
                                    ),
                                    doubaoCustomPrompt: Binding(
                                        get: { store.settings.doubaoCustomPrompt },
                                        set: { store.settings.doubaoCustomPrompt = $0 }
                                    ),
                                    doubaoUseDesktopUA: Binding(
                                        get: { store.settings.doubaoUseDesktopUA },
                                        set: { store.settings.doubaoUseDesktopUA = $0 }
                                    ),
                                    containerSize: geo.size,
                                    doubaoController: .shared,
                                    canvasContextProvider: { "文稿标题：\(title)\n\n\(markdown)" },
                                    onInsertTextToCanvas: { reply in
                                        markdown += "\n\n" + reply
                                        persistChanges()
                                    },
                                    onInsertMindMapToCanvas: { md in
                                        markdown += "\n\n## AI 思维导图大纲\n" + md
                                        persistChanges()
                                    },
                                    onInsertFormulaToCanvas: { formula in
                                        markdown += "\n\n$$\n\(formula)\n$$\n"
                                        persistChanges()
                                    },
                                    onOpenAISettings: {
                                        showAISettings = true
                                    },
                                    onSettingsChanged: {
                                        store.saveSettings()
                                    },
                                    onClose: { withAnimation(.snappy) { showAI = false } }
                                )
                                .padding(.trailing, 14)
                                .padding(.top, 14)
                            }
                            Spacer()
                        }
                        .opacity(showAI ? 1 : 0)
                        .scaleEffect(showAI ? 1.0 : 0.96, anchor: .topTrailing)
                        .allowsHitTesting(showAI)
                        .animation(InkMotion.popover, value: showAI)
                    }
                }
            }
            .onChange(of: showAI) { _, visible in
                if visible && !hasActivatedAI {
                    hasActivatedAI = true
                }
            }
        }
        .onAppear {
            isLoadingDocument = true
            title = draft.title
            markdown = draft.documentMarkdown
            DispatchQueue.main.async {
                isLoadingDocument = false
            }
        }
        .onDisappear {
            store.regenerateThumbnail(for: draft, drawing: store.loadDrawing(for: draftId))
        }
        .sheet(isPresented: $showAISettings) {
            SettingsModalView(initialSection: .ai)
                .environmentObject(store)
                .presentationBackground(.clear)
                .presentationCornerRadius(34)
        }
        .sheet(item: $shareFile) { file in
            ActivityShareSheet(url: file.url)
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

    // MARK: - Subviews

    private var outlineSidebar: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("自动大纲", systemImage: "list.bullet.indent")
                    .font(.headline)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)

            if headings.isEmpty {
                Text("使用 # / ## 创建标题后，这里会自动生成文稿目录大纲。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(headings) { h in
                            Text(h.text)
                                .font(h.level == 1 ? .subheadline.bold() : .caption)
                                .foregroundStyle(h.level == 1 ? .primary : .secondary)
                                .padding(.leading, CGFloat((h.level - 1) * 14))
                                .lineLimit(2)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }

            Spacer()

            VStack(alignment: .leading, spacing: 4) {
                Divider()
                Text("字数统计：\(characterCount) 字")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text("预计阅读：约 \(readingMinutes) 分钟")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(16)
        }
    }

    private var topBar: some View {
        LiquidGlassContainer(spacing: 10) {
            HStack(spacing: 12) {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 38, height: 38)
                        .liquidGlassCircle(interactive: true)
                }
                .buttonStyle(.plain)

                Button {
                    withAnimation(.snappy) { showOutline.toggle() }
                } label: {
                    Image(systemName: "sidebar.left")
                        .foregroundStyle(showOutline ? Color.accentColor : .primary)
                        .frame(width: 38, height: 38)
                        .liquidGlassCircle(interactive: true, tint: showOutline ? .accentColor : nil)
                }
                .buttonStyle(.plain)

                Spacer()

                HStack(spacing: 4) {
                    Button {
                        withAnimation(.snappy) { isPreviewMode = false }
                    } label: {
                        Text("编辑")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(!isPreviewMode ? Color.accentColor : .primary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 7)
                            .contentShape(Capsule())
                            .background(!isPreviewMode ? Color.primary.opacity(0.10) : .clear, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        withAnimation(.snappy) { isPreviewMode = true }
                    } label: {
                        Text("阅读预览")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(isPreviewMode ? Color.accentColor : .primary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 7)
                            .contentShape(Capsule())
                            .background(isPreviewMode ? Color.primary.opacity(0.10) : .clear, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(3)
                .liquidGlassPill(interactive: false)

                Spacer()

                HStack(spacing: 8) {
                    Button {
                        withAnimation(.snappy) { showFindReplace.toggle() }
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(showFindReplace ? Color.accentColor : .primary)
                            .frame(width: 38, height: 38)
                            .liquidGlassCircle(interactive: true)
                    }
                    .buttonStyle(.plain)

                    Button {
                        withAnimation(.snappy) { showAI.toggle() }
                    } label: {
                        Image(systemName: "sparkle")
                            .foregroundStyle(showAI ? Color.accentColor : .primary)
                            .frame(width: 38, height: 38)
                            .liquidGlassCircle(interactive: true, tint: showAI ? .accentColor : nil)
                    }
                    .buttonStyle(.plain)

                    Menu {
                        Button { exportPDF() } label: {
                            Label("导出 PDF", systemImage: "doc.richtext")
                        }
                        Button { exportMD() } label: {
                            Label("导出 Markdown (.md)", systemImage: "doc.plaintext")
                        }
                    } label: {
                        Label("导出", systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 14)
                            .frame(height: 38)
                            .liquidGlassPill(interactive: true)
                    }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    private var formattingBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                formatButton("H1 标题") { appendSnippet("\n# ") }
                formatButton("H2 小节") { appendSnippet("\n## ") }
                formatButton("待办清单") { appendSnippet("\n- [ ] ") }
                formatButton("无序列表") { appendSnippet("\n- ") }
                formatButton("引用块") { appendSnippet("\n> ") }
                formatButton("代码块") { appendSnippet("\n```\n\n```\n") }
                formatButton("表格") { appendSnippet("\n| 列 1 | 列 2 | 列 3 |\n| --- | --- | --- |\n| 内容 | 内容 | 内容 |\n") }
                formatButton("分割线") { appendSnippet("\n---\n") }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
        .background(Color(uiColor: .secondarySystemBackground).opacity(0.6))
    }

    private func formatButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 13)
                .padding(.vertical, 7)
                .contentShape(Capsule())
                .liquidGlassPill(interactive: false)
        }
        .buttonStyle(.tactile(0.95))
    }

    private var findReplaceBar: some View {
        HStack(spacing: 10) {
            TextField("查找内容...", text: $findQuery)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 220)

            TextField("替换为...", text: $replaceText)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 220)

            Button("全部替换") {
                guard !findQuery.isEmpty else { return }
                let occurrences = markdown.components(separatedBy: findQuery).count - 1
                markdown = markdown.replacingOccurrences(of: findQuery, with: replaceText)
                persistChanges()
                alertMessage = "已完成替换，共替换 \(max(0, occurrences)) 处。"
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Spacer()

            Button("关闭") { showFindReplace = false }
                .font(.caption)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .background(Color(uiColor: .secondarySystemBackground))
    }

    @ViewBuilder
    private func renderMarkdownBlock(_ block: String) -> some View {
        let trimmed = block.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("# ") {
            Text(trimmed.dropFirst(2))
                .font(.title.bold())
        } else if trimmed.hasPrefix("## ") {
            Text(trimmed.dropFirst(3))
                .font(.title2.bold())
        } else if trimmed.hasPrefix("### ") {
            Text(trimmed.dropFirst(4))
                .font(.title3.bold())
        } else if trimmed.hasPrefix("> ") {
            Text(trimmed.dropFirst(2))
                .font(.body)
                .italic()
                .padding(.leading, 12)
                .overlay(alignment: .leading) {
                    Rectangle().fill(Color.accentColor).frame(width: 3)
                }
        } else if let attributed = try? AttributedString(markdown: trimmed) {
            Text(attributed)
                .font(.body)
                .lineSpacing(6)
        } else {
            Text(trimmed)
                .font(.body)
                .lineSpacing(6)
        }
    }

    private func appendSnippet(_ snippet: String) {
        markdown += snippet
        persistChanges()
    }

    private func persistChanges() {
        guard !isLoadingDocument else { return }
        var copy = draft
        copy.title = title
        copy.documentMarkdown = markdown
        store.updateDraft(copy)
    }

    private func exportPDF() {
        do {
            shareFile = ShareableFile(url: try ExportService.exportDocumentPDF(draft: draft))
        } catch {
            alertMessage = "导出 PDF 失败：\(error.localizedDescription)"
        }
    }

    private func exportMD() {
        do {
            shareFile = ShareableFile(url: try ExportService.exportMarkdown(draft: draft))
        } catch {
            alertMessage = "导出 Markdown 失败：\(error.localizedDescription)"
        }
    }
}
