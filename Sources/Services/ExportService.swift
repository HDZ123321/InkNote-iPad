import Foundation
import UIKit
import PencilKit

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
        var sections: [String] = ["# \(draft.displayTitle)"]

        if !draft.textItems.isEmpty {
            sections.append("## 文本内容")
            for item in draft.textItems {
                sections.append(item.text)
            }
        }

        if !draft.mindMaps.isEmpty {
            sections.append("## 思维导图")
            for map in draft.mindMaps {
                sections.append(renderMindMapMarkdown(node: map.root, level: 0))
            }
        }

        if !draft.recognizedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sections.append("## 手写识别文本")
            sections.append(draft.recognizedText)
        }

        let content = sections.joined(separator: "\n\n")
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(sanitizedFileName(draft.displayTitle)).md")
        try content.write(to: url, atomically: true, encoding: .utf8)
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
        // Compute tight bounding rect enclosing all ink + objects, with fallback
        var contentRect = drawing.bounds.isNull ? CGRect.null : drawing.bounds

        for item in draft.textItems {
            let r = CGRect(x: item.x, y: item.y, width: item.width, height: 180)
            contentRect = contentRect.isNull ? r : contentRect.union(r)
        }
        for img in draft.imageItems {
            let r = CGRect(x: img.x, y: img.y, width: img.width, height: img.height)
            contentRect = contentRect.isNull ? r : contentRect.union(r)
        }
        for map in draft.mindMaps {
            let r = CGRect(x: map.x, y: map.y, width: 640, height: 340)
            contentRect = contentRect.isNull ? r : contentRect.union(r)
        }

        if contentRect.isNull || contentRect.width < 10 || contentRect.height < 10 {
            contentRect = CGRect(x: 900, y: 900, width: 1000, height: 1200)
        } else {
            contentRect = contentRect.insetBy(dx: -80, dy: -80)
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

            // Background
            draft.canvasTheme.uiColor.setFill()
            cg.fill(pageRect)

            // Paper pattern
            drawPaperPattern(in: cg, rect: pageRect, style: draft.paperStyle, color: draft.canvasTheme.patternStrokeColor)

            // Images
            for imgItem in draft.imageItems {
                if let uiImage = loadImage(imgItem.fileName) {
                    let r = CGRect(
                        x: imgItem.x + originOffset.x,
                        y: imgItem.y + originOffset.y,
                        width: imgItem.width,
                        height: imgItem.height
                    )
                    uiImage.draw(in: r)
                }
            }

            // Text items
            for textItem in draft.textItems {
                let r = CGRect(
                    x: textItem.x + originOffset.x,
                    y: textItem.y + originOffset.y,
                    width: textItem.width,
                    height: 600
                )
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

            // Mind maps summary outline on PDF
            for map in draft.mindMaps {
                let summary = renderMindMapMarkdown(node: map.root, level: 0)
                let r = CGRect(
                    x: map.x + originOffset.x,
                    y: map.y + originOffset.y,
                    width: 560,
                    height: 500
                )
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 16, weight: .medium),
                    .foregroundColor: draft.canvasTheme.isDark ? UIColor.white : UIColor.black
                ]
                summary.draw(in: r, withAttributes: attrs)
            }

            // PencilKit ink
            if !drawing.strokes.isEmpty {
                let appearance: UIUserInterfaceStyle = draft.canvasTheme.isDark ? .dark : .light
                var inkImage: UIImage?
                UITraitCollection(userInterfaceStyle: appearance).performAsCurrent {
                    inkImage = drawing.image(from: contentRect, scale: 2.0)
                }
                inkImage?.draw(in: CGRect(origin: .zero, size: contentRect.size))
            }
        }

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(sanitizedFileName(draft.displayTitle)).pdf")
        try data.write(to: url, options: .atomic)
        return url
    }

    private static func drawPaperPattern(in cg: CGContext, rect: CGRect, style: PaperStyle, color: UIColor) {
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
        }
    }
}
