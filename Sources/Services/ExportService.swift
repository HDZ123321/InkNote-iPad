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

    static func exportMarkdown(draft: Draft) throws -> URL {
        let content: String
        if draft.kind == .document {
            content = draft.documentMarkdown
        } else {
            var sections: [String] = ["# \(draft.displayTitle)"]

            if !draft.textItems.isEmpty {
                sections.append("## 文本内容")
                for item in draft.textItems {
                    sections.append(item.text)
                }
            }

            if !draft.tableItems.isEmpty {
                sections.append("## 表格内容")
                for tbl in draft.tableItems {
                    var lines: [String] = ["### \(tbl.title)"]
                    for (rIdx, row) in tbl.rows.enumerated() {
                        lines.append("| " + row.joined(separator: " | ") + " |")
                        if rIdx == 0 {
                            lines.append("| " + row.map { _ in "---" }.joined(separator: " | ") + " |")
                        }
                    }
                    sections.append(lines.joined(separator: "\n"))
                }
            }

            if !draft.mindMaps.isEmpty {
                sections.append("## 思维导图")
                for map in draft.mindMaps {
                    sections.append(renderMindMapMarkdown(node: map.root, level: 0))
                }
            }

            if !draft.recognizedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                sections.append("## 手写 / PDF 文本")
                sections.append(draft.recognizedText)
            }

            content = sections.joined(separator: "\n\n")
        }

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(sanitizedFileName(draft.displayTitle)).md")
        try content.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    static func exportDocumentPDF(draft: Draft) throws -> URL {
        let pageRect = CGRect(x: 0, y: 0, width: 612, height: 792)
        let renderer = UIGraphicsPDFRenderer(bounds: pageRect)

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 6
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 13.5),
            .foregroundColor: UIColor.black,
            .paragraphStyle: paragraph
        ]

        let fullText = NSAttributedString(string: draft.documentMarkdown, attributes: attrs)
        let framesetter = CTFramesetterCreateWithAttributedString(fullText)

        let data = renderer.pdfData { ctx in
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
            } while currentRange.location < fullText.length
        }

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(sanitizedFileName(draft.displayTitle)).pdf")
        try data.write(to: url, options: .atomic)
        return url
    }

    private static func renderMindMapMarkdown(node: MindMapNode, level: Int) -> String {
        let indent = String(repeating: "  ", count: level)
        var lines = ["\(indent)- \(node.title)"]
        for child in node.children {
            lines.append(renderMindMapMarkdown(node: child, level: level + 1))
        }
        return lines.joined(separator: "\n")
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
                let r = CGRect(x: item.x, y: item.y, width: item.width, height: 180)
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
                let w = Double(max(1, table.rows.first?.count ?? 3)) * table.columnWidth
                let h = Double(max(1, table.rows.count)) * 42 + 40
                let r = CGRect(x: table.x, y: table.y, width: w, height: h)
                contentRect = contentRect.isNull ? r : contentRect.union(r)
            }
            for map in draft.mindMaps {
                let r = CGRect(x: map.x, y: map.y, width: 640, height: 340)
                contentRect = contentRect.isNull ? r : contentRect.union(r)
            }
            for sticker in draft.stickerItems {
                let r = CGRect(x: sticker.x - 60, y: sticker.y - 40, width: 120, height: 80)
                contentRect = contentRect.isNull ? r : contentRect.union(r)
            }
            for formula in draft.formulaItems {
                let fw = formula.width ?? 340.0
                let fh = formula.height ?? 116.0
                let r = CGRect(x: formula.x - fw * 0.5, y: formula.y - fh * 0.5, width: fw, height: fh)
                contentRect = contentRect.isNull ? r : contentRect.union(r)
            }

            if contentRect.isNull || contentRect.width < 10 || contentRect.height < 10 {
                contentRect = CGRect(x: 900, y: 900, width: 1000, height: 1200)
            } else {
                contentRect = contentRect.insetBy(dx: -80, dy: -80)
            }
        }

        let pageSize = CGSize(
            width: max(contentRect.width, 612),
            height: max(contentRect.height, 792)
        )
        let pageRect = CGRect(origin: .zero, size: pageSize)
        let originOffset = CGPoint(x: -contentRect.minX, y: -contentRect.minY)

        let renderer = UIGraphicsPDFRenderer(bounds: pageRect)
        let data = renderer.pdfData { ctx in
            ctx.beginPage()
            let cg = ctx.cgContext

            draft.canvasTheme.uiColor.setFill()
            cg.fill(pageRect)

            drawPaperPatternPublic(in: cg, rect: pageRect, style: draft.paperStyle, color: draft.canvasTheme.patternStrokeColor)

            // Images
            for imgItem in draft.imageItems {
                if let uiImage = loadImage(imgItem.fileName) {
                    let r = CGRect(x: imgItem.x + originOffset.x, y: imgItem.y + originOffset.y, width: imgItem.width, height: imgItem.height)
                    uiImage.draw(in: r)
                }
            }

            // Shapes
            for shape in draft.shapeItems {
                let r = CGRect(x: shape.x + originOffset.x, y: shape.y + originOffset.y, width: shape.width, height: shape.height)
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
            }

            // Text items
            for textItem in draft.textItems {
                let r = CGRect(x: textItem.x + originOffset.x, y: textItem.y + originOffset.y, width: textItem.width, height: 600)
                if textItem.isSticky {
                    let cardRect = CGRect(x: r.minX - 10, y: r.minY - 8, width: r.width + 20, height: 160)
                    UIColor(hex: textItem.stickyColorHex).setFill()
                    UIBezierPath(roundedRect: cardRect, cornerRadius: 12).fill()
                }
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: CGFloat(textItem.fontSize)),
                    .foregroundColor: UIColor(hex: textItem.colorHex)
                ]
                textItem.text.draw(in: r, withAttributes: attrs)
            }

            // Tables
            for tbl in draft.tableItems {
                let startX = tbl.x + originOffset.x
                var y = tbl.y + originOffset.y
                let cellH: CGFloat = 34
                let cellW = CGFloat(tbl.columnWidth)
                for (rIdx, row) in tbl.rows.enumerated() {
                    for (cIdx, cell) in row.enumerated() {
                        let cellRect = CGRect(x: startX + CGFloat(cIdx) * cellW, y: y, width: cellW, height: cellH)
                        (rIdx == 0 ? UIColor.systemBlue.withAlphaComponent(0.12) : UIColor.white.withAlphaComponent(0.8)).setFill()
                        UIBezierPath(rect: cellRect).fill()
                        UIColor.gray.withAlphaComponent(0.4).setStroke()
                        UIBezierPath(rect: cellRect).stroke()
                        let attrs: [NSAttributedString.Key: Any] = [
                            .font: UIFont.systemFont(ofSize: 13, weight: rIdx == 0 ? .semibold : .regular),
                            .foregroundColor: UIColor.black
                        ]
                        cell.draw(in: cellRect.insetBy(dx: 6, dy: 7), withAttributes: attrs)
                    }
                    y += cellH
                }
            }

            // Mind maps
            for map in draft.mindMaps {
                let summary = renderMindMapMarkdown(node: map.root, level: 0)
                let r = CGRect(x: map.x + originOffset.x, y: map.y + originOffset.y, width: 560, height: 500)
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 16, weight: .medium),
                    .foregroundColor: draft.canvasTheme.isDark ? UIColor.white : UIColor.black
                ]
                summary.draw(in: r, withAttributes: attrs)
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
                let textBox = cardRect.insetBy(dx: 18, dy: 14)
                let bounding = (f.formula as NSString).boundingRect(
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
                f.formula.draw(in: drawRect, withAttributes: attrs)
            }

            // Stickers
            for st in draft.stickerItems {
                let pt = CGPoint(x: st.x + originOffset.x - 24, y: st.y + originOffset.y - 16)
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.boldSystemFont(ofSize: st.isBadge ? 16 : 32),
                    .foregroundColor: UIColor(hex: st.colorHex)
                ]
                st.text.draw(at: pt, withAttributes: attrs)
            }

            // PencilKit ink (clamped scale prevents >2GB Jetsam bitmap OOM on infinite canvases)
            if !drawing.strokes.isEmpty
                && contentRect.width.isFinite
                && contentRect.height.isFinite
                && contentRect.width > 0
                && contentRect.height > 0 {
                let maxExportDim: CGFloat = 4096
                let safeInkScale = max(0.1, min(2.0, maxExportDim / max(contentRect.width, contentRect.height, 1.0)))
                let appearance: UIUserInterfaceStyle = draft.canvasTheme.isDark ? .dark : .light
                var inkImage: UIImage?
                UITraitCollection(userInterfaceStyle: appearance).performAsCurrent {
                    inkImage = drawing.image(from: contentRect, scale: safeInkScale)
                }
                inkImage?.draw(in: CGRect(origin: .zero, size: contentRect.size))
            }

            // Unrevealed Tape items stay opaque over ink
            for tape in draft.tapeItems where !tape.isRevealed {
                let r = CGRect(x: tape.x + originOffset.x, y: tape.y + originOffset.y, width: tape.width, height: tape.height)
                UIColor(hex: tape.colorHex).setFill()
                UIBezierPath(roundedRect: r, cornerRadius: 8).fill()
            }
        }

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(sanitizedFileName(draft.displayTitle)).pdf")
        try data.write(to: url, options: .atomic)
        return url
    }

    static func drawPaperPatternPublic(in cg: CGContext, rect: CGRect, style: PaperStyle, color: UIColor) {
        cg.saveGState()
        defer { cg.restoreGState() }
        cg.setStrokeColor(color.cgColor)
        cg.setFillColor(color.cgColor)
        cg.setLineWidth(0.8)

        switch style {
        case .blank:
            break
        case .lined:
            let step: CGFloat = 34
            var y: CGFloat = step
            while y < rect.height {
                cg.move(to: CGPoint(x: 0, y: y))
                cg.addLine(to: CGPoint(x: rect.width, y: y))
                y += step
            }
            cg.strokePath()
        case .grid:
            let step: CGFloat = 32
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
        case .dotted:
            let step: CGFloat = 30
            var y: CGFloat = step
            while y < rect.height {
                var x: CGFloat = step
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
            cg.setStrokeColor(UIColor.black.withAlphaComponent(0.35).cgColor)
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
