import SwiftUI

/// Sleek modal sheet for inserting Math / Physics / Chemistry formulas onto the canvas.
/// Supports preset templates, one-tap math symbol keyboard, LaTeX beautification with live preview,
/// accent color selection, and font size presets.
struct FormulaInputSheetView: View {
    let isDarkCanvas: Bool
    let onInsert: (_ formula: String, _ accentHex: String, _ fontSize: Double) -> Void
    let onCancel: () -> Void

    enum FormulaCategory: String, CaseIterable, Identifiable {
        case math = "数学"
        case physics = "物理"
        case chemistry = "化学"
        var id: String { rawValue }
    }

    struct FormulaPreset: Identifiable, Hashable {
        let id = UUID()
        let title: String
        let formula: String
    }

    @State private var formulaInput: String = ""
    @State private var selectedCategory: FormulaCategory = .math
    @State private var selectedAccentHex: String = "#5856D6"
    @State private var selectedFontSize: Double = 26
    @State private var autoPrettifyLaTeX: Bool = true
    @FocusState private var isInputFocused: Bool

    private let accentPalette = ["#5856D6", "#007AFF", "#FF3B30", "#34C759", "#FF9500", "#1C1C1E"]
    private let fontSizes: [(label: String, size: Double)] = [
        ("小", 22),
        ("中", 26),
        ("大", 32)
    ]
    private struct FormulaSnippetHelper: Identifiable {
        let id = UUID()
        let label: String
        let kind: Kind

        enum Kind {
            case wrapSqrt
            case reciprocal
            case square
            case cube
            case fraction
            case integral
            case summation
            case limit
            case matrix
            case piecewise
            case chemistry
        }
    }

    private let quickStructureHelpers: [FormulaSnippetHelper] = [
        FormulaSnippetHelper(label: "分数 \\frac", kind: .fraction),
        FormulaSnippetHelper(label: "√(...)", kind: .wrapSqrt),
        FormulaSnippetHelper(label: "x²", kind: .square),
        FormulaSnippetHelper(label: "x³", kind: .cube),
        FormulaSnippetHelper(label: "1/x", kind: .reciprocal),
        FormulaSnippetHelper(label: "∫", kind: .integral),
        FormulaSnippetHelper(label: "∑", kind: .summation),
        FormulaSnippetHelper(label: "lim", kind: .limit),
        FormulaSnippetHelper(label: "矩阵", kind: .matrix),
        FormulaSnippetHelper(label: "分段函数", kind: .piecewise),
        FormulaSnippetHelper(label: "化学 \\ce", kind: .chemistry)
    ]

    private let quickMathSymbols = [
        "∑", "∫", "√", "π", "α", "β", "θ", "Δ", "∞",
        "±", "×", "÷", "≤", "≥", "≠", "≈", "²", "³",
        "→", "^", "_", "(", ")", "/", "="
    ]

    private func shouldInsertOpenRadicalPrefix(for input: String) -> Bool {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        guard let last = input.last else { return true }
        return "+-×÷=/^(·, \n\t±≈≤≥≠".contains(last)
    }

    /// Auto-closes any unmatched `(`, `[` and `{` (e.g. `\frac{1}{2`, `\sqrt[3` -> `\frac{1}{2}`, `\sqrt[3]`) on preview & insert
    /// while leaving raw editing in the TextField completely free.
    private func balanceUnmatchedParentheses(_ text: String) -> String {
        var stack: [Character] = []
        var escaped = false
        for ch in text {
            if escaped { escaped = false; continue }
            if ch == "\\" { escaped = true; continue }
            if ch == "(" {
                stack.append(")")
            } else if ch == "{" {
                stack.append("}")
            } else if ch == "[" {
                stack.append("]")
            } else if ch == ")" || ch == "}" || ch == "]" {
                if let idx = stack.lastIndex(of: ch) {
                    stack.remove(at: idx)
                }
            }
        }
        guard !stack.isEmpty else { return text }
        return text + String(stack.reversed())
    }

    private var hasUnmatchedOpenParenthesis: Bool {
        balanceUnmatchedParentheses(formulaInput) != formulaInput
    }

