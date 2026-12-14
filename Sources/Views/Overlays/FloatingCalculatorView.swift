import SwiftUI

struct FloatingCalculatorView: View {
    var containerSize: CGSize = CGSize(width: 1194, height: 834)
    let onRecognizeHandwrittenMath: () async -> (formula: String, result: String?)
    let onInsertToCanvas: (String) -> Void
    let onClose: () -> Void

    private struct CalcHistoryEntry: Identifiable {
        let id = UUID()
        let formula: String
        let result: String
        var displayLine: String { "\(formula) = \(result)" }
    }

    private let cardWidth: CGFloat = 274

    @State private var expression: String = ""
    @State private var displayText: String = "0"
    @State private var lastEvaluatedFormula: String? = nil
    @State private var isErrorDisplay: Bool = false
    @State private var justEvaluated: Bool = false
    @State private var history: [CalcHistoryEntry] = []
    @State private var showScientific = false
    @State private var showHistory = false
    @State private var isRecognizingAI = false
    @State private var recognitionTask: Task<Void, Never>? = nil
    @State private var aiHintText: String? = "点一下「AI」，就能识别画布手写算式并计算结果。"
    @State private var positionOffset: CGSize = .zero
    @State private var dragStartOffset: CGSize? = nil
    @State private var isDragging: Bool = false
    @GestureState private var isDragGestureActive: Bool = false

    private var dragBounds: (minX: CGFloat, maxX: CGFloat, minY: CGFloat, maxY: CGFloat) {
        // FloatingCalculatorView is inset at leading: 22, top: 84 in CanvasWorkspaceView
        let safeW = max(containerSize.width, 360)
        let safeH = max(containerSize.height, 480)
        var estimatedH: CGFloat = 415
        if aiHintText != nil { estimatedH += 64 }
        if showHistory { estimatedH += 92 }
        if showScientific { estimatedH += 84 }
        let clampedEstH = min(estimatedH, safeH - 120)
        let minX: CGFloat = -14
        let maxX: CGFloat = max(minX, safeW - cardWidth - 36)
        let minY: CGFloat = -68
        let maxY: CGFloat = max(minY, safeH - clampedEstH - 96)
        return (minX, maxX, minY, maxY)
    }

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
                // Dedicated top drag grabber strip (keeps buttons completely free of drag gesture interception!)
                ZStack {
                    Color.clear
                    Capsule()
                        .fill(Color.white.opacity(isDragging ? 0.55 : 0.28))
                        .frame(width: 42, height: 4)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 16)
                .contentShape(Rectangle())
                .gesture(calculatorDragGesture)
                .padding(.bottom, -4)

