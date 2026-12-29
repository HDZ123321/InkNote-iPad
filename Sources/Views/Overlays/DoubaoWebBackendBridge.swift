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

enum DoubaoWebFeature {
    case deepThink
    case webSearch

    var displayName: String {
        switch self {
        case .deepThink: return "深度思考"
        case .webSearch: return "联网搜索"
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
    let isThinkingOnly: Bool
    let hasActionBar: Bool
    let deepThinkEnabled: Bool
    let webSearchEnabled: Bool
    let assistantCount: Int
    let userCount: Int
    let hasUnseenAssistantNode: Bool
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
            return "豆包后台网页引擎尚未就绪，请稍候重试或点击「网页」激活。"
        case .pageNotReady:
            return "豆包网页仍在加载中，请稍候片刻重试，或点「网页」检查网络。"
        case .loginRequired:
            return "豆包网页版需要登录账号才能继续回复，请点击右侧「去扫码登录」完成后返回。"
        case .captchaRequired:
            return "豆包触发了人机安全验证，请点击右侧「查看网页」完成滑块或验证后返回。"
        case .inputNotFound:
            return "未在豆包网页中定位到输入框（可能停留在登录页或活动页），请点「网页」确认。"
        case .imageAttachFailed:
            return "图片未能自动挂入豆包网页输入框（原图已复制到剪贴板），可点「网页」直接粘贴发送。"
        case .sendNotTriggered:
            return "内容已填入豆包输入框但未能自动触发发送，请点「网页」手动轻点发送键。"
        case .timeoutNoReply:
            return "等待豆包正式回复超时，请点「网页」确认是否仍在深度思考、弹出登录框或网络波动。"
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

    /// Shared JS helper snippets embedded into live probe, history sync & manual web scrape scripts so
    /// reasoning-chain stripping, 4-layer React-Fiber/MathML/KaTeX-HTML LaTeX recovery, and Markdown formatting stay 100% consistent.
    static let sharedDomExtractionHelpersJS = """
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

                const thinkPhraseRegex = /^(已深度思考|深度思考|正在深度思考|已完成深度思考|思考了\\s*\\d+|正在思考|思考中|思考过程|已完成思考|已思考|思考完成|正在分析图片|正在识别图片|正在理解图片|分析用户输入意图|分析用户意图|理解用户意图|理解用户需求|分析用户需求|分析问题|拆解问题|构思回复|规划回答|检索相关信息|正在联网搜索|联网搜索中|正在搜索|搜索中|已搜索|已查阅|参考了\\s*\\d+\\s*篇|已阅读\\s*\\d+\\s*篇|搜索到\\s*\\d+\\s*条|找到\\s*\\d+\\s*篇)/;

                function isThinkPhaseTitleText(str) {
                    const t = (str || '')
                        .replace(/^[^\\u4e00-\\u9fffA-Za-z0-9]+/, '')
                        .replace(/\\s+/g, ' ')
                        .trim();
                    if (!t || t.length > 56) return false;
                    if (thinkPhraseRegex.test(t)) return true;
                    if (/^(分析|理解|梳理|拆解|判断|识别|思考|检索|查找|搜索).{1,18}(意图|需求|问题|题意|信息|资料|回复|答案|图片)[\\.。…]*$/.test(t)) {
                        return true;
                    }
                    if (/^(已)?深度思考\\s*[·•\\(（]?\\s*(用时)?\\s*\\d+/.test(t)) {
                        return true;
                    }
                    return false;
                }

                function hasReasoningMarker(el) {
                    if (!el || el.nodeType !== 1) return false;
                    const tid = ((el.getAttribute && el.getAttribute('data-testid')) || '').toLowerCase();
                    const cls = (typeof el.className === 'string' ? el.className : '').toLowerCase();
                    const role = ((el.getAttribute && el.getAttribute('data-role')) || '').toLowerCase();
                    const aria = ((el.getAttribute && el.getAttribute('aria-label')) || '').toLowerCase();
                    if (
                        tid.includes('think') || tid.includes('reason') || tid.includes('thought') ||
                        tid.includes('cot') || tid.includes('chain_of_thought') || tid.includes('search_process') ||
                        tid.includes('search-process') || tid.includes('deep_think') || tid.includes('process_card') ||
                        role === 'reasoning' || role === 'thought' ||
                        aria.includes('思考过程') || aria.includes('深度思考') ||
                        cls.includes('think') || cls.includes('reason') || cls.includes('thought') ||
                        cls.includes('cot-') || cls.includes('cot_') || cls.includes('deep-think') ||
                        cls.includes('search-step') || cls.includes('search-process') || cls.includes('process-card') ||
                        cls.includes('intent')
                    ) {
                        return true;
                    }
                    if ((el.tagName || '').toUpperCase() === 'DETAILS') {
                        const summary = el.querySelector('summary');
                        const st = (summary ? (summary.innerText || summary.textContent || '') : '').trim();
                        if (!st || isThinkPhaseTitleText(st) || st.includes('思考') || st.includes('搜索')) {
                            return true;
                        }
                    }
                    return false;
                }

                function hasCompletedActionBar(node) {
                    if (!node) return false;
                    function isInsideCodeBlock(el) {
                        return !!(el && el.closest && el.closest('pre, code, [class*="code-block"], [class*="code_block"], [class*="code-header"], [class*="code-toolbar"], [class*="highlight"]'));
                    }
                    const actionSelectors = [
                        '[data-testid*="message_action"]',
                        '[data-testid*="action_bar"]',
                        '[data-testid*="message_copy"]',
                        '[data-testid*="like"]',
                        '[data-testid*="regenerate"]',
                        '[class*="action-bar"]',
                        '[class*="message-action"]',
                        '[class*="footer-action"]',
                        '[aria-label*="重新生成"]',
                        '[aria-label*="点赞"]',
                        '[aria-label*="赞同"]',
                        '[aria-label*="朗读"]',
                        '[title*="重新生成"]',
                        '[aria-label*="复制"]',
                        '[title*="复制"]'
                    ];
                    for (const sel of actionSelectors) {
                        const found = Array.from(node.querySelectorAll(sel));
                        if (found.some(el => !isInsideCodeBlock(el) && isVisibleBox(el, 10, 10))) {
                            return true;
                        }
                    }
                    // Also check ONLY immediate non-message sibling footer right after node (NEVER scan parent across previous turns!)
                    const nextSib = node.nextElementSibling;
                    if (nextSib && !isUserMessageNode(nextSib) && !nextSib.matches('[data-testid*="receive_message"], [data-testid*="send_message"], [class*="bot-message"], [class*="ai-message"]')) {
                        const btns = Array.from(nextSib.querySelectorAll('button, [role="button"]')).filter(el => {
                            if (isInsideCodeBlock(el)) return false;
                            if (!isVisibleBox(el, 12, 12)) return false;
                            const label = ((el.getAttribute('aria-label') || '') + ' ' + (el.getAttribute('title') || '') + ' ' + (el.innerText || '')).toLowerCase();
                            return label.includes('复制') || label.includes('重新生成') || label.includes('点赞') || label.includes('朗读') || label.includes('copy') || label.includes('regenerate');
                        });
                        if (btns.length > 0) return true;
                    }
                    return false;
                }

                function stripOuterMathDelimiters(raw) {
                    let s = String(raw || '').trim();
                    if (!s) return '';
                    if (s.startsWith('$$') && s.endsWith('$$') && s.length > 4) {
                        s = s.slice(2, -2).trim();
                    } else if (s.startsWith('\\\\[') && s.endsWith('\\\\]') && s.length > 4) {
                        s = s.slice(2, -2).trim();
                    } else if (s.startsWith('\\\\(') && s.endsWith('\\\\)') && s.length > 4) {
                        s = s.slice(2, -2).trim();
                    } else if (s.startsWith('$') && s.endsWith('$') && s.length > 2 && !s.slice(1, -1).includes('$')) {
                        s = s.slice(1, -1).trim();
                    }
                    return s;
                }

                function isLikelyRawLatexCandidate(val) {
                    if (typeof val !== 'string') return false;
                    const s = stripOuterMathDelimiters(val);
                    if (!s || s.length > 1800) return false;
                    if (/<\\/?(div|span|p|br|table|svg|button|section)\\b/i.test(s)) return false;
                    // Reject huge Chinese prose paragraphs mistakenly read from an outer markdown container
                    const cjk = (s.match(/[\\u4e00-\\u9fff]/g) || []).length;
                    if (cjk > 24 && !s.includes('\\\\frac') && !s.includes('\\\\int') && !s.includes('\\\\begin')) return false;
                    return true;
                }

                function hasMathSyntaxCue(val) {
                    const s = stripOuterMathDelimiters(val);
                    if (!s || s.length > 600) return false;
                    return /[\\\\^_{}=+-]|\\b(sin|cos|tan|lim|log|ln|exp|sqrt|frac|int|sum)\\b|[α-ωΑ-Ω∫∑√±×÷≤≥≠≈∞]/.test(s) || /^[A-Za-z0-9()\\[\\],.\\s]{1,24}$/.test(s);
                }

                function extractLatexFromPropsObj(props) {
                    if (!props || typeof props !== 'object') return '';
                    const strictMathKeys = ['math', 'latex', 'tex', 'formula', 'rawLatex', 'formulaText', 'expression'];
                    for (const k of strictMathKeys) {
                        if (typeof props[k] === 'string' && isLikelyRawLatexCandidate(props[k])) {
                            return stripOuterMathDelimiters(props[k]);
                        }
                    }
                    const genericKeys = ['raw', 'code', 'value'];
                    for (const k of genericKeys) {
                        if (typeof props[k] === 'string' && isLikelyRawLatexCandidate(props[k]) && hasMathSyntaxCue(props[k])) {
                            return stripOuterMathDelimiters(props[k]);
                        }
                    }
                    if (props.node && typeof props.node === 'object') {
                        for (const k of ['math', 'latex', 'value', 'raw']) {
                            if (typeof props.node[k] === 'string' && isLikelyRawLatexCandidate(props.node[k]) && (k === 'math' || k === 'latex' || hasMathSyntaxCue(props.node[k]))) {
                                return stripOuterMathDelimiters(props.node[k]);
                            }
                        }
                    }
                    return '';
                }

                function probeReactFiberLatex(liveEl, stopRoot) {
                    if (!liveEl) return '';
                    const baseLen = (liveEl.textContent || '').length;
                    let cur = liveEl;
                    // Limit upward walk to self + immediate wrapper (<= 2 steps) to avoid bleeding parent prose props
                    for (let step = 0; step < 2 && cur; step++) {
                        if (step > 0) {
                            const mathCount = cur.querySelectorAll ? cur.querySelectorAll('.katex, mjx-container').length : 0;
                            if (mathCount > 1) break;
                            if ((cur.textContent || '').length > baseLen + 20) break;
                        }
                        try {
                            const keys = Object.keys(cur);
                            for (const key of keys) {
                                if (key.startsWith('__reactProps$')) {
                                    const found = extractLatexFromPropsObj(cur[key]);
                                    if (found) return found;
                                } else if (key.startsWith('__reactFiber$') || key.startsWith('__reactInternalInstance$')) {
                                    let fiber = cur[key];
                                    for (let f = 0; f < 3 && fiber; f++) {
                                        const found = extractLatexFromPropsObj(fiber.memoizedProps || fiber.pendingProps);
                                        if (found) return found;
                                        fiber = fiber.return;
                                    }
                                }
                            }
                        } catch (e) {}
                        if (cur === stopRoot) break;
                        cur = cur.parentElement;
                    }
                    return '';
                }

                const inkNoteMathNodeSelector = '.katex-display, .katex, [class*="math-display"], [class*="math-inline"], [class*="inline-math"], [class*="formula-block"], mjx-container, math';

                function cloneWithMathAnnotations(liveRoot) {
                    const cloned = liveRoot.cloneNode(true);
                    try {
                        const liveMaths = Array.from(liveRoot.querySelectorAll(inkNoteMathNodeSelector));
                        const clonedMaths = Array.from(cloned.querySelectorAll(inkNoteMathNodeSelector));
                        const count = Math.min(liveMaths.length, clonedMaths.length);
                        for (let i = 0; i < count; i++) {
                            const liveM = liveMaths[i];
                            const clonedM = clonedMaths[i];
                            if (clonedM.getAttribute('data-inknote-tex')) continue;
                            // Check attributes on live element or immediate single-formula parent wrapper first
                            let attrTex = (liveM.getAttribute('data-latex') || liveM.getAttribute('data-formula') || liveM.getAttribute('data-tex') || liveM.getAttribute('data-math') || liveM.getAttribute('data-raw') || liveM.getAttribute('data-value') || '').trim();
                            if (!attrTex && liveM.parentElement && liveM.parentElement !== liveRoot) {
                                const p = liveM.parentElement;
                                if (p.querySelectorAll('.katex, mjx-container').length <= 1) {
                                    attrTex = (p.getAttribute('data-latex') || p.getAttribute('data-formula') || p.getAttribute('data-tex') || p.getAttribute('data-math') || p.getAttribute('data-raw') || '').trim();
                                }
                            }
                            if (attrTex) {
                                clonedM.setAttribute('data-inknote-tex', stripOuterMathDelimiters(attrTex));
                                continue;
                            }
                            const fiberTex = probeReactFiberLatex(liveM, liveRoot);
                            if (fiberTex) {
                                clonedM.setAttribute('data-inknote-tex', fiberTex);
                            }
                        }
                    } catch (e) {}
                    return cloned;
                }

                function convertDomToCleanMarkdown(rootNode) {
                    const tmp = document.createElement('div');
                    tmp.style.cssText = 'position:fixed; left:-99999px; top:0; white-space:pre-wrap;';
                    tmp.appendChild(rootNode);

                    tmp.querySelectorAll('button, [role="button"], [class*="action-bar"], [class*="message-action"], [class*="toolbar"], [class*="footer-action"], [class*="feedback"], [class*="suggest"], [class*="recommend"], [class*="follow-up"], [class*="follow_up"], [class*="related-question"], [data-testid*="follow_up"], [data-testid*="suggest"], [class*="citation"], [class*="footnote"], [class*="search-ref"], [class*="source-card"], [class*="search-card"], [data-testid*="citation"], sup:has(a), style, script:not([type*="math/tex"])').forEach(el => {
                        el.remove();
                    });

                    // Preserve code blocks and inline code spans verbatim before math/markdown passes touch them
                    const preservedCodeBlocks = [];
                    const preservedInlineCodes = [];
                    tmp.querySelectorAll('pre').forEach(pre => {
                        if (!tmp.contains(pre)) return;
                        const codeEl = pre.querySelector('code');
                        let lang = '';
                        if (codeEl && typeof codeEl.className === 'string') {
                            const m = codeEl.className.match(/language-([A-Za-z0-9_+#-]+)/);
                            if (m && m[1]) lang = m[1];
                        }
                        const rawCode = (codeEl ? (codeEl.textContent || '') : (pre.textContent || ''))
                            .replace(/\\r\\n?/g, '\\n')
                            .replace(/^\\n+|\\n+$/g, '');
                        if (rawCode) {
                            const token = 'INKNOTECODEBLOCK' + preservedCodeBlocks.length + 'ENDTOKEN';
                            preservedCodeBlocks.push('\\n\\n```' + lang + '\\n' + rawCode + '\\n```\\n\\n');
                            pre.replaceWith(document.createTextNode('\\n\\n' + token + '\\n\\n'));
                        } else {
                            pre.remove();
                        }
                    });
                    tmp.querySelectorAll('code').forEach(codeEl => {
                        if (!tmp.contains(codeEl) || codeEl.closest('pre')) return;
                        const rawInline = (codeEl.textContent || '').replace(/\\r?\\n/g, ' ').trim();
                        if (!rawInline) return;
                        const fence = rawInline.includes('`') ? '``' : '`';
                        const pad = (fence === '``' && (rawInline.startsWith('`') || rawInline.endsWith('`'))) ? ' ' : '';
                        const token = 'INKNOTEINLINECODE' + preservedInlineCodes.length + 'ENDTOKEN';
                        preservedInlineCodes.push(fence + pad + rawInline + pad + fence);
                        codeEl.replaceWith(document.createTextNode(token));
                    });

                    function normalizeMathGlyphs(str) {
                        if (!str) return '';
                        return str
                            .replace(/[\\u200B-\\u200D\\uFEFF\\u2061\\u2062]/g, '')
                            .replace(/\\u00A0/g, ' ')
                            .replace(/∬/g, '\\\\iint ')
                            .replace(/∭/g, '\\\\iiint ')
                            .replace(/∮/g, '\\\\oint ')
                            .replace(/∫/g, '\\\\int ')
                            .replace(/∑/g, '\\\\sum ')
                            .replace(/∏/g, '\\\\prod ')
                            .replace(/∞/g, '\\\\infty ')
                            .replace(/−/g, '-')
                            .replace(/×/g, ' \\\\times ')
                            .replace(/÷/g, ' \\\\div ')
                            .replace(/±/g, ' \\\\pm ')
                            .replace(/∓/g, ' \\\\mp ')
                            .replace(/·/g, ' \\\\cdot ')
                            .replace(/≤/g, ' \\\\leq ')
                            .replace(/≥/g, ' \\\\geq ')
                            .replace(/≠/g, ' \\\\neq ')
                            .replace(/≈/g, ' \\\\approx ')
                            .replace(/→/g, ' \\\\to ')
                            .replace(/⇒/g, ' \\\\Rightarrow ');
                    }

                    // Layer 3: Full MathML -> LaTeX reconstructor (including <munder>, <munderover>, <mfrac>, <mtable>, <mfenced>)
                    function mathmlNodeToLatex(node) {
                        if (!node) return '';
                        if (node.nodeType === 3) {
                            return normalizeMathGlyphs((node.textContent || '').replace(/\\s+/g, ' ').trim());
                        }
                        if (node.nodeType !== 1) return '';
                        const tag = (node.localName || node.tagName || '').toLowerCase();
                        if (tag === 'annotation' || tag === 'annotation-xml') return '';
                        const childEls = Array.from(node.children || []);
                        const joinChildren = () => Array.from(node.childNodes || []).map(mathmlNodeToLatex).join('');
                        if (tag === 'msup' && childEls.length >= 2) {
                            return mathmlNodeToLatex(childEls[0]) + '^{' + mathmlNodeToLatex(childEls[1]) + '}';
                        }
                        if (tag === 'msub' && childEls.length >= 2) {
                            return mathmlNodeToLatex(childEls[0]) + '_{' + mathmlNodeToLatex(childEls[1]) + '}';
                        }
                        if (tag === 'msubsup' && childEls.length >= 3) {
                            return mathmlNodeToLatex(childEls[0]) + '_{' + mathmlNodeToLatex(childEls[1]) + '}^{' + mathmlNodeToLatex(childEls[2]) + '}';
                        }
                        if (tag === 'munder' && childEls.length >= 2) {
                            const base = mathmlNodeToLatex(childEls[0]);
                            const under = mathmlNodeToLatex(childEls[1]);
                            if (under === '_' || under === '¯' || under === 'ˉ') return '\\\\underline{' + base + '}';
                            return base + '_{' + under + '}';
                        }
                        if (tag === 'munderover' && childEls.length >= 3) {
                            const base = mathmlNodeToLatex(childEls[0]);
                            const under = mathmlNodeToLatex(childEls[1]);
                            const over = mathmlNodeToLatex(childEls[2]);
                            return base + '_{' + under + '}^{' + over + '}';
                        }
                        if (tag === 'mfrac' && childEls.length >= 2) {
                            return '\\\\frac{' + mathmlNodeToLatex(childEls[0]) + '}{' + mathmlNodeToLatex(childEls[1]) + '}';
                        }
                        if (tag === 'msqrt') {
                            return '\\\\sqrt{' + joinChildren() + '}';
                        }
                        if (tag === 'mroot' && childEls.length >= 2) {
                            return '\\\\sqrt[' + mathmlNodeToLatex(childEls[1]) + ']{' + mathmlNodeToLatex(childEls[0]) + '}';
                        }
                        if (tag === 'mover' && childEls.length >= 2) {
                            const base = mathmlNodeToLatex(childEls[0]);
                            const over = (childEls[1].textContent || '').trim();
                            if (over === '¯' || over === 'ˉ' || over === '-') return '\\\\overline{' + base + '}';
                            if (over === '→' || over === '⃗') return '\\\\vec{' + base + '}';
                            if (over === '^' || over === 'ˆ') return '\\\\hat{' + base + '}';
                            if (over === '~' || over === '˜') return '\\\\tilde{' + base + '}';
                            if (over === '˙' || over === '.') return '\\\\dot{' + base + '}';
                            return base + '^{' + mathmlNodeToLatex(childEls[1]) + '}';
                        }
                        if (tag === 'mfenced') {
                            const open = node.getAttribute('open') !== null ? node.getAttribute('open') : '(';
                            const close = node.getAttribute('close') !== null ? node.getAttribute('close') : ')';
                            return open + joinChildren() + close;
                        }
                        if (tag === 'mtable') {
                            const directRows = Array.from(node.querySelectorAll('mtr')).filter(tr => tr.closest('mtable') === node);
                            const mrows = directRows.map(tr => {
                                const directCells = Array.from(tr.querySelectorAll('mtd')).filter(td => td.closest('mtr') === tr);
                                return directCells.map(td => mathmlNodeToLatex(td)).join(' & ');
                            }).filter(Boolean);
                            return mrows.length > 0 ? ('\\\\begin{aligned} ' + mrows.join(' \\\\\\\\ ') + ' \\\\end{aligned}') : joinChildren();
                        }
                        if (tag === 'mo') {
                            const rawOp = (node.textContent || '').trim();
                            if (rawOp === '∫') return '\\\\int ';
                            if (rawOp === '∬') return '\\\\iint ';
                            if (rawOp === '∭') return '\\\\iiint ';
                            if (rawOp === '∮') return '\\\\oint ';
                            if (rawOp === '∑') return '\\\\sum ';
                            if (rawOp === '∏') return '\\\\prod ';
                            const op = normalizeMathGlyphs(rawOp);
                            return (op === '=' || op === '+' || op === '-' || op === ',') ? (' ' + op + ' ') : op;
                        }
                        if (tag === 'mi' || tag === 'mn' || tag === 'mtext') {
                            return normalizeMathGlyphs((node.textContent || '').trim());
                        }
                        if (tag === 'semantics') {
                            const ann = node.querySelector('annotation[encoding="application/x-tex"], annotation');
                            if (ann && ann.textContent && ann.textContent.trim()) {
                                return stripOuterMathDelimiters(ann.textContent.trim());
                            }
                            return childEls.length > 0 ? mathmlNodeToLatex(childEls[0]) : joinChildren();
                        }
                        return joinChildren();
                    }

                    // Layer 4: Visual .katex-html AST Reconstructor (handles Doubao KaTeX output:'html' with zero <math>/<annotation>!)
                    // Uses CSS style.top physical ordering (smaller/more-negative top = physically higher = numerator/superscript;
                    // larger/more-positive top = physically lower = denominator/subscript) so fractions & integral limits NEVER flatten or invert!
                    function parseTopEm(el) {
                        if (!el || !el.style || !el.style.top) return NaN;
                        const m = String(el.style.top).match(/-?\\d+(?:\\.\\d+)?/);
                        return m ? parseFloat(m[0]) : NaN;
                    }

                    function parseEffectiveTopEm(sp) {
                        const rawTop = parseTopEm(sp);
                        if (isNaN(rawTop)) return NaN;
                        // KaTeX vlist rows prepend a `.pstrut` with height ~2.7-3.0em; baseline-relative offset = top + pstrutHeight
                        let pstrutH = 0;
                        for (const ch of Array.from(sp.children || [])) {
                            if (ch.classList && ch.classList.contains('pstrut') && ch.style && ch.style.height) {
                                const hm = String(ch.style.height).match(/-?\\d+(?:\\.\\d+)?/);
                                if (hm) { pstrutH = parseFloat(hm[0]); break; }
                            }
                        }
                        return rawTop + pstrutH;
                    }

                    function isDirectFracLineRow(sp) {
                        if (!sp) return false;
                        if (sp.classList && sp.classList.contains('frac-line')) return true;
                        // Never treat a row containing a nested `.mfrac` as the outer fraction's rule line!
                        if (sp.querySelector && sp.querySelector('.mfrac')) return false;
                        for (const ch of Array.from(sp.children || [])) {
                            if (ch.classList && ch.classList.contains('frac-line')) return true;
                        }
                        return !!(sp.querySelector && sp.querySelector('.frac-line') && !(sp.textContent || '').trim());
                    }

                    function katexHtmlNodeToLatex(node) {
                        if (!node) return '';
                        if (node.nodeType === 3) {
                            return normalizeMathGlyphs(node.textContent || '');
                        }
                        if (node.nodeType !== 1) return '';
                        const tag = (node.tagName || '').toUpperCase();
                        if (tag === 'SVG' || tag === 'STYLE' || tag === 'SCRIPT') return '';
                        const cl = node.classList;
                        if (cl && (
                            cl.contains('katex-mathml') ||
                            cl.contains('strut') ||
                            cl.contains('pstrut') ||
                            cl.contains('vlist-s') ||
                            cl.contains('frac-line') ||
                            cl.contains('sqrt-line') ||
                            cl.contains('hide-tail') ||
                            cl.contains('nulldelimiter')
                        )) {
                            return '';
                        }

                        const childrenToLatex = (parent) => Array.from(parent.childNodes || []).map(katexHtmlNodeToLatex).join('');

                        // 4a. Fractions (.mfrac): separate numerator & denominator around own .frac-line using CSS style.top
                        if (cl && cl.contains('mfrac')) {
                            const vlist = node.querySelector('.vlist');
                            if (vlist) {
                                const rows = Array.from(vlist.children || []);
                                let lineIdx = -1;
                                const entries = [];
                                rows.forEach((sp, idx) => {
                                    if (isDirectFracLineRow(sp)) {
                                        lineIdx = idx;
                                        return;
                                    }
                                    const tex = childrenToLatex(sp).trim();
                                    if (tex) {
                                        entries.push({ idx, top: parseEffectiveTopEm(sp), tex });
                                    }
                                });
                                if (entries.length >= 2) {
                                    let num = '';
                                    let den = '';
                                    const allHaveTop = entries.every(e => !isNaN(e.top));
                                    if (allHaveTop) {
                                        entries.sort((a, b) => a.top - b.top);
                                        num = entries[0].tex;
                                        den = entries[entries.length - 1].tex;
                                    } else if (lineIdx >= 0) {
                                        // KaTeX makeVList emits [denom, frac-line, numer] bottom-to-top
                                        const before = entries.filter(e => e.idx < lineIdx).map(e => e.tex).join('');
                                        const after = entries.filter(e => e.idx > lineIdx).map(e => e.tex).join('');
                                        num = after || entries[0].tex;
                                        den = before || entries[entries.length - 1].tex;
                                    } else {
                                        num = entries[entries.length - 1].tex;
                                        den = entries[0].tex;
                                    }
                                    if (num && den) {
                                        return '\\\\frac{' + num + '}{' + den + '}';
                                    }
                                }
                            }
                        }

                        // 4b. Radicals (.sqrt): find direct descendant .root index (even nested inside .vlist) + radical body
                        if (cl && cl.contains('sqrt')) {
                            const directRoot = Array.from(node.querySelectorAll('.root')).find(r => r.closest('.sqrt') === node);
                            const idxTex = directRoot ? childrenToLatex(directRoot).trim() : '';
                            function collectSqrtBody(el) {
                                if (!el) return '';
                                if (el === directRoot) return '';
                                if (el.nodeType === 3) return normalizeMathGlyphs(el.textContent || '');
                                if (el.nodeType !== 1) return '';
                                const ecl = el.classList;
                                if (ecl && (ecl.contains('root') || ecl.contains('sqrt-sign') || ecl.contains('sqrt-line') || ecl.contains('hide-tail') || ecl.contains('pstrut') || ecl.contains('strut') || ecl.contains('vlist-s'))) {
                                    return '';
                                }
                                if (el !== node && ecl && (ecl.contains('mfrac') || ecl.contains('sqrt') || ecl.contains('msupsub') || ecl.contains('accent') || ecl.contains('overline') || ecl.contains('mtable') || (ecl.contains('mop') && ecl.contains('op-limits')))) {
                                    return katexHtmlNodeToLatex(el);
                                }
                                return Array.from(el.childNodes || []).map(collectSqrtBody).join('');
                            }
                            const body = collectSqrtBody(node).replace(/^√/, '').trim();
                            if (body) {
                                return idxTex ? ('\\\\sqrt[' + idxTex + ']{' + body + '}') : ('\\\\sqrt{' + body + '}');
                            }
                        }

                        // 4c. Big operators with stacked limits (.mop.op-limits, e.g. display sum, int, lim)
                        if (cl && cl.contains('mop') && cl.contains('op-limits')) {
                            const vlist = node.querySelector('.vlist');
                            if (vlist) {
                                const rows = Array.from(vlist.children || []);
                                const entries = rows.map(sp => {
                                    const rawTxt = (sp.textContent || '').trim();
                                    const isOp = !!sp.querySelector('.op-symbol') || /^(∫|∬|∭|∮|∑|∏|lim|max|min|sup|inf)$/.test(rawTxt);
                                    return { top: parseEffectiveTopEm(sp), isOp, tex: childrenToLatex(sp).trim() };
                                }).filter(e => e.tex);
                                const opEntry = entries.find(e => e.isOp);
                                if (opEntry) {
                                    let sup = '';
                                    let sub = '';
                                    for (const e of entries) {
                                        if (e === opEntry) continue;
                                        if (!isNaN(e.top) && !isNaN(opEntry.top)) {
                                            if (e.top < opEntry.top) sup = sup ? (sup + ' ' + e.tex) : e.tex;
                                            else sub = sub ? (sub + ' ' + e.tex) : e.tex;
                                        }
                                    }
                                    return opEntry.tex.trim() + (sub ? ('_{' + sub + '}') : '') + (sup ? ('^{' + sup + '}') : '') + ' ';
                                }
                            }
                        }

                        // 4d. Side-placed scripts (.msupsub, e.g. x^2, x_1, int_1^2, F(x)|_1^2)
                        if (cl && cl.contains('msupsub')) {
                            const vt = node.querySelector('.vlist-t');
                            const vlist = vt ? vt.querySelector('.vlist') : node.querySelector('.vlist');
                            if (vlist) {
                                const entries = Array.from(vlist.children || []).map(sp => ({
                                    top: parseEffectiveTopEm(sp),
                                    tex: childrenToLatex(sp).trim()
                                })).filter(e => e.tex);
                                if (entries.length >= 2) {
                                    if (entries.every(e => !isNaN(e.top))) {
                                        entries.sort((a, b) => a.top - b.top);
                                        const sup = entries[0].tex;
                                        const sub = entries[entries.length - 1].tex;
                                        return '_{' + sub + '}^{' + sup + '}';
                                    } else {
                                        // KaTeX bottom-to-top default: [sub, sup]
                                        return '_{' + entries[0].tex + '}^{' + entries[entries.length - 1].tex + '}';
                                    }
                                } else if (entries.length === 1) {
                                    const only = entries[0];
                                    const hasDepthRow = !!(vt && vt.classList && vt.classList.contains('vlist-t2'));
                                    // After adding `.pstrut` height, subscripts sit positive (> 0.02em) and superscripts sit negative (< -0.10em)
                                    const isSub = !isNaN(only.top) ? (only.top > 0.02) : hasDepthRow;
                                    return isSub ? ('_{' + only.tex + '}') : ('^{' + only.tex + '}');
                                }
                            }
                        }

                        // 4e. Overline & Accents (.overline, .accent)
                        if (cl && cl.contains('overline')) {
                            const body = childrenToLatex(node).trim();
                            if (body) return '\\\\overline{' + body + '}';
                        }
                        if (cl && cl.contains('accent')) {
                            const vlist = node.querySelector('.vlist');
                            if (vlist) {
                                const hasArrowSvg = !!node.querySelector('.accent-body svg, svg');
                                const entries = Array.from(vlist.children || []).map(sp => ({
                                    top: parseEffectiveTopEm(sp),
                                    isAcc: !!sp.querySelector('.accent-body'),
                                    raw: (sp.textContent || '').trim(),
                                    tex: childrenToLatex(sp).trim()
                                }));
                                const baseEntry = entries.find(e => !e.isAcc && e.tex);
                                const accEntry = entries.find(e => e.isAcc);
                                if (baseEntry) {
                                    const accSym = accEntry ? accEntry.raw : '';
                                    if (hasArrowSvg || accSym.includes('→') || accSym.includes('⃗')) return '\\\\vec{' + baseEntry.tex + '}';
                                    if (accSym.includes('^') || accSym.includes('ˆ')) return '\\\\hat{' + baseEntry.tex + '}';
                                    if (accSym.includes('~') || accSym.includes('˜')) return '\\\\tilde{' + baseEntry.tex + '}';
                                    if (accSym.includes('˙') || accSym.includes('.')) return '\\\\dot{' + baseEntry.tex + '}';
                                    if (accSym.includes('¯') || accSym.includes('ˉ') || accSym.includes('-')) return '\\\\overline{' + baseEntry.tex + '}';
                                    return baseEntry.tex;
                                }
                            }
                        }

                        // 4f. Matrices, cases & aligned equation arrays (.mtable) with effectiveTopEm row clustering & delimiter detection
                        if (cl && cl.contains('mtable')) {
                            const cols = Array.from(node.children || []).filter(ch => {
                                const c = typeof ch.className === 'string' ? ch.className : '';
                                return c.includes('col-align');
                            });
                            if (cols.length > 0) {
                                const colRows = cols.map(col => {
                                    const vl = col.querySelector('.vlist');
                                    if (!vl) return [];
                                    return Array.from(vl.children || []).map(sp => ({
                                        top: parseEffectiveTopEm(sp),
                                        tex: childrenToLatex(sp).trim()
                                    })).filter(e => e.tex);
                                });
                                // Cluster rows across columns by effectiveTopEm (within 0.35em) so sparse columns align cleanly
                                const allTops = [];
                                colRows.forEach(arr => arr.forEach(e => {
                                    if (!isNaN(e.top)) allTops.push(e.top);
                                }));
                                const outRows = [];
                                if (allTops.length > 0) {
                                    allTops.sort((a, b) => a - b);
                                    const rowCenters = [];
                                    for (const t of allTops) {
                                        if (rowCenters.length === 0 || Math.abs(t - rowCenters[rowCenters.length - 1]) > 0.35) {
                                            rowCenters.push(t);
                                        }
                                    }
                                    for (const rc of rowCenters) {
                                        const cells = colRows.map(col => {
                                            const hit = col.find(e => !isNaN(e.top) && Math.abs(e.top - rc) <= 0.40);
                                            return hit ? hit.tex : '';
                                        });
                                        if (cells.some(Boolean)) outRows.push(cells.join(' & '));
                                    }
                                } else {
                                    const maxRows = colRows.reduce((m, a) => Math.max(m, a.length), 0);
                                    for (let r = 0; r < maxRows; r++) {
                                        const cells = colRows.map(col => (col[r] && col[r].tex) ? col[r].tex : '');
                                        if (cells.some(Boolean)) outRows.push(cells.join(' & '));
                                    }
                                }
                                if (outRows.length > 0) {
                                    const prevTxt = (node.previousElementSibling && node.previousElementSibling.textContent || '').trim();
                                    const nextTxt = (node.nextElementSibling && node.nextElementSibling.textContent || '').trim();
                                    if (prevTxt.includes('{') && !nextTxt.includes('}')) {
                                        return '\\\\begin{cases} ' + outRows.join(' \\\\\\\\ ') + ' \\\\end{cases}';
                                    }
                                    if (prevTxt.includes('(') && nextTxt.includes(')')) {
                                        return '\\\\begin{pmatrix} ' + outRows.join(' \\\\\\\\ ') + ' \\\\end{pmatrix}';
                                    }
                                    if (prevTxt.includes('[') && nextTxt.includes(']')) {
                                        return '\\\\begin{bmatrix} ' + outRows.join(' \\\\\\\\ ') + ' \\\\end{bmatrix}';
                                    }
                                    if (prevTxt.includes('|') && nextTxt.includes('|')) {
                                        return '\\\\begin{vmatrix} ' + outRows.join(' \\\\\\\\ ') + ' \\\\end{vmatrix}';
                                    }
                                    return '\\\\begin{aligned} ' + outRows.join(' \\\\\\\\ ') + ' \\\\end{aligned}';
                                }
                            }
                        }

                        // 4f2. Suppress outer .mopen/.mclose delimiters already absorbed by sibling .mtable (pmatrix/bmatrix/vmatrix/cases)
                        if (cl && cl.contains('mopen')) {
                            const nextEl = node.nextElementSibling;
                            if (nextEl && nextEl.classList && nextEl.classList.contains('mtable')) {
                                const openTxt = (node.textContent || '').trim();
                                const closeTxt = (nextEl.nextElementSibling && nextEl.nextElementSibling.textContent || '').trim();
                                if ((openTxt.includes('{') && !closeTxt.includes('}'))
                                    || (openTxt.includes('(') && closeTxt.includes(')'))
                                    || (openTxt.includes('[') && closeTxt.includes(']'))
                                    || (openTxt.includes('|') && closeTxt.includes('|'))) {
                                    return '';
                                }
                            }
                        }
                        if (cl && cl.contains('mclose')) {
                            const prevEl = node.previousElementSibling;
                            if (prevEl && prevEl.classList && prevEl.classList.contains('mtable')) {
                                const openTxt = (prevEl.previousElementSibling && prevEl.previousElementSibling.textContent || '').trim();
                                const closeTxt = (node.textContent || '').trim();
                                if ((openTxt.includes('(') && closeTxt.includes(')'))
                                    || (openTxt.includes('[') && closeTxt.includes(']'))
                                    || (openTxt.includes('|') && closeTxt.includes('|'))) {
                                    return '';
                                }
                            }
                        }

                        // 4g. Relational / binary operators & explicit KaTeX line breaks
                        if (cl && (cl.contains('mrel') || cl.contains('mbin'))) {
                            const op = childrenToLatex(node).trim();
                            return op ? (' ' + op + ' ') : '';
                        }
                        if (cl && cl.contains('mspace')) {
                            if (cl.contains('newline')) return ' \\\\\\\\ ';
                            return ' ';
                        }

                        return childrenToLatex(node);
                    }

                    function extractTexFromMathContainer(el) {
                        if (!el) return '';
                        // Priority 1: Live-DOM captured React Fiber or parent-wrapper LaTeX
                        let tex = stripOuterMathDelimiters(el.getAttribute('data-inknote-tex') || '');
                        // Priority 2: Explicit data attributes on element or descendants
                        if (!tex) {
                            tex = stripOuterMathDelimiters(
                                el.getAttribute('data-latex') ||
                                el.getAttribute('data-formula') ||
                                el.getAttribute('data-tex') ||
                                el.getAttribute('data-math') ||
                                el.getAttribute('data-raw') ||
                                el.getAttribute('data-value') || ''
                            );
                        }
                        if (!tex) {
                            const attrChild = el.querySelector('[data-inknote-tex], [data-latex], [data-formula], [data-tex], [data-math]');
                            if (attrChild) {
                                tex = stripOuterMathDelimiters(
                                    attrChild.getAttribute('data-inknote-tex') ||
                                    attrChild.getAttribute('data-latex') ||
                                    attrChild.getAttribute('data-formula') ||
                                    attrChild.getAttribute('data-tex') ||
                                    attrChild.getAttribute('data-math') || ''
                                );
                            }
                        }
                        // Priority 3: Standard KaTeX/MathJax <annotation encoding="application/x-tex">
                        if (!tex) {
                            const ann = el.querySelector('annotation[encoding="application/x-tex"], annotation');
                            if (ann && ann.textContent) tex = stripOuterMathDelimiters(ann.textContent);
                        }
                        // Priority 4: MathML <math> AST reconstruction (including <munderover>/<munder>/<mfrac>)
                        if (!tex) {
                            const mathEl = el.tagName && el.tagName.toLowerCase() === 'math' ? el : el.querySelector('math');
                            if (mathEl) {
                                tex = mathmlNodeToLatex(mathEl).replace(/\\s{2,}/g, ' ').trim();
                            }
                        }
                        // Priority 5: Pure visual .katex-html AST reconstruction (zero flattening of fractions or integral limits!)
                        if (!tex) {
                            const khtml = (el.classList && el.classList.contains('katex-html')) ? el : (el.querySelector('.katex-html') || el);
                            tex = katexHtmlNodeToLatex(khtml).replace(/[\\r\\n]+/g, ' ').replace(/\\s{2,}/g, ' ').trim();
                        }
                        return tex;
                    }

                    function isSoleFormulaInBlock(el) {
                        if (el.closest('td, th, li')) return false;
                        const parent = el.parentElement;
                        if (!parent || parent === tmp) return false;
                        const pTag = (parent.tagName || '').toUpperCase();
                        if (pTag !== 'P' && pTag !== 'DIV' && pTag !== 'SECTION') return false;
                        // Ensure parent holds no other significant text or second formula outside this node
                        for (const sib of Array.from(parent.childNodes || [])) {
                            if (sib === el) continue;
                            if (sib.nodeType === 3) {
                                if ((sib.textContent || '').trim().length > 0) return false;
                            } else if (sib.nodeType === 1) {
                                const st = (sib.tagName || '').toUpperCase();
                                if (st === 'BR') continue;
                                if ((sib.textContent || '').trim().length > 0) return false;
                            }
                        }
                        return true;
                    }

                    tmp.querySelectorAll('.katex-display, [class*="math-display"], [class*="formula-block"]').forEach(el => {
                        if (!tmp.contains(el)) return;
                        const tex = extractTexFromMathContainer(el);
                        if (tex) {
                            el.replaceWith(document.createTextNode('\\n\\n$$' + tex + '$$\\n\\n'));
                        } else {
                            el.remove();
                        }
                    });
                    tmp.querySelectorAll('.katex, [class*="math-inline"], [class*="inline-math"]').forEach(el => {
                        if (!tmp.contains(el)) return;
                        const tex = extractTexFromMathContainer(el);
                        if (tex) {
                            const promoteBlock = isSoleFormulaInBlock(el);
                            el.replaceWith(document.createTextNode(promoteBlock ? ('\\n\\n$$' + tex + '$$\\n\\n') : ('$' + tex + '$')));
                        } else {
                            el.remove();
                        }
                    });
                    tmp.querySelectorAll('mjx-container, math, [data-latex], [data-formula], [data-tex], [data-math], script[type*="math/tex"]').forEach(el => {
                        if (!tmp.contains(el)) return;
                        let tex = (el.tagName === 'SCRIPT') ? stripOuterMathDelimiters(el.textContent || '') : extractTexFromMathContainer(el);
                        if (tex) {
                            const isDisplay = el.getAttribute('display') === 'block' || el.getAttribute('display') === 'true' || (el.getAttribute('type') || '').includes('mode=display') || (typeof el.className === 'string' && el.className.includes('display')) || isSoleFormulaInBlock(el);
                            el.replaceWith(document.createTextNode(isDisplay ? ('\\n\\n$$' + tex + '$$\\n\\n') : ('$' + tex + '$')));
                        }
                    });

                    // Smart HTML <sup>/<sub>: strip web-search citation badges ([1], 2), convert math scripts to Unicode
                    const supMap = { '0':'⁰','1':'¹','2':'²','3':'³','4':'⁴','5':'⁵','6':'⁶','7':'⁷','8':'⁸','9':'⁹','+':'⁺','-':'⁻','n':'ⁿ' };
                    const subMap = { '0':'₀','1':'₁','2':'₂','3':'₃','4':'₄','5':'₅','6':'₆','7':'₇','8':'₈','9':'₉','+':'₊','-':'₋' };
                    tmp.querySelectorAll('sup').forEach(sup => {
                        if (!tmp.contains(sup) || sup.closest('pre, code')) return;
                        const c = (sup.textContent || '').trim();
                        if (!c) { sup.remove(); return; }
                        const isCitationBadge = !!sup.closest('a, cite') || /^\\[?\\d{1,3}\\]?$/.test(c);
                        const prevChar = (sup.previousSibling && sup.previousSibling.textContent || '').slice(-1);
                        const afterProseOrPunct = /[\\u4e00-\\u9fff。，；！？、.,;!?）)】》”’\\s]/.test(prevChar);
                        if (isCitationBadge && (!!sup.closest('a, cite') || afterProseOrPunct || /^\\[\\d{1,3}\\]$/.test(c))) {
                            sup.remove();
                            return;
                        }
                        const unicodeSup = Array.from(c).every(ch => supMap[ch]) ? Array.from(c).map(ch => supMap[ch]).join('') : '';
                        sup.replaceWith(document.createTextNode(unicodeSup || ('^' + c)));
                    });
                    tmp.querySelectorAll('sub').forEach(sub => {
                        if (!tmp.contains(sub) || sub.closest('pre, code')) return;
                        const c = (sub.textContent || '').trim();
                        if (!c) { sub.remove(); return; }
                        const unicodeSub = Array.from(c).every(ch => subMap[ch]) ? Array.from(c).map(ch => subMap[ch]).join('') : '';
                        sub.replaceWith(document.createTextNode(unicodeSub || ('_' + c)));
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

                    // Preserve inline emphasis so key conclusions and section titles stay structured
                    Array.from(tmp.querySelectorAll('strong, b')).reverse().forEach(st => {
                        if (!tmp.contains(st)) return;
                        if (st.closest('pre, code, h1, h2, h3, h4, h5, h6')) return;
                        const content = (st.textContent || '').trim();
                        if (content && content.length <= 80 && !content.includes('\\n')) {
                            st.replaceWith(document.createTextNode('**' + content + '**'));
                        }
                    });

                    function escapeTableCellPipes(cellText) {
                        if (!cellText || cellText.indexOf('|') === -1) return cellText;
                        let out = '';
                        let inDollar = false;
                        for (let i = 0; i < cellText.length; i++) {
                            const ch = cellText[i];
                            const prev = i > 0 ? cellText[i - 1] : '';
                            if (ch === '$' && prev !== '\\\\') {
                                inDollar = !inDollar;
                                out += ch;
                                continue;
                            }
                            if (ch === '|' && prev !== '\\\\') {
                                out += inDollar ? '\\\\vert ' : '\\\\|';
                                continue;
                            }
                            out += ch;
                        }
                        return out;
                    }

                    tmp.querySelectorAll('table').forEach(tbl => {
                        const rowCellArrays = Array.from(tbl.querySelectorAll('tr')).map(tr => {
                            return Array.from(tr.querySelectorAll('th, td')).map(c =>
                                escapeTableCellPipes((c.textContent || '').replace(/\\s+/g, ' ').trim())
                            );
                        }).filter(cells => cells.length > 0);
                        if (rowCellArrays.length) {
                            const colCount = Math.max(...rowCellArrays.map(r => r.length));
                            const rows = rowCellArrays.map(cells => {
                                const padded = cells.slice();
                                while (padded.length < colCount) padded.push('');
                                return '| ' + padded.join(' | ') + ' |';
                            });
                            if (rows.length >= 2 && !/^\\|\\s*[-:]+/.test(rows[1]) && colCount > 0) {
                                const sep = '| ' + Array(colCount).fill('---').join(' | ') + ' |';
                                rows.splice(1, 0, sep);
                            }
                            tbl.replaceWith(document.createTextNode('\\n\\n' + rows.join('\\n') + '\\n\\n'));
                        }
                    });

                    // Convert <li> innermost-first, preserving ordered-list numbers (1., 2., 3.) for step timelines!
                    const listItems = Array.from(tmp.querySelectorAll('li')).reverse();
                    listItems.forEach(li => {
                        if (!tmp.contains(li)) return;
                        li.querySelectorAll('p').forEach(lp => lp.append(document.createTextNode('\\n')));
                        const content = (li.textContent || '').trim();
                        if (content) {
                            const parentList = li.parentElement;
                            const isOrdered = parentList && parentList.tagName === 'OL';
                            let depth = 0;
                            let p = parentList;
                            while (p && p !== tmp) {
                                if (p.tagName === 'UL' || p.tagName === 'OL') depth++;
                                p = p.parentElement;
                            }
                            const indent = '  '.repeat(Math.max(0, depth - 1));
                            let marker = '- ';
                            if (isOrdered && depth <= 1) {
                                const startNum = parseInt(parentList.getAttribute('start') || '1', 10) || 1;
                                const siblings = Array.from(parentList.children).filter(c => c.tagName === 'LI');
                                const idxInOl = siblings.indexOf(li);
                                marker = String(startNum + Math.max(0, idxInOl)) + '. ';
                            }
                            li.replaceWith(document.createTextNode('\\n' + indent + marker + content));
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
                    let cleaned = text
                        .replace(/\\r\\n?/g, '\\n')
                        .replace(/[ \\t]+\\n/g, '\\n')
                        .replace(/\\n[ \\t]+(?=\\n)/g, '\\n')
                        .replace(/\\n{3,}/g, '\\n\\n')
                        .trim();
                    for (let i = 0; i < preservedInlineCodes.length; i++) {
                        cleaned = cleaned.split('INKNOTEINLINECODE' + i + 'ENDTOKEN').join(preservedInlineCodes[i]);
                    }
                    for (let i = 0; i < preservedCodeBlocks.length; i++) {
                        cleaned = cleaned.split('INKNOTECODEBLOCK' + i + 'ENDTOKEN').join(preservedCodeBlocks[i]);
                    }
                    return cleaned
                        .replace(/\\n{3,}/g, '\\n\\n')
                        .trim();
                }

                function stripLeadingThinkMetaLines(text) {
                    if (!text) return '';
                    const lines = text.split('\\n');
                    while (lines.length > 0) {
                        const first = lines[0].trim();
                        if (!first) {
                            lines.shift();
                            continue;
                        }
                        if (isThinkPhaseTitleText(first)) {
                            lines.shift();
                            continue;
                        }
                        break;
                    }
                    return lines.join('\\n').trim();
                }

                // Robustly separates Doubao's reasoning/thinking card (even under hashed/obfuscated CSS class names)
                // from the actual assistant answer across single or multiple content blocks.
                function splitReasoningAndAnswer(liveNode) {
                    const cloned = cloneWithMathAnnotations(liveNode);
                    const reasoningParts = [];
                    const seenReasoning = new Set();
                    let statusHint = '';

                    function pushReasoning(rawStr) {
                        const cleaned = (rawStr || '').trim();
                        if (!cleaned) return;
                        if (isThinkPhaseTitleText(cleaned) && !statusHint) {
                            statusHint = cleaned;
                        }
                        if (!seenReasoning.has(cleaned)) {
                            seenReasoning.add(cleaned);
                            reasoningParts.push(cleaned);
                        }
                    }

                    // Pass 1: Remove explicit reasoning / think / cot / search-process containers
                    const allDescendants = Array.from(cloned.querySelectorAll('*'));
                    const markedThinkNodes = allDescendants.filter(el => hasReasoningMarker(el));
                    const topMarkedThink = markedThinkNodes.filter((el, idx, arr) => !arr.some((o, j) => j !== idx && o.contains(el)));
                    for (const tn of topMarkedThink) {
                        if (!cloned.contains(tn)) continue;
                        // Safety: never consume a wrapper that contains >=2 independent markdown answer blocks unless it is explicitly think-tagged
                        const innerContentBlocks = tn.querySelectorAll('[data-testid="message_text_content"], .flow-markdown-body');
                        if (innerContentBlocks.length >= 2) {
                            const tid = ((tn.getAttribute && tn.getAttribute('data-testid')) || '').toLowerCase();
                            if (!tid.includes('think') && !tid.includes('reason')) continue;
                        }
                        pushReasoning(convertDomToCleanMarkdown(tn.cloneNode(true)));
                        tn.remove();
                    }

                    // Pass 2: Bottom-up CSS-obfuscation-proof semantic detection of Doubao's collapsible thinking card
                    // (bottom-up prevents an outer wrapper containing both thinking + the sole .flow-markdown-body from wiping the answer!)
                    const candidateCards = Array.from(cloned.querySelectorAll('div, section, details, aside')).reverse();
                    for (const el of candidateCards) {
                        if (!cloned.contains(el) || el === cloned) continue;
                        const mdNodes = el.querySelectorAll('[data-testid="message_text_content"], .flow-markdown-body');
                        const mdCount = mdNodes.length;
                        if (mdCount >= 2) continue;
                        // Guard: if this container holds the ONLY markdown answer block in `cloned`, NEVER delete the whole container!
                        const totalMdInCloned = cloned.querySelectorAll('[data-testid="message_text_content"], .flow-markdown-body').length;
                        if (mdCount === 1 && totalMdInCloned === 1) continue;
                        const raw = (el.innerText || el.textContent || '').replace(/\\s+/g, ' ').trim();
                        if (!raw) continue;
                        if (isThinkPhaseTitleText(raw)) {
                            pushReasoning(raw);
                            el.remove();
                            continue;
                        }
                        const firstLine = (el.innerText || el.textContent || '').split(/\\r?\\n/).map(s => s.trim()).find(Boolean) || '';
                        if (firstLine && isThinkPhaseTitleText(firstLine)) {
                            const hasSiblingAfter = !!(el.nextElementSibling && (el.nextElementSibling.innerText || el.nextElementSibling.textContent || '').trim().length > 0);
                            const hasHeaderChrome = !!(el.querySelector('svg, button, [role="button"]'));
                            if (hasSiblingAfter || hasHeaderChrome || mdCount === 0) {
                                if (!statusHint) statusHint = firstLine;
                                pushReasoning(convertDomToCleanMarkdown(el.cloneNode(true)));
                                el.remove();
                            }
                        }
                    }

                    // Pass 3: Strip residual UI metadata headers (search reference cards, feedback bars)
                    cloned.querySelectorAll('[class*="think-header"], [class*="thinking-header"], [class*="think-title"], [class*="search-status"], [class*="search-result-bar"], [class*="reference-card"], [class*="suggest"], [class*="follow-up"], [class*="recommend"]').forEach(el => {
                        const t = (el.innerText || el.textContent || '').replace(/\\s+/g, ' ').trim();
                        if (isThinkPhaseTitleText(t) && !statusHint) statusHint = t;
                        el.remove();
                    });

                    // Pass 4: Gather ALL remaining non-thinking answer blocks (NEVER rely only on querySelector's first match!)
                    let contentNodes = Array.from(cloned.querySelectorAll('[data-testid="message_text_content"], .flow-markdown-body'))
                        .filter((el, idx, arr) => !arr.some((o, j) => j !== idx && o.contains(el)));

                    let answer = '';
                    if (contentNodes.length > 0) {
                        const parts = [];
                        for (const cn of contentNodes) {
                            const txt = convertDomToCleanMarkdown(cn.cloneNode(true));
                            if (!txt) continue;
                            if (isThinkPhaseTitleText(txt)) {
                                pushReasoning(txt);
                                continue;
                            }
                            parts.push(txt);
                        }
                        answer = parts.join('\\n\\n').trim();
                    } else {
                        const fallbackTxt = convertDomToCleanMarkdown(cloned);
                        if (isThinkPhaseTitleText(fallbackTxt)) {
                            pushReasoning(fallbackTxt);
                            answer = '';
                        } else {
                            answer = stripLeadingThinkMetaLines(fallbackTxt);
                        }
                    }

                    const reasoning = reasoningParts.join('\\n\\n').trim();
                    return { answer, reasoning, statusHint };
                }
    """

    /// Safely encodes an arbitrary Swift string as a valid JavaScript string literal.
    private static func jsStringLiteral(_ str: String) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [str]),
           let json = String(data: data, encoding: .utf8),
           json.count >= 2 {
            return String(json.dropFirst().dropLast())
        }
        let escaped = str
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
        return "\"\(escaped)\""
    }

