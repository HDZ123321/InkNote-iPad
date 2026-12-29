import Foundation
import UIKit
import PencilKit
import PDFKit
import CoreText

enum ExportService {
    static func sanitizedFileName(_ raw: String, fallback: String = "InkNote") -> String {
        let invalid = CharacterSet(charactersIn: "/\\?%*|\"<>:")
        let cleaned = raw
            .components(separatedBy: invalid)
            .joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? fallback : String(cleaned.prefix(60))
    }

    static func makeUniqueExportURL(title: String, ext: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("InkNoteExports", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("\(sanitizedFileName(title)).\(ext)")
    }

    private static func escapeMarkdownTableCell(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "\r\n", with: "<br>")
            .replacingOccurrences(of: "\n", with: "<br>")
            .trimmingCharacters(in: .whitespaces)
    }

    static func exportMarkdown(draft: Draft) throws -> URL {
        let content: String
        if draft.kind == .document {
            content = draft.documentMarkdown
        } else {
            var sections: [String] = ["# \(draft.displayTitle)"]

            if !draft.textItems.isEmpty {
                sections.append("## 文本内容")
                for item in draft.textItems {
                    let trimmed = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    let title = item.cardTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if !title.isEmpty && !trimmed.isEmpty {
                        sections.append("### \(title)\n\(trimmed)")
                    } else if !trimmed.isEmpty {
                        sections.append(trimmed)
                    }
                }
            }

            if !draft.formulaItems.isEmpty {
                sections.append("## 数学公式")
                for f in draft.formulaItems {
                    let body = f.formula.trimmingCharacters(in: .whitespacesAndNewlines)
                    let cap = f.caption.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !body.isEmpty {
                        sections.append(cap.isEmpty ? "$$\n\(body)\n$$" : "**\(cap)**\n$$\n\(body)\n$$")
                    }
                }
            }

            if !draft.tableItems.isEmpty {
                sections.append("## 表格内容")
                for tbl in draft.tableItems {
                    var lines: [String] = ["### \(tbl.title)"]
                    let colCount = max(1, tbl.rows.map(\.count).max() ?? 1)
                    for (rIdx, row) in tbl.rows.enumerated() {
                        let padded = (0..<colCount).map { idx in
                            idx < row.count ? escapeMarkdownTableCell(row[idx]) : ""
                        }
                        lines.append("| " + padded.joined(separator: " | ") + " |")
                        if rIdx == 0 {
                            lines.append("| " + Array(repeating: "---", count: colCount).joined(separator: " | ") + " |")
                        }
                    }
                    sections.append(lines.joined(separator: "\n"))
                }
            }

            let labeledShapes = draft.shapeItems.filter {
                !$0.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            if !labeledShapes.isEmpty {
                sections.append("## 图形标注")
                sections.append(labeledShapes.map { "- [\($0.kind.displayName)] \($0.label)" }.joined(separator: "\n"))
            }

            if !draft.mindMaps.isEmpty {
                sections.append("## 思维导图")
                for map in draft.mindMaps {
                    sections.append(renderMindMapMarkdown(node: map.root, level: 0))
                }
            }

            if !draft.fileCardItems.isEmpty {
                sections.append("## 附件文件")
                sections.append(draft.fileCardItems.map { card in
                    let ext = card.fileExtension.isEmpty ? "" : " (.\(card.fileExtension))"
                    return "- \(card.displayName)\(ext)"
                }.joined(separator: "\n"))
            }

            if !draft.webCardItems.isEmpty {
                sections.append("## 网页卡片")
                sections.append(draft.webCardItems.map { web in
                    let title = web.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    return title.isEmpty ? "- \(web.urlString)" : "- [\(title)](\(web.urlString))"
                }.joined(separator: "\n"))
            }

            if !draft.recordings.isEmpty {
                sections.append("## 语音记录")
                sections.append(draft.recordings.map { rec in
                    let total = max(0, Int(rec.duration.rounded()))
                    let m = total / 60
                    let s = total % 60
                    return String(format: "- %@ (%02d:%02d)", rec.title, m, s)
                }.joined(separator: "\n"))
            }

            if !draft.pdfExtractedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                sections.append("## PDF 原文文本")
                sections.append(draft.pdfExtractedText)
            }

            if !draft.recognizedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                sections.append("## 手写识别文本")
                sections.append(draft.recognizedText)
            }

            content = sections.joined(separator: "\n\n")
        }

