import Foundation
import PDFKit
import PencilKit
import UIKit

struct PDFSearchMatch: Identifiable, Sendable {
    let id = UUID()
    let pageIndex: Int
    let snippet: String
}

enum PDFDocumentService {
    struct ExportPageSpec: Sendable {
        let id: UUID
        let pdfPageIndex: Int?
        let paperStyle: PaperStyle
        let rotationDegrees: Int
        let drawingURL: URL?
        let pendingDrawingData: Data?

        init(
            id: UUID,
            pdfPageIndex: Int?,
            paperStyle: PaperStyle,
            rotationDegrees: Int = 0,
            drawingURL: URL?,
            pendingDrawingData: Data?
        ) {
            self.id = id
            self.pdfPageIndex = pdfPageIndex
            self.paperStyle = paperStyle
            self.rotationDegrees = rotationDegrees
            self.drawingURL = drawingURL
            self.pendingDrawingData = pendingDrawingData
        }
    }

    /// Returns the upright display dimensions of a PDF page using its `.cropBox` and rotation.
    static func displaySize(for page: PDFPage) -> CGSize {
        let cropBox = page.bounds(for: .cropBox)
        let rot = ((page.rotation % 360) + 360) % 360
        let isQuarterTurn = (rot == 90 || rot == 270)
        let w = max(1, isQuarterTurn ? cropBox.height : cropBox.width)
        let h = max(1, isQuarterTurn ? cropBox.width : cropBox.height)
        return CGSize(width: w, height: h)
    }

    /// Canonical editor canvas coordinate space shared by `PagedPDFEditorView`, thumbnails, and PDF export.
    static func editorCanvasSize(for page: PDFPage?) -> CGSize {
        guard let page else {
            return CGSize(width: 820, height: 1160)
        }
        let display = displaySize(for: page)
        let w: CGFloat = 920
        let rawH = (w * display.height / max(display.width, 1)).rounded()
        // Allow true 16:9 widescreen slides (920x518) without distorting annotation aspect ratio
        let h = max(240, min(4800, rawH))
        return CGSize(width: w, height: h)
    }

    /// Renders a PDF page cleanly into a UIImage for fast crisp display beneath PKCanvasView (handles cropBox + rotation cleanly!).
    static func renderPage(_ page: PDFPage, targetWidth: CGFloat = 1600) -> UIImage {
        autoreleasepool {
            let display = displaySize(for: page)
            let renderScale: CGFloat = 1.5
            let maxPixelDim: CGFloat = 3600
            let maxLogicalDim = maxPixelDim / renderScale
            let rawScale = targetWidth / display.width
            let cappedScale = min(rawScale, maxLogicalDim / max(display.width, display.height))
            let scale = max(0.1, cappedScale)
            let size = CGSize(
                width: max(1, (display.width * scale).rounded()),
                height: max(1, (display.height * scale).rounded())
            )

            let format = UIGraphicsImageRendererFormat()
            format.scale = renderScale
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
    }

    /// Searches native PDF text across all pages (up to 5 matches per page, 200 matches total).
    static func searchText(in document: PDFDocument, query: String) -> [PDFSearchMatch] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var matches: [PDFSearchMatch] = []
        let maxTotalMatches = 200
        let maxMatchesPerPage = 5
        for idx in 0..<document.pageCount {
            if Task.isCancelled || matches.count >= maxTotalMatches { break }
            autoreleasepool {
                guard let text = document.page(at: idx)?.string, !text.isEmpty else { return }
                var searchStart = text.startIndex
                var pageHits = 0
                while searchStart < text.endIndex,
                      pageHits < maxMatchesPerPage,
                      matches.count < maxTotalMatches,
                      let range = text.range(of: trimmed, options: .caseInsensitive, range: searchStart..<text.endIndex) {
                    let start = text.index(range.lowerBound, offsetBy: -24, limitedBy: text.startIndex) ?? text.startIndex
                    let end = text.index(range.upperBound, offsetBy: 40, limitedBy: text.endIndex) ?? text.endIndex
                    let snippet = String(text[start..<end])
                        .replacingOccurrences(of: "\n", with: " ")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    matches.append(PDFSearchMatch(pageIndex: idx, snippet: snippet))
                    pageHits += 1
                    searchStart = range.upperBound
                }
            }
        }
        return matches
    }

