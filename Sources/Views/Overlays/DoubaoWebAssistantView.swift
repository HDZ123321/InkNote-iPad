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
    @Published var isGeneratingReply: Bool = false
    @Published var replyReadyCount: Int = 0
    @Published var backendStatus: DoubaoBackendStatus = .idle
    @Published var bridgeMessages: [AIMessage] = []
    @Published var hasSentSessionAdaptation: Bool = false
    @Published var isDeepThinkEnabled: Bool = false
    @Published var isWebSearchEnabled: Bool = false
    var activeBridgeDraftId: UUID? = nil
    var isStreamingBridgeTurn: Bool = false
    var isPanelActive: Bool = true
    var processTerminationEpoch: UInt64 = 0

    private var hasLoadedInitialPage = false
    private var hasManualZoomOverride = false
    private var activeOwnerID: UUID? = nil
    private var needsReloadOnAppear = false
    private var terminationTimestamps: [Date] = []
    private var progressObserver: NSKeyValueObservation?
    private var backObserver: NSKeyValueObservation?
    private var forwardObserver: NSKeyValueObservation?
    private var loadingObserver: NSKeyValueObservation?
    private var replyWatchTask: Task<Void, Never>?
    private var replyWatchGenerationID: UInt64 = 0
    private var imageInjectTask: Task<Void, Never>?
    private var imageInjectGenerationID: UInt64 = 0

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

        progressObserver = wv.observe(\.estimatedProgress, options: [.new]) { [weak self] _, change in
            let newVal = change.newValue ?? 0
            Task { @MainActor in self?.estimatedProgress = newVal }
        }
        backObserver = wv.observe(\.canGoBack, options: [.new]) { [weak self] _, change in
            let newVal = change.newValue ?? false
            Task { @MainActor in self?.canGoBack = newVal }
        }
        forwardObserver = wv.observe(\.canGoForward, options: [.new]) { [weak self] _, change in
            let newVal = change.newValue ?? false
            Task { @MainActor in self?.canGoForward = newVal }
        }
        loadingObserver = wv.observe(\.isLoading, options: [.new]) { [weak self] _, change in
            let newVal = change.newValue ?? false
            Task { @MainActor in
                guard let self else { return }
                self.isLoading = newVal
                if newVal && !self.isStreamingBridgeTurn {
                    self.backendStatus = .loading
                } else if !newVal && !self.isStreamingBridgeTurn {
                    self.refreshBackendStatus()
                }
            }
        }
    }

    private var validReloadURL: URL {
        if let current = webView.url,
           let scheme = current.scheme?.lowercased(),
           (scheme == "http" || scheme == "https"),
           current.absoluteString.lowercased() != "about:blank" {
            return current
        }
        return Self.chatURL
    }

    func claimPanelActivity(ownerID: UUID, active: Bool) {
        if active {
            activeOwnerID = ownerID
            isPanelActive = true
            if needsReloadOnAppear {
                needsReloadOnAppear = false
                webView.load(URLRequest(url: validReloadURL))
            }
        } else if activeOwnerID == ownerID {
            isPanelActive = false
            stopWatchingReplyCompletion()
            webView.pauseAllMediaPlayback(completionHandler: nil)
        }
    }

    func releasePanelActivity(ownerID: UUID) {
        guard activeOwnerID == ownerID else { return }
        activeOwnerID = nil
        isPanelActive = false
        stopWatchingReplyCompletion()
        webView.pauseAllMediaPlayback(completionHandler: nil)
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
        stopWatchingReplyCompletion()
        if webView.url == nil || webView.url?.absoluteString.lowercased() == "about:blank" {
            hasLoadedInitialPage = true
            webView.load(URLRequest(url: Self.chatURL))
        } else {
            webView.reload()
        }
    }

    func goHome() {
        stopWatchingReplyCompletion()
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
        stopWatchingReplyCompletion()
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
        stopWatchingReplyCompletion()
        let store = WKWebsiteDataStore.default()
        let allTypes = WKWebsiteDataStore.allWebsiteDataTypes()
        let domainKeywords = [
            "doubao", "bytedance", "volc", "zijie", "snssdk",
            "douyin", "toutiao", "byte", "pstatp", "bdurl", "iesdouyin"
        ]
        URLCache.shared.removeAllCachedResponses()
        store.httpCookieStore.getAllCookies { cookies in
            let group = DispatchGroup()
            for cookie in cookies {
                let domain = cookie.domain.lowercased()
                if domainKeywords.contains(where: { domain.contains($0) }) {
                    group.enter()
                    store.httpCookieStore.delete(cookie) {
                        group.leave()
                    }
                }
            }
            group.notify(queue: .main) { [weak self] in
                store.fetchDataRecords(ofTypes: allTypes) { [weak self] records in
                    let doubaoRecords = records.filter { rec in
                        let name = rec.displayName.lowercased()
                        return domainKeywords.contains(where: { name.contains($0) })
                    }
                    store.removeData(ofTypes: allTypes, for: doubaoRecords) {
                        Task { @MainActor in
                            self?.needsReloadOnAppear = false
                            self?.hasLoadedInitialPage = true
                            self?.hasSentSessionAdaptation = false
                            self?.bridgeMessages.removeAll()
                            self?.backendStatus = .loading
                            self?.webView.load(URLRequest(url: Self.chatURL))
                            completion()
                        }
                    }
                }
            }
        }
    }

    struct ScrapeResult {
        let text: String?
        let fromSelection: Bool
        let reason: String
        let matchedSelector: String?
    }

    private static func parseJSBool(_ result: Any?) -> Bool {
        if let boolVal = result as? Bool { return boolVal }
        if let numVal = result as? NSNumber { return numVal.boolValue }
        if let strVal = result as? String {
            let lower = strVal.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return lower == "true" || lower == "1"
        }
        return false
    }

    private struct SendButtonAttempt {
        let clicked: Bool
        let reason: String
        let selector: String?
    }

    /// Attempts to inject prompt text directly into Doubao's active chat input box via resilient JS
    /// (supporting textarea/input native value setters and contenteditable editors with execCommand + Range + ClipboardEvent fallbacks).
    /// When `autoSend == true`, verifies text is present and clicks Doubao's visible, enabled send button after a short settle.
    func injectPromptIntoInput(
        _ text: String,
        autoSend: Bool = false,
        sendRetryAttempts: Int = 1,
        completion: @escaping (_ injected: Bool, _ sent: Bool) -> Void
    ) {
        guard webView.window != nil else {
            DiagnosticsService.log(
                .feature,
                level: .warn,
                source: "DoubaoWeb",
                "injectPromptIntoInput 跳过 | webView 不在窗口中 | injected=false | sent=false | autoSend=\(autoSend)"
            )
            completion(false, false)
            return
        }
        guard let encodedData = try? JSONSerialization.data(withJSONObject: [text]),
              let encodedArray = String(data: encodedData, encoding: .utf8) else {
            DiagnosticsService.log(
                .error,
                level: .warn,
                source: "DoubaoWeb",
                "injectPromptIntoInput JSON 序列化失败 | injected=false | sent=false | autoSend=\(autoSend)"
            )
            completion(false, false)
            return
        }

        let js = """
        (function() {
            try {
                const payload = (\(encodedArray))[0];
                function isVisible(el) {
                    if (!el) return false;
                    const style = window.getComputedStyle(el);
                    if (style.display === 'none' || style.visibility === 'hidden' || parseFloat(style.opacity || '1') < 0.05) return false;
                    const r = el.getBoundingClientRect();
                    return r.width > 30 && r.height > 16;
                }
                function readComposerText(el) {
                    if (!el) return '';
                    if (el.tagName === 'TEXTAREA' || el.tagName === 'INPUT') {
                        return (el.value || '').trim();
                    }
                    return (el.innerText || el.textContent || '').trim();
                }
                const selectors = [
                    'textarea[data-testid*="chat_input"]',
                    'textarea[data-testid*="input"]',
                    'textarea[placeholder*="发消息"]',
                    'textarea[placeholder*="问"]',
                    'textarea[placeholder*="输入"]',
                    '[data-testid*="chat_input"] [contenteditable="true"]',
                    '[class*="input-box"] [contenteditable="true"]',
                    '[class*="composer"] [contenteditable="true"]',
                    '[contenteditable="true"][role="textbox"]',
                    '.ProseMirror[contenteditable="true"]',
                    'textarea',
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
                    try {
                        target.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'insertText', data: payload }));
                    } catch (e) {
                        target.dispatchEvent(new Event('input', { bubbles: true }));
                    }
                    target.dispatchEvent(new Event('change', { bubbles: true }));
                    return readComposerText(target).length > 0;
                }

                if (target.isContentEditable) {
                    let usedNativeInput = false;
                    // Strategy 1: Select all + execCommand('insertText') (emits native InputEvent automatically)
                    try {
                        const sel = window.getSelection();
                        const range = document.createRange();
                        range.selectNodeContents(target);
                        sel.removeAllRanges();
                        sel.addRange(range);
                        const ok = document.execCommand('insertText', false, payload);
                        if (ok && readComposerText(target).length > 0) {
                            usedNativeInput = true;
                        }
                    } catch (e) {}

                    // Strategy 2: Range insertion fallback if execCommand did not populate text
                    if (!usedNativeInput && readComposerText(target).length === 0) {
                        try {
                            const sel = window.getSelection();
                            const range = document.createRange();
                            range.selectNodeContents(target);
                            range.deleteContents();
                            const textNode = document.createTextNode(payload);
                            range.insertNode(textNode);
                            range.setStartAfter(textNode);
                            range.collapse(true);
                            sel.removeAllRanges();
                            sel.addRange(range);
                        } catch (e) {
                            target.innerText = payload;
                        }
                    }

                    // Strategy 3: Synthetic ClipboardEvent paste fallback for custom Slate/Lexical/ProseMirror editors
                    if (!usedNativeInput && readComposerText(target).length === 0 && typeof DataTransfer !== 'undefined' && typeof ClipboardEvent !== 'undefined') {
                        try {
                            const dt = new DataTransfer();
                            dt.setData('text/plain', payload);
                            const pasteEvt = new ClipboardEvent('paste', { bubbles: true, cancelable: true, clipboardData: dt });
                            target.dispatchEvent(pasteEvt);
                            if (readComposerText(target).length > 0) {
                                usedNativeInput = true;
                            }
                        } catch (e) {}
                    }

                    if (readComposerText(target).length === 0) {
                        target.textContent = payload;
                    }

                    if (!usedNativeInput) {
                        try {
                            target.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'insertText', data: payload }));
                        } catch (e) {
                            target.dispatchEvent(new Event('input', { bubbles: true }));
                        }
                        target.dispatchEvent(new Event('change', { bubbles: true }));
                    }
                    return readComposerText(target).length > 0;
                }
                return false;
            } catch (e) {
                return false;
            }
        })();
        """

        webView.evaluateJavaScript(js) { [weak self] result, error in
            let injected = Self.parseJSBool(result)
            let errSummary = error?.localizedDescription
            Task { @MainActor in
                guard injected, autoSend, let self else {
                    DiagnosticsService.log(
                        .feature,
                        level: (error != nil || !injected) ? .warn : .info,
                        source: "DoubaoWeb",
                        "injectPromptIntoInput 完成 | injected=\(injected) | sent=false | autoSend=\(autoSend) | 字符数 \(text.count)\(errSummary.map { " | err=\($0)" } ?? "")"
                    )
                    completion(injected, false)
                    return
                }
                // Short 150ms settle so React/Vue composer state enables the send button cleanly;
                // when an image was just attached, retry cleanly until upload finishes and send enables.
                try? await Task.sleep(nanoseconds: 150_000_000)
                let maxRetries = max(1, sendRetryAttempts)
                self.attemptSendWithRetries(remaining: maxRetries, textLength: text.count) { sent in
                    completion(true, sent)
                }
            }
        }
    }

    private func attemptSendWithRetries(
        remaining: Int,
        textLength: Int,
        completion: @escaping (_ sent: Bool) -> Void
    ) {
        guard isPanelActive, webView.window != nil else {
            completion(false)
            return
        }
        clickDoubaoSendButton { [weak self] attempt in
            if attempt.clicked {
                DiagnosticsService.log(
                    .feature,
                    level: .info,
                    source: "DoubaoWeb",
                    "injectPromptIntoInput 完成 | injected=true | sent=true | autoSend=true | 字符数 \(textLength) | selector=\(attempt.selector ?? "unknown")"
                )
                completion(true)
                return
            }
            let shouldRetry = (attempt.reason == "send_button_disabled" || attempt.reason == "no_safe_send_button")
            if shouldRetry, remaining > 1, let self {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 340_000_000)
                    self.attemptSendWithRetries(remaining: remaining - 1, textLength: textLength, completion: completion)
                }
            } else {
                DiagnosticsService.log(
                    .feature,
                    level: .warn,
                    source: "DoubaoWeb",
                    "injectPromptIntoInput 完成（未触发发送）| injected=true | sent=false | autoSend=true | reason=\(attempt.reason) | selector=\(attempt.selector ?? "none")"
                )
                completion(false)
            }
        }
    }

    /// Encodes a canvas/lasso snapshot as a JPEG `File` and attempts to attach it directly into Doubao's
    /// web composer via composer-scoped `<input type="file">` / synthetic `paste` event; falls back to `UIPasteboard` ONLY if direct injection fails.
    func injectImageIntoInput(
        _ image: UIImage,
        promptText: String?,
        autoSend: Bool = false,
        completion: @escaping (_ imageAttached: Bool, _ promptInjected: Bool, _ sent: Bool) -> Void
    ) {
        guard webView.window != nil,
              let dataURL = AIService.encodeImageAsJPEGDataURL(image, maxDimension: 1400, quality: 0.82),
              let commaIdx = dataURL.firstIndex(of: ",") else {
            UIPasteboard.general.image = image
            completion(false, false, false)
            return
        }
        let base64Body = String(dataURL[dataURL.index(after: commaIdx)...])
        guard let b64Data = try? JSONSerialization.data(withJSONObject: [base64Body]),
              let b64Array = String(data: b64Data, encoding: .utf8) else {
            UIPasteboard.general.image = image
            completion(false, false, false)
            return
        }

        imageInjectTask?.cancel()
        imageInjectGenerationID &+= 1
        let injectGen = imageInjectGenerationID

        let jsFileInput = """
        (function() {
            try {
                var b64 = (\(b64Array))[0];
                var bin = atob(b64);
                var len = bin.length;
                var bytes = new Uint8Array(len);
                for (var i = 0; i < len; i++) { bytes[i] = bin.charCodeAt(i); }
                var file = new File([bytes], 'inknote-canvas.jpg', { type: 'image/jpeg', lastModified: Date.now() });

                function makeDT() {
                    if (typeof DataTransfer === 'undefined') return null;
                    var dt = new DataTransfer();
                    dt.items.add(file);
                    return dt;
                }

                function isVis(el) {
                    if (!el) return false;
                    var s = window.getComputedStyle(el);
                    if (s.display === 'none' || s.visibility === 'hidden' || parseFloat(s.opacity || '1') < 0.05) return false;
                    var r = el.getBoundingClientRect();
                    return r.width > 30 && r.height > 16;
                }
                var composers = Array.from(document.querySelectorAll('textarea:not([disabled]), [contenteditable="true"][role="textbox"], div[contenteditable="true"]')).filter(isVis);
                var composer = composers.length > 0 ? composers[composers.length - 1] : null;
                var composerRect = composer ? composer.getBoundingClientRect() : null;

                var fileInputs = Array.from(document.querySelectorAll('input[type="file"]')).filter(function(inp) {
                    if (inp.disabled) return false;
                    if (inp.closest('nav, header, aside')) return false;
                    var acc = (inp.getAttribute('accept') || '').toLowerCase();
                    return !acc || acc.indexOf('image') !== -1 || acc.indexOf('*') !== -1 || acc.indexOf('.jpg') !== -1 || acc.indexOf('.png') !== -1;
                });
                if (composer && fileInputs.length > 1) {
                    var composerBox = composer.closest('[class*="input"], [class*="composer"], form') || composer.parentElement;
                    fileInputs.sort(function(a, b) {
                        var aIn = (composerBox && composerBox.contains(a)) ? 0 : 1;
                        var bIn = (composerBox && composerBox.contains(b)) ? 0 : 1;
                        if (aIn !== bIn) return aIn - bIn;
                        var ra = a.getBoundingClientRect();
                        var rb = b.getBoundingClientRect();
                        var da = composerRect ? Math.abs(ra.top - composerRect.top) : 0;
                        var db = composerRect ? Math.abs(rb.top - composerRect.top) : 0;
                        return da - db;
                    });
                }
                for (var k = 0; k < fileInputs.length; k++) {
                    var dt1 = makeDT();
                    if (dt1) {
                        try {
                            fileInputs[k].files = dt1.files;
                            fileInputs[k].dispatchEvent(new Event('input', { bubbles: true }));
                            fileInputs[k].dispatchEvent(new Event('change', { bubbles: true }));
                            return 'file_input';
                        } catch (e1) {}
                    }
                }
                return 'none';
            } catch (err) {
                return 'error:' + String(err);
            }
        })();
        """

        let jsPasteOrDrop = """
        (function(strategy) {
            try {
                var b64 = (\(b64Array))[0];
                var bin = atob(b64);
                var len = bin.length;
                var bytes = new Uint8Array(len);
                for (var i = 0; i < len; i++) { bytes[i] = bin.charCodeAt(i); }
                var file = new File([bytes], 'inknote-canvas.jpg', { type: 'image/jpeg', lastModified: Date.now() });
                if (typeof DataTransfer === 'undefined') return 'none';
                var dt = new DataTransfer();
                dt.items.add(file);

                function isVis(el) {
                    if (!el) return false;
                    var s = window.getComputedStyle(el);
                    if (s.display === 'none' || s.visibility === 'hidden' || parseFloat(s.opacity || '1') < 0.05) return false;
                    var r = el.getBoundingClientRect();
                    return r.width > 30 && r.height > 16;
                }
                var composers = Array.from(document.querySelectorAll('textarea:not([disabled]), [contenteditable="true"][role="textbox"], div[contenteditable="true"]')).filter(isVis);
                var composer = composers.length > 0 ? composers[composers.length - 1] : null;
                if (!composer) return 'none';
                composer.focus();

                if (strategy === 'paste') {
                    try {
                        var pasteEvt = (typeof ClipboardEvent === 'function')
                            ? new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true })
                            : new Event('paste', { bubbles: true, cancelable: true });
                        if (!pasteEvt.clipboardData) {
                            Object.defineProperty(pasteEvt, 'clipboardData', { value: dt, enumerable: true });
                        }
                        composer.dispatchEvent(pasteEvt);
                        return 'paste_event';
                    } catch (e2) { return 'none'; }
                }
                if (strategy === 'drop') {
                    var target = composer.closest('[class*="input"], [class*="composer"], form') || composer;
                    try {
                        ['dragenter', 'dragover', 'drop'].forEach(function(type) {
                            var evt = (typeof DragEvent === 'function')
                                ? new DragEvent(type, { dataTransfer: dt, bubbles: true, cancelable: true })
                                : new Event(type, { bubbles: true, cancelable: true });
                            if (!evt.dataTransfer) {
                                Object.defineProperty(evt, 'dataTransfer', { value: dt, enumerable: true });
                            }
                            target.dispatchEvent(evt);
                        });
                        return 'drop_event';
                    } catch (e3) { return 'none'; }
                }
                return 'none';
            } catch (err) {
                return 'error:' + String(err);
            }
        })
        """

        imageInjectTask = Task { @MainActor [weak self] in
            guard let self else {
                completion(false, false, false)
                return
            }

            @MainActor
            func evalString(_ script: String) async -> String {
                await withCheckedContinuation { cont in
                    self.webView.evaluateJavaScript(script) { res, _ in
                        let s = (res as? String) ?? "none"
                        Task { @MainActor in cont.resume(returning: s) }
                    }
                }
            }

            // Tier 1: composer-scoped <input type="file"> + real preview verification
            var verifiedAttached = false
            let r1 = await evalString(jsFileInput)
            guard !Task.isCancelled, self.imageInjectGenerationID == injectGen, self.webView.window != nil else {
                completion(false, false, false)
                return
            }
            if r1 == "file_input" {
                verifiedAttached = await self.waitForComposerImagePreview(maxAttempts: 12)
            }

            // Tier 2: synthetic ClipboardEvent('paste') fallback if file_input didn't produce a preview
            if !verifiedAttached {
                guard !Task.isCancelled, self.imageInjectGenerationID == injectGen, self.webView.window != nil else {
                    completion(false, false, false)
                    return
                }
                let r2 = await evalString("(\(jsPasteOrDrop))('paste');")
                if r2 == "paste_event" {
                    verifiedAttached = await self.waitForComposerImagePreview(maxAttempts: 10)
                }
            }

            // Tier 3: synthetic DragEvent('drop') fallback on composer box
            if !verifiedAttached {
                guard !Task.isCancelled, self.imageInjectGenerationID == injectGen, self.webView.window != nil else {
                    completion(false, false, false)
                    return
                }
                let r3 = await evalString("(\(jsPasteOrDrop))('drop');")
                if r3 == "drop_event" {
                    verifiedAttached = await self.waitForComposerImagePreview(maxAttempts: 8)
                }
            }

            guard !Task.isCancelled, self.imageInjectGenerationID == injectGen, self.webView.window != nil else {
                completion(false, false, false)
                return
            }

            if !verifiedAttached {
                // Never silently send bare text without the screenshot! Put image in clipboard so user can paste cleanly.
                UIPasteboard.general.image = image
                completion(false, false, false)
                return
            }

            let cleanPrompt = promptText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !cleanPrompt.isEmpty else {
                completion(true, false, false)
                return
            }

            self.injectPromptIntoInput(
                cleanPrompt,
                autoSend: autoSend,
                sendRetryAttempts: autoSend ? 14 : 1
            ) { injected, sent in
                completion(true, injected, sent)
            }
        }
    }

    func cancelPendingImageInjection() {
        imageInjectGenerationID &+= 1
        imageInjectTask?.cancel()
        imageInjectTask = nil
    }

    private func waitForComposerImagePreview(maxAttempts: Int) async -> Bool {
        // Strictly match real uploaded image previews (blob:/data:/upload-preview, NEVER avatars or tiny http icons)
        // AND verify no active upload spinner/loading indicator remains before returning true.
        let probeJS = """
        (function() {
            try {
                const comps = Array.from(document.querySelectorAll('textarea, [contenteditable="true"]'));
                const comp = comps.length > 0 ? comps[comps.length - 1] : null;
                if (!comp) return false;
                let box = comp.parentElement;
                for (let d = 0; d < 7 && box && box !== document.body && box.tagName !== 'MAIN'; d++) {
                    if (box.querySelector('[data-testid*="receive_message"], [class*="message-list"]')) break;
                    const previews = Array.from(box.querySelectorAll('img[src^="blob:"], img[src^="data:"], [class*="image-preview"], [class*="upload-preview"], [class*="file-preview"], [data-testid*="attachment"]'))
                        .filter(el => {
                            const r = el.getBoundingClientRect();
                            return r.width >= 24 && r.height >= 24;
                        });
                    if (previews.length > 0) {
                        const uploading = box.querySelector('[class*="uploading"], [class*="loading-spinner"], [class*="progress-bar"], [aria-busy="true"]');
                        if (!uploading) return true;
                        return false;
                    }
                    box = box.parentElement;
                }
                return false;
            } catch (e) { return false; }
        })();
        """
        for _ in 0..<maxAttempts {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, webView.window != nil else { return false }
            let ready: Bool = await withCheckedContinuation { cont in
                webView.evaluateJavaScript(probeJS) { res, _ in
                    let ok = Self.parseJSBool(res)
                    Task { @MainActor in cont.resume(returning: ok) }
                }
            }
            if ready {
                // Brief settle so Doubao enables its send button cleanly after preview upload completes
                try? await Task.sleep(nanoseconds: 280_000_000)
                return true
            }
        }
        return false
    }

    private func clickDoubaoSendButton(completion: @escaping (SendButtonAttempt) -> Void) {
        guard webView.window != nil else {
            completion(SendButtonAttempt(clicked: false, reason: "webview_inactive", selector: nil))
            return
        }
        let js = """
        (function() {
            try {
                function isVisible(el) {
                    if (!el) return false;
                    const style = window.getComputedStyle(el);
                    if (style.display === 'none' || style.visibility === 'hidden' || parseFloat(style.opacity || '1') < 0.15) return false;
                    const r = el.getBoundingClientRect();
                    return r.width >= 18 && r.height >= 18 && r.bottom > 0 && r.top < window.innerHeight + 20;
                }
                function isEnabled(el) {
                    if (!el) return false;
                    if (el.disabled) return false;
                    if (el.getAttribute('disabled') !== null) return false;
                    if ((el.getAttribute('aria-disabled') || '').toLowerCase() === 'true') return false;
                    if ((el.getAttribute('data-disabled') || '').toLowerCase() === 'true') return false;
                    if (el.closest('[disabled], [aria-disabled="true"]')) return false;
                    const style = window.getComputedStyle(el);
                    if (style.pointerEvents === 'none') return false;
                    if (parseFloat(style.opacity || '1') < 0.45) return false;
                    const cls = (typeof el.className === 'string' ? el.className : '').toLowerCase();
                    if (cls.includes('disabled') || cls.includes('inactive')) return false;
                    return true;
                }
                function isExcludedButton(el) {
                    if (el.closest('nav, header, aside')) return true;
                    const label = (
                        (el.getAttribute('aria-label') || '') + ' ' +
                        (el.getAttribute('title') || '') + ' ' +
                        (el.innerText || '') + ' ' +
                        (el.getAttribute('data-testid') || '') + ' ' +
                        (typeof el.className === 'string' ? el.className : '')
                    ).toLowerCase();
                    const banned = [
                        '停止', 'stop', '语音', 'voice', 'mic', '麦克风', '通话', 'call', 'phone',
                        '上传', 'upload', '附件', 'attach', '文件', 'file', '图片', 'image', 'photo', '相机', 'camera',
                        '清空', 'clear', '删除', 'delete', '深度思考', 'deep', 'think', '联网', 'search',
                        '技能', 'skill', '新建', 'new-chat', 'new_chat', '登录', 'login', '关闭', 'close',
                        '分享', 'share', '复制', 'copy', '切换', 'switch', '更多', 'more', '模型', 'model'
                    ];
                    for (const kw of banned) {
                        if (label.includes(kw)) return true;
                    }
                    return false;
                }
                function looksLikeSendButton(el) {
                    const meta = (
                        (el.getAttribute('aria-label') || '') + ' ' +
                        (el.getAttribute('title') || '') + ' ' +
                        (el.innerText || '') + ' ' +
                        (el.getAttribute('data-testid') || '') + ' ' +
                        (typeof el.className === 'string' ? el.className : '')
                    ).toLowerCase();
                    return meta.includes('send') || meta.includes('发送') || meta.includes('submit') || meta.includes('arrow-up') || meta.includes('paper-plane');
                }

                // Verify composer still has non-empty text before clicking send
                const inputCandidates = Array.from(document.querySelectorAll('textarea, [contenteditable="true"]')).filter(isVisible);
                const activeInput = inputCandidates.length > 0 ? inputCandidates[inputCandidates.length - 1] : null;
                const currentText = activeInput
                    ? ((activeInput.tagName === 'TEXTAREA' || activeInput.tagName === 'INPUT') ? (activeInput.value || '') : (activeInput.innerText || activeInput.textContent || '')).trim()
                    : '';
                if (!currentText) return { clicked: false, reason: 'empty_composer', selector: '' };

                const inputRect = activeInput ? activeInput.getBoundingClientRect() : null;
                const sendSelectors = [
                    'button[data-testid*="send"]',
                    '[data-testid*="send_btn"]',
                    '[data-testid*="send-btn"]',
                    'button[aria-label*="发送"]',
                    '[role="button"][aria-label*="发送"]',
                    'button[title*="发送"]',
                    'button[type="submit"]',
                    'button[class*="send-btn"]',
                    'button[class*="send-button"]',
                    '[role="button"][class*="send"]'
                ];

                let sawDisabledSendBtn = false;
                for (const sel of sendSelectors) {
                    const matched = Array.from(document.querySelectorAll(sel)).filter(el => isVisible(el) && !isExcludedButton(el));
                    if (matched.length === 0) continue;
                    const enabled = matched.filter(el => isEnabled(el));
                    if (enabled.length > 0) {
                        const btn = enabled[enabled.length - 1];
                        btn.click();
                        return { clicked: true, reason: 'ok', selector: sel };
                    }
                    sawDisabledSendBtn = true;
                }

                if (sawDisabledSendBtn) {
                    return { clicked: false, reason: 'send_button_disabled', selector: 'explicit_send_disabled' };
                }

                // Safe tight-composer fallback: never climb into page chrome or click unrelated buttons
                if (activeInput && inputRect) {
                    let container = activeInput.parentElement;
                    for (let depth = 0; depth < 4 && container && container !== document.body && container.tagName !== 'MAIN'; depth++) {
                        const cRect = container.getBoundingClientRect();
                        if (cRect.height > 240) break;
                        const btns = Array.from(container.querySelectorAll('button, [role="button"]'))
                            .filter(el => {
                                if (el === activeInput || activeInput.contains(el)) return false;
                                if (!isVisible(el) || isExcludedButton(el)) return false;
                                const r = el.getBoundingClientRect();
                                const nearInputY = Math.abs(r.top - inputRect.bottom) <= 90 || Math.abs(r.bottom - inputRect.bottom) <= 90;
                                const rightOfInputStart = r.right >= inputRect.left + inputRect.width * 0.45;
                                return nearInputY && rightOfInputStart;
                            });
                        if (btns.length > 0) {
                            const sorted = btns.sort((a, b) => a.getBoundingClientRect().right - b.getBoundingClientRect().right);
                            const candidate = sorted[sorted.length - 1];
                            if (!isEnabled(candidate)) {
                                return { clicked: false, reason: 'send_button_disabled', selector: 'composer_trailing_disabled' };
                            }
                            if (looksLikeSendButton(candidate) || (cRect.height <= 160 && candidate.querySelector('svg'))) {
                                candidate.click();
                                return { clicked: true, reason: 'ok', selector: 'composer_trailing_fallback' };
                            }
                        }
                        container = container.parentElement;
                    }
                }
                return { clicked: false, reason: 'no_safe_send_button', selector: '' };
            } catch (e) {
                return { clicked: false, reason: 'js_error', selector: '' };
            }
        })();
        """

        webView.evaluateJavaScript(js) { result, error in
            let attempt: SendButtonAttempt
            if let dict = result as? [String: Any] {
                let clicked = Self.parseJSBool(dict["clicked"])
                let reason = (dict["reason"] as? String) ?? (clicked ? "ok" : "unknown")
                let selector = (dict["selector"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                attempt = SendButtonAttempt(clicked: clicked, reason: reason, selector: selector)
            } else {
                let clicked = Self.parseJSBool(result)
                attempt = SendButtonAttempt(
                    clicked: clicked,
                    reason: clicked ? "ok" : (error != nil ? "js_eval_error" : "unexpected_return"),
                    selector: nil
                )
            }
            Task { @MainActor in
                completion(attempt)
            }
        }
    }

    /// Lightweight DOM probe checking whether Doubao is currently streaming/generating a reply
    /// and computing a compact fingerprint (length + head/tail snippet) of the latest assistant reply.
    func probeGenerationStatus(
        completion: @escaping (_ isGenerating: Bool, _ textLength: Int, _ fingerprint: String) -> Void
    ) {
        guard isPanelActive, webView.window != nil else {
            completion(false, 0, "")
            return
        }

        let js = """
        (function() {
            try {
                function isVisible(el, minW, minH) {
                    if (!el) return false;
                    const style = window.getComputedStyle(el);
                    if (style.display === 'none' || style.visibility === 'hidden' || parseFloat(style.opacity || '1') < 0.08) return false;
                    const r = el.getBoundingClientRect();
                    return r.width >= minW && r.height >= minH && r.bottom > 0 && r.top < window.innerHeight + 40;
                }
                function isRendered(el, minW, minH) {
                    if (!el) return false;
                    const style = window.getComputedStyle(el);
                    if (style.display === 'none' || style.visibility === 'hidden' || parseFloat(style.opacity || '1') < 0.08) return false;
                    const r = el.getBoundingClientRect();
                    return r.width >= minW && r.height >= minH;
                }
                function isComposerOrChrome(el) {
                    if (!el) return true;
                    if (el.closest('textarea, input, [contenteditable="true"], [class*="input-box"], [class*="composer"], [class*="chat-input"], nav, header, footer, aside')) {
                        return true;
                    }
                    if (el.querySelector('textarea, [contenteditable="true"]')) {
                        return true;
                    }
                    return false;
                }
                function isUserMessageNode(el) {
                    if (!el) return false;
                    let cur = el;
                    for (let i = 0; i < 4 && cur; i++) {
                        const tid = (cur.getAttribute && (cur.getAttribute('data-testid') || '') || '').toLowerCase();
                        const role = (cur.getAttribute && (cur.getAttribute('data-role') || '') || '').toLowerCase();
                        const cls = (typeof cur.className === 'string' ? cur.className : '').toLowerCase();
                        if (role === 'user' || tid.includes('send_message') || tid.includes('send-message') || tid.includes('user_message') || cls.includes('user-message') || cls.includes('self-message') || cls.includes('human-message')) {
                            return true;
                        }
                        if (role === 'assistant' || tid.includes('receive_message') || cls.includes('bot-message') || cls.includes('ai-message')) {
                            return false;
                        }
                        cur = cur.parentElement;
                    }
                    return false;
                }

                let isGenerating = false;

                // 1. Visible stop / abort generating button (excluding voice/mic/read-aloud buttons)
                const stopSelectors = [
                    '[data-testid*="stop_btn"]',
                    '[data-testid*="stop-btn"]',
                    '[data-testid*="stop_generating"]',
                    '[data-testid*="stop-generating"]',
                    '[data-testid*="abort"]',
                    'button[aria-label*="停止"]',
                    '[role="button"][aria-label*="停止"]',
                    'button[title*="停止"]',
                    'button[aria-label*="终止"]',
                    '[class*="stop-generating"]',
                    '[class*="stop_generating"]'
                ];
                for (const sel of stopSelectors) {
                    const list = Array.from(document.querySelectorAll(sel));
                    if (list.some(el => {
                        if (el.closest('nav, header, aside')) return false;
                        if (el.disabled || el.getAttribute('aria-disabled') === 'true') return false;
                        const lbl = ((el.getAttribute('aria-label') || '') + ' ' + (el.getAttribute('title') || '') + ' ' + (el.innerText || '')).toLowerCase();
                        if (lbl.includes('语音') || lbl.includes('voice') || lbl.includes('mic') || lbl.includes('朗读') || lbl.includes('播报')) return false;
                        return isVisible(el, 12, 12);
                    })) {
                        isGenerating = true;
                        break;
                    }
                }

                // 2. Explicit aria-busy / loading dots (avoid permanent static container class names like "streaming")
                if (!isGenerating) {
                    const streamingSelectors = [
                        '[class*="loading-dots"]',
                        '[class*="loading-dot"]',
                        '[class*="cursor-blink"]',
                        '[aria-busy="true"]'
                    ];
                    for (const sel of streamingSelectors) {
                        const list = Array.from(document.querySelectorAll(sel));
                        if (list.some(el => !el.closest('nav, header, aside') && isVisible(el, 2, 2))) {
                            isGenerating = true;
                            break;
                        }
                    }
                }

                // 3. Visible button text fallback for stop-generating controls near composer
                if (!isGenerating) {
                    const buttons = Array.from(document.querySelectorAll('button, [role="button"]'));
                    if (buttons.some(el => {
                        if (el.closest('nav, header, aside')) return false;
                        if (!isVisible(el, 14, 14)) return false;
                        const label = ((el.getAttribute('aria-label') || '') + ' ' + (el.innerText || '')).toLowerCase();
                        return label.includes('停止生成') || label.includes('停止回答') || label.includes('stop generating');
                    })) {
                        isGenerating = true;
                    }
                }

                // 4. Latest assistant reply lightweight fingerprint
                const msgSelectors = [
                    '[data-testid="receive_message"] [data-testid="message_text_content"]',
                    '[data-testid*="receive_message"] .flow-markdown-body',
                    '[data-testid*="receive_message"]',
                    '[data-testid*="message"][data-role="assistant"]',
                    '[class*="bot-message"]',
                    '[class*="ai-message"]',
                    '[class*="assistant"] [class*="markdown"]',
                    '[class*="message-block"]',
                    '[data-testid*="message"]',
                    '.flow-markdown-body',
                    '[class*="markdown-body"]',
                    '[class*="markdown"]',
                    'main [class*="content"]',
                    'article'
                ];
                let latestNode = null;
                for (const query of msgSelectors) {
                    const nodes = Array.from(document.querySelectorAll(query)).filter(el => {
                        if (!isRendered(el, 20, 8)) return false;
                        if (isComposerOrChrome(el)) return false;
                        if (isUserMessageNode(el)) return false;
                        const txt = (el.innerText || el.textContent || '').trim();
                        return txt.length >= 1;
                    });
                    if (nodes.length > 0) {
                        nodes.sort((a, b) => (a.compareDocumentPosition(b) & Node.DOCUMENT_POSITION_FOLLOWING) ? -1 : 1);
                        latestNode = nodes[nodes.length - 1];
                        break;
                    }
                }

                let textLength = 0;
                let fingerprint = '';
                if (latestNode) {
                    if (!isGenerating) {
                        let cur = latestNode;
                        for (let i = 0; i < 4 && cur; i++) {
                            if (cur.getAttribute && cur.getAttribute('aria-busy') === 'true') {
                                isGenerating = true;
                                break;
                            }
                            cur = cur.parentElement;
                        }
                    }
                    const compact = (latestNode.innerText || latestNode.textContent || '').replace(/\\s+/g, ' ').trim();
                    textLength = compact.length;
                    if (textLength > 0) {
                        fingerprint = textLength + ':' + compact.slice(0, 24) + '|' + compact.slice(-24);
                    }
                }

                return {
                    isGenerating: !!isGenerating,
                    textLength: textLength,
                    fingerprint: fingerprint
                };
            } catch (e) {
                return { isGenerating: false, textLength: 0, fingerprint: '' };
            }
        })();
        """

        webView.evaluateJavaScript(js) { result, _ in
            let dict = result as? [String: Any]
            let isGen = Self.parseJSBool(dict?["isGenerating"])
            let textLen: Int
            if let num = dict?["textLength"] as? NSNumber {
                textLen = num.intValue
            } else if let intVal = dict?["textLength"] as? Int {
                textLen = intVal
            } else {
                textLen = 0
            }
            let fp = (dict?["fingerprint"] as? String) ?? ""
            Task { @MainActor in
                completion(isGen, max(0, textLen), fp)
            }
        }
    }

    func probeCurrentReplyFingerprint() async -> String {
        await withCheckedContinuation { cont in
            probeGenerationStatus { _, _, fingerprint in
                cont.resume(returning: fingerprint)
            }
        }
    }

    private func probeGenerationStatusAsync() async -> (isGenerating: Bool, textLength: Int, fingerprint: String) {
        await withCheckedContinuation { cont in
            probeGenerationStatus { isGenerating, textLength, fingerprint in
                cont.resume(returning: (isGenerating, textLength, fingerprint))
            }
        }
    }

    /// Polls Doubao every 1.1s (up to 60s idle / 180s active growth) to detect streaming generation and notify when reply completes.
    func startWatchingReplyCompletion(
        initialFingerprint: String?,
        onCompleted: @escaping (_ replyLength: Int) -> Void
    ) {
        stopWatchingReplyCompletion()
        guard isPanelActive, webView.window != nil else { return }

        replyWatchGenerationID &+= 1
        let watchID = replyWatchGenerationID

        replyWatchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let startTime = Date()
            var deadline = startTime.addingTimeInterval(60.0)
            let maxDeadline = startTime.addingTimeInterval(180.0)
            var baselineFingerprint: String? = initialFingerprint
            var sawGenerating = false
            var sawNewContent = false
            var previousFingerprint = initialFingerprint ?? ""
            var previousLength = 0
            var stableNonGeneratingPolls = 0

            while !Task.isCancelled && Date() < deadline {
                try? await Task.sleep(nanoseconds: 1_100_000_000)
                guard !Task.isCancelled,
                      self.replyWatchGenerationID == watchID,
                      self.isPanelActive,
                      self.webView.window != nil else {
                    break
                }

                let status = await self.probeGenerationStatusAsync()
                guard !Task.isCancelled,
                      self.replyWatchGenerationID == watchID,
                      self.isPanelActive,
                      self.webView.window != nil else {
                    break
                }

                if baselineFingerprint == nil {
                    if status.isGenerating {
                        baselineFingerprint = ""
                    } else {
                        baselineFingerprint = status.fingerprint
                        previousFingerprint = status.fingerprint
                        previousLength = status.textLength
                        continue
                    }
                }

                let baseFP = baselineFingerprint ?? ""
                let hasChangedFromBaseline = !status.fingerprint.isEmpty && status.fingerprint != baseFP
                let isGrowing = hasChangedFromBaseline &&
                    (status.fingerprint != previousFingerprint || status.textLength > previousLength)

                if hasChangedFromBaseline {
                    sawNewContent = true
                }

                if status.isGenerating {
                    sawGenerating = true
                    stableNonGeneratingPolls = 0
                    // Extend timeout while actively generating long/deep-thinking responses (up to 180s max)
                    deadline = min(maxDeadline, max(deadline, Date().addingTimeInterval(25.0)))
                    if !self.isGeneratingReply {
                        self.isGeneratingReply = true
                    }
                    previousFingerprint = status.fingerprint
                    previousLength = status.textLength
                    continue
                }

                // Transition 1: isGenerating transitioned from true -> false (require 2 consecutive stable polls)
                if sawGenerating {
                    if isGrowing {
                        stableNonGeneratingPolls = 0
                        deadline = min(maxDeadline, max(deadline, Date().addingTimeInterval(20.0)))
                    } else if status.textLength >= 1 && (hasChangedFromBaseline || baseFP.isEmpty) {
                        stableNonGeneratingPolls += 1
                        if stableNonGeneratingPolls >= 2 {
                            self.isGeneratingReply = false
                            self.replyReadyCount += 1
                            self.replyWatchTask = nil
                            DiagnosticsService.log(
                                .feature,
                                level: .info,
                                source: "DoubaoWeb",
                                "检测到豆包流式生成完成 | \(status.textLength) 字 | readyCount=\(self.replyReadyCount)"
                            )
                            onCompleted(status.textLength)
                            return
                        }
                    }
                    previousFingerprint = status.fingerprint
                    previousLength = status.textLength
                    continue
                }

                // Transition 2: Reply text grew from baseline and stabilized across 2 consecutive non-generating polls
                if sawNewContent && status.textLength >= 1 {
                    if isGrowing {
                        stableNonGeneratingPolls = 0
                        deadline = min(maxDeadline, max(deadline, Date().addingTimeInterval(20.0)))
                        if !self.isGeneratingReply {
                            self.isGeneratingReply = true
                        }
                    } else if status.fingerprint == previousFingerprint {
                        stableNonGeneratingPolls += 1
                        if stableNonGeneratingPolls >= 2 {
                            self.isGeneratingReply = false
                            self.replyReadyCount += 1
                            self.replyWatchTask = nil
                            DiagnosticsService.log(
                                .feature,
                                level: .info,
                                source: "DoubaoWeb",
                                "检测到豆包回复内容稳定完成 | \(status.textLength) 字 | readyCount=\(self.replyReadyCount)"
                            )
                            onCompleted(status.textLength)
                            return
                        }
                    }
                }

                previousFingerprint = status.fingerprint
                previousLength = status.textLength
            }

            if self.replyWatchGenerationID == watchID {
                self.isGeneratingReply = false
                self.replyWatchTask = nil
            }
        }
    }

    func stopWatchingReplyCompletion() {
        replyWatchGenerationID &+= 1
        replyWatchTask?.cancel()
        replyWatchTask = nil
        if isGeneratingReply {
            isGeneratingReply = false
        }
    }

    /// Scrapes user-highlighted selection first (if >= 2 chars), otherwise grabs the latest assistant reply from Doubao's DOM.
    /// Supports modern Doubao message selectors, KaTeX / MathJax / data-latex / data-formula extraction,
    /// clean Markdown & multi-paragraph structure preservation, and diagnostic status reporting when no reply exists yet.
    func extractSelectionOrLatestReply(completion: @escaping (ScrapeResult) -> Void) {
        guard webView.window != nil else {
            completion(ScrapeResult(text: nil, fromSelection: false, reason: "webview_inactive", matchedSelector: nil))
            return
        }

        let js = """
        (function() {
            try {
                \(Self.sharedDomExtractionHelpersJS)

                function isVisible(el) {
                    return isVisibleBox(el, 20, 8);
                }

                // Priority 0: User highlighted selection
                const sel = window.getSelection ? window.getSelection() : null;
                const selText = (sel ? (sel.toString() || '') : '').trim();
                if (selText.length >= 2 && sel && sel.rangeCount > 0) {
                    const cleaned = convertDomToCleanMarkdown(sel.getRangeAt(0).cloneContents());
                    return {
                        text: cleaned || selText.replace(/\\n{3,}/g, '\\n\\n'),
                        fromSelection: true,
                        reason: 'selection',
                        selector: 'window.getSelection'
                    };
                }

                // Priority 1: Multi-strategy modern Doubao assistant message selectors (merge ALL blocks after last user message!)
                const userNodes = Array.from(document.querySelectorAll('[data-testid="send_message"], [data-testid*="send_message"], [data-testid*="user_message"], [data-role="user"], [class*="user-message"]'))
                    .filter(el => isVisible(el) && !isComposerOrChrome(el))
                    .filter((el, i, a) => !a.some((o, j) => j !== i && o.contains(el)));
                userNodes.sort((a, b) => (a.compareDocumentPosition(b) & Node.DOCUMENT_POSITION_FOLLOWING) ? -1 : 1);
                const lastUserNode = userNodes.length > 0 ? userNodes[userNodes.length - 1] : null;

                const selectors = [
                    '[data-testid="receive_message"]',
                    '[data-testid*="receive_message"]',
                    '[data-testid*="message"][data-role="assistant"]',
                    '[class*="bot-message"]',
                    '[class*="ai-message"]',
                    '[class*="assistant"] [class*="markdown"]',
                    '.flow-markdown-body',
                    '[class*="markdown-body"]',
                    'article'
                ];

                let turnNodes = [];
                let matchedSelector = '';

                for (const query of selectors) {
                    const nodes = Array.from(document.querySelectorAll(query));
                    const valid = nodes.filter(el => {
                        if (!isVisible(el)) return false;
                        if (isComposerOrChrome(el)) return false;
                        if (isUserMessageNode(el)) return false;
                        const txt = (el.innerText || el.textContent || '').trim();
                        return txt.length >= 1;
                    }).filter((el, idx, arr) => !arr.some((o, j) => j !== idx && o.contains(el)));
                    if (valid.length > 0) {
                        valid.sort((a, b) => (a.compareDocumentPosition(b) & Node.DOCUMENT_POSITION_FOLLOWING) ? -1 : 1);
                        if (lastUserNode) {
                            const after = valid.filter(el => !!(lastUserNode.compareDocumentPosition(el) & Node.DOCUMENT_POSITION_FOLLOWING));
                            turnNodes = after.length > 0 ? after : [valid[valid.length - 1]];
                        } else {
                            turnNodes = [valid[valid.length - 1]];
                        }
                        matchedSelector = query;
                        break;
                    }
                }

                if (turnNodes.length > 0) {
                    const mergedParts = [];
                    for (const node of turnNodes) {
                        const split = splitReasoningAndAnswer(node);
                        const part = (split.answer || '').trim();
                        if (part) mergedParts.push(part);
                    }
                    const cleaned = mergedParts.join('\\n\\n').trim();
                    if (cleaned.length >= 1) {
                        return {
                            text: cleaned,
                            fromSelection: false,
                            reason: 'ok',
                            selector: matchedSelector
                        };
                    }
                }

                const isGenerating = !!document.querySelector('[data-testid*="stop_btn"], [data-testid*="stop-btn"], button[aria-label*="停止"]');
                if (document.readyState !== 'complete' || isGenerating) {
                    return { text: '', fromSelection: false, reason: 'still_loading', selector: '' };
                }
                return { text: '', fromSelection: false, reason: 'no_assistant_reply', selector: '' };
            } catch (e) {
                return { text: '', fromSelection: false, reason: 'js_error', selector: '' };
            }
        })();
        """

        webView.evaluateJavaScript(js) { result, error in
            let dict = result as? [String: Any]
            let raw = (dict?["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let fromSel = Self.parseJSBool(dict?["fromSelection"])
            let reason = (dict?["reason"] as? String) ?? (error != nil ? "js_eval_error" : "no_assistant_reply")
            let selector = dict?["selector"] as? String
            Task { @MainActor in
                if let raw, !raw.isEmpty {
                    let repaired = Self.repairBrokenMathLines(raw)
                    let formatted = AIFormulaExtractor.normalizeParagraphSpacing(repaired)
                    completion(ScrapeResult(text: formatted.isEmpty ? repaired : formatted, fromSelection: fromSel, reason: reason, matchedSelector: selector))
                } else {
                    completion(ScrapeResult(text: nil, fromSelection: false, reason: reason, matchedSelector: selector))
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
            if let url = navigationAction.request.url,
               let scheme = url.scheme?.lowercased(),
               (scheme == "http" || scheme == "https"),
               url.absoluteString.lowercased() != "about:blank" {
                webView.load(navigationAction.request)
            }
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
        if let url = navigationAction.request.url, let scheme = url.scheme?.lowercased() {
            let allowedSchemes: Set<String> = ["http", "https", "about", "blob", "data"]
            if !allowedSchemes.contains(scheme) {
                DiagnosticsService.log(.feature, level: .debug, source: "DoubaoWeb", "拦截外部跳转协议: \(scheme)://")
                decisionHandler(.cancel, preferences)
                return
            }
        }
        decisionHandler(.allow, preferences)
    }

    private func topMostPresenter() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        guard let root = activeScene?.windows.first(where: { $0.isKeyWindow })?.rootViewController
            ?? activeScene?.windows.first?.rootViewController else { return nil }
        var top = root
        while let presented = top.presentedViewController {
            top = presented
        }
        guard !top.isBeingDismissed, !top.isBeingPresented, top.view.window != nil else {
            return nil
        }
        return top
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        guard let presenter = topMostPresenter() else {
            completionHandler()
            return
        }
        let alert = UIAlertController(title: "豆包提示", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in completionHandler() })
        presenter.present(alert, animated: true)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        guard let presenter = topMostPresenter() else {
            completionHandler(false)
            return
        }
        let alert = UIAlertController(title: "豆包确认", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in completionHandler(true) })
        presenter.present(alert, animated: true)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (String?) -> Void
    ) {
        guard let presenter = topMostPresenter() else {
            completionHandler(nil)
            return
        }
        let alert = UIAlertController(title: "豆包输入", message: prompt, preferredStyle: .alert)
        alert.addTextField { $0.text = defaultText }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(nil) })
        alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in
            completionHandler(alert.textFields?.first?.text)
        })
        presenter.present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.refreshBackendStatus()
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            self.refreshBackendStatus()
        }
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
        processTerminationEpoch &+= 1
        stopWatchingReplyCompletion()
        imageInjectTask?.cancel()
        imageInjectTask = nil
        let wasStreaming = isStreamingBridgeTurn
        isStreamingBridgeTurn = false
        let now = Date()
        terminationTimestamps = terminationTimestamps.filter { now.timeIntervalSince($0) < 30.0 }
        terminationTimestamps.append(now)
        if !isPanelActive {
            needsReloadOnAppear = true
            backendStatus = .idle
            DiagnosticsService.log(.crash, level: .warn, source: "DoubaoWeb", "WKWebView 进程在面板隐藏时被回收，将在下次展开时按需恢复")
            return
        }
        if terminationTimestamps.count > 2 {
            backendStatus = .error("豆包网页进程频繁重启，请点「网页」手动刷新")
            DiagnosticsService.log(.crash, level: .error, source: "DoubaoWeb", "WKWebView 30 秒内多次终止，暂停自动重载以防内存雪崩，请手动点刷新")
            return
        }
        backendStatus = wasStreaming ? .error("豆包网页进程已重启，请重新发送") : .loading
        DiagnosticsService.log(.crash, level: .error, source: "DoubaoWeb", "WKWebView WebContent 进程被系统终止（疑似内存回收），正在自动恢复豆包页面")
        webView.load(URLRequest(url: validReloadURL))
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

