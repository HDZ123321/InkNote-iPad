import SwiftUI

// MARK: - Native Vector LaTeX & Math Formula Typesetting Engine
// Zero-WebView, zero-OOM, 500%-zoom razor-sharp SwiftUI vector renderer supporting:
// fractions (\frac), radical roofs (\sqrt[n]{...}), scripts (x^{a}_{b}), big operators (\sum/\int/\prod/\lim),
// matrices & piecewise cases (\begin{pmatrix/bmatrix/vmatrix/cases}), accents (\vec/\bar/\hat/\overline),
// Greek/physics/chemistry symbols, and legacy InkNote Unicode formulas.

indirect enum MathASTNode: Equatable {
    case row([MathASTNode])
    case text(String, italic: Bool, bold: Bool)
    case op(String)
    case space(CGFloat)
    case fraction(numerator: MathASTNode, denominator: MathASTNode, style: FractionStyle = .normal)
    case sqrt(index: MathASTNode?, body: MathASTNode)
    case script(base: MathASTNode, sub: MathASTNode?, sup: MathASTNode?)
    case bigOp(symbol: String, sub: MathASTNode?, sup: MathASTNode?, limitsAboveBelow: Bool, explicitLimits: Bool? = nil)
    case accent(kind: AccentKind, body: MathASTNode)
    case boxed(MathASTNode)
    case cancel(MathASTNode)
    case stack(base: MathASTNode, above: MathASTNode?, below: MathASTNode?)
    case colored(String, MathASTNode)
    case styled(italic: Bool?, bold: Bool?, body: MathASTNode)
    case delimited(left: String, right: String, body: MathASTNode)
    case scaledDelimiter(String, scale: CGFloat)
    case matrix(left: String, right: String, rows: [[MathASTNode]], isLeftAligned: Bool = false)
    case alignedRows([[MathASTNode]], isCentered: Bool = false)
    case tallBar

    enum FractionStyle: Equatable {
        case normal
        case display
        case text
    }

    enum AccentKind: Equatable {
        case vec
        case overarrow
        case overline
        case underline
        case overbrace
        case underbrace
        case hat
        case tilde
        case dot
        case ddot
    }
}

enum NativeMathParser {

    // MARK: - Symbol & Operator Dictionaries

    private static let greekAndSymbols: [String: String] = [
        // Lowercase Greek
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ε", "varepsilon": "ε",
        "zeta": "ζ", "eta": "η", "theta": "θ", "vartheta": "ϑ", "iota": "ι", "kappa": "κ",
        "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ", "pi": "π", "varpi": "ϖ",
        "rho": "ρ", "varrho": "ϱ", "sigma": "σ", "varsigma": "ς", "tau": "τ", "upsilon": "υ",
        "phi": "φ", "varphi": "ϕ", "chi": "χ", "psi": "ψ", "omega": "ω",
        // Uppercase Greek
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ",
        "Pi": "Π", "Sigma": "Σ", "Upsilon": "Υ", "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
        // Relations & Binary Operators
        "pm": "±", "mp": "∓", "times": "×", "div": "÷", "cdot": "·", "cdotp": "·", "cdots": "⋯", "dotsb": "⋯", "ldots": "…", "dotsc": "…", "dots": "…",
        "vdots": "⋮", "ddots": "⋱",
        "leq": "≤", "le": "≤", "leqslant": "≤", "geq": "≥", "ge": "≥", "geqslant": "≥", "neq": "≠", "ne": "≠", "approx": "≈",
        "equiv": "≡", "sim": "∼", "simeq": "≃", "cong": "≅", "propto": "∝", "ll": "≪", "gg": "≫", "triangleq": "≜",
        "infty": "∞", "partial": "∂", "nabla": "∇", "hbar": "ℏ", "ell": "ℓ", "aleph": "ℵ",
        "forall": "∀", "exists": "∃", "nexists": "∄", "emptyset": "∅", "varnothing": "∅",
        "in": "∈", "notin": "∉", "ni": "∋", "subset": "⊂", "supset": "⊃", "subseteq": "⊆", "supseteq": "⊇",
        "cup": "∪", "cap": "∩", "setminus": "∖", "land": "∧", "lor": "∨", "lnot": "¬", "neg": "¬",
        "to": "→", "rightarrow": "→", "longrightarrow": "→", "leftarrow": "←", "longleftarrow": "←", "leftrightarrow": "↔", "longleftrightarrow": "↔",
        "Rightarrow": "⇒", "Longrightarrow": "⇒", "Leftarrow": "⇐", "Longleftarrow": "⇐", "Leftrightarrow": "⇔", "Longleftrightarrow": "⇔", "iff": "⇔", "implies": "⇒",
        "mapsto": "↦", "uparrow": "↑", "downarrow": "↓", "rightleftharpoons": "⇌",
        "angle": "∠", "perp": "⊥", "parallel": "∥", "triangle": "△", "triangledown": "▽", "square": "□", "blacksquare": "■", "diamond": "◇", "bullet": "•", "circ": "∘", "degree": "°",
        "therefore": "∴", "because": "∵", "prime": "′", "star": "⋆", "ast": "∗", "oplus": "⊕", "otimes": "⊗", "dagger": "†", "ddagger": "‡",
        "langle": "⟨", "rangle": "⟩", "lceil": "⌈", "rceil": "⌉", "lfloor": "⌊", "rfloor": "⌋",
        "mid": "|", "vert": "|", "lvert": "|", "rvert": "|", "Vert": "‖", "lVert": "‖", "rVert": "‖",
        "colon": ":", "complement": "∁",
        "Re": "Re", "Im": "Im"
    ]

    private static let uprightFunctions: Set<String> = [
        "sin", "cos", "tan", "cot", "sec", "csc", "arcsin", "arccos", "arctan",
        "sinh", "cosh", "tanh", "ln", "log", "lg", "exp", "det", "gcd", "lcm",
        "max", "min", "sup", "inf", "arg", "deg", "dim", "ker", "hom", "mod", "Pr"
    ]

    private static let blackboardMap: [Character: String] = [
        "R": "ℝ", "C": "ℂ", "Z": "ℤ", "N": "ℕ", "Q": "ℚ", "P": "ℙ", "E": "𝔼", "F": "𝔽",
        "H": "ℍ", "K": "𝕂", "A": "𝔸", "I": "𝕀"
    ]

    private static let parseCacheLock = NSLock()
    private static var parseCache: [String: [MathASTNode]] = [:]
    private static var parseCacheOrder: [String] = []
    private static let maxParseCacheEntries = 320

    private static let unicodeSupMap: [Character: String] = [
        "⁰": "0", "¹": "1", "²": "2", "³": "3", "⁴": "4", "⁵": "5", "⁶": "6", "⁷": "7", "⁸": "8", "⁹": "9",
        "⁺": "+", "⁻": "-", "⁼": "=", "⁽": "(", "⁾": ")", "ⁿ": "n", "ⁱ": "i"
    ]

    private static let unicodeSubMap: [Character: String] = [
        "₀": "0", "₁": "1", "₂": "2", "₃": "3", "₄": "4", "₅": "5", "₆": "6", "₇": "7", "₈": "8", "₉": "9",
        "₊": "+", "₋": "-", "₌": "=", "₍": "(", "₎": ")", "ₐ": "a", "ₑ": "e", "ᵢ": "i", "ⱼ": "j", "ₖ": "k", "ₙ": "n", "ₓ": "x"
    ]