    /// Performs full-document PDF text search off the main thread using a dedicated PDFDocument instance.
    static func searchTextAsync(pdfURL: URL, query: String) async -> [PDFSearchMatch] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return await Task.detached(priority: .userInitiated) {
            if Task.isCancelled { return [] }
            guard let doc = PDFDocument(url: pdfURL) else { return [] }
            return searchText(in: doc, query: trimmed)
        }.value
    }

    @MainActor
    private static func renderDrawingCGImageOnMain(
        data: Data,
        editorRect: CGRect,
        scale: CGFloat,
        userInterfaceStyle: UIUserInterfaceStyle = .light
    ) -> CGImage? {
        autoreleasepool {
            guard let drawing = try? PKDrawing(data: data), !drawing.strokes.isEmpty else {
                return nil
            }
            var inkImage: UIImage?
            UITraitCollection(userInterfaceStyle: userInterfaceStyle).performAsCurrent {
                inkImage = drawing.image(from: editorRect, scale: scale)
            }
            return inkImage?.cgImage
        }
    }

    /// Exports a multi-page Paged/PDF draft with every page's PencilKit annotations baked in (must be called on MainActor).
    @MainActor
    static func exportAnnotatedPDF(
        draft: Draft,
        sourceDocument: PDFDocument?,
        loadPageDrawing: (UUID) -> PKDrawing
    ) throws -> URL {
        let outURL = try ExportService.makeUniqueExportURL(title: draft.displayTitle, ext: "pdf")
        let defaultPageSize = editorCanvasSize(for: nil)
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: defaultPageSize))

        try renderer.writePDF(to: outURL) { ctx in
            let pages = draft.pages.isEmpty ? [DraftPage(paperStyle: draft.paperStyle)] : draft.pages
            for pageItem in pages {
                autoreleasepool {
                    let basePageSize: CGSize
                    let pdfPage: PDFPage?
                    if let pdfIdx = pageItem.pdfPageIndex, let doc = sourceDocument, let p = doc.page(at: pdfIdx) {
                        pdfPage = p
                        basePageSize = displaySize(for: p)
                    } else {
                        pdfPage = nil
                        basePageSize = defaultPageSize
                    }
                    let rot = ((pageItem.rotationDegrees % 360) + 360) % 360
                    let isQuarter = (rot == 90 || rot == 270)
                    let pageSize = isQuarter ? CGSize(width: basePageSize.height, height: basePageSize.width) : basePageSize

                    let pageRect = CGRect(origin: .zero, size: pageSize)
                    ctx.beginPage(withBounds: pageRect, pageInfo: [:])
                    let cg = ctx.cgContext

                    let bgColor = (pdfPage == nil) ? draft.canvasTheme.uiColor : UIColor.white
                    bgColor.setFill()
                    cg.fill(pageRect)

                    if let pdfPage {
                        cg.saveGState()
                        if rot != 0 {
                            cg.translateBy(x: pageSize.width * 0.5, y: pageSize.height * 0.5)
                            cg.rotate(by: CGFloat(rot) * .pi / 180.0)
                            cg.translateBy(x: -basePageSize.width * 0.5, y: -basePageSize.height * 0.5)
                        }
                        cg.translateBy(x: 0, y: basePageSize.height)
                        cg.scaleBy(x: 1, y: -1)
                        cg.concatenate(pdfPage.transform(for: .cropBox))
                        pdfPage.draw(with: .cropBox, to: cg)
                        cg.restoreGState()
                    } else {
                        ExportService.drawPaperPatternPublic(
                            in: cg,
                            rect: pageRect,
                            style: pageItem.paperStyle,
                            color: draft.canvasTheme.patternStrokeColor,
                            isDark: draft.canvasTheme.isDark
                        )
                    }

                    let drawing = loadPageDrawing(pageItem.id)
                    let baseEditorSize = editorCanvasSize(for: pdfPage)
                    let rotatedEditorSize = isQuarter ? CGSize(width: baseEditorSize.height, height: baseEditorSize.width) : baseEditorSize
                    let editorRect = CGRect(origin: .zero, size: rotatedEditorSize)
                    if !drawing.strokes.isEmpty
                        && editorRect.width.isFinite
                        && editorRect.height.isFinite
                        && editorRect.width > 0
                        && editorRect.height > 0 {
                        let maxExportDim: CGFloat = 4096
                        let safeInkScale = max(0.1, min(2.0, maxExportDim / max(editorRect.width, editorRect.height, 1.0)))
                        let inkStyle: UIUserInterfaceStyle = (pdfPage == nil && draft.canvasTheme.isDark) ? .dark : .light
                        var inkImage: UIImage?
                        UITraitCollection(userInterfaceStyle: inkStyle).performAsCurrent {
                            inkImage = drawing.image(from: editorRect, scale: safeInkScale)
                        }
                        inkImage?.draw(in: pageRect)
                    }
                }
            }
        }

        return outURL
    }

    /// Streaming multi-page PDF exporter: draws PDF pages off-main into a streaming CoreGraphics PDF context,
    /// while safely hopping to MainActor solely for per-page `PKDrawing.image` rasterization (zero Jetsam OOM & zero background UIKit crashes).
    static func exportAnnotatedPDFAsync(
        displayTitle: String,
        sourcePDFURL: URL?,
        pages: [ExportPageSpec],
        canvasTheme: CanvasTheme = .pureWhite
    ) async throws -> URL {
        let outURL = try ExportService.makeUniqueExportURL(title: displayTitle, ext: "pdf")
        let defaultPageSize = editorCanvasSize(for: nil)

        return try await Task.detached(priority: .userInitiated) {
            let sourceDocument = sourcePDFURL.flatMap { PDFDocument(url: $0) }
            var initialMediaBox = CGRect(origin: .zero, size: defaultPageSize)
            guard let pdfContext = CGContext(outURL as CFURL, mediaBox: &initialMediaBox, nil) else {
                throw NSError(
                    domain: "InkNote.PDFExport",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "无法创建 PDF 导出文件上下文"]
                )
            }

            let effectivePages = pages.isEmpty
                ? [ExportPageSpec(id: UUID(), pdfPageIndex: nil, paperStyle: .blank, drawingURL: nil, pendingDrawingData: nil)]
                : pages

            var didFail = false
            defer {
                pdfContext.closePDF()
                if didFail {
                    try? FileManager.default.removeItem(at: outURL)
                }
            }

            do {
                for pageSpec in effectivePages {
                    try Task.checkCancellation()

                    let pdfPage: PDFPage? = {
                        if let pdfIdx = pageSpec.pdfPageIndex,
                           let doc = sourceDocument,
                           let p = doc.page(at: pdfIdx) {
                            return p
                        }
                        return nil
                    }()
                    let basePageSize = pdfPage.map { displaySize(for: $0) } ?? defaultPageSize
                    let rot = ((pageSpec.rotationDegrees % 360) + 360) % 360
                    let isQuarter = (rot == 90 || rot == 270)
                    let pageSize = isQuarter ? CGSize(width: basePageSize.height, height: basePageSize.width) : basePageSize
                    let pageRect = CGRect(origin: .zero, size: pageSize)
                    let baseEditorSize = editorCanvasSize(for: pdfPage)
                    let rotatedEditorSize = isQuarter ? CGSize(width: baseEditorSize.height, height: baseEditorSize.width) : baseEditorSize
                    let editorRect = CGRect(origin: .zero, size: rotatedEditorSize)

                    let rawData = pageSpec.pendingDrawingData ?? pageSpec.drawingURL.flatMap { try? Data(contentsOf: $0) }
                    var inkCGImage: CGImage?
                    if let rawData, !rawData.isEmpty,
                       editorRect.width.isFinite, editorRect.height.isFinite,
                       editorRect.width > 0, editorRect.height > 0 {
                        let maxExportDim: CGFloat = 4096
                        let safeInkScale = max(0.1, min(2.0, maxExportDim / max(editorRect.width, editorRect.height, 1.0)))
                        let inkStyle: UIUserInterfaceStyle = (pdfPage == nil && canvasTheme.isDark) ? .dark : .light
                        inkCGImage = await renderDrawingCGImageOnMain(
                            data: rawData,
                            editorRect: editorRect,
                            scale: safeInkScale,
                            userInterfaceStyle: inkStyle
                        )
                    }

                    autoreleasepool {
                        var box = pageRect
                        let pageInfo: [CFString: Any] = [
                            kCGPDFContextMediaBox: Data(bytes: &box, count: MemoryLayout<CGRect>.size)
                        ]
                        pdfContext.beginPDFPage(pageInfo as CFDictionary)

                        let bgColor = (pdfPage == nil) ? canvasTheme.uiColor.cgColor : UIColor.white.cgColor
                        pdfContext.setFillColor(bgColor)
                        pdfContext.fill(pageRect)

                        if let pdfPage {
                            pdfContext.saveGState()
                            if rot != 0 {
                                // CoreGraphics PDF context is bottom-left Y-up; clockwise screen rotation is -rot
                                pdfContext.translateBy(x: pageSize.width * 0.5, y: pageSize.height * 0.5)
                                pdfContext.rotate(by: -CGFloat(rot) * .pi / 180.0)
                                pdfContext.translateBy(x: -basePageSize.width * 0.5, y: -basePageSize.height * 0.5)
                            }
                            pdfContext.concatenate(pdfPage.transform(for: .cropBox))
                            pdfPage.draw(with: .cropBox, to: pdfContext)
                            pdfContext.restoreGState()
                        } else {
                            // `drawPaperPatternPublic` assumes top-left UIKit coordinates
                            pdfContext.saveGState()
                            pdfContext.translateBy(x: 0, y: pageSize.height)
                            pdfContext.scaleBy(x: 1, y: -1)
                            ExportService.drawPaperPatternPublic(
                                in: pdfContext,
                                rect: pageRect,
                                style: pageSpec.paperStyle,
                                color: canvasTheme.patternStrokeColor,
                                isDark: canvasTheme.isDark
                            )
                            pdfContext.restoreGState()
                        }

                        if let inkCGImage {
                            // In CoreGraphics bottom-left PDF coordinates, CGContext.draw draws top-down CGImages upright.
                            pdfContext.draw(inkCGImage, in: pageRect)
                        }

                        pdfContext.endPDFPage()
                    }
                }
            } catch {
                didFail = true
                throw error
            }

            return outURL
        }.value
    }
}
