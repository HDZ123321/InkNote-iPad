import Foundation
import UIKit
import WebKit

// MARK: - Doubao Web Backend Bridge Models

enum DoubaoBackendStatus: Equatable {
    case idle
    case loading
    case ready
    case loginRequired
    case captchaRequired
    case sending
    case generating(hint: String?)
    case error(String)

    var badgeText: String {
        switch self {
        case .idle:
            return "豆包引擎待命"
        case .loading:
            return "正在连接豆包..."
        case .ready:
            return "豆包网页引擎已就绪"
        case .loginRequired:
            return "需登录豆包网页"
        case .captchaRequired:
            return "需完成豆包安全验证"
        case .sending:
            return "正在发送至豆包..."
        case .generating(let hint):
            if let hint, !hint.isEmpty {
                return hint
            }
            return "豆包正在生成回复..."
        case .error:
            return "豆包连接受阻"
        }
    }

    var needsWebIntervention: Bool {
        switch self {
        case .loginRequired, .captchaRequired, .error:
            return true
        default:
            return false
        }
    }
}

struct DoubaoBackendSnapshot {
    let readyState: String
    let url: String
    let hasComposer: Bool
    let loginRequired: Bool
    let captchaRequired: Bool
    let isGenerating: Bool
    let assistantCount: Int
    let latestReplyText: String
    let latestReasoningText: String
    let latestStatusHint: String
    let latestFingerprint: String
    let composerLength: Int
}

enum DoubaoBackendError: LocalizedError {
    case webViewDetached
    case pageNotReady
    case loginRequired
    case captchaRequired
    case inputNotFound
    case imageAttachFailed
    case sendNotTriggered
    case timeoutNoReply
    case cancelled

    var errorDescription: String? {
        switch self {
        case .webViewDetached:
            return "豆包后台网页引擎尚未就绪，请稍候重试或点击「查看网页」激活。"
        case .pageNotReady:
            return "豆包网页仍在加载中，请稍候片刻重试，或点「查看网页」检查网络。"
        case .loginRequired:
            return "豆包网页版需要登录账号才能继续回复，请点击右侧「去扫码登录」完成后返回。"
        case .captchaRequired:
            return "豆包触发了人机安全验证，请点击右侧「查看网页」完成滑块或验证后返回。"
        case .inputNotFound:
            return "未在豆包网页中定位到输入框（可能停留在登录页或活动页），请点「查看网页」确认。"
        case .imageAttachFailed:
            return "图片未能自动挂入豆包网页输入框（原图已复制到剪贴板），可点「查看网页」直接粘贴发送。"
        case .sendNotTriggered:
            return "内容已填入豆包输入框但未能自动触发发送，请点「查看网页」手动轻点发送键。"
        case .timeoutNoReply:
            return "等待豆包网页回复超时，请点「查看网页」确认是否弹出登录框或网络波动。"
        case .cancelled:
            return "已停止本次生成。"
        }
    }

    var requiresWebViewSheet: Bool {
        switch self {
        case .loginRequired, .captchaRequired, .inputNotFound, .imageAttachFailed, .sendNotTriggered, .timeoutNoReply:
            return true
        default:
            return false
        }
    }
}

// MARK: - DoubaoWebController Streaming Backend Engine

extension DoubaoWebController {

