import SwiftUI
import WebKit
import UIKit

// MARK: - Persistent Shared Doubao WebView Controller (Zero-Reload Across Mode Switches & Panel Hide/Show)

@MainActor
final class DoubaoWebController: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    static let shared = DoubaoWebController()
    static let chatURL = URL(string: "https://www.doubao.com/chat/")!

    /// Standard iPhone Safari UA so narrow panel mode reliably triggers Doubao's single-column mobile layout with zero clipping.
    private static let mobileUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
    /// Standard macOS Safari UA for full widescreen desktop layout & QR code login modal.
    private static let desktopUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_6) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    let webView: WKWebView
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var isLoading = false
    @Published var estimatedProgress: Double = 0
    @Published var isDesktopUA: Bool = false
    @Published var pageZoom: Double = 1.0

    private var hasLoadedInitialPage = false
    private var hasManualZoomOverride = false
    private var progressObserver: NSKeyValueObservation?
    private var backObserver: NSKeyValueObservation?
    private var forwardObserver: NSKeyValueObservation?
    private var loadingObserver: NSKeyValueObservation?

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.defaultWebpagePreferences.preferredContentMode = .mobile

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.allowsBackForwardNavigationGestures = true
        wv.customUserAgent = Self.mobileUA
        wv.scrollView.keyboardDismissMode = .interactive
        wv.scrollView.bounces = true
        wv.scrollView.alwaysBounceVertical = true
        wv.scrollView.isScrollEnabled = true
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
    }

    /// Loads Doubao chat lazily on first open; subsequent panel re-opens or API/Doubao switches keep exact live DOM with ZERO reload!
    func ensureLoaded(useDesktopUA: Bool, isExpanded: Bool) {
        if !hasLoadedInitialPage {
            hasLoadedInitialPage = true
            isDesktopUA = useDesktopUA
            webView.customUserAgent = useDesktopUA ? Self.desktopUA : Self.mobileUA
            webView.configuration.defaultWebpagePreferences.preferredContentMode = useDesktopUA ? .desktop : .mobile
            applyRecommendedZoom(isExpanded: isExpanded, force: true)
            webView.load(URLRequest(url: Self.chatURL))
        } else {
            if isDesktopUA != useDesktopUA {
                setDesktopUA(useDesktopUA, isExpanded: isExpanded)
            } else {
                applyRecommendedZoom(isExpanded: isExpanded, force: false)
            }
        }
    }

    func applyRecommendedZoom(isExpanded: Bool, force: Bool = false) {
        guard force || !hasManualZoomOverride else { return }
        let recommended: Double
        if isDesktopUA {
            recommended = isExpanded ? 0.95 : 0.78
        } else {
            recommended = 1.0
        }
        setPageZoom(recommended, isManual: false)
    }

    func zoomIn() {
        setPageZoom(min(1.35, (pageZoom + 0.08).roundedToHundredths), isManual: true)
    }

    func zoomOut() {
        setPageZoom(max(0.55, (pageZoom - 0.08).roundedToHundredths), isManual: true)
    }

    func resetZoom(isExpanded: Bool) {
        hasManualZoomOverride = false
        applyRecommendedZoom(isExpanded: isExpanded, force: true)
    }

    private func setPageZoom(_ value: Double, isManual: Bool) {
        let clamped = max(0.55, min(1.35, value))
        if isManual {
            hasManualZoomOverride = true
        }
        if abs(pageZoom - clamped) > 0.005 {
            pageZoom = clamped
        }
        if abs(Double(webView.pageZoom) - clamped) > 0.005 {
            webView.pageZoom = CGFloat(clamped)
        }
    }

    func reload() {
        if webView.url == nil {
            hasLoadedInitialPage = true
            webView.load(URLRequest(url: Self.chatURL))
        } else {
            webView.reload()
        }
    }

    func goHome() {
        hasLoadedInitialPage = true
        webView.load(URLRequest(url: Self.chatURL))
    }

    func goBack() {
        if webView.canGoBack { webView.goBack() }
    }

    func goForward() {
        if webView.canGoForward { webView.goForward() }
    }

    func setDesktopUA(_ desktop: Bool, isExpanded: Bool) {
        guard isDesktopUA != desktop else { return }
        isDesktopUA = desktop
        hasManualZoomOverride = false
        webView.customUserAgent = desktop ? Self.desktopUA : Self.mobileUA
        webView.configuration.defaultWebpagePreferences.preferredContentMode = desktop ? .desktop : .mobile
        applyRecommendedZoom(isExpanded: isExpanded, force: true)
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
                    self?.hasLoadedInitialPage = true
                    self?.webView.load(URLRequest(url: Self.chatURL))
                    completion()
                }
            }
        }
    }

    /// Attempts to inject prompt text directly into Doubao's active chat input box via resilient JS.
    /// Calls `completion(true)` if injected cleanly, or `completion(false)` if DOM is unavailable (caller falls back to clipboard).
    func injectPromptIntoInput(_ text: String, completion: @escaping (Bool) -> Void) {
        guard webView.window != nil else {
            completion(false)
            return
        }
        guard let encodedData = try? JSONSerialization.data(withJSONObject: [text]),
              let encodedArray = String(data: encodedData, encoding: .utf8) else {
            completion(false)
            return
        }

        let js = """
        (function() {
            try {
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
                    try {
                        target.dispatchEvent(new InputEvent('input', { bubbles: true, data: payload }));
                    } catch (e) {
                        target.dispatchEvent(new Event('input', { bubbles: true }));
                    }
                    return true;
                }
                return false;
            } catch (e) {
                return false;
            }
        })();
        """

        webView.evaluateJavaScript(js) { result, _ in
            let success = (result as? Bool) ?? ((result as? NSNumber)?.boolValue ?? false)
            Task { @MainActor in
                completion(success)
            }
        }
    }

    /// Scrapes user-highlighted selection first (if >= 2 chars), otherwise grabs the latest assistant reply from Doubao's DOM.
    func extractSelectionOrLatestReply(completion: @escaping (_ text: String?, _ fromSelection: Bool) -> Void) {
        let js = """
        (function() {
            function extractCleanMathText(rootNode) {
                const tmp = document.createElement('div');
                tmp.style.cssText = 'position:fixed; left:-99999px; top:0; white-space:pre-wrap;';
                tmp.appendChild(rootNode);
                tmp.querySelectorAll('.katex-display').forEach(el => {
                    const ann = el.querySelector('annotation[encoding="application/x-tex"]');
                    const tex = ann && ann.textContent ? ann.textContent.trim() : '';
                    if (tex) {
                        el.replaceWith(document.createTextNode('$$' + tex + '$$'));
                    }
                });
                tmp.querySelectorAll('.katex').forEach(el => {
                    const ann = el.querySelector('annotation[encoding="application/x-tex"]');
                    const tex = ann && ann.textContent ? ann.textContent.trim() : '';
                    if (tex) {
                        el.replaceWith(document.createTextNode('$' + tex + '$'));
                    }
                });
                document.body.appendChild(tmp);
                let text = '';
                try {
                    text = (tmp.innerText || tmp.textContent || '').trim();
                } finally {
                    tmp.remove();
                }
                return text.replace(/\\n{3,}/g, '\\n\\n');
            }

            const sel = window.getSelection ? window.getSelection() : null;
            const selText = (sel ? (sel.toString() || '') : '').trim();
            if (selText.length >= 2 && sel && sel.rangeCount > 0) {
                const cleaned = extractCleanMathText(sel.getRangeAt(0).cloneContents());
                return { text: cleaned || selText.replace(/\\n{3,}/g, '\\n\\n'), fromSelection: true };
            }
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
            if (candidates.length === 0) return { text: '', fromSelection: false };
            const last = candidates[candidates.length - 1];
            const cleaned = extractCleanMathText(last.cloneNode(true));
            return { text: cleaned, fromSelection: false };
        })();
        """

        webView.evaluateJavaScript(js) { result, _ in
            let dict = result as? [String: Any]
            let raw = (dict?["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let fromSel = (dict?["fromSelection"] as? Bool) ?? false
            Task { @MainActor in
                if let raw, !raw.isEmpty {
                    completion(raw, fromSel)
                } else {
                    completion(nil, false)
                }
            }
        }
    }

    // MARK: - WKUIDelegate & WKNavigationDelegate (Per-Navigation ContentMode + QR/OAuth Popups)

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
        preferences: WKWebpagePreferences,
        decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
    ) {
        preferences.preferredContentMode = isDesktopUA ? .desktop : .mobile
        preferences.allowsContentJavaScript = true
        decisionHandler(.allow, preferences)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            DiagnosticsService.log(.feature, level: .debug, source: "DoubaoWeb", "导航已取消: \(webView.url?.absoluteString ?? "nil")")
            return
        }
        DiagnosticsService.log(.error, level: .error, source: "DoubaoWeb", "网页导航失败 (\(nsError.code)): \(error.localizedDescription)")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            DiagnosticsService.log(.feature, level: .debug, source: "DoubaoWeb", "预加载导航已取消")
            return
        }
        DiagnosticsService.log(.error, level: .error, source: "DoubaoWeb", "网页加载失败 (\(nsError.code)): \(error.localizedDescription)")
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        DiagnosticsService.log(.crash, level: .error, source: "DoubaoWeb", "WKWebView WebContent 进程被系统终止（疑似内存回收），正在自动恢复豆包页面")
        let target = webView.url ?? Self.chatURL
        webView.load(URLRequest(url: target))
    }
}

