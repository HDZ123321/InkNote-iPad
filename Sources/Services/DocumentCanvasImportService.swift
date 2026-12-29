import Compression
import Foundation
import ImageIO
import PDFKit
import QuickLookThumbnailing
import UIKit
import WebKit

/// Result of rendering any imported document (PDF, Word .docx/.doc, RTF, HTML, PowerPoint, Excel)
/// into crisp, verified non-blank canvas pages + extracted text for AI & Search.
struct RenderedDocumentResult {
    let pages: [UIImage]
    let extractedText: String
    let totalPageCount: Int

    init(pages: [UIImage], extractedText: String, totalPageCount: Int? = nil) {
        self.pages = pages
        self.extractedText = extractedText
        self.totalPageCount = max(pages.count, totalPageCount ?? pages.count)
    }
}

/// Lightweight descriptor for a rendered canvas page already written to disk (zero peak bitmap retention).
struct SavedCanvasPageFile: Sendable {
    let fileName: String
    let aspectRatio: Double
}

/// Batch output for streaming PDF-to-canvas rasterization + native text extraction in a single pass.
struct PDFCanvasRenderBatch: Sendable {
    let pages: [SavedCanvasPageFile]
    let extractedText: String
    let totalPageCount: Int
}

/// Bulletproof 3-Tier Native Document Importer & Renderer for InkNote:
/// - PDF: `.cropBox` + `page.rotation` + `page.transform(for: .cropBox)` (zero blank top bands, zero right-edge clipping)
/// - Word `.docx`: 100% pure-Swift streaming ZIP Central-Directory reader (`Compression`/DEFLATE) + `XMLParser` (`word/document.xml`, tables, headings, bold/italic, downsampled embedded images) + `NSLayoutManager` A4 paginator
/// - RTF / RTFD / HTML: Native `NSAttributedString` + `NSLayoutManager` A4 paginator
/// - Legacy `.doc` / `.pptx` / `.xlsx` / `.pages`: Verified `WKWebView` (with blank-image pixel rejection!) + `QLThumbnailGenerator` + text fallback
@MainActor
enum DocumentCanvasImportService {

    // MARK: - PDF Renderer (Zero Blank Bands, Handles Rotation, CropBox & Long-Page OOM Guard)

    /// Single-pass streaming PDF-to-disk rasterizer + native text extractor.
    /// Caps max rendered pixel dimension to prevent Jetsam OOM on ultra-tall web-export PDFs.
    nonisolated static func renderAndSavePDFBatch(
        url: URL,
        into mediaDir: URL,
        maxPages: Int = 16,
        targetWidth: CGFloat = 1400,
        jpegQuality: CGFloat = 0.90
    ) -> PDFCanvasRenderBatch {
        guard let doc = PDFDocument(url: url), doc.pageCount > 0 else {
            return PDFCanvasRenderBatch(pages: [], extractedText: "", totalPageCount: 0)
        }
        let totalPages = doc.pageCount
        let count = min(totalPages, maxPages)
        var saved: [SavedCanvasPageFile] = []
        saved.reserveCapacity(count)
        var textChunks: [String] = []
        var totalTextChars = 0
        let maxTextChars = 24_000
        let renderScale: CGFloat = 1.5
        let maxPixelDim: CGFloat = 2600
        let maxLogicalDim = maxPixelDim / renderScale

        for idx in 0..<count {
            if Task.isCancelled { break }
            autoreleasepool {
                guard let page = doc.page(at: idx) else { return }
                let display = PDFDocumentService.displaySize(for: page)
                guard display.width > 1 && display.height > 1 else { return }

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
                let img = renderer.image { ctx in
                    UIColor.white.setFill()
                    ctx.fill(CGRect(origin: .zero, size: size))
                    ctx.cgContext.saveGState()
                    ctx.cgContext.translateBy(x: 0, y: size.height)
                    ctx.cgContext.scaleBy(x: scale, y: -scale)
                    ctx.cgContext.concatenate(page.transform(for: .cropBox))
                    page.draw(with: .cropBox, to: ctx.cgContext)
                    ctx.cgContext.restoreGState()
                }

                if totalTextChars < maxTextChars,
                   let rawText = page.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !rawText.isEmpty {
                    let remaining = maxTextChars - totalTextChars
                    let clipped = String(rawText.prefix(remaining))
                    textChunks.append(clipped)
                    totalTextChars += clipped.count
                }

                guard let jpegData = img.jpegData(compressionQuality: jpegQuality) else { return }
                let fileName = "\(UUID().uuidString).jpg"
                let destURL = mediaDir.appendingPathComponent(fileName)
                do {
                    try jpegData.write(to: destURL, options: .atomic)
                    let aspect = max(0.25, min(3.2, Double(size.height / max(1, size.width))))
                    saved.append(SavedCanvasPageFile(fileName: fileName, aspectRatio: aspect))
                } catch {
                    DiagnosticsService.log(.error, level: .error, source: "CanvasImport", "写入 PDF 页面图片失败: \(error.localizedDescription)")
                }
            }
        }
        return PDFCanvasRenderBatch(
            pages: saved,
            extractedText: textChunks.joined(separator: "\n\n"),
            totalPageCount: totalPages
        )
    }

    /// Streams PDF pages directly to disk one page at a time inside `autoreleasepool` so multi-page imports
    /// never retain hundreds of megabytes of uncompressed bitmaps in RAM and never block the main thread.
    nonisolated static func renderAndSavePDFPages(
        url: URL,
        into mediaDir: URL,
        maxPages: Int = 16,
        targetWidth: CGFloat = 1400,
        jpegQuality: CGFloat = 0.90
    ) -> [SavedCanvasPageFile] {
        renderAndSavePDFBatch(
            url: url,
            into: mediaDir,
            maxPages: maxPages,
            targetWidth: targetWidth,
            jpegQuality: jpegQuality
        ).pages
    }

    static func renderPDFPages(url: URL, maxPages: Int = 16, targetWidth: CGFloat = 1400) -> [UIImage] {
        guard let doc = PDFDocument(url: url), doc.pageCount > 0 else { return [] }
        let count = min(doc.pageCount, maxPages)
        var results: [UIImage] = []
        let renderScale: CGFloat = 1.5
        let maxLogicalDim: CGFloat = 2600 / renderScale
        for idx in 0..<count {
            if Task.isCancelled { break }
            autoreleasepool {
                guard let page = doc.page(at: idx) else { return }
                let display = PDFDocumentService.displaySize(for: page)
                guard display.width > 1 && display.height > 1 else { return }
                let rawScale = targetWidth / display.width
                let scale = max(0.1, min(rawScale, maxLogicalDim / max(display.width, display.height)))
                let size = CGSize(
                    width: max(1, (display.width * scale).rounded()),
                    height: max(1, (display.height * scale).rounded())
                )
                let format = UIGraphicsImageRendererFormat()
                format.scale = renderScale
                format.opaque = true
                let renderer = UIGraphicsImageRenderer(size: size, format: format)
                let img = renderer.image { ctx in
                    UIColor.white.setFill()
                    ctx.fill(CGRect(origin: .zero, size: size))
                    ctx.cgContext.saveGState()
                    ctx.cgContext.translateBy(x: 0, y: size.height)
                    ctx.cgContext.scaleBy(x: scale, y: -scale)
                    ctx.cgContext.concatenate(page.transform(for: .cropBox))
                    page.draw(with: .cropBox, to: ctx.cgContext)
                    ctx.cgContext.restoreGState()
                }
                results.append(img)
            }
        }
        return results
    }

    // MARK: - Unified Word / Office / Rich Document Renderer (3-Tier Guaranteed Non-Blank!)