// MARK: - Lightweight Formula & Multi-Paragraph Extraction Helper (Shared by Web Doubao & API Assistant)

enum AIFormulaExtractor {
    private static let regexCacheLock = NSLock()
    private static var regexCache: [String: NSRegularExpression] = [:]

    private static func cachedRegex(_ pattern: String) -> NSRegularExpression? {
        regexCacheLock.lock()
        if let existing = regexCache[pattern] {
            regexCacheLock.unlock()
            return existing
        }
        regexCacheLock.unlock()
        guard let compiled = try? NSRegularExpression(pattern: pattern, options: []) else { return nil }
        regexCacheLock.lock()
        regexCache[pattern] = compiled
        regexCacheLock.unlock()
        return compiled
    }

    private static let mathOperators = CharacterSet(charactersIn: "=≈≠≤≥<>\\^_+-*/∫∑∏√±×÷→⇒↔⇌∂∇∞παβγθλΔσωφμ²³⁴⁵⁶⁷⁸⁹⁰₀₁₂₃₄₅₆₇₈₉")
    private static let relationSymbols: [String] = ["=", "≈", "≠", "≤", "≥", "→", "⇌", "⇒", "↔", "∝"]
    private static let strongMathTokens: [String] = [
        "∫", "∑", "∏", "√", "\\frac", "\\dfrac", "\\tfrac", "\\sum", "\\int", "\\sqrt",
        "\\rightarrow", "\\rightleftharpoons", "\\approx", "\\neq", "\\leq", "\\geq", "\\le", "\\ge", "\\ne"
    ]
    private static let proseStopWords: Set<String> = [
        "the", "and", "that", "this", "with", "from", "where", "when", "which", "have", "will", "should", "would", "could", "because", "therefore", "however"
    ]

