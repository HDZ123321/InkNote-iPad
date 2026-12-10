import Foundation
import PDFKit
import PencilKit
import UIKit

struct PDFSearchMatch: Identifiable {
    let id = UUID()
    let pageIndex: Int
    let snippet: String
}

enum PDFDocumentService {
    /// Renders a PDF page cleanly into a UIImage for fast crisp display beneath PKCanvasView (handles cropBox + rotation cleanly!).
    static func renderPage(_ page: PDFPage, targetWidth: CGFloat = 1600) -> UIImage {
        let cropBox = page.bounds(for: .cropBox)
        let rot = ((page.rotation % 360) + 360) % 360
        let isQuarterTurn = (rot == 90 || rot == 270)
        let displayW = max(1, isQuarterTurn ? cropBox.height : cropBox.width)
        let displayH = max(1, isQuarterTurn ? cropBox.width : cropBox.height)
        let scale = targetWidth / displayW
        let size = CGSize(width: (displayW * scale).rounded(), height: (displayH * scale).rounded())

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.5
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))

            ctx.cgContext.saveGState()
            ctx.cgContext.translateBy(x: 0, y: size.height)
            ctx.cgContext.scaleBy(x: scale, y: -scale)
            ctx.cgContext.concatenate(page.transform(for: .cropBox))
            page.draw(with: .cropBox, to: ctx.cgContext)
            ctx.cgContext.restoreGState()
        }
    }

    /// Searches native PDF text across all pages.
    static func searchText(in document: PDFDocument, query: String) -> [PDFSearchMatch] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var matches: [PDFSearchMatch] = []
        for idx in 0..<document.pageCount {
            guard let text = document.page(at: idx)?.string,
                  let range = text.range(of: trimmed, options: .caseInsensitive) else {
                continue
            }
            let start = text.index(range.lowerBound, offsetBy: -24, limitedBy: text.startIndex) ?? text.startIndex
            let end = text.index(range.upperBound, offsetBy: 40, limitedBy: text.endIndex) ?? text.endIndex
            let snippet = String(text[start..<end])
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            matches.append(PDFSearchMatch(pageIndex: idx, snippet: snippet))
        }
        return matches
    }

    /// Exports a multi-page Paged/PDF draft with every page's PencilKit annotations baked in.
    static func exportAnnotatedPDF(
        draft: Draft,
        sourceDocument: PDFDocument?,
        loadPageDrawing: (UUID) -> PKDrawing
    ) throws -> URL {
        let defaultPageSize = CGSize(width: 794, height: 1123) // A4 @ ~96dpi
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: defaultPageSize))

        let data = renderer.pdfData { ctx in
            let pages = draft.pages.isEmpty ? [DraftPage(paperStyle: draft.paperStyle)] : draft.pages
            for pageItem in pages {
                let pageSize: CGSize
                let pdfPage: PDFPage?
                if let pdfIdx = pageItem.pdfPageIndex, let doc = sourceDocument, let p = doc.page(at: pdfIdx) {
                    pdfPage = p
                    let media = p.bounds(for: .mediaBox)
                    pageSize = CGSize(width: max(media.width, 400), height: max(media.height, 400))
                } else {
                    pdfPage = nil
                    pageSize = defaultPageSize
                }

                let pageRect = CGRect(origin: .zero, size: pageSize)
                ctx.beginPage(withBounds: pageRect, pageInfo: [:])
                let cg = ctx.cgContext

                UIColor.white.setFill()
                cg.fill(pageRect)

                if let pdfPage {
                    cg.saveGState()
                    cg.translateBy(x: 0, y: pageSize.height)
                    cg.scaleBy(x: 1, y: -1)
                    pdfPage.draw(with: .mediaBox, to: cg)
                    cg.restoreGState()
                } else {
                    ExportService.drawPaperPatternPublic(
                        in: cg,
                        rect: pageRect,
                        style: pageItem.paperStyle,
                        color: UIColor.black.withAlphaComponent(0.10)
                    )
                }

                let drawing = loadPageDrawing(pageItem.id)
                if !drawing.strokes.isEmpty
                    && pageRect.width.isFinite
                    && pageRect.height.isFinite
                    && pageRect.width > 0
                    && pageRect.height > 0 {
                    let maxExportDim: CGFloat = 4096
                    let safeInkScale = max(0.1, min(2.0, maxExportDim / max(pageRect.width, pageRect.height, 1.0)))
                    var inkImage: UIImage?
                    UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                        inkImage = drawing.image(from: pageRect, scale: safeInkScale)
                    }
                    inkImage?.draw(in: pageRect)
                }
            }
        }

        let fileName = "\(ExportService.sanitizedFileName(draft.displayTitle)).pdf"
        let outURL = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        try data.write(to: outURL, options: .atomic)
        return outURL
    }
}