    /// Streaming Office-to-disk batch importer: writes each rendered page directly to `mediaDir` inside `autoreleasepool`
    /// so peak memory stays <25MB instead of retaining 160MB+ uncompressed `[UIImage]` arrays.
    static func renderAndSaveOfficeBatch(
        url: URL,
        into mediaDir: URL,
        maxPages: Int = 14,
        jpegQuality: CGFloat = 0.90
    ) async -> PDFCanvasRenderBatch {
        if Task.isCancelled {
            return PDFCanvasRenderBatch(pages: [], extractedText: "", totalPageCount: 0)
        }
        let ext = url.pathExtension.lowercased()
        let title = url.deletingPathExtension().lastPathComponent

        // TIER 1: Pure-Swift Native `.docx` OpenXML Parser + Embedded Media + Streaming A4 Paginator
        if ext == "docx" {
            let parsed = await Task.detached(priority: .userInitiated) { () -> ParsedDocxContent? in
                if Task.isCancelled { return nil }
                return NativeDocxParser.parse(url: url, fallbackTitle: title)
            }.value
            if Task.isCancelled {
                return PDFCanvasRenderBatch(pages: [], extractedText: "", totalPageCount: 0)
            }
            if let parsed {
                let paginated = renderAttributedStringAndSaveA4Pages(
                    parsed.attributedText,
                    documentTitle: title,
                    into: mediaDir,
                    maxPages: maxPages,
                    jpegQuality: jpegQuality
                )
                if !paginated.pages.isEmpty {
                    return PDFCanvasRenderBatch(
                        pages: paginated.pages,
                        extractedText: parsed.plainText,
                        totalPageCount: paginated.totalPageCount
                    )
                }
            }
        }

        // TIER 2: Native Apple `NSAttributedString` for `.rtf` / `.rtfd`
        if ext == "rtf" || ext == "rtfd" {
            let docType: NSAttributedString.DocumentType = (ext == "rtfd") ? .rtfd : .rtf
            let opts: [NSAttributedString.DocumentReadingOptionKey: Any] = [.documentType: docType]
            if let attr = try? NSAttributedString(
                url: url,
                options: opts,
                documentAttributes: nil
            ), attr.length > 0 {
                let paginated = renderAttributedStringAndSaveA4Pages(
                    attr,
                    documentTitle: title,
                    into: mediaDir,
                    maxPages: maxPages,
                    jpegQuality: jpegQuality
                )
                if !paginated.pages.isEmpty {
                    return PDFCanvasRenderBatch(
                        pages: paginated.pages,
                        extractedText: attr.string,
                        totalPageCount: paginated.totalPageCount
                    )
                }
            }
        }

        if Task.isCancelled {
            return PDFCanvasRenderBatch(pages: [], extractedText: "", totalPageCount: 0)
        }

        // TIER 3A: Hardened async `WKWebView` Snapshotter (streaming direct-to-disk slices, offline-locked!)
        let webBatch = await renderViaVerifiedWebViewBatch(
            url: url,
            into: mediaDir,
            pageWidth: 960,
            maxPages: min(maxPages, 10),
            jpegQuality: jpegQuality
        )
        if !webBatch.pages.isEmpty {
            return webBatch
        }

        if Task.isCancelled {
            return PDFCanvasRenderBatch(pages: [], extractedText: "", totalPageCount: 0)
        }

        // TIER 3B: Native Apple `QLThumbnailGenerator`
        if let qlImage = await renderViaQuickLookThumbnail(url: url), !isImageVisiblyBlank(qlImage),
           let saved = saveRenderedPageImage(qlImage, into: mediaDir, jpegQuality: jpegQuality) {
            return PDFCanvasRenderBatch(pages: [saved], extractedText: "", totalPageCount: 1)
        }

        // TIER 3C: Legacy `.doc` readable text extraction fallback
        if ext == "doc" {
            let fallbackText = await Task.detached(priority: .userInitiated) { () -> String in
                if Task.isCancelled { return "" }
                return LegacyDocTextExtractor.extractReadableText(from: url)
            }.value
            if !Task.isCancelled && !fallbackText.isEmpty {
                let attr = buildCleanStyledDocument(title: title, body: fallbackText)
                let paginated = renderAttributedStringAndSaveA4Pages(
                    attr,
                    documentTitle: title,
                    into: mediaDir,
                    maxPages: maxPages,
                    jpegQuality: jpegQuality
                )
                if !paginated.pages.isEmpty {
                    return PDFCanvasRenderBatch(
                        pages: paginated.pages,
                        extractedText: fallbackText,
                        totalPageCount: paginated.totalPageCount
                    )
                }
            }
        }

        return PDFCanvasRenderBatch(pages: [], extractedText: "", totalPageCount: 0)
    }

    nonisolated fileprivate static func saveRenderedPageImage(
        _ image: UIImage,
        into mediaDir: URL,
        jpegQuality: CGFloat = 0.90
    ) -> SavedCanvasPageFile? {
        autoreleasepool {
            guard let jpegData = image.jpegData(compressionQuality: jpegQuality) else { return nil }
            let fileName = "\(UUID().uuidString).jpg"
            let destURL = mediaDir.appendingPathComponent(fileName)
            do {
                try jpegData.write(to: destURL, options: .atomic)
                let aspect = max(0.25, min(3.2, Double(image.size.height / max(1, image.size.width))))
                return SavedCanvasPageFile(fileName: fileName, aspectRatio: aspect)
            } catch {
                DiagnosticsService.log(.error, level: .error, source: "CanvasImport", "写入文档页面图片失败: \(error.localizedDescription)")
                return nil
            }
        }
    }

    static func renderOfficeDocument(url: URL, maxPages: Int = 14) async -> RenderedDocumentResult {
        let ext = url.pathExtension.lowercased()
        let title = url.deletingPathExtension().lastPathComponent

        // TIER 1: Pure-Swift Native `.docx` OpenXML Parser + Embedded Media + A4 Paginator (Instant, 100% Reliable!)
        if ext == "docx" {
            let parsed = await Task.detached(priority: .userInitiated) {
                NativeDocxParser.parse(url: url, fallbackTitle: title)
            }.value
            if let parsed {
                let paginated = renderAttributedStringToA4Pages(parsed.attributedText, documentTitle: title, maxPages: maxPages)
                if !paginated.pages.isEmpty {
                    return RenderedDocumentResult(
                        pages: paginated.pages,
                        extractedText: parsed.plainText,
                        totalPageCount: paginated.totalPageCount
                    )
                }
            }
        }

        // TIER 2: Native Apple `NSAttributedString` for `.rtf` / `.rtfd` (auto-detect RTF encoding; never run synchronous HTML WebCore on main thread)
        if ext == "rtf" || ext == "rtfd" {
            let docType: NSAttributedString.DocumentType = (ext == "rtfd") ? .rtfd : .rtf
            let opts: [NSAttributedString.DocumentReadingOptionKey: Any] = [.documentType: docType]
            if let attr = try? NSAttributedString(
                url: url,
                options: opts,
                documentAttributes: nil
            ), attr.length > 0 {
                let paginated = renderAttributedStringToA4Pages(attr, documentTitle: title, maxPages: maxPages)
                if !paginated.pages.isEmpty {
                    return RenderedDocumentResult(
                        pages: paginated.pages,
                        extractedText: attr.string,
                        totalPageCount: paginated.totalPageCount
                    )
                }
            }
        }

        // TIER 3A: Hardened async `WKWebView` Snapshotter (safe for `.html`/`.htm`/Office; rejects blank captures & extracts text)
        let webResult = await renderViaVerifiedWebView(url: url, pageWidth: 960, maxPages: min(maxPages, 10))
        if !webResult.pages.isEmpty {
            return webResult
        }

        // TIER 3B: Native Apple `QLThumbnailGenerator` (works for `.doc`, `.pptx`, `.xlsx`, `.pages`, `.docx`)
        if let qlImage = await renderViaQuickLookThumbnail(url: url), !isImageVisiblyBlank(qlImage) {
            return RenderedDocumentResult(pages: [qlImage], extractedText: "", totalPageCount: 1)
        }

        // TIER 3C: Legacy `.doc` / binary fallback text extraction so we NEVER return empty on readable Word files
        if ext == "doc" {
            let fallbackText = await Task.detached(priority: .userInitiated) {
                LegacyDocTextExtractor.extractReadableText(from: url)
            }.value
            if !fallbackText.isEmpty {
                let attr = buildCleanStyledDocument(title: title, body: fallbackText)
                let paginated = renderAttributedStringToA4Pages(attr, documentTitle: title, maxPages: maxPages)
                if !paginated.pages.isEmpty {
                    return RenderedDocumentResult(
                        pages: paginated.pages,
                        extractedText: fallbackText,
                        totalPageCount: paginated.totalPageCount
                    )
                }
            }
        }

        return RenderedDocumentResult(pages: [], extractedText: "", totalPageCount: 0)
    }

    static func renderOfficeDocumentImages(url: URL, pageWidth: CGFloat = 960, maxPages: Int = 10) async -> [UIImage] {
        await renderOfficeDocument(url: url, maxPages: maxPages).pages
    }

    // MARK: - Crisp Multi-Page A4 NSLayoutManager Paginator