private extension Double {
    var roundedToHundredths: Double {
        (self * 100.0).rounded() / 100.0
    }
}

private struct DoubaoWebViewContainer: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView {
        webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

// MARK: - Lightweight Formula Extraction Helper (Shared by Web Doubao & API Assistant)

enum AIFormulaExtractor {
    private static let mathOperators = CharacterSet(charactersIn: "=\\^_+-*/∫∑√")

    static func extract(from text: String) -> String? {
        let patterns = [
            #"\$\$([\s\S]+?)\$\$"#,
            #"\\\[([\s\S]+?)\\\]"#,
            #"\$([^\n\$]+?)\$"#,
            #"\\\(([^\n]+?)\\\)"#
        ]
        var found: [String] = []
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)

        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { continue }
            for match in regex.matches(in: text, options: [], range: fullRange) where match.numberOfRanges > 1 {
                let raw = nsText.substring(with: match.range(at: 1))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard raw.count >= 2 && raw.count <= 180 else { continue }
                if cjkCharacterCount(in: raw) > 4 && raw.rangeOfCharacter(from: mathOperators) == nil {
                    continue
                }
                let pretty = prettifyLaTeX(raw)
                if !pretty.isEmpty && !found.contains(pretty) {
                    found.append(pretty)
                    if found.count >= 3 { break }
                }
            }
            if !found.isEmpty { break }
        }

