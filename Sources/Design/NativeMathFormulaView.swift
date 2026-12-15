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
    case fraction(numerator: MathASTNode, denominator: MathASTNode)
    case sqrt(index: MathASTNode?, body: MathASTNode)
    case script(base: MathASTNode, sub: MathASTNode?, sup: MathASTNode?)
    case bigOp(symbol: String, sub: MathASTNode?, sup: MathASTNode?, limitsAboveBelow: Bool)
    case accent(kind: AccentKind, body: MathASTNode)
    case delimited(left: String, right: String, body: MathASTNode)
    case matrix(left: String, right: String, rows: [[MathASTNode]])
    case alignedRows([[MathASTNode]])
    case tallBar

    enum AccentKind: Equatable {
        case vec
        case overline
        case hat
        case tilde
        case dot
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
        "pm": "±", "mp": "∓", "times": "×", "div": "÷", "cdot": "·", "cdots": "⋯", "ldots": "…", "dots": "…",
        "leq": "≤", "le": "≤", "geq": "≥", "ge": "≥", "neq": "≠", "ne": "≠", "approx": "≈",
        "equiv": "≡", "sim": "∼", "simeq": "≃", "cong": "≅", "propto": "∝", "ll": "≪", "gg": "≫",
        "infty": "∞", "partial": "∂", "nabla": "∇", "hbar": "ℏ", "ell": "ℓ", "aleph": "ℵ",
        "forall": "∀", "exists": "∃", "nexists": "∄", "emptyset": "∅", "varnothing": "∅",
        "in": "∈", "notin": "∉", "ni": "∋", "subset": "⊂", "supset": "⊃", "subseteq": "⊆", "supseteq": "⊇",
        "cup": "∪", "cap": "∩", "setminus": "∖", "land": "∧", "lor": "∨", "lnot": "¬", "neg": "¬",
        "to": "→", "rightarrow": "→", "leftarrow": "←", "leftrightarrow": "↔",
        "Rightarrow": "⇒", "Leftarrow": "⇐", "Leftrightarrow": "⇔", "iff": "⇔", "implies": "⇒",
        "mapsto": "↦", "uparrow": "↑", "downarrow": "↓", "rightleftharpoons": "⇌",
        "angle": "∠", "perp": "⊥", "parallel": "∥", "triangle": "△", "circ": "∘", "degree": "°",
        "therefore": "∴", "because": "∵", "prime": "′", "star": "⋆", "ast": "∗", "oplus": "⊕", "otimes": "⊗",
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
        "R": "ℝ", "C": "ℂ", "Z": "ℤ", "N": "ℕ", "Q": "ℚ", "P": "ℙ", "E": "𝔼", "F": "𝔽"
    ]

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
        } else if cleaned.hasPrefix("$") && cleaned.hasSuffix("$") && cleaned.count > 2 && !cleaned.dropFirst().dropLast().contains("$") {
            cleaned = String(cleaned.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !cleaned.isEmpty else { return [] }

        // Keep \begin{...}...\end{...} intact as a single line block; otherwise split on explicit newlines
        if cleaned.contains("\\begin{") {
            let parser = ScannerState(normalizeLegacySyntax(cleaned))
            return [parser.parseSequence(stopAt: [])]
        }

        let rawLines = cleaned
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        return rawLines.map { line in
            let normalized = normalizeLegacySyntax(line)
            let parser = ScannerState(normalized)
            return parser.parseSequence(stopAt: [])
        }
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

        // Convert `lim(x→0)` or `lim(Δx→0)` -> `\lim_{x \to 0}`
        if let limRegex = try? NSRegularExpression(pattern: #"lim\s*\(([^()]+)\)"#) {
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
                    result += "\(marker){\(convertParenScripts(inner))}"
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
        // Match `(expr1) / (expr2)` first
        var out = s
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
                    // Avoid turning URLs or dates like 2026/12 into fractions
                    if num.count <= 20 && den.count <= 14 && !(num.count == 4 && Int(num) != nil) {
                        out.replaceSubrange(r, with: "\\frac{\(num)}{\(den)}")
                    }
                }
            }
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
            while let ch = peek(), ch == " " || ch == "\t" {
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

        func parseSequence(stopAt stops: [String]) -> MathASTNode {
            var nodes: [MathASTNode] = []
            while !isAtEnd {
                if stops.contains(where: { matchLiteral($0) }) {
                    break
                }
                if let ch = peek(), ch == "}" {
                    break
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

        func parseBracketGroup() -> MathASTNode? {
            skipWhitespace()
            guard peek() == "[" else { return nil }
            pos += 1
            let inner = parseSequence(stopAt: ["]"])
            if peek() == "]" { pos += 1 }
            return inner
        }

        private func parseAtomWithScripts() -> MathASTNode? {
            skipWhitespace()
            guard !isAtEnd else { return nil }
            guard let base = parseBaseAtom() else { return nil }

            // Attach trailing _ and ^ scripts in any order
            var subNode: MathASTNode? = nil
            var supNode: MathASTNode? = nil
            while true {
                let savedPos = pos
                skipWhitespace()
                if peek() == "_" {
                    pos += 1
                    subNode = parseGroupOrAtom()
                } else if peek() == "^" {
                    pos += 1
                    supNode = parseGroupOrAtom()
                } else if peek() == "'" {
                    pos += 1
                    var primes = "′"
                    while peek() == "'" {
                        primes += "′"
                        pos += 1
                    }
                    supNode = .text(primes, italic: false, bold: false)
                } else {
                    pos = savedPos
                    break
                }
            }

            if subNode == nil && supNode == nil {
                return base
            }

            // Upgrade big operators (\sum, \int, \prod, \lim) to native stacked limits
            if case .bigOp(let sym, _, _, let aboveBelow) = base {
                return .bigOp(symbol: sym, sub: subNode, sup: supNode, limitsAboveBelow: aboveBelow)
            }
            return .script(base: base, sub: subNode, sup: supNode)
        }

        private func parseBaseAtom() -> MathASTNode? {
            skipWhitespace()
            guard let ch = peek() else { return nil }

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
            case "frac", "dfrac", "tfrac", "cfrac":
                let num = parseGroupOrAtom()
                let den = parseGroupOrAtom()
                return .fraction(numerator: num, denominator: den)

            case "sqrt":
                let index = parseBracketGroup()
                let body = parseGroupOrAtom()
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
            case "overline", "bar":
                return .accent(kind: .overline, body: parseGroupOrAtom())
            case "hat", "widehat":
                return .accent(kind: .hat, body: parseGroupOrAtom())
            case "tilde", "widetilde":
                return .accent(kind: .tilde, body: parseGroupOrAtom())
            case "dot":
                return .accent(kind: .dot, body: parseGroupOrAtom())

            case "text", "mathrm", "operatorname", "textrm", "rm":
                let raw = extractRawBraceText()
                return .text(raw, italic: false, bold: false)

            case "mathbf", "boldsymbol", "bf":
                let raw = extractRawBraceText()
                return .text(raw, italic: false, bold: true)

            case "mathbb":
                let raw = extractRawBraceText()
                let mapped = raw.map { NativeMathParser.blackboardMap[$0] ?? String($0) }.joined()
                return .text(mapped, italic: false, bold: false)

            case "quad":
                return .space(12)
            case "qquad":
                return .space(20)
            case "limits", "nolimits", "displaystyle", "textstyle", "scriptstyle":
                return parseBaseAtom()

            case "big", "Big", "bigg", "Bigg", "bigl", "bigr", "Bigl", "Bigr", "biggl", "biggr", "Biggl", "Biggr", "bigm", "Bigm", "middle":
                let delim = readDelimiterToken()
                if delim == "|" || delim == "∣" {
                    return .tallBar
                }
                if delim.isEmpty || delim == "." {
                    return parseBaseAtom()
                }
                return .text(delim, italic: false, bold: false)

            case "left":
                let leftDelim = readDelimiterToken()
                let body = parseSequence(stopAt: ["\\right"])
                var rightDelim = ""
                if matchLiteral("\\right") {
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

        private func parseEnvironment(_ env: String) -> MathASTNode {
            let endTag = "\\end{\(env)}"
            var rows: [[MathASTNode]] = []
            var currentRow: [MathASTNode] = []

            while !isAtEnd && !matchLiteral(endTag) {
                let cell = parseSequence(stopAt: ["&", "\\\\", endTag])
                currentRow.append(cell)
                if matchLiteral("&") {
                    pos += 1
                } else if matchLiteral("\\\\") {
                    pos += 2
                    rows.append(currentRow)
                    currentRow = []
                } else {
                    break
                }
            }
            if !currentRow.isEmpty {
                rows.append(currentRow)
            }
            if matchLiteral(endTag) {
                pos += endTag.count
            }

            switch env {
            case "pmatrix": return .matrix(left: "(", right: ")", rows: rows)
            case "bmatrix": return .matrix(left: "[", right: "]", rows: rows)
            case "Bmatrix": return .matrix(left: "{", right: "}", rows: rows)
            case "vmatrix": return .matrix(left: "|", right: "|", rows: rows)
            case "Vmatrix": return .matrix(left: "‖", right: "‖", rows: rows)
            case "cases": return .matrix(left: "{", right: "", rows: rows)
            case "aligned", "align", "align*", "split", "gather", "gathered":
                return .alignedRows(rows)
            default: return .matrix(left: "", right: "", rows: rows)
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

    var body: some View {
        render(node, size: fontSize)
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

    private func render(_ node: MathASTNode, size: CGFloat) -> AnyView {
        switch node {
        case .row(let children):
            return AnyView(
                HStack(alignment: .center, spacing: 0.5) {
                    ForEach(Array(children.enumerated()), id: \.offset) { _, child in
                        render(child, size: size)
                    }
                }
            )

        case .text(let str, let italic, let bold):
            let base = Text(str)
                .font(.system(size: size, weight: bold ? .bold : .medium, design: .serif))
                .foregroundStyle(textColor)
            return AnyView((italic ? base.italic() : base).fixedSize())

        case .op(let sym):
            return AnyView(
                Text(sym)
                    .font(.system(size: size, weight: .medium, design: .serif))
                    .foregroundStyle(textColor)
                    .padding(.horizontal, isInline ? max(1.5, size * 0.10) : max(2.2, size * 0.16))
                    .fixedSize()
            )

        case .space(let width):
            return AnyView(Color.clear.frame(width: max(0, width * (size / 18.0)), height: 1))

        case .fraction(let numerator, let denominator):
            let childSize = max(9.5, size * (isInline ? 0.76 : 0.82))
            let ruleThickness = max(1.0, size * 0.062)
            return AnyView(
                VStack(spacing: isInline ? max(1.4, size * 0.08) : max(2.0, size * 0.11)) {
                    render(numerator, size: childSize)
                        .padding(.horizontal, isInline ? max(2.5, size * 0.14) : max(3.5, size * 0.20))
                    Rectangle()
                        .fill(textColor.opacity(0.92))
                        .frame(height: ruleThickness)
                    render(denominator, size: childSize)
                        .padding(.horizontal, isInline ? max(2.5, size * 0.14) : max(3.5, size * 0.20))
                }
                .fixedSize(horizontal: true, vertical: true)
                .padding(.horizontal, isInline ? 1.5 : 2)
            )

        case .sqrt(let index, let body):
            let bodySize = max(11, size * 0.94)
            let idxSize = max(9, size * 0.56)
            let hookW = max(9.5, size * 0.50)
            let strokeW = max(1.15, size * 0.064)
            return AnyView(
                HStack(alignment: .top, spacing: 0) {
                    if let index {
                        render(index, size: idxSize)
                            .offset(x: max(3, size * 0.16), y: -max(1, size * 0.06))
                    }
                    VStack(spacing: 0) {
                        Rectangle()
                            .fill(textColor)
                            .frame(height: max(1.05, size * 0.058))
                        render(body, size: bodySize)
                            .padding(.horizontal, max(3, size * 0.16))
                            .padding(.top, max(2, size * 0.10))
                            .padding(.bottom, 1)
                    }
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(.leading, hookW)
                    .overlay(alignment: .leading) {
                        RadicalHookShape(strokeWidth: strokeW)
                            .stroke(textColor, style: StrokeStyle(lineWidth: strokeW, lineCap: .round, lineJoin: .round))
                            .frame(width: hookW)
                    }
                }
                .padding(.horizontal, 1.5)
            )

        case .script(let base, let sub, let sup):
            let scriptSize = max(9.0, size * (isInline ? 0.62 : 0.64))
            let tallBase = isTallScriptBase(base)
            return AnyView(
                HStack(alignment: .center, spacing: tallBase ? 1.5 : 0.5) {
                    render(base, size: size)
                    if let sub, let sup {
                        VStack(alignment: .leading, spacing: tallBase ? max(7, size * 0.52) : max(1, size * 0.06)) {
                            render(sup, size: scriptSize)
                            render(sub, size: scriptSize)
                        }
                        .offset(y: tallBase ? 0 : -size * 0.04)
                    } else if let sup {
                        render(sup, size: scriptSize)
                            .offset(y: tallBase ? -size * 0.52 : -size * 0.34)
                    } else if let sub {
                        render(sub, size: scriptSize)
                            .offset(y: tallBase ? size * 0.44 : size * 0.26)
                    }
                }
                .fixedSize()
            )

        case .bigOp(let symbol, let sub, let sup, let aboveBelow):
            let opFontSize = symbol == "lim" ? size : size * (isInline ? 1.22 : 1.42)
            let limitSize = max(9.0, size * (isInline ? 0.56 : 0.60))
            if aboveBelow && !isInline {
                return AnyView(
                    VStack(spacing: 0.5) {
                        if let sup {
                            render(sup, size: limitSize)
                        }
                        Text(symbol)
                            .font(.system(size: opFontSize, weight: .regular, design: .serif))
                            .foregroundStyle(textColor)
                            .fixedSize()
                        if let sub {
                            render(sub, size: limitSize)
                        }
                    }
                    .padding(.horizontal, max(2.5, size * 0.16))
                )
            } else {
                return AnyView(
                    HStack(alignment: .center, spacing: 1) {
                        Text(symbol)
                            .font(.system(size: symbol == "lim" ? size : opFontSize * 1.08, weight: .light, design: .serif))
                            .foregroundStyle(textColor)
                            .fixedSize()
                        if sub != nil || sup != nil {
                            VStack(alignment: .leading, spacing: isInline ? max(2, size * 0.16) : max(4, size * 0.32)) {
                                if let sup {
                                    render(sup, size: limitSize)
                                } else {
                                    Color.clear.frame(width: 1, height: limitSize * 0.65)
                                }
                                if let sub {
                                    render(sub, size: limitSize)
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
            return AnyView(
                VStack(spacing: 0.5) {
                    switch kind {
                    case .vec:
                        Text("→")
                            .font(.system(size: max(9, size * 0.56), weight: .medium))
                            .foregroundStyle(textColor)
                            .offset(y: size * 0.12)
                    case .overline:
                        Rectangle()
                            .fill(textColor)
                            .frame(height: max(1.0, size * 0.055))
                    case .hat:
                        Text("ˆ")
                            .font(.system(size: max(10, size * 0.7), weight: .semibold, design: .serif))
                            .foregroundStyle(textColor)
                            .offset(y: size * 0.24)
                    case .tilde:
                        Text("˜")
                            .font(.system(size: max(10, size * 0.7), weight: .semibold, design: .serif))
                            .foregroundStyle(textColor)
                            .offset(y: size * 0.24)
                    case .dot:
                        Circle()
                            .fill(textColor)
                            .frame(width: max(2.5, size * 0.14), height: max(2.5, size * 0.14))
                    }
                    render(body, size: size)
                }
                .fixedSize()
            )

        case .delimited(let left, let right, let body):
            let leftW = left.isEmpty ? 0 : StretchyDelimiterView.preferredWidth(for: left, fontSize: size)
            let rightW = right.isEmpty ? 0 : StretchyDelimiterView.preferredWidth(for: right, fontSize: size)
            return AnyView(
                render(body, size: size)
                    .padding(.leading, left.isEmpty ? 0 : leftW + 2)
                    .padding(.trailing, right.isEmpty ? 0 : rightW + 2)
                    .overlay(alignment: .leading) {
                        if !left.isEmpty {
                            StretchyDelimiterView(symbol: left, color: textColor, fontSize: size)
                                .frame(width: leftW)
                        }
                    }
                    .overlay(alignment: .trailing) {
                        if !right.isEmpty {
                            StretchyDelimiterView(symbol: right, color: textColor, fontSize: size)
                                .frame(width: rightW)
                        }
                    }
            )

        case .alignedRows(let rows):
            let colCount = rows.map(\.count).max() ?? 0
            return AnyView(
                Grid(alignment: .leading, horizontalSpacing: 2, verticalSpacing: max(6, size * 0.36)) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        GridRow {
                            ForEach(0..<colCount, id: \.self) { cIdx in
                                if cIdx < row.count {
                                    render(row[cIdx], size: size)
                                        .gridColumnAlignment(cIdx.isMultiple(of: 2) ? .trailing : .leading)
                                } else {
                                    Color.clear.frame(width: 2, height: 2)
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            )

        case .tallBar:
            return AnyView(
                Rectangle()
                    .fill(textColor.opacity(0.92))
                    .frame(width: max(1.2, size * 0.068), height: size * 1.55)
                    .padding(.horizontal, 2)
            )

        case .matrix(let left, let right, let rows):
            let cellSize = max(11, size * 0.88)
            let colCount = rows.map(\.count).max() ?? 0
            let leftW = left.isEmpty ? 0 : StretchyDelimiterView.preferredWidth(for: left, fontSize: size)
            let rightW = right.isEmpty ? 0 : StretchyDelimiterView.preferredWidth(for: right, fontSize: size)
            return AnyView(
                Grid(alignment: .center, horizontalSpacing: max(10, size * 0.65), verticalSpacing: max(5, size * 0.34)) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        GridRow {
                            ForEach(0..<colCount, id: \.self) { cIdx in
                                if cIdx < row.count {
                                    render(row[cIdx], size: cellSize)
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
                        StretchyDelimiterView(symbol: left, color: textColor, fontSize: size)
                            .frame(width: leftW)
                    }
                }
                .overlay(alignment: .trailing) {
                    if !right.isEmpty {
                        StretchyDelimiterView(symbol: right, color: textColor, fontSize: size)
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
        default:
            Text(symbol)
                .font(.system(size: fontSize * 1.1, weight: .light, design: .serif))
                .foregroundStyle(color)
        }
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
        if isLeft {
            p.move(to: CGPoint(x: rect.maxX - 0.5, y: rect.minY))
            p.addQuadCurve(to: CGPoint(x: rect.maxX - 0.5, y: rect.maxY), control: CGPoint(x: rect.minX - 1, y: rect.midY))
        } else {
            p.move(to: CGPoint(x: rect.minX + 0.5, y: rect.minY))
            p.addQuadCurve(to: CGPoint(x: rect.minX + 0.5, y: rect.maxY), control: CGPoint(x: rect.maxX + 1, y: rect.midY))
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
        case word(id: Int, text: String, bold: Bool, code: Bool)
        case math(id: Int, latex: String)
        case lineBreak(id: Int)

        var id: Int {
            switch self {
            case .word(let id, _, _, _): return id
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
        let segments = Self.splitIntoMathAndTextSegments(normalized)
        let hasAnyMath = segments.contains { if case .math = $0 { return true } else { return false } }

        if !hasAnyMath {
            Self.buildPureStyledText(
                normalized,
                fontSize: fontSize,
                baseWeight: baseWeight,
                fontDesign: fontDesign,
                textColor: textColor
            )
            .fixedSize(horizontal: false, vertical: true)
        } else {
            let pieces = Self.tokenizeForFlow(segments)
            InlineMathFlowLayout(horizontalSpacing: 0, verticalSpacing: max(4, fontSize * 0.28)) {
                ForEach(pieces) { piece in
                    switch piece {
                    case .word(_, let str, let isBold, let isCode):
                        if isCode {
                            Text(str)
                                .font(.system(size: max(11, fontSize * 0.88), weight: .semibold, design: .monospaced))
                                .foregroundStyle(textColor)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(textColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                .fixedSize()
                        } else {
                            Text(str)
                                .font(.system(size: fontSize, weight: isBold ? .bold : baseWeight, design: fontDesign))
                                .foregroundStyle(textColor)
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

                    case .lineBreak:
                        Color.clear
                            .frame(width: 0.1, height: 0.1)
                            .layoutValue(key: InlineFlowLineBreakKey.self, value: true)
                    }
                }
            }
        }
    }

    // MARK: - Sanitizer & Segment Parsers

    private enum RawSegment {
        case text(String)
        case math(String)
    }

    /// Cleans redundant bold wrappers around math delimiters (e.g. `**$[1,2]$**` -> `$[1,2]$`)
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

    private static let inlineMathScannerRegex = try? NSRegularExpression(
        pattern: #"(?<!\$)\$(?!\$)([^$\n]{1,220}?)(?<!\$)\$(?!\$)|\\\(([^\n]{1,220}?)\\\)"#
    )

    private static func splitIntoMathAndTextSegments(_ source: String) -> [RawSegment] {
        guard (source.contains("$") || source.contains("\\(")),
              let rx = inlineMathScannerRegex else {
            return [.text(source)]
        }
        let ns = source as NSString
        let matches = rx.matches(in: source, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return [.text(source)] }

        var result: [RawSegment] = []
        var cursor = 0
        for m in matches {
            let fullRange = m.range
            if fullRange.location > cursor {
                let prefix = ns.substring(with: NSRange(location: cursor, length: fullRange.location - cursor))
                if !prefix.isEmpty { result.append(.text(prefix)) }
            }
            var inner = ""
            if m.numberOfRanges >= 2 && m.range(at: 1).location != NSNotFound {
                inner = ns.substring(with: m.range(at: 1))
            } else if m.numberOfRanges >= 3 && m.range(at: 2).location != NSNotFound {
                inner = ns.substring(with: m.range(at: 2))
            }
            let trimmedInner = inner.trimmingCharacters(in: .whitespaces)
            if trimmedInner.isEmpty {
                result.append(.text(ns.substring(with: fullRange)))
            } else {
                result.append(.math(trimmedInner))
            }
            cursor = fullRange.location + fullRange.length
        }
        if cursor < ns.length {
            let suffix = ns.substring(with: NSRange(location: cursor, length: ns.length - cursor))
            if !suffix.isEmpty { result.append(.text(suffix)) }
        }
        return result
    }

    private struct StyledRun {
        let text: String
        let bold: Bool
        let code: Bool
    }

    /// CJK-safe inline markdown parser for `**bold**` and `` `code` `` that NEVER leaks `**` next to punctuation like `为**[1,2]**`.
    private static func parseInlineMarkdownRuns(_ source: String) -> [StyledRun] {
        var runs: [StyledRun] = []
        let chars = Array(source)
        var i = 0
        var buf = ""

        func flushBuf() {
            if !buf.isEmpty {
                runs.append(StyledRun(text: buf, bold: false, code: false))
                buf = ""
            }
        }

        while i < chars.count {
            // Bold: **...**
            if chars[i] == "*" && i + 1 < chars.count && chars[i + 1] == "*" {
                var j = i + 2
                var foundEnd = -1
                while j + 1 < chars.count {
                    if chars[j] == "\n" { break }
                    if chars[j] == "*" && chars[j + 1] == "*" {
                        foundEnd = j
                        break
                    }
                    j += 1
                }
                if foundEnd > i + 2 {
                    flushBuf()
                    let inner = String(chars[(i + 2)..<foundEnd])
                    runs.append(StyledRun(text: inner, bold: true, code: false))
                    i = foundEnd + 2
                    continue
                }
            }

            // Inline code: `...`
            if chars[i] == "`" {
                var j = i + 1
                var foundEnd = -1
                while j < chars.count {
                    if chars[j] == "\n" { break }
                    if chars[j] == "`" {
                        foundEnd = j
                        break
                    }
                    j += 1
                }
                if foundEnd > i + 1 {
                    flushBuf()
                    let inner = String(chars[(i + 1)..<foundEnd])
                    runs.append(StyledRun(text: inner, bold: false, code: true))
                    i = foundEnd + 1
                    continue
                }
            }

            buf.append(chars[i])
            i += 1
        }
        flushBuf()
        return runs
    }

    static func buildPureStyledText(
        _ source: String,
        fontSize: CGFloat,
        baseWeight: Font.Weight,
        fontDesign: Font.Design,
        textColor: Color
    ) -> Text {
        let runs = parseInlineMarkdownRuns(source)
        guard !runs.isEmpty else {
            return Text(source)
                .font(.system(size: fontSize, weight: baseWeight, design: fontDesign))
                .foregroundStyle(textColor)
        }
        var combined = Text("")
        for run in runs {
            let piece: Text
            if run.code {
                piece = Text(run.text)
                    .font(.system(size: max(11, fontSize * 0.90), weight: .semibold, design: .monospaced))
                    .foregroundStyle(textColor)
            } else {
                piece = Text(run.text)
                    .font(.system(size: fontSize, weight: run.bold ? .bold : baseWeight, design: fontDesign))
                    .foregroundStyle(textColor)
            }
            combined = combined + piece
        }
        return combined
    }

    /// Breaks prose runs into crisp wrappable tokens (CJK characters + trailing punctuation stay glued, ASCII words stay intact)
    /// so `InlineMathFlowLayout` wraps cleanly around embedded vector math expressions.
    private static func tokenizeForFlow(_ segments: [RawSegment]) -> [InlinePiece] {
        var out: [InlinePiece] = []
        var nextId = 0

        let noBreakBefore: Set<Character> = ["，", "。", "、", "；", "：", "！", "？", "）", "】", "》", "”", "’", ",", ".", ";", ":", "!", "?", ")", "]", "}"]

        func isCJK(_ c: Character) -> Bool {
            guard let scalar = c.unicodeScalars.first else { return false }
            let v = scalar.value
            return (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) || (0x3000...0x303F).contains(v) || (0xFF00...0xFFEF).contains(v)
        }

        for seg in segments {
            switch seg {
            case .math(let latex):
                out.append(.math(id: nextId, latex: latex))
                nextId += 1

            case .text(let str):
                let lines = str.components(separatedBy: "\n")
                for (lIdx, line) in lines.enumerated() {
                    if lIdx > 0 {
                        out.append(.lineBreak(id: nextId))
                        nextId += 1
                    }
                    let runs = parseInlineMarkdownRuns(line)
                    for run in runs {
                        if run.code {
                            out.append(.word(id: nextId, text: run.text, bold: false, code: true))
                            nextId += 1
                            continue
                        }
                        let chars = Array(run.text)
                        var idx = 0
                        while idx < chars.count {
                            let ch = chars[idx]
                            if isCJK(ch) {
                                var token = String(ch)
                                idx += 1
                                // Glue trailing CJK punctuation so a line never starts with `，` or `。`
                                while idx < chars.count && noBreakBefore.contains(chars[idx]) {
                                    token.append(chars[idx])
                                    idx += 1
                                }
                                out.append(.word(id: nextId, text: token, bold: run.bold, code: false))
                                nextId += 1
                            } else if ch == " " || ch == "\t" {
                                var spaces = ""
                                while idx < chars.count && (chars[idx] == " " || chars[idx] == "\t") {
                                    spaces.append(" ")
                                    idx += 1
                                }
                                out.append(.word(id: nextId, text: spaces, bold: false, code: false))
                                nextId += 1
                            } else {
                                var word = ""
                                while idx < chars.count && !isCJK(chars[idx]) && chars[idx] != " " && chars[idx] != "\t" {
                                    word.append(chars[idx])
                                    idx += 1
                                }
                                out.append(.word(id: nextId, text: word, bold: run.bold, code: false))
                                nextId += 1
                            }
                        }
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

/// Custom SwiftUI Layout that flows text tokens & embedded vector `NativeMathFormulaView` formulas across lines
/// with optical vertical-center alignment on each row and zero horizontal clipping.
private struct InlineMathFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 0
    var verticalSpacing: CGFloat = 4

    struct RowLayout {
        var indices: [Int]
        var sizes: [CGSize]
        var width: CGFloat
        var height: CGFloat
    }

    private func computeRows(maxWidth: CGFloat, subviews: Subviews) -> [RowLayout] {
        let limitW = maxWidth.isFinite && maxWidth > 20 ? maxWidth : 10000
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
                flushRow()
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
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? 10000
        let rows = computeRows(maxWidth: maxW, subviews: subviews)
        guard !rows.isEmpty else { return .zero }
        let totalH = rows.reduce(CGFloat(0)) { $0 + $1.height } + CGFloat(max(0, rows.count - 1)) * verticalSpacing
        let usedW = rows.map(\.width).max() ?? 0
        return CGSize(width: min(usedW, maxW), height: totalH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = computeRows(maxWidth: bounds.width, subviews: subviews)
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