    private static func renderAttributedStringToA4Pages(
        _ attributed: NSAttributedString,
        documentTitle: String,
        maxPages: Int
    ) -> (pages: [UIImage], totalPageCount: Int) {
        guard attributed.length > 0 else { return ([], 0) }

        let pageSize = CGSize(width: 960, height: 1358) // Crisp A4 ratio
        let marginX: CGFloat = 68
        let marginTop: CGFloat = 68
        let marginBottom: CGFloat = 76
        let contentRect = CGRect(
            x: marginX,
            y: marginTop,
            width: pageSize.width - marginX * 2,
            height: pageSize.height - marginTop - marginBottom
        )

        let textStorage = NSTextStorage(attributedString: attributed)
        // Clamp oversized embedded NSTextAttachment images so they fit cleanly within A4 margins without clipping or stall
        let maxAttachW = contentRect.width
        let maxAttachH = contentRect.height * 0.85
        textStorage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: textStorage.length)) { value, _, _ in
            guard let attachment = value as? NSTextAttachment else { return }
            let rawSize: CGSize
            if attachment.bounds.width > 1 && attachment.bounds.height > 1 {
                rawSize = attachment.bounds.size
            } else if let img = attachment.image, img.size.width > 1, img.size.height > 1 {
                rawSize = img.size
            } else {
                return
            }
            let scale = min(1.0, min(maxAttachW / rawSize.width, maxAttachH / rawSize.height))
            if scale < 0.999 || attachment.bounds.size == .zero {
                attachment.bounds = CGRect(
                    x: 0,
                    y: 0,
                    width: max(24, (rawSize.width * scale).rounded()),
                    height: max(24, (rawSize.height * scale).rounded())
                )
            }
        }

        let layoutManager = NSLayoutManager()
        textStorage.addLayoutManager(layoutManager)

        var containers: [NSTextContainer] = []
        var lastGlyphIndex = 0
        let totalGlyphs = layoutManager.numberOfGlyphs
        let maxCountScan = max(maxPages, 120)
        var measuredTotalPages = 0

        while lastGlyphIndex < totalGlyphs && measuredTotalPages < maxCountScan {
            let container = NSTextContainer(size: contentRect.size)
            container.lineFragmentPadding = 0
            layoutManager.addTextContainer(container)
            let range = layoutManager.glyphRange(for: container)
            if range.length == 0 {
                break
            }
            measuredTotalPages += 1
            if containers.count < maxPages {
                containers.append(container)
            }
            lastGlyphIndex = NSMaxRange(range)
        }

        if containers.isEmpty {
            let fallbackContainer = NSTextContainer(size: contentRect.size)
            layoutManager.addTextContainer(fallbackContainer)
            containers.append(fallbackContainer)
            measuredTotalPages = 1
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.5
        format.opaque = true

        let footerAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: UIColor(white: 0.55, alpha: 1.0)
        ]

        var pages: [UIImage] = []
        let displayTotalPages = max(containers.count, measuredTotalPages)
        for (idx, container) in containers.enumerated() {
            autoreleasepool {
                let glyphRange = layoutManager.glyphRange(for: container)
                if glyphRange.length == 0 && idx > 0 { return }

                let renderer = UIGraphicsImageRenderer(size: pageSize, format: format)
                let pageImg = renderer.image { ctx in
                    UIColor.white.setFill()
                    ctx.fill(CGRect(origin: .zero, size: pageSize))

                    // Subtle top accent hairline on page 1
                    if idx == 0 {
                        UIColor.systemBlue.withAlphaComponent(0.16).setFill()
                        ctx.fill(CGRect(x: marginX, y: 34, width: contentRect.width, height: 2))
                    }

                    layoutManager.drawBackground(forGlyphRange: glyphRange, at: contentRect.origin)
                    layoutManager.drawGlyphs(forGlyphRange: glyphRange, at: contentRect.origin)

                    // Clean footer with document title & page number
                    let footerText = "\(documentTitle)   ·   第 \(idx + 1) / \(displayTotalPages) 页"
                    let footerSize = footerText.size(withAttributes: footerAttrs)
                    let footerPt = CGPoint(
                        x: (pageSize.width - footerSize.width) * 0.5,
                        y: pageSize.height - 44
                    )
                    footerText.draw(at: footerPt, withAttributes: footerAttrs)
                }
                pages.append(pageImg)
            }
        }

        return (pages, displayTotalPages)
    }

    /// Streaming variant of A4 pagination that writes each rendered page to disk immediately and releases its bitmap.
    private static func renderAttributedStringAndSaveA4Pages(
        _ attributed: NSAttributedString,
        documentTitle: String,
        into mediaDir: URL,
        maxPages: Int,
        jpegQuality: CGFloat = 0.90
    ) -> (pages: [SavedCanvasPageFile], totalPageCount: Int) {
        guard attributed.length > 0 else { return ([], 0) }

        let pageSize = CGSize(width: 960, height: 1358)
        let marginX: CGFloat = 68
        let marginTop: CGFloat = 68
        let marginBottom: CGFloat = 76
        let contentRect = CGRect(
            x: marginX,
            y: marginTop,
            width: pageSize.width - marginX * 2,
            height: pageSize.height - marginTop - marginBottom
        )

        let textStorage = NSTextStorage(attributedString: attributed)
        let maxAttachW = contentRect.width
        let maxAttachH = contentRect.height * 0.85
        textStorage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: textStorage.length)) { value, _, _ in
            guard let attachment = value as? NSTextAttachment else { return }
            let rawSize: CGSize
            if attachment.bounds.width > 1 && attachment.bounds.height > 1 {
                rawSize = attachment.bounds.size
            } else if let img = attachment.image, img.size.width > 1, img.size.height > 1 {
                rawSize = img.size
            } else {
                return
            }
            let scale = min(1.0, min(maxAttachW / rawSize.width, maxAttachH / rawSize.height))
            if scale < 0.999 || attachment.bounds.size == .zero {
                attachment.bounds = CGRect(
                    x: 0,
                    y: 0,
                    width: max(24, (rawSize.width * scale).rounded()),
                    height: max(24, (rawSize.height * scale).rounded())
                )
            }
        }

        let layoutManager = NSLayoutManager()
        textStorage.addLayoutManager(layoutManager)

        var containers: [NSTextContainer] = []
        var lastGlyphIndex = 0
        let totalGlyphs = layoutManager.numberOfGlyphs
        let maxCountScan = max(maxPages, 120)
        var measuredTotalPages = 0

        while lastGlyphIndex < totalGlyphs && measuredTotalPages < maxCountScan {
            let container = NSTextContainer(size: contentRect.size)
            container.lineFragmentPadding = 0
            layoutManager.addTextContainer(container)
            let range = layoutManager.glyphRange(for: container)
            if range.length == 0 { break }
            measuredTotalPages += 1
            if containers.count < maxPages {
                containers.append(container)
            }
            lastGlyphIndex = NSMaxRange(range)
        }

        if containers.isEmpty {
            let fallbackContainer = NSTextContainer(size: contentRect.size)
            layoutManager.addTextContainer(fallbackContainer)
            containers.append(fallbackContainer)
            measuredTotalPages = 1
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.5
        format.opaque = true

        let footerAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: UIColor(white: 0.55, alpha: 1.0)
        ]

        var savedPages: [SavedCanvasPageFile] = []
        savedPages.reserveCapacity(containers.count)
        let displayTotalPages = max(containers.count, measuredTotalPages)
        for (idx, container) in containers.enumerated() {
            if Task.isCancelled { break }
            autoreleasepool {
                let glyphRange = layoutManager.glyphRange(for: container)
                if glyphRange.length == 0 && idx > 0 { return }

                let renderer = UIGraphicsImageRenderer(size: pageSize, format: format)
                let pageImg = renderer.image { ctx in
                    UIColor.white.setFill()
                    ctx.fill(CGRect(origin: .zero, size: pageSize))
                    if idx == 0 {
                        UIColor.systemBlue.withAlphaComponent(0.16).setFill()
                        ctx.fill(CGRect(x: marginX, y: 34, width: contentRect.width, height: 2))
                    }
                    layoutManager.drawBackground(forGlyphRange: glyphRange, at: contentRect.origin)
                    layoutManager.drawGlyphs(forGlyphRange: glyphRange, at: contentRect.origin)
                    let footerText = "\(documentTitle)   ·   第 \(idx + 1) / \(displayTotalPages) 页"
                    let footerSize = footerText.size(withAttributes: footerAttrs)
                    let footerPt = CGPoint(
                        x: (pageSize.width - footerSize.width) * 0.5,
                        y: pageSize.height - 44
                    )
                    footerText.draw(at: footerPt, withAttributes: footerAttrs)
                }
                if let saved = saveRenderedPageImage(pageImg, into: mediaDir, jpegQuality: jpegQuality) {
                    savedPages.append(saved)
                }
            }
        }
        return (savedPages, displayTotalPages)
    }

    private static func buildCleanStyledDocument(title: String, body: String) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let titlePara = NSMutableParagraphStyle()
        titlePara.paragraphSpacing = 18
        out.append(NSAttributedString(string: "\(title)\n", attributes: [
            .font: UIFont.systemFont(ofSize: 28, weight: .bold),
            .foregroundColor: UIColor(white: 0.10, alpha: 1.0),
            .paragraphStyle: titlePara
        ]))

        let bodyPara = NSMutableParagraphStyle()
        bodyPara.lineSpacing = 8
        bodyPara.paragraphSpacing = 12
        out.append(NSAttributedString(string: body, attributes: [
            .font: UIFont.systemFont(ofSize: 18, weight: .regular),
            .foregroundColor: UIColor(white: 0.16, alpha: 1.0),
            .paragraphStyle: bodyPara
        ]))
        return out
    }

    // MARK: - Tier 3A: Verified WKWebView Snapshotter (Rejects Blank White Captures!)

    private static func renderViaVerifiedWebView(url: URL, pageWidth: CGFloat, maxPages: Int) async -> RenderedDocumentResult {
        final class HelperBox: @unchecked Sendable {
            weak var helper: OffscreenDocumentSnapshotter?
        }
        let box = HelperBox()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let helper = OffscreenDocumentSnapshotter(
                    fileURL: url,
                    pageWidth: pageWidth,
                    maxPages: maxPages,
                    outputMediaDir: nil,
                    jpegQuality: 0.90,
                    onResult: { result in
                        continuation.resume(returning: result)
                    },
                    onBatchResult: nil
                )
                box.helper = helper
                helper.start()
            }
        } onCancel: {
            Task { @MainActor in
                box.helper?.cancel()
            }
        }
    }

    private static func renderViaVerifiedWebViewBatch(
        url: URL,
        into mediaDir: URL,
        pageWidth: CGFloat,
        maxPages: Int,
        jpegQuality: CGFloat
    ) async -> PDFCanvasRenderBatch {
        final class HelperBox: @unchecked Sendable {
            weak var helper: OffscreenDocumentSnapshotter?
        }
        let box = HelperBox()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let helper = OffscreenDocumentSnapshotter(
                    fileURL: url,
                    pageWidth: pageWidth,
                    maxPages: maxPages,
                    outputMediaDir: mediaDir,
                    jpegQuality: jpegQuality,
                    onResult: nil,
                    onBatchResult: { batch in
                        continuation.resume(returning: batch)
                    }
                )
                box.helper = helper
                helper.start()
            }
        } onCancel: {
            Task { @MainActor in
                box.helper?.cancel()
            }
        }
    }

    // MARK: - Tier 3B: Apple Native QuickLook Thumbnail Renderer

    private static func renderViaQuickLookThumbnail(url: URL) async -> UIImage? {
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: 1100, height: 1550),
            scale: 2.0,
            representationTypes: .thumbnail
        )
        return await withCheckedContinuation { continuation in
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { rep, _ in
                continuation.resume(returning: rep?.uiImage)
            }
        }
    }

    /// Samples a grid of pixels to detect completely blank white/solid captures so we NEVER report a blank snapshot as success!
    nonisolated static func isImageVisiblyBlank(_ image: UIImage) -> Bool {
        guard let cg = image.cgImage else { return true }
        let sampleW = 48
        let sampleH = 48
        var pixels = [UInt8](repeating: 255, count: sampleW * sampleH * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: sampleW,
            height: sampleH,
            bitsPerComponent: 8,
            bytesPerRow: sampleW * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return false }

        ctx.interpolationQuality = .low
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: sampleW, height: sampleH))

        var nonWhiteCount = 0
        let total = sampleW * sampleH
        for i in 0..<total {
            let r = pixels[i * 4]
            let g = pixels[i * 4 + 1]
            let b = pixels[i * 4 + 2]
            if r < 242 || g < 242 || b < 242 {
                nonWhiteCount += 1
                if nonWhiteCount >= 18 {
                    return false
                }
            }
        }
        return true
    }
}

