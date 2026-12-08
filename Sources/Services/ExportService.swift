import Foundation
import UIKit
import PencilKit

enum ExportService {
    static func sanitizedFileName(_ raw: String, fallback: String = "Note") -> String {
        let invalid = CharacterSet(charactersIn: "/\\?%*|\"<>:")
        let cleaned = raw
            .components(separatedBy: invalid)
            .joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? fallback : String(cleaned.prefix(60))
    }

    static func exportMarkdown(note: Note) throws -> URL {
        let title = note.displayTitle
        let md = """
        # \(title)

        \(note.bodyText)
        """
        let fileName = "\(sanitizedFileName(title)).md"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        try md.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    static func exportPDF(note: Note, drawing: PKDrawing, canvasWidth: CGFloat = 820) throws -> URL {
        let pageWidth: CGFloat = max(canvasWidth, 612)
        let drawingBottom = drawing.bounds.isNull ? 0 : drawing.bounds.maxY + 80
        let pageHeight: CGFloat = max(CGFloat(note.canvasHeight), drawingBottom, 1100)
        let pageRect = CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight)

        let renderer = UIGraphicsPDFRenderer(bounds: pageRect)
        let data = renderer.pdfData { ctx in
            ctx.beginPage()
            let cg = ctx.cgContext

            // 1. Crisp white paper background
            UIColor.white.setFill()
            cg.fill(pageRect)

            // 2. Paper pattern
            drawPaperPattern(in: cg, rect: pageRect, style: note.paperStyle)

            // 3. Title & timestamp
            let marginX: CGFloat = 44
            var cursorY: CGFloat = 44

            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 28, weight: .bold),
                .foregroundColor: UIColor.black
            ]
            let titleRect = CGRect(x: marginX, y: cursorY, width: pageWidth - marginX * 2, height: 40)
            note.displayTitle.draw(in: titleRect, withAttributes: titleAttrs)
            cursorY += 42

            let df = DateFormatter()
            df.dateStyle = .medium
            df.timeStyle = .short
            let dateStr = df.string(from: note.updatedAt)
            let metaAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 12, weight: .regular),
                .foregroundColor: UIColor.darkGray
            ]
            dateStr.draw(at: CGPoint(x: marginX, y: cursorY), withAttributes: metaAttrs)
            cursorY += 28

            // 4. Body text
            let paragraphStyle = NSMutableParagraphStyle()
            paragraphStyle.lineSpacing = 8
            let bodyAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 17, weight: .regular),
                .foregroundColor: UIColor(white: 0.12, alpha: 1.0),
                .paragraphStyle: paragraphStyle
            ]
            let bodyRect = CGRect(
                x: marginX,
                y: cursorY,
                width: pageWidth - marginX * 2,
                height: pageHeight - cursorY - 40
            )
            note.bodyText.draw(in: bodyRect, withAttributes: bodyAttrs)

            // 5. Handwriting overlay rendered in light appearance so dark ink stays black
            if !drawing.strokes.isEmpty {
                var inkImage: UIImage?
                UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                    inkImage = drawing.image(from: pageRect, scale: 2.0)
                }
                inkImage?.draw(in: pageRect)
            }
        }

        let fileName = "\(sanitizedFileName(note.displayTitle)).pdf"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        try data.write(to: url, options: .atomic)
        return url
    }

    private static func drawPaperPattern(in cg: CGContext, rect: CGRect, style: PaperStyle) {
        cg.saveGState()
        defer { cg.restoreGState() }

        let lineColor = UIColor(white: 0.86, alpha: 1.0).cgColor
        cg.setStrokeColor(lineColor)
        cg.setFillColor(UIColor(white: 0.78, alpha: 1.0).cgColor)
        cg.setLineWidth(0.75)

        switch style {
        case .blank:
            break
        case .lined:
            let spacing: CGFloat = 34
            var y: CGFloat = 110
            while y < rect.height - 20 {
                cg.move(to: CGPoint(x: 32, y: y))
                cg.addLine(to: CGPoint(x: rect.width - 32, y: y))
                y += spacing
            }
            cg.strokePath()
        case .grid:
            let spacing: CGFloat = 28
            var x: CGFloat = spacing
            while x < rect.width {
                cg.move(to: CGPoint(x: x, y: 0))
                cg.addLine(to: CGPoint(x: x, y: rect.height))
                x += spacing
            }
            var y: CGFloat = spacing
            while y < rect.height {
                cg.move(to: CGPoint(x: 0, y: y))
                cg.addLine(to: CGPoint(x: rect.width, y: y))
                y += spacing
            }
            cg.strokePath()
        case .dotted:
            let spacing: CGFloat = 28
            var y: CGFloat = spacing
            while y < rect.height {
                var x: CGFloat = spacing
                while x < rect.width {
                    cg.fillEllipse(in: CGRect(x: x - 1.1, y: y - 1.1, width: 2.2, height: 2.2))
                    x += spacing
                }
                y += spacing
            }
        }
    }
}
