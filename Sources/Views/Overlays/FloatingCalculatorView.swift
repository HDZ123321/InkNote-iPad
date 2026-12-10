import SwiftUI

struct FloatingCalculatorView: View {
    let onRecognizeHandwrittenMath: () async -> (formula: String, result: String?)
    let onInsertToCanvas: (String) -> Void
    let onClose: () -> Void

    @State private var expression: String = ""
    @State private var displayText: String = "0"
    @State private var history: [String] = []
    @State private var showScientific = false
    @State private var showHistory = false
    @State private var isRecognizingAI = false
    @State private var aiHintText: String? = "点一下「AI」，就能识别画布手写算式并计算结果。"
    @State private var positionOffset: CGSize = .zero
    @State private var dragStartOffset: CGSize? = nil
    @State private var isDragging: Bool = false

    private let sciKeys: [[String]] = [
        ["(", ")", "^", "√"],
        ["sin", "cos", "tan", "π"]
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let hint = aiHintText {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("AI 计算器")
                            .font(.caption.bold())
                            .foregroundStyle(.primary)
                        Text(hint)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        withAnimation { aiHintText = nil }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(width: 274)
                .liquidGlassCard(cornerRadius: 18)
            }

            VStack(spacing: 10) {
                // Smooth drag grabber pill
                Capsule()
                    .fill(Color.white.opacity(isDragging ? 0.55 : 0.28))
                    .frame(width: 42, height: 4)
                    .padding(.top, 2)
                    .padding(.bottom, -2)

                // Top control bar (draggable handle in global coordinate space -> zero jitter or ghosting!)
                HStack(spacing: 8) {
                    calcTopPill(icon: "x.squareroot", isActive: showScientific) {
                        withAnimation(.snappy) { showScientific.toggle() }
                    }

                    HStack(spacing: 12) {
                        Button {
                            withAnimation(.snappy) { showHistory.toggle() }
                        } label: {
                            Image(systemName: "clock")
                                .foregroundStyle(showHistory ? .orange : .white)
                        }

                        Button {
                            let textToInsert = expression.isEmpty ? displayText : "\(expression) = \(displayText)"
                            onInsertToCanvas(textToInsert)
                        } label: {
                            Image(systemName: "arrow.left.arrow.right")
                                .foregroundStyle(.white)
                        }
                        .help("插入结果到画布")
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(0.14), in: Capsule())

                    Spacer()

                    HStack(spacing: 10) {
                        Button {
                            runAIMathRecognition()
                        } label: {
                            if isRecognizingAI {
                                ProgressView()
                                    .tint(.orange)
                                    .scaleEffect(0.75)
                            } else {
                                Text("AI")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(Color(red: 1.0, green: 0.72, blue: 0.30))
                            }
                        }

                        Button(action: onClose) {
                            Image(systemName: "xmark")
                                .font(.subheadline.bold())
                                .foregroundStyle(.white)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(0.14), in: Capsule())
                }
                .contentShape(Rectangle())
                .gesture(calculatorDragGesture)

                if showHistory {
                    ScrollView {
                        VStack(alignment: .trailing, spacing: 6) {
                            if history.isEmpty {
                                Text("暂无计算记录")
                                    .font(.caption)
                                    .foregroundStyle(.gray)
                                    .frame(maxWidth: .infinity, alignment: .center)
                                    .padding(.vertical, 12)
                            } else {
                                ForEach(history.reversed(), id: \.self) { entry in
                                    Button {
                                        if let ans = entry.components(separatedBy: " = ").last {
                                            expression = ans
                                            displayText = ans
                                            showHistory = false
                                        }
                                    } label: {
                                        Text(entry)
                                            .font(.caption)
                                            .foregroundStyle(.white.opacity(0.85))
                                            .frame(maxWidth: .infinity, alignment: .trailing)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .frame(height: 82)
                    .padding(.horizontal, 8)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                }

                // Display area
                VStack(alignment: .trailing, spacing: 2) {
                    if !expression.isEmpty {
                        Text(expression)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                    }
                    Text(displayText)
                        .font(.system(size: 40, weight: .semibold, design: .rounded).monospacedDigit())
                        .tracking(-0.8)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.4)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 6)
                .padding(.top, 10)
                .padding(.bottom, 4)
                .contentShape(Rectangle())
                .gesture(calculatorDragGesture)

                // Optional scientific row
                if showScientific {
                    VStack(spacing: 8) {
                        ForEach(sciKeys, id: \.self) { row in
                            HStack(spacing: 8) {
                                ForEach(row, id: \.self) { key in
                                    Button {
                                        appendToken(key)
                                    } label: {
                                        Text(key)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(.white)
                                            .frame(maxWidth: .infinity, minHeight: 34)
                                            .background(Color.white.opacity(0.14), in: Capsule())
                                    }
                                    .buttonStyle(.tactile(0.94))
                                }
                            }
                        }
                    }
                }

                // Standard keypad (matching Prodrafts dark calculator)
                VStack(spacing: 8) {
                    keypadRow(["AC", "+/-", "%", "÷"])
                    keypadRow(["7", "8", "9", "×"])
                    keypadRow(["4", "5", "6", "-"])
                    keypadRow(["1", "2", "3", "+"])
                    keypadRow(["0", ".", "⌫", "="])
                }
            }
            .padding(14)
            .frame(width: 274)
            .darkLiquidGlassCard(cornerRadius: 30)
        }
        .compositingGroup()
        .offset(x: positionOffset.width, y: positionOffset.height)
        .transaction { txn in
            if isDragging { txn.animation = nil }
        }
    }

    private var calculatorDragGesture: some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { value in
                if dragStartOffset == nil {
                    dragStartOffset = positionOffset
                    isDragging = true
                }
                if let start = dragStartOffset {
                    let rawX = start.width + value.translation.width
                    let rawY = start.height + value.translation.height
                    positionOffset = CGSize(
                        width: InkPhysics.rubberBandClamp(rawX, min: -40, max: 960),
                        height: InkPhysics.rubberBandClamp(rawY, min: -80, max: 520)
                    )
                }
            }
            .onEnded { _ in
                dragStartOffset = nil
                isDragging = false
                let clampedX = min(max(positionOffset.width, -20), 920)
                let clampedY = min(max(positionOffset.height, -60), 480)
                if clampedX != positionOffset.width || clampedY != positionOffset.height {
                    withAnimation(InkMotion.momentumSnap) {
                        positionOffset = CGSize(width: clampedX, height: clampedY)
                    }
                }
            }
    }

    private func calcTopPill(icon: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.subheadline.bold())
                .foregroundStyle(isActive ? .orange : .white)
                .frame(width: 34, height: 34)
                .background(Color.white.opacity(0.14), in: Circle())
        }
        .buttonStyle(.liquidGlassPress(scale: 0.92))
    }

    private func keypadRow(_ keys: [String]) -> some View {
        HStack(spacing: 8) {
            ForEach(keys, id: \.self) { key in
                Button {
                    handleKey(key)
                } label: {
                    Group {
                        if key == "⌫" {
                            Image(systemName: "delete.left")
                                .font(.title3.weight(.medium))
                        } else {
                            Text(key)
                                .font(.title3.weight(.semibold))
                        }
                    }
                    .foregroundStyle(foregroundColor(for: key))
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(backgroundColor(for: key), in: Capsule())
                }
                .buttonStyle(.liquidGlassPress(scale: 0.93))
            }
        }
    }

    private func backgroundColor(for key: String) -> Color {
        if key == "=" {
            return Color(red: 0.96, green: 0.45, blue: 0.08)
        }
        if ["÷", "×", "-", "+"].contains(key) {
            return Color(red: 0.34, green: 0.25, blue: 0.16)
        }
        if ["AC", "+/-", "%"].contains(key) {
            return Color(white: 0.28)
        }
        return Color(white: 0.20)
    }

    private func foregroundColor(for key: String) -> Color {
        if ["÷", "×", "-", "+"].contains(key) {
            return Color(red: 1.0, green: 0.65, blue: 0.22)
        }
        return .white
    }

    private func appendToken(_ token: String) {
        if ["sin", "cos", "tan"].contains(token) {
            expression += "\(token)("
        } else {
            expression += token
        }
        displayText = expression
    }

    private func handleKey(_ key: String) {
        let binaryOps: Set<String> = ["+", "-", "×", "÷"]
        switch key {
        case "AC":
            expression = ""
            displayText = "0"
        case "⌫":
            if displayText == "格式错误" {
                expression = ""
                displayText = "0"
            } else if !expression.isEmpty {
                expression.removeLast()
                displayText = expression.isEmpty ? "0" : expression
            }
        case "+/-":
            if expression.hasPrefix("-") {
                expression.removeFirst()
            } else if !expression.isEmpty {
                expression = "-" + expression
            }
            displayText = expression.isEmpty ? "0" : expression
        case "=":
            let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                displayText = "0"
                return
            }
            if let value = MathEvaluator.evaluate(trimmed) {
                let formatted = MathEvaluator.formatNumber(value)
                history.append("\(trimmed) = \(formatted)")
                displayText = formatted
                expression = formatted
            } else {
                displayText = "格式错误"
            }
        default:
            if displayText == "格式错误" {
                expression = ""
            }
            if binaryOps.contains(key), let last = expression.last, binaryOps.contains(String(last)) {
                expression.removeLast()
            }
            expression += key
            displayText = expression
        }
    }

    private func runAIMathRecognition() {
        isRecognizingAI = true
        Task {
            let outcome = await onRecognizeHandwrittenMath()
            await MainActor.run {
                isRecognizingAI = false
                if let res = outcome.result {
                    expression = outcome.formula
                    displayText = res
                    history.append("\(outcome.formula) = \(res)")
                    aiHintText = "已识别手写算式：\(outcome.formula) = \(res)"
                } else if !outcome.formula.isEmpty {
                    expression = outcome.formula
                    displayText = outcome.formula
                    aiHintText = "已识别到内容「\(outcome.formula)」，可微调后按 = 计算。"
                } else {
                    aiHintText = "未在画布中检测到手写算式，请先在画布写下例如 125×48 后再点 AI。"
                }
            }
        }
    }
}