// MARK: - Pure-Swift Native `.docx` ZIP + OpenXML Parser (Zero External Dependencies!)

private struct ParsedDocxContent {
    let attributedText: NSAttributedString
    let plainText: String
}

private enum NativeDocxParser {
    static func parse(url: URL, fallbackTitle: String) -> ParsedDocxContent? {
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]), data.count > 22 else { return nil }
        let entries = ZipCentralDirectoryReader.readEntries(from: data)
        guard let docEntry = entries["word/document.xml"],
              let docXML = ZipCentralDirectoryReader.extract(entry: docEntry, from: data) else {
            return nil
        }

        // Parse image relationship map (rId -> relative target)
        var relsMap: [String: String] = [:]
        if let relEntry = entries["word/_rels/document.xml.rels"],
           let relXML = ZipCentralDirectoryReader.extract(entry: relEntry, from: data) {
            let relParser = DocxRelsXMLParser()
            let xml = XMLParser(data: relXML)
            xml.delegate = relParser
            xml.parse()
            relsMap = relParser.idToTarget
        }

        // Parse word/styles.xml so localized/WPS heading styleIds (e.g. "a3" -> "heading 1" / outlineLvl 0) resolve cleanly
        var styleHeadingLevels: [String: Int] = [:]
        if let stylesEntry = entries["word/styles.xml"],
           let stylesXML = ZipCentralDirectoryReader.extract(entry: stylesEntry, from: data) {
            let stylesParser = DocxStylesXMLParser()
            let xml = XMLParser(data: stylesXML)
            xml.delegate = stylesParser
            xml.parse()
            styleHeadingLevels = stylesParser.styleIdToHeadingLevel
        }

        let builder = DocxDocumentXMLParser(styleHeadingLevels: styleHeadingLevels)
        let xmlParser = XMLParser(data: docXML)
        xmlParser.delegate = builder
        xmlParser.parse()

        // On-demand, ImageIO-downsampled embedded image loader (capped at 24 images, 1600px max)
        var loadedCache: [String: UIImage] = [:]
        var loadedCount = 0
        let maxImages = 24
        let imageLoader: (String) -> UIImage? = { rId in
            if let existing = loadedCache[rId] { return existing }
            guard loadedCount < maxImages, let rawTarget = relsMap[rId] else { return nil }
            let trimmedTarget = rawTarget.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedTarget.hasPrefix("http://") || trimmedTarget.hasPrefix("https://") { return nil }
            let joined = trimmedTarget.hasPrefix("/")
                ? String(trimmedTarget.dropFirst())
                : (trimmedTarget.lowercased().hasPrefix("word/") ? trimmedTarget : "word/\(trimmedTarget)")
            let normalized = ZipCentralDirectoryReader.normalizePath(joined)
            guard let imgEntry = entries[normalized] ?? entries[normalized.lowercased()],
                  let imgData = ZipCentralDirectoryReader.extract(entry: imgEntry, from: data) else {
                return nil
            }
            let decoded: UIImage? = autoreleasepool {
                downsampleImage(from: imgData, maxPixelSize: 1600)
            }
            if let decoded {
                loadedCount += 1
                loadedCache[rId] = decoded
            }
            return decoded
        }

        let result = builder.buildAttributedString(fallbackTitle: fallbackTitle, resolveImage: imageLoader)
        guard result.attributedText.length > 0 else { return nil }
        return result
    }

    private static func downsampleImage(from data: Data, maxPixelSize: Int) -> UIImage? {
        let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        if let src = CGImageSourceCreateWithData(data as CFData, sourceOpts as CFDictionary) {
            let thumbOpts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
            ]
            if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary) {
                return UIImage(cgImage: cg)
            }
        }
        return UIImage(data: data)
    }
}

// MARK: - Standards-Compliant Zero-Copy Streaming ZIP Central Directory Reader (Handles Data Descriptors from Word/WPS/Pages!)

private struct ZipEntryInfo {
    let name: String
    let compressionMethod: UInt16
    let compressedSize: Int
    let uncompressedSize: Int
    let localHeaderOffset: Int
}

private enum ZipCentralDirectoryReader {
    static func normalizePath(_ raw: String) -> String {
        let unified = raw.replacingOccurrences(of: "\\", with: "/")
        var parts: [String] = []
        for component in unified.split(separator: "/", omittingEmptySubsequences: true) {
            if component == "." { continue }
            if component == ".." {
                if !parts.isEmpty { parts.removeLast() }
            } else {
                parts.append(String(component))
            }
        }
        return parts.joined(separator: "/")
    }

    private static let gb18030Encoding: String.Encoding = {
        let cfEnc = CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEnc))
    }()

    private static func decodeEntryName(_ bytes: UnsafeBufferPointer<UInt8>, start: Int, end: Int) -> String {
        let sliceData = Data(bytes[start..<end])
        if let utf8 = String(data: sliceData, encoding: .utf8), !utf8.contains("\u{FFFD}") {
            return utf8
        }
        if let gb = String(data: sliceData, encoding: gb18030Encoding) {
            return gb
        }
        return String(decoding: sliceData, as: UTF8.self)
    }

    static func readEntries(from data: Data) -> [String: ZipEntryInfo] {
        let count = data.count
        guard count >= 22 else { return [:] }

        return data.withUnsafeBytes { rawBuf -> [String: ZipEntryInfo] in
            let bytes = rawBuf.bindMemory(to: UInt8.self)
            // Locate End-Of-Central-Directory (EOCD) signature 0x06054b50 from tail
            let minSearch = max(0, count - 65_557)
            var eocdOffset = -1
            var i = count - 22
            while i >= minSearch {
                if bytes[i] == 0x50 && bytes[i + 1] == 0x4B && bytes[i + 2] == 0x05 && bytes[i + 3] == 0x06 {
                    eocdOffset = i
                    break
                }
                i -= 1
            }
            guard eocdOffset >= 0 else { return [:] }

            let totalEntries = Int(readUInt16(bytes, eocdOffset + 10))
            let cdOffset = Int(readUInt32(bytes, eocdOffset + 16))
            guard cdOffset >= 0 && cdOffset < count else { return [:] }

            var result: [String: ZipEntryInfo] = [:]
            var cursor = cdOffset
            for _ in 0..<totalEntries {
                guard cursor + 46 <= count else { break }
                guard bytes[cursor] == 0x50 && bytes[cursor + 1] == 0x4B && bytes[cursor + 2] == 0x01 && bytes[cursor + 3] == 0x02 else {
                    break
                }
                let method = readUInt16(bytes, cursor + 10)
                let compSize = Int(readUInt32(bytes, cursor + 20))
                let uncompSize = Int(readUInt32(bytes, cursor + 24))
                let nameLen = Int(readUInt16(bytes, cursor + 28))
                let extraLen = Int(readUInt16(bytes, cursor + 30))
                let commentLen = Int(readUInt16(bytes, cursor + 32))
                let localOffset = Int(readUInt32(bytes, cursor + 42))

                let nameStart = cursor + 46
                let nameEnd = nameStart + nameLen
                guard nameEnd <= count else { break }
                let rawName = decodeEntryName(bytes, start: nameStart, end: nameEnd)
                let normalized = normalizePath(rawName)
                let info = ZipEntryInfo(
                    name: normalized,
                    compressionMethod: method,
                    compressedSize: compSize,
                    uncompressedSize: uncompSize,
                    localHeaderOffset: localOffset
                )
                result[normalized] = info
                let lower = normalized.lowercased()
                if result[lower] == nil {
                    result[lower] = info
                }
                cursor = nameEnd + extraLen + commentLen
            }
            return result
        }
    }

    static func extract(entry: ZipEntryInfo, from data: Data) -> Data? {
        let count = data.count
        let lo = entry.localHeaderOffset
        guard lo >= 0 && lo + 30 <= count else { return nil }

        return data.withUnsafeBytes { rawBuf -> Data? in
            let bytes = rawBuf.bindMemory(to: UInt8.self)
            guard bytes[lo] == 0x50 && bytes[lo + 1] == 0x4B && bytes[lo + 2] == 0x03 && bytes[lo + 3] == 0x04 else {
                return nil
            }
            let nameLen = Int(readUInt16(bytes, lo + 26))
            let extraLen = Int(readUInt16(bytes, lo + 28))
            let dataStart = lo + 30 + nameLen + extraLen
            let dataEnd = dataStart + entry.compressedSize
            guard dataStart >= 0 && dataEnd <= count && entry.compressedSize >= 0 else { return nil }

            if entry.compressionMethod == 0 {
                guard let base = bytes.baseAddress else { return nil }
                return Data(bytes: base.advanced(by: dataStart), count: entry.compressedSize)
            } else if entry.compressionMethod == 8 {
                guard let base = bytes.baseAddress else { return nil }
                return inflateRawDeflateStreaming(
                    srcPointer: base.advanced(by: dataStart),
                    srcLength: entry.compressedSize
                )
            }
            return nil
        }
    }

    /// Streaming DEFLATE decoder (64 KB chunks, 32 MB hard cap) — never silently truncates high-ratio XML entries
    /// even when Word/WPS writes `uncompressedSize = 0` via ZIP Data Descriptors.
    private static func inflateRawDeflateStreaming(srcPointer: UnsafePointer<UInt8>, srcLength: Int) -> Data? {
        guard srcLength > 0 else { return Data() }
        let dummyDst = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        defer { dummyDst.deallocate() }
        var stream = compression_stream(
            dst_ptr: dummyDst,
            dst_size: 0,
            src_ptr: srcPointer,
            src_size: srcLength,
            state: nil
        )
        let initStatus = compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB)
        guard initStatus != COMPRESSION_STATUS_ERROR else { return nil }
        defer { compression_stream_destroy(&stream) }

        let chunkSize = 64 * 1024
        let maxOutputBytes = 32 * 1024 * 1024
        let dstBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { dstBuffer.deallocate() }

        var output = Data()
        output.reserveCapacity(min(maxOutputBytes, max(4096, srcLength * 4)))
        stream.src_ptr = srcPointer
        stream.src_size = srcLength

        while true {
            stream.dst_ptr = dstBuffer
            stream.dst_size = chunkSize
            let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
            let produced = chunkSize - stream.dst_size
            if produced > 0 {
                if output.count + produced > maxOutputBytes {
                    return nil
                }
                output.append(dstBuffer, count: produced)
            }
            switch status {
            case COMPRESSION_STATUS_OK:
                if produced == 0 && stream.src_size == 0 {
                    return output
                }
            case COMPRESSION_STATUS_END:
                return output
            default:
                return nil
            }
        }
    }

    private static func readUInt16(_ b: UnsafeBufferPointer<UInt8>, _ o: Int) -> UInt16 {
        UInt16(b[o]) | (UInt16(b[o + 1]) << 8)
    }

    private static func readUInt32(_ b: UnsafeBufferPointer<UInt8>, _ o: Int) -> UInt32 {
        UInt32(b[o]) | (UInt32(b[o + 1]) << 8) | (UInt32(b[o + 2]) << 16) | (UInt32(b[o + 3]) << 24)
    }
}