    /// Lightweight + full-fidelity DOM snapshot probing login/captcha walls, composer readiness,
    /// streaming status, reasoning blocks, and clean Markdown/LaTeX text of the latest assistant reply.
    func probeBackendSnapshot(includeFullText: Bool = true) async -> DoubaoBackendSnapshot? {
        guard webView.window != nil else { return nil }
        let wantFullFlag = includeFullText ? "true" : "false"
        let js = """
        (function() {
            try {
                const wantFull = \(wantFullFlag);
                const href = String(window.location && window.location.href ? window.location.href : '');
                const readyState = String(document.readyState || '');

                function isVisibleBox(el, minW, minH) {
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
                    if (el.querySelector('textarea, [contenteditable="true"]')) return true;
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

                function isAssistantMessageNode(el) {
                    if (!el) return false;
                    let cur = el;
                    for (let i = 0; i < 4 && cur; i++) {
                        const tid = (cur.getAttribute && (cur.getAttribute('data-testid') || '') || '').toLowerCase();
                        const role = (cur.getAttribute && (cur.getAttribute('data-role') || '') || '').toLowerCase();
                        const cls = (typeof cur.className === 'string' ? cur.className : '').toLowerCase();
                        if (role === 'assistant' || tid.includes('receive_message') || cls.includes('bot-message') || cls.includes('ai-message')) {
                            return true;
                        }
                        if (role === 'user' || tid.includes('send_message') || tid.includes('user_message') || cls.includes('user-message')) {
                            return false;
                        }
                        cur = cur.parentElement;
                    }
                    return false;
                }

                // 1. Composer detection
                const composerSelectors = [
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
                let composer = null;
                for (const sel of composerSelectors) {
                    const list = Array.from(document.querySelectorAll(sel)).filter(el => isVisibleBox(el, 30, 16));
                    if (list.length > 0) {
                        composer = list[list.length - 1];
                        break;
                    }
                }
                const composerLength = composer
                    ? ((composer.tagName === 'TEXTAREA' || composer.tagName === 'INPUT') ? (composer.value || '') : (composer.innerText || composer.textContent || '')).trim().length
                    : 0;

                // 2. Login modal / QR wall & Captcha detection (strictly modal/page level to avoid false positives from header login links)
                let loginRequired = /\\/(login|passport|signin|oauth|sso)\\b/i.test(href);
                let captchaRequired = false;

                const modalCandidates = Array.from(document.querySelectorAll('[role="dialog"], [aria-modal="true"], [class*="modal"], [class*="dialog"], [class*="login"], [class*="passport"], [class*="captcha"], [class*="verify"]'));
                for (const el of modalCandidates) {
                    if (!isVisibleBox(el, 160, 120)) continue;
                    const style = window.getComputedStyle(el);
                    const pos = style.position;
                    const zIdx = parseInt(style.zIndex || '0', 10) || 0;
                    const isOverlayLike = (pos === 'fixed' || pos === 'absolute' || el.getAttribute('role') === 'dialog' || el.getAttribute('aria-modal') === 'true' || zIdx >= 50);
                    if (!isOverlayLike) continue;
                    const cls = (typeof el.className === 'string' ? el.className : '').toLowerCase();
                    const txt = (el.innerText || el.textContent || '').trim();
                    if (cls.includes('captcha') || cls.includes('secsdk') || txt.includes('安全验证') || txt.includes('拖动滑块') || txt.includes('完成拼图') || txt.includes('图形验证')) {
                        captchaRequired = true;
                        break;
                    }
                    const hasLoginWords = (
                        txt.includes('扫码登录') ||
                        txt.includes('手机号登录') ||
                        txt.includes('验证码登录') ||
                        txt.includes('抖音扫码') ||
                        txt.includes('登录后继续') ||
                        txt.includes('请先登录') ||
                        (txt.includes('登录') && (txt.includes('验证码') || txt.includes('扫码') || txt.includes('手机号')))
                    );
                    if (hasLoginWords && txt.length < 900) {
                        loginRequired = true;
                    }
                }
                if (!captchaRequired) {
                    const capIframes = Array.from(document.querySelectorAll('iframe[src*="captcha"], iframe[src*="verify"], iframe[src*="secsdk"]'));
                    if (capIframes.some(f => isVisibleBox(f, 120, 80))) {
                        captchaRequired = true;
                    }
                }

                // 3. Streaming / Generating detection
                let isGenerating = false;
                const stopSelectors = [
                    '[data-testid*="stop"]',
                    '[data-testid*="abort"]',
                    '[aria-label*="停止"]',
                    '[title*="停止"]',
                    '[aria-label*="终止"]',
                    '[class*="stop-generating"]',
                    '[class*="stop_generating"]',
                    '[class*="stop-btn"]',
                    'button[class*="stop"]'
                ];
                for (const sel of stopSelectors) {
                    const list = Array.from(document.querySelectorAll(sel));
                    if (list.some(el => {
                        if (el.closest('nav, header, aside')) return false;
                        if (el.disabled || el.getAttribute('aria-disabled') === 'true') return false;
                        return isVisibleBox(el, 10, 10);
                    })) {
                        isGenerating = true;
                        break;
                    }
                }
                if (!isGenerating) {
                    const streamingSelectors = [
                        '[class*="streaming"]',
                        '[class*="typing"]',
                        '[class*="loading-dots"]',
                        '[class*="loading-dot"]',
                        '[class*="generating"]',
                        '[class*="cursor-blink"]',
                        '[aria-busy="true"]'
                    ];
                    for (const sel of streamingSelectors) {
                        const list = Array.from(document.querySelectorAll(sel));
                        if (list.some(el => !el.closest('nav, header, aside') && isVisibleBox(el, 2, 2))) {
                            isGenerating = true;
                            break;
                        }
                    }
                }
                if (!isGenerating) {
                    const buttons = Array.from(document.querySelectorAll('button, [role="button"]'));
                    if (buttons.some(el => {
                        if (el.closest('nav, header, aside')) return false;
                        if (!isVisibleBox(el, 14, 14)) return false;
                        const label = ((el.getAttribute('aria-label') || '') + ' ' + (el.innerText || '')).toLowerCase();
                        return label.includes('停止生成') || label.includes('停止回答') || label.includes('stop generating');
                    })) {
                        isGenerating = true;
                    }
                }

                // 4. Clean Markdown + LaTeX extractor (with separated reasoning/deep-think block extraction)
                function convertDomToCleanMarkdown(rootNode) {
                    const tmp = document.createElement('div');
                    tmp.style.cssText = 'position:fixed; left:-99999px; top:0; white-space:pre-wrap;';
                    tmp.appendChild(rootNode);

                    tmp.querySelectorAll('button, [role="button"], [class*="action-bar"], [class*="message-action"], [class*="toolbar"], [class*="footer-action"], [class*="feedback"], [class*="suggest"], [class*="recommend"], [class*="follow-up"], style, script:not([type*="math/tex"])').forEach(el => {
                        el.remove();
                    });

                    tmp.querySelectorAll('.katex-display').forEach(el => {
                        if (!tmp.contains(el)) return;
                        const ann = el.querySelector('annotation[encoding="application/x-tex"], annotation');
                        const tex = ann && ann.textContent ? ann.textContent.trim() : '';
                        if (tex) {
                            el.replaceWith(document.createTextNode('\\n\\n$$' + tex + '$$\\n\\n'));
                        } else {
                            el.querySelectorAll('.katex-mathml').forEach(m => m.remove());
                        }
                    });
                    tmp.querySelectorAll('.katex').forEach(el => {
                        if (!tmp.contains(el)) return;
                        const ann = el.querySelector('annotation[encoding="application/x-tex"], annotation');
                        const tex = ann && ann.textContent ? ann.textContent.trim() : '';
                        if (tex) {
                            el.replaceWith(document.createTextNode('$' + tex + '$'));
                        } else {
                            el.querySelectorAll('.katex-mathml').forEach(m => m.remove());
                        }
                    });
                    tmp.querySelectorAll('mjx-container, [data-latex], [data-formula], [data-tex], script[type*="math/tex"]').forEach(el => {
                        let tex = (el.getAttribute('data-latex') || el.getAttribute('data-formula') || el.getAttribute('data-tex') || '').trim();
                        if (!tex) {
                            const ann = el.querySelector('annotation[encoding="application/x-tex"], annotation');
                            if (ann && ann.textContent) tex = ann.textContent.trim();
                        }
                        if (!tex && el.tagName === 'SCRIPT') tex = (el.textContent || '').trim();
                        if (tex) {
                            const isDisplay = el.getAttribute('display') === 'true' || (el.getAttribute('type') || '').includes('mode=display') || (typeof el.className === 'string' && el.className.includes('display'));
                            el.replaceWith(document.createTextNode(isDisplay ? ('\\n\\n$$' + tex + '$$\\n\\n') : ('$' + tex + '$')));
                        }
                    });

                    tmp.querySelectorAll('svg').forEach(el => el.remove());
                    tmp.querySelectorAll('br').forEach(br => br.replaceWith(document.createTextNode('\\n')));
                    tmp.querySelectorAll('hr').forEach(hr => hr.replaceWith(document.createTextNode('\\n\\n---\\n\\n')));

                    tmp.querySelectorAll('h1, h2, h3, h4, h5, h6').forEach(h => {
                        const level = parseInt(h.tagName.substring(1), 10) || 2;
                        const content = (h.textContent || '').trim();
                        if (content) {
                            h.replaceWith(document.createTextNode('\\n\\n' + '#'.repeat(level) + ' ' + content + '\\n\\n'));
                        }
                    });

                    tmp.querySelectorAll('pre').forEach(pre => {
                        const codeEl = pre.querySelector('code');
                        let lang = '';
                        if (codeEl && typeof codeEl.className === 'string') {
                            const m = codeEl.className.match(/language-([A-Za-z0-9_+#-]+)/);
                            if (m && m[1]) lang = m[1];
                        }
                        const code = (codeEl ? (codeEl.textContent || '') : (pre.textContent || '')).trim();
                        if (code) {
                            pre.replaceWith(document.createTextNode('\\n\\n```' + lang + '\\n' + code + '\\n```\\n\\n'));
                        }
                    });

                    tmp.querySelectorAll('table').forEach(tbl => {
                        const rows = Array.from(tbl.querySelectorAll('tr')).map(tr => {
                            const cells = Array.from(tr.querySelectorAll('th, td')).map(c => (c.textContent || '').replace(/\\s+/g, ' ').trim());
                            return cells.length ? ('| ' + cells.join(' | ') + ' |') : '';
                        }).filter(Boolean);
                        if (rows.length) {
                            if (rows.length >= 2 && !/^\\|\\s*[-:]+/.test(rows[1])) {
                                const colCount = rows[0].split('|').length - 2;
                                if (colCount > 0) {
                                    const sep = '| ' + Array(colCount).fill('---').join(' | ') + ' |';
                                    rows.splice(1, 0, sep);
                                }
                            }
                            tbl.replaceWith(document.createTextNode('\\n\\n' + rows.join('\\n') + '\\n\\n'));
                        }
                    });

                    const listItems = Array.from(tmp.querySelectorAll('li')).reverse();
                    listItems.forEach(li => {
                        if (!tmp.contains(li)) return;
                        li.querySelectorAll('p').forEach(lp => lp.append(document.createTextNode('\\n')));
                        const content = (li.textContent || '').trim();
                        if (content) {
                            let depth = 0;
                            let p = li.parentElement;
                            while (p && p !== tmp) {
                                if (p.tagName === 'UL' || p.tagName === 'OL') depth++;
                                p = p.parentElement;
                            }
                            const indent = '  '.repeat(Math.max(0, depth - 1));
                            li.replaceWith(document.createTextNode('\\n' + indent + '- ' + content));
                        }
                    });

                    Array.from(tmp.querySelectorAll('ul, ol')).forEach(list => {
                        if (!tmp.contains(list)) return;
                        if (list.parentElement && list.parentElement.closest('ul, ol')) return;
                        const content = (list.textContent || '').trim();
                        if (content) {
                            list.replaceWith(document.createTextNode('\\n\\n' + content + '\\n\\n'));
                        }
                    });

                    Array.from(tmp.querySelectorAll('p, [class*="paragraph"]')).reverse().forEach(p => {
                        if (!tmp.contains(p)) return;
                        if (p.querySelector('p, [class*="paragraph"], ul, ol, pre, table, blockquote, h1, h2, h3, h4, h5, h6')) return;
                        const content = (p.textContent || '').trim();
                        if (content) {
                            p.replaceWith(document.createTextNode('\\n\\n' + content + '\\n\\n'));
                        } else {
                            p.remove();
                        }
                    });

                    Array.from(tmp.querySelectorAll('blockquote')).reverse().forEach(bq => {
                        if (!tmp.contains(bq)) return;
                        const rawQuote = (bq.textContent || '').trim();
                        if (rawQuote) {
                            const quoted = rawQuote.split(/\\r?\\n/).map(line => line.trim() ? ('> ' + line.trim()) : '>').join('\\n');
                            bq.replaceWith(document.createTextNode('\\n\\n' + quoted + '\\n\\n'));
                        }
                    });

                    document.body.appendChild(tmp);
                    let text = '';
                    try {
                        text = (tmp.innerText || tmp.textContent || '').trim();
                    } finally {
                        tmp.remove();
                    }
                    return text
                        .replace(/\\r\\n?/g, '\\n')
                        .replace(/[ \\t]+\\n/g, '\\n')
                        .replace(/\\n[ \\t]+(?=\\n)/g, '\\n')
                        .replace(/\\n{3,}/g, '\\n\\n')
                        .trim();
                }

                function splitReasoningAndAnswer(node) {
                    const cloned = node.cloneNode(true);
                    const thinkSelectors = [
                        '[data-testid*="think"]',
                        '[data-testid*="reason"]',
                        '[class*="think-content"]',
                        '[class*="think_content"]',
                        '[class*="think-block"]',
                        '[class*="thought-chain"]',
                        '[class*="reasoning-content"]',
                        '[class*="deep-think"]'
                    ];
                    const reasoningParts = [];
                    const seenTexts = new Set();
                    for (const sel of thinkSelectors) {
                        const nodes = Array.from(cloned.querySelectorAll(sel));
                        for (const tn of nodes) {
                            if (!cloned.contains(tn)) continue;
                            const rawThink = convertDomToCleanMarkdown(tn.cloneNode(true));
                            if (rawThink && !seenTexts.has(rawThink)) {
                                seenTexts.add(rawThink);
                                reasoningParts.push(rawThink);
                            }
                            tn.remove();
                        }
                    }
                    cloned.querySelectorAll('[class*="think-header"], [class*="thinking-header"], [class*="think-title"], [class*="search-status"], [class*="search-result-bar"], [class*="reference-card"]').forEach(el => el.remove());
                    const answerBody = cloned.querySelector('[data-testid="message_text_content"], .flow-markdown-body') || cloned;
                    const answer = convertDomToCleanMarkdown(answerBody);
                    const reasoning = reasoningParts.join('\\n\\n').trim();
                    return { answer, reasoning };
                }

                // 5. Find assistant messages in strict DOM order (prefer container-level count first)
                const containerSelectors = [
                    '[data-testid="receive_message"]',
                    '[data-testid*="receive_message"]',
                    '[data-testid*="message"][data-role="assistant"]',
                    '[class*="bot-message"]',
                    '[class*="ai-message"]'
                ];
                let assistantNodes = [];
                for (const sel of containerSelectors) {
                    const list = Array.from(document.querySelectorAll(sel)).filter(el => {
                        if (!isVisibleBox(el, 20, 8)) return false;
                        if (isComposerOrChrome(el)) return false;
                        if (isUserMessageNode(el)) return false;
                        const txt = (el.innerText || el.textContent || '').trim();
                        return txt.length >= 1;
                    });
                    if (list.length > 0) {
                        assistantNodes = list;
                        break;
                    }
                }
                if (assistantNodes.length === 0) {
                    const fallbackSelectors = [
                        '.flow-markdown-body',
                        '[class*="assistant"] [class*="markdown"]',
                        '[class*="markdown-body"]',
                        '[class*="message-block"]',
                        'article'
                    ];
                    for (const sel of fallbackSelectors) {
                        const list = Array.from(document.querySelectorAll(sel)).filter(el => {
                            if (!isVisibleBox(el, 20, 8)) return false;
                            if (isComposerOrChrome(el)) return false;
                            if (isUserMessageNode(el)) return false;
                            const txt = (el.innerText || el.textContent || '').trim();
                            return txt.length >= 2;
                        });
                        if (list.length > 0) {
                            assistantNodes = list;
                            break;
                        }
                    }
                }

                // Deduplicate nested nodes (keep outermost matched containers)
                assistantNodes = assistantNodes.filter((el, idx, arr) => !arr.some((other, j) => j !== idx && other.contains(el)));
                assistantNodes.sort((a, b) => (a.compareDocumentPosition(b) & Node.DOCUMENT_POSITION_FOLLOWING) ? -1 : 1);

                const assistantCount = assistantNodes.length;
                const latestNode = assistantCount > 0 ? assistantNodes[assistantCount - 1] : null;
                let latestReplyText = '';
                let latestReasoningText = '';
                let latestStatusHint = '';
                let latestFingerprint = '';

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
                    if (compact.length > 0) {
                        latestFingerprint = assistantCount + ':' + compact.length + ':' + compact.slice(0, 28) + '|' + compact.slice(-28);
                    }

                    // Extract status hint if Doubao shows transient search / deep-thinking indicator
                    const statusEl = latestNode.querySelector('[class*="search-status"], [class*="think-header"], [class*="thinking-title"], [class*="status-text"]');
                    if (statusEl) {
                        const hintTxt = (statusEl.innerText || statusEl.textContent || '').replace(/\\s+/g, ' ').trim();
                        if (hintTxt.length > 0 && hintTxt.length <= 42) {
                            latestStatusHint = hintTxt;
                        }
                    }

                    if (wantFull) {
                        // Prefer inner text content wrapper when available to avoid sibling chrome
                        const contentTarget = latestNode.querySelector('[data-testid="message_text_content"], .flow-markdown-body') || latestNode;
                        const split = splitReasoningAndAnswer(latestNode);
                        if (split.reasoning.length > 0) {
                            latestReasoningText = split.reasoning;
                            latestReplyText = split.answer;
                        } else {
                            latestReplyText = convertDomToCleanMarkdown(contentTarget.cloneNode(true));
                        }
                    }
                }

                return {
                    readyState: readyState,
                    url: href,
                    hasComposer: !!composer,
                    loginRequired: !!loginRequired,
                    captchaRequired: !!captchaRequired,
                    isGenerating: !!isGenerating,
                    assistantCount: assistantCount,
                    latestReplyText: latestReplyText,
                    latestReasoningText: latestReasoningText,
                    latestStatusHint: latestStatusHint,
                    latestFingerprint: latestFingerprint,
                    composerLength: composerLength
                };
            } catch (e) {
                return null;
            }
        })();
        """

        return await withCheckedContinuation { cont in
            webView.evaluateJavaScript(js) { result, _ in
                guard let dict = result as? [String: Any] else {
                    Task { @MainActor in cont.resume(returning: nil) }
                    return
                }
                let snap = DoubaoBackendSnapshot(
                    readyState: (dict["readyState"] as? String) ?? "",
                    url: (dict["url"] as? String) ?? "",
                    hasComposer: (dict["hasComposer"] as? Bool) ?? ((dict["hasComposer"] as? NSNumber)?.boolValue ?? false),
                    loginRequired: (dict["loginRequired"] as? Bool) ?? ((dict["loginRequired"] as? NSNumber)?.boolValue ?? false),
                    captchaRequired: (dict["captchaRequired"] as? Bool) ?? ((dict["captchaRequired"] as? NSNumber)?.boolValue ?? false),
                    isGenerating: (dict["isGenerating"] as? Bool) ?? ((dict["isGenerating"] as? NSNumber)?.boolValue ?? false),
                    assistantCount: (dict["assistantCount"] as? NSNumber)?.intValue ?? (dict["assistantCount"] as? Int) ?? 0,
                    latestReplyText: ((dict["latestReplyText"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                    latestReasoningText: ((dict["latestReasoningText"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                    latestStatusHint: ((dict["latestStatusHint"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                    latestFingerprint: (dict["latestFingerprint"] as? String) ?? "",
                    composerLength: (dict["composerLength"] as? NSNumber)?.intValue ?? (dict["composerLength"] as? Int) ?? 0
                )
                Task { @MainActor in
                    cont.resume(returning: snap)
                }
            }
        }
    }

    /// Refreshes the published `backendStatus` badge without interrupting active streaming turns.
    func refreshBackendStatus() {
        guard !isStreamingBridgeTurn else { return }
        if isLoading {
            if case .loginRequired = backendStatus { } else if case .captchaRequired = backendStatus { } else {
                backendStatus = .loading
            }
        }
        Task { @MainActor [weak self] in
            guard let self, self.webView.window != nil, !self.isStreamingBridgeTurn else { return }
            guard let snap = await self.probeBackendSnapshot(includeFullText: false) else {
                if self.isLoading {
                    self.backendStatus = .loading
                }
                return
            }
            guard !self.isStreamingBridgeTurn else { return }
            if snap.captchaRequired {
                self.backendStatus = .captchaRequired
            } else if snap.loginRequired {
                self.backendStatus = .loginRequired
            } else if snap.hasComposer {
                self.backendStatus = snap.isGenerating ? .generating(hint: snap.latestStatusHint.isEmpty ? nil : snap.latestStatusHint) : .ready
            } else if self.isLoading || snap.readyState != "complete" {
                self.backendStatus = .loading
            } else {
                self.backendStatus = .loginRequired
            }
        }
    }

    /// Waits briefly for the Doubao SPA composer to mount after cold launch.
    private func waitUntilComposerReady(timeoutSeconds: Double = 9.0) async -> DoubaoBackendSnapshot? {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        var lastSnap: DoubaoBackendSnapshot? = nil
        while !Task.isCancelled && Date() < deadline {
            if let snap = await probeBackendSnapshot(includeFullText: false) {
                lastSnap = snap
                if snap.captchaRequired || snap.loginRequired || snap.hasComposer {
                    return snap
                }
            }
            try? await Task.sleep(nanoseconds: 320_000_000)
        }
        return lastSnap
    }

    /// Fallback trigger: dispatches Enter keydown/keypress/keyup on the focused Doubao composer.
    func pressEnterInComposer() async -> Bool {
        guard webView.window != nil else { return false }
        let js = """
        (function() {
            try {
                function isVisible(el) {
                    if (!el) return false;
                    const s = window.getComputedStyle(el);
                    if (s.display === 'none' || s.visibility === 'hidden' || parseFloat(s.opacity || '1') < 0.05) return false;
                    const r = el.getBoundingClientRect();
                    return r.width > 30 && r.height > 16;
                }
                const list = Array.from(document.querySelectorAll('textarea, [contenteditable="true"]')).filter(isVisible);
                const target = list.length > 0 ? list[list.length - 1] : null;
                if (!target) return false;
                target.focus();
                const opts = { key: 'Enter', code: 'Enter', keyCode: 13, which: 13, shiftKey: false, ctrlKey: false, metaKey: false, bubbles: true, cancelable: true };
                target.dispatchEvent(new KeyboardEvent('keydown', opts));
                target.dispatchEvent(new KeyboardEvent('keypress', opts));
                target.dispatchEvent(new KeyboardEvent('keyup', opts));
                return true;
            } catch (e) {
                return false;
            }
        })();
        """
        return await withCheckedContinuation { cont in
            webView.evaluateJavaScript(js) { res, _ in
                let ok = (res as? Bool) ?? ((res as? NSNumber)?.boolValue ?? false)
                Task { @MainActor in cont.resume(returning: ok) }
            }
        }
    }

    /// Clicks Doubao's live "Stop Generating" button in the hidden/active web page so aborting in native UI also stops backend generation.
    @discardableResult
    func stopWebGeneration() async -> Bool {
        guard webView.window != nil else { return false }
        let js = """
        (function() {
            try {
                function isVisible(el) {
                    if (!el) return false;
                    const s = window.getComputedStyle(el);
                    if (s.display === 'none' || s.visibility === 'hidden' || parseFloat(s.opacity || '1') < 0.1) return false;
                    const r = el.getBoundingClientRect();
                    return r.width >= 12 && r.height >= 12;
                }
                const sels = [
                    '[data-testid*="stop"]',
                    '[data-testid*="abort"]',
                    '[aria-label*="停止"]',
                    '[title*="停止"]',
                    '[class*="stop-generating"]',
                    '[class*="stop_generating"]',
                    '[class*="stop-btn"]',
                    'button[class*="stop"]'
                ];
                for (const sel of sels) {
                    const matched = Array.from(document.querySelectorAll(sel)).filter(el => !el.closest('nav, header, aside') && isVisible(el) && !el.disabled);
                    if (matched.length > 0) {
                        matched[matched.length - 1].click();
                        return true;
                    }
                }
                return false;
            } catch (e) {
                return false;
            }
        })();
        """
        return await withCheckedContinuation { cont in
            webView.evaluateJavaScript(js) { res, _ in
                let ok = (res as? Bool) ?? ((res as? NSNumber)?.boolValue ?? false)
                Task { @MainActor in cont.resume(returning: ok) }
            }
        }
    }

    /// Starts a clean new conversation in both the native bridge message list and the underlying Doubao web page.
    func startFreshWebSession() {
        stopWatchingReplyCompletion()
        isStreamingBridgeTurn = false
        hasSentSessionAdaptation = false
        bridgeMessages.removeAll()
        backendStatus = .loading
        goHome()
        DiagnosticsService.log(.feature, level: .info, source: "DoubaoBridge", "已清空原生对话并开启新的豆包网页会话")
    }

    /// Pulls the visible conversation turns from the live Doubao DOM into native `AIMessage` items
    /// (useful after chatting directly in raw web mode or switching to an existing Doubao thread).
    func syncMessagesFromWebPage() async -> [AIMessage] {
        guard webView.window != nil else { return [] }
        let js = """
        (function() {
            try {
                function isVisible(el) {
                    if (!el) return false;
                    const s = window.getComputedStyle(el);
                    if (s.display === 'none' || s.visibility === 'hidden' || parseFloat(s.opacity || '1') < 0.08) return false;
                    const r = el.getBoundingClientRect();
                    return r.width >= 20 && r.height >= 8;
                }
                function isChrome(el) {
                    if (!el) return true;
                    if (el.closest('textarea, input, [contenteditable="true"], [class*="input-box"], [class*="composer"], nav, header, footer, aside')) return true;
                    if (el.querySelector('textarea, [contenteditable="true"]')) return true;
                    return false;
                }
                function cleanText(rootNode) {
                    const tmp = document.createElement('div');
                    tmp.style.cssText = 'position:fixed; left:-99999px; top:0; white-space:pre-wrap;';
                    tmp.appendChild(rootNode);
                    tmp.querySelectorAll('button, [role="button"], [class*="action-bar"], [class*="message-action"], [class*="toolbar"], [class*="footer-action"], [class*="feedback"], [class*="suggest"], svg, style, script:not([type*="math/tex"])').forEach(e => e.remove());
                    tmp.querySelectorAll('.katex-display').forEach(el => {
                        if (!tmp.contains(el)) return;
                        const ann = el.querySelector('annotation[encoding="application/x-tex"], annotation');
                        const tex = ann && ann.textContent ? ann.textContent.trim() : '';
                        if (tex) el.replaceWith(document.createTextNode('\\n\\n$$' + tex + '$$\\n\\n'));
                        else el.querySelectorAll('.katex-mathml').forEach(m => m.remove());
                    });
                    tmp.querySelectorAll('.katex').forEach(el => {
                        if (!tmp.contains(el)) return;
                        const ann = el.querySelector('annotation[encoding="application/x-tex"], annotation');
                        const tex = ann && ann.textContent ? ann.textContent.trim() : '';
                        if (tex) el.replaceWith(document.createTextNode('$' + tex + '$'));
                        else el.querySelectorAll('.katex-mathml').forEach(m => m.remove());
                    });
                    tmp.querySelectorAll('br').forEach(br => br.replaceWith(document.createTextNode('\\n')));
                    tmp.querySelectorAll('h1, h2, h3, h4, h5, h6').forEach(h => {
                        const lvl = parseInt(h.tagName.substring(1), 10) || 2;
                        const c = (h.textContent || '').trim();
                        if (c) h.replaceWith(document.createTextNode('\\n\\n' + '#'.repeat(lvl) + ' ' + c + '\\n\\n'));
                    });
                    tmp.querySelectorAll('pre').forEach(pre => {
                        const codeEl = pre.querySelector('code');
                        const code = (codeEl ? (codeEl.textContent || '') : (pre.textContent || '')).trim();
                        if (code) pre.replaceWith(document.createTextNode('\\n\\n```\\n' + code + '\\n```\\n\\n'));
                    });
                    tmp.querySelectorAll('table').forEach(tbl => {
                        const rows = Array.from(tbl.querySelectorAll('tr')).map(tr => {
                            const cells = Array.from(tr.querySelectorAll('th, td')).map(c => (c.textContent || '').replace(/\\s+/g, ' ').trim());
                            return cells.length ? ('| ' + cells.join(' | ') + ' |') : '';
                        }).filter(Boolean);
                        if (rows.length) tbl.replaceWith(document.createTextNode('\\n\\n' + rows.join('\\n') + '\\n\\n'));
                    });
                    Array.from(tmp.querySelectorAll('li')).reverse().forEach(li => {
                        if (!tmp.contains(li)) return;
                        const c = (li.textContent || '').trim();
                        if (c) li.replaceWith(document.createTextNode('\\n- ' + c));
                    });
                    Array.from(tmp.querySelectorAll('p')).reverse().forEach(p => {
                        if (!tmp.contains(p)) return;
                        if (p.querySelector('p, ul, ol, pre, table, h1, h2, h3, h4, h5, h6')) return;
                        const c = (p.textContent || '').trim();
                        if (c) p.replaceWith(document.createTextNode('\\n\\n' + c + '\\n\\n'));
                        else p.remove();
                    });
                    document.body.appendChild(tmp);
                    let txt = '';
                    try { txt = (tmp.innerText || tmp.textContent || '').trim(); } finally { tmp.remove(); }
                    return txt.replace(/\\r\\n?/g, '\\n').replace(/\\n{3,}/g, '\\n\\n').trim();
                }

                const userNodes = Array.from(document.querySelectorAll('[data-testid="send_message"], [data-testid*="send_message"], [data-testid*="user_message"], [data-role="user"], [class*="user-message"]'))
                    .filter(el => isVisible(el) && !isChrome(el));
                const botNodes = Array.from(document.querySelectorAll('[data-testid="receive_message"], [data-testid*="receive_message"], [data-role="assistant"], [class*="bot-message"], [class*="ai-message"]'))
                    .filter(el => isVisible(el) && !isChrome(el));

                const dedup = arr => arr.filter((el, i, a) => !a.some((o, j) => j !== i && o.contains(el)));
                const combined = [
                    ...dedup(userNodes).map(el => ({ el, isUser: true })),
                    ...dedup(botNodes).map(el => ({ el, isUser: false }))
                ];
                combined.sort((a, b) => (a.el.compareDocumentPosition(b.el) & Node.DOCUMENT_POSITION_FOLLOWING) ? -1 : 1);

                const items = [];
                for (const entry of combined.slice(-30)) {
                    const hasImg = !!entry.el.querySelector('img[src^="http"], img[src^="blob:"], img[src^="data:"]');
                    const txt = cleanText(entry.el.cloneNode(true));
                    if (!txt && !hasImg) continue;
                    items.push({
                        isUser: entry.isUser,
                        content: txt || (entry.isUser ? '（已发送图片）' : ''),
                        hasImg: hasImg
                    });
                }
                return items;
            } catch (e) {
                return [];
            }
        })();
        """

        let rawItems: [[String: Any]] = await withCheckedContinuation { cont in
            webView.evaluateJavaScript(js) { res, _ in
                let arr = (res as? [[String: Any]]) ?? []
                Task { @MainActor in cont.resume(returning: arr) }
            }
        }

        let parsed: [AIMessage] = rawItems.compactMap { dict in
            let isUser = (dict["isUser"] as? Bool) ?? ((dict["isUser"] as? NSNumber)?.boolValue ?? false)
            let rawContent = ((dict["content"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawContent.isEmpty else { return nil }
            let hasImg = (dict["hasImg"] as? Bool) ?? ((dict["hasImg"] as? NSNumber)?.boolValue ?? false)
            let formatted = isUser ? rawContent : AIFormulaExtractor.normalizeParagraphSpacing(rawContent)
            return AIMessage(
                isUser: isUser,
                content: formatted.isEmpty ? rawContent : formatted,
                canImportAsMindMap: !isUser && rawContent.contains("#") && rawContent.contains("- "),
                attachedImageHint: (isUser && hasImg) ? "图片附件" : nil
            )
        }
        return parsed
    }

    private static func isTransientPlaceholderReply(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= 24 else { return false }
        let placeholders = [
            "思考中", "思考中...", "思考中…", "正在思考", "正在思考...", "正在思考…",
            "深度思考中", "深度思考中...", "联网搜索中", "正在搜索", "正在联网搜索",
            "分析中", "分析中...", "分析中…", "正在生成", "生成中..."
        ]
        return placeholders.contains(trimmed)
    }

    private func injectPromptAsync(
        _ text: String,
        autoSend: Bool,
        sendRetryAttempts: Int
    ) async -> (injected: Bool, sent: Bool) {
        await withCheckedContinuation { cont in
            injectPromptIntoInput(text, autoSend: autoSend, sendRetryAttempts: sendRetryAttempts) { injected, sent in
                cont.resume(returning: (injected, sent))
            }
        }
    }

    private func injectImageAsync(
        _ image: UIImage,
        promptText: String,
        autoSend: Bool
    ) async -> (attached: Bool, injected: Bool, sent: Bool) {
        await withCheckedContinuation { cont in
            injectImageIntoInput(image, promptText: promptText, autoSend: autoSend) { attached, injected, sent in
                cont.resume(returning: (attached, injected, sent))
            }
        }
    }

    /// Drives the hidden/live Doubao web page as a streaming AI backend:
    /// sends prompt (and optional lasso/viewport image), waits for generation, streams partial
    /// answer + deep-thinking reasoning back to the native UI, and returns the finalized result.
    func streamChatViaWebBackend(
        userPrompt: String,
        canvasContext: String,
        adaptationPrompt: String,
        attachedImage: UIImage?,
        isMindMap: Bool,
        onStatusHint: @escaping @MainActor (String) -> Void,
        onPartial: @escaping @MainActor (_ partialAnswer: String, _ partialReasoning: String?) -> Void
    ) async throws -> AIStreamResult {
        guard webView.window != nil else {
            backendStatus = .error("后台引擎未挂载")
            throw DoubaoBackendError.webViewDetached
        }

        stopWatchingReplyCompletion()
        isStreamingBridgeTurn = true
        backendStatus = .sending
        defer {
            isStreamingBridgeTurn = false
            if case .sending = backendStatus {
                refreshBackendStatus()
            } else if case .generating = backendStatus {
                refreshBackendStatus()
            }
        }

        onStatusHint("正在连接豆包网页引擎...")
        guard let readySnap = await waitUntilComposerReady(timeoutSeconds: 9.0) else {
            backendStatus = .error("豆包网页未响应")
            throw DoubaoBackendError.pageNotReady
        }
        guard !Task.isCancelled else { throw DoubaoBackendError.cancelled }

        if readySnap.captchaRequired {
            backendStatus = .captchaRequired
            throw DoubaoBackendError.captchaRequired
        }
        if readySnap.loginRequired {
            backendStatus = .loginRequired
            throw DoubaoBackendError.loginRequired
        }
        if !readySnap.hasComposer {
            backendStatus = .error("未检测到豆包输入框")
            throw DoubaoBackendError.inputNotFound
        }

        // Capture full pre-send baseline so we never accidentally capture the previous turn's reply
        let baselineSnap = await probeBackendSnapshot(includeFullText: true) ?? readySnap
        let baselineCount = baselineSnap.assistantCount
        let baselineFingerprint = baselineSnap.latestFingerprint
        let baselineText = baselineSnap.latestReplyText

        // Build clean outgoing payload sent to Doubao web (user's native bubble stays concise!)
        var payloadSections: [String] = []
        let cleanAdapt = adaptationPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !hasSentSessionAdaptation && !cleanAdapt.isEmpty {
            payloadSections.append("【InkNote 输出格式规范】\n\(cleanAdapt)")
        }
        let cleanContext = canvasContext.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanContext.isEmpty && attachedImage == nil {
            let cappedContext = cleanContext.count > 6000
                ? String(cleanContext.prefix(6000)) + "\n…（上下文过长已截断）"
                : cleanContext
            payloadSections.append("【InkNote 画布内容】\n\(cappedContext)")
        }
        if isMindMap {
            payloadSections.append("【要求】请仅输出标准 Markdown 思维导图层级（# 主题 / ## 分支 / - 要点），不要多余开场白或代码块围栏。\n\n\(userPrompt)")
        } else {
            payloadSections.append(userPrompt)
        }
        let outgoingPayload = payloadSections.joined(separator: "\n\n---\n\n")

        // Dispatch into Doubao composer (image + prompt OR text-only)
        let didSend: Bool
        if let image = attachedImage {
            onStatusHint("正在上传截图到豆包...")
            let res = await injectImageAsync(image, promptText: outgoingPayload, autoSend: true)
            guard !Task.isCancelled else { throw DoubaoBackendError.cancelled }
            if !res.attached {
                backendStatus = .error("图片需在网页中粘贴")
                throw DoubaoBackendError.imageAttachFailed
            }
            if !res.injected {
                backendStatus = .error("提示词注入失败")
                throw DoubaoBackendError.inputNotFound
            }
            if res.sent {
                didSend = true
            } else {
                // Fallback: wait briefly for upload completion then press Enter
                try? await Task.sleep(nanoseconds: 500_000_000)
                _ = await pressEnterInComposer()
                try? await Task.sleep(nanoseconds: 300_000_000)
                let postCheck = await probeBackendSnapshot(includeFullText: false)
                didSend = (postCheck?.composerLength == 0) || (postCheck?.isGenerating == true) || ((postCheck?.assistantCount ?? 0) > baselineCount)
            }
        } else {
            onStatusHint("正在发送提问到豆包...")
            let res = await injectPromptAsync(outgoingPayload, autoSend: true, sendRetryAttempts: 6)
            guard !Task.isCancelled else { throw DoubaoBackendError.cancelled }
            if !res.injected {
                backendStatus = .error("未找到豆包输入框")
                throw DoubaoBackendError.inputNotFound
            }
            if res.sent {
                didSend = true
            } else {
                _ = await pressEnterInComposer()
                try? await Task.sleep(nanoseconds: 300_000_000)
                let postCheck = await probeBackendSnapshot(includeFullText: false)
                didSend = (postCheck?.composerLength == 0) || (postCheck?.isGenerating == true) || ((postCheck?.assistantCount ?? 0) > baselineCount)
            }
        }

        if !didSend {
            // Check if clicking Send immediately triggered a login/captcha wall
            if let wallCheck = await probeBackendSnapshot(includeFullText: false) {
                if wallCheck.captchaRequired {
                    backendStatus = .captchaRequired
                    throw DoubaoBackendError.captchaRequired
                }
                if wallCheck.loginRequired {
                    backendStatus = .loginRequired
                    throw DoubaoBackendError.loginRequired
                }
            }
            backendStatus = .error("未能自动触发发送")
            throw DoubaoBackendError.sendNotTriggered
        }

        hasSentSessionAdaptation = true
        backendStatus = .generating(hint: "豆包正在接收并思考...")
        onStatusHint("豆包已收到，正在思考...")
        DiagnosticsService.log(
            .feature,
            level: .info,
            source: "DoubaoBridge",
            "原生界面已向豆包网页发送提问 | 图片=\(attachedImage != nil) | 字符数=\(outgoingPayload.count) | 基线消息数=\(baselineCount)"
        )

        // Streaming scrape loop (320ms cadence, auto-extends up to 180s for deep-thinking replies)
        let startTime = Date()
        var idleDeadline = startTime.addingTimeInterval(32.0)
        let hardMaxDeadline = startTime.addingTimeInterval(180.0)
        var sawGenerating = false
        var sawNewReplyNode = false
        var didRetryEnter = false
        var lastRawFingerprint = baselineFingerprint
        var lastEmittedAnswer = ""
        var lastEmittedReasoning = ""
        var stablePolls = 0

        while Date() < idleDeadline && Date() < hardMaxDeadline {
            try? await Task.sleep(nanoseconds: 320_000_000)
            if Task.isCancelled {
                _ = await stopWebGeneration()
                throw DoubaoBackendError.cancelled
            }
            guard webView.window != nil else {
                throw DoubaoBackendError.webViewDetached
            }

            // Fast lightweight probe first; only run heavy Markdown/KaTeX DOM transform when text changed!
            guard let lightSnap = await probeBackendSnapshot(includeFullText: false) else {
                continue
            }
            if lightSnap.captchaRequired {
                backendStatus = .captchaRequired
                throw DoubaoBackendError.captchaRequired
            }
            if lightSnap.loginRequired {
                backendStatus = .loginRequired
                throw DoubaoBackendError.loginRequired
            }

            let isNewTurn = (lightSnap.assistantCount > baselineCount)
                || (!lightSnap.latestFingerprint.isEmpty && lightSnap.latestFingerprint != baselineFingerprint)

            if lightSnap.isGenerating {
                sawGenerating = true
                idleDeadline = min(hardMaxDeadline, max(idleDeadline, Date().addingTimeInterval(28.0)))
            }

            // If after 7s nothing has started and text is still stuck in composer, try Enter once more
            if !sawGenerating && !isNewTurn && !didRetryEnter && Date().timeIntervalSince(startTime) > 7.0 && lightSnap.composerLength > 0 {
                didRetryEnter = true
                _ = await pressEnterInComposer()
            }

            let fingerprintChanged = isNewTurn && (lightSnap.latestFingerprint != lastRawFingerprint || !sawNewReplyNode)
            if isNewTurn {
                sawNewReplyNode = true
            }

            if fingerprintChanged {
                if let fullSnap = await probeBackendSnapshot(includeFullText: true) {
                    lastRawFingerprint = fullSnap.latestFingerprint
                    let rawAnswer = fullSnap.latestReplyText
                    let rawReasoning = fullSnap.latestReasoningText
                    let hint = fullSnap.latestStatusHint

                    if !hint.isEmpty {
                        backendStatus = .generating(hint: hint)
                        onStatusHint(hint)
                    } else if !rawReasoning.isEmpty && rawAnswer.isEmpty {
                        backendStatus = .generating(hint: "豆包正在深度思考...")
                        onStatusHint("豆包正在深度思考...")
                    } else if fullSnap.isGenerating {
                        backendStatus = .generating(hint: "豆包正在回复...")
                    }

                    let isPlaceholder = Self.isTransientPlaceholderReply(rawAnswer)
                    let effectiveAnswer: String
                    if isPlaceholder && fullSnap.isGenerating {
                        effectiveAnswer = ""
                        onStatusHint(rawAnswer)
                    } else if rawAnswer == baselineText && fullSnap.assistantCount <= baselineCount {
                        effectiveAnswer = ""
                    } else {
                        effectiveAnswer = rawAnswer
                    }

                    if !effectiveAnswer.isEmpty || !rawReasoning.isEmpty {
                        let formattedAnswer = effectiveAnswer.isEmpty ? "" : (AIFormulaExtractor.normalizeParagraphSpacing(effectiveAnswer).isEmpty ? effectiveAnswer : AIFormulaExtractor.normalizeParagraphSpacing(effectiveAnswer))
                        if formattedAnswer != lastEmittedAnswer || rawReasoning != lastEmittedReasoning {
                            lastEmittedAnswer = formattedAnswer
                            lastEmittedReasoning = rawReasoning
                            stablePolls = 0
                            idleDeadline = min(hardMaxDeadline, max(idleDeadline, Date().addingTimeInterval(24.0)))
                            onPartial(formattedAnswer, rawReasoning.isEmpty ? nil : rawReasoning)
                        }
                    }
                }
                continue
            }

            // Convergence checks when fingerprint is unchanged on this poll
            if lightSnap.isGenerating {
                stablePolls = 0
                if !lightSnap.latestStatusHint.isEmpty {
                    backendStatus = .generating(hint: lightSnap.latestStatusHint)
                    onStatusHint(lightSnap.latestStatusHint)
                }
                continue
            }

            if sawNewReplyNode && (!lastEmittedAnswer.isEmpty || !lastEmittedReasoning.isEmpty) {
                stablePolls += 1
                let requiredStablePolls = sawGenerating ? 3 : 4
                if stablePolls >= requiredStablePolls {
                    // Final clean scrape to capture any last-frame KaTeX / Markdown layout flush
                    if let finalSnap = await probeBackendSnapshot(includeFullText: true) {
                        let finalRaw = finalSnap.latestReplyText
                        if !finalRaw.isEmpty && !Self.isTransientPlaceholderReply(finalRaw) {
                            let formatted = AIFormulaExtractor.normalizeParagraphSpacing(finalRaw)
                            lastEmittedAnswer = formatted.isEmpty ? finalRaw : formatted
                        }
                        if !finalSnap.latestReasoningText.isEmpty {
                            lastEmittedReasoning = finalSnap.latestReasoningText
                        }
                    }
                    let finalAnswer = lastEmittedAnswer.isEmpty ? lastEmittedReasoning : lastEmittedAnswer
                    let finalReasoning: String? = (lastEmittedAnswer.isEmpty || lastEmittedReasoning.isEmpty) ? nil : lastEmittedReasoning
                    backendStatus = .ready
                    DiagnosticsService.log(
                        .feature,
                        level: .info,
                        source: "DoubaoBridge",
                        "豆包网页流式返回完成 | 正文 \(finalAnswer.count) 字 | 思考 \(finalReasoning?.count ?? 0) 字"
                    )
                    return AIStreamResult(
                        answer: finalAnswer,
                        reasoning: finalReasoning,
                        didFallbackFromVision: false
                    )
                }
            }
        }

        // Timeout fallback: if partial content was already captured, preserve it cleanly rather than discarding!
        if !lastEmittedAnswer.isEmpty {
            backendStatus = .ready
            return AIStreamResult(
                answer: lastEmittedAnswer,
                reasoning: lastEmittedReasoning.isEmpty ? nil : lastEmittedReasoning,
                didFallbackFromVision: false
            )
        }
        backendStatus = .error("等待回复超时")
        throw DoubaoBackendError.timeoutNoReply
    }
}
