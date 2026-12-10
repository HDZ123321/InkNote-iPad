import SwiftUI
import WebKit
import UIKit

// MARK: - Persistent Doubao WebView Controller (Cookie/LocalStorage QR Login + Resilient JS Bridge)

@MainActor
final class DoubaoWebController: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    static let chatURL = URL(string: "https://www.doubao.com/chat/")!
    private static let mobileUA = "Mozilla/5.0 (iPad; CPU OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
    private static let desktopUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_6) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    let webView: WKWebView
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var isLoading = false
    @Published var estimatedProgress: Double = 0
    @Published var isDesktopUA: Bool

    private var progressObserver: NSKeyValueObservation?
    private var backObserver: NSKeyValueObservation?
    private var forwardObserver: NSKeyValueObservation?
    private var loadingObserver: NSKeyValueObservation?

    init(useDesktopUA: Bool) {
        self.isDesktopUA = useDesktopUA
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.defaultWebpagePreferences.preferredContentMode = useDesktopUA ? .desktop : .mobile

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.allowsBackForwardNavigationGestures = true
        wv.customUserAgent = useDesktopUA ? Self.desktopUA : Self.mobileUA
        wv.scrollView.keyboardDismissMode = .interactive
        wv.isOpaque = false
        wv.backgroundColor = .clear
        self.webView = wv

        super.init()
        wv.navigationDelegate = self
        wv.uiDelegate = self

        progressObserver = wv.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
            Task { @MainActor in self?.estimatedProgress = view.estimatedProgress }
        }
        backObserver = wv.observe(\.canGoBack, options: [.new]) { [weak self] view, _ in
            Task { @MainActor in self?.canGoBack = view.canGoBack }
        }
        forwardObserver = wv.observe(\.canGoForward, options: [.new]) { [weak self] view, _ in
            Task { @MainActor in self?.canGoForward = view.canGoForward }
        }
        loadingObserver = wv.observe(\.isLoading, options: [.new]) { [weak self] view, _ in
            Task { @MainActor in self?.isLoading = view.isLoading }
        }

        wv.load(URLRequest(url: Self.chatURL))
    }

    func reload() {
        if webView.url == nil {
            webView.load(URLRequest(url: Self.chatURL))
        } else {
            webView.reload()
        }
    }

    func goHome() {
        webView.load(URLRequest(url: Self.chatURL))
    }

    func goBack() {
        if webView.canGoBack { webView.goBack() }
    }

    func goForward() {
        if webView.canGoForward { webView.goForward() }
    }

    func setDesktopUA(_ desktop: Bool) {
        guard isDesktopUA != desktop else { return }
        isDesktopUA = desktop
        webView.customUserAgent = desktop ? Self.desktopUA : Self.mobileUA
        webView.configuration.defaultWebpagePreferences.preferredContentMode = desktop ? .desktop : .mobile
        let target = webView.url ?? Self.chatURL
        webView.load(URLRequest(url: target))
    }

    /// Clears Doubao cookies/localStorage so the user can sign out cleanly and scan a fresh QR code.
    func clearLoginSessionAndReload(completion: @escaping () -> Void) {
        let store = WKWebsiteDataStore.default()
        let allTypes = WKWebsiteDataStore.allWebsiteDataTypes()
        store.fetchDataRecords(ofTypes: allTypes) { [weak self] records in
            let doubaoRecords = records.filter { rec in
                let name = rec.displayName.lowercased()
                return name.contains("doubao") || name.contains("bytedance") || name.contains("volc") || name.contains("zijie") || name.contains("snssdk")
            }
            store.removeData(ofTypes: allTypes, for: doubaoRecords) {
                Task { @MainActor in
                    self?.webView.load(URLRequest(url: Self.chatURL))
                    completion()
                }
            }
        }
    }

    /// Attempts to inject prompt text directly into Doubao's active chat input box via resilient JS.
    /// Calls `completion(true)` if injected cleanly, or `completion(false)` if DOM is unavailable (caller falls back to clipboard).
    func injectPromptIntoInput(_ text: String, completion: @escaping (Bool) -> Void) {
        guard let encodedData = try? JSONSerialization.data(withJSONObject: [text]),
              let encodedArray = String(data: encodedData, encoding: .utf8) else {
            completion(false)
            return
        }

        let js = """
        (function() {
            const payload = (\(encodedArray))[0];
            function isVisible(el) {
                if (!el) return false;
                const r = el.getBoundingClientRect();
                return r.width > 30 && r.height > 16;
            }
            const selectors = [
                'textarea[data-testid*="chat_input"]',
                'textarea[placeholder*="发消息"]',
                'textarea[placeholder*="问"]',
                'textarea[placeholder*="输入"]',
                'textarea',
                '[contenteditable="true"][role="textbox"]',
                '[contenteditable="true"]'
            ];
            let target = null;
            for (const sel of selectors) {
                const list = Array.from(document.querySelectorAll(sel)).filter(isVisible);
                if (list.length > 0) {
                    target = list[list.length - 1];
                    break;
                }
            }
            if (!target) return false;
            target.focus();
            if (target.tagName === 'TEXTAREA' || target.tagName === 'INPUT') {
                const proto = target.tagName === 'TEXTAREA' ? window.HTMLTextAreaElement.prototype : window.HTMLInputElement.prototype;
                const setter = Object.getOwnPropertyDescriptor(proto, 'value')?.set;
                if (setter) setter.call(target, payload);
                else target.value = payload;
                target.dispatchEvent(new Event('input', { bubbles: true }));
                target.dispatchEvent(new Event('change', { bubbles: true }));
                return true;
            }
            if (target.isContentEditable) {
                try {
                    const sel = window.getSelection();
                    const range = document.createRange();
                    range.selectNodeContents(target);
                    sel.removeAllRanges();
                    sel.addRange(range);
                    document.execCommand('insertText', false, payload);
                } catch (e) {
                    target.innerText = payload;
                }
                target.dispatchEvent(new InputEvent('input', { bubbles: true, data: payload }));
                return true;
            }
            return false;
        })();
        """

        webView.evaluateJavaScript(js) { result, _ in
            let success = (result as? Bool) ?? false
            Task { @MainActor in
                completion(success)
            }
        }
    }

    /// Scrapes the latest assistant reply from Doubao's DOM with multi-selector fallback.
    func extractLatestReply(completion: @escaping (String?) -> Void) {
        let js = """
        (function() {
            const selectors = [
                '[data-testid="receive_message"] [data-testid="message_text_content"]',
                '[data-testid*="receive_message"] .flow-markdown-body',
                '[data-testid*="receive_message"]',
                '.flow-markdown-body',
                '[class*="markdown-body"]',
                '[class*="assistant"] [class*="markdown"]',
                '[class*="message-content"]',
                'article'
            ];
            let candidates = [];
            for (const sel of selectors) {
                const nodes = Array.from(document.querySelectorAll(sel));
                const valid = nodes.filter(el => {
                    if (!el || el.closest('textarea') || el.closest('[contenteditable="true"]')) return false;
                    const txt = (el.innerText || '').trim();
                    return txt.length >= 4;
                });
                if (valid.length > 0) {
                    candidates = valid;
                    break;
                }
            }
            if (candidates.length === 0) return '';
            const last = candidates[candidates.length - 1];
            let text = (last.innerText || '').trim();
            text = text.replace(/\\n{3,}/g, '\\n\\n');
            return text;
        })();
        """

        webView.evaluateJavaScript(js) { result, _ in
            let raw = (result as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            Task { @MainActor in
                if let raw, !raw.isEmpty {
                    completion(raw)
                } else {
                    completion(nil)
                }
            }
        }
    }

    // MARK: - WKUIDelegate (Handle QR Login / OAuth Popup Windows Inside Same WebView)

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil || !(navigationAction.targetFrame?.isMainFrame ?? true) {
            webView.load(navigationAction.request)
        }
        return nil
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        decisionHandler(.allow)
    }
}