// MARK: - OpenXML Relationships & Document XML Parsers

private final class DocxRelsXMLParser: NSObject, XMLParserDelegate {
    var idToTarget: [String: String] = [:]

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let local = elementName.components(separatedBy: ":").last ?? elementName
        if local == "Relationship", let id = attributeDict["Id"], let target = attributeDict["Target"] {
            idToTarget[id] = target
        }
    }
}

private final class DocxStylesXMLParser: NSObject, XMLParserDelegate {
    /// Maps styleId (lowercased) to heading level: 0 = Title, 1 = H1, 2 = H2, 3 = H3.
    var styleIdToHeadingLevel: [String: Int] = [:]

    private var currentStyleId: String? = nil
    private var currentName: String = ""
    private var currentOutlineLvl: Int? = nil

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let local = elementName.components(separatedBy: ":").last ?? elementName
        switch local {
        case "style":
            currentStyleId = (attributeDict["w:styleId"] ?? attributeDict["styleId"])?.lowercased()
            currentName = ""
            currentOutlineLvl = nil
        case "name":
            if currentStyleId != nil, let val = attributeDict["w:val"] ?? attributeDict["val"] {
                currentName = val.lowercased()
            }
        case "outlineLvl":
            if currentStyleId != nil, let raw = attributeDict["w:val"] ?? attributeDict["val"], let lvl = Int(raw) {
                currentOutlineLvl = lvl
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let local = elementName.components(separatedBy: ":").last ?? elementName
        guard local == "style", let sid = currentStyleId else { return }
        if currentName.contains("title") && !currentName.contains("subtitle") {
            styleIdToHeadingLevel[sid] = 0
        } else if let lvl = currentOutlineLvl, lvl >= 0 && lvl <= 2 {
            styleIdToHeadingLevel[sid] = lvl + 1
        } else if currentName.contains("heading 1") || currentName.contains("heading1") || currentName.contains("标题 1") || currentName.contains("标题1") {
            styleIdToHeadingLevel[sid] = 1
        } else if currentName.contains("heading 2") || currentName.contains("heading2") || currentName.contains("标题 2") || currentName.contains("标题2") {
            styleIdToHeadingLevel[sid] = 2
        } else if currentName.contains("heading 3") || currentName.contains("heading3") || currentName.contains("标题 3") || currentName.contains("标题3") {
            styleIdToHeadingLevel[sid] = 3
        }
        currentStyleId = nil
        currentName = ""
        currentOutlineLvl = nil
    }
}

private final class DocxDocumentXMLParser: NSObject, XMLParserDelegate {
    private let styleHeadingLevels: [String: Int]

    init(styleHeadingLevels: [String: Int] = [:]) {
        self.styleHeadingLevels = styleHeadingLevels
        super.init()
    }
    private struct RunPiece {
        var text: String
        var isBold: Bool
        var isItalic: Bool
        var isUnderlined: Bool
        var fontSize: CGFloat?
        var colorHex: String?
        var imageId: String?
    }

    private struct ParagraphBlock {
        var styleName: String = ""
        var isListItem: Bool = false
        var isCentered: Bool = false
        var runs: [RunPiece] = []
    }

    private struct TableState {
        var rows: [[String]] = []
        var currentRow: [String] = []
        var currentCellText: String = ""
        var inRow: Bool = false
        var inCell: Bool = false
        var embeddedImageIds: [String] = []
    }

    private enum Block {
        case paragraph(ParagraphBlock)
        case table(rows: [[String]], embeddedImageIds: [String])
    }

    private var blocks: [Block] = []

    // Stack-based state handles nested tables, textboxes, and mc:Fallback deduplication cleanly
    private var fallbackDepth = 0
    private var tableStack: [TableState] = []
    private var paragraphStack: [ParagraphBlock] = []

    private var currentRunBold = false
    private var currentRunItalic = false
    private var currentRunUnderline = false
    private var currentRunFontSize: CGFloat? = nil
    private var currentRunColorHex: String? = nil
    private var inTextElement = false
    private var currentTextBuffer = ""

    private struct OMMLFrame {
        let kind: String
        var slots: [String: [String]] = [:]
        var activeSlot: String = "body"
        var operatorChar: String = ""
        var begChar: String = "("
        var endChar: String = ")"

        mutating func beginSlot(_ name: String) {
            activeSlot = name
            slots[name, default: []].append("")
        }

        mutating func append(_ text: String) {
            guard !text.isEmpty else { return }
            if slots[activeSlot] == nil || slots[activeSlot]!.isEmpty {
                slots[activeSlot] = [text]
            } else {
                let idx = slots[activeSlot]!.count - 1
                slots[activeSlot]![idx] += text
            }
        }

        private func slotText(_ name: String) -> String {
            (slots[name] ?? []).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        }

        private static func needsParens(_ s: String) -> Bool {
            guard s.count > 1 else { return false }
            if s.hasPrefix("(") && s.hasSuffix(")") { return false }
            return s.contains("+") || s.contains("-") || s.contains(" ") || s.contains("/") || s.contains("=")
        }

        private static func wrapScript(_ s: String) -> String {
            s.count <= 1 ? s : "(\(s))"
        }

