import SwiftUI
import UIKit

// MARK: - Structured AI Study Card Export Payload (1-Tap Single or Full Deck to Canvas)

struct AIStudyCardPayload: Identifiable, Hashable {
    let id = UUID()
    let title: String
    let body: String
    let accentHex: String
    let iconName: String
    let stickyTintHex: String
}

// MARK: - InkNote Structured Visual Learning Card Renderer (Shared by Doubao Web Backend & API Assistant)

struct AIVisualResponseView: View {
    let rawText: String
    let isStreaming: Bool
    var onInsertFormula: ((String) -> Void)? = nil
    var onInsertTable: ((String, [[String]]) -> Void)? = nil
    var onInsertStudyCard: ((AIStudyCardPayload) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @State private var showPlainMarkdown: Bool = false
    @State private var revealedFlashcardIndices: Set<Int> = []
    @State private var copiedCodeKey: String? = nil
    @State private var copiedFormulaKey: String? = nil

    private var inlineMathInk: Color {
        colorScheme == .dark
            ? Color(red: 0.62, green: 0.72, blue: 1.0)
            : Color(red: 0.14, green: 0.20, blue: 0.56)
    }

    /// Fast O(N) heading prefix scan (avoids full Markdown/Math AST rebuild on every streaming token!).
    static func hasStructuredCards(_ rawText: String) -> Bool {
        var inCode = false
        for rawLine in rawText.split(separator: "\n", omittingEmptySubsequences: true) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inCode.toggle()
                continue
            }
            guard !inCode else { continue }
            if (trimmed.hasPrefix("## ") && trimmed.count > 3) || (trimmed.hasPrefix("# ") && trimmed.count > 2) {
                return true
            }
            if trimmed.hasPrefix("### ") && trimmed.count > 4 {
                let sub = String(trimmed.dropFirst(4)).trimmingCharacters(in: .whitespaces)
                if SectionTheme.detect(from: sub) != .general {
                    return true
                }
            }
        }
        return false
    }

    private enum SectionTheme {
        case problem
        case idea
        case steps
        case formula
        case conclusion
        case pitfall
        case comparison
        case flashcards
        case general

        static func detect(from heading: String) -> SectionTheme {
            let h = heading.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if h.contains("易错") || h.contains("提醒") || h.contains("注意") || h.contains("避坑") || h.contains("陷阱") || h.contains("警示") {
                return .pitfall
            }
            if h.contains("结论") || h.contains("答案") || h.contains("最终") || h.contains("要点") || h.contains("总结") || h.contains("小结") {
                return .conclusion
            }
            if h.contains("公式") || h.contains("定理") || h.contains("方程") || h.contains("法则") {
                return .formula
            }
            if h.contains("步骤") || h.contains("推导") || h.contains("解答") || h.contains("详解") || h.contains("证明") || h.contains("过程") || h.contains("计算") {
                return .steps
            }
            if h.contains("思路") || h.contains("拆解") || h.contains("分析") || h.contains("原理") || h.contains("方法") || h.contains("策略") {
                return .idea
            }
            if h.contains("对比") || h.contains("区别") || h.contains("异同") || h.contains("表格") || h.contains("比较") {
                return .comparison
            }
            if h.contains("闪卡") || h.contains("抽背") || h.contains("自测") || h.contains("问答") {
                return .flashcards
            }
            if h.contains("题目") || h.contains("识别") || h.contains("已知") || h.contains("概念") || h.contains("定义") || h.contains("题意") {
                return .problem
            }
            return .general
        }

        var icon: String {
            switch self {
            case .problem: return "doc.text.magnifyingglass"
            case .idea: return "lightbulb.fill"
            case .steps: return "list.number"
            case .formula: return "function"
            case .conclusion: return "checkmark.seal.fill"
            case .pitfall: return "exclamationmark.triangle.fill"
            case .comparison: return "tablecells.fill"
            case .flashcards: return "rectangle.on.rectangle.angled"
            case .general: return "bookmark.fill"
            }
        }

        var accent: Color {
            switch self {
            case .problem: return .blue
            case .idea: return .indigo
            case .steps: return .purple
            case .formula: return .indigo
            case .conclusion: return .green
            case .pitfall: return .orange
            case .comparison: return .teal
            case .flashcards: return .purple
            case .general: return .accentColor
            }
        }

        var accentHex: String {
            switch self {
            case .problem: return "#007AFF"
            case .idea: return "#5856D6"
            case .steps: return "#AF52DE"
            case .formula: return "#4F46E5"
            case .conclusion: return "#22A06B"
            case .pitfall: return "#EA7C00"
            case .comparison: return "#0D9488"
            case .flashcards: return "#9333EA"
            case .general: return "#007AFF"
            }
        }

        var stickyTintHex: String {
            switch self {
            case .problem: return "#EFF6FF"
            case .idea: return "#F3F2FF"
            case .steps: return "#FAF2FF"
            case .formula: return "#EEF2FF"
            case .conclusion: return "#ECFDF5"
            case .pitfall: return "#FFF7ED"
            case .comparison: return "#F0FDFA"
            case .flashcards: return "#FAF5FF"
            case .general: return "#F8FAFC"
            }
        }
    }

    private enum RichBlock {
        case subHeading(String)
        case formula(String)
        case table(headers: [String], rows: [[String]])
        case numberedStep(number: Int, text: String)
        case bullet(indent: Int, text: String)
        case callout(String)
        case flashcard(index: Int, question: String, answer: String)
        case code(language: String, code: String)
        case paragraph(String)
    }

    private struct VisualSection {
        let title: String?
        let theme: SectionTheme
        let blocks: [RichBlock]
        let rawBody: String
    }

    /// Extracts all titled structured sections from an AI reply as ready-to-insert color-coded study cards.
    static func extractStudyCards(from markdown: String) -> [AIStudyCardPayload] {
        let sections = parseStructuredSectionsStatic(markdown)
        return sections.compactMap { sec in
            guard let title = sec.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { return nil }
            let cleanBody = sec.rawBody.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanBody.isEmpty else { return nil }
            return AIStudyCardPayload(
                title: title,
                body: cleanBody,
                accentHex: sec.theme.accentHex,
                iconName: sec.theme.icon,
                stickyTintHex: sec.theme.stickyTintHex
            )
        }
    }

    var body: some View {
        let sections = parseStructuredSections(rawText)
        let hasRichStructure = sections.contains(where: { $0.title != nil })
            || sections.flatMap(\.blocks).contains(where: { block in
                switch block {
                case .table, .flashcard, .formula, .numberedStep: return true
                default: return false
                }
            })

        VStack(alignment: .leading, spacing: 8) {
            // Compact view-style toggle pill only when visual cards are active & reply finished
            if hasRichStructure && !isStreaming {
                HStack(spacing: 6) {
                    HStack(spacing: 4) {
                        Image(systemName: showPlainMarkdown ? "doc.plaintext" : "rectangle.3.group.fill")
                            .font(.system(size: 9.5, weight: .bold))
                        Text(showPlainMarkdown ? "原文视图" : "可视化学习卡片")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(Color.indigo.opacity(0.85))

                    Spacer(minLength: 4)

                    Button {
                        withAnimation(.snappy(duration: 0.2)) {
                            showPlainMarkdown.toggle()
                        }
                    } label: {
                        Text(showPlainMarkdown ? "切回卡片" : "看原文")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.bottom, 1)
            }

            if showPlainMarkdown {
                Text(rawText)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                    if let title = section.title {
                        sectionCardView(section: section, title: title)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(section.blocks.enumerated()), id: \.offset) { idx, block in
                                renderBlock(block, accent: .accentColor, keyPrefix: "lead-\(idx)")
                            }
                        }
                    }
                }
            }

            if isStreaming {
                HStack(spacing: 4) {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 6, height: 6)
                    Text("生成中")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 2)
            }
        }
        .textSelection(.enabled)
        .onChange(of: rawText) { _, _ in
            if !revealedFlashcardIndices.isEmpty {
                revealedFlashcardIndices.removeAll()
            }
        }
    }

    // MARK: - Section Card Container

    private func sectionCardView(section: VisualSection, title: String) -> some View {
        let theme = section.theme
        let blocks = section.blocks
        let isConclusion = (theme == .conclusion)
        let cardFill = colorScheme == .dark
            ? theme.accent.opacity(isConclusion ? 0.15 : 0.11)
            : theme.accent.opacity(isConclusion ? 0.095 : 0.068)
        let strokeColor = theme.accent.opacity(
            isConclusion
            ? (colorScheme == .dark ? 0.42 : 0.34)
            : (colorScheme == .dark ? 0.28 : 0.20)
        )

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: theme.icon)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(isConclusion ? Color.white : theme.accent)
                    .frame(width: 21, height: 21)
                    .background(
                        isConclusion
                        ? AnyShapeStyle(theme.accent.gradient)
                        : AnyShapeStyle(theme.accent.opacity(0.15)),
                        in: RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    )

                InlineMathRichTextView(
                    text: title,
                    fontSize: 14.5,
                    baseWeight: .bold,
                    textColor: .primary,
                    mathColor: theme.accent
                )

                if isConclusion {
                    Text("答案")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(theme.accent.opacity(0.15), in: Capsule())
                }

                Spacer(minLength: 4)

                if let onInsertStudyCard, !isStreaming, !section.rawBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button {
                        onInsertStudyCard(
                            AIStudyCardPayload(
                                title: title,
                                body: section.rawBody.trimmingCharacters(in: .whitespacesAndNewlines),
                                accentHex: theme.accentHex,
                                iconName: theme.icon,
                                stickyTintHex: theme.stickyTintHex
                            )
                        )
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "plus.rectangle.on.rectangle")
                                .font(.system(size: 9, weight: .bold))
                            Text("贴画布")
                                .font(.system(size: 10, weight: .bold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 3.5)
                        .background(theme.accent.opacity(0.13), in: Capsule())
                        .fixedSize()
                    }
                    .buttonStyle(.plain)
                    .help("将此学习卡片以对应配色直接贴入画布")
                }
            }

            if !blocks.isEmpty {
                // Precompute step timeline links in O(N) once instead of O(N^2) inside ForEach
                let followingStepMask: [Bool] = {
                    var mask = Array(repeating: false, count: blocks.count)
                    var seenStepAfter = false
                    for idx in stride(from: blocks.count - 1, through: 0, by: -1) {
                        if case .numberedStep = blocks[idx] {
                            mask[idx] = seenStepAfter
                            seenStepAfter = true
                        }
                    }
                    return mask
                }()
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(Array(blocks.enumerated()), id: \.offset) { idx, block in
                        renderBlock(block, accent: theme.accent, keyPrefix: "\(title)-\(idx)", connectStepTimeline: followingStepMask[idx])
                    }
                }
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 11)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(cardFill)
        )
        .overlay(
            HStack(spacing: 0) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(theme.accent.opacity(isConclusion ? 0.92 : 0.78))
                    .frame(width: isConclusion ? 3.5 : 3)
                    .padding(.vertical, 8)
                    .padding(.leading, 4)
                Spacer()
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(strokeColor, lineWidth: isConclusion ? 1.0 : 0.75)
        )
    }

    // MARK: - Individual Block Views

    @ViewBuilder
    private func renderBlock(_ block: RichBlock, accent: Color, keyPrefix: String, connectStepTimeline: Bool = false) -> some View {
        switch block {
        case .subHeading(let text):
            InlineMathRichTextView(
                text: text,
                fontSize: 13,
                baseWeight: .bold,
                textColor: accent,
                mathColor: accent
            )
            .padding(.top, 2)

        case .formula(let latex):
            let mathInk = colorScheme == .dark ? Color(red: 0.68, green: 0.76, blue: 1.0) : Color(red: 0.14, green: 0.18, blue: 0.54)
            HStack(alignment: .center, spacing: 6) {
                ScrollView(.horizontal, showsIndicators: true) {
                    NativeMathFormulaView(
                        formula: latex,
                        fontSize: 17.5,
                        textColor: mathInk
                    )
                    .padding(.vertical, 4)
                    .padding(.trailing, 8)
                }

                if !isStreaming {
                    HStack(spacing: 4) {
                        Button {
                            UIPasteboard.general.string = latex
                            copiedFormulaKey = keyPrefix
                            Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 1_400_000_000)
                                if copiedFormulaKey == keyPrefix { copiedFormulaKey = nil }
                            }
                        } label: {
                            Image(systemName: copiedFormulaKey == keyPrefix ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(copiedFormulaKey == keyPrefix ? Color.green : Color.secondary)
                                .frame(width: 24, height: 24)
                                .background(Color.primary.opacity(0.06), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help("复制此公式 LaTeX")

                        if let onInsertFormula {
                            Button {
                                onInsertFormula(latex)
                            } label: {
                                Image(systemName: "plus.rectangle.on.rectangle")
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundStyle(Color.indigo)
                                    .frame(width: 24, height: 24)
                                    .background(Color.indigo.opacity(0.14), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .help("将此矢量公式插入为画布公式卡片")
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(colorScheme == .dark ? Color.indigo.opacity(0.16) : Color.white.opacity(0.88))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.indigo.opacity(0.24), lineWidth: 0.85)
            )

        case .table(let headers, let rows):
            visualTableView(headers: headers, rows: rows)

        case .numberedStep(let number, let text):
            HStack(alignment: .top, spacing: 8) {
                Text("\(number)")
                    .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(accent.gradient, in: Circle())
                    .padding(.top, 1)

                InlineMathRichTextView(
                    text: text,
                    fontSize: 14.5,
                    textColor: .primary,
                    mathColor: inlineMathInk
                )
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(alignment: .topLeading) {
                if connectStepTimeline {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(accent.opacity(0.24))
                        .frame(width: 1.5)
                        .padding(.leading, 9.25)
                        .padding(.top, 23)
                        .padding(.bottom, -5)
                }
            }
            .padding(.vertical, 1)

        case .bullet(let indent, let text):
            HStack(alignment: .top, spacing: 6) {
                Circle()
                    .fill(indent == 0 ? accent : accent.opacity(0.55))
                    .frame(width: indent == 0 ? 5.5 : 4.5, height: indent == 0 ? 5.5 : 4.5)
                    .padding(.top, 7.5)

                InlineMathRichTextView(
                    text: text,
                    fontSize: indent == 0 ? 14.5 : 13,
                    textColor: indent == 0 ? .primary : .secondary,
                    mathColor: inlineMathInk
                )
            }
            .padding(.leading, CGFloat(min(indent, 3)) * 12)

        case .callout(let text):
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(accent.opacity(0.65))
                    .frame(width: 3)
                InlineMathRichTextView(
                    text: text,
                    fontSize: 13,
                    textColor: .secondary,
                    mathColor: inlineMathInk
                )
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

        case .flashcard(let idx, let question, let answer):
            let isRevealed = revealedFlashcardIndices.contains(idx)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 6) {
                    Text("Q\(idx + 1)")
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.purple.gradient, in: Capsule())

                    InlineMathRichTextView(
                        text: question,
                        fontSize: 14.5,
                        baseWeight: .semibold,
                        textColor: .primary,
                        mathColor: inlineMathInk
                    )

                    Spacer(minLength: 4)

                    Image(systemName: isRevealed ? "eye.fill" : "eye.slash")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.purple)
                }

                if isRevealed {
                    Divider().opacity(0.35)
                    HStack(alignment: .top, spacing: 6) {
                        Text("答")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.green.opacity(0.14), in: Capsule())

                        InlineMathRichTextView(
                            text: answer,
                            fontSize: 14.5,
                            textColor: .primary,
                            mathColor: inlineMathInk
                        )
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                } else {
                    Text("轻触此卡揭晓答案")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(colorScheme == .dark ? Color.purple.opacity(0.14) : Color.white.opacity(0.75))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.purple.opacity(0.24), lineWidth: 0.8)
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .onTapGesture {
                withAnimation(.snappy(duration: 0.22)) {
                    if isRevealed {
                        revealedFlashcardIndices.remove(idx)
                    } else {
                        revealedFlashcardIndices.insert(idx)
                    }
                }
            }

        case .code(let lang, let code):
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(lang.isEmpty ? "CODE" : lang.uppercased())
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        UIPasteboard.general.string = code
                        copiedCodeKey = keyPrefix
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 1_400_000_000)
                            if copiedCodeKey == keyPrefix { copiedCodeKey = nil }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: copiedCodeKey == keyPrefix ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(copiedCodeKey == keyPrefix ? "已复制" : "复制")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(code)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                }
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

        case .paragraph(let text):
            InlineMathRichTextView(
                text: text,
                fontSize: 14.5,
                textColor: .primary,
                mathColor: inlineMathInk
            )
        }
    }

    private func visualTableView(headers: [String], rows: [[String]]) -> some View {
        let colCount = max(headers.count, rows.map(\.count).max() ?? 0)
        return VStack(alignment: .leading, spacing: 4) {
            if let onInsertTable, !isStreaming {
                HStack {
                    Text("对比表格 · \(rows.count) 行")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.teal)
                    Spacer()
                    Button {
                        let allRows = [headers] + rows
                        onInsertTable("AI 对比表格", allRows)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "plus.rectangle.on.rectangle")
                                .font(.system(size: 9.5, weight: .bold))
                            Text("转画布表格")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .foregroundStyle(.teal)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.teal.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                    // Header row
                    GridRow {
                        ForEach(0..<colCount, id: \.self) { c in
                            let cellText = c < headers.count ? headers[c] : ""
                            InlineMathRichTextView(
                                text: cellText,
                                fontSize: 12,
                                baseWeight: .bold,
                                textColor: .primary,
                                mathColor: inlineMathInk
                            )
                            .frame(minWidth: 78, maxWidth: 180, alignment: .leading)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 7)
                        }
                    }
                    .background(Color.teal.opacity(colorScheme == .dark ? 0.22 : 0.14))

                    ForEach(Array(rows.enumerated()), id: \.offset) { rIdx, row in
                        Divider().opacity(0.35).gridCellUnsizedAxes(.horizontal)
                        GridRow {
                            ForEach(0..<colCount, id: \.self) { c in
                                let cellText = c < row.count ? row[c] : ""
                                InlineMathRichTextView(
                                    text: cellText,
                                    fontSize: 12,
                                    textColor: .primary,
                                    mathColor: inlineMathInk
                                )
                                .frame(minWidth: 78, maxWidth: 180, alignment: .leading)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 7)
                            }
                        }
                        .background(rIdx.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(0.03))
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.teal.opacity(0.26), lineWidth: 0.8)
            )
        }
    }

    // MARK: - Standalone Single-Line Formula Detection

    /// Promotes a standalone single-line `$...$`, `\(...\)`, or `\[...\]` line (even when optionally wrapped in `**...**`)
    /// directly into a dedicated vector `.formula` block instead of degrading it into plain prose.
    private static func extractStandaloneSingleLineFormula(_ rawTrimmed: String) -> String? {
        var t = rawTrimmed.trimmingCharacters(in: .whitespaces)
        // Strip a single trailing sentence punctuation (e.g. `$$x = 2$$。` or `$y=1$，`)
        if let last = t.last, ["。", "，", "；", ".", ",", ";"].contains(last), t.count > 4 {
            let withoutPunct = String(t.dropLast()).trimmingCharacters(in: .whitespaces)
            if withoutPunct.hasSuffix("$$") || withoutPunct.hasSuffix("\\]") || withoutPunct.hasSuffix("\\)") || withoutPunct.hasSuffix("$") {
                t = withoutPunct
            }
        }
        if t.hasPrefix("**") && t.hasSuffix("**") && t.count > 4 {
            t = String(t.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
        }
        if t.hasPrefix("$$") && t.hasSuffix("$$") && t.count > 4 {
            let inner = String(t.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
            return (!inner.isEmpty && !inner.contains("$$")) ? inner : nil
        }
        if t.hasPrefix("\\[") && t.hasSuffix("\\]") && t.count > 4 {
            let inner = String(t.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
            return (!inner.isEmpty && !inner.contains("\\[") && !inner.contains("\\]")) ? inner : nil
        }
        if t.hasPrefix("\\(") && t.hasSuffix("\\)") && t.count > 4 {
            let inner = String(t.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
            return (!inner.isEmpty && !inner.contains("\\(")) ? inner : nil
        }
        if t.hasPrefix("$") && t.hasSuffix("$") && t.count > 2 {
            let inner = String(t.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
            // Ensure this line is genuinely a SINGLE formula (no inner `$` splitting prose between two inline formulas)
            if !inner.isEmpty && !inner.contains("$") {
                return inner
            }
        }
        return nil
    }

    // MARK: - Structured Section & Rich Block Parser

    private static let numberedStepRegex = try? NSRegularExpression(pattern: #"^(\d{1,2})[\.、\)]\s+(.+)$"#)

    private func parseStructuredSections(_ input: String) -> [VisualSection] {
        Self.parseStructuredSectionsStatic(input, isStreaming: isStreaming)
    }

    private static func parseStructuredSectionsStatic(_ input: String, isStreaming: Bool = false) -> [VisualSection] {
        let lines = input.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var sections: [VisualSection] = []
        var currentTitle: String? = nil
        var currentBlocks: [RichBlock] = []
        var sectionBodyStart = 0
        var paraBuffer: [String] = []
        var inCode = false
        var codeLang = ""
        var codeLines: [String] = []
        var inMathBlock = false
        var mathLines: [String] = []
        var flashcardCounter = 0

        func flushPara() {
            guard !paraBuffer.isEmpty else { return }
            currentBlocks.append(.paragraph(paraBuffer.joined(separator: "\n")))
            paraBuffer.removeAll()
        }

        func flushSection(upTo endLine: Int) {
            flushPara()
            if currentTitle != nil || !currentBlocks.isEmpty {
                let theme = currentTitle.map(SectionTheme.detect(from:)) ?? .general
                let rawBody = (sectionBodyStart < endLine && endLine <= lines.count)
                    ? lines[sectionBodyStart..<endLine].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    : ""
                sections.append(VisualSection(title: currentTitle, theme: theme, blocks: currentBlocks, rawBody: rawBody))
            }
            currentTitle = nil
            currentBlocks.removeAll()
        }

        func parsePipeRow(_ line: String) -> [String]? {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.contains("|") else { return nil }
            var body = t
            if body.hasPrefix("|") { body.removeFirst() }
            if body.hasSuffix("|") && !body.hasSuffix("\\|") { body.removeLast() }
            // Split on unescaped pipes OUTSIDE `$...$`, `$$...$$`, and `\(...\)` math spans so $|x|$ and \(a|b\) stay intact
            var cells: [String] = []
            var cur = ""
            var inDollarMath = false
            var inDoubleDollarMath = false
            var inParenMath = false
            let chars = Array(body)
            var idx = 0
            while idx < chars.count {
                let c = chars[idx]
                if c == "\\" && idx + 1 < chars.count {
                    let next = chars[idx + 1]
                    if next == "|" {
                        cur.append("|")
                        idx += 2
                        continue
                    }
                    if next == "$" {
                        cur.append("\\$")
                        idx += 2
                        continue
                    }
                    if next == "(" && !inDollarMath && !inDoubleDollarMath {
                        inParenMath = true
                        cur.append("\\(")
                        idx += 2
                        continue
                    }
                    if next == ")" && inParenMath {
                        inParenMath = false
                        cur.append("\\)")
                        idx += 2
                        continue
                    }
                }
                if c == "$" && !inParenMath {
                    if idx + 1 < chars.count && chars[idx + 1] == "$" && !inDollarMath {
                        inDoubleDollarMath.toggle()
                        cur.append("$$")
                        idx += 2
                        continue
                    }
                    if !inDoubleDollarMath {
                        inDollarMath.toggle()
                        cur.append(c)
                        idx += 1
                        continue
                    }
                }
                if c == "|" && !inDollarMath && !inDoubleDollarMath && !inParenMath {
                    cells.append(cur.trimmingCharacters(in: .whitespaces))
                    cur = ""
                    idx += 1
                    continue
                }
                cur.append(c)
                idx += 1
            }
            cells.append(cur.trimmingCharacters(in: .whitespaces))
            return cells.count >= 2 ? cells : nil
        }

        func isTableSeparator(_ line: String) -> Bool {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.contains("|") && t.contains("-") else { return false }
            let stripped = t.replacingOccurrences(of: "|", with: "")
                .replacingOccurrences(of: "-", with: "")
                .replacingOccurrences(of: ":", with: "")
                .replacingOccurrences(of: " ", with: "")
            return stripped.isEmpty
        }

        var i = 0
        while i < lines.count {
            let rawLine = lines[i]
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)

            if inCode {
                if trimmed.hasPrefix("```") {
                    currentBlocks.append(.code(language: codeLang, code: codeLines.joined(separator: "\n")))
                    codeLines.removeAll()
                    codeLang = ""
                    inCode = false
                } else {
                    codeLines.append(rawLine)
                }
                i += 1
                continue
            }

            if inMathBlock {
                // Strip a single trailing CJK/ASCII punctuation so `$$。` or `\]，` closes cleanly instead of swallowing the rest of the reply!
                let trimmedClosing: String = {
                    if let last = trimmed.last, ["。", "，", "；", ".", ",", ";"].contains(last), trimmed.count > 2 {
                        let stripped = String(trimmed.dropLast()).trimmingCharacters(in: .whitespaces)
                        if stripped.hasSuffix("$$") || stripped.hasSuffix("\\]") {
                            return stripped
                        }
                    }
                    return trimmed
                }()
                if trimmedClosing == "$$" || trimmedClosing == "\\]" {
                    let body = mathLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !body.isEmpty { currentBlocks.append(.formula(body)) }
                    mathLines.removeAll()
                    inMathBlock = false
                } else if trimmedClosing.hasSuffix("$$") && trimmedClosing.count > 2 {
                    let beforeClose = String(trimmedClosing.dropLast(2)).trimmingCharacters(in: .whitespaces)
                    if !beforeClose.isEmpty { mathLines.append(beforeClose) }
                    let body = mathLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !body.isEmpty { currentBlocks.append(.formula(body)) }
                    mathLines.removeAll()
                    inMathBlock = false
                } else if trimmedClosing.hasSuffix("\\]") && trimmedClosing.count > 2 {
                    let beforeClose = String(trimmedClosing.dropLast(2)).trimmingCharacters(in: .whitespaces)
                    if !beforeClose.isEmpty { mathLines.append(beforeClose) }
                    let body = mathLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !body.isEmpty { currentBlocks.append(.formula(body)) }
                    mathLines.removeAll()
                    inMathBlock = false
                } else {
                    mathLines.append(rawLine)
                }
                i += 1
                continue
            }

            if trimmed.hasPrefix("```") {
                flushPara()
                inCode = true
                codeLang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                i += 1
                continue
            }

            if let standaloneFormula = extractStandaloneSingleLineFormula(trimmed) {
                flushPara()
                currentBlocks.append(.formula(standaloneFormula))
                i += 1
                continue
            }

            if trimmed == "$$" || trimmed == "\\[" {
                flushPara()
                inMathBlock = true
                i += 1
                continue
            }

            // Support opening `$$\begin{aligned}...` or `\[\begin{cases}...` with inline content on the opening line
            if (trimmed.hasPrefix("$$") && !trimmed.dropFirst(2).contains("$$"))
                || (trimmed.hasPrefix("\\[") && !trimmed.contains("\\]")) {
                flushPara()
                inMathBlock = true
                let firstContent = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if !firstContent.isEmpty {
                    mathLines.append(firstContent)
                }
                i += 1
                continue
            }

            // Support bare `\begin{aligned|cases|pmatrix|...}...\end{...}` blocks even without outer `$$`
            let bareMathEnvs = ["aligned", "align", "align*", "cases", "dcases", "rcases", "pmatrix", "bmatrix", "Bmatrix", "vmatrix", "Vmatrix", "gather", "gathered", "split", "array"]
            if trimmed.hasPrefix("\\begin{"),
               let matchedEnv = bareMathEnvs.first(where: { trimmed.hasPrefix("\\begin{\($0)}") }) {
                let endTag = "\\end{\(matchedEnv)}"
                flushPara()
                if trimmed.contains(endTag) {
                    currentBlocks.append(.formula(trimmed))
                    i += 1
                    continue
                }
                var envLines = [rawLine]
                var j = i + 1
                while j < lines.count {
                    envLines.append(lines[j])
                    if lines[j].contains(endTag) {
                        j += 1
                        break
                    }
                    j += 1
                }
                currentBlocks.append(.formula(envLines.joined(separator: "\n")))
                i = j
                continue
            }

            if trimmed.isEmpty {
                flushPara()
                i += 1
                continue
            }

            // Markdown Section Heading (# or ## starts a visual card!)
            if trimmed.hasPrefix("## ") {
                flushSection(upTo: i)
                currentTitle = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                sectionBodyStart = i + 1
                i += 1
                continue
            }
            if trimmed.hasPrefix("# ") {
                flushSection(upTo: i)
                currentTitle = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                sectionBodyStart = i + 1
                i += 1
                continue
            }
            if trimmed.hasPrefix("### ") {
                flushPara()
                let sub = String(trimmed.dropFirst(4)).trimmingCharacters(in: .whitespaces)
                // If no section card yet and subheading matches a known semantic card, promote it to a card!
                if currentTitle == nil && SectionTheme.detect(from: sub) != .general {
                    flushSection(upTo: i)
                    currentTitle = sub
                    sectionBodyStart = i + 1
                } else {
                    currentBlocks.append(.subHeading(sub))
                }
                i += 1
                continue
            }

            // Markdown Table (consecutive pipe rows)
            if let headerCells = parsePipeRow(trimmed), i + 1 < lines.count {
                let nextTrim = lines[i + 1].trimmingCharacters(in: .whitespaces)
                if isTableSeparator(nextTrim) || parsePipeRow(nextTrim) != nil {
                    flushPara()
                    var bodyRows: [[String]] = []
                    var j = isTableSeparator(nextTrim) ? (i + 2) : (i + 1)
                    while j < lines.count {
                        let rTrim = lines[j].trimmingCharacters(in: .whitespaces)
                        if isTableSeparator(rTrim) {
                            j += 1
                            continue
                        }
                        if let cells = parsePipeRow(rTrim) {
                            bodyRows.append(cells)
                            j += 1
                        } else {
                            break
                        }
                    }
                    if !bodyRows.isEmpty {
                        currentBlocks.append(.table(headers: headerCells, rows: bodyRows))
                        i = j
                        continue
                    }
                }
            }

            // Inline Q:/A: OR 正面:/背面: OR 问:/答: Flashcard pair (tolerates `- **Q:**`, `1. **问：**`, etc.)
            func stripFlashcardDecoration(_ s: String) -> String {
                var clean = s.trimmingCharacters(in: .whitespaces)
                if clean.hasPrefix("- ") || clean.hasPrefix("* ") || clean.hasPrefix("• ") {
                    clean = String(clean.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                } else if let m = Self.numberedStepRegex?.firstMatch(in: clean, range: NSRange(location: 0, length: (clean as NSString).length)),
                          m.numberOfRanges >= 3 {
                    clean = (clean as NSString).substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
                }
                if clean.hasPrefix("**") {
                    clean = String(clean.dropFirst(2))
                    if let closeRange = clean.range(of: "**") {
                        clean.removeSubrange(closeRange)
                    }
                    clean = clean.trimmingCharacters(in: .whitespaces)
                }
                return clean
            }
            func extractPrefixBody(_ s: String, prefixes: [String]) -> String? {
                let norm = stripFlashcardDecoration(s)
                for p in prefixes {
                    if norm.hasPrefix(p) {
                        return String(norm.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
                    }
                }
                return nil
            }
            let qPrefixes = ["Q:", "Q：", "正面:", "正面：", "问:", "问：", "问题:", "问题："]
            let aPrefixes = ["A:", "A：", "背面:", "背面：", "答:", "答：", "答案:", "答案："]
            if let qFirst = extractPrefixBody(trimmed, prefixes: qPrefixes), i + 1 < lines.count {
                var qLines = [qFirst]
                var nextIdx = i + 1
                while nextIdx < lines.count {
                    let probe = lines[nextIdx].trimmingCharacters(in: .whitespaces)
                    if extractPrefixBody(probe, prefixes: aPrefixes) != nil
                        || extractPrefixBody(probe, prefixes: qPrefixes) != nil
                        || probe.hasPrefix("#") {
                        break
                    }
                    if !probe.isEmpty {
                        qLines.append(probe)
                    }
                    nextIdx += 1
                }
                if nextIdx < lines.count,
                   let aFirst = extractPrefixBody(lines[nextIdx], prefixes: aPrefixes) {
                    flushPara()
                    var aLines = [aFirst]
                    var endIdx = nextIdx + 1
                    while endIdx < lines.count {
                        let cont = lines[endIdx].trimmingCharacters(in: .whitespaces)
                        if cont.isEmpty
                            || extractPrefixBody(cont, prefixes: qPrefixes) != nil
                            || cont.hasPrefix("#")
                            || cont.hasPrefix("```") {
                            break
                        }
                        aLines.append(cont)
                        endIdx += 1
                    }
                    currentBlocks.append(.flashcard(
                        index: flashcardCounter,
                        question: qLines.joined(separator: "\n"),
                        answer: aLines.joined(separator: "\n")
                    ))
                    flashcardCounter += 1
                    i = endIdx
                    continue
                }
            }

            // Blockquote callout
            if trimmed.hasPrefix("> ") || trimmed == ">" {
                flushPara()
                var quoteLines: [String] = []
                var j = i
                while j < lines.count {
                    let qt = lines[j].trimmingCharacters(in: .whitespaces)
                    if qt.hasPrefix("> ") {
                        quoteLines.append(String(qt.dropFirst(2)))
                        j += 1
                    } else if qt == ">" {
                        j += 1
                    } else {
                        break
                    }
                }
                if !quoteLines.isEmpty {
                    currentBlocks.append(.callout(quoteLines.joined(separator: "\n")))
                }
                i = j
                continue
            }

            // Numbered Step (1. / 2、 / 3))
            if let regex = Self.numberedStepRegex {
                let ns = trimmed as NSString
                if let match = regex.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)),
                   match.numberOfRanges >= 3,
                   let stepNum = Int(ns.substring(with: match.range(at: 1))) {
                    flushPara()
                    let stepBody = ns.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces)
                    currentBlocks.append(.numberedStep(number: stepNum, text: stepBody))
                    i += 1
                    continue
                }
            }

            // Bullet list with indent detection
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") {
                flushPara()
                let leadingSpaces = rawLine.prefix(while: { $0 == " " || $0 == "\t" }).count
                let indentLevel = leadingSpaces / 2
                let body = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                currentBlocks.append(.bullet(indent: indentLevel, text: body))
                i += 1
                continue
            }

            // Recognize bold standalone section headers OR bare exact semantic headers (only after streaming finishes to avoid mid-line card flicker!)
            if trimmed.hasPrefix("**") && trimmed.hasSuffix("**") && trimmed.count > 4 && trimmed.count <= 26 {
                let inner = String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
                if !inner.contains("**") && SectionTheme.detect(from: inner) != .general {
                    flushSection(upTo: i)
                    currentTitle = inner
                    sectionBodyStart = i + 1
                    i += 1
                    continue
                }
            }
            if !isStreaming
                && trimmed.count >= 3 && trimmed.count <= 14
                && !trimmed.contains("。") && !trimmed.contains("，") && !trimmed.contains("：") && !trimmed.contains(":")
                && SectionTheme.detect(from: trimmed) != .general {
                flushSection(upTo: i)
                currentTitle = trimmed
                sectionBodyStart = i + 1
                i += 1
                continue
            }

            paraBuffer.append(rawLine)
            i += 1
        }

        if inCode && !codeLines.isEmpty {
            currentBlocks.append(.code(language: codeLang, code: codeLines.joined(separator: "\n")))
        }
        if inMathBlock && !mathLines.isEmpty {
            currentBlocks.append(.formula(mathLines.joined(separator: "\n")))
        }
        flushSection(upTo: lines.count)
        return sections
    }
}