private struct DoubaoWebViewContainer: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView {
        webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

// MARK: - Embedded Doubao Web Assistant Panel View

struct DoubaoWebAssistantView: View {
    @Binding var customPrompt: String
    @Binding var useDesktopUA: Bool
    let canvasContextProvider: () async -> String
    var selectionBanner: String? = nil
    let onInsertTextToCanvas: (String) -> Void
    let onInsertMindMapToCanvas: (String) -> Void
    let onOpenFlashcards: ([LearnFlashcard]) -> Void
    let onSettingsChanged: () -> Void

    @StateObject private var controller: DoubaoWebController
    @State private var showPromptEditor = false
    @State private var statusBanner: String? = nil
    @State private var isReadingCanvas = false
    @State private var isConfirmingLogout = false

    init(
        customPrompt: Binding<String>,
        useDesktopUA: Binding<Bool>,
        canvasContextProvider: @escaping () async -> String,
        selectionBanner: String? = nil,
        onInsertTextToCanvas: @escaping (String) -> Void,
        onInsertMindMapToCanvas: @escaping (String) -> Void,
        onOpenFlashcards: @escaping ([LearnFlashcard]) -> Void,
        onSettingsChanged: @escaping () -> Void
    ) {
        self._customPrompt = customPrompt
        self._useDesktopUA = useDesktopUA
        self.canvasContextProvider = canvasContextProvider
        self.selectionBanner = selectionBanner
        self.onInsertTextToCanvas = onInsertTextToCanvas
        self.onInsertMindMapToCanvas = onInsertMindMapToCanvas
        self.onOpenFlashcards = onOpenFlashcards
        self.onSettingsChanged = onSettingsChanged
        self._controller = StateObject(wrappedValue: DoubaoWebController(useDesktopUA: useDesktopUA.wrappedValue))
    }

