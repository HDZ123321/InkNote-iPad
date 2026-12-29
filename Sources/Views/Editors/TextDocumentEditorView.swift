import SwiftUI
import PencilKit
import UIKit

@MainActor
private final class MarkdownEditorController: ObservableObject {
    weak var textView: UITextView?
    @Published var isBodyFocused = false

    func insertAtCursor(_ snippet: String, fallback: () -> Void) {
        guard let tv = textView else {
            fallback()
            return
        }
        // Use UITextInput.replace so the insertion joins the native undo stack (⌘Z works!)
        if let selectedRange = tv.selectedTextRange {
            tv.replace(selectedRange, withText: snippet)
            tv.scrollRangeToVisible(tv.selectedRange)
        } else {
            fallback()
        }
    }

    func scrollToLine(_ lineIndex: Int) {
        guard let tv = textView, let content = tv.text else { return }
        let nsText = content as NSString
        var currentLine = 0
        var offset = 0
        let length = nsText.length
        while currentLine < lineIndex && offset < length {
            let lineRange = nsText.lineRange(for: NSRange(location: offset, length: 0))
            offset = NSMaxRange(lineRange)
            currentLine += 1
        }
        let targetRange = NSRange(location: min(offset, length), length: 0)
        tv.selectedRange = targetRange
        tv.scrollRangeToVisible(targetRange)
    }

    func replaceAllText(_ newText: String, fallback: () -> Void) {
        guard let tv = textView,
              let fullRange = tv.textRange(from: tv.beginningOfDocument, to: tv.endOfDocument) else {
            fallback()
            return
        }
        // Replacing through UITextInput.replace keeps Find-and-Replace inside the native ⌘Z undo stack
        tv.replace(fullRange, withText: newText)
    }

    func liveTextIfAvailable() -> String? {
        guard let tv = textView, tv.markedTextRange == nil else { return nil }
        return tv.text
    }

    func resignFocus() {
        textView?.resignFirstResponder()
    }
}

/// IME-safe `UITextView` wrapper: never syncs back while `markedTextRange != nil` so Chinese Pinyin/Japanese
/// composition never gets interrupted or drops candidate text, while preserving cursor position & native Undo.
private struct IMEFriendlyMarkdownTextView: UIViewRepresentable {
    @Binding var text: String
    let controller: MarkdownEditorController
    let onCommitEdit: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView()
        tv.delegate = context.coordinator
        tv.backgroundColor = .clear
        tv.alwaysBounceVertical = true
        tv.keyboardDismissMode = .interactive
        tv.allowsEditingTextAttributes = false
        tv.autocorrectionType = .default
        tv.textContainerInset = UIEdgeInsets(top: 12, left: 4, bottom: 48, right: 4)

        let para = NSMutableParagraphStyle()
        para.lineSpacing = 7
        tv.typingAttributes = [
            .font: UIFont.systemFont(ofSize: 17),
            .foregroundColor: UIColor.label,
            .paragraphStyle: para
        ]
        tv.text = text
        controller.textView = tv
        return tv
    }

    func updateUIView(_ tv: UITextView, context: Context) {
        context.coordinator.parent = self
        controller.textView = tv
        // Never overwrite while Chinese/Japanese IME composition is active!
        guard tv.markedTextRange == nil else { return }
        if tv.text != text {
            let previousSelection = tv.selectedRange
            context.coordinator.isProgrammaticUpdate = true
            let para = NSMutableParagraphStyle()
            para.lineSpacing = 7
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 17),
                .foregroundColor: UIColor.label,
                .paragraphStyle: para
            ]
            tv.attributedText = NSAttributedString(string: text, attributes: attrs)
            tv.typingAttributes = attrs
            let maxLoc = (tv.text as NSString).length
            let clampedLoc = min(previousSelection.location, maxLoc)
            let clampedLen = min(previousSelection.length, max(0, maxLoc - clampedLoc))
            tv.selectedRange = NSRange(location: clampedLoc, length: clampedLen)
            context.coordinator.isProgrammaticUpdate = false
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: IMEFriendlyMarkdownTextView
        var isProgrammaticUpdate = false

        init(parent: IMEFriendlyMarkdownTextView) {
            self.parent = parent
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            parent.controller.isBodyFocused = true
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            parent.controller.isBodyFocused = false
            let latest = textView.text ?? ""
            if parent.text != latest {
                parent.text = latest
                parent.onCommitEdit()
            }
        }

        func textViewDidChange(_ textView: UITextView) {
            guard !isProgrammaticUpdate, textView.markedTextRange == nil else { return }
            let latest = textView.text ?? ""
            if parent.text != latest {
                parent.text = latest
                parent.onCommitEdit()
            }
        }
    }
}