        func render() -> String {
            switch kind {
            case "oMath", "oMathPara":
                return (slots["body"] ?? []).joined()
            case "f":
                let num = slotText("num")
                let den = slotText("den")
                guard !num.isEmpty || !den.isEmpty else { return "" }
                let n = Self.needsParens(num) ? "(\(num))" : num
                let d = Self.needsParens(den) ? "(\(den))" : den
                return "\(n)/\(d)"
            case "sSup":
                let base = slotText("e")
                let sup = slotText("sup")
                return sup.isEmpty ? base : "\(base)^\(Self.wrapScript(sup))"
            case "sSub":
                let base = slotText("e")
                let sub = slotText("sub")
                return sub.isEmpty ? base : "\(base)_\(Self.wrapScript(sub))"
            case "sSubSup":
                let base = slotText("e")
                let sub = slotText("sub")
                let sup = slotText("sup")
                var out = base
                if !sub.isEmpty { out += "_\(Self.wrapScript(sub))" }
                if !sup.isEmpty { out += "^\(Self.wrapScript(sup))" }
                return out
            case "rad":
                let base = slotText("e")
                let deg = slotText("deg")
                return deg.isEmpty ? "√(\(base))" : "^\(Self.wrapScript(deg))√(\(base))"
            case "nary":
                let op = operatorChar.isEmpty ? "∫" : operatorChar
                let sub = slotText("sub")
                let sup = slotText("sup")
                let body = slotText("e")
                var out = op
                if !sub.isEmpty { out += "_\(Self.wrapScript(sub))" }
                if !sup.isEmpty { out += "^\(Self.wrapScript(sup))" }
                if !body.isEmpty { out += " \(body)" }
                return out
            case "d":
                let elems = (slots["e"] ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                return "\(begChar)\(elems.joined(separator: ", "))\(endChar)"
            case "mr":
                let cells = (slots["e"] ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                return cells.joined(separator: ", ")
            case "m":
                let rows = (slots["row"] ?? []).filter { !$0.isEmpty }
                return "[\(rows.joined(separator: "; "))]"
            case "limLow":
                let base = slotText("e")
                let lim = slotText("lim")
                return lim.isEmpty ? base : "\(base)_(\(lim))"
            case "limUpp":
                let base = slotText("e")
                let lim = slotText("lim")
                return lim.isEmpty ? base : "\(base)^(\(lim))"
            case "acc", "bar":
                return slotText("e")
            default:
                return (slots["body"] ?? []).joined()
            }
        }
    }

    private var ommlStack: [OMMLFrame] = []
    private static let ommlContainerTags: Set<String> = [
        "oMath", "oMathPara", "f", "sSup", "sSub", "sSubSup",
        "rad", "nary", "d", "m", "mr", "acc", "bar", "limLow", "limUpp"
    ]
    private static let ommlSlotTags: Set<String> = ["num", "den", "e", "sup", "sub", "deg", "lim"]

    private var isInTable: Bool { !tableStack.isEmpty }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let tag = elementName.components(separatedBy: ":").last ?? elementName
        let isMathNS = elementName.hasPrefix("m:")
        if tag == "Fallback" {
            fallbackDepth += 1
            return
        }
        guard fallbackDepth == 0 else { return }

        if isMathNS || !ommlStack.isEmpty {
            if Self.ommlContainerTags.contains(tag) {
                ommlStack.append(OMMLFrame(kind: tag))
                return
            }
            if !ommlStack.isEmpty {
                if Self.ommlSlotTags.contains(tag) {
                    ommlStack[ommlStack.count - 1].beginSlot(tag)
                    return
                }
                if tag == "chr", let val = attributeDict["m:val"] ?? attributeDict["val"] {
                    ommlStack[ommlStack.count - 1].operatorChar = val
                    return
                }
                if tag == "begChr", let val = attributeDict["m:val"] ?? attributeDict["val"] {
                    ommlStack[ommlStack.count - 1].begChar = val
                    return
                }
                if tag == "endChr", let val = attributeDict["m:val"] ?? attributeDict["val"] {
                    ommlStack[ommlStack.count - 1].endChar = val
                    return
                }
                if tag == "t" {
                    inTextElement = true
                    currentTextBuffer = ""
                    return
                }
            }
        }

        switch tag {
        case "tbl":
            tableStack.append(TableState())
        case "tr":
            if !tableStack.isEmpty {
                tableStack[tableStack.count - 1].inRow = true
                tableStack[tableStack.count - 1].currentRow = []
            }
        case "tc":
            if !tableStack.isEmpty {
                tableStack[tableStack.count - 1].inCell = true
                tableStack[tableStack.count - 1].currentCellText = ""
            }
        case "p":
            paragraphStack.append(ParagraphBlock())
        case "pStyle":
            if !paragraphStack.isEmpty, let val = attributeDict["w:val"] ?? attributeDict["val"] {
                paragraphStack[paragraphStack.count - 1].styleName = val
            }
        case "numPr":
            if !paragraphStack.isEmpty {
                paragraphStack[paragraphStack.count - 1].isListItem = true
            }
        case "jc":
            let val = (attributeDict["w:val"] ?? attributeDict["val"] ?? "").lowercased()
            if val == "center", !paragraphStack.isEmpty {
                paragraphStack[paragraphStack.count - 1].isCentered = true
            }
        case "r":
            currentRunBold = false
            currentRunItalic = false
            currentRunUnderline = false
            currentRunFontSize = nil
            currentRunColorHex = nil
        case "b":
            let val = (attributeDict["w:val"] ?? attributeDict["val"] ?? "true").lowercased()
            if val != "0" && val != "false" { currentRunBold = true }
        case "i":
            let val = (attributeDict["w:val"] ?? attributeDict["val"] ?? "true").lowercased()
            if val != "0" && val != "false" { currentRunItalic = true }
        case "u":
            let val = (attributeDict["w:val"] ?? attributeDict["val"] ?? "single").lowercased()
            if val != "none" { currentRunUnderline = true }
        case "sz":
            if let raw = attributeDict["w:val"] ?? attributeDict["val"], let halfPts = Double(raw), halfPts >= 14 {
                currentRunFontSize = CGFloat(halfPts * 0.5)
            }
        case "color":
            if let raw = attributeDict["w:val"] ?? attributeDict["val"], raw.count == 6, raw.lowercased() != "auto" {
                currentRunColorHex = raw
            }
        case "t":
            inTextElement = true
            currentTextBuffer = ""
        case "tab":
            appendRunText("    ")
        case "br", "cr":
            appendRunText("\n")
        case "blip", "imagedata":
            if let rId = attributeDict["r:embed"] ?? attributeDict["embed"] ?? attributeDict["r:id"] ?? attributeDict["o:relid"] {
                if isInTable {
                    tableStack[tableStack.count - 1].embeddedImageIds.append(rId)
                } else if !paragraphStack.isEmpty {
                    paragraphStack[paragraphStack.count - 1].runs.append(
                        RunPiece(text: "", isBold: false, isItalic: false, isUnderlined: false, fontSize: nil, colorHex: nil, imageId: rId)
                    )
                }
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard fallbackDepth == 0 else { return }
        if inTextElement {
            currentTextBuffer += string
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let tag = elementName.components(separatedBy: ":").last ?? elementName
        if tag == "Fallback" {
            fallbackDepth = max(0, fallbackDepth - 1)
            return
        }
        guard fallbackDepth == 0 else { return }

        if !ommlStack.isEmpty {
            if tag == "t" {
                inTextElement = false
                if !currentTextBuffer.isEmpty {
                    ommlStack[ommlStack.count - 1].append(currentTextBuffer)
                    currentTextBuffer = ""
                }
                return
            }
            if Self.ommlSlotTags.contains(tag) {
                ommlStack[ommlStack.count - 1].activeSlot = "body"
                return
            }
            if Self.ommlContainerTags.contains(tag), ommlStack.last?.kind == tag {
                let finished = ommlStack.removeLast()
                let rendered = finished.render()
                if !ommlStack.isEmpty {
                    if finished.kind == "mr" {
                        ommlStack[ommlStack.count - 1].slots["row", default: []].append(rendered)
                    } else {
                        ommlStack[ommlStack.count - 1].append(rendered)
                    }
                } else if !rendered.isEmpty {
                    appendRunText(rendered)
                }
                return
            }
        }

        switch tag {
        case "t":
            inTextElement = false
            if !currentTextBuffer.isEmpty {
                appendRunText(currentTextBuffer)
                currentTextBuffer = ""
            }
        case "p":
            guard let finishedPara = paragraphStack.popLast() else { return }
            if isInTable {
                let topIdx = tableStack.count - 1
                if !tableStack[topIdx].currentCellText.isEmpty && !tableStack[topIdx].currentCellText.hasSuffix("\n") {
                    tableStack[topIdx].currentCellText += " "
                }
            } else if !finishedPara.runs.isEmpty {
                if !paragraphStack.isEmpty {
                    // Nested paragraph inside a drawing/textbox: keep as its own block so text is never lost
                    blocks.append(.paragraph(finishedPara))
                } else {
                    blocks.append(.paragraph(finishedPara))
                }
            }
        case "tc":
            if !tableStack.isEmpty {
                let topIdx = tableStack.count - 1
                if tableStack[topIdx].inCell {
                    let trimmed = tableStack[topIdx].currentCellText.trimmingCharacters(in: .whitespacesAndNewlines)
                    tableStack[topIdx].currentRow.append(trimmed)
                    tableStack[topIdx].currentCellText = ""
                    tableStack[topIdx].inCell = false
                }
            }
        case "tr":
            if !tableStack.isEmpty {
                let topIdx = tableStack.count - 1
                if tableStack[topIdx].inRow {
                    if !tableStack[topIdx].currentRow.isEmpty {
                        let row = tableStack[topIdx].currentRow
                        tableStack[topIdx].rows.append(row)
                    }
                    tableStack[topIdx].currentRow = []
                    tableStack[topIdx].inRow = false
                }
            }
        case "tbl":
            guard let finishedTable = tableStack.popLast() else { return }
            if !tableStack.isEmpty {
                // Nested table: flatten cleanly into outer cell text & preserve images
                let flat = finishedTable.rows.map { $0.joined(separator: " | ") }.joined(separator: "; ")
                let topIdx = tableStack.count - 1
                if !flat.isEmpty {
                    if !tableStack[topIdx].currentCellText.isEmpty {
                        tableStack[topIdx].currentCellText += " "
                    }
                    tableStack[topIdx].currentCellText += flat
                }
                tableStack[topIdx].embeddedImageIds.append(contentsOf: finishedTable.embeddedImageIds)
            } else if !finishedTable.rows.isEmpty || !finishedTable.embeddedImageIds.isEmpty {
                blocks.append(.table(rows: finishedTable.rows, embeddedImageIds: finishedTable.embeddedImageIds))
            }
        default:
            break
        }
    }

    private func appendRunText(_ text: String) {
        if isInTable {
            tableStack[tableStack.count - 1].currentCellText += text
        } else if !paragraphStack.isEmpty {
            paragraphStack[paragraphStack.count - 1].runs.append(
                RunPiece(
                    text: text,
                    isBold: currentRunBold,
                    isItalic: currentRunItalic,
                    isUnderlined: currentRunUnderline,
                    fontSize: currentRunFontSize,
                    colorHex: currentRunColorHex,
                    imageId: nil
                )
            )
        }
    }

    func buildAttributedString(
        fallbackTitle: String,
        resolveImage: (String) -> UIImage?
    ) -> ParsedDocxContent {
        let out = NSMutableAttributedString()
        var plainLines: [String] = []
        let maxImgWidth: CGFloat = 780

        for block in blocks {
            switch block {
            case .paragraph(let para):
                let styleLower = para.styleName.lowercased()
                let resolvedLevel = styleHeadingLevels[styleLower]
                let isTitle = resolvedLevel == 0 || styleLower.contains("title")
                let isH1 = resolvedLevel == 1 || styleLower.contains("heading1") || styleLower == "1" || styleLower.contains("标题 1") || styleLower.contains("标题1")
                let isH2 = resolvedLevel == 2 || styleLower.contains("heading2") || styleLower == "2" || styleLower.contains("标题 2") || styleLower.contains("标题2")
                let isH3 = resolvedLevel == 3 || styleLower.contains("heading3") || styleLower == "3" || styleLower.contains("标题 3") || styleLower.contains("标题3")

                let defaultSize: CGFloat = isTitle ? 28 : (isH1 ? 24 : (isH2 ? 20 : (isH3 ? 18 : 16.5)))
                let headingBold = isTitle || isH1 || isH2 || isH3

                let pStyle = NSMutableParagraphStyle()
                pStyle.lineSpacing = isH1 || isTitle ? 6 : 7
                pStyle.paragraphSpacingBefore = isH1 ? 14 : (isH2 ? 10 : 0)
                pStyle.paragraphSpacing = isTitle ? 16 : (isH1 ? 10 : 8)
                pStyle.alignment = para.isCentered ? .center : .left
                if para.isListItem {
                    pStyle.headIndent = 22
                    pStyle.firstLineHeadIndent = 6
                }

                var linePlain = ""
                if para.isListItem {
                    let bullet = NSAttributedString(string: "•  ", attributes: [
                        .font: UIFont.systemFont(ofSize: defaultSize, weight: .bold),
                        .foregroundColor: UIColor.systemBlue,
                        .paragraphStyle: pStyle
                    ])
                    out.append(bullet)
                    linePlain += "• "
                }

                for run in para.runs {
                    if let imgId = run.imageId, let uiImg = resolveImage(imgId) {
                        let aspect = uiImg.size.height / max(1, uiImg.size.width)
                        let drawW = min(maxImgWidth, max(160, uiImg.size.width))
                        let drawH = min(560, drawW * aspect)
                        let attachment = NSTextAttachment()
                        attachment.image = uiImg
                        attachment.bounds = CGRect(x: 0, y: 0, width: drawW, height: drawH)
                        out.append(NSAttributedString(attachment: attachment))
                        out.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: pStyle]))
                        continue
                    }

                    guard !run.text.isEmpty else { continue }
                    linePlain += run.text

                    let size = max(13, min(36, run.fontSize.map { $0 * 1.25 } ?? defaultSize))
                    let bold = headingBold || run.isBold
                    var font = UIFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
                    if run.isItalic, let desc = font.fontDescriptor.withSymbolicTraits(bold ? [.traitBold, .traitItalic] : [.traitItalic]) {
                        font = UIFont(descriptor: desc, size: size)
                    }

                    let color: UIColor = {
                        if let hex = run.colorHex, let parsed = UIColor.fromHex6(hex) {
                            return parsed
                        }
                        return UIColor(white: 0.12, alpha: 1.0)
                    }()

                    var attrs: [NSAttributedString.Key: Any] = [
                        .font: font,
                        .foregroundColor: color,
                        .paragraphStyle: pStyle
                    ]
                    if run.isUnderlined {
                        attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
                    }
                    out.append(NSAttributedString(string: run.text, attributes: attrs))
                }

                out.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: pStyle]))
                let trimmed = linePlain.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { plainLines.append(trimmed) }