    var body: some View {
        VStack(spacing: 0) {
            // Browser Toolbar (Back/Forward/Reload/UA/Prompt/Logout)
            HStack(spacing: 8) {
                browserIconButton("chevron.left", enabled: controller.canGoBack, help: "后退") {
                    controller.goBack()
                }
                browserIconButton("chevron.right", enabled: controller.canGoForward, help: "前进") {
                    controller.goForward()
                }
                browserIconButton("arrow.clockwise", enabled: true, help: "刷新豆包页面") {
                    controller.reload()
                }

                Spacer(minLength: 4)

                Button {
                    let next = !useDesktopUA
                    useDesktopUA = next
                    controller.setDesktopUA(next)
                    onSettingsChanged()
                    showStatus(next ? "已切为桌面端排版（支持完整扫码）" : "已切为 iPad 移动端排版")
                } label: {
                    Label(useDesktopUA ? "桌面版" : "移动版", systemImage: useDesktopUA ? "desktopcomputer" : "ipad")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                }
                .buttonStyle(.liquidGlassPress(scale: 0.94))

                Button {
                    withAnimation(InkMotion.popover) { showPromptEditor.toggle() }
                } label: {
                    Label("适配词", systemImage: "wand.and.stars")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(showPromptEditor ? Color.white : Color.accentColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(showPromptEditor ? Color.accentColor : Color.accentColor.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.liquidGlassPress(scale: 0.94))

                Button {
                    isConfirmingLogout = true
                } label: {
                    Image(systemName: "qrcode.viewfinder")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                        .frame(width: 28, height: 26)
                        .background(Color.orange.opacity(0.12), in: Circle())
                }
                .buttonStyle(.liquidGlassPress(scale: 0.90))
                .help("清除登录态并重新扫码登录")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

            // Collapsible InkNote Adaptation Prompt Editor
            if showPromptEditor {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("InkNote 专属豆包适配提示词")
                            .font(.caption.weight(.bold))
                        Spacer()
                        Button("恢复默认") {
                            customPrompt = AppSettings.defaultDoubaoAdaptationPrompt
                            onSettingsChanged()
                            showStatus("已恢复默认 InkNote 适配提示词")
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .buttonStyle(.plain)
                    }

                    TextEditor(text: $customPrompt)
                        .font(.caption)
                        .frame(height: 92)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .onChange(of: customPrompt) { _, _ in
                            onSettingsChanged()
                        }

                    HStack(spacing: 8) {
                        Button {
                            sendAdaptationPrompt()
                        } label: {
                            Label("一键填入豆包输入框", systemImage: "paperplane.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .background(Color.accentColor.gradient, in: Capsule())
                        }
                        .buttonStyle(.liquidGlassPress(scale: 0.96))

                        Button {
                            UIPasteboard.general.string = customPrompt
                            showStatus("已复制适配提示词到剪贴板")
                        } label: {
                            Label("复制", systemImage: "doc.on.doc")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(Color.primary.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.liquidGlassPress(scale: 0.95))
                    }
                }
                .padding(10)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, 12)
                .padding(.bottom, 6)
                .transition(.inkMaterialize(anchor: .top))
            }

            // Canvas -> Doubao Quick Send Strip
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    bridgePill(title: "发适配词", icon: "sparkles", tint: .indigo) {
                        sendAdaptationPrompt()
                    }
                    bridgePill(title: selectionBanner != nil ? "发套索选区" : "发画布内容", icon: "doc.text.viewfinder", tint: .blue) {
                        sendCanvasContent(prefix: "以下是我在 InkNote 画布中的笔记内容，请结合它回答我：")
                    }
                    bridgePill(title: "讲解题目", icon: "lightbulb.fill", tint: .orange) {
                        sendCanvasContent(prefix: "请帮我详细讲解以下画布题目（按「思路拆解 → 关键步骤 → 最终结论/易错点」输出，公式用标准 LaTeX）：")
                    }
                    bridgePill(title: "总结笔记", icon: "list.bullet.rectangle", tint: .teal) {
                        sendCanvasContent(prefix: "请帮我提炼并总结以下画布笔记的核心要点（分条简洁输出，方便贴回画布）：")
                    }
                    bridgePill(title: "转导图", icon: "point.3.connected.trianglepath.dotted", tint: .green) {
                        sendCanvasContent(prefix: "请将以下笔记整理成思维导图，严格只使用 `# 主题` / `## 分支` / `- 要点` 的纯 Markdown 层级结构：")
                    }
                    bridgePill(title: "出闪卡", icon: "rectangle.on.rectangle.angled", tint: .purple) {
                        sendCanvasContent(prefix: "请基于以下笔记制作 5-8 张复习抽背闪卡，严格按 `Q: 问题` 换行 `A: 简洁答案` 的格式输出：")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
            }

            // Loading progress hairline
            if controller.isLoading {
                ProgressView(value: max(0.08, controller.estimatedProgress))
                    .progressViewStyle(.linear)
                    .tint(Color.accentColor)
                    .frame(height: 2)
                    .padding(.horizontal, 12)
            }

            // Persistent WKWebView (Doubao Chat)
            ZStack(alignment: .bottom) {
                DoubaoWebViewContainer(webView: controller.webView)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
                    )
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)

                if let banner = statusBanner {
                    Text(banner)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.76), in: Capsule())
                        .padding(.bottom, 12)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Doubao -> InkNote Canvas Bidirectional Action Bar
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    bottomBridgeButton(title: "抓取回复→画布", icon: "arrow.down.doc.fill", tint: .accentColor, prominent: true) {
                        grabReplyOrClipboard { text in
                            onInsertTextToCanvas(text)
                            showStatus("已将豆包回复插入画布文本框")
                        }
                    }

                    bottomBridgeButton(title: "剪贴板→画布", icon: "doc.on.clipboard", tint: .blue, prominent: false) {
                        if let clip = cleanedClipboardText() {
                            onInsertTextToCanvas(clip)
                            showStatus("已从剪贴板插入画布文本框")
                        } else {
                            showStatus("剪贴板为空，请先点豆包复制按钮")
                        }
                    }
                }

                HStack(spacing: 6) {
                    bottomBridgeButton(title: "一键转思维导图", icon: "point.3.connected.trianglepath.dotted", tint: .green, prominent: false) {
                        grabReplyOrClipboard { text in
                            onInsertMindMapToCanvas(text)
                            showStatus("已按 Markdown 结构生成画布思维导图")
                        }
                    }

                    bottomBridgeButton(title: "一键生成闪卡", icon: "rectangle.on.rectangle.angled", tint: .purple, prominent: false) {
                        grabReplyOrClipboard { text in
                            let cards = LearnFlashcard.parse(from: text)
                            if !cards.isEmpty {
                                onOpenFlashcards(cards)
                                showStatus("已解析 \(cards.count) 张复习闪卡")
                            } else {
                                showStatus("未检测到 Q:/A: 格式，请先点「出闪卡」让豆包生成")
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .padding(.bottom, 12)
        }
        .confirmationDialog("清除豆包登录态并重新扫码？", isPresented: $isConfirmingLogout, titleVisibility: .visible) {
            Button("清除登录态并重新扫码", role: .destructive) {
                controller.clearLoginSessionAndReload {
                    showStatus("已清除登录态，请重新扫码登录豆包")
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将清除豆包网页的 Cookie 与本地登录缓存，不会影响您的 InkNote 笔记。")
        }
    }

    // MARK: - Bridge Helpers

    private func sendAdaptationPrompt() {
        let text = customPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        controller.injectPromptIntoInput(text) { injected in
            if injected {
                showStatus("已填入 InkNote 适配提示词，点发送即可生效")
            } else {
                UIPasteboard.general.string = text
                showStatus("已复制适配提示词，请在豆包输入框粘贴发送")
            }
        }
    }

    private func sendCanvasContent(prefix: String) {
        guard !isReadingCanvas else { return }
        isReadingCanvas = true
        Task {
            let sourceText: String
            if let sel = selectionBanner?.trimmingCharacters(in: .whitespacesAndNewlines), !sel.isEmpty {
                sourceText = sel
            } else {
                sourceText = await canvasContextProvider()
            }
            await MainActor.run {
                isReadingCanvas = false
                let trimmed = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
                let composed = trimmed.isEmpty
                    ? prefix
                    : "\(prefix)\n\n---\n\(trimmed)"
                controller.injectPromptIntoInput(composed) { injected in
                    if injected {
                        showStatus("已将画布内容填入豆包输入框")
                    } else {
                        UIPasteboard.general.string = composed
                        showStatus("已复制画布内容与指令，请在豆包输入框粘贴")
                    }
                }
            }
        }
    }

    private func grabReplyOrClipboard(_ onText: @escaping (String) -> Void) {
        controller.extractLatestReply { scraped in
            if let scraped, !scraped.isEmpty {
                onText(scraped)
            } else if let clip = cleanedClipboardText() {
                onText(clip)
            } else {
                showStatus("未抓到回复，请先点击豆包回复下方的复制按钮")
            }
        }
    }

    private func cleanedClipboardText() -> String? {
        guard let str = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !str.isEmpty else { return nil }
        return str
    }

    private func showStatus(_ text: String) {
        withAnimation(InkMotion.toast) {
            statusBanner = text
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if statusBanner == text {
                withAnimation(InkMotion.toast) {
                    statusBanner = nil
                }
            }
        }
    }

    // MARK: - Subviews

    private func browserIconButton(_ icon: String, enabled: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(enabled ? Color.primary : Color.secondary.opacity(0.4))
                .frame(width: 28, height: 26)
                .background(Color.primary.opacity(0.06), in: Circle())
        }
        .buttonStyle(.liquidGlassPress(scale: 0.90))
        .disabled(!enabled)
        .help(help)
    }

    private func bridgePill(title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.caption2.bold())
                Text(title)
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(tint.opacity(0.12), in: Capsule())
            .overlay(Capsule().strokeBorder(tint.opacity(0.22), lineWidth: 0.7))
        }
        .buttonStyle(.liquidGlassPress(scale: 0.94))
    }

    private func bottomBridgeButton(title: String, icon: String, tint: Color, prominent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption.bold())
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(prominent ? .white : tint)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(
                prominent
                ? AnyShapeStyle(tint.gradient)
                : AnyShapeStyle(tint.opacity(0.12)),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(prominent ? Color.clear : tint.opacity(0.24), lineWidth: 0.8)
            )
        }
        .buttonStyle(.liquidGlassPress(scale: 0.96, cornerRadius: 12))
    }
}