    /// Parses a single or multi-line LaTeX / Unicode formula string into an array of line ASTs.
    static func parseLines(_ raw: String) -> [MathASTNode] {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("$$") && cleaned.hasSuffix("$$") && cleaned.count > 4 {
            cleaned = String(cleaned.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if cleaned.hasPrefix("\\[") && cleaned.hasSuffix("\\]") && cleaned.count > 4 {
            cleaned = String(cleaned.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if cleaned.hasPrefix("\\(") && cleaned.hasSuffix("\\)") && cleaned.count > 4 {
            cleaned = String(cleaned.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if cleaned.hasPrefix("$") && cleaned.hasSuffix("$") && cleaned.count > 2 && !cleaned.dropFirst().dropLast().contains("$") {
            cleaned = String(cleaned.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !cleaned.isEmpty else { return [] }

        parseCacheLock.lock()
        if let hit = parseCache[cleaned] {
            parseCacheLock.unlock()
            return hit
        }
        parseCacheLock.unlock()

        // Split on explicit newlines or top-level `\\` ONLY when outside `{...}` AND outside `\begin{...}...\end{...}`!
        let splitLines = splitTopLevelLineBreaks(cleaned.replacingOccurrences(of: "\r\n", with: "\n"))
        let parsed: [MathASTNode] = splitLines.map { line in
            let normalized = normalizeLegacySyntax(line)
            let parser = ScannerState(normalized)
            return parser.parseSequence(stopAt: [])
        }

        parseCacheLock.lock()
        if parseCache[cleaned] == nil {
            parseCacheOrder.append(cleaned)
            if parseCacheOrder.count > maxParseCacheEntries {
                let oldest = parseCacheOrder.removeFirst()
                parseCache.removeValue(forKey: oldest)
            }
        }
        parseCache[cleaned] = parsed
        parseCacheLock.unlock()
        return parsed
    }

    private static func splitTopLevelLineBreaks(_ source: String) -> [String] {
        var lines: [String] = []
        let chars = Array(source)
        var braceDepth = 0
        var envDepth = 0
        var buf = ""
        var i = 0

        func matches(_ lit: String, at idx: Int) -> Bool {
            let lChars = Array(lit)
            guard idx + lChars.count <= chars.count else { return false }
            for k in 0..<lChars.count where chars[idx + k] != lChars[k] { return false }
            return true
        }

        while i < chars.count {
            let c = chars[i]
            if c == "\\" && matches("\\begin{", at: i) {
                envDepth += 1
                buf.append(contentsOf: "\\begin{")
                i += 7
                continue
            }
            if c == "\\" && matches("\\end{", at: i) {
                envDepth = max(0, envDepth - 1)
                buf.append(contentsOf: "\\end{")
                i += 5
                continue
            }
            if c == "{" {
                braceDepth += 1
                buf.append(c)
                i += 1
            } else if c == "}" {
                braceDepth = max(0, braceDepth - 1)
                buf.append(c)
                i += 1
            } else if braceDepth == 0 && envDepth == 0 && c == "\n" {
                let t = buf.trimmingCharacters(in: .whitespaces)
                if !t.isEmpty { lines.append(t) }
                buf = ""
                i += 1
            } else if braceDepth == 0 && envDepth == 0 && c == "\\" && i + 1 < chars.count && chars[i + 1] == "\\" {
                let t = buf.trimmingCharacters(in: .whitespaces)
                if !t.isEmpty { lines.append(t) }
                buf = ""
                i += 2
                // Consume optional star (`\\*`) and spacing spec (`\\[4pt]`)
                if i < chars.count && chars[i] == "*" { i += 1 }
                if i < chars.count && chars[i] == "[" {
                    var j = i + 1
                    while j < chars.count && chars[j] != "]" { j += 1 }
                    if j < chars.count { i = j + 1 }
                }
            } else {
                buf.append(c)
                i += 1
            }
        }
        let tail = buf.trimmingCharacters(in: .whitespaces)
        if !tail.isEmpty { lines.append(tail) }
        return lines
    }

    /// Normalizes common InkNote legacy shorthand (like `√(b² - 4ac)`, `∫₀^∞`, `∑(k=1..n)`, `lim(x→0)`, `x²`, `x₁`,
    /// and balanced `(a)/(b)` fractions) into canonical LaTeX before AST parsing.
    private static func normalizeLegacySyntax(_ input: String) -> String {
        var s = input

        // Convert Unicode superscript/subscript runs into ^{...} / _{...}
        s = expandUnicodeScripts(s)

        // Convert `∑(k=1..n)` -> `\sum_{k=1}^{n}`
        if let sumRegex = try? NSRegularExpression(pattern: #"∑\s*\(([^()=.]+)=([^().]+)\.\.([^()]+)\)"#) {
            let ns = s as NSString
            let matches = sumRegex.matches(in: s, range: NSRange(location: 0, length: ns.length))
            for m in matches.reversed() where m.numberOfRanges >= 4 {
                let v = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                let lo = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
                let hi = ns.substring(with: m.range(at: 3)).trimmingCharacters(in: .whitespaces)
                if let r = Range(m.range, in: s) {
                    s.replaceSubrange(r, with: "\\sum_{\(v)=\(lo)}^{\(hi)} ")
                }
            }
        }

        // Convert `lim(x→0)` or `lim(Δx→0)` -> `\lim_{x \to 0}` (word-boundary guarded so `prelim(a)` stays untouched)
        if let limRegex = try? NSRegularExpression(pattern: #"\blim\s*\(([^()]+)\)"#) {
            let ns = s as NSString
            let matches = limRegex.matches(in: s, range: NSRange(location: 0, length: ns.length))
            for m in matches.reversed() where m.numberOfRanges >= 2 {
                let inner = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                if let r = Range(m.range, in: s) {
                    s.replaceSubrange(r, with: "\\lim_{\(inner)} ")
                }
            }
        }

        // Convert `∫` / `∑` / `∏` bare Unicode operators to LaTeX big operators
        s = s.replacingOccurrences(of: "∫", with: "\\int ")
        s = s.replacingOccurrences(of: "∮", with: "\\oint ")
        s = s.replacingOccurrences(of: "∑", with: "\\sum ")
        s = s.replacingOccurrences(of: "∏", with: "\\prod ")

        // Convert `√(...)` -> `\sqrt{...}` with balanced parenthesis matching
        s = convertUnicodeRadicals(s)

        // Convert `√π` / `√2` / `√x` single-char radical -> `\sqrt{π}`
        if let shortSqrt = try? NSRegularExpression(pattern: #"√([A-Za-z0-9παβγθΔ])"#) {
            let ns = s as NSString
            let matches = shortSqrt.matches(in: s, range: NSRange(location: 0, length: ns.length))
            for m in matches.reversed() where m.numberOfRanges >= 2 {
                let body = ns.substring(with: m.range(at: 1))
                if let r = Range(m.range, in: s) {
                    s.replaceSubrange(r, with: "\\sqrt{\(body)}")
                }
            }
        }

        // Convert parenthesized `^(...)` / `_(...)` into `^{...}` / `_{...}`
        s = convertParenScripts(s)

        // Convert explicit simple fractions like `(-b ± \sqrt{...}) / (2a)` or `(a + b) / (c + d)` when no \frac present
        if !s.contains("\\frac") && !s.contains("\\dfrac") && s.contains("/") {
            s = convertTopLevelSlashFractions(s)
        }

        return s
    }

    private static func expandUnicodeScripts(_ s: String) -> String {
        var result = ""
        let chars = Array(s)
        var i = 0
        while i < chars.count {
            if let mapped = unicodeSupMap[chars[i]] {
                var buf = mapped
                i += 1
                while i < chars.count, let m2 = unicodeSupMap[chars[i]] {
                    buf += m2
                    i += 1
                }
                result += "^{\(buf)}"
            } else if let mapped = unicodeSubMap[chars[i]] {
                var buf = mapped
                i += 1
                while i < chars.count, let m2 = unicodeSubMap[chars[i]] {
                    buf += m2
                    i += 1
                }
                result += "_{\(buf)}"
            } else {
                result.append(chars[i])
                i += 1
            }
        }
        return result
    }

    private static func convertUnicodeRadicals(_ s: String) -> String {
        var result = ""
        let chars = Array(s)
        var i = 0
        while i < chars.count {
            if chars[i] == "√" && i + 1 < chars.count && chars[i + 1] == "(" {
                var depth = 0
                var j = i + 1
                var foundEnd = -1
                while j < chars.count {
                    if chars[j] == "(" { depth += 1 }
                    else if chars[j] == ")" {
                        depth -= 1
                        if depth == 0 {
                            foundEnd = j
                            break
                        }
                    }
                    j += 1
                }
                if foundEnd > i + 1 {
                    let inner = String(chars[(i + 2)..<foundEnd])
                    result += "\\sqrt{\(convertUnicodeRadicals(inner))}"
                    i = foundEnd + 1
                    continue
                }
            }
            result.append(chars[i])
            i += 1
        }
        return result
    }

    private static func convertParenScripts(_ s: String) -> String {
        var result = ""
        let chars = Array(s)
        var i = 0
        while i < chars.count {
            if (chars[i] == "^" || chars[i] == "_") && i + 1 < chars.count && chars[i + 1] == "(" {
                let marker = chars[i]
                var depth = 0
                var j = i + 1
                var foundEnd = -1
                while j < chars.count {
                    if chars[j] == "(" { depth += 1 }
                    else if chars[j] == ")" {
                        depth -= 1
                        if depth == 0 {
                            foundEnd = j
                            break
                        }
                    }
                    j += 1
                }
                if foundEnd > i + 1 {
                    let inner = String(chars[(i + 2)..<foundEnd])
                    // Preserve higher-order derivative notation like f^(n), y^(k), g^(3) with visible parentheses
                    let prevChar: Character? = i > 0 ? chars[i - 1] : nil
                    let isDerivativeOrder = (marker == "^")
                        && (prevChar == "f" || prevChar == "g" || prevChar == "h" || prevChar == "y" || prevChar == "u" || prevChar == "v" || prevChar == "F")
                        && inner.count <= 3
                        && inner.allSatisfy { $0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" }
                    if isDerivativeOrder {
                        result += "^{(\(inner))}"
                    } else {
                        result += "\(marker){\(convertParenScripts(inner))}"
                    }
                    i = foundEnd + 1
                    continue
                }
            }
            result.append(chars[i])
            i += 1
        }
        return result
    }

    /// Safely converts balanced `(A) / (B)`, `(A)/x`, `1/(x)`, `∂ψ/∂t`, `dΦ/dt`, `Δc / Δt` style fractions into `\frac{...}{...}`.
    private static func convertTopLevelSlashFractions(_ s: String) -> String {
        // Mask `\text{...}` / `\textrm{...}` / `\textbf{...}` / `\textit{...}` spans so prose units like `\text{元/件}` never become stacked fractions!
        var maskedTexts: [String] = []
        var out = s
        if let textRx = try? NSRegularExpression(pattern: #"\\(?:text|textrm|textbf|textit|mathrm)\{[^{}]*\}"#) {
            let ns = out as NSString
            let matches = textRx.matches(in: out, range: NSRange(location: 0, length: ns.length))
            for m in matches.reversed() {
                if let r = Range(m.range, in: out) {
                    let token = "__INKTEXTMASK\(maskedTexts.count)__"
                    maskedTexts.append(String(out[r]))
                    out.replaceSubrange(r, with: token)
                }
            }
        }
        // Match `(expr1) / (expr2)` first
        if let rx = try? NSRegularExpression(pattern: #"\(([^()]{1,60})\)\s*/\s*\(([^()]{1,40})\)"#) {
            var safety = 0
            while safety < 6 {
                safety += 1
                let ns = out as NSString
                guard let m = rx.firstMatch(in: out, range: NSRange(location: 0, length: ns.length)),
                      m.numberOfRanges >= 3,
                      let r = Range(m.range, in: out) else { break }
                let num = ns.substring(with: m.range(at: 1))
                let den = ns.substring(with: m.range(at: 2))
                out.replaceSubrange(r, with: "\\frac{\(num)}{\(den)}")
            }
        }
        // Match `(expr1)/token` e.g. `(sin x)/x` or `(1/2)` already simple
        if let rx2 = try? NSRegularExpression(pattern: #"\(([^()]{1,40})\)\s*/\s*([A-Za-z0-9Δ∂πθ]+(?:\^\{[^}]+\})?)"#) {
            let ns = out as NSString
            let matches = rx2.matches(in: out, range: NSRange(location: 0, length: ns.length))
            for m in matches.reversed() where m.numberOfRanges >= 3 {
                if let r = Range(m.range, in: out) {
                    let num = ns.substring(with: m.range(at: 1))
                    let den = ns.substring(with: m.range(at: 2))
                    out.replaceSubrange(r, with: "\\frac{\(num)}{\(den)}")
                }
            }
        }
        // Match simple atomic `token / token` e.g. `1/2`, `∂ψ/∂t`, `dΦ/dt`, `Δc / Δt`, `U^{2}/R`, `\sqrt{π} / 2`
        if let rx3 = try? NSRegularExpression(pattern: #"(\\[a-zA-Z]+\{[^}]+\}|[A-Za-z0-9Δ∂Φψπ]+(?:\^\{[^}]+\}|_\{[^}]+\})?)\s*/\s*([A-Za-z0-9Δ∂Φψπ]+(?:\^\{[^}]+\}|_\{[^}]+\})?)"#) {
            let ns = out as NSString
            let matches = rx3.matches(in: out, range: NSRange(location: 0, length: ns.length))
            for m in matches.reversed() where m.numberOfRanges >= 3 {
                if let r = Range(m.range, in: out) {
                    let num = ns.substring(with: m.range(at: 1))
                    let den = ns.substring(with: m.range(at: 2))
                    // Avoid turning URLs, dates (2026/12), or common physical units (m/s, km/h, mol/L) into stacked fractions
                    let unitPair = "\(num)/\(den)"
                    let protectedUnits: Set<String> = [
                        "m/s", "km/h", "cm/s", "m/s^{2}", "rad/s", "kg/m", "kg/m^{3}", "g/cm^{3}",
                        "mol/L", "g/mol", "J/K", "J/kg", "N/m", "N/C", "V/m", "W/m^{2}", "L/mol"
                    ]
                    if num.count <= 20 && den.count <= 14 && !(num.count == 4 && Int(num) != nil) && !protectedUnits.contains(unitPair) {
                        out.replaceSubrange(r, with: "\\frac{\(num)}{\(den)}")
                    }
                }
            }
        }
        for (idx, original) in maskedTexts.enumerated() {
            out = out.replacingOccurrences(of: "__INKTEXTMASK\(idx)__", with: original)
        }
        return out
    }

    // MARK: - Recursive Descent LaTeX Scanner

    private final class ScannerState {
        let chars: [Character]
        var pos: Int = 0

        init(_ source: String) {
            self.chars = Array(source)
        }

        var isAtEnd: Bool { pos >= chars.count }

        func peek(_ offset: Int = 0) -> Character? {
            let idx = pos + offset
            return idx < chars.count ? chars[idx] : nil
        }

        func skipWhitespace() {
            while let ch = peek(), ch == " " || ch == "\t" || ch == "\n" || ch == "\r" {
                pos += 1
            }
        }

        func matchLiteral(_ str: String) -> Bool {
            let target = Array(str)
            guard pos + target.count <= chars.count else { return false }
            for i in 0..<target.count {
                if chars[pos + i] != target[i] { return false }
            }
            return true
        }

        func matchStop(_ stop: String) -> Bool {
            guard matchLiteral(stop) else { return false }
            // Command-word stops like `\right` must NOT match prefix of `\rightarrow` or `\rightleftharpoons`!
            if stop.hasPrefix("\\"), let last = stop.last, last.isLetter {
                if let next = peek(stop.count), next.isLetter && next.isASCII {
                    return false
                }
            }
            return true
        }

        func parseSequence(stopAt stops: [String]) -> MathASTNode {
            var nodes: [MathASTNode] = []
            while !isAtEnd {
                if stops.contains(where: { matchStop($0) }) {
                    break
                }
                if let ch = peek(), ch == "}" {
                    if stops.contains("}") {
                        break
                    }
                    // Tolerate unmatched stray closing braces at top level instead of truncating the rest of the formula
                    pos += 1
                    continue
                }
                if let atom = parseAtomWithScripts() {
                    nodes.append(atom)
                } else {
                    pos += 1
                }
            }
            if nodes.count == 1 { return nodes[0] }
            return .row(nodes)
        }

        func parseGroupOrAtom() -> MathASTNode {
            skipWhitespace()
            if peek() == "{" {
                pos += 1
                let inner = parseSequence(stopAt: ["}"])
                if peek() == "}" { pos += 1 }
                return inner
            }
            return parseBaseAtom() ?? .text("", italic: false, bold: false)
        }

        /// True TeX single-token argument parser: `{...}` parses full group, `\cmd` parses command,
        /// otherwise consumes strictly ONE character so `\frac12`, `x_12`, `2^10`, `\sqrt25` follow TeX spec!
        func parseSingleTokenGroupOrAtom() -> MathASTNode {
            skipWhitespace()
            guard let ch = peek() else { return .text("", italic: false, bold: false) }
            if ch == "{" {
                pos += 1
                let inner = parseSequence(stopAt: ["}"])
                if peek() == "}" { pos += 1 }
                return inner
            }
            if ch == "}" || ch == "&" {
                return .text("", italic: false, bold: false)
            }
            if ch == "\\" {
                if matchStop("\\right") {
                    return .text("", italic: false, bold: false)
                }
                return parseCommand() ?? .text("", italic: false, bold: false)
            }
            pos += 1
            if ch == "-" {
                return .op("−")
            }
            return .text(String(ch), italic: ch.isLetter && ch.isASCII, bold: false)
        }

        func parseBracketGroup() -> MathASTNode? {
            skipWhitespace()
            guard peek() == "[" else { return nil }
            pos += 1
            let inner = parseSequence(stopAt: ["]"])
            if peek() == "]" { pos += 1 }
            return inner
        }

        private func mergeScriptNode(_ existing: MathASTNode?, with addition: MathASTNode) -> MathASTNode {
            guard let existing else { return addition }
            if case .row(var parts) = existing {
                parts.append(addition)
                return .row(parts)
            }
            return .row([existing, addition])
        }

        private func parseAtomWithScripts() -> MathASTNode? {
            skipWhitespace()
            guard !isAtEnd else { return nil }
            guard let base = parseBaseAtom() else { return nil }

            // Attach trailing \limits/\nolimits, _, ^, and ' scripts in any order
            var subNode: MathASTNode? = nil
            var supNode: MathASTNode? = nil
            var limitsOverride: Bool? = nil
            while true {
                let savedPos = pos
                skipWhitespace()
                if matchLiteral("\\limits") && !(peek(7)?.isLetter ?? false) {
                    pos += 7
                    limitsOverride = true
                } else if matchLiteral("\\nolimits") && !(peek(9)?.isLetter ?? false) {
                    pos += 9
                    limitsOverride = false
                } else if peek() == "_" {
                    pos += 1
                    subNode = mergeScriptNode(subNode, with: parseSingleTokenGroupOrAtom())
                } else if peek() == "^" {
                    pos += 1
                    supNode = mergeScriptNode(supNode, with: parseSingleTokenGroupOrAtom())
                } else if peek() == "'" {
                    pos += 1
                    var primes = "′"
                    while peek() == "'" {
                        primes += "′"
                        pos += 1
                    }
                    supNode = mergeScriptNode(supNode, with: .text(primes, italic: false, bold: false))
                } else {
                    pos = savedPos
                    break
                }
            }

            if subNode == nil && supNode == nil && limitsOverride == nil {
                return base
            }

            // Upgrade big operators (\sum, \int, \prod, \lim) to native stacked limits, honoring explicit \limits/\nolimits
            if case .bigOp(let sym, _, _, let aboveBelow, _) = base {
                return .bigOp(symbol: sym, sub: subNode, sup: supNode, limitsAboveBelow: limitsOverride ?? aboveBelow, explicitLimits: limitsOverride)
            }
            return .script(base: base, sub: subNode, sup: supNode)
        }

        private func parseBaseAtom() -> MathASTNode? {
            skipWhitespace()
            guard let ch = peek() else { return nil }

            // Never consume structural terminators as atoms
            if ch == "}" || ch == "&" { return nil }
            if ch == "\\" && matchStop("\\right") { return nil }

            // Explicit group {...}
            if ch == "{" {
                pos += 1
                let inner = parseSequence(stopAt: ["}"])
                if peek() == "}" { pos += 1 }
                return inner
            }

            // LaTeX command \...
            if ch == "\\" {
                return parseCommand()
            }

            // Numbers (continuous digits & decimals)
            if ch.isNumber {
                var num = ""
                while let c = peek(), c.isNumber || (c == "." && peek(1)?.isNumber == true) {
                    num.append(c)
                    pos += 1
                }
                return .text(num, italic: false, bold: false)
            }

            // ASCII single letters (italic math variables) or known function words (sin, cos, ln, lg, dx)
            if ch.isLetter && ch.isASCII {
                // Check multi-letter upright functions like sin, cos, ln, lg, log, exp, lim
                let wordStart = pos
                var word = ""
                while let c = peek(), c.isLetter && c.isASCII {
                    word.append(c)
                    pos += 1
                }
                if word == "lim" {
                    return .bigOp(symbol: "lim", sub: nil, sup: nil, limitsAboveBelow: true)
                }
                if NativeMathParser.uprightFunctions.contains(word) {
                    return .text(word, italic: false, bold: false)
                }
                // Otherwise backtrack to single italic math variable (e.g. "mc" -> italic m, italic c; "x^2" -> x^{2})
                pos = wordStart + 1
                return .text(String(ch), italic: true, bold: false)
            }

            // Binary / relational operators with comfortable breathing space
            let spacedOps: Set<Character> = ["=", "+", "-", "±", "∓", "×", "÷", "≈", "≠", "≤", "≥", "→", "⇒", "↔", "⇌", "∝", "<", ">"]
            if spacedOps.contains(ch) {
                pos += 1
                let display = (ch == "-") ? "−" : String(ch)
                return .op(display)
            }

            // Punctuation / brackets / CJK / Greek literals
            pos += 1
            if ch == "," || ch == ";" {
                return .row([.text(String(ch), italic: false, bold: false), .space(4)])
            }
            return .text(String(ch), italic: false, bold: false)
        }

        private func parseCommand() -> MathASTNode? {
            pos += 1 // consume '\'
            guard let first = peek() else { return nil }

            // Punctuation / spacing commands: \, \; \: \! \{ \} \| \\ \%
            if !first.isLetter {
                pos += 1
                switch first {
                case ",": return .space(3)
                case ";", ":": return .space(5)
                case "!": return .space(-1)
                case " ": return .space(4)
                case "{", "}": return .text(String(first), italic: false, bold: false)
                case "|": return .text("‖", italic: false, bold: false)
                case "%": return .text("%", italic: false, bold: false)
                case "\\": return .space(6)
                default: return .text(String(first), italic: false, bold: false)
                }
            }

            var cmd = ""
            while let c = peek(), c.isLetter {
                cmd.append(c)
                pos += 1
            }

            switch cmd {
            case "frac":
                let num = parseSingleTokenGroupOrAtom()
                let den = parseSingleTokenGroupOrAtom()
                return .fraction(numerator: num, denominator: den, style: .normal)
            case "dfrac", "cfrac":
                let num = parseSingleTokenGroupOrAtom()
                let den = parseSingleTokenGroupOrAtom()
                return .fraction(numerator: num, denominator: den, style: .display)
            case "tfrac":
                let num = parseSingleTokenGroupOrAtom()
                let den = parseSingleTokenGroupOrAtom()
                return .fraction(numerator: num, denominator: den, style: .text)

            case "sqrt":
                let index = parseBracketGroup()
                let body = parseSingleTokenGroupOrAtom()
                return .sqrt(index: index, body: body)

            case "sum":
                return .bigOp(symbol: "∑", sub: nil, sup: nil, limitsAboveBelow: true)
            case "prod":
                return .bigOp(symbol: "∏", sub: nil, sup: nil, limitsAboveBelow: true)
            case "lim":
                return .bigOp(symbol: "lim", sub: nil, sup: nil, limitsAboveBelow: true)
            case "int":
                return .bigOp(symbol: "∫", sub: nil, sup: nil, limitsAboveBelow: false)
            case "iint":
                return .bigOp(symbol: "∬", sub: nil, sup: nil, limitsAboveBelow: false)
            case "iiint":
                return .bigOp(symbol: "∭", sub: nil, sup: nil, limitsAboveBelow: false)
            case "oint":
                return .bigOp(symbol: "∮", sub: nil, sup: nil, limitsAboveBelow: false)

            case "vec":
                return .accent(kind: .vec, body: parseGroupOrAtom())
            case "overrightarrow":
                return .accent(kind: .overarrow, body: parseGroupOrAtom())
            case "overline", "bar":
                return .accent(kind: .overline, body: parseGroupOrAtom())
            case "underline":
                return .accent(kind: .underline, body: parseGroupOrAtom())
            case "overbrace":
                return .accent(kind: .overbrace, body: parseGroupOrAtom())
            case "underbrace":
                return .accent(kind: .underbrace, body: parseGroupOrAtom())
            case "hat", "widehat":
                return .accent(kind: .hat, body: parseGroupOrAtom())
            case "tilde", "widetilde":
                return .accent(kind: .tilde, body: parseGroupOrAtom())
            case "dot":
                return .accent(kind: .dot, body: parseGroupOrAtom())
            case "ddot":
                return .accent(kind: .ddot, body: parseGroupOrAtom())

            case "boxed":
                return .boxed(parseGroupOrAtom())

            case "cancel", "bcancel", "xcancel":
                return .cancel(parseGroupOrAtom())

            case "binom", "dbinom", "tbinom":
                let n = parseGroupOrAtom()
                let k = parseGroupOrAtom()
                return .delimited(left: "(", right: ")", body: .matrix(left: "", right: "", rows: [[n], [k]], isLeftAligned: false))

            case "overset", "stackrel":
                let top = parseGroupOrAtom()
                let base = parseGroupOrAtom()
                return .stack(base: base, above: top, below: nil)
            case "underset":
                let bot = parseGroupOrAtom()
                let base = parseGroupOrAtom()
                return .stack(base: base, above: nil, below: bot)
            case "substack":
                let raw = extractRawBraceText()
                let subLines = raw.components(separatedBy: "\\\\").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                let rows = subLines.map { [ScannerState($0).parseSequence(stopAt: [])] }
                return .alignedRows(rows, isCentered: true)
            case "pmod":
                let arg = parseGroupOrAtom()
                return .row([.space(5), .text("(mod ", italic: false, bold: false), arg, .text(")", italic: false, bold: false)])
            case "xrightarrow", "xleftarrow":
                let below = parseBracketGroup()
                let above = parseGroupOrAtom()
                return .stack(base: .op(cmd == "xrightarrow" ? "⟶" : "⟵"), above: above, below: below)

            case "not":
                skipWhitespace()
                if peek() == "=" {
                    pos += 1
                    return .op("≠")
                }
                if let next = parseBaseAtom() {
                    let negated: [String: String] = [
                        "=": "≠", "∈": "∉", "⊂": "⊄", "⊆": "⊈", "≤": "≰", "≥": "≱", "≈": "≉", "≡": "≢", "∼": "≁"
                    ]
                    if case .op(let s) = next, let rep = negated[s] { return .op(rep) }
                    if case .text(let s, _, _) = next, let rep = negated[s] { return .op(rep) }
                    return .row([.text("¬", italic: false, bold: false), next])
                }
                return .text("¬", italic: false, bold: false)

            case "textcolor":
                let colorName = extractRawBraceText().trimmingCharacters(in: .whitespacesAndNewlines)
                let body = parseGroupOrAtom()
                return .colored(colorName, body)

            case "color":
                let colorName = extractRawBraceText().trimmingCharacters(in: .whitespacesAndNewlines)
                if let next = parseAtomWithScripts() {
                    return .colored(colorName, next)
                }
                return .space(0)

            case "ce":
                let rawChem = extractRawBraceText()
                return parseChemistryExpression(rawChem)

            case "text", "textrm":
                let raw = extractRawBraceText()
                    .replacingOccurrences(of: "\\%", with: "%")
                    .replacingOccurrences(of: "\\_", with: "_")
                    .replacingOccurrences(of: "\\&", with: "&")
                    .replacingOccurrences(of: "\\$", with: "$")
                return .text(raw, italic: false, bold: false)

            case "textbf":
                let raw = extractRawBraceText().replacingOccurrences(of: "\\%", with: "%")
                return .text(raw, italic: false, bold: true)

            case "textit", "emph":
                let raw = extractRawBraceText().replacingOccurrences(of: "\\%", with: "%")
                return .text(raw, italic: true, bold: false)

            case "mathcal", "mathscr", "mathfrak":
                return .styled(italic: true, bold: false, body: parseGroupOrAtom())

            case "mathrm", "operatorname", "rm":
                let saved = pos
                let raw = extractRawBraceText()
                if raw.contains("\\") || raw.contains("^") || raw.contains("_") {
                    pos = saved
                    return .styled(italic: false, bold: nil, body: parseGroupOrAtom())
                }
                return .text(raw, italic: false, bold: false)

            case "mathbf", "boldsymbol", "bf":
                let saved = pos
                let raw = extractRawBraceText()
                if raw.contains("\\") || raw.contains("^") || raw.contains("_") {
                    pos = saved
                    return .styled(italic: false, bold: true, body: parseGroupOrAtom())
                }
                return .text(raw, italic: false, bold: true)

            case "mathbb":
                let raw = extractRawBraceText()
                let mapped = raw.map { NativeMathParser.blackboardMap[$0] ?? String($0) }.joined()
                return .text(mapped, italic: false, bold: false)

            case "quad":
                return .space(12)
            case "qquad":
                return .space(20)
            case "limits", "nolimits", "displaystyle", "textstyle", "scriptstyle", "scriptscriptstyle":
                return .space(0)

            case "big", "bigl", "bigr", "bigm":
                let delim = readDelimiterToken()
                if delim == "|" || delim == "∣" { return .tallBar }
                if delim.isEmpty || delim == "." { return .space(0) }
                return .scaledDelimiter(delim, scale: 1.18)

            case "Big", "Bigl", "Bigr", "Bigm", "middle":
                let delim = readDelimiterToken()
                if delim == "|" || delim == "∣" { return .tallBar }
                if delim.isEmpty || delim == "." { return .space(0) }
                return .scaledDelimiter(delim, scale: 1.42)

            case "bigg", "biggl", "biggr":
                let delim = readDelimiterToken()
                if delim == "|" || delim == "∣" { return .tallBar }
                if delim.isEmpty || delim == "." { return .space(0) }
                return .scaledDelimiter(delim, scale: 1.68)

            case "Bigg", "Biggl", "Biggr":
                let delim = readDelimiterToken()
                if delim == "|" || delim == "∣" { return .tallBar }
                if delim.isEmpty || delim == "." { return .space(0) }
                return .scaledDelimiter(delim, scale: 1.95)

            case "left":
                let leftDelim = readDelimiterToken()
                let body = parseSequence(stopAt: ["\\right"])
                var rightDelim = ""
                if matchStop("\\right") {
                    pos += 6
                    rightDelim = readDelimiterToken()
                }
                return .delimited(left: leftDelim == "." ? "" : leftDelim, right: rightDelim == "." ? "" : rightDelim, body: body)

            case "begin":
                let envName = extractRawBraceText()
                return parseEnvironment(envName)

            default:
                if let sym = NativeMathParser.greekAndSymbols[cmd] {
                    let isOp = ["±", "∓", "×", "÷", "·", "≤", "≥", "≠", "≈", "≡", "∼", "≃", "≅", "∝", "→", "←", "↔", "⇒", "⇐", "⇔", "⇌", "∈", "∉", "⊂", "⊃", "⊆", "⊇", "∪", "∩"].contains(sym)
                    return isOp ? .op(sym) : .text(sym, italic: false, bold: false)
                }
                if NativeMathParser.uprightFunctions.contains(cmd) {
                    return .text(cmd, italic: false, bold: false)
                }
                return .text(cmd, italic: false, bold: false)
            }
        }

        private func readDelimiterToken() -> String {
            skipWhitespace()
            guard let ch = peek() else { return "" }
            if ch == "\\" {
                pos += 1
                if let next = peek(), !next.isLetter {
                    pos += 1
                    return next == "|" ? "‖" : String(next)
                }
                var name = ""
                while let c = peek(), c.isLetter {
                    name.append(c)
                    pos += 1
                }
                return NativeMathParser.greekAndSymbols[name] ?? name
            }
            pos += 1
            return String(ch)
        }

        private func extractRawBraceText() -> String {
            skipWhitespace()
            guard peek() == "{" else { return "" }
            pos += 1
            var depth = 1
            var buf = ""
            while !isAtEnd && depth > 0 {
                let c = chars[pos]
                pos += 1
                if c == "{" {
                    depth += 1
                    buf.append(c)
                } else if c == "}" {
                    depth -= 1
                    if depth > 0 { buf.append(c) }
                } else {
                    buf.append(c)
                }
            }
            return buf
        }

        private func parseChemistryExpression(_ raw: String) -> MathASTNode {
            var transformed = raw
                .replacingOccurrences(of: "<=>", with: " \\rightleftharpoons ")
                .replacingOccurrences(of: "<->", with: " \\leftrightarrow ")
                .replacingOccurrences(of: "->", with: " \\rightarrow ")
                .replacingOccurrences(of: "<-", with: " \\leftarrow ")
            // Format ion charges like Fe^3+ / SO4^2- / H+ cleanly without wide binary operator gaps
            if let chargeRx = try? NSRegularExpression(pattern: #"\^(\d*[+-])"#) {
                let ns = transformed as NSString
                transformed = chargeRx.stringByReplacingMatches(
                    in: transformed,
                    range: NSRange(location: 0, length: ns.length),
                    withTemplate: "^{\\text{$1}}"
                )
            }
            if let bareChargeRx = try? NSRegularExpression(pattern: #"([A-Za-z\)])([+-])(?=\s|$|,|\))"#) {
                let ns = transformed as NSString
                transformed = bareChargeRx.stringByReplacingMatches(
                    in: transformed,
                    range: NSRange(location: 0, length: ns.length),
                    withTemplate: "$1^{\\text{$2}}"
                )
            }
            // Turn stoichiometric trailing digits after elements/closing parens into subscripts (e.g. H2O -> H_{2}O)
            if let rx = try? NSRegularExpression(pattern: #"([A-Za-z\)])(\d+)"#) {
                let ns = transformed as NSString
                transformed = rx.stringByReplacingMatches(
                    in: transformed,
                    range: NSRange(location: 0, length: ns.length),
                    withTemplate: "$1_{$2}"
                )
            }
            let sub = ScannerState(transformed)
            return .styled(italic: false, bold: nil, body: sub.parseSequence(stopAt: []))
        }

        private func parseEnvironment(_ env: String) -> MathASTNode {
            let endTag = "\\end{\(env)}"
            // Consume column specification for array/tabular environments, e.g. \begin{array}{cc}
            if env == "array" || env == "tabular" {
                skipWhitespace()
                if peek() == "{" {
                    _ = extractRawBraceText()
                }
            }
            var rows: [[MathASTNode]] = []
            var currentRow: [MathASTNode] = []

            while !isAtEnd && !matchLiteral(endTag) {
                let cell = parseSequence(stopAt: ["&", "\\\\", endTag])
                currentRow.append(cell)
                if matchLiteral("&") {
                    pos += 1
                } else if matchLiteral("\\\\") {
                    pos += 2
                    // Consume optional `\\*` and spacing like \\[4pt]
                    if peek() == "*" { pos += 1 }
                    skipWhitespace()
                    if peek() == "[" {
                        _ = parseBracketGroup()
                    }
                    rows.append(currentRow)
                    currentRow = []
                } else {
                    break
                }
            }
            // Drop trailing empty row caused by a trailing `\\` right before `\end{...}`
            let hasVisibleContent = currentRow.contains { node in
                if case .row(let items) = node { return !items.isEmpty }
                if case .space(0) = node { return false }
                return true
            }
            if hasVisibleContent {
                rows.append(currentRow)
            }
            if matchLiteral(endTag) {
                pos += endTag.count
            }

            switch env {
            case "pmatrix", "smallmatrix": return .matrix(left: "(", right: ")", rows: rows, isLeftAligned: false)
            case "bmatrix": return .matrix(left: "[", right: "]", rows: rows, isLeftAligned: false)
            case "Bmatrix": return .matrix(left: "{", right: "}", rows: rows, isLeftAligned: false)
            case "vmatrix": return .matrix(left: "|", right: "|", rows: rows, isLeftAligned: false)
            case "Vmatrix": return .matrix(left: "‖", right: "‖", rows: rows, isLeftAligned: false)
            case "cases", "dcases": return .matrix(left: "{", right: "", rows: rows, isLeftAligned: true)
            case "rcases": return .matrix(left: "", right: "}", rows: rows, isLeftAligned: true)
            case "gather", "gathered":
                return .alignedRows(rows, isCentered: true)
            case "aligned", "align", "align*", "split":
                return .alignedRows(rows, isCentered: false)
            default: return .matrix(left: "", right: "", rows: rows, isLeftAligned: false)
            }
        }
    }
}

// MARK: - SwiftUI Vector Formula View

struct NativeMathFormulaView: View {
    let formula: String
    var fontSize: CGFloat = 18
    var textColor: Color = .primary
    var alignment: HorizontalAlignment = .leading
    var isInline: Bool = false

    var body: some View {
        let lines = NativeMathParser.parseLines(formula)
        if lines.isEmpty {
            Text(formula)
                .font(.system(size: fontSize, weight: .medium, design: .serif))
                .foregroundStyle(textColor)
        } else {
            VStack(alignment: alignment, spacing: isInline ? max(3, fontSize * 0.20) : max(6, fontSize * 0.34)) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, node in
                    MathNodeRenderer(node: node, fontSize: fontSize, textColor: textColor, isInline: isInline)
                }
            }
        }
    }
}

private struct MathNodeRenderer: View {
    let node: MathASTNode
    let fontSize: CGFloat
    let textColor: Color
    var isInline: Bool = false
    var overrideItalic: Bool? = nil
    var overrideBold: Bool? = nil

    var body: some View {
        render(node, size: fontSize, color: textColor, italicOverride: overrideItalic, boldOverride: overrideBold)
    }

    private func isTallScriptBase(_ base: MathASTNode) -> Bool {
        switch base {
        case .delimited, .tallBar, .matrix, .fraction:
            return true
        case .text(let s, _, _):
            return s == "|" || s == "‖" || s == "]" || s == ")"
        default:
            return false
        }
    }

    private func resolveLatexColor(_ raw: String, fallback: Color) -> Color {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch lower {
        case "red": return .red
        case "blue": return .blue
        case "green", "teal": return .green
        case "orange": return .orange
        case "purple", "violet": return .purple
        case "indigo": return .indigo
        case "pink", "magenta": return .pink
        case "gray", "grey": return .secondary
        case "black": return .primary
        default:
            if lower.hasPrefix("#") && (lower.count == 7 || lower.count == 4) {
                return Color(hex: lower)
            }
            return fallback
        }
    }

    private func render(
        _ node: MathASTNode,
        size: CGFloat,
        color: Color,
        italicOverride: Bool?,
        boldOverride: Bool?
    ) -> AnyView {
        switch node {
        case .row(let children):
            return AnyView(
                HStack(alignment: .center, spacing: 0.5) {
                    ForEach(Array(children.enumerated()), id: \.offset) { _, child in
                        render(child, size: size, color: color, italicOverride: italicOverride, boldOverride: boldOverride)
                    }
                }
            )

        case .text(let str, let italic, let bold):
            let finalItalic = italicOverride ?? italic
            let finalBold = boldOverride ?? bold
            let base = Text(str)
                .font(.system(size: size, weight: finalBold ? .bold : .medium, design: .serif))
                .foregroundStyle(color)
            return AnyView((finalItalic ? base.italic() : base).fixedSize())

        case .op(let sym):
            return AnyView(
                Text(sym)
                    .font(.system(size: size, weight: (boldOverride == true) ? .bold : .medium, design: .serif))
                    .foregroundStyle(color)
                    .padding(.horizontal, isInline ? max(1.5, size * 0.10) : max(2.2, size * 0.16))
                    .fixedSize()
            )

        case .space(let width):
            return AnyView(Color.clear.frame(width: max(0, width * (size / 18.0)), height: 1))

        case .fraction(let numerator, let denominator, let style):
            let scaleRatio: CGFloat = {
                switch style {
                case .display: return 0.90
                case .text: return 0.68
                case .normal: return isInline ? 0.76 : 0.82
                }
            }()
            let childSize = max(9.0, size * scaleRatio)
            let ruleThickness = max(1.0, size * 0.062)
            return AnyView(
                VStack(spacing: isInline ? max(1.4, size * 0.08) : max(2.0, size * 0.11)) {
                    render(numerator, size: childSize, color: color, italicOverride: italicOverride, boldOverride: boldOverride)
                        .padding(.horizontal, isInline ? max(2.5, size * 0.14) : max(3.5, size * 0.20))
                    Rectangle()
                        .fill(color.opacity(0.92))
                        .frame(height: ruleThickness)
                    render(denominator, size: childSize, color: color, italicOverride: italicOverride, boldOverride: boldOverride)
                        .padding(.horizontal, isInline ? max(2.5, size * 0.14) : max(3.5, size * 0.20))
                }
                .fixedSize(horizontal: true, vertical: true)
                .padding(.horizontal, isInline ? 1.5 : 2)
            )

        case .sqrt(let index, let body):
            let bodySize = max(11, size * 0.94)
            let idxSize = max(9, size * 0.54)
            let hookW = max(9.5, size * 0.52)
            let strokeW = max(1.15, size * 0.064)
            return AnyView(
                HStack(alignment: .bottom, spacing: 0) {
                    if let index {
                        render(index, size: idxSize, color: color, italicOverride: italicOverride, boldOverride: boldOverride)
                            .padding(.bottom, max(6, size * 0.44))
                            .padding(.trailing, -max(2.5, size * 0.16))
                    }
                    VStack(spacing: 0) {
                        Rectangle()
                            .fill(color)
                            .frame(height: max(1.05, size * 0.058))
                        render(body, size: bodySize, color: color, italicOverride: italicOverride, boldOverride: boldOverride)
                            .padding(.horizontal, max(3, size * 0.16))
                            .padding(.top, max(2, size * 0.10))
                            .padding(.bottom, 1)
                    }
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(.leading, hookW)
                    .overlay(alignment: .leading) {
                        RadicalHookShape(strokeWidth: strokeW)
                            .stroke(color, style: StrokeStyle(lineWidth: strokeW, lineCap: .round, lineJoin: .round))
                            .frame(width: hookW)
                    }
                }
                .padding(.horizontal, 1.5)
            )

        case .script(let base, let sub, let sup):
            let scriptSize = max(9.0, size * (isInline ? 0.62 : 0.64))
            let tallBase = isTallScriptBase(base)
            // Use real layout padding instead of overflowing `.offset(y:)` so superscripts/subscripts NEVER pierce radical roofs or fraction bars!
            return AnyView(
                HStack(alignment: .center, spacing: tallBase ? 1.5 : 0.5) {
                    render(base, size: size, color: color, italicOverride: italicOverride, boldOverride: boldOverride)
                    if let sub, let sup {
                        VStack(alignment: .leading, spacing: tallBase ? max(6, size * 0.44) : max(1, size * 0.06)) {
                            render(sup, size: scriptSize, color: color, italicOverride: italicOverride, boldOverride: boldOverride)
                            render(sub, size: scriptSize, color: color, italicOverride: italicOverride, boldOverride: boldOverride)
                        }
                    } else if let sup {
                        render(sup, size: scriptSize, color: color, italicOverride: italicOverride, boldOverride: boldOverride)
                            .padding(.bottom, tallBase ? size * 0.72 : size * 0.44)
                    } else if let sub {
                        render(sub, size: scriptSize, color: color, italicOverride: italicOverride, boldOverride: boldOverride)
                            .padding(.top, tallBase ? size * 0.66 : size * 0.36)
                    }
                }
                .fixedSize()
            )

        case .bigOp(let symbol, let sub, let sup, let aboveBelow, let explicitLimits):
            let opFontSize = symbol == "lim" ? size : size * (isInline ? 1.22 : 1.42)
            let limitSize = max(9.0, size * (isInline ? 0.56 : 0.60))
            let useStacked = (explicitLimits == true) || (aboveBelow && !isInline)
            if useStacked {
                return AnyView(
                    VStack(spacing: 0.5) {
                        if let sup {
                            render(sup, size: limitSize, color: color, italicOverride: italicOverride, boldOverride: boldOverride)
                        }
                        Text(symbol)
                            .font(.system(size: opFontSize, weight: .regular, design: .serif))
                            .foregroundStyle(color)
                            .fixedSize()
                        if let sub {
                            render(sub, size: limitSize, color: color, italicOverride: italicOverride, boldOverride: boldOverride)
                        }
                    }
                    .padding(.horizontal, max(2.5, size * 0.16))
                )
            } else {
                return AnyView(
                    HStack(alignment: .center, spacing: 1) {
                        Text(symbol)
                            .font(.system(size: symbol == "lim" ? size : opFontSize * 1.08, weight: .light, design: .serif))
                            .foregroundStyle(color)
                            .fixedSize()
                        if sub != nil || sup != nil {
                            VStack(alignment: .leading, spacing: isInline ? max(2, size * 0.16) : max(4, size * 0.32)) {
                                if let sup {
                                    render(sup, size: limitSize, color: color, italicOverride: italicOverride, boldOverride: boldOverride)
                                } else {
                                    Color.clear.frame(width: 1, height: limitSize * 0.65)
                                }
                                if let sub {
                                    render(sub, size: limitSize, color: color, italicOverride: italicOverride, boldOverride: boldOverride)
                                } else {
                                    Color.clear.frame(width: 1, height: limitSize * 0.65)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, isInline ? max(1.2, size * 0.08) : max(2, size * 0.12))
                )
            }

        case .accent(let kind, let body):
            if kind == .underline || kind == .underbrace {
                return AnyView(
                    VStack(spacing: 1) {
                        render(body, size: size, color: color, italicOverride: italicOverride, boldOverride: boldOverride)
                        if kind == .underline {
                            Rectangle()
                                .fill(color)
                                .frame(height: max(1.0, size * 0.055))
                        } else {
                            Text("⏟")
                                .font(.system(size: max(10, size * 0.72), weight: .regular))
                                .foregroundStyle(color.opacity(0.85))
                        }
                    }
                    .fixedSize()
                )
            }
            return AnyView(
                VStack(spacing: 0.5) {
                    switch kind {
                    case .vec:
                        Text("→")
                            .font(.system(size: max(9, size * 0.56), weight: .medium))
                            .foregroundStyle(color)
                            .offset(y: size * 0.12)
                    case .overarrow:
                        HStack(spacing: 0) {
                            Rectangle()
                                .fill(color)
                                .frame(height: max(1.0, size * 0.055))
                            Text("▸")
                                .font(.system(size: max(8, size * 0.44), weight: .bold))
                                .foregroundStyle(color)
                                .offset(x: -1.5)
                        }
                        .offset(y: size * 0.06)
                    case .overline:
                        Rectangle()
                            .fill(color)
                            .frame(height: max(1.0, size * 0.055))
                    case .overbrace:
                        Text("⏞")
                            .font(.system(size: max(10, size * 0.72), weight: .regular))
                            .foregroundStyle(color.opacity(0.85))
                    case .underline, .underbrace:
                        EmptyView()
                    case .hat:
                        Text("ˆ")
                            .font(.system(size: max(10, size * 0.7), weight: .semibold, design: .serif))
                            .foregroundStyle(color)
                            .offset(y: size * 0.24)
                    case .tilde:
                        Text("˜")
                            .font(.system(size: max(10, size * 0.7), weight: .semibold, design: .serif))
                            .foregroundStyle(color)
                            .offset(y: size * 0.24)
                    case .dot:
                        Circle()
                            .fill(color)
                            .frame(width: max(2.5, size * 0.14), height: max(2.5, size * 0.14))
                    case .ddot:
                        HStack(spacing: max(2.0, size * 0.12)) {
                            Circle().fill(color).frame(width: max(2.2, size * 0.12), height: max(2.2, size * 0.12))
                            Circle().fill(color).frame(width: max(2.2, size * 0.12), height: max(2.2, size * 0.12))
                        }
                    }
                    render(body, size: size, color: color, italicOverride: italicOverride, boldOverride: boldOverride)
                }
                .fixedSize()
            )

        case .boxed(let body):
            return AnyView(
                render(body, size: size, color: color, italicOverride: italicOverride, boldOverride: boldOverride)
                    .padding(.horizontal, max(6, size * 0.34))
                    .padding(.vertical, max(3, size * 0.18))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(color.opacity(0.85), lineWidth: max(1.1, size * 0.065))
                    )
                    .padding(.horizontal, 2)
            )

        case .cancel(let body):
            return AnyView(
                render(body, size: size, color: color, italicOverride: italicOverride, boldOverride: boldOverride)
                    .overlay {
                        GeometryReader { g in
                            Path { p in
                                p.move(to: CGPoint(x: 0, y: g.size.height))
                                p.addLine(to: CGPoint(x: g.size.width, y: 0))
                            }
                            .stroke(color.opacity(0.85), lineWidth: max(1.1, size * 0.065))
                        }
                        .allowsHitTesting(false)
                    }
            )

        case .stack(let base, let above, let below):
            let subSize = max(9.0, size * 0.62)
            return AnyView(
                VStack(spacing: 0.5) {
                    if let above {
                        render(above, size: subSize, color: color, italicOverride: italicOverride, boldOverride: boldOverride)
                    }
                    render(base, size: size, color: color, italicOverride: italicOverride, boldOverride: boldOverride)
                    if let below {
                        render(below, size: subSize, color: color, italicOverride: italicOverride, boldOverride: boldOverride)
                    }
                }
                .fixedSize()
                .padding(.horizontal, 1.5)
            )

        case .colored(let colorName, let body):
            return render(body, size: size, color: resolveLatexColor(colorName, fallback: color), italicOverride: italicOverride, boldOverride: boldOverride)

        case .styled(let newItalic, let newBold, let body):
            return render(body, size: size, color: color, italicOverride: newItalic ?? italicOverride, boldOverride: newBold ?? boldOverride)

        case .delimited(let left, let right, let body):
            let leftW = left.isEmpty ? 0 : StretchyDelimiterView.preferredWidth(for: left, fontSize: size)
            let rightW = right.isEmpty ? 0 : StretchyDelimiterView.preferredWidth(for: right, fontSize: size)
            return AnyView(
                render(body, size: size, color: color, italicOverride: italicOverride, boldOverride: boldOverride)
                    .padding(.leading, left.isEmpty ? 0 : leftW + 2)
                    .padding(.trailing, right.isEmpty ? 0 : rightW + 2)
                    .overlay(alignment: .leading) {
                        if !left.isEmpty {
                            StretchyDelimiterView(symbol: left, color: color, fontSize: size)
                                .frame(width: leftW)
                        }
                    }
                    .overlay(alignment: .trailing) {
                        if !right.isEmpty {
                            StretchyDelimiterView(symbol: right, color: color, fontSize: size)
                                .frame(width: rightW)
                        }
                    }
            )

        case .alignedRows(let rows, let isCentered):
            let colCount = rows.map(\.count).max() ?? 0
            return AnyView(
                Grid(alignment: isCentered ? .center : .leading, horizontalSpacing: 2, verticalSpacing: max(6, size * 0.36)) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        GridRow {
                            ForEach(0..<colCount, id: \.self) { cIdx in
                                let colAlign: HorizontalAlignment = isCentered ? .center : (colCount <= 1 ? .leading : (cIdx.isMultiple(of: 2) ? .trailing : .leading))
                                if cIdx < row.count {
                                    render(row[cIdx], size: size, color: color, italicOverride: italicOverride, boldOverride: boldOverride)
                                        .gridColumnAlignment(colAlign)
                                } else {
                                    Color.clear.frame(width: 2, height: 2)
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            )

        case .scaledDelimiter(let sym, let scale):
            return AnyView(
                Text(sym)
                    .font(.system(size: size * scale, weight: .light, design: .serif))
                    .foregroundStyle(color)
                    .padding(.horizontal, 1)
                    .fixedSize()
            )

        case .tallBar:
            return AnyView(
                Rectangle()
                    .fill(color.opacity(0.92))
                    .frame(width: max(1.2, size * 0.068), height: size * 1.55)
                    .padding(.horizontal, 2)
            )

        case .matrix(let left, let right, let rows, let isLeftAligned):
            let cellSize = max(11, size * 0.88)
            let colCount = rows.map(\.count).max() ?? 0
            let leftW = left.isEmpty ? 0 : StretchyDelimiterView.preferredWidth(for: left, fontSize: size)
            let rightW = right.isEmpty ? 0 : StretchyDelimiterView.preferredWidth(for: right, fontSize: size)
            return AnyView(
                Grid(alignment: isLeftAligned ? .leading : .center, horizontalSpacing: max(10, size * 0.65), verticalSpacing: max(5, size * 0.34)) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        GridRow {
                            ForEach(0..<colCount, id: \.self) { cIdx in
                                if cIdx < row.count {
                                    render(row[cIdx], size: cellSize, color: color, italicOverride: italicOverride, boldOverride: boldOverride)
                                } else {
                                    Color.clear.frame(width: 4, height: 4)
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 3)
                .padding(.leading, left.isEmpty ? 0 : leftW + 4)
                .padding(.trailing, right.isEmpty ? 0 : rightW + 4)
                .overlay(alignment: .leading) {
                    if !left.isEmpty {
                        StretchyDelimiterView(symbol: left, color: color, fontSize: size)
                            .frame(width: leftW)
                    }
                }
                .overlay(alignment: .trailing) {
                    if !right.isEmpty {
                        StretchyDelimiterView(symbol: right, color: color, fontSize: size)
                            .frame(width: rightW)
                    }
                }
            )
        }
    }
}

/// Vector radical checkmark + rising stem connecting smoothly to the horizontal overbar.
private struct RadicalHookShape: Shape {
    let strokeWidth: CGFloat

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let w = rect.width
        let h = rect.height
        let topY = strokeWidth * 0.5
        p.move(to: CGPoint(x: w * 0.05, y: h * 0.58))
        p.addLine(to: CGPoint(x: w * 0.28, y: h * 0.50))
        p.addLine(to: CGPoint(x: w * 0.56, y: h * 0.94))
        p.addLine(to: CGPoint(x: w, y: topY))
        return p
    }
}

/// Stretchy tall mathematical delimiter (`(`, `)`, `[`, `]`, `{`, `}`, `|`, `‖`) that scales gracefully with tall matrices & fractions.
private struct StretchyDelimiterView: View {
    let symbol: String
    let color: Color
    let fontSize: CGFloat

    static func preferredWidth(for symbol: String, fontSize: CGFloat) -> CGFloat {
        switch symbol {
        case "|": return max(4, fontSize * 0.22)
        case "‖": return max(7, fontSize * 0.38)
        case "[", "]": return max(6, fontSize * 0.34)
        case "(", ")": return max(7, fontSize * 0.38)
        case "{", "}": return max(9.5, fontSize * 0.48)
        default: return max(8, fontSize * 0.45)
        }
    }

    var body: some View {
        switch symbol {
        case "|":
            Rectangle()
                .fill(color.opacity(0.9))
                .frame(width: max(1.1, fontSize * 0.065))
                .padding(.vertical, 1)
        case "‖":
            HStack(spacing: 2) {
                Rectangle().fill(color.opacity(0.9)).frame(width: max(1.0, fontSize * 0.06))
                Rectangle().fill(color.opacity(0.9)).frame(width: max(1.0, fontSize * 0.06))
            }
            .padding(.vertical, 1)
        case "[", "]":
            BracketPathShape(isLeft: symbol == "[")
                .stroke(color.opacity(0.9), style: StrokeStyle(lineWidth: max(1.2, fontSize * 0.07), lineCap: .square, lineJoin: .miter))
                .frame(width: max(6, fontSize * 0.34))
                .padding(.vertical, 1)
        case "(", ")":
            ParenPathShape(isLeft: symbol == "(")
                .stroke(color.opacity(0.9), style: StrokeStyle(lineWidth: max(1.2, fontSize * 0.07), lineCap: .round))
                .frame(width: max(7, fontSize * 0.36))
                .padding(.vertical, 1)
        case "{", "}":
            BracePathShape(isLeft: symbol == "{")
                .stroke(color.opacity(0.9), style: StrokeStyle(lineWidth: max(1.2, fontSize * 0.07), lineCap: .round, lineJoin: .round))
                .frame(width: max(9, fontSize * 0.46))
                .padding(.vertical, 1)
        case "⟨", "⟩":
            AngleDelimiterShape(isLeft: symbol == "⟨")
                .stroke(color.opacity(0.9), style: StrokeStyle(lineWidth: max(1.2, fontSize * 0.07), lineCap: .round, lineJoin: .round))
                .frame(width: max(7, fontSize * 0.38))
                .padding(.vertical, 1)
        case "⌈", "⌉", "⌊", "⌋":
            FloorCeilShape(symbol: symbol)
                .stroke(color.opacity(0.9), style: StrokeStyle(lineWidth: max(1.2, fontSize * 0.07), lineCap: .square, lineJoin: .miter))
                .frame(width: max(6, fontSize * 0.34))
                .padding(.vertical, 1)
        default:
            Text(symbol)
                .font(.system(size: fontSize * 1.1, weight: .light, design: .serif))
                .foregroundStyle(color)
        }
    }
}

private struct AngleDelimiterShape: Shape {
    let isLeft: Bool
    func path(in rect: CGRect) -> Path {
        var p = Path()
        if isLeft {
            p.move(to: CGPoint(x: rect.maxX - 1, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.minX + 1, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.maxX - 1, y: rect.maxY))
        } else {
            p.move(to: CGPoint(x: rect.minX + 1, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX - 1, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.minX + 1, y: rect.maxY))
        }
        return p
    }
}

private struct FloorCeilShape: Shape {
    let symbol: String
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let isLeft = (symbol == "⌈" || symbol == "⌊")
        let isCeil = (symbol == "⌈" || symbol == "⌉")
        let stemX = isLeft ? (rect.minX + 1) : (rect.maxX - 1)
        let tipX = isLeft ? rect.maxX : rect.minX
        let capY = isCeil ? rect.minY : rect.maxY
        let endY = isCeil ? rect.maxY : rect.minY
        p.move(to: CGPoint(x: tipX, y: capY))
        p.addLine(to: CGPoint(x: stemX, y: capY))
        p.addLine(to: CGPoint(x: stemX, y: endY))
        return p
    }
}

private struct BracketPathShape: Shape {
    let isLeft: Bool
    func path(in rect: CGRect) -> Path {
        var p = Path()
        if isLeft {
            p.move(to: CGPoint(x: rect.maxX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.minX + 1, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.minX + 1, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        } else {
            p.move(to: CGPoint(x: rect.minX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX - 1, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX - 1, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        }
        return p
    }
}

private struct ParenPathShape: Shape {
    let isLeft: Bool
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let inset = max(0.8, rect.width * 0.14)
        if isLeft {
            p.move(to: CGPoint(x: rect.maxX - inset, y: rect.minY))
            p.addQuadCurve(to: CGPoint(x: rect.maxX - inset, y: rect.maxY), control: CGPoint(x: rect.minX + inset * 0.4, y: rect.midY))
        } else {
            p.move(to: CGPoint(x: rect.minX + inset, y: rect.minY))
            p.addQuadCurve(to: CGPoint(x: rect.minX + inset, y: rect.maxY), control: CGPoint(x: rect.maxX - inset * 0.4, y: rect.midY))
        }
        return p
    }
}

private struct BracePathShape: Shape {
    let isLeft: Bool
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let w = rect.width
        let h = rect.height
        let midY = rect.midY
        if isLeft {
            p.move(to: CGPoint(x: w * 0.92, y: rect.minY + 1))
            p.addCurve(to: CGPoint(x: w * 0.52, y: h * 0.28), control1: CGPoint(x: w * 0.52, y: rect.minY + 1), control2: CGPoint(x: w * 0.52, y: h * 0.14))
            p.addLine(to: CGPoint(x: w * 0.52, y: midY - min(8, h * 0.16)))
            p.addQuadCurve(to: CGPoint(x: w * 0.08, y: midY), control: CGPoint(x: w * 0.52, y: midY))
            p.addQuadCurve(to: CGPoint(x: w * 0.52, y: midY + min(8, h * 0.16)), control: CGPoint(x: w * 0.52, y: midY))
            p.addLine(to: CGPoint(x: w * 0.52, y: h * 0.72))
            p.addCurve(to: CGPoint(x: w * 0.92, y: rect.maxY - 1), control1: CGPoint(x: w * 0.52, y: h * 0.86), control2: CGPoint(x: w * 0.52, y: rect.maxY - 1))
        } else {
            p.move(to: CGPoint(x: w * 0.08, y: rect.minY + 1))
            p.addCurve(to: CGPoint(x: w * 0.48, y: h * 0.28), control1: CGPoint(x: w * 0.48, y: rect.minY + 1), control2: CGPoint(x: w * 0.48, y: h * 0.14))
            p.addLine(to: CGPoint(x: w * 0.48, y: midY - min(8, h * 0.16)))
            p.addQuadCurve(to: CGPoint(x: w * 0.92, y: midY), control: CGPoint(x: w * 0.48, y: midY))
            p.addQuadCurve(to: CGPoint(x: w * 0.48, y: midY + min(8, h * 0.16)), control: CGPoint(x: w * 0.48, y: midY))
            p.addLine(to: CGPoint(x: w * 0.48, y: h * 0.72))
            p.addCurve(to: CGPoint(x: w * 0.08, y: rect.maxY - 1), control1: CGPoint(x: w * 0.48, y: h * 0.86), control2: CGPoint(x: w * 0.48, y: rect.maxY - 1))
        }
        return p
    }
}

// MARK: - Inline Vector Math + Zero-Artifact CJK Markdown Rich Text Engine
// Renders flowing prose with embedded vector fractions (\frac), radicals (\sqrt), integrals (\int_a^b),
// and CJK-safe **bold** / `code` spans (fixing CommonMark's `为**[1,2]**` flanking-punctuation bug).

struct InlineMathRichTextView: View {
    let text: String
    var fontSize: CGFloat = 14.5
    var baseWeight: Font.Weight = .regular
    var fontDesign: Font.Design = .default
    var textColor: Color = .primary
    var mathColor: Color? = nil

    private enum InlinePiece: Identifiable {
        case word(id: Int, text: String, bold: Bool, italic: Bool, strike: Bool, code: Bool)
        case math(id: Int, latex: String)
        case lineBreak(id: Int)

        var id: Int {
            switch self {
            case .word(let id, _, _, _, _, _): return id
            case .math(let id, _): return id
            case .lineBreak(let id): return id
            }
        }
    }

    private var resolvedMathColor: Color {
        mathColor ?? textColor
    }

    var body: some View {
        let normalized = Self.sanitizeSource(text)
        let tokens = Self.scanInlineTokens(normalized)
        let hasAnyMath = tokens.contains { if case .math = $0 { return true } else { return false } }

        if !hasAnyMath {
            Self.buildPureStyledText(
                tokens,
                fallbackSource: normalized,
                fontSize: fontSize,
                baseWeight: baseWeight,
                fontDesign: fontDesign,
                textColor: textColor
            )
            .fixedSize(horizontal: false, vertical: true)
        } else {
            let pieces = Self.tokenizeForFlow(tokens)
            InlineMathFlowLayout(
                horizontalSpacing: 0,
                verticalSpacing: max(4, fontSize * 0.28),
                blankLineHeight: max(8, fontSize * 0.55)
            ) {
                ForEach(pieces) { piece in
                    switch piece {
                    case .word(_, let str, let isBold, let isItalic, let isStrike, let isCode):
                        if isCode {
                            Text(str)
                                .font(.system(size: max(11, fontSize * 0.88), weight: .semibold, design: .monospaced))
                                .foregroundStyle(textColor)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(textColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        } else {
                            let baseTxt = Text(str)
                                .font(.system(size: fontSize, weight: isBold ? .bold : baseWeight, design: fontDesign))
                                .foregroundStyle(textColor)
                            let styledTxt = (isItalic ? baseTxt.italic() : baseTxt)
                            (isStrike ? styledTxt.strikethrough() : styledTxt)
                                .fixedSize()
                        }

                    case .math(_, let latex):
                        NativeMathFormulaView(
                            formula: latex,
                            fontSize: fontSize * 1.02,
                            textColor: resolvedMathColor,
                            isInline: true
                        )
                        .padding(.horizontal, 3)
                        .padding(.vertical, 1)
                        .layoutValue(key: InlineFlowShrinkableKey.self, value: true)

                    case .lineBreak:
                        Color.clear
                            .frame(width: 0.1, height: 0.1)
                            .layoutValue(key: InlineFlowLineBreakKey.self, value: true)
                    }
                }
            }
        }
    }

    // MARK: - Unified Single-Pass Inline Markdown + Math Scanner

    private enum InlineToken {
        case text(String, bold: Bool, italic: Bool, strike: Bool, code: Bool)
        case math(String)
        case lineBreak
    }

    /// Cleans redundant bold wrappers directly hugging math delimiters (e.g. `**$[1,2]$**` -> `$[1,2]$`)
    /// and repairs accidental `****...****` double-bold sequences.
    static func sanitizeSource(_ input: String) -> String {
        var s = input.replacingOccurrences(of: "\r\n", with: "\n")
        if s.contains("**$") {
            if let rx = try? NSRegularExpression(pattern: #"\*\*\s*(\$[^$\n]{1,220}\$)\s*\*\*"#) {
                let ns = s as NSString
                s = rx.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: ns.length), withTemplate: "$1")
            }
        }
        if s.contains("****") {
            s = s.replacingOccurrences(of: "****", with: "**")
        }
        return s
    }

    private static func isLikelyCurrencySpan(_ inner: String) -> Bool {
        let trimmed = inner.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, let first = trimmed.first, first.isNumber else { return false }
        // Currency pattern like `$50 to $100`, `$10/件`, `$12.50 元` contains CJK/prose currency cues without LaTeX commands
        let hasLaTeXCommand = trimmed.contains("\\") || trimmed.contains("^") || trimmed.contains("_")
            || trimmed.contains("=") || trimmed.contains("+") || trimmed.contains("×") || trimmed.contains("÷")
        if hasLaTeXCommand { return false }
        if trimmed.contains("/") {
            // `$10/件`, `$5/月`, `$99/年` are price-per-unit spans, not fractions
            let afterSlash = trimmed.split(separator: "/", maxSplits: 1).last.map(String.init) ?? ""
            if afterSlash.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }) {
                return true
            }
            return false
        }
        return trimmed.contains(" ") || trimmed.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
    }

    /// Single-pass scanner that preserves `**bold**` / `*italic*` / `***bolditalic***` / `~~strike~~` across `$...$`,
    /// protects `` `code` `` and `\$`, ignores currency spans, and supports inline `$$...$$` and `\(...\)`.
    private static func scanInlineTokens(_ source: String) -> [InlineToken] {
        var tokens: [InlineToken] = []
        let chars = Array(source)
        var i = 0
        var buf = ""
        var isBold = false
        var isItalic = false
        var isStrike = false

        func flushBuf() {
            if !buf.isEmpty {
                tokens.append(.text(buf, bold: isBold, italic: isItalic, strike: isStrike, code: false))
                buf = ""
            }
        }

        func hasClosing(_ delimiter: [Character], from start: Int) -> Bool {
            var j = start
            while j + delimiter.count <= chars.count {
                if chars[j] == "\n" { return false }
                var matched = true
                for k in 0..<delimiter.count {
                    if chars[j + k] != delimiter[k] { matched = false; break }
                }
                if matched { return j > start }
                j += 1
            }
            return false
        }

        while i < chars.count {
            let ch = chars[i]

            if ch == "\n" {
                flushBuf()
                isBold = false
                isItalic = false
                isStrike = false
                tokens.append(.lineBreak)
                i += 1
                continue
            }

            // Escaped dollar `\$` -> literal `$`
            if ch == "\\" && i + 1 < chars.count && chars[i + 1] == "$" {
                buf.append("$")
                i += 2
                continue
            }

            // Inline code: `...` (protects `$` and `*` inside code)
            if ch == "`" {
                var j = i + 1
                var foundEnd = -1
                while j < chars.count {
                    if chars[j] == "\n" { break }
                    if chars[j] == "`" { foundEnd = j; break }
                    j += 1
                }
                if foundEnd > i + 1 {
                    flushBuf()
                    let inner = String(chars[(i + 1)..<foundEnd])
                    tokens.append(.text(inner, bold: false, italic: false, strike: false, code: true))
                    i = foundEnd + 1
                    continue
                }
            }

            // Inline `$$...$$` on the same line
            if ch == "$" && i + 1 < chars.count && chars[i + 1] == "$" {
                var j = i + 2
                var foundEnd = -1
                while j + 1 < chars.count {
                    if chars[j] == "$" && chars[j + 1] == "$" { foundEnd = j; break }
                    j += 1
                }
                if foundEnd > i + 2 && (foundEnd - i) <= 1200 {
                    let inner = String(chars[(i + 2)..<foundEnd]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !inner.isEmpty {
                        flushBuf()
                        tokens.append(.math(inner))
                        i = foundEnd + 2
                        continue
                    }
                }
            }

            // Inline `$...$`
            if ch == "$" {
                var j = i + 1
                var foundEnd = -1
                while j < chars.count {
                    if chars[j] == "\n" { break }
                    if chars[j] == "\\" && j + 1 < chars.count {
                        j += 2
                        continue
                    }
                    if chars[j] == "$" { foundEnd = j; break }
                    j += 1
                }
                if foundEnd > i + 1 && (foundEnd - i) <= 1200 {
                    let inner = String(chars[(i + 1)..<foundEnd]).trimmingCharacters(in: .whitespaces)
                    if !inner.isEmpty && !isLikelyCurrencySpan(inner) {
                        flushBuf()
                        tokens.append(.math(inner))
                        i = foundEnd + 1
                        continue
                    }
                }
            }

            // Inline `\(...\)`
            if ch == "\\" && i + 1 < chars.count && chars[i + 1] == "(" {
                var j = i + 2
                var foundEnd = -1
                while j + 1 < chars.count {
                    if chars[j] == "\n" { break }
                    if chars[j] == "\\" && chars[j + 1] == ")" { foundEnd = j; break }
                    j += 1
                }
                if foundEnd > i + 2 && (foundEnd - i) <= 1200 {
                    let inner = String(chars[(i + 2)..<foundEnd]).trimmingCharacters(in: .whitespaces)
                    if !inner.isEmpty {
                        flushBuf()
                        tokens.append(.math(inner))
                        i = foundEnd + 2
                        continue
                    }
                }
            }

            // Strikethrough: ~~...~~
            if ch == "~" && i + 1 < chars.count && chars[i + 1] == "~" {
                if isStrike || hasClosing(["~", "~"], from: i + 2) {
                    flushBuf()
                    isStrike.toggle()
                    i += 2
                    continue
                }
            }

            // Bold + Italic: ***...***
            if ch == "*" && i + 2 < chars.count && chars[i + 1] == "*" && chars[i + 2] == "*" {
                if (isBold && isItalic) || hasClosing(["*", "*", "*"], from: i + 3) {
                    flushBuf()
                    isBold.toggle()
                    isItalic.toggle()
                    i += 3
                    continue
                }
            }

            // Bold: **...**
            if ch == "*" && i + 1 < chars.count && chars[i + 1] == "*" {
                if isBold || hasClosing(["*", "*"], from: i + 2) {
                    flushBuf()
                    isBold.toggle()
                    i += 2
                    continue
                }
            }

            // Italic: *...* (require non-space right after opening `*` so math `2 * 3` is never eaten)
            if ch == "*" {
                let nextChar = (i + 1 < chars.count) ? chars[i + 1] : nil
                let prevChar = (i > 0) ? chars[i - 1] : nil
                if isItalic && prevChar != " " {
                    flushBuf()
                    isItalic = false
                    i += 1
                    continue
                } else if !isItalic, let nextChar, nextChar != " " && nextChar != "*" && hasClosing(["*"], from: i + 1) {
                    flushBuf()
                    isItalic = true
                    i += 1
                    continue
                }
            }

            buf.append(ch)
            i += 1
        }
        flushBuf()
        return tokens
    }

    private static func buildPureStyledText(
        _ tokens: [InlineToken],
        fallbackSource: String,
        fontSize: CGFloat,
        baseWeight: Font.Weight,
        fontDesign: Font.Design,
        textColor: Color
    ) -> Text {
        guard !tokens.isEmpty else {
            return Text(fallbackSource)
                .font(.system(size: fontSize, weight: baseWeight, design: fontDesign))
                .foregroundStyle(textColor)
        }
        var combined = Text("")
        for token in tokens {
            switch token {
            case .lineBreak:
                combined = combined + Text("\n")
            case .math(let latex):
                combined = combined + Text(latex)
                    .font(.system(size: fontSize, weight: baseWeight, design: .serif))
                    .foregroundStyle(textColor)
            case .text(let str, let bold, let italic, let strike, let code):
                if code {
                    combined = combined + Text(str)
                        .font(.system(size: max(11, fontSize * 0.90), weight: .semibold, design: .monospaced))
                        .foregroundStyle(textColor)
                } else {
                    let base = Text(str)
                        .font(.system(size: fontSize, weight: bold ? .bold : baseWeight, design: fontDesign))
                        .foregroundStyle(textColor)
                    let withItalic = italic ? base.italic() : base
                    combined = combined + (strike ? withItalic.strikethrough() : withItalic)
                }
            }
        }
        return combined
    }

    /// Breaks prose runs into crisp wrappable tokens (2-char CJK clusters + glued trailing punctuation, intact ASCII words)
    /// to cut subview count in half while wrapping cleanly around embedded vector math expressions.
    private static func tokenizeForFlow(_ tokens: [InlineToken]) -> [InlinePiece] {
        var out: [InlinePiece] = []
        var nextId = 0

        let noBreakBefore: Set<Character> = ["，", "。", "、", "；", "：", "！", "？", "）", "】", "》", "”", "’", ",", ".", ";", ":", "!", "?", ")", "]", "}"]

        func isCJK(_ c: Character) -> Bool {
            guard let scalar = c.unicodeScalars.first else { return false }
            let v = scalar.value
            return (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) || (0x3000...0x303F).contains(v) || (0xFF00...0xFFEF).contains(v)
        }

        for token in tokens {
            switch token {
            case .lineBreak:
                out.append(.lineBreak(id: nextId))
                nextId += 1

            case .math(let latex):
                out.append(.math(id: nextId, latex: latex))
                nextId += 1

            case .text(let str, let isBold, let isItalic, let isStrike, let isCode):
                if isCode {
                    out.append(.word(id: nextId, text: str, bold: false, italic: false, strike: false, code: true))
                    nextId += 1
                    continue
                }
                let chars = Array(str)
                var idx = 0
                while idx < chars.count {
                    let ch = chars[idx]
                    if isCJK(ch) {
                        var chunk = String(ch)
                        idx += 1
                        // Group up to 4 contiguous non-punctuation CJK characters to cut subview layout count during streaming!
                        var grouped = 1
                        while grouped < 4 && idx < chars.count && isCJK(chars[idx]) && !noBreakBefore.contains(chars[idx]) && !noBreakBefore.contains(ch) {
                            chunk.append(chars[idx])
                            idx += 1
                            grouped += 1
                        }
                        // Glue trailing punctuation so a line never starts with `，` or `。`
                        while idx < chars.count && noBreakBefore.contains(chars[idx]) {
                            chunk.append(chars[idx])
                            idx += 1
                        }
                        out.append(.word(id: nextId, text: chunk, bold: isBold, italic: isItalic, strike: isStrike, code: false))
                        nextId += 1
                    } else if ch == " " || ch == "\t" {
                        var spaces = ""
                        while idx < chars.count && (chars[idx] == " " || chars[idx] == "\t") {
                            spaces.append(" ")
                            idx += 1
                        }
                        out.append(.word(id: nextId, text: spaces, bold: false, italic: false, strike: false, code: false))
                        nextId += 1
                    } else {
                        var word = ""
                        while idx < chars.count && !isCJK(chars[idx]) && chars[idx] != " " && chars[idx] != "\t" {
                            word.append(chars[idx])
                            idx += 1
                        }
                        out.append(.word(id: nextId, text: word, bold: isBold, italic: isItalic, strike: isStrike, code: false))
                        nextId += 1
                    }
                }
            }
        }
        return out
    }
}

private struct InlineFlowLineBreakKey: LayoutValueKey {
    static let defaultValue: Bool = false
}

private struct InlineFlowShrinkableKey: LayoutValueKey {
    static let defaultValue: Bool = false
}

/// Custom SwiftUI Layout that flows text tokens & embedded vector `NativeMathFormulaView` formulas across lines
/// with cached subview measurements, blank-line preservation, narrow-column overflow protection, and optical centering.
private struct InlineMathFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 0
    var verticalSpacing: CGFloat = 4
    var blankLineHeight: CGFloat = 8

    struct Cache {
        var cachedWidth: CGFloat = -1
        var rows: [RowLayout] = []
        var totalSize: CGSize = .zero
    }

    struct RowLayout {
        var indices: [Int]
        var sizes: [CGSize]
        var width: CGFloat
        var height: CGFloat
    }

    func makeCache(subviews: Subviews) -> Cache {
        Cache()
    }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        cache.cachedWidth = -1
        cache.rows.removeAll(keepingCapacity: true)
    }

    private func computeLayout(maxWidth: CGFloat, subviews: Subviews, cache: inout Cache) -> [RowLayout] {
        let limitW: CGFloat = (maxWidth.isFinite && maxWidth > 20) ? maxWidth : 10000
        if abs(cache.cachedWidth - limitW) < 0.5 && !cache.rows.isEmpty {
            return cache.rows
        }

        var rows: [RowLayout] = []
        var curIndices: [Int] = []
        var curSizes: [CGSize] = []
        var curW: CGFloat = 0
        var curH: CGFloat = 0

        func flushRow() {
            if !curIndices.isEmpty {
                rows.append(RowLayout(indices: curIndices, sizes: curSizes, width: curW, height: curH))
                curIndices.removeAll()
                curSizes.removeAll()
                curW = 0
                curH = 0
            }
        }

        for (i, sub) in subviews.enumerated() {
            if sub[InlineFlowLineBreakKey.self] {
                if curIndices.isEmpty {
                    // Preserve intentional blank paragraph spacing (`\n\n`)
                    rows.append(RowLayout(indices: [], sizes: [], width: 0, height: blankLineHeight))
                } else {
                    flushRow()
                }
                continue
            }
            let measured = sub.sizeThatFits(ProposedViewSize(width: limitW, height: nil))
            let clampedSize = CGSize(width: min(measured.width, limitW), height: measured.height)
            let gap = curIndices.isEmpty ? 0 : horizontalSpacing
            if !curIndices.isEmpty && curW + gap + clampedSize.width > limitW + 0.5 {
                flushRow()
            }
            let actualGap = curIndices.isEmpty ? 0 : horizontalSpacing
            curIndices.append(i)
            curSizes.append(clampedSize)
            curW += actualGap + clampedSize.width
            curH = max(curH, clampedSize.height)
        }
        flushRow()

        let totalH = rows.reduce(CGFloat(0)) { $0 + $1.height } + CGFloat(max(0, rows.count - 1)) * verticalSpacing
        let usedW = rows.map(\.width).max() ?? 0
        cache.cachedWidth = limitW
        cache.rows = rows
        cache.totalSize = CGSize(width: min(usedW, limitW), height: totalH)
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let proposedW = proposal.width
        let maxW: CGFloat
        if let w = proposedW, w.isFinite, w > 20 {
            maxW = w
        } else {
            maxW = 10000
        }
        let rows = computeLayout(maxWidth: maxW, subviews: subviews, cache: &cache)
        guard !rows.isEmpty else { return .zero }
        return cache.totalSize
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let rows = computeLayout(maxWidth: bounds.width, subviews: subviews, cache: &cache)
        var y = bounds.minY
        for row in rows {
            var x = bounds.minX
            for (pos, subIdx) in row.indices.enumerated() {
                let sz = row.sizes[pos]
                let itemY = y + (row.height - sz.height) * 0.5
                subviews[subIdx].place(
                    at: CGPoint(x: x, y: itemY),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: sz.width, height: sz.height)
                )
                x += sz.width + horizontalSpacing
            }
            y += row.height + verticalSpacing
        }
    }
}

