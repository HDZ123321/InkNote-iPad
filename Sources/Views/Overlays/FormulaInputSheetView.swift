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
    private let quickMathSymbols = [
        "∑", "∫", "√", "π", "α", "β", "θ", "Δ", "∞",
        "±", "×", "÷", "≤", "≥", "≠", "≈", "²", "³",
        "→", "^", "_", "(", ")", "/", "="
    ]

    private var presetsForCategory: [FormulaPreset] {
        switch selectedCategory {
        case .math:
            return [
                FormulaPreset(title: "二次求根", formula: "x = (-b ± √(b² - 4ac)) / (2a)"),
                FormulaPreset(title: "高斯积分", formula: "∫₀^∞ e^(-x²) dx = √π / 2"),
                FormulaPreset(title: "勾股定理", formula: "a² + b² = c²"),
                FormulaPreset(title: "欧拉恒等式", formula: "e^(iπ) + 1 = 0"),
                FormulaPreset(title: "重要极限", formula: "lim(x→0) (sin x)/x = 1"),
                FormulaPreset(title: "等差求和", formula: "∑(k=1..n) k = n(n+1)/2"),
                FormulaPreset(title: "导数定义", formula: "f'(x) = lim(Δx→0) (f(x+Δx) - f(x)) / Δx"),
                FormulaPreset(title: "向量模长", formula: "|v⃗| = √(x² + y² + z²)")
            ]
        case .physics:
            return [
                FormulaPreset(title: "质能方程", formula: "E = mc²"),
                FormulaPreset(title: "牛顿第二定律", formula: "F = ma"),
                FormulaPreset(title: "万有引力", formula: "F = G(m₁m₂)/r²"),
                FormulaPreset(title: "动能公式", formula: "E_k = (1/2)mv²"),
                FormulaPreset(title: "电功率", formula: "P = UI = I²R = U²/R"),
                FormulaPreset(title: "理想气体", formula: "PV = nRT"),
                FormulaPreset(title: "电磁感应", formula: "ε = -N · dΦ/dt"),
                FormulaPreset(title: "薛定谔方程", formula: "iℏ ∂ψ/∂t = Ĥψ")
            ]
        case .chemistry:
            return [
                FormulaPreset(title: "平衡常数", formula: "K = ([C]^c · [D]^d) / ([A]^a · [B]^b)"),
                FormulaPreset(title: "pH 定义", formula: "pH = -lg[H⁺]"),
                FormulaPreset(title: "吉布斯自由能", formula: "ΔG = ΔH - TΔS"),
                FormulaPreset(title: "能斯特方程", formula: "E = E° - (RT/nF) ln Q"),
                FormulaPreset(title: "阿伦尼乌斯", formula: "k = A · e^(-E_a / RT)"),
                FormulaPreset(title: "反应速率", formula: "v = Δc / Δt")
            ]
        }
    }

    private var previewText: String {
        let trimmed = formulaInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "∫₀^∞ e^(-x²) dx = √π / 2" }
        return autoPrettifyLaTeX ? AIFormulaExtractor.prettifyLaTeX(trimmed) : trimmed
    }

    private var hasPrettifiableLaTeX: Bool {
        let trimmed = formulaInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return AIFormulaExtractor.prettifyLaTeX(trimmed) != trimmed
    }

    private var canInsert: Bool {
        !formulaInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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

                        Text(previewText)
                            .font(.system(size: CGFloat(selectedFontSize), weight: .medium, design: .serif))
                            .italic()
                            .foregroundStyle(isDarkCanvas ? .white : Color(hex: selectedAccentHex))
                            .opacity(canInsert ? 1.0 : 0.42)
                            .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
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

                        // One-tap Math Symbol Strip
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(quickMathSymbols, id: \.self) { sym in
                                    Button {
                                        formulaInput += sym
                                    } label: {
                                        Text(sym)
                                            .font(.callout.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .frame(minWidth: 34, minHeight: 32)
                                            .padding(.horizontal, 6)
                                            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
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
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(preset.title)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                        Text(preset.formula)
                                            .font(.system(size: 14, weight: .medium, design: .serif))
                                            .italic()
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.75)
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
                        let raw = formulaInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !raw.isEmpty else { return }
                        let output = autoPrettifyLaTeX ? AIFormulaExtractor.prettifyLaTeX(raw) : raw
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