                // Top control bar (drag only on the middle empty spacer; buttons stay crisp & unintercepted)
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
                            let textToInsert: String
                            if justEvaluated, let formula = lastEvaluatedFormula, !formula.isEmpty, formula != displayText {
                                textToInsert = "\(formula) = \(displayText)"
                            } else if !expression.isEmpty && expression != displayText && !isErrorDisplay {
                                textToInsert = "\(expression) = \(displayText)"
                            } else {
                                textToInsert = displayText
                            }
                            onInsertToCanvas(textToInsert)
                        } label: {
                            Image(systemName: "arrow.left.arrow.right")
                                .foregroundStyle(.white)
                        }
                        .disabled(isErrorDisplay)
                        .opacity(isErrorDisplay ? 0.4 : 1.0)
                        .help("插入结果到画布")
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(0.14), in: Capsule())

                    Color.clear
                        .frame(maxWidth: .infinity)
                        .frame(height: 32)
                        .contentShape(Rectangle())
                        .gesture(calculatorDragGesture)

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
                        .disabled(isRecognizingAI)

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
                                ForEach(history.reversed()) { entry in
                                    Button {
                                        expression = entry.result
                                        displayText = entry.result
                                        lastEvaluatedFormula = entry.formula
                                        isErrorDisplay = false
                                        justEvaluated = true
                                        showHistory = false
                                    } label: {
                                        Text(entry.displayLine)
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
                                    .buttonStyle(.liquidGlassPress(material: .tinted))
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
            .frame(width: cardWidth)
            .darkLiquidGlassCard(cornerRadius: 30)
        }
        .offset(x: positionOffset.width, y: positionOffset.height)
        .transaction { txn in
            if isDragging { txn.animation = nil }
        }
        .onAppear {
            clampOffsetToBounds(animated: false)
        }
        .onChange(of: containerSize) { _, _ in
            clampOffsetToBounds(animated: false)
        }
        .onChange(of: showScientific) { _, _ in
            clampOffsetToBounds(animated: true)
        }
        .onChange(of: showHistory) { _, _ in
            clampOffsetToBounds(animated: true)
        }
        .onChange(of: aiHintText) { _, _ in
            clampOffsetToBounds(animated: true)
        }
        .onChange(of: isDragGestureActive) { _, active in
            if !active && isDragging {
                finishCalculatorDrag()
            }
        }
        .onDisappear {
            recognitionTask?.cancel()
            recognitionTask = nil
            isRecognizingAI = false
        }
    }

    private var calculatorDragGesture: some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .updating($isDragGestureActive) { _, state, _ in
                state = true
            }
            .onChanged { value in
                if dragStartOffset == nil {
                    dragStartOffset = positionOffset
                    isDragging = true
                }
                if let start = dragStartOffset {
                    let b = dragBounds
                    let rawX = start.width + value.translation.width
                    let rawY = start.height + value.translation.height
                    positionOffset = CGSize(
                        width: InkPhysics.rubberBandClamp(rawX, min: b.minX - 20, max: b.maxX + 20),
                        height: InkPhysics.rubberBandClamp(rawY, min: b.minY - 20, max: b.maxY + 20)
                    )
                }
            }
            .onEnded { _ in
                finishCalculatorDrag()
            }
    }

    private func finishCalculatorDrag() {
        dragStartOffset = nil
        isDragging = false
        clampOffsetToBounds(animated: true)
    }

    private func clampOffsetToBounds(animated: Bool) {
        let b = dragBounds
        let clampedX = min(max(positionOffset.width, b.minX), b.maxX)
        let clampedY = min(max(positionOffset.height, b.minY), b.maxY)
        if clampedX != positionOffset.width || clampedY != positionOffset.height {
            if animated {
                withAnimation(InkMotion.momentumSnap) {
                    positionOffset = CGSize(width: clampedX, height: clampedY)
                }
            } else {
                positionOffset = CGSize(width: clampedX, height: clampedY)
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
        .buttonStyle(.liquidGlassPress(material: .tinted))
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
                .buttonStyle(.liquidGlassPress(material: .tinted))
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

    private func appendHistory(formula: String, result: String) {
        history.append(CalcHistoryEntry(formula: formula, result: result))
        if history.count > 50 {
            history.removeFirst(history.count - 50)
        }
    }

    private func appendToken(_ token: String) {
        if isErrorDisplay {
            expression = ""
            isErrorDisplay = false
            justEvaluated = false
            lastEvaluatedFormula = nil
        }

        if token == "^" {
            if justEvaluated {
                if expression != displayText {
                    expression = displayText
                }
                justEvaluated = false
                lastEvaluatedFormula = nil
            }
            if expression.isEmpty {
                expression = "0"
            }
            expression += "^"
            displayText = expression
            return
        }

        if justEvaluated && ["sin", "cos", "tan", "(", "π", "√"].contains(token) {
            expression = ""
            lastEvaluatedFormula = nil
        }
        justEvaluated = false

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
            lastEvaluatedFormula = nil
            isErrorDisplay = false
            justEvaluated = false
        case "⌫":
            justEvaluated = false
            lastEvaluatedFormula = nil
            if isErrorDisplay {
                expression = ""
                displayText = "0"
                isErrorDisplay = false
            } else if !expression.isEmpty {
                expression.removeLast()
                displayText = expression.isEmpty ? "0" : expression
            }
        case "+/-":
            toggleSign()
        case "=":
            let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                displayText = "0"
                isErrorDisplay = false
                justEvaluated = false
                lastEvaluatedFormula = nil
                return
            }
            let evalResult = MathEvaluator.evaluateDetailed(trimmed)
            switch evalResult {
            case .value(let value):
                let formatted = MathEvaluator.formatNumber(value)
                appendHistory(formula: trimmed, result: formatted)
                lastEvaluatedFormula = trimmed
                displayText = formatted
                expression = formatted
                isErrorDisplay = false
                justEvaluated = true
            default:
                displayText = evalResult.errorMessage ?? "格式错误"
                isErrorDisplay = true
                justEvaluated = false
                lastEvaluatedFormula = nil
            }
        default:
            if isErrorDisplay {
                expression = ""
                isErrorDisplay = false
                justEvaluated = false
                lastEvaluatedFormula = nil
            }

            let isContinuationOp = binaryOps.contains(key) || key == "%"
            if justEvaluated {
                if isContinuationOp {
                    if expression != displayText {
                        expression = displayText
                    }
                } else {
                    expression = ""
                }
                justEvaluated = false
                lastEvaluatedFormula = nil
            }

            if binaryOps.contains(key), let last = expression.last, binaryOps.contains(String(last)) {
                expression.removeLast()
            }

            if key == "." && expression.isEmpty {
                expression = "0."
            } else {
                expression += key
            }
            displayText = expression
        }
    }

    private func toggleSign() {
        guard !isErrorDisplay else { return }
        if justEvaluated && expression != displayText {
            expression = displayText
        }
        guard !expression.isEmpty && expression != "0" else { return }

        // 1. Single number (with optional leading '-') -> toggle leading '-'
        if expression.range(of: #"^-?[0-9]*\.?[0-9]+$"#, options: .regularExpression) != nil {
            if expression.hasPrefix("-") {
                expression.removeFirst()
            } else {
                expression = "-" + expression
            }
            displayText = expression.isEmpty ? "0" : expression
            justEvaluated = false
            lastEvaluatedFormula = nil
            return
        }

        // 2. Ends with parenthesized negative number "(-N)" -> unwrap to "N"
        if let negRange = expression.range(of: #"\(-([0-9]*\.?[0-9]+)\)$"#, options: .regularExpression) {
            let inner = String(expression[negRange])
                .dropFirst(2) // drop "(-"
                .dropLast(1)  // drop ")"
            expression.replaceSubrange(negRange, with: inner)
            displayText = expression
            justEvaluated = false
            lastEvaluatedFormula = nil
            return
        }

        // 3. Ends with positive trailing number "N" -> wrap as "(-N)"
        if let numRange = expression.range(of: #"([0-9]*\.?[0-9]+)$"#, options: .regularExpression) {
            let num = String(expression[numRange])
            expression.replaceSubrange(numRange, with: "(-\(num))")
            displayText = expression
            justEvaluated = false
            lastEvaluatedFormula = nil
        }
    }

    private func runAIMathRecognition() {
        guard !isRecognizingAI else { return }
        isRecognizingAI = true
        recognitionTask?.cancel()
        recognitionTask = Task { @MainActor in
            let outcome = await onRecognizeHandwrittenMath()
            guard !Task.isCancelled else {
                isRecognizingAI = false
                return
            }
            isRecognizingAI = false
            isErrorDisplay = false
            if let res = outcome.result {
                expression = outcome.formula
                displayText = res
                lastEvaluatedFormula = outcome.formula
                justEvaluated = true
                appendHistory(formula: outcome.formula, result: res)
                aiHintText = "已识别手写算式：\(outcome.formula) = \(res)"
            } else if !outcome.formula.isEmpty {
                expression = outcome.formula
                displayText = outcome.formula
                lastEvaluatedFormula = nil
                justEvaluated = false
                aiHintText = "已识别到内容「\(outcome.formula)」，可微调后按 = 计算。"
            } else {
                aiHintText = "未在画布中检测到手写算式，请先在画布写下例如 125×48 后再点 AI。"
            }
        }
    }
}