    private func applyStructureHelper(_ kind: FormulaSnippetHelper.Kind) {
        let trimmed = formulaInput.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .wrapSqrt:
            if shouldInsertOpenRadicalPrefix(for: formulaInput) {
                formulaInput += "\\sqrt{"
            } else if !trimmed.contains("=") && !trimmed.hasPrefix("\\sqrt") && !trimmed.contains("\n") && trimmed.count <= 24 {
                formulaInput = "\\sqrt{\(trimmed)}"
            } else {
                formulaInput += "\\sqrt{"
            }
        case .reciprocal:
            if shouldInsertOpenRadicalPrefix(for: formulaInput) {
                formulaInput += "\\frac{1}{"
            } else if !trimmed.contains("=") && !trimmed.contains("\n") && trimmed.count <= 18 {
                formulaInput = "\\frac{1}{\(trimmed)}"
            } else {
                formulaInput += "\\frac{1}{"
            }
        case .square:
            formulaInput = trimmed.isEmpty ? "x^{2}" : (formulaInput + "^{2}")
        case .cube:
            formulaInput = trimmed.isEmpty ? "x^{3}" : (formulaInput + "^{3}")
        case .fraction:
            formulaInput += trimmed.isEmpty ? "\\frac{a}{b}" : "\\frac{}{}"
        case .integral:
            formulaInput += trimmed.isEmpty ? "\\int_{0}^{\\infty} f(x)\\,dx" : "\\int_{a}^{b} f(x)\\,dx"
        case .summation:
            formulaInput += "\\sum_{k=1}^{n} "
        case .limit:
            formulaInput += "\\lim_{x \\to 0} "
        case .matrix:
            formulaInput += "\\begin{pmatrix} a & b \\\\ c & d \\end{pmatrix}"
        case .piecewise:
            formulaInput += "f(x) = \\begin{cases} x, & x \\ge 0 \\\\ -x, & x < 0 \\end{cases}"
        case .chemistry:
            formulaInput += "\\ce{2H2 + O2 -> 2H2O}"
        }
        isInputFocused = true
    }

    private func appendQuickSymbol(_ sym: String) {
        if sym == "√" {
            let trimmed = formulaInput.trimmingCharacters(in: .whitespacesAndNewlines)
            if shouldInsertOpenRadicalPrefix(for: formulaInput) {
                formulaInput += "√("
            } else if !trimmed.contains("=") && !trimmed.contains("\n") && !trimmed.hasPrefix("√") && trimmed.count <= 18 {
                formulaInput = "√(\(trimmed))"
            } else {
                formulaInput += "√("
            }
            isInputFocused = true
            return
        }
        formulaInput += sym
        isInputFocused = true
    }

    private var presetsForCategory: [FormulaPreset] {
        switch selectedCategory {
        case .math:
            return [
                FormulaPreset(title: "二次求根", formula: "x = \\frac{-b \\pm \\sqrt{b^2 - 4ac}}{2a}"),
                FormulaPreset(title: "高斯积分", formula: "\\int_{0}^{\\infty} e^{-x^2}\\,dx = \\frac{\\sqrt{\\pi}}{2}"),
                FormulaPreset(title: "勾股定理", formula: "a^2 + b^2 = c^2"),
                FormulaPreset(title: "欧拉恒等式", formula: "e^{i\\pi} + 1 = 0"),
                FormulaPreset(title: "重要极限", formula: "\\lim_{x \\to 0} \\frac{\\sin x}{x} = 1"),
                FormulaPreset(title: "等差求和", formula: "\\sum_{k=1}^{n} k = \\frac{n(n+1)}{2}"),
                FormulaPreset(title: "分段函数", formula: "f(x) = \\begin{cases} x^2, & x \\ge 0 \\\\ -x, & x < 0 \\end{cases}"),
                FormulaPreset(title: "向量模长", formula: "|\\vec{v}| = \\sqrt{x^2 + y^2 + z^2}")
            ]
        case .physics:
            return [
                FormulaPreset(title: "质能方程", formula: "E = mc^2"),
                FormulaPreset(title: "牛顿第二定律", formula: "\\vec{F} = m\\vec{a}"),
                FormulaPreset(title: "万有引力", formula: "F = G\\frac{m_1 m_2}{r^2}"),
                FormulaPreset(title: "动能公式", formula: "E_k = \\frac{1}{2}mv^2"),
                FormulaPreset(title: "电功率", formula: "P = UI = I^2 R = \\frac{U^2}{R}"),
                FormulaPreset(title: "理想气体", formula: "PV = nRT"),
                FormulaPreset(title: "电磁感应", formula: "\\varepsilon = -N\\frac{d\\Phi}{dt}"),
                FormulaPreset(title: "薛定谔方程", formula: "i\\hbar \\frac{\\partial \\psi}{\\partial t} = \\hat{H}\\psi")
            ]
        case .chemistry:
            return [
                FormulaPreset(title: "平衡常数", formula: "K = \\frac{[C]^c [D]^d}{[A]^a [B]^b}"),
                FormulaPreset(title: "pH 定义", formula: "\\text{pH} = -\\lg[\\ce{H+}]"),
                FormulaPreset(title: "吉布斯自由能", formula: "\\Delta G = \\Delta H - T\\Delta S"),
                FormulaPreset(title: "能斯特方程", formula: "E = E^{\\circ} - \\frac{RT}{nF}\\ln Q"),
                FormulaPreset(title: "阿伦尼乌斯", formula: "k = A e^{-\\frac{E_a}{RT}}"),
                FormulaPreset(title: "燃烧反应", formula: "\\ce{2H2 + O2 -> 2H2O}")
            ]
        }
    }

    private static func containsStructuredLaTeX(_ text: String) -> Bool {
        let structuredCommands = [
            "\\frac", "\\dfrac", "\\tfrac", "\\sqrt", "\\sum", "\\int", "\\iint", "\\oint",
            "\\prod", "\\lim", "\\begin{", "\\vec", "\\overline", "\\bar", "\\hat", "\\tilde",
            "\\dot", "\\ddot", "\\boxed", "\\overset", "\\underset", "\\xrightarrow", "\\xleftarrow",
            "\\binom", "\\ce", "\\left", "\\right", "\\mathbf", "\\mathrm", "\\mathbb", "\\text"
        ]
        return structuredCommands.contains(where: { text.contains($0) })
    }

    /// Single unified formula pipeline shared by both Live Preview and Canvas Insert (true WYSIWYG).
    /// Structured LaTeX (fractions, roots, integrals, matrices, etc.) is ALWAYS preserved intact for NativeMathFormulaView!
    private var resolvedFormulaOutput: String {
        let trimmed = formulaInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let balanced = balanceUnmatchedParentheses(trimmed)
        if autoPrettifyLaTeX && !Self.containsStructuredLaTeX(balanced) {
            return AIFormulaExtractor.prettifyLaTeX(balanced)
        }
        return balanced
    }

    private var hasPrettifiableLaTeX: Bool {
        let trimmed = formulaInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !Self.containsStructuredLaTeX(trimmed) else { return false }
        return AIFormulaExtractor.prettifyLaTeX(trimmed) != trimmed
    }

    private static let maxFormulaChars = 1000

    private var canInsert: Bool {
        let trimmed = formulaInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let balanced = balanceUnmatchedParentheses(trimmed)
        let stripped = balanced.trimmingCharacters(in: CharacterSet(charactersIn: "()[]{} \t\n"))
        return !stripped.isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Live Preview Card
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Image(systemName: "function")
                                .font(.caption.bold())
                                .foregroundStyle(Color(hex: selectedAccentHex))
                            Text("实时预览")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            if hasUnmatchedOpenParenthesis {
                                Text("插入自动补全括号")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Color(hex: selectedAccentHex))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color(hex: selectedAccentHex).opacity(0.12), in: Capsule())
                            }
                            Spacer()
                            HStack(spacing: 8) {
                                Text("自动美化 LaTeX")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                LiquidGlassSwitch(
                                    isOn: $autoPrettifyLaTeX,
                                    tint: Color(hex: selectedAccentHex),
                                    compact: true
                                )
                            }
                        }

                        ScrollView(.horizontal, showsIndicators: false) {
                            NativeMathFormulaView(
                                formula: canInsert ? resolvedFormulaOutput : "\\int_{0}^{\\infty} e^{-x^2}\\,dx = \\frac{\\sqrt{\\pi}}{2}",
                                fontSize: CGFloat(selectedFontSize),
                                textColor: isDarkCanvas ? .white : Color(hex: selectedAccentHex)
                            )
                            .opacity(canInsert ? 1.0 : 0.48)
                            .padding(.vertical, 4)
                        }
                        .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                            .background(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(isDarkCanvas ? Color(white: 0.14) : Color(uiColor: .secondarySystemBackground))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(Color(hex: selectedAccentHex).opacity(0.35), lineWidth: 1.2)
                            )
                    }

                    // Formula / LaTeX Editor Input
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("输入公式或 LaTeX")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            if hasPrettifiableLaTeX {
                                Button {
                                    formulaInput = AIFormulaExtractor.prettifyLaTeX(formulaInput)
                                } label: {
                                    Label("美化 LaTeX", systemImage: "wand.and.stars")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Color.accentColor)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            if !formulaInput.isEmpty {
                                Button {
                                    formulaInput = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        TextField("支持直接输入公式或 LaTeX，例如 \\frac{a}{b}、\\sqrt{x^2+y^2}、\\int_0^\\infty", text: $formulaInput, axis: .vertical)
                            .font(.system(size: 17, weight: .regular, design: .monospaced))
                            .lineLimit(2...5)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($isInputFocused)
                            .padding(12)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(isInputFocused ? Color.accentColor.opacity(0.7) : Color.primary.opacity(0.12), lineWidth: 1.2)
                            )
                            .onChange(of: formulaInput) { _, newVal in
                                if newVal.count > Self.maxFormulaChars {
                                    formulaInput = String(newVal.prefix(Self.maxFormulaChars))
                                }
                            }

                        // Structured Math Helpers (√(...), 1/x, x², x³, a/b, ∫, ∑, lim)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(quickStructureHelpers) { helper in
                                    Button {
                                        applyStructureHelper(helper.kind)
                                    } label: {
                                        Text(helper.label)
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(Color(hex: selectedAccentHex))
                                            .padding(.horizontal, 10)
                                            .frame(minHeight: 30)
                                            .background(Color(hex: selectedAccentHex).opacity(0.12), in: Capsule())
                                            .overlay(
                                                Capsule()
                                                    .strokeBorder(Color(hex: selectedAccentHex).opacity(0.24), lineWidth: 0.8)
                                            )
                                    }
                                    .buttonStyle(.liquidGlassPress(material: .tinted))
                                }
                            }
                            .padding(.vertical, 2)
                        }

                        // One-tap Math Symbol Strip
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(quickMathSymbols, id: \.self) { sym in
                                    Button {
                                        appendQuickSymbol(sym)
                                    } label: {
                                        Text(sym)
                                            .font(.callout.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .frame(minWidth: 34, minHeight: 32)
                                            .padding(.horizontal, 6)
                                            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                    }
                                    .buttonStyle(.liquidGlassPress)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }

                    // Preset Templates (Math / Physics / Chemistry)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("常用公式模板")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            LiquidGlassTravellingTabs(
                                items: FormulaCategory.allCases,
                                selection: $selectedCategory,
                                title: \.rawValue,
                                compact: true
                            )
                            .fixedSize(horizontal: true, vertical: true)
                        }

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 155), spacing: 8)], spacing: 8) {
                            ForEach(presetsForCategory) { preset in
                                Button {
                                    formulaInput = preset.formula
                                } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(preset.title)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                        NativeMathFormulaView(
                                            formula: preset.formula,
                                            fontSize: 13.5,
                                            textColor: .primary
                                        )
                                        .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                                        .clipped()
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 10)
                                    .background(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(formulaInput == preset.formula ? Color.accentColor.opacity(0.14) : Color(uiColor: .secondarySystemGroupedBackground))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(formulaInput == preset.formula ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.08), lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // Accent Color & Font Size Picker
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("强调色")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            HStack(spacing: 10) {
                                ForEach(accentPalette, id: \.self) { hex in
                                    Button {
                                        selectedAccentHex = hex
                                    } label: {
                                        Circle()
                                            .fill(Color(hex: hex))
                                            .frame(width: 24, height: 24)
                                            .overlay(
                                                Circle().stroke(
                                                    selectedAccentHex == hex ? Color.accentColor : Color.primary.opacity(0.2),
                                                    lineWidth: selectedAccentHex == hex ? 2.5 : 1
                                                )
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        Spacer()

                        VStack(alignment: .leading, spacing: 6) {
                            Text("字号")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            HStack(spacing: 6) {
                                ForEach(fontSizes, id: \.size) { option in
                                    Button {
                                        selectedFontSize = option.size
                                    } label: {
                                        Text(option.label)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(selectedFontSize == option.size ? .white : .primary)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(
                                                selectedFontSize == option.size ? Color.accentColor : Color.primary.opacity(0.08),
                                                in: Capsule()
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(.top, 4)
                }
                .padding(20)
            }
            .navigationTitle("插入数学公式")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        guard canInsert else { return }
                        let output = resolvedFormulaOutput
                        guard !output.trimmingCharacters(in: CharacterSet(charactersIn: "()[]{} \t\n")).isEmpty else { return }
                        onInsert(output, selectedAccentHex, selectedFontSize)
                    } label: {
                        Text("插入到画布")
                            .fontWeight(.semibold)
                    }
                    .disabled(!canInsert)
                }
            }
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                isInputFocused = true
            }
        }
    }
}