        if !found.isEmpty {
            return found.joined(separator: "\n")
        }

        // Fallback: lines containing common math symbols or equations
        let mathLines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in
                line.count >= 3 && line.count <= 120 &&
                (line.contains("=") || line.contains("∫") || line.contains("∑") || line.contains("√") || line.contains("\\frac"))
            }
            .map { prettifyLaTeX($0) }
        if !mathLines.isEmpty {
            return mathLines.prefix(3).joined(separator: "\n")
        }
        return nil
    }

    static func prettifyLaTeX(_ raw: String) -> String {
        var result = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        // Convert \frac{a}{b} -> (a)/(b), \sqrt{...} -> √(...), \vec{x} -> x⃗ iteratively for nested cases
        for _ in 0..<5 {
            let prev = result
            result = replacingRegex(#"\\frac\{([^{}]+)\}\{([^{}]+)\}"#, in: result, with: "($1)/($2)")
            result = replacingRegex(#"\\sqrt\{([^{}]+)\}"#, in: result, with: "√($1)")
            result = replacingRegex(#"\\vec\{([^{}]+)\}"#, in: result, with: "$1⃗")
            if result == prev { break }
        }

        let symbolReplacements: [(String, String)] = [
            (#"\\leftrightarrow(?![A-Za-z])"#, "↔"),
            (#"\\Rightarrow(?![A-Za-z])"#, "⇒"),
            (#"\\rightarrow(?![A-Za-z])"#, "→"),
            (#"\\leftarrow(?![A-Za-z])"#, "←"),
            (#"\\partial(?![A-Za-z])"#, "∂"),
            (#"\\approx(?![A-Za-z])"#, "≈"),
            (#"\\lambda(?![A-Za-z])"#, "λ"),
            (#"\\forall(?![A-Za-z])"#, "∀"),
            (#"\\exists(?![A-Za-z])"#, "∃"),
            (#"\\times(?![A-Za-z])"#, "×"),
            (#"\\infty(?![A-Za-z])"#, "∞"),
            (#"\\alpha(?![A-Za-z])"#, "α"),
            (#"\\theta(?![A-Za-z])"#, "θ"),
            (#"\\Delta(?![A-Za-z])"#, "Δ"),
            (#"\\sigma(?![A-Za-z])"#, "σ"),
            (#"\\omega(?![A-Za-z])"#, "ω"),
            (#"\\gamma(?![A-Za-z])"#, "γ"),
            (#"\\nabla(?![A-Za-z])"#, "∇"),
            (#"\\equiv(?![A-Za-z])"#, "≡"),
            (#"\\cdot(?![A-Za-z])"#, "·"),
            (#"\\beta(?![A-Za-z])"#, "β"),
            (#"\\prod(?![A-Za-z])"#, "∏"),
            (#"\\circ(?![A-Za-z])"#, "°"),
            (#"\\div(?![A-Za-z])"#, "÷"),
            (#"\\leq(?![A-Za-z])"#, "≤"),
            (#"\\geq(?![A-Za-z])"#, "≥"),
            (#"\\neq(?![A-Za-z])"#, "≠"),
            (#"\\int(?![A-Za-z])"#, "∫"),
            (#"\\sum(?![A-Za-z])"#, "∑"),
            (#"\\lim(?![A-Za-z])"#, "lim"),
            (#"\\sin(?![A-Za-z])"#, "sin"),
            (#"\\cos(?![A-Za-z])"#, "cos"),
            (#"\\tan(?![A-Za-z])"#, "tan"),
            (#"\\log(?![A-Za-z])"#, "log"),
            (#"\\phi(?![A-Za-z])"#, "φ"),
            (#"\\pm(?![A-Za-z])"#, "±"),
            (#"\\mp(?![A-Za-z])"#, "∓"),
            (#"\\to(?![A-Za-z])"#, "→"),
            (#"\\pi(?![A-Za-z])"#, "π"),
            (#"\\mu(?![A-Za-z])"#, "μ"),
            (#"\\le(?![A-Za-z])"#, "≤"),
            (#"\\ge(?![A-Za-z])"#, "≥"),
            (#"\\ne(?![A-Za-z])"#, "≠"),
            (#"\\ln(?![A-Za-z])"#, "ln"),
            (#"\\in(?![A-Za-z])"#, "∈")
        ]
        for (pattern, symbol) in symbolReplacements {
            result = replacingRegex(pattern, in: result, with: symbol)
        }

        // Common subscripts and superscripts
        result = result.replacingOccurrences(of: "_{0}", with: "₀")
        result = result.replacingOccurrences(of: "_{1}", with: "₁")
        result = result.replacingOccurrences(of: "_{2}", with: "₂")
        result = replacingRegex(#"_0(?![0-9])"#, in: result, with: "₀")
        result = replacingRegex(#"_1(?![0-9])"#, in: result, with: "₁")
        result = replacingRegex(#"_2(?![0-9])"#, in: result, with: "₂")
        result = result.replacingOccurrences(of: "^{2}", with: "²")
        result = result.replacingOccurrences(of: "^{3}", with: "³")
        result = result.replacingOccurrences(of: "^{-1}", with: "⁻¹")
        result = result.replacingOccurrences(of: "^{∞}", with: "^∞")
        result = replacingRegex(#"\^2(?![0-9])"#, in: result, with: "²")
        result = replacingRegex(#"\^3(?![0-9])"#, in: result, with: "³")
        result = replacingRegex(#"\^\{([^{}]+)\}"#, in: result, with: "^($1)")
        result = replacingRegex(#"_\{([^{}]+)\}"#, in: result, with: "_$1")

        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func cjkCharacterCount(in text: String) -> Int {
        var count = 0
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) || (0xF900...0xFAFF).contains(v) {
                count += 1
            }
        }
        return count
    }

    private static func replacingRegex(_ pattern: String, in text: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return text }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }
}

// MARK: - Embedded Doubao Web Assistant Panel View (Compact Chrome, 85%+ Pure Web Viewport)

struct DoubaoWebAssistantView: View {
    @ObservedObject var controller: DoubaoWebController
    @Binding var customPrompt: String
    @Binding var useDesktopUA: Bool
    let isExpanded: Bool
    let canvasContextProvider: @MainActor () async -> String
    var selectionBanner: String? = nil
    let onInsertTextToCanvas: (String) -> Void
    let onInsertMindMapToCanvas: (String) -> Void
    var onInsertFormulaToCanvas: ((String) -> Void)? = nil
    let onOpenFlashcards: ([LearnFlashcard]) -> Void
    let onSettingsChanged: () -> Void

    @State private var showPromptEditor = false
    @State private var statusBanner: String? = nil
    @State private var isReadingCanvas = false
    @State private var isConfirmingLogout = false

    var body: some View {
        VStack(spacing: 0) {
            // Compact Single-Row Browser & Control Bar (<= 34pt height)
            HStack(spacing: 5) {
                browserIconButton("chevron.left", enabled: controller.canGoBack, help: "后退") {
                    controller.goBack()
                }
                browserIconButton("chevron.right", enabled: controller.canGoForward, help: "前进") {
                    controller.goForward()
                }
                browserIconButton("arrow.clockwise", enabled: true, help: "刷新豆包页面") {
                    controller.reload()
                }
                browserIconButton("square.and.pencil", enabled: true, help: "开启新的豆包对话") {
                    controller.goHome()
                    showStatus("已新建豆包对话")
                }

                Spacer(minLength: 2)

                // Compact Webpage Zoom Pill (A- / % / A+)
                HStack(spacing: 2) {
                    Button {
                        controller.zoomOut()
                    } label: {
                        Text("A-")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                    .help("缩小网页比例")

                    Button {
                        controller.resetZoom(isExpanded: isExpanded)
                        showStatus("网页缩放已恢复自动适配（\(Int((controller.pageZoom * 100).rounded()))%）")
                    } label: {
                        Text("\(Int((controller.pageZoom * 100).rounded()))%")
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 30)
                    }
                    .buttonStyle(.plain)
                    .help("点击重置自动缩放")

                    Button {
                        controller.zoomIn()
                    } label: {
                        Text("A+")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                    .help("放大网页比例")
                }
                .padding(.horizontal, 3)
                .frame(height: 26)
                .background(Color.primary.opacity(0.065), in: Capsule())

                // Mobile (iPhone) vs Desktop (macOS) UA Switch
                Button {
                    let next = !useDesktopUA
                    useDesktopUA = next
                    controller.setDesktopUA(next, isExpanded: isExpanded)
                    onSettingsChanged()
                    showStatus(next ? "桌面版（\(Int((controller.pageZoom * 100).rounded()))%，适合宽屏与扫码）" : "移动版（iPhone 单列完整排版）")
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: useDesktopUA ? "desktopcomputer" : "iphone")
                            .font(.system(size: 10, weight: .semibold))
                        Text(useDesktopUA ? "桌面" : "移动")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 7)
                    .frame(height: 26)
                    .background(Color.primary.opacity(0.07), in: Capsule())
                }
                .buttonStyle(.liquidGlassPress)
                .help("切换移动单列排版 / 桌面完整排版")

                // Adaptation Prompt Toggle
                Button {
                    withAnimation(InkMotion.popover) { showPromptEditor.toggle() }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "wand.and.stars")
                            .font(.system(size: 10, weight: .semibold))
                        Text("适配词")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(showPromptEditor ? Color.white : Color.accentColor)
                    .padding(.horizontal, 7)
                    .frame(height: 26)
                    .background(showPromptEditor ? Color.accentColor : Color.accentColor.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.liquidGlassPress(material: .tinted))

                // Clear Login & Re-Scan QR
                Button {
                    isConfirmingLogout = true
                } label: {
                    Image(systemName: "qrcode.viewfinder")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.orange)
                        .frame(width: 26, height: 26)
                        .background(Color.orange.opacity(0.12), in: Circle())
                }
                .buttonStyle(.liquidGlassPress)
                .help("清除登录态并重新扫码登录")
            }
            .padding(.horizontal, 10)
            .frame(height: 34)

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
                        .frame(height: 84)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .onChange(of: customPrompt) { _, _ in
                            onSettingsChanged()
                        }

                    HStack(spacing: 8) {
                        Button {
                            sendAdaptationPrompt()
                            withAnimation(InkMotion.popover) { showPromptEditor = false }
                        } label: {
                            Label("一键填入豆包输入框", systemImage: "paperplane.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(Color.accentColor.gradient, in: Capsule())
                        }
                        .buttonStyle(.liquidGlassPress(material: .tinted))

                        Button {
                            UIPasteboard.general.string = customPrompt
                            showStatus("已复制适配提示词到剪贴板")
                        } label: {
                            Label("复制", systemImage: "doc.on.doc")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Color.primary.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.liquidGlassPress)
                    }
                }
                .padding(10)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, 10)
                .padding(.bottom, 5)
                .transition(.inkMaterialize(anchor: .top))
            }

            // Loading progress hairline
            if controller.isLoading {
                ProgressView(value: max(0.08, controller.estimatedProgress))
                    .progressViewStyle(.linear)
                    .tint(Color.accentColor)
                    .frame(height: 2)
                    .padding(.horizontal, 10)
            }

            // Persistent WKWebView (82%+ vertical viewport area!)
            ZStack(alignment: .bottom) {
                DoubaoWebViewContainer(webView: controller.webView)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
                    )
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)

                if let banner = statusBanner {
                    Text(banner)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.78), in: Capsule())
                        .padding(.bottom, 10)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Compact Single-Row Bidirectional Capsule Action Bar (~42pt total)
            HStack(spacing: 6) {
                // Canvas -> Doubao Quick Send Menu
                Menu {
                    Button {
                        sendCanvasContent(prefix: "以下是我在 InkNote 画布中的笔记内容，请结合它回答我：")
                    } label: {
                        Label(selectionBanner != nil ? "发送套索选区" : "发送画布内容", systemImage: "doc.text.viewfinder")
                    }
                    Button {
                        sendAdaptationPrompt()
                    } label: {
                        Label("发送 InkNote 适配提示词", systemImage: "sparkles")
                    }
                    Divider()
                    Button {
                        sendCanvasContent(prefix: "请帮我详细讲解以下画布题目（按「思路拆解 → 关键步骤 → 最终结论/易错点」输出，公式用标准 LaTeX）：")
                    } label: {
                        Label("讲解画布题目", systemImage: "lightbulb.fill")
                    }
                    Button {
                        sendCanvasContent(prefix: "请帮我提炼并总结以下画布笔记的核心要点（分条简洁输出，方便贴回画布）：")
                    } label: {
                        Label("总结画布笔记", systemImage: "list.bullet.rectangle")
                    }
                    Button {
                        sendCanvasContent(prefix: "请将以下笔记整理成思维导图，严格只使用 `# 主题` / `## 分支` / `- 要点` 的纯 Markdown 层级结构：")
                    } label: {
                        Label("指令：生成思维导图", systemImage: "point.3.connected.trianglepath.dotted")
                    }
                    Button {
                        sendCanvasContent(prefix: "请基于以下笔记制作 5-8 张复习抽背闪卡，严格按 `Q: 问题` 换行 `A: 简洁答案` 的格式输出：")
                    } label: {
                        Label("指令：生成复习闪卡", systemImage: "rectangle.on.rectangle.angled")
                    }
                } label: {
                    compactCapsuleLabel(
                        title: selectionBanner != nil ? "发选区" : "发画布",
                        icon: isReadingCanvas ? "hourglass" : "arrow.up.doc.fill",
                        tint: .indigo,
                        prominent: false
                    )
                }
                .tint(.indigo)

                // Doubao -> Canvas Textbox (grabs highlighted selection first, else latest reply, else clipboard)
                Button {
                    grabReplyOrClipboard { text, fromSelection in
                        onInsertTextToCanvas(text)
                        showStatus(fromSelection ? "已将网页划选内容插入画布" : "已将豆包回复插入画布文本框")
                    }
                } label: {
                    compactCapsuleLabel(title: "抓取→画布", icon: "arrow.down.doc.fill", tint: .accentColor, prominent: true)
                }
                .buttonStyle(.liquidGlassPress(material: .tinted))

                // Doubao -> Mind Map
                Button {
                    grabReplyOrClipboard { text, _ in
                        onInsertMindMapToCanvas(text)
                        showStatus("已按 Markdown 结构生成画布思维导图")
                    }
                } label: {
                    compactCapsuleLabel(title: "转导图", icon: "point.3.connected.trianglepath.dotted", tint: .green, prominent: false)
                }
                .buttonStyle(.liquidGlassPress(material: .tinted))

                // Doubao -> Flashcards
                Button {
                    grabReplyOrClipboard { text, _ in
                        let cards = LearnFlashcard.parse(from: text)
                        if !cards.isEmpty {
                            onOpenFlashcards(cards)
                            showStatus("已解析 \(cards.count) 张复习闪卡")
                        } else {
                            showStatus("未检测到 Q:/A: 格式，可在「发画布」中选择生成闪卡")
                        }
                    }
                } label: {
                    compactCapsuleLabel(title: "闪卡", icon: "rectangle.on.rectangle.angled", tint: .purple, prominent: false)
                }
                .buttonStyle(.liquidGlassPress(material: .tinted))

                // Smart Formula & 100%-Reliable Clipboard Fallback Menu
                Menu {
                    if let onInsertFormulaToCanvas {
                        Button {
                            grabReplyOrClipboard { text, _ in
                                if let formula = AIFormulaExtractor.extract(from: text) {
                                    onInsertFormulaToCanvas(formula)
                                    showStatus("已提取公式并插入画布公式卡片")
                                } else {
                                    showStatus("未检测到数学公式，可先让豆包输出 LaTeX 公式")
                                }
                            }
                        } label: {
                            Label("提取公式 → 画布公式卡片", systemImage: "function")
                        }
                        Divider()
                    }
                    Button {
                        if let clip = cleanedClipboardText() {
                            onInsertTextToCanvas(clip)
                            showStatus("已从剪贴板插入画布文本框")
                        } else {
                            showStatus("剪贴板为空，请先点豆包复制按钮")
                        }
                    } label: {
                        Label("剪贴板 → 画布文本框", systemImage: "doc.on.clipboard")
                    }
                    Button {
                        if let clip = cleanedClipboardText() {
                            onInsertMindMapToCanvas(clip)
                            showStatus("已从剪贴板生成思维导图")
                        } else {
                            showStatus("剪贴板为空，请先点豆包复制按钮")
                        }
                    } label: {
                        Label("剪贴板 → 思维导图", systemImage: "point.3.connected.trianglepath.dotted")
                    }
                    if let onInsertFormulaToCanvas {
                        Button {
                            if let clip = cleanedClipboardText() {
                                let formula = AIFormulaExtractor.extract(from: clip) ?? clip
                                onInsertFormulaToCanvas(formula)
                                showStatus("已从剪贴板插入公式卡片")
                            } else {
                                showStatus("剪贴板为空")
                            }
                        } label: {
                            Label("剪贴板 → 公式卡片", systemImage: "x.squareroot")
                        }
                    }
                    Button {
                        if let clip = cleanedClipboardText() {
                            let cards = LearnFlashcard.parse(from: clip)
                            if !cards.isEmpty {
                                onOpenFlashcards(cards)
                                showStatus("已从剪贴板解析 \(cards.count) 张闪卡")
                            } else {
                                showStatus("剪贴板中未检测到 Q:/A: 格式")
                            }
                        } else {
                            showStatus("剪贴板为空")
                        }
                    } label: {
                        Label("剪贴板 → 复习闪卡", systemImage: "rectangle.on.rectangle.angled")
                    }
                    Divider()
                    Button {
                        UIPasteboard.general.string = customPrompt
                        showStatus("已复制 InkNote 适配提示词")
                    } label: {
                        Label("复制适配提示词", systemImage: "wand.and.stars")
                    }
                } label: {
                    Image(systemName: "doc.on.clipboard")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 32, height: 32)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .tint(.primary)
                .help("公式提取与剪贴板一键导入菜单")
            }
            .padding(.horizontal, 10)
            .padding(.top, 4)
            .padding(.bottom, 8)
        }
        .onAppear {
            controller.ensureLoaded(useDesktopUA: useDesktopUA, isExpanded: isExpanded)
        }
        .onChange(of: isExpanded) { _, expanded in
            controller.applyRecommendedZoom(isExpanded: expanded, force: false)
        }
        .onChange(of: useDesktopUA) { _, desktop in
            controller.setDesktopUA(desktop, isExpanded: isExpanded)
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

    @MainActor
    private func sendAdaptationPrompt() {
        let text = customPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 80_000_000)
            controller.injectPromptIntoInput(text) { injected in
                if injected {
                    showStatus("已填入 InkNote 适配提示词，点发送即可生效")
                } else {
                    UIPasteboard.general.string = text
                    showStatus("已复制适配提示词，请在豆包输入框粘贴发送")
                }
            }
        }
    }

    @MainActor
    private func sendCanvasContent(prefix: String) {
        guard !isReadingCanvas else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard !isReadingCanvas else { return }
            isReadingCanvas = true
            let sourceText: String
            if let sel = selectionBanner?.trimmingCharacters(in: .whitespacesAndNewlines), !sel.isEmpty {
                sourceText = sel
            } else {
                sourceText = await canvasContextProvider()
            }
            isReadingCanvas = false
            let trimmed = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
            let composed = trimmed.isEmpty
                ? prefix
                : "\(prefix)\n\n---\n\(trimmed)"
            controller.injectPromptIntoInput(composed) { injected in
                DiagnosticsService.log(
                    .feature,
                    level: .info,
                    source: "DoubaoWeb",
                    "发送画布内容到豆包 | 原文 \(trimmed.count) 字 | 结果: \(injected ? "JS 自动填入成功" : "回退剪贴板复制")"
                )
                if injected {
                    showStatus("已将画布内容填入豆包输入框")
                } else {
                    UIPasteboard.general.string = composed
                    showStatus("已复制画布内容与指令，请在豆包输入框粘贴")
                }
            }
        }
    }

    private func grabReplyOrClipboard(_ onText: @escaping (_ text: String, _ fromSelection: Bool) -> Void) {
        controller.extractSelectionOrLatestReply { scraped, fromSelection in
            if let scraped, !scraped.isEmpty {
                DiagnosticsService.log(.feature, level: .info, source: "DoubaoWeb", "抓取豆包回复成功 | 来源: \(fromSelection ? "网页划选" : "最新回复") | \(scraped.count) 字")
                onText(scraped, fromSelection)
            } else if let clip = cleanedClipboardText() {
                DiagnosticsService.log(.feature, level: .info, source: "DoubaoWeb", "网页未抓取到回复，回退使用剪贴板 (\(clip.count) 字)")
                onText(clip, false)
            } else {
                DiagnosticsService.log(.error, level: .warn, source: "DoubaoWeb", "抓取豆包回复失败且剪贴板为空")
                showStatus("未抓到回复，可划选网页文字或点豆包复制后用剪贴板导入")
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
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(enabled ? Color.primary : Color.secondary.opacity(0.38))
                .frame(width: 26, height: 26)
                .background(Color.primary.opacity(0.06), in: Circle())
        }
        .buttonStyle(.liquidGlassPress)
        .disabled(!enabled)
        .help(help)
    }

    private func compactCapsuleLabel(title: String, icon: String, tint: Color, prominent: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .bold))
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .foregroundStyle(prominent ? .white : tint)
        .frame(maxWidth: .infinity)
        .frame(height: 32)
        .padding(.horizontal, 6)
        .background(
            prominent
            ? AnyShapeStyle(tint.gradient)
            : AnyShapeStyle(tint.opacity(0.12)),
            in: Capsule()
        )
        .overlay(
            Capsule()
                .strokeBorder(prominent ? Color.clear : tint.opacity(0.24), lineWidth: 0.8)
        )
    }
}
