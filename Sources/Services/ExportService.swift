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
                    if !trimmed.isEmpty {
                        sections.append(trimmed)
                    }
                }
            }

            if !draft.formulaItems.isEmpty {
                sections.append("## 数学公式")
                for f in draft.formulaItems {
                    let body = f.formula.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !body.isEmpty {
                        sections.append("$$\n\(body)\n$$")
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

            if !draft.recognizedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                sections.append("## 手写 / PDF 文本")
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
            combined.append(NSAttributedString(string: bodyText, attributes: bodyAttrs))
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
            with: CGSize(width: max(80, CGFloat(item.width)), height: 4000),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs,
            context: nil
        )
        return max(item.isSticky ? 120 : 48, ceil(box.height) + (item.isSticky ? 28 : 16))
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

        let pageSize = CGSize(
            width: max(contentRect.width, 612),
            height: max(contentRect.height, 792)
        )
        let pageRect = CGRect(origin: .zero, size: pageSize)
        let originOffset = CGPoint(x: -contentRect.minX, y: -contentRect.minY)
        let url = try makeUniqueExportURL(title: draft.displayTitle, ext: "pdf")

        let renderer = UIGraphicsPDFRenderer(bounds: pageRect)
        try renderer.writePDF(to: url) { ctx in
            ctx.beginPage()
            let cg = ctx.cgContext

            draft.canvasTheme.uiColor.setFill()
            cg.fill(pageRect)

            drawPaperPatternPublic(
                in: cg,
                rect: pageRect,
                style: draft.paperStyle,
                color: draft.canvasTheme.patternStrokeColor,
                isDark: draft.canvasTheme.isDark
            )

            // Images (with autoreleasepool, rotation, opacity & cornerRadius)
            for imgItem in draft.imageItems {
                autoreleasepool {
                    guard let uiImage = loadImage(imgItem.fileName) else { return }
                    let r = CGRect(
                        x: imgItem.x + originOffset.x,
                        y: imgItem.y + originOffset.y,
                        width: imgItem.width,
                        height: imgItem.height
                    )
                    cg.saveGState()
                    cg.setAlpha(CGFloat(max(0.05, min(1.0, imgItem.opacity))))
                    if abs(imgItem.rotationDegrees) > 0.01 {
                        cg.translateBy(x: r.midX, y: r.midY)
                        cg.rotate(by: CGFloat(imgItem.rotationDegrees) * .pi / 180.0)
                        let localRect = CGRect(x: -r.width * 0.5, y: -r.height * 0.5, width: r.width, height: r.height)
                        if imgItem.cornerRadius > 0.5 {
                            UIBezierPath(roundedRect: localRect, cornerRadius: CGFloat(imgItem.cornerRadius)).addClip()
                        }
                        uiImage.draw(in: localRect)
                    } else {
                        if imgItem.cornerRadius > 0.5 {
                            UIBezierPath(roundedRect: r, cornerRadius: CGFloat(imgItem.cornerRadius)).addClip()
                        }
                        uiImage.draw(in: r)
                    }
                    cg.restoreGState()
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
            }

            // Text items (with bold/underline and dynamic sticky height)
            for textItem in draft.textItems {
                let textH = measuredTextHeight(for: textItem)
                let r = CGRect(
                    x: textItem.x + originOffset.x,
                    y: textItem.y + originOffset.y,
                    width: textItem.width,
                    height: Double(textH)
                )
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
                let attrs = textAttributes(for: textItem)
                textItem.text.draw(in: r, withAttributes: attrs)
            }

            // Tables (with title header & dynamic rowHeight)
            for tbl in draft.tableItems {
                let startX = tbl.x + originOffset.x
                var y = tbl.y + originOffset.y
                let cellH = max(28, CGFloat(tbl.rowHeight ?? 44.0))
                let cellW = CGFloat(tbl.columnWidth)
                let colCount = max(1, tbl.rows.map(\.count).max() ?? 1)
                let trimmedTitle = tbl.title.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedTitle.isEmpty {
                    let titleRect = CGRect(x: startX, y: y, width: cellW * CGFloat(colCount), height: 30)
                    UIColor.systemBlue.withAlphaComponent(0.16).setFill()
                    UIBezierPath(rect: titleRect).fill()
                    UIColor.gray.withAlphaComponent(0.4).setStroke()
                    UIBezierPath(rect: titleRect).stroke()
                    let titleAttrs: [NSAttributedString.Key: Any] = [
                        .font: UIFont.systemFont(ofSize: 13.5, weight: .bold),
                        .foregroundColor: UIColor.black
                    ]
                    trimmedTitle.draw(in: titleRect.insetBy(dx: 8, dy: 6), withAttributes: titleAttrs)
                    y += 30
                }
                for (rIdx, row) in tbl.rows.enumerated() {
                    for cIdx in 0..<colCount {
                        let cell = cIdx < row.count ? row[cIdx] : ""
                        let cellRect = CGRect(x: startX + CGFloat(cIdx) * cellW, y: y, width: cellW, height: cellH)
                        (rIdx == 0 ? UIColor.systemBlue.withAlphaComponent(0.12) : UIColor.white.withAlphaComponent(0.85)).setFill()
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
                let label = tape.label.trimmingCharacters(in: .whitespacesAndNewlines)
                if !label.isEmpty {
                    let para = NSMutableParagraphStyle()
                    para.alignment = .center
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: UIFont.systemFont(ofSize: 13, weight: .semibold),
                        .foregroundColor: UIColor.white,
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
        }

        return url
    }

    static func drawPaperPatternPublic(
        in cg: CGContext,
        rect: CGRect,
        style: PaperStyle,
        color: UIColor,
        isDark: Bool = false
    ) {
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