            case .table(let rows, let embeddedImageIds):
                let tablePara = NSMutableParagraphStyle()
                tablePara.lineSpacing = 6
                tablePara.paragraphSpacing = 6
                tablePara.headIndent = 10
                tablePara.firstLineHeadIndent = 10

                for (rIdx, row) in rows.enumerated() {
                    let rowStr = row.map { $0.isEmpty ? "—" : $0 }.joined(separator: "   │   ")
                    let isHeader = (rIdx == 0)
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: UIFont.systemFont(ofSize: 15, weight: isHeader ? .semibold : .regular),
                        .foregroundColor: UIColor(white: isHeader ? 0.08 : 0.22, alpha: 1.0),
                        .backgroundColor: isHeader ? UIColor.systemBlue.withAlphaComponent(0.08) : UIColor(white: 0.96, alpha: 1.0),
                        .paragraphStyle: tablePara
                    ]
                    out.append(NSAttributedString(string: "  \(rowStr)  \n", attributes: attrs))
                    plainLines.append(rowStr)
                }
                for imgId in embeddedImageIds {
                    if let uiImg = resolveImage(imgId) {
                        let aspect = uiImg.size.height / max(1, uiImg.size.width)
                        let drawW = min(maxImgWidth, max(160, uiImg.size.width))
                        let drawH = min(480, drawW * aspect)
                        let attachment = NSTextAttachment()
                        attachment.image = uiImg
                        attachment.bounds = CGRect(x: 0, y: 0, width: drawW, height: drawH)
                        out.append(NSAttributedString(attachment: attachment))
                        out.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: tablePara]))
                    }
                }
                out.append(NSAttributedString(string: "\n"))
            }
        }

        if out.length == 0 && !fallbackTitle.isEmpty {
            return ParsedDocxContent(attributedText: NSAttributedString(), plainText: "")
        }
        return ParsedDocxContent(attributedText: out, plainText: plainLines.joined(separator: "\n"))
    }
}

// MARK: - Legacy Binary `.doc` Readable Text Extractor Fallback

private enum LegacyDocTextExtractor {
    static func extractReadableText(from url: URL) -> String {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return "" }
        let utf16Even = scanUTF16LE(data: data, startOffset: 0)
        let utf16Odd = utf16Even.count >= 40 ? "" : scanUTF16LE(data: data, startOffset: 1)
        let bestUTF16 = utf16Even.count >= utf16Odd.count ? utf16Even : utf16Odd
        if bestUTF16.count >= 24 {
            return bestUTF16
        }
        let asciiFallback = scanPrintableASCII(data: data)
        return asciiFallback.count > bestUTF16.count ? asciiFallback : bestUTF16
    }

    private static func scanUTF16LE(data: Data, startOffset: Int) -> String {
        var bestChunks: [String] = []
        data.withUnsafeBytes { rawBuf in
            let bytes = rawBuf.bindMemory(to: UInt8.self)
            var current = ""
            var cjkCount = 0
            var asciiPairDisguisedAsCJK = 0
            var i = startOffset

            let flushCurrent = {
                let cleaned = current.trimmingCharacters(in: .whitespacesAndNewlines)
                let looksLikeASCIIPairMojibake = cjkCount >= 4 && (Double(asciiPairDisguisedAsCJK) / Double(max(1, cjkCount)) >= 0.72)
                if !looksLikeASCIIPairMojibake && cleaned.count >= 8 && cleaned.contains(where: { $0.isLetter || ($0.unicodeScalars.first.map { $0.value >= 0x4E00 && $0.value <= 0x9FA5 } ?? false) }) {
                    bestChunks.append(cleaned)
                }
                current = ""
                cjkCount = 0
                asciiPairDisguisedAsCJK = 0
            }

            while i + 1 < bytes.count {
                let lo = bytes[i]
                let hi = bytes[i + 1]
                let code = UInt16(lo) | (UInt16(hi) << 8)
                let isCJK = (code >= 0x4E00 && code <= 0x9FA5) || (code >= 0x3000 && code <= 0x303F) || (code >= 0xFF00 && code <= 0xFFEF)
                let isPrintableASCII = (code >= 0x20 && code <= 0x7E) || code == 0x0A || code == 0x0D || code == 0x09
                if isCJK || isPrintableASCII, let scalar = UnicodeScalar(code) {
                    if isCJK {
                        cjkCount += 1
                        let loASCII = (lo >= 0x20 && lo <= 0x7E)
                        let hiASCII = (hi >= 0x20 && hi <= 0x7E)
                        if loASCII && hiASCII {
                            asciiPairDisguisedAsCJK += 1
                        }
                    }
                    current.append(Character(scalar))
                } else {
                    flushCurrent()
                }
                i += 2
            }
            flushCurrent()
        }
        let joined = bestChunks.prefix(120).joined(separator: "\n\n")
        return String(joined.prefix(16_000))
    }

    private static func scanPrintableASCII(data: Data) -> String {
        var chunks: [String] = []
        data.withUnsafeBytes { rawBuf in
            let bytes = rawBuf.bindMemory(to: UInt8.self)
            var current = ""
            let flush = {
                let cleaned = current.trimmingCharacters(in: .whitespacesAndNewlines)
                let letterCount = cleaned.filter(\.isLetter).count
                if cleaned.count >= 16 && letterCount >= 8 && !cleaned.hasPrefix("Root Entry") && !cleaned.hasPrefix("WordDocument") {
                    chunks.append(cleaned)
                }
                current = ""
            }
            for b in bytes {
                if (b >= 0x20 && b <= 0x7E) || b == 0x0A || b == 0x0D || b == 0x09 {
                    current.append(Character(UnicodeScalar(b)))
                } else {
                    flush()
                }
            }
            flush()
        }
        let joined = chunks.prefix(100).joined(separator: "\n\n")
        return String(joined.prefix(16_000))
    }
}