    /// Stamps all currently rendered assistant nodes with a turn token so virtualized DOM recycling
    /// can never confuse a brand-new assistant bubble with a pre-send baseline bubble.
    private func markExistingAssistantNodes(epochToken: String) async {
        guard webView.window != nil else { return }
        let safeToken = Self.jsStringLiteral(epochToken)
        let js = """
        (function() {
            try {
                const token = \(safeToken);
                const selectors = [
                    '[data-testid="receive_message"]',
                    '[data-testid*="receive_message"]',
                    '[data-testid*="message"][data-role="assistant"]',
                    '[class*="bot-message"]',
                    '[class*="ai-message"]',
                    '.flow-markdown-body',
                    '[class*="assistant"] [class*="markdown"]',
                    '[class*="markdown-body"]',
                    '[class*="message-block"]',
                    'article'
                ];
                const seen = new Set();
                for (const sel of selectors) {
                    document.querySelectorAll(sel).forEach(el => {
                        if (!seen.has(el)) {
                            seen.add(el);
                            el.setAttribute('data-inknote-seen-epoch', token);
                        }
                    });
                }
                return seen.size;
            } catch (e) {
                return 0;
            }
        })();
        """
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            webView.evaluateJavaScript(js) { _, _ in
                Task { @MainActor in cont.resume() }
            }
        }
    }

    /// Lightweight + full-fidelity DOM snapshot probing login/captcha walls, composer readiness,
    /// streaming status, action-bar completion, reasoning blocks, and clean Markdown/LaTeX answer text.
    func probeBackendSnapshot(includeFullText: Bool = true, seenToken: String? = nil) async -> DoubaoBackendSnapshot? {
        guard webView.window != nil else { return nil }
        let wantFullFlag = includeFullText ? "true" : "false"
        let seenTokenLiteral = seenToken.map { Self.jsStringLiteral($0) } ?? "''"
        let js = """
        (function() {
            try {
                const wantFull = \(wantFullFlag);
                const seenEpoch = \(seenTokenLiteral);
                const href = String(window.location && window.location.href ? window.location.href : '');
                const readyState = String(document.readyState || '');

                \(Self.sharedDomExtractionHelpersJS)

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

                // 2. Login modal / QR wall & Captcha detection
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

                // 3. Strict Streaming / Generating detection (ONLY explicit stop buttons & aria-busy;
                // intentionally avoids permanent container class names like "streaming" or idle microphone SVG <rect> icons!)
                let isGenerating = false;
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
                        const label = ((el.getAttribute('aria-label') || '') + ' ' + (el.getAttribute('title') || '') + ' ' + (el.innerText || '')).toLowerCase();
                        if (label.includes('语音') || label.includes('voice') || label.includes('mic') || label.includes('朗读') || label.includes('播报')) return false;
                        return isVisibleBox(el, 12, 12);
                    })) {
                        isGenerating = true;
                        break;
                    }
                }
                if (!isGenerating) {
                    const buttons = Array.from(document.querySelectorAll('button, [role="button"]'));
                    if (buttons.some(el => {
                        if (el.closest('nav, header, aside')) return false;
                        if (el.disabled || el.getAttribute('aria-disabled') === 'true') return false;
                        if (!isVisibleBox(el, 14, 14)) return false;
                        const label = ((el.getAttribute('aria-label') || '') + ' ' + (el.getAttribute('title') || '') + ' ' + (el.innerText || '')).toLowerCase();
                        return label.includes('停止生成') || label.includes('停止回答') || label.includes('停止输出') || label.includes('stop generating');
                    })) {
                        isGenerating = true;
                    }
                }

                // 4. Locate user messages & assistant messages in strict DOM order
                const userNodes = Array.from(document.querySelectorAll('[data-testid="send_message"], [data-testid*="send_message"], [data-testid*="user_message"], [data-role="user"], [class*="user-message"]'))
                    .filter(el => isVisibleBox(el, 16, 8) && !isComposerOrChrome(el))
                    .filter((el, i, a) => !a.some((o, j) => j !== i && o.contains(el)));
                userNodes.sort((a, b) => (a.compareDocumentPosition(b) & Node.DOCUMENT_POSITION_FOLLOWING) ? -1 : 1);
                const userCount = userNodes.length;
                const lastUserNode = userCount > 0 ? userNodes[userCount - 1] : null;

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

                assistantNodes = assistantNodes.filter((el, idx, arr) => !arr.some((other, j) => j !== idx && other.contains(el)));
                assistantNodes.sort((a, b) => (a.compareDocumentPosition(b) & Node.DOCUMENT_POSITION_FOLLOWING) ? -1 : 1);

                const assistantCount = assistantNodes.length;

                // Group ALL assistant nodes strictly AFTER the last user message as the current turn.
                // CRITICAL: If a new user message just mounted and Doubao hasn't mounted the new assistant bubble yet
                // (`afterUser.length === 0`), NEVER fall back to the previous turn's assistant node!
                let currentTurnNodes = [];
                if (lastUserNode && assistantCount > 0) {
                    currentTurnNodes = assistantNodes.filter(el => !!(lastUserNode.compareDocumentPosition(el) & Node.DOCUMENT_POSITION_FOLLOWING));
                } else if (!lastUserNode && assistantCount > 0) {
                    currentTurnNodes = [assistantNodes[assistantCount - 1]];
                }

                let latestReplyText = '';
                let latestReasoningText = '';
                let latestStatusHint = '';
                let latestFingerprint = '';
                let hasActionBar = false;
                let isThinkingOnly = false;
                const hasUnseenAssistantNode = !!seenEpoch && currentTurnNodes.some(n => {
                    return n.getAttribute('data-inknote-seen-epoch') !== seenEpoch;
                });

                if (currentTurnNodes.length > 0) {
                    for (const node of currentTurnNodes) {
                        if (!isGenerating) {
                            let cur = node;
                            for (let i = 0; i < 4 && cur; i++) {
                                if (cur.getAttribute && cur.getAttribute('aria-busy') === 'true') {
                                    isGenerating = true;
                                    break;
                                }
                                cur = cur.parentElement;
                            }
                        }
                        if (hasCompletedActionBar(node)) {
                            hasActionBar = true;
                        }
                    }

                    const combinedCompact = currentTurnNodes
                        .map(n => (n.innerText || n.textContent || '').replace(/\\s+/g, ' ').trim())
                        .filter(Boolean)
                        .join(' || ');
                    if (combinedCompact.length > 0) {
                        // Exclude userCount from fingerprint so mounting a new user bubble alone never fakes a new assistant reply
                        latestFingerprint = assistantCount + ':' + combinedCompact.length + ':' + combinedCompact.slice(0, 28) + '|' + combinedCompact.slice(-28) + (hasActionBar ? ':A1' : ':A0');
                    }

                    // Always check whether the current turn currently contains ONLY thinking/reasoning content (unbounded length!)
                    const firstLineOfTurn = combinedCompact.split(/\\r?\\n/)[0].slice(0, 64);
                    if (isThinkPhaseTitleText(combinedCompact)) {
                        isThinkingOnly = true;
                        latestStatusHint = combinedCompact;
                    } else if (!wantFull && currentTurnNodes.some(n => hasReasoningMarker(n) || !!n.querySelector('[data-testid*="think"], [data-testid*="reason"], [class*="think"], [class*="reason"]'))) {
                        const nonThinkMd = currentTurnNodes.some(n => {
                            const bodies = Array.from(n.querySelectorAll('[data-testid="message_text_content"], .flow-markdown-body'));
                            return bodies.some(b => !b.closest('[data-testid*="think"], [data-testid*="reason"], [class*="think"], [class*="reason"]') && (b.innerText || '').trim().length > 0);
                        });
                        if (!nonThinkMd) {
                            isThinkingOnly = true;
                            if (!latestStatusHint && isThinkPhaseTitleText(firstLineOfTurn)) {
                                latestStatusHint = firstLineOfTurn;
                            }
                        }
                    }

                    if (wantFull) {
                        const answerParts = [];
                        const reasoningParts = [];
                        for (const node of currentTurnNodes) {
                            const split = splitReasoningAndAnswer(node);
                            if (split.statusHint && !latestStatusHint) {
                                latestStatusHint = split.statusHint;
                            }
                            if (split.reasoning) {
                                reasoningParts.push(split.reasoning);
                            }
                            if (split.answer) {
                                answerParts.push(split.answer);
                            }
                        }
                        latestReplyText = answerParts.join('\\n\\n').trim();
                        latestReasoningText = reasoningParts.join('\\n\\n').trim();
                        if (!latestReplyText && !latestReasoningText && isThinkPhaseTitleText(combinedCompact)) {
                            latestReasoningText = combinedCompact;
                        }
                        if (!latestReplyText && (latestReasoningText.length > 0 || isThinkPhaseTitleText(combinedCompact))) {
                            isThinkingOnly = true;
                        }
                    }
                }

                // 4b. Probe Doubao composer Deep-Think & Web-Search toggle states (scoped to composer container only!)
                function findComposerScopeRoot(composerEl) {
                    if (!composerEl) return null;
                    let cur = composerEl.parentElement;
                    let best = cur;
                    for (let depth = 0; depth < 6 && cur && cur !== document.body && cur.tagName !== 'MAIN'; depth++) {
                        const r = cur.getBoundingClientRect();
                        if (r.height > 280) break;
                        best = cur;
                        cur = cur.parentElement;
                    }
                    return best;
                }
                const composerScopeRoot = findComposerScopeRoot(composer);

                function probeComposerToggleState(keywords) {
                    const searchRoot = composerScopeRoot || document;
                    const controls = Array.from(searchRoot.querySelectorAll('button, [role="button"], [role="switch"]'));
                    for (const el of controls) {
                        if (el.closest('nav, header, aside, [data-testid*="receive_message"], [data-testid*="send_message"], [class*="message-list"], [class*="chat-list"]')) continue;
                        if (!isVisibleBox(el, 24, 16)) continue;
                        const label = ((el.innerText || el.textContent || '') + ' ' + (el.getAttribute('aria-label') || '') + ' ' + (el.getAttribute('title') || '')).trim();
                        if (!label || label.length > 26) continue;
                        if (!keywords.some(k => label.includes(k))) continue;
                        if ((el.getAttribute('aria-pressed') || '').toLowerCase() === 'true') return true;
                        if ((el.getAttribute('aria-checked') || '').toLowerCase() === 'true') return true;
                        if ((el.getAttribute('data-active') || '').toLowerCase() === 'true') return true;
                        if ((el.getAttribute('data-selected') || '').toLowerCase() === 'true') return true;
                        if ((el.getAttribute('data-state') || '').toLowerCase() === 'on' || (el.getAttribute('data-state') || '').toLowerCase() === 'checked') return true;
                        const clsTokens = (typeof el.className === 'string' ? el.className : '').toLowerCase().split(/[\\s_-]+/);
                        const hasNegated = clsTokens.some(t => t === 'inactive' || t === 'unselected' || t === 'unchecked' || t === 'disabled');
                        if (!hasNegated && clsTokens.some(t => t === 'active' || t === 'selected' || t === 'checked' || t === 'highlight')) return true;
                        const style = window.getComputedStyle(el);
                        const col = (style.color || '').replace(/\\s+/g, '');
                        const bg = (style.backgroundColor || '').replace(/\\s+/g, '');
                        // Doubao highlights active DeepThink / Search chips with vivid blue/indigo ink or tinted background
                        const m = col.match(/rgb\\((\\d+),(\\d+),(\\d+)\\)/);
                        if (m) {
                            const r = parseInt(m[1], 10), g = parseInt(m[2], 10), b = parseInt(m[3], 10);
                            if (b > r + 40 && b > 140) return true;
                        }
                        const bm = bg.match(/rgba?\\((\\d+),(\\d+),(\\d+)/);
                        if (bm) {
                            const br = parseInt(bm[1], 10), bgc = parseInt(bm[2], 10), bb = parseInt(bm[3], 10);
                            if (bb > br + 25 && bb > 180) return true;
                        }
                        return false;
                    }
                    return false;
                }
                const deepThinkEnabled = probeComposerToggleState(['深度思考', '深度推理']);
                const webSearchEnabled = probeComposerToggleState(['联网搜索', '联网', '搜索网页']);

                return {
                    readyState: readyState,
                    url: href,
                    hasComposer: !!composer,
                    loginRequired: !!loginRequired,
                    captchaRequired: !!captchaRequired,
                    isGenerating: !!isGenerating,
                    isThinkingOnly: !!isThinkingOnly,
                    hasActionBar: !!hasActionBar,
                    deepThinkEnabled: !!deepThinkEnabled,
                    webSearchEnabled: !!webSearchEnabled,
                    assistantCount: assistantCount,
                    userCount: userCount,
                    hasUnseenAssistantNode: !!hasUnseenAssistantNode,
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
                    isThinkingOnly: (dict["isThinkingOnly"] as? Bool) ?? ((dict["isThinkingOnly"] as? NSNumber)?.boolValue ?? false),
                    hasActionBar: (dict["hasActionBar"] as? Bool) ?? ((dict["hasActionBar"] as? NSNumber)?.boolValue ?? false),
                    deepThinkEnabled: (dict["deepThinkEnabled"] as? Bool) ?? ((dict["deepThinkEnabled"] as? NSNumber)?.boolValue ?? false),
                    webSearchEnabled: (dict["webSearchEnabled"] as? Bool) ?? ((dict["webSearchEnabled"] as? NSNumber)?.boolValue ?? false),
                    assistantCount: (dict["assistantCount"] as? NSNumber)?.intValue ?? (dict["assistantCount"] as? Int) ?? 0,
                    userCount: (dict["userCount"] as? NSNumber)?.intValue ?? (dict["userCount"] as? Int) ?? 0,
                    hasUnseenAssistantNode: (dict["hasUnseenAssistantNode"] as? Bool) ?? ((dict["hasUnseenAssistantNode"] as? NSNumber)?.boolValue ?? false),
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
            self.isDeepThinkEnabled = snap.deepThinkEnabled
            self.isWebSearchEnabled = snap.webSearchEnabled
            if snap.captchaRequired {
                self.backendStatus = .captchaRequired
            } else if snap.loginRequired {
                self.backendStatus = .loginRequired
            } else if snap.hasComposer {
                self.backendStatus = (snap.isGenerating || snap.isThinkingOnly)
                    ? .generating(hint: snap.latestStatusHint.isEmpty ? nil : snap.latestStatusHint)
                    : .ready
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

    /// Toggles Doubao's native "深度思考" or "联网搜索" pill inside the hidden/live WebView without leaving InkNote's native UI.
    func toggleDoubaoFeature(_ feature: DoubaoWebFeature) async -> (found: Bool, active: Bool) {
        guard webView.window != nil else { return (false, false) }
        let keywordsJS: String
        switch feature {
        case .deepThink:
            keywordsJS = "['深度思考', '深度推理']"
        case .webSearch:
            keywordsJS = "['联网搜索', '联网', '搜索网页']"
        }
        let js = """
        (function() {
            try {
                function isVisible(el) {
                    if (!el) return false;
                    const s = window.getComputedStyle(el);
                    if (s.display === 'none' || s.visibility === 'hidden' || parseFloat(s.opacity || '1') < 0.08) return false;
                    const r = el.getBoundingClientRect();
                    return r.width >= 20 && r.height >= 16;
                }
                const keywords = \(keywordsJS);
                const composerCandidates = Array.from(document.querySelectorAll('textarea, [contenteditable="true"]')).filter(isVisible);
                const activeComposer = composerCandidates.length > 0 ? composerCandidates[composerCandidates.length - 1] : null;
                let searchRoot = document;
                if (activeComposer) {
                    let cur = activeComposer.parentElement;
                    let best = cur;
                    for (let depth = 0; depth < 6 && cur && cur !== document.body && cur.tagName !== 'MAIN'; depth++) {
                        if (cur.getBoundingClientRect().height > 280) break;
                        best = cur;
                        cur = cur.parentElement;
                    }
                    if (best) searchRoot = best;
                }
                const controls = Array.from(searchRoot.querySelectorAll('button, [role="button"], [role="switch"]'));
                for (const el of controls) {
                    if (el.closest('nav, header, aside, [data-testid*="receive_message"], [data-testid*="send_message"], [class*="message-list"], [class*="chat-list"]')) continue;
                    if (!isVisible(el)) continue;
                    const label = ((el.innerText || el.textContent || '') + ' ' + (el.getAttribute('aria-label') || '') + ' ' + (el.getAttribute('title') || '')).trim();
                    if (!label || label.length > 26) continue;
                    if (keywords.some(k => label.includes(k))) {
                        el.click();
                        return true;
                    }
                }
                return false;
            } catch (e) {
                return false;
            }
        })();
        """
        let clicked: Bool = await withCheckedContinuation { cont in
            webView.evaluateJavaScript(js) { res, _ in
                let ok = (res as? Bool) ?? ((res as? NSNumber)?.boolValue ?? false)
                Task { @MainActor in cont.resume(returning: ok) }
            }
        }
        guard clicked else { return (false, false) }
        try? await Task.sleep(nanoseconds: 220_000_000)
        if let snap = await probeBackendSnapshot(includeFullText: false) {
            isDeepThinkEnabled = snap.deepThinkEnabled
            isWebSearchEnabled = snap.webSearchEnabled
            let active = (feature == .deepThink) ? snap.deepThinkEnabled : snap.webSearchEnabled
            DiagnosticsService.log(.feature, level: .info, source: "DoubaoBridge", "已透传切换豆包「\(feature.displayName)」-> \(active ? "开启" : "关闭")")
            return (true, active)
        }
        if feature == .deepThink {
            isDeepThinkEnabled.toggle()
            return (true, isDeepThinkEnabled)
        } else {
            isWebSearchEnabled.toggle()
            return (true, isWebSearchEnabled)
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
    /// with the same reasoning-block separation and clean LaTeX/Markdown preservation.
    func syncMessagesFromWebPage() async -> [AIMessage] {
        guard webView.window != nil else { return [] }
        let js = """
        (function() {
            try {
                \(Self.sharedDomExtractionHelpersJS)

                const userNodes = Array.from(document.querySelectorAll('[data-testid="send_message"], [data-testid*="send_message"], [data-testid*="user_message"], [data-role="user"], [class*="user-message"]'))
                    .filter(el => isVisibleBox(el, 16, 8) && !isComposerOrChrome(el));
                const botNodes = Array.from(document.querySelectorAll('[data-testid="receive_message"], [data-testid*="receive_message"], [data-role="assistant"], [class*="bot-message"], [class*="ai-message"]'))
                    .filter(el => isVisibleBox(el, 20, 8) && !isComposerOrChrome(el) && !isUserMessageNode(el));

                const dedup = arr => arr.filter((el, i, a) => !a.some((o, j) => j !== i && o.contains(el)));
                const combined = [
                    ...dedup(userNodes).map(el => ({ el, isUser: true })),
                    ...dedup(botNodes).map(el => ({ el, isUser: false }))
                ];
                combined.sort((a, b) => (a.el.compareDocumentPosition(b.el) & Node.DOCUMENT_POSITION_FOLLOWING) ? -1 : 1);

                const items = [];
                for (const entry of combined.slice(-30)) {
                    const hasImg = !!entry.el.querySelector('img[src^="http"], img[src^="blob:"], img[src^="data:"]');
                    if (entry.isUser) {
                        const txt = convertDomToCleanMarkdown(cloneWithMathAnnotations(entry.el));
                        if (!txt && !hasImg) continue;
                        items.push({
                            isUser: true,
                            content: txt || '（已发送图片）',
                            reasoning: '',
                            hasImg: hasImg
                        });
                    } else {
                        const split = splitReasoningAndAnswer(entry.el);
                        if (!split.answer && !split.reasoning) continue;
                        // Merge consecutive assistant nodes (e.g. separate think node + answer node) into one turn
                        if (items.length > 0 && !items[items.length - 1].isUser) {
                            const prev = items[items.length - 1];
                            if (split.reasoning) {
                                prev.reasoning = prev.reasoning ? (prev.reasoning + '\\n\\n' + split.reasoning) : split.reasoning;
                            }
                            if (split.answer) {
                                prev.content = prev.content ? (prev.content + '\\n\\n' + split.answer) : split.answer;
                            }
                        } else {
                            items.push({
                                isUser: false,
                                content: split.answer,
                                reasoning: split.reasoning,
                                hasImg: false
                            });
                        }
                    }
                }
                return items.filter(it => it.isUser || it.content.length > 0);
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
            var rawContent = ((dict["content"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let rawReasoning = ((dict["reasoning"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if isUser {
                rawContent = Self.stripInjectedFormatWrappersFromUserPrompt(rawContent)
            }
            guard !rawContent.isEmpty else { return nil }
            let hasImg = (dict["hasImg"] as? Bool) ?? ((dict["hasImg"] as? NSNumber)?.boolValue ?? false)
            let repaired = isUser ? rawContent : Self.repairBrokenMathLines(rawContent)
            let formatted = isUser ? repaired : AIFormulaExtractor.normalizeParagraphSpacing(repaired)
            return AIMessage(
                isUser: isUser,
                content: formatted.isEmpty ? rawContent : formatted,
                canImportAsMindMap: !isUser && rawContent.contains("#") && rawContent.contains("- "),
                attachedImageHint: (isUser && hasImg) ? "图片附件" : nil,
                reasoningSummary: (!isUser && !rawReasoning.isEmpty) ? rawReasoning : nil
            )
        }
        return parsed
    }

    private static let formatGuardrailFooter = "【排版提醒】请按 `## 题目识别 / ## 思路拆解 / ## 关键步骤 / ## 最终结论 / ## 易错提醒` 分块输出；所有分数必须用 `\\frac{分子}{分母}`、定积分用 `\\int_{下限}^{上限}`、所有变量幂次下标必须用标准 LaTeX `$...$` 或独立行 `$$...$$` 包裹，切勿裸写 `x2` 或在 `$...$` 外套 `**`。"

    private static func stripInjectedFormatWrappersFromUserPrompt(_ raw: String) -> String {
        var out = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if out.hasPrefix("【InkNote 输出格式规范】"),
           let sepRange = out.range(of: "\n\n---\n\n") {
            out = String(out[sepRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let ctxRange = out.range(of: "【InkNote 画布内容】"),
           let sepRange = out.range(of: "\n\n---\n\n", range: ctxRange.upperBound..<out.endIndex) {
            out = String(out[sepRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if out.hasPrefix("【要求】请仅输出标准 Markdown 思维导图层级"),
           let nlRange = out.range(of: "\n\n") {
            out = String(out[nlRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let footRange = out.range(of: "\n\n【排版提醒】") {
            out = String(out[..<footRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return out
    }

    private static func isTransientThinkingOrPlaceholderReply(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 56 else { return false }
        let exactPlaceholders = [
            "思考中", "思考中...", "思考中…", "正在思考", "正在思考...", "正在思考…",
            "深度思考中", "深度思考中...", "正在深度思考", "思考过程", "已深度思考", "已完成思考",
            "联网搜索中", "正在搜索", "正在联网搜索", "搜索中", "分析中", "分析中...", "分析中…",
            "正在生成", "生成中...", "分析用户输入意图", "分析用户意图", "理解用户意图", "理解用户需求",
            "分析用户需求", "分析问题", "拆解问题", "构思回复"
        ]
        if exactPlaceholders.contains(trimmed) {
            return true
        }
        let prefixes = [
            "已深度思考", "深度思考", "正在思考", "思考中", "分析用户输入", "分析用户意图",
            "理解用户意图", "理解用户需求", "正在联网搜索", "参考了", "已阅读"
        ]
        if trimmed.count <= 36 && prefixes.contains(where: { trimmed.hasPrefix($0) }) {
            return true
        }
        return false
    }

    /// Detects casual short greetings ("你好", "在吗", "谢谢") so we don't prepend 300-char format instructions
    /// that unnecessarily force Doubao into deep-thinking intent analysis.
    private static func isCasualShortPrompt(_ text: String) -> Bool {
        let clean = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "！!？?。.,，~～"))
        guard clean.count <= 10 else { return false }
        let casualSet: Set<String> = [
            "你好", "您好", "嗨", "哈喽", "hello", "hi", "hey", "在吗", "在不在",
            "早上好", "中午好", "下午好", "晚上好", "谢谢", "多谢", "感谢", "好的", "收到", "明白", "测试", "test"
        ]
        return casualSet.contains(clean.lowercased())
    }

    /// Safety net for web math DOMs that split a single formula across multiple 1–6 char lines
    /// (e.g. "x\n2\n=i\n2" -> "$$x^{2} = i^{2}$$" or "x\n1\n=i,x\n2\n=-i" -> "$$x_{1} = i, x_{2} = -i$$").
    static func repairBrokenMathLines(_ input: String) -> String {
        var preCleaned = input.replacingOccurrences(of: "\r\n", with: "\n")
        // Unwrap redundant bold markers around LaTeX delimiters (prevents **$[1,2]** -> ****[1,2]**** artifacts)
        if preCleaned.contains("**$") {
            if let rxBlock = try? NSRegularExpression(pattern: #"\*\*\s*(\$\$[^$]+\$\$)\s*\*\*"#) {
                let ns = preCleaned as NSString
                preCleaned = rxBlock.stringByReplacingMatches(in: preCleaned, range: NSRange(location: 0, length: ns.length), withTemplate: "$1")
            }
            if let rxInline = try? NSRegularExpression(pattern: #"\*\*\s*(\$[^$\n]+\$)\s*\*\*"#) {
                let ns = preCleaned as NSString
                preCleaned = rxInline.stringByReplacingMatches(in: preCleaned, range: NSRange(location: 0, length: ns.length), withTemplate: "$1")
            }
        }
        let lines = preCleaned.components(separatedBy: "\n")
        var output: [String] = []
        var idx = 0
        var inCodeBlock = false
        var inMathBlock = false

        // Match only flattened DEFINITE integrals with plausible bounds (rejects `∫10x dx` where lo=1, hi=0!)
        let flattenedIntegralRegex = try? NSRegularExpression(pattern: #"^(?:\*\*)?\$?∫([0-9∞π]|a(?=[bB])|0)([0-9∞π]|b(?=[fFgGx(\[])|a)(.+?d[xytuvsθφ](?:.*)?)\$?(?:\*\*)?$"#)
        let bareEqualRegex = try? NSRegularExpression(pattern: #"(?<![=<>!≈≠≤≥])=(?!=)"#)

        func isShortMathFragment(_ line: String) -> Bool {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty && t.count <= 14 else { return false }
            if t.hasPrefix("#") || t.hasPrefix("-") || t.hasPrefix("*") || t.hasPrefix(">") || t.hasPrefix("|") || t.hasPrefix("```") || t.hasPrefix("$$") {
                return false
            }
            // Reject numbered list items like "1." or "2."
            if t.range(of: #"^\d+\.$"#, options: .regularExpression) != nil {
                return false
            }
            // Must contain zero CJK characters and only math/ASCII identifier characters
            for scalar in t.unicodeScalars {
                if (0x4E00...0x9FFF).contains(scalar.value) || (0x3400...0x4DBF).contains(scalar.value) {
                    return false
                }
            }
            let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789+-=*/^_.,()[]{}±×÷≈≠≤≥<>√∞πθλΔαβγ ")
            return t.unicodeScalars.allSatisfy { allowed.contains($0) }
        }

        while idx < lines.count {
            let raw = lines[idx]
            let trimmed = raw.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                // Avoid toggling code-block mode permanently on single-line inline fences like ```code```
                let restAfterFence = String(trimmed.dropFirst(3))
                if inCodeBlock || !restAfterFence.contains("```") {
                    inCodeBlock.toggle()
                }
                output.append(raw)
                idx += 1
                continue
            }
            if !inCodeBlock && (trimmed == "$$" || trimmed == "\\[" || trimmed == "\\]") {
                inMathBlock.toggle()
                output.append(raw)
                idx += 1
                continue
            }
            if !inCodeBlock && !inMathBlock,
               let intRx = flattenedIntegralRegex {
                let nsLine = trimmed as NSString
                if let m = intRx.firstMatch(in: trimmed, range: NSRange(location: 0, length: nsLine.length)),
                   m.numberOfRanges >= 4 {
                    let lo = nsLine.substring(with: m.range(at: 1))
                    let hi = nsLine.substring(with: m.range(at: 2))
                    // Guard against mis-splitting two-digit integrand coefficients like `∫10x dx` or `∫20x dx`!
                    let isSuspiciousTwoDigitCoeff: Bool = {
                        if let loN = Int(lo), let hiN = Int(hi), loN >= 1 && hiN == 0 { return true }
                        return false
                    }()
                    if isSuspiciousTwoDigitCoeff {
                        output.append(raw)
                        idx += 1
                        continue
                    }
                    var body = nsLine.substring(with: m.range(at: 3)).trimmingCharacters(in: .whitespaces)
                    if let powRx = try? NSRegularExpression(pattern: #"([a-zA-Z])([2-9])(?=\s*(?:d[xytuv]|[\+\-\=\)]|$))"#) {
                        let nsBody = body as NSString
                        body = powRx.stringByReplacingMatches(in: body, range: NSRange(location: 0, length: nsBody.length), withTemplate: "$1^{$2}")
                    }
                    output.append("$$\\int_{\(lo)}^{\(hi)} \(body)$$")
                    idx += 1
                    continue
                }
            }
            if inCodeBlock || inMathBlock || !isShortMathFragment(trimmed) {
                output.append(raw)
                idx += 1
                continue
            }

            // Collect contiguous run of short math-only fragments
            var endIdx = idx
            var run: [String] = []
            while endIdx < lines.count && isShortMathFragment(lines[endIdx]) {
                run.append(lines[endIdx].trimmingCharacters(in: .whitespaces))
                endIdx += 1
            }

            let joinedProbe = run.joined()
            let hasRelationOrOp = joinedProbe.contains("=") || joinedProbe.contains("±") || joinedProbe.contains("≈") || joinedProbe.contains("≠") || joinedProbe.contains("≤") || joinedProbe.contains("≥")
            let hasSingleCharPiece = run.contains { $0.count <= 2 }

            if run.count >= 2 && hasRelationOrOp && hasSingleCharPiece {
                // Reconstruct smart superscripts / subscripts across broken token lines
                let isIndexedPair = joinedProbe.contains(",") && run.contains("1") && run.contains("2")
                var rebuilt = ""
                for (k, token) in run.enumerated() {
                    let isPureShortDigits = token.range(of: #"^\d{1,2}$"#, options: .regularExpression) != nil
                    let prevEndsWithLetter = rebuilt.last.map { $0.isLetter } ?? false
                    if k > 0 && isPureShortDigits && prevEndsWithLetter {
                        if isIndexedPair && (token == "1" || token == "2" || token == "3") {
                            rebuilt += "_{\(token)}"
                        } else {
                            rebuilt += "^{\(token)}"
                        }
                    } else if token.hasPrefix("=") || token.hasPrefix("+") || token.hasPrefix("-") {
                        rebuilt += " " + token
                    } else {
                        rebuilt += token
                    }
                }
                var spacedFormula = rebuilt
                if let eqRx = bareEqualRegex {
                    let nsRebuilt = spacedFormula as NSString
                    spacedFormula = eqRx.stringByReplacingMatches(
                        in: spacedFormula,
                        range: NSRange(location: 0, length: nsRebuilt.length),
                        withTemplate: " = "
                    )
                }
                let cleanedFormula = spacedFormula
                    .replacingOccurrences(of: ",", with: ", ")
                    .replacingOccurrences(of: "  ", with: " ")
                    .trimmingCharacters(in: .whitespaces)
                output.append("$$" + cleanedFormula + "$$")
                idx = endIdx
            } else {
                for j in idx..<endIdx {
                    output.append(lines[j])
                }
                idx = endIdx
            }
        }

        return output.joined(separator: "\n")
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
        await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                injectImageIntoInput(image, promptText: promptText, autoSend: autoSend) { attached, injected, sent in
                    cont.resume(returning: (attached, injected, sent))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancelPendingImageInjection()
            }
        }
    }

    /// Drives the hidden/live Doubao web page as a streaming AI backend:
    /// sends prompt (and optional lasso/viewport image), waits through deep-thinking phases until
    /// actual answer text streams & completes, separating reasoning from final answer cleanly.
    func streamChatViaWebBackend(
        userPrompt: String,
        canvasContext: String,
        adaptationPrompt: String,
        attachedImage: UIImage?,
        isMindMap: Bool,
        onStatusHint: @escaping @MainActor (String) -> Void,
        onPartial: @escaping @MainActor (_ partialAnswer: String, _ partialReasoning: String?) -> Void
    ) async throws -> AIStreamResult {
        // Allow up to 1.5s for SwiftUI to mount the shared WKWebView into the window on first launch
        if webView.window == nil {
            for _ in 0..<10 {
                try? await Task.sleep(nanoseconds: 150_000_000)
                if Task.isCancelled { throw DoubaoBackendError.cancelled }
                if webView.window != nil { break }
            }
        }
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
        let startTermEpoch = processTerminationEpoch
        let turnSeenToken = UUID().uuidString
        let baselineSnap = await probeBackendSnapshot(includeFullText: true) ?? readySnap
        let baselineCount = baselineSnap.assistantCount
        let baselineUserCount = baselineSnap.userCount
        let baselineFingerprint = baselineSnap.latestFingerprint
        let baselineText = baselineSnap.latestReplyText
        await markExistingAssistantNodes(epochToken: turnSeenToken)

        // Build clean outgoing payload sent to Doubao web (keep casual greetings lightweight!)
        let isCasual = (attachedImage == nil && !isMindMap && Self.isCasualShortPrompt(userPrompt))
        var payloadSections: [String] = []
        var cleanAdapt = adaptationPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanAdapt.hasPrefix("你现在作为 iPad 笔记软件 InkNote 的结构化学习引擎") && !cleanAdapt.contains("\\frac{分子}{分母}") {
            cleanAdapt = AppSettings.defaultDoubaoAdaptationPrompt
        }
        let injectedFullAdapt = (!isCasual && !hasSentSessionAdaptation && !cleanAdapt.isEmpty)
        if injectedFullAdapt {
            payloadSections.append("【InkNote 输出格式规范】\n\(cleanAdapt)")
        }
        let cleanContext = canvasContext.trimmingCharacters(in: .whitespacesAndNewlines)
        if !isCasual && !cleanContext.isEmpty && attachedImage == nil {
            let cappedContext = cleanContext.count > 6000
                ? String(cleanContext.prefix(6000)) + "\n…（上下文过长已截断）"
                : cleanContext
            payloadSections.append("【InkNote 画布内容】\n\(cappedContext)")
        }
        if isMindMap {
            payloadSections.append("【要求】请仅输出标准 Markdown 思维导图层级（# 主题 / ## 分支 / - 要点），不要多余开场白或代码块围栏。\n\n\(userPrompt)")
        } else if !isCasual && !injectedFullAdapt && !userPrompt.contains("\\frac{分子}{分母}") {
            payloadSections.append("\(userPrompt)\n\n\(Self.formatGuardrailFooter)")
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
                try? await Task.sleep(nanoseconds: 500_000_000)
                _ = await pressEnterInComposer()
                try? await Task.sleep(nanoseconds: 300_000_000)
                let postCheck = await probeBackendSnapshot(includeFullText: false, seenToken: turnSeenToken)
                didSend = (postCheck?.composerLength == 0)
                    || (postCheck?.isGenerating == true)
                    || (postCheck?.hasUnseenAssistantNode == true)
                    || ((postCheck?.userCount ?? 0) > baselineUserCount)
                    || ((postCheck?.assistantCount ?? 0) > baselineCount)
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
                let postCheck = await probeBackendSnapshot(includeFullText: false, seenToken: turnSeenToken)
                didSend = (postCheck?.composerLength == 0)
                    || (postCheck?.isGenerating == true)
                    || (postCheck?.hasUnseenAssistantNode == true)
                    || ((postCheck?.userCount ?? 0) > baselineUserCount)
                    || ((postCheck?.assistantCount ?? 0) > baselineCount)
            }
        }

        if !didSend {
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

        if !isCasual && !cleanAdapt.isEmpty {
            hasSentSessionAdaptation = true
        }
        backendStatus = .generating(hint: "豆包正在接收并思考...")
        onStatusHint("豆包已收到，正在思考...")
        DiagnosticsService.log(
            .feature,
            level: .info,
            source: "DoubaoBridge",
            "原生界面已向豆包网页发送提问 | 图片=\(attachedImage != nil) | 轻聊=\(isCasual) | 字符数=\(outgoingPayload.count) | 基线U=\(baselineUserCount)/A=\(baselineCount)"
        )

        // Streaming scrape loop (320ms cadence; hard inactivity convergence guarantees we NEVER hang after Doubao finishes!)
        let startTime = Date()
        var idleDeadline = startTime.addingTimeInterval(38.0)
        let hardMaxDeadline = startTime.addingTimeInterval(180.0)
        var sawGenerating = false
        var sawNewReplyNode = false
        var didRetryEnter = false
        var lastRawFingerprint = baselineFingerprint
        var lastEmittedAnswer = ""
        var lastEmittedReasoning = ""
        var lastAnswerGrowthTime = startTime
        var lastAnyGrowthTime = startTime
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
            if processTerminationEpoch != startTermEpoch {
                backendStatus = .error("豆包网页进程重启，请重试")
                throw DoubaoBackendError.pageNotReady
            }

            guard let lightSnap = await probeBackendSnapshot(includeFullText: false, seenToken: turnSeenToken) else {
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

            let isNewTurn = lightSnap.hasUnseenAssistantNode
                || (lightSnap.assistantCount > baselineCount)
                || (!lightSnap.latestFingerprint.isEmpty && lightSnap.latestFingerprint != baselineFingerprint)

            if lightSnap.isGenerating || lightSnap.isThinkingOnly {
                sawGenerating = true
                // Only extend deadline while answer hasn't stalled yet (prevents permanent false-positive extension!)
                if lastEmittedAnswer.isEmpty || Date().timeIntervalSince(lastAnswerGrowthTime) < 5.0 {
                    idleDeadline = min(hardMaxDeadline, max(idleDeadline, Date().addingTimeInterval(26.0)))
                }
            }

            if !sawGenerating && !isNewTurn && !didRetryEnter && Date().timeIntervalSince(startTime) > 7.0 && lightSnap.composerLength > 0 {
                didRetryEnter = true
                _ = await pressEnterInComposer()
            }

            let shouldRunFullScrape = isNewTurn && (
                lightSnap.latestFingerprint != lastRawFingerprint
                || !sawNewReplyNode
                || (lastEmittedAnswer.isEmpty && !lightSnap.isThinkingOnly)
            )
            if isNewTurn {
                sawNewReplyNode = true
            }

            if shouldRunFullScrape {
                if let fullSnap = await probeBackendSnapshot(includeFullText: true, seenToken: turnSeenToken) {
                    lastRawFingerprint = fullSnap.latestFingerprint
                    let rawAnswer = fullSnap.latestReplyText
                    let rawReasoning = fullSnap.latestReasoningText
                    let hint = fullSnap.latestStatusHint

                    if !hint.isEmpty && rawAnswer.isEmpty {
                        backendStatus = .generating(hint: "豆包深度思考：\(hint)")
                        onStatusHint("豆包深度思考：\(hint)")
                    } else if (fullSnap.isThinkingOnly || (!rawReasoning.isEmpty && rawAnswer.isEmpty)) {
                        backendStatus = .generating(hint: "豆包正在深度思考，等待正式回复...")
                        onStatusHint("豆包正在深度思考，等待正式回复...")
                    } else if fullSnap.isGenerating && !fullSnap.hasActionBar {
                        backendStatus = .generating(hint: "豆包正在回复...")
                    }

                    let isPlaceholder = Self.isTransientThinkingOrPlaceholderReply(rawAnswer)
                    let effectiveAnswer: String
                    if isPlaceholder {
                        effectiveAnswer = ""
                        onStatusHint("豆包深度思考：\(rawAnswer)")
                    } else if !fullSnap.hasUnseenAssistantNode && rawAnswer == baselineText && fullSnap.assistantCount <= baselineCount && fullSnap.userCount <= baselineUserCount {
                        effectiveAnswer = ""
                    } else {
                        effectiveAnswer = rawAnswer
                    }

                    let effectiveReasoning: String
                    if !rawReasoning.isEmpty {
                        effectiveReasoning = rawReasoning
                    } else if isPlaceholder && !rawAnswer.isEmpty {
                        effectiveReasoning = rawAnswer
                    } else {
                        effectiveReasoning = ""
                    }

                    if !effectiveAnswer.isEmpty || !effectiveReasoning.isEmpty {
                        let formattedAnswer: String
                        if effectiveAnswer.isEmpty {
                            formattedAnswer = ""
                        } else {
                            let repaired = Self.repairBrokenMathLines(effectiveAnswer)
                            let norm = AIFormulaExtractor.normalizeParagraphSpacing(repaired)
                            formattedAnswer = norm.isEmpty ? repaired : norm
                        }
                        if formattedAnswer != lastEmittedAnswer || effectiveReasoning != lastEmittedReasoning {
                            let now = Date()
                            if formattedAnswer != lastEmittedAnswer {
                                lastAnswerGrowthTime = now
                            }
                            lastAnyGrowthTime = now
                            lastEmittedAnswer = formattedAnswer
                            lastEmittedReasoning = effectiveReasoning
                            stablePolls = 0
                            idleDeadline = min(hardMaxDeadline, max(idleDeadline, now.addingTimeInterval(24.0)))
                            onPartial(formattedAnswer, effectiveReasoning.isEmpty ? nil : effectiveReasoning)
                        }
                    }
                }
                continue
            }

            // While still in thinking-only phase (actual answer hasn't started yet), NEVER prematurely finalize!
            if lightSnap.isThinkingOnly || lastEmittedAnswer.isEmpty {
                stablePolls = 0
                if !lightSnap.latestStatusHint.isEmpty && lastEmittedAnswer.isEmpty {
                    let msg = "豆包深度思考：\(lightSnap.latestStatusHint)"
                    backendStatus = .generating(hint: msg)
                    onStatusHint(msg)
                }
                continue
            }

            // Real non-thinking answer text has arrived: evaluate 3 rock-solid finish conditions!
            let now = Date()
            let answerQuietSeconds = now.timeIntervalSince(lastAnswerGrowthTime)
            let anyQuietSeconds = now.timeIntervalSince(lastAnyGrowthTime)

            let finishedByActionBar = lightSnap.hasActionBar && answerQuietSeconds >= 0.75
            let finishedByIdle = !lightSnap.isGenerating && answerQuietSeconds >= 3.5
            // Respect active streaming indicator: allow 18s pause during mid-answer tool/reasoning stalls, 5.0s when idle
            let hardQuietThreshold: TimeInterval = lightSnap.isGenerating ? 18.0 : 5.0
            let finishedByHardQuiet = answerQuietSeconds >= hardQuietThreshold && anyQuietSeconds >= hardQuietThreshold

            if finishedByActionBar || finishedByIdle || finishedByHardQuiet {
                stablePolls += 1
                let needPolls = (finishedByActionBar || finishedByHardQuiet) ? 1 : 3
                if stablePolls >= needPolls {
                    if let finalSnap = await probeBackendSnapshot(includeFullText: true, seenToken: turnSeenToken) {
                        let finalRaw = finalSnap.latestReplyText
                        if !finalRaw.isEmpty && !Self.isTransientThinkingOrPlaceholderReply(finalRaw) {
                            let repaired = Self.repairBrokenMathLines(finalRaw)
                            let formatted = AIFormulaExtractor.normalizeParagraphSpacing(repaired)
                            lastEmittedAnswer = formatted.isEmpty ? repaired : formatted
                        }
                        if !finalSnap.latestReasoningText.isEmpty {
                            lastEmittedReasoning = finalSnap.latestReasoningText
                        }
                    }
                    let finalAnswer = lastEmittedAnswer
                    let finalReasoning: String? = lastEmittedReasoning.isEmpty ? nil : lastEmittedReasoning
                    backendStatus = .ready
                    DiagnosticsService.log(
                        .feature,
                        level: .info,
                        source: "DoubaoBridge",
                        "豆包网页流式返回完成 | 正文 \(finalAnswer.count) 字 | 思考 \(finalReasoning?.count ?? 0) 字 | actionBar=\(lightSnap.hasActionBar) | hardQuiet=\(finishedByHardQuiet)"
                    )
                    return AIStreamResult(
                        answer: finalAnswer,
                        reasoning: finalReasoning,
                        didFallbackFromVision: false
                    )
                }
            } else {
                stablePolls = 0
            }
        }

        // Timeout fallback: preserve real answer if partially captured, NEVER pass a raw thinking-phase title off as the final answer!
        if !lastEmittedAnswer.isEmpty && !Self.isTransientThinkingOrPlaceholderReply(lastEmittedAnswer) {
            backendStatus = .ready
            return AIStreamResult(
                answer: lastEmittedAnswer,
                reasoning: lastEmittedReasoning.isEmpty ? nil : lastEmittedReasoning,
                didFallbackFromVision: false
            )
        }
        backendStatus = .error("等待正式回复超时")
        throw DoubaoBackendError.timeoutNoReply
    }
}