struct TextDocumentEditorView: View {
    @EnvironmentObject private var store: DraftStore
    @Environment(\.scenePhase) private var scenePhase
    let draftId: UUID
    let onBack: () -> Void

    @State private var title: String = ""
    @State private var markdown: String = ""
    @State private var cachedHeadings: [HeadingItem] = []
    @State private var cachedPreviewBlocks: [MarkdownPreviewBlock] = []
    @State private var cachedCharacterCount: Int = 0
    @State private var pendingPreviewScrollLine: Int? = nil
    @State private var saveDebounceTask: Task<Void, Never>? = nil
    @State private var showOutline = true
    @State private var editorTab: DocEditorTab = .edit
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
    @FocusState private var isTitleFocused: Bool
    @StateObject private var editorController = MarkdownEditorController()

    private var draft: Draft {
        store.draft(for: draftId) ?? Draft(id: draftId, kind: .document)
    }

    private struct HeadingItem: Identifiable, Equatable {
        let id: String
        let lineIndex: Int
        let level: Int
        let text: String
    }

    private struct NumberedLine: Equatable {
        let lineIndex: Int
        let text: String
    }

    private struct MarkdownPreviewBlock: Identifiable, Equatable {
        let id: String
        let startLine: Int
        let endLine: Int
        let raw: String
        let numberedLines: [NumberedLine]
    }

    private enum DocEditorTab: String, CaseIterable, Identifiable {
        case edit = "编辑"
        case split = "分栏"
        case preview = "阅读预览"
        var id: String { rawValue }
    }

