import SwiftUI
import PencilKit

struct TextDocumentEditorView: View {
    @EnvironmentObject private var store: DraftStore
    @Environment(\.scenePhase) private var scenePhase
    let draftId: UUID
    let onBack: () -> Void

    @State private var title: String = ""
    @State private var markdown: String = ""
    @State private var cachedHeadings: [HeadingItem] = []
    @State private var cachedCharacterCount: Int = 0
    @State private var saveDebounceTask: Task<Void, Never>? = nil
    @State private var showOutline = true
    @State private var isPreviewMode = false
    @State private var showFindReplace = false
    @State private var findQuery = ""
    @State private var replaceText = ""
    @State private var showAI = false
    @State private var hasActivatedAI = false
    @State private var showAISettings = false
    @State private var isLoadingDocument = false
    @State private var isExportingFile = false
    @State private var shareFile: ShareableFile?
    @State private var alertMessage: String?
    @FocusState private var isEditorFocused: Bool

    private var draft: Draft {
        store.draft(for: draftId) ?? Draft(id: draftId, kind: .document)
    }

    private struct HeadingItem: Identifiable, Equatable {
        let id: String
        let level: Int
        let text: String
    }

    private enum DocEditorTab: String, CaseIterable, Identifiable {
        case edit = "编辑"
        case preview = "阅读预览"
        var id: String { rawValue }
    }

    private static func parseHeadings(from text: String) -> [HeadingItem] {
        text
            .components(separatedBy: .newlines)
            .enumerated()
            .compactMap { idx, line -> HeadingItem? in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("#") else { return nil }
                let level = trimmed.prefix(while: { $0 == "#" }).count
                let headingText = trimmed.dropFirst(level).trimmingCharacters(in: .whitespaces)
                return headingText.isEmpty ? nil : HeadingItem(id: "\(idx)-\(level)-\(headingText)", level: min(level, 4), text: headingText)
            }
    }