        let url = try makeUniqueExportURL(title: draft.displayTitle, ext: "md")
        try content.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    static func exportDocumentPDF(draft: Draft) throws -> URL {
        let pageRect = CGRect(x: 0, y: 0, width: 612, height: 792)
        let renderer = UIGraphicsPDFRenderer(bounds: pageRect)

        let titlePara = NSMutableParagraphStyle()
        titlePara.paragraphSpacing = 14
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 21, weight: .bold),
            .foregroundColor: UIColor.black,
            .paragraphStyle: titlePara
        ]

        let bodyPara = NSMutableParagraphStyle()
        bodyPara.lineSpacing = 6
        let bodyAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 13.5),
            .foregroundColor: UIColor(white: 0.12, alpha: 1.0),
            .paragraphStyle: bodyPara
        ]

        let combined = NSMutableAttributedString()
        let titleText = draft.displayTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !titleText.isEmpty {
            combined.append(NSAttributedString(string: titleText + "\n", attributes: titleAttrs))
        }
        let bodyText = draft.documentMarkdown
        if !bodyText.isEmpty {
            combined.append(styledMarkdownAttributedString(bodyText, baseBodyAttrs: bodyAttrs))
        } else if combined.length == 0 {
            combined.append(NSAttributedString(string: " ", attributes: bodyAttrs))
        }

        let framesetter = CTFramesetterCreateWithAttributedString(combined)
        let url = try makeUniqueExportURL(title: draft.displayTitle, ext: "pdf")

        try renderer.writePDF(to: url) { ctx in
            var currentRange = CFRange(location: 0, length: 0)
            let printableRect = pageRect.insetBy(dx: 48, dy: 52)

            repeat {
                ctx.beginPage()
                let cg = ctx.cgContext
                UIColor.white.setFill()
                cg.fill(pageRect)

                cg.saveGState()
                cg.textMatrix = .identity
                cg.translateBy(x: 0, y: pageRect.height)
                cg.scaleBy(x: 1.0, y: -1.0)

                let path = CGMutablePath()
                path.addRect(CGRect(
                    x: printableRect.minX,
                    y: pageRect.height - printableRect.maxY,
                    width: printableRect.width,
                    height: printableRect.height
                ))

                let frame = CTFramesetterCreateFrame(framesetter, currentRange, path, nil)
                CTFrameDraw(frame, cg)
                cg.restoreGState()

                let visibleRange = CTFrameGetVisibleStringRange(frame)
                if visibleRange.length == 0 { break }
                currentRange.location += visibleRange.length
            } while currentRange.location < combined.length
        }

        return url
    }

    private static func styledMarkdownAttributedString(
        _ markdown: String,
        baseBodyAttrs: [NSAttributedString.Key: Any]
    ) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var inCodeBlock = false

        let codePara = NSMutableParagraphStyle()
        codePara.lineSpacing = 3
        codePara.headIndent = 14
        codePara.firstLineHeadIndent = 14
        let codeAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedSystemFont(ofSize: 11.5, weight: .regular),
            .foregroundColor: UIColor(white: 0.22, alpha: 1.0),
            .backgroundColor: UIColor(white: 0.95, alpha: 1.0),
            .paragraphStyle: codePara
        ]

        let quotePara = NSMutableParagraphStyle()
        quotePara.lineSpacing = 5
        quotePara.headIndent = 18
        quotePara.firstLineHeadIndent = 14
        quotePara.paragraphSpacing = 6
        let quoteAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.italicSystemFont(ofSize: 13),
            .foregroundColor: UIColor(white: 0.34, alpha: 1.0),
            .paragraphStyle: quotePara
        ]

        for (idx, rawLine) in lines.enumerated() {
            let suffix = (idx < lines.count - 1) ? "\n" : ""
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                inCodeBlock.toggle()
                continue
            }
            if inCodeBlock {
                out.append(NSAttributedString(string: rawLine + suffix, attributes: codeAttrs))
                continue
            }

            if trimmed.isEmpty {
                out.append(NSAttributedString(string: "\n", attributes: baseBodyAttrs))
                continue
            }

            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                let rulePara = NSMutableParagraphStyle()
                rulePara.paragraphSpacingBefore = 6
                rulePara.paragraphSpacing = 8
                let ruleAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 10),
                    .foregroundColor: UIColor(white: 0.72, alpha: 1.0),
                    .paragraphStyle: rulePara
                ]
                out.append(NSAttributedString(string: "────────────────────────────────────────" + suffix, attributes: ruleAttrs))
                continue
            }

            // Headings (# to ####)
            if trimmed.hasPrefix("#") {
                let hashes = trimmed.prefix { $0 == "#" }
                let level = min(4, hashes.count)
                let rest = trimmed.dropFirst(hashes.count)
                if rest.first == " " || rest.first == "\t" {
                    let headingText = rest.trimmingCharacters(in: .whitespaces)
                    let sizes: [CGFloat] = [19, 16.5, 15, 14]
                    let para = NSMutableParagraphStyle()
                    para.paragraphSpacingBefore = level == 1 ? 12 : 8
                    para.paragraphSpacing = 6
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: UIFont.systemFont(ofSize: sizes[level - 1], weight: .bold),
                        .foregroundColor: UIColor.black,
                        .paragraphStyle: para
                    ]
                    out.append(styledInlineMarkdown(headingText, baseFont: UIFont.systemFont(ofSize: sizes[level - 1], weight: .bold), baseAttrs: attrs))
                    out.append(NSAttributedString(string: suffix, attributes: attrs))
                    continue
                }
            }

            // Blockquote
            if trimmed.hasPrefix(">") {
                let content = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
                out.append(NSAttributedString(string: "│ ", attributes: quoteAttrs))
                out.append(styledInlineMarkdown(content, baseFont: UIFont.italicSystemFont(ofSize: 13), baseAttrs: quoteAttrs))
                out.append(NSAttributedString(string: suffix, attributes: quoteAttrs))
                continue
            }

            // Task list & unordered list
            let leadingSpaces = rawLine.prefix { $0 == " " || $0 == "\t" }.count
            let indentPt = CGFloat(min(4, leadingSpaces / 2)) * 14
            if trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ") || trimmed.hasPrefix("* [x] ") || trimmed.hasPrefix("* [X] ") {
                let content = String(trimmed.dropFirst(6))
                let listPara = NSMutableParagraphStyle()
                listPara.lineSpacing = 5
                listPara.firstLineHeadIndent = 10 + indentPt
                listPara.headIndent = 24 + indentPt
                listPara.paragraphSpacing = 4
                var attrs = baseBodyAttrs
                attrs[.paragraphStyle] = listPara
                out.append(NSAttributedString(string: "☑ ", attributes: attrs))
                out.append(styledInlineMarkdown(content, baseFont: UIFont.systemFont(ofSize: 13.5), baseAttrs: attrs))
                out.append(NSAttributedString(string: suffix, attributes: attrs))
                continue
            } else if trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("* [ ] ") {
                let content = String(trimmed.dropFirst(6))
                let listPara = NSMutableParagraphStyle()
                listPara.lineSpacing = 5
                listPara.firstLineHeadIndent = 10 + indentPt
                listPara.headIndent = 24 + indentPt
                listPara.paragraphSpacing = 4
                var attrs = baseBodyAttrs
                attrs[.paragraphStyle] = listPara
                out.append(NSAttributedString(string: "☐ ", attributes: attrs))
                out.append(styledInlineMarkdown(content, baseFont: UIFont.systemFont(ofSize: 13.5), baseAttrs: attrs))
                out.append(NSAttributedString(string: suffix, attributes: attrs))
                continue
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") {
                let content = String(trimmed.dropFirst(2))
                let listPara = NSMutableParagraphStyle()
                listPara.lineSpacing = 5
                listPara.firstLineHeadIndent = 10 + indentPt
                listPara.headIndent = 22 + indentPt
                listPara.paragraphSpacing = 4
                var attrs = baseBodyAttrs
                attrs[.paragraphStyle] = listPara
                out.append(NSAttributedString(string: "• ", attributes: attrs))
                out.append(styledInlineMarkdown(content, baseFont: UIFont.systemFont(ofSize: 13.5), baseAttrs: attrs))
                out.append(NSAttributedString(string: suffix, attributes: attrs))
                continue
            }

            // Standard paragraph with inline Markdown (**bold**, *italic*, `code`)
            let para = NSMutableParagraphStyle()
            para.lineSpacing = 6
            para.paragraphSpacing = 4
            var attrs = baseBodyAttrs
            attrs[.paragraphStyle] = para
            out.append(styledInlineMarkdown(rawLine, baseFont: UIFont.systemFont(ofSize: 13.5), baseAttrs: attrs))
            out.append(NSAttributedString(string: suffix, attributes: attrs))
        }
        return out
    }

    private static func styledInlineMarkdown(
        _ line: String,
        baseFont: UIFont,
        baseAttrs: [NSAttributedString.Key: Any]
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let chars = Array(line)
        let n = chars.count
        var i = 0
        var plainBuf = ""

        func flushPlain() {
            if !plainBuf.isEmpty {
                result.append(NSAttributedString(string: plainBuf, attributes: baseAttrs))
                plainBuf = ""
            }
        }

        let boldFont = UIFont.systemFont(ofSize: baseFont.pointSize, weight: .bold)
        let italicFont = UIFont.italicSystemFont(ofSize: baseFont.pointSize)
        let codeFont = UIFont.monospacedSystemFont(ofSize: max(11, baseFont.pointSize - 1), weight: .regular)

        while i < n {
            // Inline code `...`
            if chars[i] == "`" {
                if let end = ((i + 1)..<n).first(where: { chars[$0] == "`" }), end > i + 1 {
                    flushPlain()
                    var attrs = baseAttrs
                    attrs[.font] = codeFont
                    attrs[.backgroundColor] = UIColor(white: 0.94, alpha: 1.0)
                    result.append(NSAttributedString(string: String(chars[(i + 1)..<end]), attributes: attrs))
                    i = end + 1
                    continue
                }
            }
            // Bold **...**
            if i + 1 < n && chars[i] == "*" && chars[i + 1] == "*" {
                var end: Int? = nil
                var j = i + 2
                while j + 1 < n {
                    if chars[j] == "*" && chars[j + 1] == "*" {
                        end = j
                        break
                    }
                    j += 1
                }
                if let end, end > i + 2 {
                    flushPlain()
                    var attrs = baseAttrs
                    attrs[.font] = boldFont
                    result.append(NSAttributedString(string: String(chars[(i + 2)..<end]), attributes: attrs))
                    i = end + 2
                    continue
                }
            }
            // Italic *...*
            if chars[i] == "*" {
                if let end = ((i + 1)..<n).first(where: { chars[$0] == "*" }), end > i + 1 {
                    flushPlain()
                    var attrs = baseAttrs
                    attrs[.font] = italicFont
                    result.append(NSAttributedString(string: String(chars[(i + 1)..<end]), attributes: attrs))
                    i = end + 1
                    continue
                }
            }
            plainBuf.append(chars[i])
            i += 1
        }
        flushPlain()
        return result
    }

    private static func renderMindMapMarkdown(node: MindMapNode, level: Int) -> String {
        let indent = String(repeating: "  ", count: level)
        var lines = ["\(indent)- \(node.title)"]
        for child in node.children {
            lines.append(renderMindMapMarkdown(node: child, level: level + 1))
        }
        return lines.joined(separator: "\n")
    }

    private static func textAttributes(for item: CanvasTextItem) -> [NSAttributedString.Key: Any] {
        let font = item.isBold
            ? UIFont.boldSystemFont(ofSize: CGFloat(item.fontSize))
            : UIFont.systemFont(ofSize: CGFloat(item.fontSize))
        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor(hex: item.colorHex)
        ]
        if item.isUnderlined {
            attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        return attrs
    }

    private static func measuredTextHeight(for item: CanvasTextItem) -> CGFloat {
        let attrs = textAttributes(for: item)
        let box = (item.text as NSString).boundingRect(
            with: CGSize(width: max(80, CGFloat(item.width) - (item.cardTitle != nil ? 28 : 0)), height: 4000),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs,
            context: nil
        )
        let headerExtra: CGFloat = (item.cardTitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) ? 48 : 0
        let computed = max(item.isSticky ? 120 : 48, ceil(box.height) + (item.isSticky ? 28 : 16) + headerExtra)
        if let explicit = item.height, explicit > 40 {
            return max(CGFloat(explicit), computed)
        }
        return computed
    }

    private static func downsampledImageForPDF(_ image: UIImage, targetSize: CGSize) -> UIImage {
        let pixelW = image.size.width * image.scale
        let pixelH = image.size.height * image.scale
        let desiredW = min(2400, max(64, (targetSize.width * 2.2).rounded()))
        let desiredH = min(2400, max(64, (targetSize.height * 2.2).rounded()))
        guard pixelW > desiredW * 1.25 || pixelH > desiredH * 1.25 else {
            return image
        }
        let scale = min(desiredW / max(1, pixelW), desiredH / max(1, pixelH))
        let outSize = CGSize(
            width: max(1, (pixelW * scale).rounded()),
            height: max(1, (pixelH * scale).rounded())
        )
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1.0
        fmt.opaque = false
        return UIGraphicsImageRenderer(size: outSize, format: fmt).image { _ in
            image.draw(in: CGRect(origin: .zero, size: outSize))
        }
    }

    private struct PDFMindMapBox {
        let title: String
        let rect: CGRect
        let depth: Int
        let growsLeft: Bool
        let children: [PDFMindMapBox]
    }

    private static func measureMindMapBoxSize(node: MindMapNode, depth: Int) -> (title: String, size: CGSize) {
        let font = UIFont.systemFont(ofSize: depth == 0 ? 16 : (depth == 1 ? 14 : 13), weight: depth == 0 ? .bold : .semibold)
        var titleText = node.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "节点" : node.title
        if node.isCollapsed && !node.children.isEmpty {
            titleText += " (+\(node.children.count))"
        }
        let measured = (titleText as NSString).boundingRect(
            with: CGSize(width: 220, height: 120),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil
        )
        let boxW = max(92, min(244, ceil(measured.width) + 26))
        let boxH = max(34, ceil(measured.height) + 16)
        return (titleText, CGSize(width: boxW, height: boxH))
    }

    private static func layoutMindMapDirectionalSubtree(
        node: MindMapNode,
        depth: Int,
        anchorX: CGFloat,
        startY: CGFloat,
        growsLeft: Bool
    ) -> (box: PDFMindMapBox, totalHeight: CGFloat, minX: CGFloat, maxX: CGFloat) {
        let measured = measureMindMapBoxSize(node: node, depth: depth)
        let boxW = measured.size.width
        let boxH = measured.size.height
        let boxX = growsLeft ? (anchorX - boxW) : anchorX

        guard !node.isCollapsed && !node.children.isEmpty else {
            let rect = CGRect(x: boxX, y: startY, width: boxW, height: boxH)
            return (PDFMindMapBox(title: measured.title, rect: rect, depth: depth, growsLeft: growsLeft, children: []), boxH, rect.minX, rect.maxX)
        }

        let hGap: CGFloat = 46
        let vGap: CGFloat = 14
        var childY = startY
        var childBoxes: [PDFMindMapBox] = []
        var minLeft = boxX
        var maxRight = boxX + boxW
        let childAnchorX = growsLeft ? (boxX - hGap) : (boxX + boxW + hGap)

        for child in node.children {
            let sub = layoutMindMapDirectionalSubtree(
                node: child,
                depth: depth + 1,
                anchorX: childAnchorX,
                startY: childY,
                growsLeft: growsLeft
            )
            childBoxes.append(sub.box)
            childY += sub.totalHeight + vGap
            minLeft = min(minLeft, sub.minX)
            maxRight = max(maxRight, sub.maxX)
        }
        let childrenSpan = max(boxH, childY - startY - vGap)
        let selfY = startY + (childrenSpan - boxH) * 0.5
        let rect = CGRect(x: boxX, y: selfY, width: boxW, height: boxH)
        return (PDFMindMapBox(title: measured.title, rect: rect, depth: depth, growsLeft: growsLeft, children: childBoxes), childrenSpan, minLeft, maxRight)
    }

    private static func shiftMindMapBox(_ box: PDFMindMapBox, dy: CGFloat) -> PDFMindMapBox {
        guard abs(dy) > 0.01 else { return box }
        return PDFMindMapBox(
            title: box.title,
            rect: box.rect.offsetBy(dx: 0, dy: dy),
            depth: box.depth,
            growsLeft: box.growsLeft,
            children: box.children.map { shiftMindMapBox($0, dy: dy) }
        )
    }

    private static func layoutMindMapRoot(
        node: MindMapNode,
        rootX: CGFloat,
        rootY: CGFloat
    ) -> (box: PDFMindMapBox, bounds: CGRect) {
        let measured = measureMindMapBoxSize(node: node, depth: 0)
        let boxW = measured.size.width
        let boxH = measured.size.height

        guard !node.isCollapsed && !node.children.isEmpty else {
            let rect = CGRect(x: rootX, y: rootY, width: boxW, height: boxH)
            return (PDFMindMapBox(title: measured.title, rect: rect, depth: 0, growsLeft: false, children: []), rect)
        }

        let hGap: CGFloat = 46
        let vGap: CGFloat = 14
        let rightChildren = node.children.filter { $0.side != "left" }
        let leftChildren = node.children.filter { $0.side == "left" }

        var rightBoxes: [PDFMindMapBox] = []
        var rightY = rootY
        var maxRight = rootX + boxW
        for child in rightChildren {
            let sub = layoutMindMapDirectionalSubtree(node: child, depth: 1, anchorX: rootX + boxW + hGap, startY: rightY, growsLeft: false)
            rightBoxes.append(sub.box)
            rightY += sub.totalHeight + vGap
            maxRight = max(maxRight, sub.maxX)
        }
        let rightSpan = rightChildren.isEmpty ? boxH : max(boxH, rightY - rootY - vGap)

        var leftBoxes: [PDFMindMapBox] = []
        var leftY = rootY
        var minLeft = rootX
        for child in leftChildren {
            let sub = layoutMindMapDirectionalSubtree(node: child, depth: 1, anchorX: rootX - hGap, startY: leftY, growsLeft: true)
            leftBoxes.append(sub.box)
            leftY += sub.totalHeight + vGap
            minLeft = min(minLeft, sub.minX)
        }
        let leftSpan = leftChildren.isEmpty ? boxH : max(boxH, leftY - rootY - vGap)

        let totalSpan = max(boxH, rightSpan, leftSpan)
        let rightOffset = (totalSpan - rightSpan) * 0.5
        let leftOffset = (totalSpan - leftSpan) * 0.5
        let alignedRight = rightBoxes.map { shiftMindMapBox($0, dy: rightOffset) }
        let alignedLeft = leftBoxes.map { shiftMindMapBox($0, dy: leftOffset) }

        let selfRect = CGRect(x: rootX, y: rootY + (totalSpan - boxH) * 0.5, width: boxW, height: boxH)
        let rootBox = PDFMindMapBox(
            title: measured.title,
            rect: selfRect,
            depth: 0,
            growsLeft: false,
            children: alignedLeft + alignedRight
        )
        let fullBounds = CGRect(x: minLeft, y: rootY, width: max(boxW, maxRight - minLeft), height: totalSpan)
        return (rootBox, fullBounds)
    }

    private static func drawMindMapTree(
        box: PDFMindMapBox,
        accent: UIColor,
        isDark: Bool,
        in cg: CGContext
    ) {
        let lineColor = accent.withAlphaComponent(0.55)
        for child in box.children {
            let start = CGPoint(x: child.growsLeft ? box.rect.minX : box.rect.maxX, y: box.rect.midY)
            let end = CGPoint(x: child.growsLeft ? child.rect.maxX : child.rect.minX, y: child.rect.midY)
            let midX = (start.x + end.x) * 0.5
            let curve = UIBezierPath()
            curve.move(to: start)
            curve.addCurve(
                to: end,
                controlPoint1: CGPoint(x: midX, y: start.y),
                controlPoint2: CGPoint(x: midX, y: end.y)
            )
            curve.lineWidth = box.depth == 0 ? 2.2 : 1.6
            lineColor.setStroke()
            curve.stroke()
            drawMindMapTree(box: child, accent: accent, isDark: isDark, in: cg)
        }

        let pill = UIBezierPath(roundedRect: box.rect, cornerRadius: box.depth == 0 ? 12 : 10)
        if box.depth == 0 {
            accent.setFill()
            pill.fill()
        } else {
            let fill = isDark
                ? UIColor(white: 0.18, alpha: 0.94)
                : UIColor.white.withAlphaComponent(0.95)
            fill.setFill()
            pill.fill()
            accent.withAlphaComponent(box.depth == 1 ? 0.55 : 0.30).setStroke()
            pill.lineWidth = box.depth == 1 ? 1.5 : 1.1
            pill.stroke()
        }

        let font = UIFont.systemFont(ofSize: box.depth == 0 ? 16 : (box.depth == 1 ? 14 : 13), weight: box.depth == 0 ? .bold : .semibold)
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        para.lineBreakMode = .byWordWrapping
        let textColor: UIColor = (box.depth == 0) ? .white : (isDark ? .white : UIColor(white: 0.12, alpha: 1.0))
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor,
            .paragraphStyle: para
        ]
        let textRect = box.rect.insetBy(dx: 10, dy: 7)
        box.title.draw(in: textRect, withAttributes: attrs)
    }

    private static let pdfSuperscriptMap: [Character: Character] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
        "+": "⁺", "-": "⁻", "=": "⁼", "(": "⁽", ")": "⁾", "n": "ⁿ", "i": "ⁱ"
    ]

    private static let pdfSubscriptMap: [Character: Character] = [
        "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄", "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
        "+": "₊", "-": "₋", "=": "₌", "(": "₍", ")": "₎", "a": "ₐ", "e": "ₑ", "i": "ᵢ", "j": "ⱼ", "k": "ₖ", "n": "ₙ", "x": "ₓ"
    ]

    private static func convertScripts(_ text: String, map: [Character: Character], fallbackPrefix: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.allSatisfy({ map[$0] != nil }) {
            return String(trimmed.compactMap { map[$0] })
        }
        return trimmed.count == 1 ? "\(fallbackPrefix)\(trimmed)" : "\(fallbackPrefix)(\(trimmed))"
    }

    private static func stringifyMathNode(_ node: MathASTNode) -> String {
        switch node {
        case .row(let items):
            return items.map(stringifyMathNode).joined()
        case .text(let s, _, _):
            return s
        case .op(let s):
            return " \(s) "
        case .space:
            return " "
        case .fraction(let num, let den, _):
            let n = stringifyMathNode(num).trimmingCharacters(in: .whitespaces)
            let d = stringifyMathNode(den).trimmingCharacters(in: .whitespaces)
            let nWrap = (n.count > 2 && n.contains(" ")) ? "(\(n))" : n
            let dWrap = (d.count > 2 && d.contains(" ")) ? "(\(d))" : d
            return "\(nWrap)/\(dWrap)"
        case .sqrt(let idx, let body):
            let b = stringifyMathNode(body).trimmingCharacters(in: .whitespaces)
            if let idx {
                let iStr = convertScripts(stringifyMathNode(idx), map: pdfSuperscriptMap, fallbackPrefix: "^")
                return "\(iStr)√(\(b))"
            }
            return b.count <= 2 ? "√\(b)" : "√(\(b))"
        case .script(let base, let sub, let sup):
            var out = stringifyMathNode(base)
            if let sub { out += convertScripts(stringifyMathNode(sub), map: pdfSubscriptMap, fallbackPrefix: "_") }
            if let sup { out += convertScripts(stringifyMathNode(sup), map: pdfSuperscriptMap, fallbackPrefix: "^") }
            return out
        case .bigOp(let sym, let sub, let sup, _, _):
            var out = sym
            if let sub { out += convertScripts(stringifyMathNode(sub), map: pdfSubscriptMap, fallbackPrefix: "_") }
            if let sup { out += convertScripts(stringifyMathNode(sup), map: pdfSuperscriptMap, fallbackPrefix: "^") }
            return out + " "
        case .accent(let kind, let body):
            let b = stringifyMathNode(body).trimmingCharacters(in: .whitespaces)
            switch kind {
            case .vec, .overarrow: return "\(b)\u{20D7}"
            case .overline: return "\(b)\u{0304}"
            case .underline: return "\(b)\u{0332}"
            case .overbrace: return "⏞(\(b))"
            case .underbrace: return "⏟(\(b))"
            case .hat: return "\(b)\u{0302}"
            case .tilde: return "\(b)\u{0303}"
            case .dot: return "\(b)\u{0307}"
            case .ddot: return "\(b)\u{0308}"
            }
        case .boxed(let inner):
            return "[ \(stringifyMathNode(inner)) ]"
        case .cancel(let inner):
            return stringifyMathNode(inner).map { "\($0)\u{0336}" }.joined()
        case .stack(let base, let above, let below):
            var out = stringifyMathNode(base)
            if let above { out += "(\(stringifyMathNode(above)))" }
            if let below { out += "[\(stringifyMathNode(below))]" }
            return out
        case .colored(_, let inner), .styled(_, _, let inner):
            return stringifyMathNode(inner)
        case .delimited(let left, let right, let body):
            return "\(left)\(stringifyMathNode(body))\(right)"
        case .matrix(let left, let right, let rows, _):
            let body = rows.map { $0.map(stringifyMathNode).joined(separator: ", ") }.joined(separator: "; ")
            return "\(left)\(body)\(right)"
        case .alignedRows(let rows, _):
            return rows.map { $0.map(stringifyMathNode).joined(separator: " ") }.joined(separator: "\n")
        case .tallBar:
            return " | "
        case .scaledDelimiter(let sym, _):
            return sym
        }
    }

    private static func prettyFormulaString(from raw: String) -> String {
        let lines = NativeMathParser.parseLines(raw)
        guard !lines.isEmpty else { return raw }
        let formatted = lines
            .map { stringifyMathNode($0).replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        return formatted.isEmpty ? raw : formatted
    }

    static func exportPDF(
        draft: Draft,
        drawing: PKDrawing,
        loadImage: (String) -> UIImage?
    ) throws -> URL {
        if draft.kind == .document {
            return try exportDocumentPDF(draft: draft)
        }

        var contentRect: CGRect
        if draft.sizePreset.isFixedPaper {
            // Fixed paper specs export at exact 1:1 page dimensions
            contentRect = CGRect(x: 0, y: 0, width: draft.canvasWidth, height: draft.canvasHeight)
        } else {
            contentRect = drawing.bounds.isNull ? CGRect.null : drawing.bounds

            for item in draft.textItems {
                let h = measuredTextHeight(for: item)
                let r = CGRect(x: item.x - 12, y: item.y - 10, width: item.width + 24, height: Double(h) + 20)
                contentRect = contentRect.isNull ? r : contentRect.union(r)
            }
            for img in draft.imageItems {
                let r = CGRect(x: img.x, y: img.y, width: img.width, height: img.height)
                contentRect = contentRect.isNull ? r : contentRect.union(r)
            }
            for shape in draft.shapeItems {
                let r = CGRect(x: shape.x, y: shape.y, width: shape.width, height: shape.height)
                contentRect = contentRect.isNull ? r : contentRect.union(r)
            }
            for table in draft.tableItems {
                let w = Double(max(1, table.rows.map(\.count).max() ?? 3)) * table.columnWidth
                let titleH = table.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.0 : 34.0
                let h = Double(max(1, table.rows.count)) * max(28.0, table.rowHeight ?? 44.0) + titleH + 16.0
                let r = CGRect(x: table.x, y: table.y, width: w, height: h)
                contentRect = contentRect.isNull ? r : contentRect.union(r)
            }
            for map in draft.mindMaps {
                let sc = CGFloat(max(0.4, min(3.0, map.scale)))
                let laidOut = layoutMindMapRoot(node: map.root, rootX: 0, rootY: 0)
                let scaledRect = CGRect(
                    x: CGFloat(map.x) + laidOut.bounds.minX * sc - 16,
                    y: CGFloat(map.y) + laidOut.bounds.minY * sc - 16,
                    width: max(320, laidOut.bounds.width * sc + 32),
                    height: max(180, laidOut.bounds.height * sc + 32)
                )
                contentRect = contentRect.isNull ? scaledRect : contentRect.union(scaledRect)
            }
            for sticker in draft.stickerItems {
                let sc = max(0.5, min(3.5, sticker.scale))
                let r = CGRect(x: sticker.x - 80 * sc, y: sticker.y - 44 * sc, width: 160 * sc, height: 88 * sc)
                contentRect = contentRect.isNull ? r : contentRect.union(r)
            }
            for formula in draft.formulaItems {
                let fw = formula.width ?? 340.0
                let fh = formula.height ?? 116.0
                let r = CGRect(x: formula.x - fw * 0.5, y: formula.y - fh * 0.5, width: fw, height: fh)
                contentRect = contentRect.isNull ? r : contentRect.union(r)
            }
            for tape in draft.tapeItems {
                let r = CGRect(x: tape.x, y: tape.y, width: tape.width, height: tape.height)
                contentRect = contentRect.isNull ? r : contentRect.union(r)
            }
            for fileCard in draft.fileCardItems {
                let r = CGRect(x: fileCard.x, y: fileCard.y, width: fileCard.width, height: fileCard.height)
                contentRect = contentRect.isNull ? r : contentRect.union(r)
            }
            for webCard in draft.webCardItems {
                let r = CGRect(x: webCard.x, y: webCard.y, width: webCard.width, height: webCard.height)
                contentRect = contentRect.isNull ? r : contentRect.union(r)
            }

            if contentRect.isNull || contentRect.width < 10 || contentRect.height < 10 {
                contentRect = CGRect(x: 900, y: 900, width: 1000, height: 1200)
            } else {
                contentRect = contentRect.insetBy(dx: -80, dy: -80)
            }
        }

        let rawPageSize = CGSize(
            width: max(contentRect.width, 612),
            height: max(contentRect.height, 792)
        )
        // Enforce PDF 1.7 spec maximum page size (14,400 pt = 200 in) so massive infinite canvases remain valid across PDF viewers
        let maxPDFDim: CGFloat = 14_400
        let exportScale = min(1.0, maxPDFDim / max(rawPageSize.width, rawPageSize.height, 1.0))
        let pageSize = CGSize(
            width: max(1, (rawPageSize.width * exportScale).rounded()),
            height: max(1, (rawPageSize.height * exportScale).rounded())
        )
        let pageRect = CGRect(origin: .zero, size: pageSize)
        let logicalRect = CGRect(origin: .zero, size: rawPageSize)
        let originOffset = CGPoint(x: -contentRect.minX, y: -contentRect.minY)
        let url = try makeUniqueExportURL(title: draft.displayTitle, ext: "pdf")

        let renderer = UIGraphicsPDFRenderer(bounds: pageRect)
        try renderer.writePDF(to: url) { ctx in
            ctx.beginPage()
            let cg = ctx.cgContext
            cg.saveGState()
            if exportScale < 0.999 {
                cg.scaleBy(x: exportScale, y: exportScale)
            }

            draft.canvasTheme.uiColor.setFill()
            cg.fill(logicalRect)

            drawPaperPatternPublic(
                in: cg,
                rect: logicalRect,
                style: draft.paperStyle,
                color: draft.canvasTheme.patternStrokeColor,
                isDark: draft.canvasTheme.isDark,
                worldOrigin: contentRect.origin
            )

            // Images (downsampled inside autoreleasepool with rotation, opacity & cornerRadius)
            for imgItem in draft.imageItems {
                autoreleasepool {
                    guard let rawImg = loadImage(imgItem.fileName) else { return }
                    let r = CGRect(
                        x: imgItem.x + originOffset.x,
                        y: imgItem.y + originOffset.y,
                        width: imgItem.width,
                        height: imgItem.height
                    )
                    let drawImg = downsampledImageForPDF(
                        rawImg,
                        targetSize: CGSize(width: r.width * exportScale, height: r.height * exportScale)
                    )
                    cg.saveGState()
                    cg.setAlpha(CGFloat(max(0.05, min(1.0, imgItem.opacity))))
                    if abs(imgItem.rotationDegrees) > 0.01 {
                        cg.translateBy(x: r.midX, y: r.midY)
                        cg.rotate(by: CGFloat(imgItem.rotationDegrees) * .pi / 180.0)
                        let localRect = CGRect(x: -r.width * 0.5, y: -r.height * 0.5, width: r.width, height: r.height)
                        cg.saveGState()
                        if imgItem.cornerRadius > 0.5 {
                            UIBezierPath(roundedRect: localRect, cornerRadius: CGFloat(imgItem.cornerRadius)).addClip()
                        }
                        drawImg.draw(in: localRect)
                        cg.restoreGState()
                        if imgItem.hasBorder {
                            let borderPath = UIBezierPath(roundedRect: localRect, cornerRadius: CGFloat(max(0, imgItem.cornerRadius)))
                            (draft.canvasTheme.isDark ? UIColor.white.withAlphaComponent(0.28) : UIColor.black.withAlphaComponent(0.18)).setStroke()
                            borderPath.lineWidth = 1.5
                            borderPath.stroke()
                        }
                    } else {
                        cg.saveGState()
                        if imgItem.cornerRadius > 0.5 {
                            UIBezierPath(roundedRect: r, cornerRadius: CGFloat(imgItem.cornerRadius)).addClip()
                        }
                        drawImg.draw(in: r)
                        cg.restoreGState()
                        if imgItem.hasBorder {
                            let borderPath = UIBezierPath(roundedRect: r, cornerRadius: CGFloat(max(0, imgItem.cornerRadius)))
                            (draft.canvasTheme.isDark ? UIColor.white.withAlphaComponent(0.28) : UIColor.black.withAlphaComponent(0.18)).setStroke()
                            borderPath.lineWidth = 1.5
                            borderPath.stroke()
                        }
                    }
                    cg.restoreGState()
                }
            }

            // Shapes (with optional rotation)
            for shape in draft.shapeItems {
                let worldRect = CGRect(x: shape.x + originOffset.x, y: shape.y + originOffset.y, width: shape.width, height: shape.height)
                cg.saveGState()
                let r: CGRect
                if abs(shape.rotationDegrees) > 0.01 {
                    cg.translateBy(x: worldRect.midX, y: worldRect.midY)
                    cg.rotate(by: CGFloat(shape.rotationDegrees) * .pi / 180.0)
                    r = CGRect(x: -worldRect.width * 0.5, y: -worldRect.height * 0.5, width: worldRect.width, height: worldRect.height)
                } else {
                    r = worldRect
                }
                let strokeCol = UIColor(hex: shape.strokeColorHex)
                strokeCol.withAlphaComponent(CGFloat(shape.fillOpacity)).setFill()
                strokeCol.setStroke()
                let path: UIBezierPath
                switch shape.kind {
                case .rectangle:
                    path = UIBezierPath(rect: r)
                case .roundedRect:
                    path = UIBezierPath(roundedRect: r, cornerRadius: 14)
                case .circle:
                    path = UIBezierPath(ovalIn: r)
                case .diamond:
                    path = UIBezierPath()
                    path.move(to: CGPoint(x: r.midX, y: r.minY))
                    path.addLine(to: CGPoint(x: r.maxX, y: r.midY))
                    path.addLine(to: CGPoint(x: r.midX, y: r.maxY))
                    path.addLine(to: CGPoint(x: r.minX, y: r.midY))
                    path.close()
                case .triangle:
                    path = UIBezierPath()
                    path.move(to: CGPoint(x: r.midX, y: r.minY))
                    path.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
                    path.addLine(to: CGPoint(x: r.minX, y: r.maxY))
                    path.close()
                case .arrowRight:
                    path = UIBezierPath()
                    path.move(to: CGPoint(x: r.minX, y: r.midY))
                    path.addLine(to: CGPoint(x: r.maxX - 18, y: r.midY))
                    path.move(to: CGPoint(x: r.maxX - 24, y: r.midY - 14))
                    path.addLine(to: CGPoint(x: r.maxX, y: r.midY))
                    path.addLine(to: CGPoint(x: r.maxX - 24, y: r.midY + 14))
                }
                path.lineWidth = 2.5
                if shape.kind != .arrowRight { path.fill() }
                path.stroke()

                let trimmedLabel = shape.label.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedLabel.isEmpty {
                    let para = NSMutableParagraphStyle()
                    para.alignment = .center
                    let labelAttrs: [NSAttributedString.Key: Any] = [
                        .font: UIFont.systemFont(ofSize: 15, weight: .semibold),
                        .foregroundColor: draft.canvasTheme.isDark ? UIColor.white : UIColor(white: 0.14, alpha: 1.0),
                        .paragraphStyle: para
                    ]
                    let box = (trimmedLabel as NSString).boundingRect(
                        with: CGSize(width: max(20, r.width - 16), height: max(20, r.height - 16)),
                        options: [.usesLineFragmentOrigin, .usesFontLeading],
                        attributes: labelAttrs,
                        context: nil
                    )
                    let labelRect = CGRect(
                        x: r.minX + 8,
                        y: r.midY - box.height * 0.5,
                        width: max(20, r.width - 16),
                        height: box.height + 4
                    )
                    trimmedLabel.draw(in: labelRect, withAttributes: labelAttrs)
                }
                cg.restoreGState()
            }

            // Text items, Stickies & AI Structured Study Cards (with headers, accent bars & rotation)
            for textItem in draft.textItems {
                let textH = measuredTextHeight(for: textItem)
                let worldR = CGRect(
                    x: textItem.x + originOffset.x,
                    y: textItem.y + originOffset.y,
                    width: textItem.width,
                    height: Double(textH)
                )
                cg.saveGState()
                let r: CGRect
                if abs(textItem.rotationDegrees) > 0.01 {
                    cg.translateBy(x: worldR.midX, y: worldR.midY)
                    cg.rotate(by: CGFloat(textItem.rotationDegrees) * .pi / 180.0)
                    r = CGRect(x: -worldR.width * 0.5, y: -worldR.height * 0.5, width: worldR.width, height: worldR.height)
                } else {
                    r = worldR
                }

                let trimmedCardTitle = textItem.cardTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !trimmedCardTitle.isEmpty {
                    let accent = UIColor(hex: textItem.cardAccentHex ?? "#007AFF")
                    let cardRect = CGRect(x: r.minX - 10, y: r.minY - 8, width: r.width + 20, height: r.height + 16)
                    let cardPath = UIBezierPath(roundedRect: cardRect, cornerRadius: 16)
                    let bg = draft.canvasTheme.isDark
                        ? UIColor(white: 0.15, alpha: 0.96)
                        : UIColor.white.withAlphaComponent(0.96)
                    bg.setFill()
                    cardPath.fill()
                    accent.withAlphaComponent(0.32).setStroke()
                    cardPath.lineWidth = 1.4
                    cardPath.stroke()

                    // Left accent bar
                    let barRect = CGRect(x: cardRect.minX + 6, y: cardRect.minY + 12, width: 4, height: max(20, cardRect.height - 24))
                    accent.setFill()
                    UIBezierPath(roundedRect: barRect, cornerRadius: 2).fill()

                    // Card header title
                    let headerAttrs: [NSAttributedString.Key: Any] = [
                        .font: UIFont.systemFont(ofSize: 15, weight: .bold),
                        .foregroundColor: accent
                    ]
                    trimmedCardTitle.draw(
                        in: CGRect(x: cardRect.minX + 20, y: cardRect.minY + 12, width: max(40, cardRect.width - 32), height: 24),
                        withAttributes: headerAttrs
                    )
                    accent.withAlphaComponent(0.16).setFill()
                    cg.fill(CGRect(x: cardRect.minX + 20, y: cardRect.minY + 40, width: max(40, cardRect.width - 32), height: 1))

                    let bodyRect = CGRect(
                        x: cardRect.minX + 20,
                        y: cardRect.minY + 48,
                        width: max(40, cardRect.width - 32),
                        height: max(24, cardRect.height - 58)
                    )
                    textItem.text.draw(in: bodyRect, withAttributes: textAttributes(for: textItem))
                } else {
                    if textItem.isSticky {
                        let cardRect = CGRect(
                            x: r.minX - 10,
                            y: r.minY - 8,
                            width: r.width + 20,
                            height: max(120, r.height + 16)
                        )
                        UIColor(hex: textItem.stickyColorHex).setFill()
                        UIBezierPath(roundedRect: cardRect, cornerRadius: 12).fill()
                    }
                    textItem.text.draw(in: r, withAttributes: textAttributes(for: textItem))
                }
                cg.restoreGState()
            }

            // Tables (with title header, dark-mode contrast & dynamic per-row text height)
            for tbl in draft.tableItems {
                let isDark = draft.canvasTheme.isDark
                let startX = tbl.x + originOffset.x
                var y = tbl.y + originOffset.y
                let baseCellH = max(28, CGFloat(tbl.rowHeight ?? 44.0))
                let cellW = CGFloat(tbl.columnWidth)
                let colCount = max(1, tbl.rows.map(\.count).max() ?? 1)
                let gridStroke = isDark ? UIColor.white.withAlphaComponent(0.22) : UIColor.gray.withAlphaComponent(0.40)
                let textCol = isDark ? UIColor.white : UIColor(white: 0.10, alpha: 1.0)
                let trimmedTitle = tbl.title.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedTitle.isEmpty {
                    let titleRect = CGRect(x: startX, y: y, width: cellW * CGFloat(colCount), height: 32)
                    (isDark ? UIColor.systemBlue.withAlphaComponent(0.28) : UIColor.systemBlue.withAlphaComponent(0.16)).setFill()
                    UIBezierPath(rect: titleRect).fill()
                    gridStroke.setStroke()
                    UIBezierPath(rect: titleRect).stroke()
                    let titleAttrs: [NSAttributedString.Key: Any] = [
                        .font: UIFont.systemFont(ofSize: 13.5, weight: .bold),
                        .foregroundColor: textCol
                    ]
                    trimmedTitle.draw(in: titleRect.insetBy(dx: 8, dy: 6), withAttributes: titleAttrs)
                    y += 32
                }
                for (rIdx, row) in tbl.rows.enumerated() {
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: UIFont.systemFont(ofSize: 13, weight: rIdx == 0 ? .semibold : .regular),
                        .foregroundColor: textCol
                    ]
                    var rowH = baseCellH
                    for cIdx in 0..<colCount {
                        let cell = cIdx < row.count ? row[cIdx] : ""
                        if !cell.isEmpty {
                            let measured = (cell as NSString).boundingRect(
                                with: CGSize(width: max(24, cellW - 12), height: 480),
                                options: [.usesLineFragmentOrigin, .usesFontLeading],
                                attributes: attrs,
                                context: nil
                            )
                            rowH = max(rowH, ceil(measured.height) + 14)
                        }
                    }
                    for cIdx in 0..<colCount {
                        let cell = cIdx < row.count ? row[cIdx] : ""
                        let cellRect = CGRect(x: startX + CGFloat(cIdx) * cellW, y: y, width: cellW, height: rowH)
                        let cellFill: UIColor = rIdx == 0
                            ? (isDark ? UIColor.systemBlue.withAlphaComponent(0.20) : UIColor.systemBlue.withAlphaComponent(0.12))
                            : (isDark ? UIColor(white: 0.16, alpha: 0.90) : UIColor.white.withAlphaComponent(0.88))
                        cellFill.setFill()
                        UIBezierPath(rect: cellRect).fill()
                        gridStroke.setStroke()
                        UIBezierPath(rect: cellRect).stroke()
                        cell.draw(in: cellRect.insetBy(dx: 6, dy: 7), withAttributes: attrs)
                    }
                    y += rowH
                }
            }

            // Vector Mind maps (Bezier branches + styled node pills, respecting side, collapse & scale)
            for map in draft.mindMaps {
                let sc = CGFloat(max(0.4, min(3.0, map.scale)))
                let laidOut = layoutMindMapRoot(node: map.root, rootX: 0, rootY: 0)
                let rootHex = map.root.colorHex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                let accent = (rootHex.isEmpty || rootHex == "#1C1C1E" || rootHex == "#000000")
                    ? UIColor.systemBlue
                    : UIColor(hex: map.root.colorHex)
                cg.saveGState()
                cg.translateBy(x: CGFloat(map.x) + originOffset.x, y: CGFloat(map.y) + originOffset.y)
                if abs(sc - 1.0) > 0.005 {
                    cg.scaleBy(x: sc, y: sc)
                }
                drawMindMapTree(box: laidOut.box, accent: accent, isDark: draft.canvasTheme.isDark, in: cg)
                cg.restoreGState()
            }

            // File cards (clean document summary card)
            for fileCard in draft.fileCardItems {
                let r = CGRect(x: fileCard.x + originOffset.x, y: fileCard.y + originOffset.y, width: fileCard.width, height: fileCard.height)
                let cardPath = UIBezierPath(roundedRect: r, cornerRadius: 16)
                (draft.canvasTheme.isDark ? UIColor(white: 0.16, alpha: 0.94) : UIColor.white.withAlphaComponent(0.95)).setFill()
                cardPath.fill()
                UIColor.systemBlue.withAlphaComponent(0.35).setStroke()
                cardPath.lineWidth = 1.2
                cardPath.stroke()

                let badgeText = fileCard.fileExtension.isEmpty ? "FILE" : fileCard.fileExtension.uppercased()
                let titleAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 15, weight: .semibold),
                    .foregroundColor: draft.canvasTheme.isDark ? UIColor.white : UIColor(white: 0.12, alpha: 1.0)
                ]
                let subAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 12, weight: .medium),
                    .foregroundColor: UIColor.secondaryLabel
                ]
                "[\(badgeText)] \(fileCard.displayName)".draw(in: r.insetBy(dx: 16, dy: 16), withAttributes: titleAttrs)
                "嵌入文件卡片".draw(in: CGRect(x: r.minX + 16, y: r.maxY - 32, width: max(40, r.width - 32), height: 20), withAttributes: subAttrs)
            }

            // Web cards (clean bookmark summary card)
            for webCard in draft.webCardItems {
                let r = CGRect(x: webCard.x + originOffset.x, y: webCard.y + originOffset.y, width: webCard.width, height: webCard.height)
                let cardPath = UIBezierPath(roundedRect: r, cornerRadius: 16)
                (draft.canvasTheme.isDark ? UIColor(white: 0.16, alpha: 0.94) : UIColor.white.withAlphaComponent(0.95)).setFill()
                cardPath.fill()
                UIColor.systemTeal.withAlphaComponent(0.35).setStroke()
                cardPath.lineWidth = 1.2
                cardPath.stroke()

                let titleAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 15, weight: .semibold),
                    .foregroundColor: draft.canvasTheme.isDark ? UIColor.white : UIColor(white: 0.12, alpha: 1.0)
                ]
                let urlAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 12, weight: .regular),
                    .foregroundColor: UIColor.systemBlue
                ]
                let displayTitle = webCard.title.isEmpty ? "网页卡片" : webCard.title
                displayTitle.draw(in: CGRect(x: r.minX + 16, y: r.minY + 14, width: max(40, r.width - 32), height: 24), withAttributes: titleAttrs)
                webCard.urlString.draw(in: CGRect(x: r.minX + 16, y: r.minY + 42, width: max(40, r.width - 32), height: max(20, r.height - 56)), withAttributes: urlAttrs)
                if let validURL = URL(string: webCard.urlString) {
                    let linkRect = CGRect(
                        x: r.minX * exportScale,
                        y: pageSize.height - (r.maxY * exportScale),
                        width: r.width * exportScale,
                        height: r.height * exportScale
                    )
                    cg.setURL(validURL as CFURL, for: linkRect)
                }
            }

            // Formula cards (CanvasFormulaItem stores x/y as card CENTER)
            for f in draft.formulaItems {
                let fw = CGFloat(f.width ?? 340.0)
                let fh = CGFloat(f.height ?? 116.0)
                let cardRect = CGRect(
                    x: CGFloat(f.x) - fw * 0.5 + originOffset.x,
                    y: CGFloat(f.y) - fh * 0.5 + originOffset.y,
                    width: fw,
                    height: fh
                )
                let cardPath = UIBezierPath(roundedRect: cardRect, cornerRadius: 18)
                let fillCol = draft.canvasTheme.isDark
                    ? UIColor(white: 0.14, alpha: 0.94)
                    : UIColor.white.withAlphaComponent(0.95)
                fillCol.setFill()
                cardPath.fill()

                UIColor(hex: f.accentHex).withAlphaComponent(0.32).setStroke()
                cardPath.lineWidth = 1.2
                cardPath.stroke()

                let serifBase = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .body)
                    .withDesign(.serif)?
                    .withSymbolicTraits(.traitItalic)
                let formulaFont = serifBase.map { UIFont(descriptor: $0, size: CGFloat(f.fontSize)) }
                    ?? UIFont.italicSystemFont(ofSize: CGFloat(f.fontSize))
                let para = NSMutableParagraphStyle()
                para.alignment = .left
                para.lineBreakMode = .byWordWrapping
                let textColor = draft.canvasTheme.isDark ? UIColor.white : UIColor(hex: f.accentHex)
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: formulaFont,
                    .foregroundColor: textColor,
                    .paragraphStyle: para
                ]
                let displayFormula = prettyFormulaString(from: f.formula)
                let textBox = cardRect.insetBy(dx: 18, dy: 14)
                let bounding = (displayFormula as NSString).boundingRect(
                    with: CGSize(width: textBox.width, height: textBox.height),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: attrs,
                    context: nil
                )
                let yOffset = max(0, (textBox.height - bounding.height) * 0.5)
                let drawRect = CGRect(
                    x: textBox.minX,
                    y: textBox.minY + yOffset,
                    width: textBox.width,
                    height: max(bounding.height, textBox.height - yOffset)
                )
                displayFormula.draw(in: drawRect, withAttributes: attrs)
            }

            // Stickers (with badge capsule, SF Symbol icon, scale & rotation)
            for st in draft.stickerItems {
                let cx = CGFloat(st.x) + originOffset.x
                let cy = CGFloat(st.y) + originOffset.y
                let sc = CGFloat(max(0.5, min(3.5, st.scale)))
                let tint = UIColor(hex: st.colorHex)

                cg.saveGState()
                cg.translateBy(x: cx, y: cy)
                if abs(st.rotationDegrees) > 0.01 {
                    cg.rotate(by: CGFloat(st.rotationDegrees) * .pi / 180.0)
                }
                cg.scaleBy(x: sc, y: sc)

                if st.isBadge {
                    let font = UIFont.boldSystemFont(ofSize: 15)
                    let textSize = (st.text as NSString).size(withAttributes: [.font: font])
                    let hasIcon = (st.symbolName?.isEmpty == false)
                    let iconW: CGFloat = hasIcon ? 20 : 0
                    let pillW = max(68, textSize.width + iconW + 28)
                    let pillH = max(34, textSize.height + 16)
                    let pillRect = CGRect(x: -pillW * 0.5, y: -pillH * 0.5, width: pillW, height: pillH)
                    let pillPath = UIBezierPath(roundedRect: pillRect, cornerRadius: pillH * 0.5)
                    tint.withAlphaComponent(0.16).setFill()
                    pillPath.fill()
                    tint.withAlphaComponent(0.70).setStroke()
                    pillPath.lineWidth = 1.6
                    pillPath.stroke()

                    var textX = pillRect.minX + 14
                    if let symName = st.symbolName, !symName.isEmpty,
                       let symImg = UIImage(systemName: symName)?.withTintColor(tint, renderingMode: .alwaysOriginal) {
                        symImg.draw(in: CGRect(x: textX, y: -8, width: 16, height: 16))
                        textX += 20
                    }
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: font,
                        .foregroundColor: tint
                    ]
                    st.text.draw(at: CGPoint(x: textX, y: -textSize.height * 0.5), withAttributes: attrs)
                } else {
                    if let symName = st.symbolName, !symName.isEmpty,
                       let symImg = UIImage(systemName: symName)?.withTintColor(tint, renderingMode: .alwaysOriginal) {
                        symImg.draw(in: CGRect(x: -22, y: -22, width: 44, height: 44))
                    } else {
                        let font = UIFont.boldSystemFont(ofSize: 32)
                        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: tint]
                        let sz = (st.text as NSString).size(withAttributes: attrs)
                        st.text.draw(at: CGPoint(x: -sz.width * 0.5, y: -sz.height * 0.5), withAttributes: attrs)
                    }
                }
                cg.restoreGState()
            }

            // PencilKit ink: tiled 2048x2048 high-DPI rasterization inside autoreleasepool keeps crisp 2x strokes
            // on huge infinite/vertical canvases without exceeding Jetsam memory limits.
            if !drawing.strokes.isEmpty
                && contentRect.width.isFinite
                && contentRect.height.isFinite
                && contentRect.width > 0
                && contentRect.height > 0 {
                let appearance: UIUserInterfaceStyle = draft.canvasTheme.isDark ? .dark : .light
                let inkBounds = drawing.bounds
                let tileSpan: CGFloat = 2048
                let targetTileScale: CGFloat = min(2.0, max(1.0, exportScale * 2.0))
                if contentRect.width <= tileSpan && contentRect.height <= tileSpan {
                    autoreleasepool {
                        var inkImage: UIImage?
                        UITraitCollection(userInterfaceStyle: appearance).performAsCurrent {
                            inkImage = drawing.image(from: contentRect, scale: targetTileScale)
                        }
                        inkImage?.draw(in: CGRect(origin: .zero, size: contentRect.size))
                    }
                } else {
                    let strokeBoxes = drawing.strokes.map(\.renderBounds)
                    var ty: CGFloat = 0
                    while ty < contentRect.height {
                        let th = min(tileSpan, contentRect.height - ty)
                        var tx: CGFloat = 0
                        while tx < contentRect.width {
                            let tw = min(tileSpan, contentRect.width - tx)
                            let worldTile = CGRect(
                                x: contentRect.minX + tx,
                                y: contentRect.minY + ty,
                                width: tw,
                                height: th
                            )
                            if inkBounds.intersects(worldTile),
                               strokeBoxes.contains(where: { $0.intersects(worldTile) }) {
                                autoreleasepool {
                                    var tileImage: UIImage?
                                    UITraitCollection(userInterfaceStyle: appearance).performAsCurrent {
                                        tileImage = drawing.image(from: worldTile, scale: targetTileScale)
                                    }
                                    tileImage?.draw(in: CGRect(x: tx, y: ty, width: tw, height: th))
                                }
                            }
                            tx += tileSpan
                        }
                        ty += tileSpan
                    }
                }
            }

            // Unrevealed Tape items stay opaque over ink (with automatic dark/light text contrast on bright yellow tape)
            for tape in draft.tapeItems where !tape.isRevealed {
                let r = CGRect(x: tape.x + originOffset.x, y: tape.y + originOffset.y, width: tape.width, height: tape.height)
                let tapeColor = UIColor(hex: tape.colorHex)
                tapeColor.setFill()
                UIBezierPath(roundedRect: r, cornerRadius: 8).fill()
                let label = tape.label.trimmingCharacters(in: .whitespacesAndNewlines)
                if !label.isEmpty {
                    var cr: CGFloat = 0, cgVal: CGFloat = 0, cb: CGFloat = 0, ca: CGFloat = 1
                    tapeColor.getRed(&cr, green: &cgVal, blue: &cb, alpha: &ca)
                    let lum = 0.299 * cr + 0.587 * cgVal + 0.114 * cb
                    let labelFg: UIColor = lum > 0.62 ? UIColor(white: 0.12, alpha: 0.92) : UIColor.white
                    let para = NSMutableParagraphStyle()
                    para.alignment = .center
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: UIFont.systemFont(ofSize: 13, weight: .semibold),
                        .foregroundColor: labelFg,
                        .paragraphStyle: para
                    ]
                    let labelBox = (label as NSString).boundingRect(
                        with: CGSize(width: max(20, r.width - 12), height: max(18, r.height - 6)),
                        options: [.usesLineFragmentOrigin, .usesFontLeading],
                        attributes: attrs,
                        context: nil
                    )
                    label.draw(
                        in: CGRect(x: r.minX + 6, y: r.midY - labelBox.height * 0.5, width: max(20, r.width - 12), height: labelBox.height + 2),
                        withAttributes: attrs
                    )
                }
            }

            cg.restoreGState()
        }

        return url
    }

    /// MainActor-safe async PDF export: executes `PKDrawing.image` strictly on `@MainActor` (preventing UIKit background trait/PencilKit crashes).
    @MainActor
    static func exportPDFAsync(
        draft: Draft,
        drawing: PKDrawing,
        loadImage: @escaping (String) -> UIImage?
    ) async throws -> URL {
        try exportPDF(draft: draft, drawing: drawing, loadImage: loadImage)
    }

    /// High-DPI PNG canvas snapshot exporter (renders the exported PDF vector page cleanly at 2x resolution, capped at 4096px).
    @MainActor
    static func exportPNGAsync(
        draft: Draft,
        drawing: PKDrawing,
        loadImage: @escaping (String) -> UIImage?
    ) async throws -> URL {
        let tempPDF = try exportPDF(draft: draft, drawing: drawing, loadImage: loadImage)
        defer {
            try? FileManager.default.removeItem(at: tempPDF)
            let parent = tempPDF.deletingLastPathComponent()
            if parent.lastPathComponent != "InkNoteExports" {
                try? FileManager.default.removeItem(at: parent)
            }
        }
        let pngURL = try makeUniqueExportURL(title: draft.displayTitle, ext: "png")
        try await Task.detached(priority: .userInitiated) {
            guard let doc = PDFDocument(url: tempPDF), let page = doc.page(at: 0) else {
                throw NSError(domain: "InkNote.Export", code: 2, userInfo: [NSLocalizedDescriptionKey: "无法生成 PNG 画布图像"])
            }
            let box = page.bounds(for: .mediaBox)
            let maxPixel: CGFloat = 4096
            let scale = min(2.0, max(0.5, maxPixel / max(box.width, box.height, 1)))
            let outSize = CGSize(width: max(1, (box.width * scale).rounded()), height: max(1, (box.height * scale).rounded()))
            let fmt = UIGraphicsImageRendererFormat()
            fmt.scale = 1.0
            fmt.opaque = true
            let img = UIGraphicsImageRenderer(size: outSize, format: fmt).image { ctx in
                UIColor.white.setFill()
                ctx.fill(CGRect(origin: .zero, size: outSize))
                ctx.cgContext.saveGState()
                ctx.cgContext.translateBy(x: 0, y: outSize.height)
                ctx.cgContext.scaleBy(x: scale, y: -scale)
                page.draw(with: .mediaBox, to: ctx.cgContext)
                ctx.cgContext.restoreGState()
            }
            guard let pngData = img.pngData() else {
                throw NSError(domain: "InkNote.Export", code: 3, userInfo: [NSLocalizedDescriptionKey: "PNG 编码失败"])
            }
            try pngData.write(to: pngURL, options: .atomic)
        }.value
        return pngURL
    }

    static func drawPaperPatternPublic(
        in cg: CGContext,
        rect: CGRect,
        style: PaperStyle,
        color: UIColor,
        isDark: Bool = false,
        worldOrigin: CGPoint = .zero
    ) {
        cg.saveGState()
        defer { cg.restoreGState() }
        cg.setStrokeColor(color.cgColor)
        cg.setFillColor(color.cgColor)
        cg.setLineWidth(0.8)

        func phaseStart(origin: CGFloat, step: CGFloat) -> CGFloat {
            let rem = origin.truncatingRemainder(dividingBy: step)
            let mod = rem < 0 ? (rem + step) : rem
            let first = step - mod
            return first <= 0.01 ? step : first
        }

        switch style {
        case .blank:
            break
        case .lined:
            let step: CGFloat = 34
            var y: CGFloat = phaseStart(origin: worldOrigin.y, step: step)
            while y < rect.height {
                cg.move(to: CGPoint(x: 0, y: y))
                cg.addLine(to: CGPoint(x: rect.width, y: y))
                y += step
            }
            cg.strokePath()
        case .grid:
            let step: CGFloat = 32
            var x: CGFloat = phaseStart(origin: worldOrigin.x, step: step)
            while x < rect.width {
                cg.move(to: CGPoint(x: x, y: 0))
                cg.addLine(to: CGPoint(x: x, y: rect.height))
                x += step
            }
            var y: CGFloat = phaseStart(origin: worldOrigin.y, step: step)
            while y < rect.height {
                cg.move(to: CGPoint(x: 0, y: y))
                cg.addLine(to: CGPoint(x: rect.width, y: y))
                y += step
            }
            cg.strokePath()
        case .dotted:
            let step: CGFloat = 30
            var y: CGFloat = phaseStart(origin: worldOrigin.y, step: step)
            let x0: CGFloat = phaseStart(origin: worldOrigin.x, step: step)
            while y < rect.height {
                var x: CGFloat = x0
                while x < rect.width {
                    cg.fillEllipse(in: CGRect(x: x - 1.2, y: y - 1.2, width: 2.4, height: 2.4))
                    x += step
                }
                y += step
            }
        case .cornell:
            let step: CGFloat = 34
            var y: CGFloat = step
            while y < rect.height {
                cg.move(to: CGPoint(x: 0, y: y))
                cg.addLine(to: CGPoint(x: rect.width, y: y))
                y += step
            }
            cg.strokePath()
            cg.setStrokeColor(UIColor.systemRed.withAlphaComponent(0.32).cgColor)
            cg.setLineWidth(1.6)
            cg.move(to: CGPoint(x: rect.width * 0.28, y: 0))
            cg.addLine(to: CGPoint(x: rect.width * 0.28, y: rect.height))
            cg.move(to: CGPoint(x: 0, y: rect.height * 0.82))
            cg.addLine(to: CGPoint(x: rect.width, y: rect.height * 0.82))
            cg.strokePath()
        case .coordinate:
            let step: CGFloat = 28
            var x: CGFloat = step
            while x < rect.width {
                cg.move(to: CGPoint(x: x, y: 0))
                cg.addLine(to: CGPoint(x: x, y: rect.height))
                x += step
            }
            var y: CGFloat = step
            while y < rect.height {
                cg.move(to: CGPoint(x: 0, y: y))
                cg.addLine(to: CGPoint(x: rect.width, y: y))
                y += step
            }
            cg.strokePath()
            let axisColor = isDark
                ? UIColor.white.withAlphaComponent(0.45)
                : UIColor.black.withAlphaComponent(0.35)
            cg.setStrokeColor(axisColor.cgColor)
            cg.setLineWidth(1.8)
            cg.move(to: CGPoint(x: 0, y: rect.midY))
            cg.addLine(to: CGPoint(x: rect.width, y: rect.midY))
            cg.move(to: CGPoint(x: rect.midX, y: 0))
            cg.addLine(to: CGPoint(x: rect.midX, y: rect.height))
            cg.strokePath()
        case .musicStaff:
            let lineGap: CGFloat = 10
            var groupY: CGFloat = 44
            while groupY < rect.height - 50 {
                for idx in 0..<5 {
                    let ly = groupY + CGFloat(idx) * lineGap
                    cg.move(to: CGPoint(x: 24, y: ly))
                    cg.addLine(to: CGPoint(x: rect.width - 24, y: ly))
                }
                groupY += 110
            }
            cg.strokePath()
        case .todoColumns:
            cg.setLineWidth(1.5)
            cg.move(to: CGPoint(x: rect.midX, y: 0))
            cg.addLine(to: CGPoint(x: rect.midX, y: rect.height))
            cg.move(to: CGPoint(x: 0, y: rect.midY))
            cg.addLine(to: CGPoint(x: rect.width, y: rect.midY))
            cg.strokePath()
        }
    }
}