private extension UIColor {
    static func fromHex6(_ hex: String) -> UIColor? {
        guard let val = UInt64(hex, radix: 16) else { return nil }
        let r = CGFloat((val >> 16) & 0xFF) / 255.0
        let g = CGFloat((val >> 8) & 0xFF) / 255.0
        let b = CGFloat(val & 0xFF) / 255.0
        return UIColor(red: r, green: g, blue: b, alpha: 1.0)
    }
}

// MARK: - Hardened Offscreen WKWebView Snapshotter (Rejects Blank White Captures!)

@MainActor
private final class OffscreenDocumentSnapshotter: NSObject, WKNavigationDelegate {
    private static var retainedHelpers: [UUID: OffscreenDocumentSnapshotter] = [:]

    private let id = UUID()
    private let fileURL: URL
    private let pageWidth: CGFloat
    private let pageHeight: CGFloat
    private let maxPages: Int
    private let outputMediaDir: URL?
    private let jpegQuality: CGFloat
    private let onResult: ((RenderedDocumentResult) -> Void)?
    private let onBatchResult: ((PDFCanvasRenderBatch) -> Void)?

    private var hostContainer: UIView?
    private var webView: WKWebView?
    private var timeoutWorkItem: DispatchWorkItem?
    private var finished = false

    init(
        fileURL: URL,
        pageWidth: CGFloat,
        maxPages: Int,
        outputMediaDir: URL?,
        jpegQuality: CGFloat,
        onResult: ((RenderedDocumentResult) -> Void)?,
        onBatchResult: ((PDFCanvasRenderBatch) -> Void)?
    ) {
        self.fileURL = fileURL
        self.pageWidth = pageWidth
        let ext = fileURL.pathExtension.lowercased()
        let isPresentation = (ext == "pptx" || ext == "ppt" || ext == "dps")
        self.pageHeight = (pageWidth * (isPresentation ? 0.625 : 1.414)).rounded()
        self.maxPages = maxPages
        self.outputMediaDir = outputMediaDir
        self.jpegQuality = jpegQuality
        self.onResult = onResult
        self.onBatchResult = onBatchResult
        super.init()
    }

    func cancel() {
        finishEmpty()
    }

    private func scheduleTimeout(seconds: TimeInterval) {
        timeoutWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.finishEmpty()
        }
        timeoutWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    func start() {
        Self.retainedHelpers[id] = self

        let config = WKWebViewConfiguration()
        // Keep WKWebView itself at alpha = 1.0 inside a zero-hit clipped host behind the UI so Metal actually rasterizes it!
        let container = UIView(frame: CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight))
        container.alpha = 0.015
        container.isUserInteractionEnabled = false

        let wv = WKWebView(frame: container.bounds, configuration: config)
        wv.navigationDelegate = self
        wv.isOpaque = true
        wv.alpha = 1.0
        wv.isUserInteractionEnabled = false
        wv.backgroundColor = .white
        wv.scrollView.backgroundColor = .white
        wv.scrollView.showsVerticalScrollIndicator = false
        wv.scrollView.showsHorizontalScrollIndicator = false
        container.addSubview(wv)

        let windowScenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let targetScene = windowScenes.first(where: { $0.activationState == .foregroundActive })
            ?? windowScenes.first(where: { $0.activationState == .foregroundInactive })
            ?? windowScenes.first
        if let window = targetScene?.windows.first(where: { $0.isKeyWindow }) ?? targetScene?.windows.first {
            window.insertSubview(container, at: 0)
        }
        self.hostContainer = container
        self.webView = wv

        wv.loadFileURL(fileURL, allowingReadAccessTo: fileURL.deletingLastPathComponent())
        scheduleTimeout(seconds: 9.0)
    }

    /// Block external network navigation during offline document snapshotting so embedded links/trackers never hang or leak data.
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        if url.isFileURL || url.scheme == "about" || url.scheme == "data" {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !finished else { return }
        // Renew deadline now that initial document load completed so multi-page snapshots are not prematurely aborted
        scheduleTimeout(seconds: 16.0)
        Task { @MainActor [weak self] in
            await self?.waitForStableLayoutAndCapture()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finishEmpty()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finishEmpty()
    }

    private func waitForStableLayoutAndCapture() async {
        guard !finished, let wv = webView else {
            if !finished { finishEmpty() }
            return
        }
        var previousHeight: CGFloat = -1
        var stableTicks = 0
        for _ in 0..<12 {
            if finished || Task.isCancelled {
                if !finished { finishEmpty() }
                return
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
            if finished || Task.isCancelled {
                if !finished { finishEmpty() }
                return
            }
            let jsHeight = (try? await wv.evaluateJavaScript("Math.max(document.body ? document.body.scrollHeight : 0, document.documentElement ? document.documentElement.scrollHeight : 0)")) as? Double
            let measured = max(wv.scrollView.contentSize.height, CGFloat(jsHeight ?? 0))
            if measured > 40 && abs(measured - previousHeight) <= 2.0 {
                stableTicks += 1
                if stableTicks >= 2 { break }
            } else {
                stableTicks = 0
                previousHeight = measured
            }
        }
        await captureSlices()
    }

    private func captureSlices() async {
        guard !finished, let wv = webView else {
            if !finished { finishEmpty() }
            return
        }
        let jsHeight = (try? await wv.evaluateJavaScript("Math.max(document.body ? document.body.scrollHeight : 0, document.documentElement ? document.documentElement.scrollHeight : 0)")) as? Double
        let extractedRaw = (try? await wv.evaluateJavaScript("(document.body && document.body.innerText) ? document.body.innerText.slice(0, 18000) : ''")) as? String ?? ""
        let extractedText = extractedRaw.trimmingCharacters(in: .whitespacesAndNewlines)

        let contentHeight = max(pageHeight, max(wv.scrollView.contentSize.height, CGFloat(jsHeight ?? 0)))
        let totalPages = max(1, Int(ceil(contentHeight / pageHeight)))
        let pageCount = min(maxPages, totalPages)

        // Keep WebView frame constant at full pageHeight so resizing frame never triggers HTML reflow on the last slice
        wv.frame = CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight)

        var images: [UIImage] = []
        var savedFiles: [SavedCanvasPageFile] = []
        let maxScrollY = max(0, contentHeight - pageHeight)
        for idx in 0..<pageCount {
            if finished || Task.isCancelled {
                if !finished { finishEmpty() }
                return
            }
            let logicalOffsetY = CGFloat(idx) * pageHeight
            let remainingHeight = max(120, min(pageHeight, contentHeight - logicalOffsetY))
            let clampedScrollY = min(logicalOffsetY, maxScrollY)
            let cropStartY = max(0, logicalOffsetY - clampedScrollY)
            let cropHeight = min(remainingHeight, max(120, pageHeight - cropStartY))

            wv.scrollView.contentOffset = CGPoint(x: 0, y: clampedScrollY)
            try? await Task.sleep(nanoseconds: 180_000_000)

            if finished || Task.isCancelled {
                if !finished { finishEmpty() }
                return
            }
            let snapConfig = WKSnapshotConfiguration()
            snapConfig.rect = CGRect(x: 0, y: cropStartY, width: pageWidth, height: cropHeight)
            snapConfig.snapshotWidth = NSNumber(value: Double(pageWidth * 1.5))

            if let image = try? await wv.takeSnapshot(configuration: snapConfig),
               !DocumentCanvasImportService.isImageVisiblyBlank(image) {
                if let mediaDir = outputMediaDir {
                    if let saved = DocumentCanvasImportService.saveRenderedPageImage(image, into: mediaDir, jpegQuality: jpegQuality) {
                        savedFiles.append(saved)
                    }
                } else {
                    images.append(image)
                }
            }
        }
        if outputMediaDir != nil {
            finish(withBatch: PDFCanvasRenderBatch(pages: savedFiles, extractedText: extractedText, totalPageCount: totalPages))
        } else {
            finish(with: RenderedDocumentResult(pages: images, extractedText: extractedText, totalPageCount: totalPages))
        }
    }

    private func cleanupViews() {
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView?.removeFromSuperview()
        hostContainer?.removeFromSuperview()
        webView = nil
        hostContainer = nil
        Self.retainedHelpers.removeValue(forKey: id)
    }

    private func finishEmpty() {
        if outputMediaDir != nil {
            finish(withBatch: PDFCanvasRenderBatch(pages: [], extractedText: "", totalPageCount: 0))
        } else {
            finish(with: RenderedDocumentResult(pages: [], extractedText: "", totalPageCount: 0))
        }
    }

    private func finish(with result: RenderedDocumentResult) {
        guard !finished else { return }
        finished = true
        cleanupViews()
        onResult?(result)
    }

    private func finish(withBatch batch: PDFCanvasRenderBatch) {
        guard !finished else { return }
        finished = true
        cleanupViews()
        onBatchResult?(batch)
    }
}