    private var readingMinutes: Int {
        max(1, Int(ceil(Double(cachedCharacterCount) / 350.0)))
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

                                    let blocks = Self.splitMarkdownPreviewBlocks(markdown)
                                    ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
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
                                    .focused($isEditorFocused)
                                    .padding(.horizontal, 40)
                                    .padding(.top, 26)
                                    .padding(.bottom, 10)
                                    .onChange(of: title) { _, _ in schedulePersistChanges() }

                                TextEditor(text: $markdown)
                                    .font(.system(size: 17))
                                    .lineSpacing(7)
                                    .focused($isEditorFocused)
                                    .padding(.horizontal, 36)
                                    .onChange(of: markdown) { _, _ in schedulePersistChanges() }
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
                                    isPanelVisible: showAI,
                                    externalLayoutMode: Binding(
                                        get: { store.settings.aiDefaultLayoutMode },
                                        set: { store.settings.aiDefaultLayoutMode = $0 }
                                    ),
                                    externalSideDockWidth: Binding(
                                        get: { store.settings.aiSideDockWidth },
                                        set: { store.settings.aiSideDockWidth = $0 }
                                    ),
                                    draftSyncId: draftId,
                                    persistedMessages: draft.aiChatHistory,
                                    onMessagesChanged: { updated in
                                        store.updateAIChatHistory(updated, for: draftId)
                                    },
                                    persistedDoubaoMessages: draft.doubaoChatHistory,
                                    onDoubaoMessagesChanged: { updated in
                                        store.updateDoubaoChatHistory(updated, for: draftId)
                                    },
                                    doubaoController: .shared,
                                    canvasContextProvider: {
                                        let bodyPreview = markdown.count > 16_000
                                            ? String(markdown.prefix(16_000)) + "\n…（正文过长，已截断）"
                                            : markdown
                                        return "文稿标题：\(title)\n\n\(bodyPreview)"
                                    },
                                    onInsertTextToCanvas: { reply in
                                        markdown += "\n\n" + reply
                                        persistChangesNow()
                                    },
                                    onInsertStickyToCanvas: { reply in
                                        let quoted = reply
                                            .components(separatedBy: .newlines)
                                            .map { "> \($0)" }
                                            .joined(separator: "\n")
                                        markdown += "\n\n" + quoted
                                        persistChangesNow()
                                    },
                                    onInsertMindMapToCanvas: { md in
                                        markdown += "\n\n## AI 思维导图大纲\n" + md
                                        persistChangesNow()
                                    },
                                    onInsertFormulaToCanvas: { formula in
                                        markdown += "\n\n$$\n\(formula)\n$$\n"
                                        persistChangesNow()
                                    },
                                    onInsertTableToCanvas: { tableTitle, rows in
                                        guard !rows.isEmpty else { return }
                                        let colCount = max(2, rows.map(\.count).max() ?? 2)
                                        var lines: [String] = ["### \(tableTitle)"]
                                        for (rIdx, row) in rows.enumerated() {
                                            let padded = (0..<colCount).map { $0 < row.count ? row[$0] : "" }
                                            lines.append("| " + padded.joined(separator: " | ") + " |")
                                            if rIdx == 0 {
                                                lines.append("| " + Array(repeating: "---", count: colCount).joined(separator: " | ") + " |")
                                            }
                                        }
                                        markdown += "\n\n" + lines.joined(separator: "\n")
                                        persistChangesNow()
                                    },
                                    onInsertStudyCardToCanvas: { card in
                                        markdown += "\n\n## \(card.title)\n\n\(card.body)"
                                        persistChangesNow()
                                    },
                                    onInsertStudyCardsDeckToCanvas: { cards in
                                        let merged = cards.map { "## \($0.title)\n\n\($0.body)" }.joined(separator: "\n\n")
                                        markdown += "\n\n" + merged
                                        persistChangesNow()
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
                if visible {
                    isEditorFocused = false
                    if !hasActivatedAI {
                        hasActivatedAI = true
                    }
                }
            }
        }
        .onAppear {
            isLoadingDocument = true
            title = draft.title
            markdown = draft.documentMarkdown
            refreshDocumentStats()
            DiagnosticsService.shared.setActiveContext("文稿:\(draft.displayTitle)")
            DispatchQueue.main.async {
                isLoadingDocument = false
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .inactive || phase == .background {
                persistChangesNow(flushSync: true)
            }
        }
        .onDisappear {
            saveDebounceTask?.cancel()
            saveDebounceTask = nil
            persistChangesNow(flushSync: true)
            store.regenerateThumbnail(for: draft, drawing: PKDrawing())
            DiagnosticsService.shared.setActiveContext("首页")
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

            if cachedHeadings.isEmpty {
                Text("使用 # / ## 创建标题后，这里会自动生成文稿目录大纲。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(cachedHeadings) { h in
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
                Text("字数统计：\(cachedCharacterCount) 字")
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
                Button {
                    persistChangesNow(flushSync: true)
                    onBack()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 40, height: 40)
                        .liquidGlassCircle(interactive: false)
                }
                .buttonStyle(.liquidGlassPress)

                Button {
                    withAnimation(.snappy) { showOutline.toggle() }
                } label: {
                    Image(systemName: "sidebar.left")
                        .foregroundStyle(showOutline ? Color.accentColor : .primary)
                        .frame(width: 40, height: 40)
                        .liquidGlassCircle(interactive: false, tint: showOutline ? .accentColor : nil)
                }
                .buttonStyle(.liquidGlassPress)

                Spacer()

                LiquidGlassTravellingTabs(
                    items: DocEditorTab.allCases,
                    selection: Binding(
                        get: { isPreviewMode ? .preview : .edit },
                        set: { isPreviewMode = ($0 == .preview) }
                    ),
                    title: \.rawValue
                )

                Spacer()

                HStack(spacing: 8) {
                    Button {
                        withAnimation(.snappy) { showFindReplace.toggle() }
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(showFindReplace ? Color.accentColor : .primary)
                            .frame(width: 40, height: 40)
                            .liquidGlassCircle(interactive: false)
                    }
                    .buttonStyle(.liquidGlassPress)

                    Button {
                        withAnimation(.snappy) { showAI.toggle() }
                    } label: {
                        Image(systemName: "sparkle")
                            .foregroundStyle(showAI ? Color.accentColor : .primary)
                            .frame(width: 40, height: 40)
                            .liquidGlassCircle(interactive: false, tint: showAI ? .accentColor : nil)
                    }
                    .buttonStyle(.liquidGlassPress)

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
                            .frame(height: 40)
                            .liquidGlassPill(interactive: true)
                    }
                    .tint(.primary)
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
                formatButton("公式块") { appendSnippet("\n$$\n\\frac{a}{b}\n$$\n") }
                formatButton("分割线") { appendSnippet("\n---\n") }
                if isEditorFocused {
                    formatButton("收起键盘") { isEditorFocused = false }
                }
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
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.65))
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
                persistChangesNow()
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

    private static func splitMarkdownPreviewBlocks(_ source: String) -> [String] {
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var blocks: [String] = []
        var buf: [String] = []
        var inFence = false
        var inMath = false

        func flush() {
            let joined = buf.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty { blocks.append(joined) }
            buf.removeAll()
        }

        for line in lines {
            let t = line.trimmingCharacters(in: .whitespaces)
            if inFence {
                buf.append(line)
                if t.hasPrefix("```") {
                    inFence = false
                    flush()
                }
                continue
            }
            if inMath {
                buf.append(line)
                if t == "$$" || t.hasSuffix("$$") {
                    inMath = false
                    flush()
                }
                continue
            }
            if t.hasPrefix("```") {
                flush()
                inFence = true
                buf.append(line)
                continue
            }
            if t == "$$" || (t.hasPrefix("$$") && !t.dropFirst(2).contains("$$")) {
                flush()
                inMath = true
                buf.append(line)
                continue
            }
            if t.isEmpty {
                flush()
                continue
            }
            buf.append(line)
        }
        flush()
        return blocks
    }

    @ViewBuilder
    private func renderMarkdownBlock(_ block: String) -> some View {
        let trimmed = block.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("```") {
            let lines = trimmed.components(separatedBy: "\n")
            let lang = String(lines.first?.dropFirst(3) ?? "").trimmingCharacters(in: .whitespaces)
            let innerLines = lines.dropFirst().dropLast(lines.last?.trimmingCharacters(in: .whitespaces).hasPrefix("```") == true ? 1 : 0)
            let codeBody = innerLines.joined(separator: "\n")
            VStack(alignment: .leading, spacing: 6) {
                if !lang.isEmpty {
                    Text(lang.uppercased())
                        .font(.caption2.bold().monospaced())
                        .foregroundStyle(.secondary)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(codeBody)
                        .font(.system(size: 14, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else if trimmed.hasPrefix("$$") && trimmed.hasSuffix("$$") && trimmed.count > 4 {
            let latex = String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines)
            ScrollView(.horizontal, showsIndicators: false) {
                NativeMathFormulaView(formula: latex, fontSize: 20, textColor: .primary)
                    .padding(.vertical, 6)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else if trimmed == "---" || trimmed == "***" || trimmed == "___" {
            Divider().padding(.vertical, 4)
        } else if let table = AIMarkdownTableExtractor.extract(from: trimmed), table.rows.count >= 2 {
            let headers = table.rows[0]
            let bodyRows = Array(table.rows.dropFirst())
            let colCount = max(headers.count, bodyRows.map(\.count).max() ?? 0)
            ScrollView(.horizontal, showsIndicators: false) {
                Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow {
                        ForEach(0..<colCount, id: \.self) { c in
                            InlineMathRichTextView(text: c < headers.count ? headers[c] : "", fontSize: 14, baseWeight: .bold)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                        }
                    }
                    .background(Color.accentColor.opacity(0.12))
                    ForEach(Array(bodyRows.enumerated()), id: \.offset) { rIdx, row in
                        Divider().gridCellUnsizedAxes(.horizontal)
                        GridRow {
                            ForEach(0..<colCount, id: \.self) { c in
                                InlineMathRichTextView(text: c < row.count ? row[c] : "", fontSize: 14)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                            }
                        }
                        .background(rIdx.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(0.03))
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.8))
        } else if trimmed.hasPrefix("# ") {
            InlineMathRichTextView(text: String(trimmed.dropFirst(2)), fontSize: 28, baseWeight: .bold)
        } else if trimmed.hasPrefix("## ") {
            InlineMathRichTextView(text: String(trimmed.dropFirst(3)), fontSize: 22, baseWeight: .bold)
        } else if trimmed.hasPrefix("### ") {
            InlineMathRichTextView(text: String(trimmed.dropFirst(4)), fontSize: 18, baseWeight: .bold)
        } else if trimmed.hasPrefix("> ") {
            let quoteBody = trimmed
                .components(separatedBy: "\n")
                .map { l -> String in
                    let t = l.trimmingCharacters(in: .whitespaces)
                    return t.hasPrefix("> ") ? String(t.dropFirst(2)) : (t == ">" ? "" : t)
                }
                .joined(separator: "\n")
            InlineMathRichTextView(text: quoteBody, fontSize: 16, textColor: .secondary)
                .padding(.leading, 14)
                .padding(.vertical, 4)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1.5).fill(Color.accentColor).frame(width: 3)
                }
        } else if trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(trimmed.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                    let t = line.trimmingCharacters(in: .whitespaces)
                    let checked = t.hasPrefix("- [x] ") || t.hasPrefix("- [X] ")
                    let text = (checked || t.hasPrefix("- [ ] ")) ? String(t.dropFirst(6)) : t
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: checked ? "checkmark.square.fill" : "square")
                            .foregroundStyle(checked ? Color.accentColor : .secondary)
                            .padding(.top, 2)
                        InlineMathRichTextView(text: text, fontSize: 16, textColor: checked ? .secondary : .primary)
                    }
                }
            }
        } else {
            InlineMathRichTextView(text: trimmed, fontSize: 16.5)
        }
    }

    private func appendSnippet(_ snippet: String) {
        markdown += snippet
        persistChangesNow()
    }

    private func refreshDocumentStats() {
        cachedHeadings = Self.parseHeadings(from: markdown)
        cachedCharacterCount = markdown.reduce(0) { $0 + ($1 == "\n" ? 0 : 1) }
    }

    private func schedulePersistChanges() {
        guard !isLoadingDocument else { return }
        saveDebounceTask?.cancel()
        saveDebounceTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            persistChangesNow()
        }
    }