    /// Extracts ALL distinct math/physics/chemistry formulas from display math (`$$...$$`, `\[...\]`),
    /// inline math (`$...$`, `\(...\)`), and standalone equation lines, deduplicated and capped cleanly at `maxItems`.
    static func extractAll(from text: String, maxItems: Int = 8) -> [String] {
        let limit = max(1, maxItems)
        let normalizedInput = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var results: [String] = []
        var seenNormalized = Set<String>()

        func appendFormula(_ rawCandidate: String) {
            guard results.count < limit else { return }
            let trimmed = rawCandidate
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "$"))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= 2 && trimmed.count <= 800 else { return }
            // Preserve genuine structured LaTeX intact for NativeMathFormulaView instead of degrading `\frac`/`\sqrt`/`\int` to ASCII!
            let hasStructuredLatex = trimmed.contains("\\frac")
                || trimmed.contains("\\dfrac")
                || trimmed.contains("\\tfrac")
                || trimmed.contains("\\sqrt")
                || trimmed.contains("\\int")
                || trimmed.contains("\\sum")
                || trimmed.contains("\\prod")
                || trimmed.contains("\\lim")
                || trimmed.contains("\\begin{")
                || trimmed.contains("\\left")
                || trimmed.contains("\\vec")
                || trimmed.contains("\\overset")
                || trimmed.contains("\\underset")
                || trimmed.contains("\\ce{")
                || trimmed.contains("^{")
                || trimmed.contains("_{")
            let outputFormula = hasStructuredLatex ? trimmed : prettifyLaTeX(trimmed)
            guard !outputFormula.isEmpty else { return }
            let key = normalizedFormulaKey(outputFormula)
            guard !key.isEmpty && !seenNormalized.contains(key) else { return }
            seenNormalized.insert(key)
            results.append(outputFormula)
        }

        func appendDisplayBlock(_ rawBlock: String) {
            let trimmed = rawBlock.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let keepAsSingleBlock = trimmed.contains("\\begin{cases}")
                || trimmed.contains("\\begin{matrix}")
                || trimmed.contains("\\begin{pmatrix}")
                || trimmed.contains("\\begin{bmatrix}")
                || trimmed.contains("\\begin{vmatrix}")
            if keepAsSingleBlock {
                appendFormula(trimmed)
                return
            }

            // Strip common multi-line alignment wrappers and split multi-equation blocks cleanly
            var cleaned = replacingRegex(
                #"\\(?:begin|end)\{(?:aligned|align\*?|equation\*?|gather\*?|split)\}"#,
                in: trimmed,
                with: ""
            )
            cleaned = cleaned.replacingOccurrences(of: "&", with: " ")
            let pieces = replacingRegex(#"\\\\(?:\[[^\]]*\])?"#, in: cleaned, with: "\n")
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }

            if pieces.count > 1 {
                for piece in pieces where results.count < limit {
                    guard !isLikelyProse(piece, allowInline: false) else { continue }
                    appendFormula(piece)
                }
            } else {
                guard !isLikelyProse(cleaned, allowInline: false) else { return }
                appendFormula(cleaned)
            }
        }

        let mutable = NSMutableString(string: normalizedInput)

        // Pass 0: Mask non-math fenced code blocks so shell/PHP/JS `$var` expressions aren't misread as LaTeX
        if let fenceRegex = cachedRegex(#"```([^\n`]*)\n[\s\S]*?```"#) {
            let fullRange = NSRange(location: 0, length: mutable.length)
            let matches = fenceRegex.matches(in: mutable as String, options: [], range: fullRange)
            var nonMathCodeRanges: [NSRange] = []
            for match in matches {
                let lang = match.range(at: 1).location != NSNotFound
                    ? mutable.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces).lowercased()
                    : ""
                if lang != "math" && lang != "latex" && lang != "tex" {
                    nonMathCodeRanges.append(match.range)
                }
            }
            maskRanges(nonMathCodeRanges, in: mutable)
        }

        // Pass 1: Display math ($$...$$ and \[...\]) in document order
        let displayPattern = #"\$\$([\s\S]+?)\$\$|\\\[([\s\S]+?)\\\]"#
        if let regex = cachedRegex(displayPattern) {
            let fullRange = NSRange(location: 0, length: mutable.length)
            let matches = regex.matches(in: mutable as String, options: [], range: fullRange)
            var rangesToMask: [NSRange] = []
            for match in matches {
                rangesToMask.append(match.range)
                guard results.count < limit else { continue }
                let captured: String
                if match.range(at: 1).location != NSNotFound {
                    captured = mutable.substring(with: match.range(at: 1))
                } else if match.range(at: 2).location != NSNotFound {
                    captured = mutable.substring(with: match.range(at: 2))
                } else {
                    continue
                }
                appendDisplayBlock(captured)
            }
            maskRanges(rangesToMask, in: mutable)
        }

        // Pass 2: Inline math ($...$ and \(...\)) on remaining text
        if results.count < limit {
            let inlinePattern = #"(?<!\$)\$(?!\$)([^\n\$]+?)(?<!\$)\$(?!\$)|\\\(([^\n]+?)\\\)"#
            if let regex = cachedRegex(inlinePattern) {
                let fullRange = NSRange(location: 0, length: mutable.length)
                let matches = regex.matches(in: mutable as String, options: [], range: fullRange)
                var rangesToMask: [NSRange] = []
                for match in matches {
                    let isDollarWrapped = match.range(at: 1).location != NSNotFound
                    let captured: String
                    if isDollarWrapped {
                        captured = mutable.substring(with: match.range(at: 1))
                    } else if match.range(at: 2).location != NSNotFound {
                        captured = mutable.substring(with: match.range(at: 2))
                    } else {
                        continue
                    }
                    // Reject "$10/月" / "$5-10" currency spans wrapped accidentally between two dollar signs
                    if isDollarWrapped && isLikelyCurrencyFragment(captured) { continue }
                    let raw = captured.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard raw.count >= 2 && raw.count <= 360 else { continue }
                    guard hasMathSignal(raw), !isLikelyProse(raw, allowInline: true) else { continue }
                    rangesToMask.append(match.range)
                    appendFormula(raw)
                    if results.count >= limit { break }
                }
                maskRanges(rangesToMask, in: mutable)
            }
        }

        // Pass 3: Standalone mathematical / physics / chemistry equation lines or formula blocks
        if results.count < limit {
            let remainingLines = (mutable as String).components(separatedBy: .newlines)
            var inNonMathCodeFence = false

            for rawLine in remainingLines {
                guard results.count < limit else { break }
                let trimmedLine = rawLine.trimmingCharacters(in: .whitespaces)
                if trimmedLine.hasPrefix("```") {
                    if inNonMathCodeFence {
                        inNonMathCodeFence = false
                    } else {
                        let lang = String(trimmedLine.dropFirst(3)).trimmingCharacters(in: .whitespaces).lowercased()
                        inNonMathCodeFence = !(lang == "math" || lang == "latex" || lang == "tex")
                    }
                    continue
                }
                if inNonMathCodeFence { continue }
                guard !trimmedLine.isEmpty else { continue }
                guard !trimmedLine.hasPrefix("#"), !trimmedLine.hasPrefix("|") else { continue }

                if let candidate = extractStandaloneEquation(fromLine: trimmedLine) {
                    appendFormula(candidate)
                }
            }
        }

        return results
    }

    static func extract(from text: String) -> String? {
        let all = extractAll(from: text, maxItems: 6)
        guard !all.isEmpty else { return nil }
        return all.count > 1 ? all.joined(separator: "\n") : all.first
    }

    /// Splits a multi-paragraph AI reply into clean logical blocks (headings, paragraphs, bullet/numbered lists,
    /// fenced code blocks, tables, blockquotes, and display math blocks) so distinct sections never merge into one wall of text.
    static func extractParagraphsOrSections(from text: String) -> [String] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return [] }

        enum BlockKind {
            case paragraph
            case list
            case table
            case quote
        }

        let lines = normalized.components(separatedBy: .newlines)
        var sections: [String] = []
        var buffer: [String] = []
        var bufferKind: BlockKind? = nil

        var inCodeFence = false
        var codeFenceLines: [String] = []

        var inDisplayMath = false
        var displayMathEndToken = "$$"
        var displayMathLines: [String] = []

        func flushBuffer() {
            guard !buffer.isEmpty else { return }
            let joined = buffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty {
                sections.append(joined)
            }
            buffer.removeAll()
            bufferKind = nil
        }

        for rawLine in lines {
            let line = rawLine.replacingOccurrences(of: #"[ \t]+$"#, with: "", options: .regularExpression)
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // 1. Inside fenced code block
            if inCodeFence {
                codeFenceLines.append(line)
                if trimmed.hasPrefix("```") {
                    sections.append(codeFenceLines.joined(separator: "\n"))
                    codeFenceLines.removeAll()
                    inCodeFence = false
                }
                continue
            }

            // 2. Inside multi-line display math block
            if inDisplayMath {
                displayMathLines.append(line)
                if trimmed.hasSuffix(displayMathEndToken) || trimmed == displayMathEndToken {
                    sections.append(displayMathLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
                    displayMathLines.removeAll()
                    inDisplayMath = false
                }
                continue
            }

            // 3. Blank line flushes current section
            if trimmed.isEmpty {
                flushBuffer()
                continue
            }

            // 4. Start of fenced code block
            if trimmed.hasPrefix("```") {
                flushBuffer()
                codeFenceLines = [line]
                // Handle single-line fenced block like ```code``` if closing marker appears after opening
                let afterOpen = trimmed.dropFirst(3)
                if afterOpen.contains("```") {
                    sections.append(trimmed)
                    codeFenceLines.removeAll()
                } else {
                    inCodeFence = true
                }
                continue
            }

            // 5. Display math block ($$...$$ or \[...\])
            if trimmed.hasPrefix("$$") || trimmed.hasPrefix("\\[") {
                flushBuffer()
                let isDollar = trimmed.hasPrefix("$$")
                let endToken = isDollar ? "$$" : "\\]"
                let afterOpen = trimmed.dropFirst(2)
                if afterOpen.contains(endToken) {
                    sections.append(trimmed)
                } else {
                    inDisplayMath = true
                    displayMathEndToken = endToken
                    displayMathLines = [line]
                }
                continue
            }

            // 6. Markdown heading or horizontal rule -> standalone section
            if isMarkdownHeading(trimmed) || isHorizontalRule(trimmed) {
                flushBuffer()
                sections.append(trimmed)
                continue
            }

            // 7. Table row
            if trimmed.hasPrefix("|") && trimmed.filter({ $0 == "|" }).count >= 2 {
                if bufferKind != .table { flushBuffer() }
                bufferKind = .table
                buffer.append(trimmed)
                continue
            }

            // 8. Blockquote
            if trimmed.hasPrefix(">") {
                if bufferKind != .quote { flushBuffer() }
                bufferKind = .quote
                buffer.append(trimmed)
                continue
            }

            // 9. Bullet / numbered list item (or indented list continuation)
            if isListLine(trimmed) || (bufferKind == .list && (line.hasPrefix("  ") || line.hasPrefix("\t"))) {
                if bufferKind != .list { flushBuffer() }
                bufferKind = .list
                buffer.append(line)
                continue
            }

            // 10. Regular paragraph line
            if bufferKind != .paragraph {
                flushBuffer()
            } else if let prev = buffer.last?.trimmingCharacters(in: .whitespaces),
                      shouldSplitParagraph(previousLine: prev, nextLine: trimmed) {
                flushBuffer()
            }
            bufferKind = .paragraph
            buffer.append(trimmed)
        }

        if !codeFenceLines.isEmpty {
            sections.append(codeFenceLines.joined(separator: "\n"))
        }
        if !displayMathLines.isEmpty {
            sections.append(displayMathLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
        }
        flushBuffer()

        return sections
    }

    static func normalizeParagraphSpacing(_ text: String) -> String {
        let sections = extractParagraphsOrSections(from: text)
        guard !sections.isEmpty else {
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return sections.joined(separator: "\n\n")
    }

    private static func maskRanges(_ ranges: [NSRange], in mutable: NSMutableString) {
        for range in ranges.reversed() {
            guard range.location != NSNotFound, range.location + range.length <= mutable.length else { continue }
            let sub = mutable.substring(with: range)
            var replacement = ""
            replacement.reserveCapacity(sub.count)
            for ch in sub {
                replacement.append(ch == "\n" ? "\n" : " ")
            }
            mutable.replaceCharacters(in: range, with: replacement)
        }
    }

    private static func isLikelyCurrencyFragment(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        // In Markdown/LaTeX, currency ranges like "$10/月 ... $20/月" or "$5-10" start with digits followed by unit/slash/dash prose
        let hasStrongOrRel = strongMathTokens.contains(where: { trimmed.contains($0) })
            || relationSymbols.contains(where: { trimmed.contains($0) })
        if hasStrongOrRel { return false }
        if matchesCachedRegex(#"^\d+(?:[.,]\d+)?\s*(?:/\s*(?:月|年|天|日|周|次|个|人|小时|mo|yr|day|month|year)|[-~–—至到]\s*\d+(?:[.,]\d+)?(?:\s*(?:元|美元|刀|块|月|年|USD|usd))?)"#, in: trimmed) {
            return true
        }
        if matchesCachedRegex(#"^\d+(?:[.,]\d+)?\s*(?:元|美元|美金|刀|万|亿|k|K|M|B|USD|usd)\b"#, in: trimmed) {
            return true
        }
        return false
    }

    private static func matchesCachedRegex(_ pattern: String, in text: String) -> Bool {
        guard let regex = cachedRegex(pattern) else { return false }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }

    private static func hasMathSignal(_ raw: String) -> Bool {
        if raw.contains("\\") && matchesCachedRegex(#"\\[A-Za-z]+"#, in: raw) {
            return true
        }
        return raw.rangeOfCharacter(from: mathOperators) != nil
    }

    private static func isLikelyProse(_ raw: String, allowInline: Bool) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        let lower = trimmed.lowercased()
        if lower.contains("http://") || lower.contains("https://") || lower.contains("www.") {
            return true
        }
        let cjk = cjkCharacterCount(in: trimmed)
        let hasStrongOrRel = strongMathTokens.contains(where: { trimmed.contains($0) })
            || relationSymbols.contains(where: { trimmed.contains($0) })
        if allowInline {
            if cjk > 8 { return true }
            if cjk > 3 && !hasStrongOrRel { return true }
        } else {
            if cjk > 14 { return true }
            if cjk > 6 && !hasStrongOrRel { return true }
        }
        // Reject currency/prose fragments between dollar signs like "5 to 10 dollars"
        if allowInline && trimmed.range(of: #"^\d+(?:[.,]\d+)?\s+[A-Za-z\u4e00-\u9fff]"#, options: .regularExpression) != nil && !hasStrongOrRel {
            return true
        }
        let englishWords = lower.components(separatedBy: CharacterSet.letters.inverted).filter { $0.count >= 3 }
        let stopHits = englishWords.filter { proseStopWords.contains($0) }.count
        if stopHits >= 2 || (englishWords.count >= 6 && !hasStrongOrRel) {
            return true
        }
        return false
    }

    private static func extractStandaloneEquation(fromLine rawLine: String) -> String? {
        var line = rawLine
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: .whitespaces)

        // Strip common bullet or numbered list prefixes
        for prefix in ["- ", "* ", "+ ", "• ", "· ", "> "] {
            if line.hasPrefix(prefix) {
                line = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                break
            }
        }
        line = replacingRegex(#"^(?:\(\d{1,2}\)|\d{1,2}[.)、]|[①②③④⑤⑥⑦⑧⑨⑩])\s*"#, in: line, with: "")
            .trimmingCharacters(in: .whitespaces)

        guard line.count >= 3 && line.count <= 160 else { return nil }

        // If prefixed with a short label like "牛顿第二定律：F = ma" or "Formula: E = mc^2", prefer RHS if it's an equation
        if let colonRange = line.range(of: "：") ?? line.range(of: ": ") {
            let lhs = String(line[..<colonRange.lowerBound]).trimmingCharacters(in: .whitespaces)
            let rhs = String(line[colonRange.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !lhs.isEmpty && lhs.count <= 24 && !relationSymbols.contains(where: { lhs.contains($0) }) && !rhs.isEmpty {
                line = rhs
            }
        }

        // Trim trailing sentence punctuation if it only closes an equation
        if line.hasSuffix("。") || line.hasSuffix("；") || line.hasSuffix(";") {
            line = String(line.dropLast()).trimmingCharacters(in: .whitespaces)
        }
        guard line.count >= 3 && line.count <= 140 else { return nil }
        if line.hasSuffix("？") || line.hasSuffix("?") || line.hasSuffix("！") || line.hasSuffix("!") {
            return nil
        }

        let lower = line.lowercased()
        // Reject code, URLs, HTML attributes, and decorative separators
        let bannedTokens = ["http://", "https://", "www.", "class=", "style=", "href=", "src=", "data-", "===", "!==", "=>", "const ", "let ", "var ", "func ", "return "]
        if bannedTokens.contains(where: { lower.contains($0) }) {
            return nil
        }
        if line.allSatisfy({ $0 == "=" || $0 == "-" || $0 == "_" || $0 == "*" || $0.isWhitespace }) {
            return nil
        }

        let hasStrong = strongMathTokens.contains(where: { line.contains($0) })
        let matchedRelation = relationSymbols.first(where: { line.contains($0) })
        guard hasStrong || matchedRelation != nil else { return nil }

        // Ensure relation symbols have real non-empty math operands on both sides
        if !hasStrong, let rel = matchedRelation, let range = line.range(of: rel) {
            let left = String(line[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            let right = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            guard !left.isEmpty, !right.isEmpty else { return nil }
            let operandChars = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "()[]{}παβγθλΔσωφμρνητεκΩΣΠΘΦΨψ√∫∑±"))
            guard left.rangeOfCharacter(from: operandChars) != nil,
                  right.rangeOfCharacter(from: operandChars) != nil else { return nil }
        }

        // Reject prose-heavy sentences
        let cjk = cjkCharacterCount(in: line)
        let nonSpaceCount = max(1, line.filter { !$0.isWhitespace }.count)
        let cjkRatio = Double(cjk) / Double(nonSpaceCount)
        if cjk > 10 || (cjk > 5 && cjkRatio > 0.45 && !hasStrong) {
            return nil
        }
        if isLikelyProse(line, allowInline: false) {
            return nil
        }

        return line
    }

    private static func normalizedFormulaKey(_ formula: String) -> String {
        formula
            .trimmingCharacters(in: CharacterSet(charactersIn: " \t\n.,;。，；"))
            .filter { !$0.isWhitespace }
    }

    private static func isMarkdownHeading(_ trimmed: String) -> Bool {
        guard trimmed.hasPrefix("#") else { return false }
        let hashes = trimmed.prefix(while: { $0 == "#" }).count
        guard hashes >= 1 && hashes <= 6 else { return false }
        let rest = trimmed.dropFirst(hashes)
        return rest.first == " "
    }

    private static func isHorizontalRule(_ trimmed: String) -> Bool {
        guard trimmed.count >= 3 else { return false }
        let stripped = trimmed.filter { !$0.isWhitespace }
        guard stripped.count >= 3 else { return false }
        return stripped.allSatisfy({ $0 == "-" }) || stripped.allSatisfy({ $0 == "*" }) || stripped.allSatisfy({ $0 == "_" })
    }

    private static func isListLine(_ trimmed: String) -> Bool {
        if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") || trimmed.hasPrefix("• ") || trimmed.hasPrefix("· ") {
            return true
        }
        return trimmed.range(of: #"^(?:\d{1,3}[.)]\s+|（\d{1,2}）|\(\d{1,2}\)\s*)"#, options: .regularExpression) != nil
    }

    private static func shouldSplitParagraph(previousLine: String, nextLine: String) -> Bool {
        let prevEndsSentence = previousLine.hasSuffix("。") || previousLine.hasSuffix("！") || previousLine.hasSuffix("？")
            || previousLine.hasSuffix("：") || previousLine.hasSuffix(":") || previousLine.hasSuffix(".")
        guard prevEndsSentence else { return false }
        let sectionStartPattern = #"^(?:[一二三四五六七八九十]+[、.]|第[一二三四五六七八九十\d]+[步点条节]|步骤\s*\d+|\*\*[^*]{1,20}\*\*[：:]|(?:结论|总结|注意|提示|易错点|思路|推导|解析|答案)[：:])"#
        return nextLine.range(of: sectionStartPattern, options: .regularExpression) != nil
    }

    static func prettifyLaTeX(_ raw: String) -> String {
        var result = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip KaTeX/MathJax display, alignment & sizing directives that clutter plain-text formula cards
        result = replacingRegex(#"\\(?:begin|end)\{(?:aligned|align\*?|equation\*?|gather\*?|split)\}"#, in: result, with: "")
        result = replacingRegex(#"\\(?:displaystyle|textstyle|scriptstyle|limits)(?![A-Za-z])"#, in: result, with: "")
        result = replacingRegex(#"\\(?:left|right)\s*(?=[\(\)\[\]\{\}\|\.])"#, in: result, with: "")
        result = replacingRegex(#"\\(?:qquad|quad|[,;!:])"#, in: result, with: " ")

        // Unwrap \text{...}, \mathrm{...}, \mathbf{...}, \operatorname{...} and convert \frac / \dfrac / \tfrac / \sqrt / \vec iteratively
        for _ in 0..<5 {
            let prev = result
            result = replacingRegex(#"\\(?:text|mathrm|mathbf|operatorname|boldsymbol)\{([^{}]+)\}"#, in: result, with: "$1")
            result = replaceBalancedFractions(in: result)
            result = replacingRegex(#"\\sqrt\[3\]\{([^{}]+)\}"#, in: result, with: "∛($1)")
            result = replacingRegex(#"\\sqrt\[4\]\{([^{}]+)\}"#, in: result, with: "∜($1)")
            result = replaceNthRoots(in: result)
            result = replacingRegex(#"\\sqrt\{([^{}]+)\}"#, in: result, with: "√($1)")
            result = replacingRegex(#"\\vec\{([^{}]+)\}"#, in: result, with: "$1⃗")
            if result == prev { break }
        }

        let symbolReplacements: [(String, String)] = [
            (#"\\rightleftharpoons(?![A-Za-z])"#, "⇌"),
            (#"\\leftrightarrow(?![A-Za-z])"#, "↔"),
            (#"\\Rightarrow(?![A-Za-z])"#, "⇒"),
            (#"\\rightarrow(?![A-Za-z])"#, "→"),
            (#"\\leftarrow(?![A-Za-z])"#, "←"),
            (#"\\varepsilon(?![A-Za-z])"#, "ε"),
            (#"\\epsilon(?![A-Za-z])"#, "ε"),
            (#"\\partial(?![A-Za-z])"#, "∂"),
            (#"\\approx(?![A-Za-z])"#, "≈"),
            (#"\\propto(?![A-Za-z])"#, "∝"),
            (#"\\lambda(?![A-Za-z])"#, "λ"),
            (#"\\forall(?![A-Za-z])"#, "∀"),
            (#"\\exists(?![A-Za-z])"#, "∃"),
            (#"\\times(?![A-Za-z])"#, "×"),
            (#"\\infty(?![A-Za-z])"#, "∞"),
            (#"\\alpha(?![A-Za-z])"#, "α"),
            (#"\\theta(?![A-Za-z])"#, "θ"),
            (#"\\Theta(?![A-Za-z])"#, "Θ"),
            (#"\\Delta(?![A-Za-z])"#, "Δ"),
            (#"\\sigma(?![A-Za-z])"#, "σ"),
            (#"\\Sigma(?![A-Za-z])"#, "Σ"),
            (#"\\omega(?![A-Za-z])"#, "ω"),
            (#"\\Omega(?![A-Za-z])"#, "Ω"),
            (#"\\gamma(?![A-Za-z])"#, "γ"),
            (#"\\kappa(?![A-Za-z])"#, "κ"),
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
            (#"\\Phi(?![A-Za-z])"#, "Φ"),
            (#"\\psi(?![A-Za-z])"#, "ψ"),
            (#"\\Psi(?![A-Za-z])"#, "Ψ"),
            (#"\\rho(?![A-Za-z])"#, "ρ"),
            (#"\\eta(?![A-Za-z])"#, "η"),
            (#"\\tau(?![A-Za-z])"#, "τ"),
            (#"\\sim(?![A-Za-z])"#, "~"),
            (#"\\pm(?![A-Za-z])"#, "±"),
            (#"\\mp(?![A-Za-z])"#, "∓"),
            (#"\\to(?![A-Za-z])"#, "→"),
            (#"\\pi(?![A-Za-z])"#, "π"),
            (#"\\Pi(?![A-Za-z])"#, "Π"),
            (#"\\mu(?![A-Za-z])"#, "μ"),
            (#"\\nu(?![A-Za-z])"#, "ν"),
            (#"\\le(?![A-Za-z])"#, "≤"),
            (#"\\ge(?![A-Za-z])"#, "≥"),
            (#"\\ne(?![A-Za-z])"#, "≠"),
            (#"\\ln(?![A-Za-z])"#, "ln"),
            (#"\\in(?![A-Za-z])"#, "∈")
        ]
        for (pattern, symbol) in symbolReplacements {
            result = replacingRegex(pattern, in: result, with: symbol)
        }

        // Multi-digit / braced numeric subscripts (e.g. x_{12} -> x₁₂) BEFORE single-character subscripts
        result = replaceBracedNumericSubscripts(in: result)
        let subscriptDigits: [(String, String)] = [
            ("0", "₀"), ("1", "₁"), ("2", "₂"), ("3", "₃"), ("4", "₄"),
            ("5", "₅"), ("6", "₆"), ("7", "₇"), ("8", "₈"), ("9", "₉")
        ]
        for (d, sub) in subscriptDigits {
            result = result.replacingOccurrences(of: "_{\(d)}", with: sub)
            result = replacingRegex("_\(d)(?![0-9])", in: result, with: sub)
        }
        result = result.replacingOccurrences(of: "_{n}", with: "ₙ")
        result = result.replacingOccurrences(of: "^{2}", with: "²")
        result = result.replacingOccurrences(of: "^{3}", with: "³")
        result = result.replacingOccurrences(of: "^{4}", with: "⁴")
        result = result.replacingOccurrences(of: "^{-1}", with: "⁻¹")
        result = result.replacingOccurrences(of: "^{n}", with: "ⁿ")
        result = result.replacingOccurrences(of: "^{∞}", with: "^∞")
        result = replacingRegex(#"\^2(?![0-9])"#, in: result, with: "²")
        result = replacingRegex(#"\^3(?![0-9])"#, in: result, with: "³")
        result = replacingRegex(#"\^\{([^{}]+)\}"#, in: result, with: "^($1)")
        result = replacingRegex(#"_\{([^{}]+)\}"#, in: result, with: "_$1")
        // Clean stray spaces directly after radical sign (e.g. "√ 20" -> "√20") and collapse excess spaces
        result = replacingRegex(#"√\s+([A-Za-z0-9\(])"#, in: result, with: "√$1")
        result = replacingRegex(#"[ \t]{2,}"#, in: result, with: " ")

        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let superscriptMap: [Character: String] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴",
        "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
        "n": "ⁿ", "i": "ⁱ", "+": "⁺", "-": "⁻"
    ]

    private static let subscriptMap: [Character: String] = [
        "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄",
        "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
        "n": "ₙ", "i": "ᵢ", "j": "ⱼ", "k": "ₖ", "+": "₊", "-": "₋"
    ]

    private static func replaceBalancedFractions(in text: String) -> String {
        guard text.contains("frac{") else { return text }
        let chars = Array(text)
        var out = ""
        var i = 0
        func readGroup(from start: Int) -> (content: String, next: Int)? {
            var idx = start
            while idx < chars.count && chars[idx] == " " { idx += 1 }
            guard idx < chars.count && chars[idx] == "{" else { return nil }
            idx += 1
            var depth = 1
            var buf = ""
            while idx < chars.count && depth > 0 {
                let c = chars[idx]
                idx += 1
                if c == "{" { depth += 1; buf.append(c) }
                else if c == "}" { depth -= 1; if depth > 0 { buf.append(c) } }
                else { buf.append(c) }
            }
            return depth == 0 ? (buf, idx) : nil
        }
        while i < chars.count {
            if chars[i] == "\\" {
                let prefixes = ["\\dfrac", "\\tfrac", "\\cfrac", "\\frac"]
                var matchedLen = 0
                for p in prefixes {
                    let pa = Array(p)
                    if i + pa.count <= chars.count && Array(chars[i..<(i + pa.count)]) == pa {
                        matchedLen = pa.count
                        break
                    }
                }
                if matchedLen > 0,
                   let g1 = readGroup(from: i + matchedLen),
                   let g2 = readGroup(from: g1.next) {
                    let n = g1.content.trimmingCharacters(in: .whitespaces)
                    let d = g2.content.trimmingCharacters(in: .whitespaces)
                    let wrapN = (n.count == 1 || n.allSatisfy { $0.isNumber || $0.isLetter }) ? n : "(\(n))"
                    let wrapD = (d.count == 1 || d.allSatisfy { $0.isNumber || $0.isLetter }) ? d : "(\(d))"
                    out += "\(wrapN)/\(wrapD)"
                    i = g2.next
                    continue
                }
            }
            out.append(chars[i])
            i += 1
        }
        return out
    }

    private static func replaceNthRoots(in text: String) -> String {
        guard let regex = cachedRegex(#"\\sqrt\[([0-9A-Za-z+-]+)\]\{([^{}]+)\}"#) else { return text }
        let ns = text as NSString
        let matches = regex.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        let mutable = NSMutableString(string: text)
        for match in matches.reversed() {
            let deg = ns.substring(with: match.range(at: 1))
            let body = ns.substring(with: match.range(at: 2))
            let supDeg = deg.map { superscriptMap[$0] ?? String($0) }.joined()
            mutable.replaceCharacters(in: match.range, with: "\(supDeg)√(\(body))")
        }
        return mutable as String
    }

    private static func replaceBracedNumericSubscripts(in text: String) -> String {
        guard let regex = cachedRegex(#"_\{([0-9nijk+-]{2,})\}"#) else { return text }
        let ns = text as NSString
        let matches = regex.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        let mutable = NSMutableString(string: text)
        for match in matches.reversed() {
            let inner = ns.substring(with: match.range(at: 1))
            let converted = inner.map { subscriptMap[$0] ?? String($0) }.joined()
            mutable.replaceCharacters(in: match.range, with: converted)
        }
        return mutable as String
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
        guard let regex = cachedRegex(pattern) else { return text }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }
}

// MARK: - Embedded Doubao Web Assistant Panel View (Compact Chrome, Smart Workflows & Resilient Bridge)

enum DoubaoContextScope: String, CaseIterable, Identifiable {
    case auto = "自动上下文"
    case lassoOnly = "仅套索选区"
    case fullCanvas = "全文+公式"

    var id: String { rawValue }

    var shortTitle: String {
        switch self {
        case .auto: return "自动上下文"
        case .lassoOnly: return "仅套索选区"
        case .fullCanvas: return "全文+公式"
        }
    }

    var systemImage: String {
        switch self {
        case .auto: return "sparkles.rectangle.stack"
        case .lassoOnly: return "lasso"
        case .fullCanvas: return "doc.richtext"
        }
    }
}

struct DoubaoWebAssistantView: View {
    @ObservedObject var controller: DoubaoWebController
    @Binding var customPrompt: String
    @Binding var useDesktopUA: Bool
    let isExpanded: Bool
    var isActive: Bool = true
    var headlessBackendOnly: Bool = false
    let canvasContextProvider: @MainActor () async -> String
    var fullCanvasContextProvider: (@MainActor () async -> String)? = nil
    var canvasSnapshotProvider: (@MainActor () async -> UIImage?)? = nil
    var lassoSnapshotImage: UIImage? = nil
    var selectionBanner: String? = nil
    var onClearLassoSelection: (() -> Void)? = nil
    var onSwitchToNativeUI: (() -> Void)? = nil
    let onInsertTextToCanvas: (String) -> Void
    var onInsertStickyToCanvas: ((String) -> Void)? = nil
    let onInsertMindMapToCanvas: (String) -> Void
    var onInsertFormulaToCanvas: ((String) -> Void)? = nil
    var onInsertTableToCanvas: ((String, [[String]]) -> Void)? = nil
    let onOpenFlashcards: ([LearnFlashcard]) -> Void
    let onSettingsChanged: () -> Void

    private enum DoubaoPendingBackfill {
        case canvasText
        case explain
        case mindMap
        case flashcards
        case table

        var promptTitle: String {
            switch self {
            case .canvasText: return "回填到画布"
            case .explain: return "讲解回填画布"
            case .mindMap: return "一键转导图"
            case .flashcards: return "打开闪卡练习"
            case .table: return "一键转对比表格"
            }
        }

        var icon: String {
            switch self {
            case .canvasText: return "arrow.down.doc.fill"
            case .explain: return "lightbulb.fill"
            case .mindMap: return "point.3.connected.trianglepath.dotted"
            case .flashcards: return "rectangle.on.rectangle.angled"
            case .table: return "tablecells"
            }
        }

        var tint: Color {
            switch self {
            case .canvasText: return .accentColor
            case .explain: return .orange
            case .mindMap: return .green
            case .flashcards: return .purple
            case .table: return .teal
            }
        }
    }

    private static let tableWorkflowPrompt = """
    请将以下 InkNote 笔记核心知识点整理为一个标准 Markdown 对比表格（严格使用 `| 维度 | 对象A | 对象B |` 管道表格语法，控制在 3–5 列、4–8 行，单元格精炼，不要输出多余开场白或代码块围栏），以便一键插入 InkNote 画布对比表格：
    """

    private static let explainWorkflowPrompt = """
    请作为专业数理化导师，结合以下 InkNote 画布内容进行结构化分步推导与讲解：
    1. 使用清晰标题（`## 思路拆解`、`## 关键推导步骤`、`## 最终结论与易错点`）；
    2. 所有数学/物理/化学公式严格使用标准 LaTeX（行内 `$...$`，独立公式 `$$...$$`）；
    3. 语言精炼清晰，便于直接回填到笔记画布。
    """

    private static let mindMapWorkflowPrompt = """
    请将以下 InkNote 笔记严格整理为思维导图大纲，仅输出纯 Markdown 层级结构：
    - 第一行必须用 `# 核心主题`
    - 一级分支用 `## 分支名`（3–6 个）
    - 下级要点用 `- 要点` 与缩进 `  - 细节点`
    - 禁止输出任何开场白、结束语、代码块围栏或多余解释，确保可直接一键生成多分支思维导图。
    """

    private static let flashcardsWorkflowPrompt = """
    请基于以下 InkNote 笔记生成 5–8 张高价值复习抽背闪卡，严格只按如下格式逐组输出（不要输出多余开场白或编号前缀）：
    Q: 清晰具体的问题
    A: 简洁准确的答案（公式用 `$...$` 表示）
    """

    @State private var ownerID = UUID()
    @State private var showPromptEditor = false
    @State private var statusBanner: String? = nil
    @State private var statusBannerTask: Task<Void, Never>? = nil
    @State private var activeActionTask: Task<Void, Never>? = nil
    @State private var isReadingCanvas = false
    @State private var isConfirmingLogout = false
    @State private var autoSendEnabled = false
    @State private var contextScope: DoubaoContextScope = .auto
    @State private var pendingBackfill: DoubaoPendingBackfill? = nil
    @State private var completedReplyLength: Int? = nil

    var body: some View {
        Group {
            if headlessBackendOnly {
                DoubaoWebViewContainer(webView: controller.webView)
                    .onAppear {
                        controller.claimPanelActivity(ownerID: ownerID, active: isActive)
                        if isActive {
                            controller.ensureLoaded(useDesktopUA: useDesktopUA, isExpanded: isExpanded)
                        }
                    }
                    .onChange(of: isActive) { _, active in
                        controller.claimPanelActivity(ownerID: ownerID, active: active)
                        if active {
                            controller.ensureLoaded(useDesktopUA: useDesktopUA, isExpanded: isExpanded)
                        }
                    }
                    .onDisappear {
                        controller.releasePanelActivity(ownerID: ownerID)
                    }
            } else {
                fullWebAssistantBody
            }
        }
    }

    private var fullWebAssistantBody: some View {
        VStack(spacing: 0) {
            // Compact Single-Row Browser & Control Bar (<= 34pt height, horizontally scrollable on narrow Split View)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    if let onSwitchToNativeUI {
                        Button(action: onSwitchToNativeUI) {
                            HStack(spacing: 4) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 10, weight: .bold))
                                Text("返回原生对话")
                                    .font(.system(size: 11, weight: .bold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 9)
                            .frame(height: 26)
                            .background(
                                LinearGradient(colors: [.accentColor, .indigo], startPoint: .leading, endPoint: .trailing),
                                in: Capsule()
                            )
                            .fixedSize()
                        }
                        .buttonStyle(.liquidGlassPress(material: .tinted))
                        .help("切回 InkNote 原生液态玻璃对话界面（保持当前网页会话不重载）")
                    }

                    browserIconButton("chevron.left", enabled: controller.canGoBack, help: "后退") {
                        controller.goBack()
                    }
                    browserIconButton("chevron.right", enabled: controller.canGoForward, help: "前进") {
                        controller.goForward()
                    }
                    browserIconButton("arrow.clockwise", enabled: true, help: "刷新豆包页面") {
                        completedReplyLength = nil
                        controller.reload()
                    }
                    browserIconButton("square.and.pencil", enabled: true, help: "开启新的豆包对话") {
                        controller.stopWatchingReplyCompletion()
                        completedReplyLength = nil
                        pendingBackfill = nil
                        controller.goHome()
                        showStatus("已新建豆包对话")
                    }

                    Spacer(minLength: 4)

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
                .frame(minHeight: 34)
            }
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
                            Label(autoSendEnabled ? "填入并自动发送适配词" : "一键填入豆包输入框", systemImage: "paperplane.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(Color.accentColor.gradient, in: Capsule())
                        }
                        .buttonStyle(.liquidGlassPress(material: .tinted))

                        Button {
                            autoSendEnabled.toggle()
                            showStatus(autoSendEnabled ? "已开启：填入豆包后自动发送" : "已切换：仅填入豆包输入框（安全模式）")
                        } label: {
                            Label(autoSendEnabled ? "自动发送" : "仅填入", systemImage: autoSendEnabled ? "bolt.fill" : "pencil.line")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(autoSendEnabled ? Color.orange : Color.primary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background((autoSendEnabled ? Color.orange.opacity(0.16) : Color.primary.opacity(0.08)), in: Capsule())
                        }
                        .buttonStyle(.liquidGlassPress)

                        Button {
                            UIPasteboard.general.string = customPrompt
                            showStatus("已复制适配提示词到剪贴板")
                        } label: {
                            Label("复制", systemImage: "doc.on.doc")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 10)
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

            // Live Doubao streaming/generation status indicator
            if controller.isGeneratingReply {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(.indigo)
                    Text("豆包正在生成回复...")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.indigo)
                    Spacer(minLength: 4)
                    Text("完成后自动提醒")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 3.5)
                .background(Color.indigo.opacity(0.09), in: Capsule())
                .padding(.horizontal, 10)
                .padding(.bottom, 3)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            // Unified Compact Lasso-Image Send Strip (single non-duplicated bar with thumbnail, immediate auto-send, paste-only & copy!)
            if let lassoImg = lassoSnapshotImage {
                HStack(spacing: 6) {
                    Image(uiImage: lassoImg)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 36, height: 26)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.indigo.opacity(0.45), lineWidth: 0.9)
                        )

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            Button {
                                sendCanvasSnapshotToDoubao(
                                    customPromptText: "请直接识别并详细讲解这张套索截图中的手写内容或题目，给出思路拆解、标准 LaTeX 公式推导和结论：",
                                    backfillTarget: .explain,
                                    autoSendOverride: true
                                )
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: isReadingCanvas ? "hourglass" : "paperplane.fill")
                                        .font(.system(size: 10, weight: .bold))
                                    Text("立即发图给豆包")
                                        .font(.caption.weight(.bold))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    LinearGradient(colors: [.indigo, .blue], startPoint: .leading, endPoint: .trailing),
                                    in: Capsule()
                                )
                                .fixedSize()
                            }
                            .buttonStyle(.liquidGlassPress(material: .tinted))
                            .disabled(isReadingCanvas)

                            Button {
                                sendCanvasSnapshotToDoubao(
                                    customPromptText: "请识别并分析我上传的这张截图：",
                                    backfillTarget: .explain,
                                    autoSendOverride: false
                                )
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "square.and.pencil")
                                        .font(.system(size: 10, weight: .semibold))
                                    Text("贴入编辑")
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(.indigo)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(Color.indigo.opacity(0.12), in: Capsule())
                                .fixedSize()
                            }
                            .buttonStyle(.liquidGlassPress)
                            .disabled(isReadingCanvas)

                            Button {
                                UIPasteboard.general.image = lassoImg
                                showStatus("已复制套索高清原图，在豆包输入框点击「粘贴」即可发图")
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "doc.on.doc")
                                        .font(.system(size: 10, weight: .semibold))
                                    Text("复制原图")
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(.primary.opacity(0.82))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(Color.primary.opacity(0.075), in: Capsule())
                                .fixedSize()
                            }
                            .buttonStyle(.liquidGlassPress)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if let onClearLassoSelection {
                        Button(action: onClearLassoSelection) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.indigo.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.indigo.opacity(0.20), lineWidth: 0.75)
                )
                .padding(.horizontal, 10)
                .padding(.bottom, 4)
            }

            // Persistent WKWebView (82%+ vertical viewport area!)
            ZStack(alignment: .top) {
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
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.78), in: Capsule())
                        .padding(.horizontal, 12)
                        .padding(.top, 10)
                        .allowsHitTesting(false)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Non-overlapping Pending Backfill Action Strip (positioned cleanly outside WebView so Doubao's composer is never covered)
            if let target = pendingBackfill {
                let isReady = completedReplyLength != nil
                HStack(spacing: 6) {
                    Button {
                        runPendingBackfill(target)
                    } label: {
                        HStack(spacing: 5) {
                            if controller.isGeneratingReply {
                                ProgressView()
                                    .controlSize(.mini)
                                    .tint(.white)
                            } else {
                                Image(systemName: isReady ? "checkmark.circle.fill" : target.icon)
                                    .font(.system(size: 11, weight: .bold))
                            }
                            if let readyLen = completedReplyLength {
                                Text("豆包已回复（\(readyLen)字）· 点此一键\(target.promptTitle)")
                                    .font(.caption.weight(.bold))
                                    .lineLimit(1)
                            } else {
                                Text("回复后点此：\(target.promptTitle)")
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                            }
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(target.tint.gradient, in: Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(Color.white.opacity(isReady ? 0.65 : 0.0), lineWidth: isReady ? 1.2 : 0)
                        )
                    }
                    .buttonStyle(.liquidGlassPress(material: .tinted))

                    if target == .explain, onInsertFormulaToCanvas != nil {
                        Button {
                            extractFormulaFromReplyOrClipboard { didSucceed in
                                if didSucceed {
                                    withAnimation(InkMotion.toast) {
                                        completedReplyLength = nil
                                        pendingBackfill = nil
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "function")
                                    .font(.system(size: 10.5, weight: .bold))
                                Text("提公式")
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.indigo.gradient, in: Capsule())
                        }
                        .buttonStyle(.liquidGlassPress(material: .tinted))
                    }

                    Button {
                        withAnimation(InkMotion.toast) {
                            completedReplyLength = nil
                            pendingBackfill = nil
                        }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(3)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            // Compact Smart Context Scope + Auto-Send + One-Tap Workflow Strip (~30pt)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    // Context Scope Picker Menu (自动上下文 / 仅套索选区 / 全文+公式)
                    Menu {
                        ForEach(DoubaoContextScope.allCases) { scope in
                            Button {
                                contextScope = scope
                                showStatus("上下文范围：\(scope.shortTitle)")
                            } label: {
                                Label(
                                    scope.shortTitle,
                                    systemImage: contextScope == scope ? "checkmark" : scope.systemImage
                                )
                            }
                        }
                        Divider()
                        Button {
                            autoSendEnabled = false
                            showStatus("发送方式：仅填入输入框")
                        } label: {
                            Label("仅填入输入框", systemImage: autoSendEnabled ? "circle" : "checkmark.circle.fill")
                        }
                        Button {
                            autoSendEnabled = true
                            showStatus("发送方式：填入并自动发送")
                        } label: {
                            Label("填入并自动发送", systemImage: autoSendEnabled ? "checkmark.circle.fill" : "circle")
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: contextScope.systemImage)
                                .font(.system(size: 10, weight: .bold))
                            Text(contextScope.shortTitle)
                                .font(.system(size: 10.5, weight: .semibold))
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8, weight: .bold))
                        }
                        .foregroundStyle(Color.indigo)
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(Color.indigo.opacity(0.11), in: Capsule())
                    }
                    .tint(.indigo)

                    // Quick Auto-Send Safety Toggle Pill
                    Button {
                        autoSendEnabled.toggle()
                        showStatus(autoSendEnabled ? "已切换：填入并自动发送" : "已切换：仅填入输入框")
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: autoSendEnabled ? "paperplane.fill" : "square.and.pencil")
                                .font(.system(size: 9.5, weight: .bold))
                            Text(autoSendEnabled ? "自动发" : "仅填入")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(autoSendEnabled ? Color.white : Color.secondary)
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(autoSendEnabled ? Color.orange : Color.primary.opacity(0.07), in: Capsule())
                    }
                    .buttonStyle(.liquidGlassPress(material: autoSendEnabled ? .tinted : .clear))

                    // One-Tap Immediate Send Chip (sends crisp lasso screenshot when lasso is active, else canvas text!)
                    Button {
                        if lassoSnapshotImage != nil && contextScope != .fullCanvas {
                            let adapt = customPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                            let imgPrompt = adapt.isEmpty
                                ? "请直接识别并详细讲解这张套索截图中的手写内容或题目，给出清晰步骤与公式推导："
                                : "\(adapt)\n\n请直接识别并分析我上传的这张套索选区截图："
                            sendCanvasSnapshotToDoubao(customPromptText: imgPrompt, backfillTarget: .explain, autoSendOverride: true)
                        } else {
                            sendCanvasWithAdaptation(autoSendOverride: true)
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: isReadingCanvas ? "hourglass" : (lassoSnapshotImage != nil && contextScope != .fullCanvas ? "camera.viewfinder" : "paperplane.fill"))
                                .font(.system(size: 9.5, weight: .bold))
                            Text(lassoSnapshotImage != nil && contextScope != .fullCanvas ? "一键发选区图" : "一键发送")
                                .font(.system(size: 10.5, weight: .bold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .frame(height: 24)
                        .background(Color.accentColor.gradient, in: Capsule())
                    }
                    .buttonStyle(.liquidGlassPress(material: .tinted))
                    .disabled(isReadingCanvas)

                    if lassoSnapshotImage != nil || canvasSnapshotProvider != nil {
                        workflowChip(lassoSnapshotImage != nil ? "发选区图" : "拍画布图", icon: "camera.viewfinder", tint: .pink) {
                            sendCanvasSnapshotToDoubao()
                        }
                    }
                    workflowChip("发画布+适配", icon: "sparkles", tint: .accentColor) {
                        sendCanvasWithAdaptation()
                    }
                    workflowChip("一键讲解", icon: "lightbulb.fill", tint: .orange) {
                        sendCanvasContent(prefix: Self.explainWorkflowPrompt, backfillTarget: .explain)
                    }
                    workflowChip("一键生成导图", icon: "point.3.connected.trianglepath.dotted", tint: .green) {
                        sendCanvasContent(prefix: Self.mindMapWorkflowPrompt, backfillTarget: .mindMap)
                    }
                    if onInsertTableToCanvas != nil {
                        workflowChip("一键生成表格", icon: "tablecells", tint: .teal) {
                            sendCanvasContent(prefix: Self.tableWorkflowPrompt, backfillTarget: .table)
                        }
                    }
                    workflowChip("一键生成闪卡", icon: "rectangle.on.rectangle.angled", tint: .purple) {
                        sendCanvasContent(prefix: Self.flashcardsWorkflowPrompt, backfillTarget: .flashcards)
                    }
                    if onInsertFormulaToCanvas != nil {
                        workflowChip("提取公式", icon: "function", tint: .indigo) {
                            extractFormulaFromReplyOrClipboard()
                        }
                    }
                    if onInsertTableToCanvas != nil {
                        workflowChip("转表格", icon: "tablecells.badge.ellipsis", tint: .teal) {
                            insertTableFromReplyOrClipboard()
                        }
                    }
                    workflowChip("抓取→画布", icon: "arrow.down.doc.fill", tint: .blue) {
                        insertReplyOrClipboardToCanvas()
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
            }
            .frame(height: 30)

            // Compact Single-Row Bidirectional Capsule Action Bar (~42pt total)
            HStack(spacing: 6) {
                // Canvas -> Doubao Quick Send Menu
                Menu {
                    Section("发送方式") {
                        Button {
                            autoSendEnabled = false
                            showStatus("发送方式：仅填入输入框")
                        } label: {
                            Label("仅填入输入框", systemImage: autoSendEnabled ? "circle" : "checkmark.circle.fill")
                        }
                        Button {
                            autoSendEnabled = true
                            showStatus("发送方式：填入并自动发送")
                        } label: {
                            Label("填入并自动发送", systemImage: autoSendEnabled ? "checkmark.circle.fill" : "circle")
                        }
                    }
                    Divider()
                    if lassoSnapshotImage != nil || canvasSnapshotProvider != nil {
                        Button {
                            sendCanvasSnapshotToDoubao()
                        } label: {
                            Label(lassoSnapshotImage != nil ? "拍选区截图发给豆包（识图解题）" : "拍当前画布视野发给豆包（识图解题）", systemImage: "camera.viewfinder")
                        }
                    }
                    Button {
                        sendCanvasWithAdaptation(autoSendOverride: true)
                    } label: {
                        Label("一键发送画布并适配", systemImage: "paperplane.fill")
                    }
                    Button {
                        sendCanvasContent(prefix: "以下是我在 InkNote 画布中的笔记内容，请结合它回答我：", backfillTarget: .canvasText)
                    } label: {
                        Label(contextScope == .lassoOnly || (contextScope == .auto && selectionBanner != nil) ? "发送套索选区" : "发送画布内容", systemImage: "doc.text.viewfinder")
                    }
                    Button {
                        sendAdaptationPrompt()
                    } label: {
                        Label("仅发送 InkNote 适配提示词", systemImage: "sparkles")
                    }
                    Divider()
                    Button {
                        sendCanvasContent(prefix: Self.explainWorkflowPrompt, backfillTarget: .explain)
                    } label: {
                        Label("一键讲解当前画布（分步推导+LaTeX）", systemImage: "lightbulb.fill")
                    }
                    Button {
                        sendCanvasContent(prefix: "请帮我提炼并总结以下画布笔记的核心要点（分条简洁输出，方便贴回画布）：", backfillTarget: .canvasText)
                    } label: {
                        Label("总结画布笔记", systemImage: "list.bullet.rectangle")
                    }
                    Button {
                        sendCanvasContent(prefix: Self.mindMapWorkflowPrompt, backfillTarget: .mindMap)
                    } label: {
                        Label("一键生成思维导图（纯 # / ## / -）", systemImage: "point.3.connected.trianglepath.dotted")
                    }
                    if onInsertTableToCanvas != nil {
                        Button {
                            sendCanvasContent(prefix: Self.tableWorkflowPrompt, backfillTarget: .table)
                        } label: {
                            Label("一键生成对比表格（Markdown 表格）", systemImage: "tablecells")
                        }
                    }
                    Button {
                        sendCanvasContent(prefix: Self.flashcardsWorkflowPrompt, backfillTarget: .flashcards)
                    } label: {
                        Label("一键生成复习闪卡（Q:/A:）", systemImage: "rectangle.on.rectangle.angled")
                    }
                } label: {
                    compactCapsuleLabel(
                        title: (contextScope == .lassoOnly || (contextScope == .auto && (lassoSnapshotImage != nil || selectionBanner != nil))) ? "发选区图" : "发画布",
                        icon: isReadingCanvas ? "hourglass" : ((lassoSnapshotImage != nil && contextScope != .fullCanvas) ? "camera.viewfinder" : "arrow.up.doc.fill"),
                        tint: .indigo,
                        prominent: false
                    )
                }
                .tint(.indigo)

                // Doubao -> Canvas Textbox (grabs highlighted selection first, else latest reply, else clipboard)
                Button {
                    insertReplyOrClipboardToCanvas()
                } label: {
                    compactCapsuleLabel(title: "抓取→画布", icon: "arrow.down.doc.fill", tint: .accentColor, prominent: true)
                }
                .buttonStyle(.liquidGlassPress(material: .tinted))

                // Doubao -> Mind Map
                Button {
                    insertMindMapFromReplyOrClipboard()
                } label: {
                    compactCapsuleLabel(title: "转导图", icon: "point.3.connected.trianglepath.dotted", tint: .green, prominent: pendingBackfill == .mindMap)
                }
                .buttonStyle(.liquidGlassPress(material: .tinted))

                // Doubao -> Flashcards
                Button {
                    openFlashcardsFromReplyOrClipboard()
                } label: {
                    compactCapsuleLabel(title: "闪卡", icon: "rectangle.on.rectangle.angled", tint: .purple, prominent: pendingBackfill == .flashcards)
                }
                .buttonStyle(.liquidGlassPress(material: .tinted))

                // Smart Formula & 100%-Reliable Async Clipboard Fallback Menu
                Menu {
                    if onInsertFormulaToCanvas != nil {
                        Button {
                            extractFormulaFromReplyOrClipboard()
                        } label: {
                            Label("提取公式 → 画布公式卡片", systemImage: "function")
                        }
                    }
                    if onInsertTableToCanvas != nil {
                        Button {
                            insertTableFromReplyOrClipboard()
                        } label: {
                            Label("提取表格 → 画布对比表格", systemImage: "tablecells")
                        }
                    }
                    if onInsertStickyToCanvas != nil {
                        Button {
                            insertStickyFromReplyOrClipboard()
                        } label: {
                            Label("最新回复 → 画布便利贴", systemImage: "note.text")
                        }
                    }
                    if onInsertFormulaToCanvas != nil || onInsertTableToCanvas != nil || onInsertStickyToCanvas != nil {
                        Divider()
                    }
                    Button {
                        Task { @MainActor in
                            if let clip = await readClipboardTextAsync() {
                                onInsertTextToCanvas(AIFormulaExtractor.normalizeParagraphSpacing(clip))
                                showStatus("已从剪贴板插入画布文本框")
                            } else {
                                showStatus("剪贴板为空，请先点豆包复制按钮")
                            }
                        }
                    } label: {
                        Label("剪贴板 → 画布文本框", systemImage: "doc.on.clipboard")
                    }
                    Button {
                        Task { @MainActor in
                            if let clip = await readClipboardTextAsync() {
                                onInsertMindMapToCanvas(clip)
                                showStatus("已从剪贴板生成思维导图")
                            } else {
                                showStatus("剪贴板为空，请先点豆包复制按钮")
                            }
                        }
                    } label: {
                        Label("剪贴板 → 思维导图", systemImage: "point.3.connected.trianglepath.dotted")
                    }
                    if let onInsertFormulaToCanvas {
                        Button {
                            Task { @MainActor in
                                if let clip = await readClipboardTextAsync() {
                                    let formulas = AIFormulaExtractor.extractAll(from: clip, maxItems: 8)
                                    let formula = formulas.isEmpty ? clip : formulas.joined(separator: "\n")
                                    onInsertFormulaToCanvas(formula)
                                    showStatus(formulas.count > 1 ? "已从剪贴板提取 \(formulas.count) 条公式卡片" : "已从剪贴板插入公式卡片")
                                } else {
                                    showStatus("剪贴板为空，请先点豆包复制按钮")
                                }
                            }
                        } label: {
                            Label("剪贴板 → 公式卡片", systemImage: "x.squareroot")
                        }
                    }
                    Button {
                        Task { @MainActor in
                            if let clip = await readClipboardTextAsync() {
                                let cards = LearnFlashcard.parse(from: clip)
                                if !cards.isEmpty {
                                    onOpenFlashcards(cards)
                                    showStatus("已从剪贴板解析 \(cards.count) 张闪卡")
                                } else {
                                    showStatus("剪贴板中未检测到 Q:/A: 格式")
                                }
                            } else {
                                showStatus("剪贴板为空，请先点豆包复制按钮")
                            }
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
            .padding(.top, 2)
            .padding(.bottom, 8)
        }
        .onAppear {
            controller.claimPanelActivity(ownerID: ownerID, active: isActive)
            controller.ensureLoaded(useDesktopUA: useDesktopUA, isExpanded: isExpanded)
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 500_000_000)
                controller.refreshBackendStatus()
            }
        }
        .onChange(of: isActive) { _, active in
            controller.claimPanelActivity(ownerID: ownerID, active: active)
            if active {
                controller.ensureLoaded(useDesktopUA: useDesktopUA, isExpanded: isExpanded)
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    controller.refreshBackendStatus()
                }
            }
            if !active {
                activeActionTask?.cancel()
                activeActionTask = nil
                isReadingCanvas = false
                completedReplyLength = nil
                pendingBackfill = nil
                statusBannerTask?.cancel()
                statusBannerTask = nil
                statusBanner = nil
            }
        }
        .onDisappear {
            activeActionTask?.cancel()
            activeActionTask = nil
            isReadingCanvas = false
            controller.releasePanelActivity(ownerID: ownerID)
            completedReplyLength = nil
            pendingBackfill = nil
            statusBannerTask?.cancel()
            statusBannerTask = nil
            statusBanner = nil
        }
        .onChange(of: isExpanded) { _, expanded in
            controller.applyRecommendedZoom(isExpanded: expanded, force: false)
        }
        .onChange(of: useDesktopUA) { _, desktop in
            controller.setDesktopUA(desktop, isExpanded: isExpanded)
        }
        .confirmationDialog("清除豆包登录态并重新扫码？", isPresented: $isConfirmingLogout, titleVisibility: .visible) {
            Button("清除登录态并重新扫码", role: .destructive) {
                controller.stopWatchingReplyCompletion()
                completedReplyLength = nil
                pendingBackfill = nil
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
    private func resolveCanvasContextForCurrentScope() async -> String? {
        switch contextScope {
        case .lassoOnly:
            if let sel = selectionBanner?.trimmingCharacters(in: .whitespacesAndNewlines), !sel.isEmpty {
                return sel
            }
            showStatus("当前未圈选套索选区，请先用套索圈选或切回「自动上下文」")
            return nil
        case .fullCanvas:
            if let fullProvider = fullCanvasContextProvider {
                return await fullProvider()
            }
            return await canvasContextProvider()
        case .auto:
            if let sel = selectionBanner?.trimmingCharacters(in: .whitespacesAndNewlines), !sel.isEmpty {
                return sel
            }
            return await canvasContextProvider()
        }
    }

    @MainActor
    private func sendAdaptationPrompt() {
        let text = customPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let shouldAutoSend = autoSendEnabled
        activeActionTask?.cancel()
        controller.stopWatchingReplyCompletion()
        completedReplyLength = nil
        activeActionTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard !Task.isCancelled, isActive else { return }
            let baselineFingerprint = await controller.probeCurrentReplyFingerprint()
            guard !Task.isCancelled, isActive else { return }
            controller.injectPromptIntoInput(text, autoSend: shouldAutoSend) { injected, sent in
                guard isActive else { return }
                DiagnosticsService.log(
                    .feature,
                    level: .info,
                    source: "DoubaoWeb",
                    "发送 InkNote 适配提示词 | autoSend=\(shouldAutoSend) | 结果: \(sent ? "已填入并自动发送" : (injected ? "JS 自动填入成功" : "回退剪贴板"))"
                )
                if injected || sent {
                    startWatchingForReply(initialFingerprint: baselineFingerprint)
                }
                if sent {
                    showStatus("已填入并自动发送 InkNote 适配提示词")
                } else if injected {
                    showStatus("已填入 InkNote 适配提示词，点发送即可生效")
                } else {
                    UIPasteboard.general.string = text
                    showStatus("已复制适配提示词，请在豆包输入框粘贴发送")
                }
            }
        }
    }

    @MainActor
    private func sendCanvasWithAdaptation(autoSendOverride: Bool? = nil) {
        let adapt = customPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = adapt.isEmpty
            ? "以下是我在 InkNote 画布中的笔记内容，请结合它回答我："
            : "\(adapt)\n\n以下是我在 InkNote 画布中的当前笔记内容："
        sendCanvasContent(prefix: prefix, autoSendOverride: autoSendOverride, backfillTarget: .canvasText)
    }

    @MainActor
    private func sendCanvasContent(
        prefix: String,
        autoSendOverride: Bool? = nil,
        backfillTarget: DoubaoPendingBackfill? = nil
    ) {
        // When a Lasso screenshot is active (and user didn't explicitly pick Full Canvas), ALWAYS send the crisp image directly instead of error-prone OCR text!
        if lassoSnapshotImage != nil && contextScope != .fullCanvas {
            sendCanvasSnapshotToDoubao(
                customPromptText: prefix,
                backfillTarget: backfillTarget ?? .explain,
                autoSendOverride: autoSendOverride
            )
            return
        }
        guard !isReadingCanvas else { return }
        isReadingCanvas = true
        let shouldAutoSend = autoSendOverride ?? autoSendEnabled
        activeActionTask?.cancel()
        controller.stopWatchingReplyCompletion()
        completedReplyLength = nil
        activeActionTask = Task { @MainActor in
            defer { isReadingCanvas = false }
            try? await Task.sleep(nanoseconds: 60_000_000)
            guard !Task.isCancelled, isActive else { return }
            guard let sourceText = await resolveCanvasContextForCurrentScope(),
                  !Task.isCancelled,
                  isActive else {
                return
            }
            let trimmed = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
            let composed = trimmed.isEmpty
                ? prefix
                : "\(prefix)\n\n---\n\(trimmed)"
            let baselineFingerprint = await controller.probeCurrentReplyFingerprint()
            guard !Task.isCancelled, isActive else { return }
            controller.injectPromptIntoInput(composed, autoSend: shouldAutoSend) { injected, sent in
                guard isActive else { return }
                DiagnosticsService.log(
                    .feature,
                    level: .info,
                    source: "DoubaoWeb",
                    "发送画布内容到豆包 | 范围: \(contextScope.shortTitle) | 原文 \(trimmed.count) 字 | autoSend=\(shouldAutoSend) | injected=\(injected) | sent=\(sent)"
                )
                if let backfillTarget, injected || sent {
                    withAnimation(InkMotion.toast) {
                        pendingBackfill = backfillTarget
                    }
                }
                if injected || sent {
                    startWatchingForReply(initialFingerprint: baselineFingerprint)
                }
                if sent {
                    showStatus("已将画布内容（\(contextScope.shortTitle)）自动发送给豆包")
                } else if injected {
                    showStatus(shouldAutoSend ? "已填入豆包输入框（请手动点发送）" : "已将画布内容填入豆包输入框")
                } else {
                    UIPasteboard.general.string = composed
                    showStatus("已复制画布内容与指令，请在豆包输入框粘贴")
                }
            }
        }
    }

    @MainActor
    private func startWatchingForReply(initialFingerprint: String?) {
        guard controller.isPanelActive, isActive else { return }
        controller.startWatchingReplyCompletion(initialFingerprint: initialFingerprint) { len in
            guard controller.isPanelActive, isActive else { return }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            withAnimation(InkMotion.toast) {
                completedReplyLength = len
            }
            if pendingBackfill != nil {
                showStatus("豆包回复已完成（\(len)字），点击下方「回复后点此」即可一键回填", duration: 3_800_000_000)
            } else {
                showStatus("豆包回复已完成（\(len)字），可点「抓取→画布 / 转导图 / 闪卡」", duration: 3_800_000_000)
            }
        }
    }

    @MainActor
    private func runPendingBackfill(_ target: DoubaoPendingBackfill) {
        let onDone: (Bool) -> Void = { didSucceed in
            guard didSucceed else { return }
            withAnimation(InkMotion.toast) {
                completedReplyLength = nil
                pendingBackfill = nil
            }
        }
        switch target {
        case .canvasText, .explain:
            insertReplyOrClipboardToCanvas(completion: onDone)
        case .mindMap:
            insertMindMapFromReplyOrClipboard(completion: onDone)
        case .flashcards:
            openFlashcardsFromReplyOrClipboard(completion: onDone)
        case .table:
            insertTableFromReplyOrClipboard(completion: onDone)
        }
    }

    @MainActor
    private func sendCanvasSnapshotToDoubao(
        customPromptText: String? = nil,
        backfillTarget: DoubaoPendingBackfill = .explain,
        autoSendOverride: Bool? = nil
    ) {
        guard !isReadingCanvas else { return }
        isReadingCanvas = true
        let shouldAutoSend = autoSendOverride ?? autoSendEnabled
        activeActionTask?.cancel()
        controller.stopWatchingReplyCompletion()
        completedReplyLength = nil
        activeActionTask = Task { @MainActor in
            defer { isReadingCanvas = false }
            let image: UIImage?
            let isLasso: Bool
            if let lassoImg = lassoSnapshotImage {
                image = lassoImg
                isLasso = true
            } else if let provider = canvasSnapshotProvider {
                image = await provider()
                isLasso = false
            } else {
                image = nil
                isLasso = false
            }
            guard !Task.isCancelled, isActive else { return }
            guard let image else {
                showStatus("当前画布暂无可截取的图像内容")
                return
            }
            let prompt: String
            if let customPromptText, !customPromptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                prompt = customPromptText
            } else {
                prompt = isLasso
                    ? "请直接识别并详细讲解我圈选的这张 InkNote 手写/题目截图，给出思路拆解、标准 LaTeX 公式推导和结论："
                    : "请结合这张 InkNote 当前画布视野截图，帮我分析/讲解其中的核心题目或笔记要点："
            }
            let baselineFingerprint = await controller.probeCurrentReplyFingerprint()
            guard !Task.isCancelled, isActive else { return }
            controller.injectImageIntoInput(image, promptText: prompt, autoSend: shouldAutoSend) { attached, injected, sent in
                guard isActive else { return }
                withAnimation(InkMotion.toast) {
                    pendingBackfill = backfillTarget
                }
                if attached || injected || sent {
                    startWatchingForReply(initialFingerprint: baselineFingerprint)
                }
                if attached && sent {
                    showStatus(isLasso ? "已将套索高清原图与提问发送给豆包" : "已将画布截图与提问发送给豆包")
                } else if attached {
                    showStatus("已将选区原图与提问填入豆包，点发送即可")
                } else {
                    showStatus("已将选区原图复制到剪贴板！在豆包输入框点击「粘贴」即可发图")
                }
            }
        }
    }

    @MainActor
    private func insertTableFromReplyOrClipboard(completion: ((Bool) -> Void)? = nil) {
        guard let onInsertTableToCanvas else {
            completion?(false)
            return
        }
        grabReplyOrClipboard(onEmpty: {
            completion?(false)
        }) { text, _, fromClipboard in
            if let table = AIMarkdownTableExtractor.extract(from: text) {
                onInsertTableToCanvas(table.title, table.rows)
                showStatus(fromClipboard ? "已从剪贴板生成画布对比表格（\(table.rows.count)行）" : "已提取豆包表格并插入画布（\(table.rows.count)行）")
                completion?(true)
            } else {
                showStatus("未检测到 Markdown 表格，可先点「一键生成表格」")
                completion?(false)
            }
        }
    }

    @MainActor
    private func insertStickyFromReplyOrClipboard(completion: ((Bool) -> Void)? = nil) {
        guard let onInsertStickyToCanvas else {
            completion?(false)
            return
        }
        grabReplyOrClipboard(onEmpty: {
            completion?(false)
        }) { text, _, _ in
            let formatted = AIFormulaExtractor.normalizeParagraphSpacing(text)
            onInsertStickyToCanvas(formatted.isEmpty ? text : formatted)
            showStatus("已贴为画布便利贴卡片")
            completion?(true)
        }
    }

    @MainActor
    private func insertReplyOrClipboardToCanvas(completion: ((Bool) -> Void)? = nil) {
        grabReplyOrClipboard(onEmpty: {
            completion?(false)
        }) { text, fromSelection, fromClipboard in
            let formatted = AIFormulaExtractor.normalizeParagraphSpacing(text)
            onInsertTextToCanvas(formatted.isEmpty ? text : formatted)
            if fromSelection {
                showStatus("已将网页划选内容插入画布")
            } else if fromClipboard {
                showStatus("已从剪贴板插入画布文本框")
            } else {
                showStatus("已将豆包最新回复插入画布文本框")
            }
            completion?(true)
        }
    }

    @MainActor
    private func insertMindMapFromReplyOrClipboard(completion: ((Bool) -> Void)? = nil) {
        grabReplyOrClipboard(onEmpty: {
            completion?(false)
        }) { text, _, fromClipboard in
            onInsertMindMapToCanvas(text)
            showStatus(fromClipboard ? "已从剪贴板生成画布思维导图" : "已按 Markdown 结构生成画布思维导图")
            completion?(true)
        }
    }

    @MainActor
    private func openFlashcardsFromReplyOrClipboard(completion: ((Bool) -> Void)? = nil) {
        grabReplyOrClipboard(onEmpty: {
            completion?(false)
        }) { text, _, fromClipboard in
            let cards = LearnFlashcard.parse(from: text)
            if !cards.isEmpty {
                onOpenFlashcards(cards)
                showStatus(fromClipboard ? "已从剪贴板解析 \(cards.count) 张闪卡" : "已解析 \(cards.count) 张复习闪卡")
                completion?(true)
            } else {
                showStatus("未检测到 Q:/A: 格式，可先点「一键生成闪卡」发送指令")
                completion?(false)
            }
        }
    }

    @MainActor
    private func extractFormulaFromReplyOrClipboard(completion: ((Bool) -> Void)? = nil) {
        guard let onInsertFormulaToCanvas else {
            completion?(false)
            return
        }
        grabReplyOrClipboard(onEmpty: {
            completion?(false)
        }) { text, _, fromClipboard in
            let formulas = AIFormulaExtractor.extractAll(from: text, maxItems: 8)
            if !formulas.isEmpty {
                onInsertFormulaToCanvas(formulas.joined(separator: "\n"))
                if formulas.count > 1 {
                    showStatus(fromClipboard ? "已从剪贴板提取 \(formulas.count) 条公式并插入画布" : "已提取 \(formulas.count) 条公式并插入画布公式卡片")
                } else {
                    showStatus(fromClipboard ? "已从剪贴板提取公式并插入画布" : "已提取公式并插入画布公式卡片")
                }
                completion?(true)
            } else {
                showStatus("未检测到数学公式，可先让豆包输出 LaTeX 公式")
                completion?(false)
            }
        }
    }

    @MainActor
    private func grabReplyOrClipboard(
        onEmpty: (() -> Void)? = nil,
        _ onText: @escaping (_ text: String, _ fromSelection: Bool, _ fromClipboard: Bool) -> Void
    ) {
        controller.extractSelectionOrLatestReply { result in
            guard isActive else {
                onEmpty?()
                return
            }
            if let scraped = result.text, !scraped.isEmpty {
                let selInfo = result.matchedSelector ?? "unknown"
                DiagnosticsService.log(
                    .feature,
                    level: .info,
                    source: "DoubaoWeb",
                    "抓取豆包回复成功 | 来源: \(result.fromSelection ? "网页划选" : "最新回复") | 选择器: \(selInfo) | \(scraped.count) 字"
                )
                onText(scraped, result.fromSelection, false)
                return
            }

            if let clip = readClipboardTextSync() {
                DiagnosticsService.log(
                    .feature,
                    level: .info,
                    source: "DoubaoWeb",
                    "网页未抓取到回复（原因: \(result.reason)），回退使用剪贴板 (\(clip.count) 字)"
                )
                onText(clip, false, true)
            } else {
                DiagnosticsService.log(
                    .error,
                    level: .warn,
                    source: "DoubaoWeb",
                    "抓取豆包回复失败（原因: \(result.reason)）且剪贴板为空"
                )
                switch result.reason {
                case "still_loading":
                    showStatus("豆包尚未生成回复或仍在加载中，请稍候再抓取")
                case "no_assistant_reply":
                    showStatus("豆包尚未生成回复（剪贴板为空），请先提问或点复制")
                default:
                    showStatus("未抓到网页回复且剪贴板为空，可划选文字或点豆包复制")
                }
                onEmpty?()
            }
        }
    }

    @MainActor
    private func readClipboardTextSync() -> String? {
        guard UIPasteboard.general.hasStrings,
              let raw = UIPasteboard.general.string else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    @MainActor
    private func readClipboardTextAsync() async -> String? {
        readClipboardTextSync()
    }

    private func showStatus(_ text: String, duration: UInt64 = 2_600_000_000) {
        statusBannerTask?.cancel()
        withAnimation(InkMotion.toast) {
            statusBanner = text
        }
        statusBannerTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: duration)
            guard !Task.isCancelled else { return }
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

    private func workflowChip(_ title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .bold))
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(tint.opacity(0.11), in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(tint.opacity(0.20), lineWidth: 0.7)
            )
        }
        .buttonStyle(.liquidGlassPress(material: .tinted))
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