    private static func parseHeadings(from text: String) -> [HeadingItem] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        var inCodeFence = false
        return normalized
            .components(separatedBy: "\n")
            .enumerated()
            .compactMap { idx, line -> HeadingItem? in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("```") {
                    inCodeFence.toggle()
                    return nil
                }
                guard !inCodeFence, trimmed.hasPrefix("#") else { return nil }
                let level = trimmed.prefix(while: { $0 == "#" }).count
                let rest = trimmed.dropFirst(level)
                guard rest.first == " " || rest.first == "\t" else { return nil }
                let headingText = rest.trimmingCharacters(in: .whitespaces)
                return headingText.isEmpty ? nil : HeadingItem(id: "\(idx)-\(level)-\(headingText)", lineIndex: idx, level: min(level, 4), text: headingText)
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

                        if editorTab != .preview {
                            formattingBar
                            Divider()
                        }

                        if editorTab == .preview {
                            previewScrollPane(maxContentWidth: 780, paddingAmount: 36)
                        } else if editorTab == .split {
                            if geo.size.width >= 720 {
                                HStack(spacing: 0) {
                                    editorPane(horizontalPad: 24, maxContentWidth: .infinity)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    Divider()
                                    previewScrollPane(maxContentWidth: .infinity, paddingAmount: 24)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                        .background(Color(uiColor: .secondarySystemBackground).opacity(0.32))
                                }
                            } else {
                                VStack(spacing: 0) {
                                    editorPane(horizontalPad: 20, maxContentWidth: .infinity)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    Divider()
                                    previewScrollPane(maxContentWidth: .infinity, paddingAmount: 20)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                        .background(Color(uiColor: .secondarySystemBackground).opacity(0.32))
                                }
                            }
                        } else {
                            editorPane(horizontalPad: 36, maxContentWidth: 840)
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
                                        insertSnippetAtCursor("\n\n" + reply)
                                    },
                                    onInsertStickyToCanvas: { reply in
                                        let quoted = reply
                                            .components(separatedBy: .newlines)
                                            .map { "> \($0)" }
                                            .joined(separator: "\n")
                                        insertSnippetAtCursor("\n\n" + quoted)
                                    },
                                    onInsertMindMapToCanvas: { md in
                                        insertSnippetAtCursor("\n\n## AI 思维导图大纲\n" + md)
                                    },
                                    onInsertFormulaToCanvas: { formula in
                                        insertSnippetAtCursor("\n\n$$\n\(formula)\n$$\n")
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
                                        insertSnippetAtCursor("\n\n" + lines.joined(separator: "\n"))
                                    },
                                    onInsertStudyCardToCanvas: { card in
                                        insertSnippetAtCursor("\n\n## \(card.title)\n\n\(card.body)")
                                    },
                                    onInsertStudyCardsDeckToCanvas: { cards in
                                        let merged = cards.map { "## \($0.title)\n\n\($0.body)" }.joined(separator: "\n\n")
                                        insertSnippetAtCursor("\n\n" + merged)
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
                    isTitleFocused = false
                    editorController.resignFocus()
                    if !hasActivatedAI {
                        hasActivatedAI = true
                    }
                }
            }
            .onChange(of: editorTab) { _, tab in
                if tab == .preview {
                    isTitleFocused = false
                    editorController.resignFocus()
                }
                if tab != .edit {
                    cachedPreviewBlocks = Self.splitMarkdownPreviewBlocks(markdown)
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
            if phase == .background {
                persistChangesNow(flushSync: true)
            } else if phase == .inactive {
                persistChangesNow(flushSync: false)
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

    private func editorPane(horizontalPad: CGFloat, maxContentWidth: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField("输入文稿标题...", text: $title)
                .font(.system(size: 30, weight: .bold))
                .textFieldStyle(.plain)
                .focused($isTitleFocused)
                .padding(.horizontal, horizontalPad + 4)
                .padding(.top, 24)
                .padding(.bottom, 10)
                .onChange(of: title) { _, _ in schedulePersistChanges() }

            IMEFriendlyMarkdownTextView(
                text: $markdown,
                controller: editorController,
                onCommitEdit: {
                    schedulePersistChanges()
                }
            )
            .padding(.horizontal, horizontalPad)
        }
        .frame(maxWidth: maxContentWidth)
        .frame(maxWidth: .infinity)
    }

    private func previewScrollPane(maxContentWidth: CGFloat, paddingAmount: CGFloat) -> some View {
        ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(title.isEmpty ? "未命名文稿" : title)
                        .font(.largeTitle.bold())
                        .tracking(-0.6)
                        .padding(.bottom, 6)

                    ForEach(cachedPreviewBlocks) { block in
                        renderMarkdownBlock(block)
                            .id("preview-line-\(block.startLine)")
                    }
                }
                .frame(maxWidth: maxContentWidth, alignment: .leading)
                .padding(paddingAmount)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: pendingPreviewScrollLine) { _, targetLine in
                guard let targetLine else { return }
                let anchorLine = cachedPreviewBlocks.first(where: { $0.startLine <= targetLine && targetLine <= $0.endLine })?.startLine ?? targetLine
                withAnimation(.snappy) {
                    scrollProxy.scrollTo("preview-line-\(anchorLine)", anchor: .top)
                }
                pendingPreviewScrollLine = nil
            }
        }
    }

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
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(cachedHeadings) { h in
                            Button {
                                if editorTab == .preview {
                                    pendingPreviewScrollLine = h.lineIndex
                                } else if editorTab == .split {
                                    editorController.scrollToLine(h.lineIndex)
                                    pendingPreviewScrollLine = h.lineIndex
                                } else {
                                    editorController.scrollToLine(h.lineIndex)
                                }
                            } label: {
                                Text(h.text)
                                    .font(h.level == 1 ? .subheadline.bold() : .caption)
                                    .foregroundStyle(h.level == 1 ? .primary : .secondary)
                                    .padding(.leading, CGFloat((h.level - 1) * 14))
                                    .padding(.vertical, 4)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                    .lineLimit(2)
                            }
                            .buttonStyle(.plain)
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
                    selection: $editorTab,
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
                formatButton("H1 标题") { insertSnippetAtCursor("\n# ") }
                formatButton("H2 小节") { insertSnippetAtCursor("\n## ") }
                formatButton("待办清单") { insertSnippetAtCursor("\n- [ ] ") }
                formatButton("无序列表") { insertSnippetAtCursor("\n- ") }
                formatButton("引用块") { insertSnippetAtCursor("\n> ") }
                formatButton("代码块") { insertSnippetAtCursor("\n```\n\n```\n") }
                formatButton("表格") { insertSnippetAtCursor("\n| 列 1 | 列 2 | 列 3 |\n| --- | --- | --- |\n| 内容 | 内容 | 内容 |\n") }
                formatButton("公式块") { insertSnippetAtCursor("\n$$\n\\frac{a}{b}\n$$\n") }
                formatButton("分割线") { insertSnippetAtCursor("\n---\n") }
                if isTitleFocused || editorController.isBodyFocused {
                    formatButton("收起键盘") {
                        isTitleFocused = false
                        editorController.resignFocus()
                    }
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
                let source = editorController.liveTextIfAvailable() ?? markdown
                let occurrences = source.components(separatedBy: findQuery).count - 1
                let replaced = source.replacingOccurrences(of: findQuery, with: replaceText)
                editorController.replaceAllText(replaced) {
                    markdown = replaced
                }
                markdown = replaced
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

    private static func isStandaloneBlockLine(_ trimmed: String) -> Bool {
        if trimmed == "---" || trimmed == "***" || trimmed == "___" { return true }
        if trimmed.hasPrefix("#") {
            let hashes = trimmed.prefix(while: { $0 == "#" }).count
            if hashes >= 1 && hashes <= 4 {
                let rest = trimmed.dropFirst(hashes)
                if rest.first == " " || rest.first == "\t" { return true }
            }
        }
        if trimmed.hasPrefix("![") && trimmed.contains("](") && trimmed.hasSuffix(")") {
            return true
        }
        return false
    }

    private static func splitMarkdownPreviewBlocks(_ source: String) -> [MarkdownPreviewBlock] {
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var blocks: [MarkdownPreviewBlock] = []
        var buf: [NumberedLine] = []
        var bufStartLine = 0
        var inFence = false
        var inMath = false

        func flush(endLine: Int) {
            let joined = buf.map(\.text).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty {
                let start = buf.first?.lineIndex ?? bufStartLine
                let end = buf.last?.lineIndex ?? max(start, endLine)
                blocks.append(MarkdownPreviewBlock(
                    id: "\(start)-\(end)-\(blocks.count)",
                    startLine: start,
                    endLine: end,
                    raw: joined,
                    numberedLines: buf
                ))
            }
            buf.removeAll()
        }

        for (lineIdx, line) in lines.enumerated() {
            let t = line.trimmingCharacters(in: .whitespaces)
            if inFence {
                buf.append(NumberedLine(lineIndex: lineIdx, text: line))
                if t.hasPrefix("```") {
                    inFence = false
                    flush(endLine: lineIdx)
                }
                continue
            }
            if inMath {
                buf.append(NumberedLine(lineIndex: lineIdx, text: line))
                if t == "$$" || t.hasSuffix("$$") {
                    inMath = false
                    flush(endLine: lineIdx)
                }
                continue
            }
            if t.hasPrefix("```") {
                flush(endLine: lineIdx - 1)
                inFence = true
                bufStartLine = lineIdx
                buf.append(NumberedLine(lineIndex: lineIdx, text: line))
                continue
            }
            if t.hasPrefix("$$") && t.hasSuffix("$$") && t.count > 4 {
                flush(endLine: lineIdx - 1)
                bufStartLine = lineIdx
                buf.append(NumberedLine(lineIndex: lineIdx, text: line))
                flush(endLine: lineIdx)
                continue
            }
            if t == "$$" || (t.hasPrefix("$$") && !t.dropFirst(2).contains("$$")) {
                flush(endLine: lineIdx - 1)
                inMath = true
                bufStartLine = lineIdx
                buf.append(NumberedLine(lineIndex: lineIdx, text: line))
                continue
            }
            if t.isEmpty {
                flush(endLine: lineIdx - 1)
                continue
            }
            if isStandaloneBlockLine(t) {
                flush(endLine: lineIdx - 1)
                bufStartLine = lineIdx
                buf.append(NumberedLine(lineIndex: lineIdx, text: line))
                flush(endLine: lineIdx)
                continue
            }
            if buf.isEmpty {
                bufStartLine = lineIdx
            }
            buf.append(NumberedLine(lineIndex: lineIdx, text: line))
        }
        flush(endLine: max(0, lines.count - 1))
        return blocks
    }

    /// Unlimited-row / unlimited-column GFM table parser for full Markdown documents (escapes `\|` and math `$...$` pipes).
    private static func parseFullGFMTable(from trimmed: String) -> [[String]]? {
        let lines = trimmed
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard lines.count >= 2 else { return nil }
        guard lines.allSatisfy({ $0.contains("|") }) else { return nil }
        let sepRaw = lines[1].trimmingCharacters(in: CharacterSet(charactersIn: "| "))
        let sepParts = sepRaw.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard !sepParts.isEmpty, sepParts.allSatisfy({ part in
            !part.isEmpty && part.allSatisfy({ $0 == "-" || $0 == ":" || $0 == " " }) && part.contains("-")
        }) else { return nil }

        func splitCells(_ line: String) -> [String] {
            var s = line
            if s.hasPrefix("|") { s.removeFirst() }
            if s.hasSuffix("|") && !s.hasSuffix("\\|") { s.removeLast() }
            var cells: [String] = []
            var cur = ""
            var inDollar = false
            var escaped = false
            for ch in s {
                if escaped {
                    cur.append(ch)
                    escaped = false
                    continue
                }
                if ch == "\\" {
                    escaped = true
                    cur.append(ch)
                    continue
                }
                if ch == "$" {
                    inDollar.toggle()
                    cur.append(ch)
                    continue
                }
                if ch == "|" && !inDollar {
                    cells.append(cur.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\\|", with: "|"))
                    cur = ""
                    continue
                }
                cur.append(ch)
            }
            cells.append(cur.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\\|", with: "|"))
            return cells
        }

        var rows: [[String]] = [splitCells(lines[0])]
        for idx in 2..<lines.count {
            let cells = splitCells(lines[idx])
            if !cells.isEmpty { rows.append(cells) }
        }
        return rows.count >= 2 ? rows : nil
    }

    private func toggleTodoLine(at lineIndex: Int) {
        var lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard lineIndex >= 0 && lineIndex < lines.count else { return }
        let line = lines[lineIndex]
        if let range = line.range(of: "- [ ] ") {
            lines[lineIndex].replaceSubrange(range, with: "- [x] ")
        } else if let range = line.range(of: "- [x] ") {
            lines[lineIndex].replaceSubrange(range, with: "- [ ] ")
        } else if let range = line.range(of: "- [X] ") {
            lines[lineIndex].replaceSubrange(range, with: "- [ ] ")
        } else {
            return
        }
        markdown = lines.joined(separator: "\n")
        persistChangesNow()
    }

    private func parseImageSyntax(_ trimmed: String) -> (alt: String, source: String)? {
        guard trimmed.hasPrefix("!["),
              let mid = trimmed.range(of: "]("),
              trimmed.hasSuffix(")") else { return nil }
        let alt = String(trimmed[trimmed.index(trimmed.startIndex, offsetBy: 2)..<mid.lowerBound])
        let src = String(trimmed[mid.upperBound..<trimmed.index(before: trimmed.endIndex)]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !src.isEmpty else { return nil }
        return (alt, src)
    }

    @ViewBuilder
    private func renderMarkdownBlock(_ block: MarkdownPreviewBlock) -> some View {
        let trimmed = block.raw.trimmingCharacters(in: .whitespacesAndNewlines)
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
            ScrollView(.horizontal, showsIndicators: true) {
                NativeMathFormulaView(formula: latex, fontSize: 20, textColor: .primary)
                    .padding(.vertical, 6)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else if trimmed == "---" || trimmed == "***" || trimmed == "___" {
            Divider().padding(.vertical, 4)
        } else if let imgSpec = parseImageSyntax(trimmed) {
            let localFile = URL(fileURLWithPath: imgSpec.source).lastPathComponent
            if let img = store.cachedMediaImage(named: localFile, maxPixelDimension: 1200) {
                VStack(alignment: .leading, spacing: 6) {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 420)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    if !imgSpec.alt.isEmpty {
                        Text(imgSpec.alt)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Label(imgSpec.alt.isEmpty ? imgSpec.source : imgSpec.alt, systemImage: "photo")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(10)
                    .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
            }
        } else if let tableRows = Self.parseFullGFMTable(from: trimmed), tableRows.count >= 2 {
            let headers = tableRows[0]
            let bodyRows = Array(tableRows.dropFirst())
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
        } else if trimmed.hasPrefix("#### ") {
            InlineMathRichTextView(text: String(trimmed.dropFirst(5)), fontSize: 16.5, baseWeight: .semibold)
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
                ForEach(block.numberedLines, id: \.lineIndex) { item in
                    let t = item.text.trimmingCharacters(in: .whitespaces)
                    let checked = t.hasPrefix("- [x] ") || t.hasPrefix("- [X] ")
                    let isTodo = checked || t.hasPrefix("- [ ] ")
                    let text = isTodo ? String(t.dropFirst(6)) : t
                    HStack(alignment: .top, spacing: 8) {
                        Button {
                            toggleTodoLine(at: item.lineIndex)
                        } label: {
                            Image(systemName: checked ? "checkmark.square.fill" : "square")
                                .foregroundStyle(checked ? Color.accentColor : .secondary)
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!isTodo)
                        InlineMathRichTextView(text: text, fontSize: 16, textColor: checked ? .secondary : .primary)
                            .strikethrough(checked, color: .secondary)
                            .padding(.top, 2)
                    }
                }
            }
        } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(trimmed.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                    let t = line.trimmingCharacters(in: .whitespaces)
                    let body = (t.hasPrefix("- ") || t.hasPrefix("* ")) ? String(t.dropFirst(2)) : t
                    HStack(alignment: .top, spacing: 8) {
                        Text("•")
                            .font(.body.bold())
                            .foregroundStyle(Color.accentColor)
                        InlineMathRichTextView(text: body, fontSize: 16)
                    }
                }
            }
        } else {
            InlineMathRichTextView(text: trimmed, fontSize: 16.5)
        }
    }

    private func insertSnippetAtCursor(_ snippet: String) {
        if editorTab != .preview {
            editorController.insertAtCursor(snippet) {
                markdown += snippet
                persistChangesNow()
            }
            schedulePersistChanges()
        } else {
            markdown += snippet
            persistChangesNow()
        }
    }

    private func refreshDocumentStats() {
        cachedHeadings = Self.parseHeadings(from: markdown)
        cachedCharacterCount = markdown.reduce(0) { $0 + ($1 == "\n" ? 0 : 1) }
        if editorTab != .edit {
            cachedPreviewBlocks = Self.splitMarkdownPreviewBlocks(markdown)
        }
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
        if let liveText = editorController.liveTextIfAvailable(), liveText != markdown {
            markdown = liveText
        }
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