    private func persistChangesNow(flushSync: Bool = false) {
        guard !isLoadingDocument else { return }
        saveDebounceTask?.cancel()
        saveDebounceTask = nil
        refreshDocumentStats()
        let latestTitle = title
        let latestMarkdown = markdown
        store.mutateDraft(id: draftId) { copy in
            copy.title = latestTitle
            copy.documentMarkdown = latestMarkdown
        }
        if flushSync {
            store.flushPendingSaves(for: draftId, synchronous: true)
        }
    }

    private func exportPDF() {
        guard !isExportingFile else { return }
        persistChangesNow()
        let snapshot = draft
        isExportingFile = true
        Task { @MainActor in
            defer { isExportingFile = false }
            do {
                let url = try await Task.detached(priority: .userInitiated) {
                    try ExportService.exportDocumentPDF(draft: snapshot)
                }.value
                shareFile = ShareableFile(url: url)
            } catch {
                alertMessage = "导出 PDF 失败：\(error.localizedDescription)"
            }
        }
    }

    private func exportMD() {
        guard !isExportingFile else { return }
        persistChangesNow()
        let snapshot = draft
        isExportingFile = true
        Task { @MainActor in
            defer { isExportingFile = false }
            do {
                let url = try await Task.detached(priority: .userInitiated) {
                    try ExportService.exportMarkdown(draft: snapshot)
                }.value
                shareFile = ShareableFile(url: url)
            } catch {
                alertMessage = "导出 Markdown 失败：\(error.localizedDescription)"
            }
        }
    }
}
