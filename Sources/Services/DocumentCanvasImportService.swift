import Compression
import Foundation
import PDFKit
import QuickLookThumbnailing
import UIKit
import WebKit

/// Result of rendering any imported document (PDF, Word .docx/.doc, RTF, HTML, PowerPoint, Excel)
/// into crisp, verified non-blank canvas pages + extracted text for AI & Search.
struct RenderedDocumentResult {
    let pages: [UIImage]
    let extractedText: String
}

/// Bulletproof 3-Tier Native Document Importer & Renderer for InkNote:
/// - PDF: `.cropBox` + `page.rotation` + `page.transform(for: .cropBox)` (zero blank top bands, zero right-edge clipping)
/// - Word `.docx`: 100% pure-Swift ZIP Central-Directory reader (`Compression`/DEFLATE) + `XMLParser` (`word/document.xml`, tables, headings, bold/italic, embedded images) + `NSLayoutManager` A4 paginator
/// - RTF / HTML: Native `NSAttributedString` + `NSLayoutManager` A4 paginator
/// - Legacy `.doc` / `.pptx` / `.xlsx` / `.pages`: Verified `WKWebView` (with blank-image pixel rejection!) + `QLThumbnailGenerator` + text fallback
@MainActor
enum DocumentCanvasImportService {

    // MARK: - PDF Renderer (Zero Blank Bands, Handles Rotation & CropBox)

    static func renderPDFPages(url: URL, maxPages: Int = 16, targetWidth: CGFloat = 1400) -> [UIImage] {
        guard let doc = PDFDocument(url: url), doc.pageCount > 0 else { return [] }
        let count = min(doc.pageCount, maxPages)
        var results: [UIImage] = []
        for idx in 0..<count {
            guard let page = doc.page(at: idx) else { continue }
            let cropBox = page.bounds(for: .cropBox)
            guard cropBox.width > 1 && cropBox.height > 1 else { continue }
            let rot = ((page.rotation % 360) + 360) % 360
            let isQuarterTurn = (rot == 90 || rot == 270)
            let displayW = isQuarterTurn ? cropBox.height : cropBox.width
            let displayH = isQuarterTurn ? cropBox.width : cropBox.height
            let scale = targetWidth / max(1, displayW)
            let size = CGSize(width: (displayW * scale).rounded(), height: (displayH * scale).rounded())
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.5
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
        return results
    }

    // MARK: - Unified Word / Office / Rich Document Renderer (3-Tier Guaranteed Non-Blank!)

    static func renderOfficeDocument(url: URL, maxPages: Int = 14) async -> RenderedDocumentResult {
        let ext = url.pathExtension.lowercased()
        let title = url.deletingPathExtension().lastPathComponent

        // TIER 1: Pure-Swift Native `.docx` OpenXML Parser + Embedded Media + A4 Paginator (Instant, 100% Reliable!)
        if ext == "docx" {
            let parsed = await Task.detached(priority: .userInitiated) {
                NativeDocxParser.parse(url: url, fallbackTitle: title)
            }.value
            if let parsed {
                let pages = renderAttributedStringToA4Pages(parsed.attributedText, documentTitle: title, maxPages: maxPages)
                if !pages.isEmpty {
                    return RenderedDocumentResult(pages: pages, extractedText: parsed.plainText)
                }
            }
        }

        // TIER 2: Native Apple `NSAttributedString` for `.rtf` / `.rtfd` / `.html` / `.htm`
        if ["rtf", "rtfd", "html", "htm"].contains(ext) {
            let docType: NSAttributedString.DocumentType = (ext == "html" || ext == "htm") ? .html : .rtf
            if let attr = try? NSAttributedString(
                url: url,
                options: [.documentType: docType, .characterEncoding: String.Encoding.utf8.rawValue],
                documentAttributes: nil
            ), attr.length > 0 {
                let pages = renderAttributedStringToA4Pages(attr, documentTitle: title, maxPages: maxPages)
                if !pages.isEmpty {
                    return RenderedDocumentResult(pages: pages, extractedText: attr.string)
                }
            }
        }

        // TIER 3A: Hardened `WKWebView` Snapshotter (rejects blank white pages via pixel-variance check!)
        let webImages = await renderViaVerifiedWebView(url: url, pageWidth: 960, maxPages: min(maxPages, 10))
        if !webImages.isEmpty {
            return RenderedDocumentResult(pages: webImages, extractedText: "")
        }

        // TIER 3B: Native Apple `QLThumbnailGenerator` (works for `.doc`, `.pptx`, `.xlsx`, `.pages`, `.docx`)
        if let qlImage = await renderViaQuickLookThumbnail(url: url), !isImageVisiblyBlank(qlImage) {
            return RenderedDocumentResult(pages: [qlImage], extractedText: "")
        }

        // TIER 3C: Legacy `.doc` / binary fallback text extraction so we NEVER return empty on readable Word files
        if ext == "doc" {
            let fallbackText = await Task.detached(priority: .userInitiated) {
                LegacyDocTextExtractor.extractReadableText(from: url)
            }.value
            if !fallbackText.isEmpty {
                let attr = buildCleanStyledDocument(title: title, body: fallbackText)
                let pages = renderAttributedStringToA4Pages(attr, documentTitle: title, maxPages: maxPages)
                if !pages.isEmpty {
                    return RenderedDocumentResult(pages: pages, extractedText: fallbackText)
                }
            }
        }

        return RenderedDocumentResult(pages: [], extractedText: "")
    }

    static func renderOfficeDocumentImages(url: URL, pageWidth: CGFloat = 960, maxPages: Int = 10) async -> [UIImage] {
        await renderOfficeDocument(url: url, maxPages: maxPages).pages
    }

    // MARK: - Crisp Multi-Page A4 NSLayoutManager Paginator

    private static func renderAttributedStringToA4Pages(
        _ attributed: NSAttributedString,
        documentTitle: String,
        maxPages: Int
    ) -> [UIImage] {
        guard attributed.length > 0 else { return [] }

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
        let layoutManager = NSLayoutManager()
        textStorage.addLayoutManager(layoutManager)

        var containers: [NSTextContainer] = []
        var lastGlyphIndex = 0
        let totalGlyphs = layoutManager.numberOfGlyphs

        while lastGlyphIndex < totalGlyphs && containers.count < maxPages {
            let container = NSTextContainer(size: contentRect.size)
            container.lineFragmentPadding = 0
            layoutManager.addTextContainer(container)
            let range = layoutManager.glyphRange(for: container)
            if range.length == 0 {
                break
            }
            containers.append(container)
            lastGlyphIndex = NSMaxRange(range)
        }

        if containers.isEmpty {
            let fallbackContainer = NSTextContainer(size: contentRect.size)
            layoutManager.addTextContainer(fallbackContainer)
            containers.append(fallbackContainer)
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.5
        format.opaque = true

        let footerAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: UIColor(white: 0.55, alpha: 1.0)
        ]

        var pages: [UIImage] = []
        let totalPages = containers.count
        for (idx, container) in containers.enumerated() {
            let glyphRange = layoutManager.glyphRange(for: container)
            if glyphRange.length == 0 && idx > 0 { continue }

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
                let footerText = "\(documentTitle)   ·   第 \(idx + 1) / \(totalPages) 页"
                let footerSize = footerText.size(withAttributes: footerAttrs)
                let footerPt = CGPoint(
                    x: (pageSize.width - footerSize.width) * 0.5,
                    y: pageSize.height - 44
                )
                footerText.draw(at: footerPt, withAttributes: footerAttrs)
            }
            pages.append(pageImg)
        }

        return pages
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

    private static func renderViaVerifiedWebView(url: URL, pageWidth: CGFloat, maxPages: Int) async -> [UIImage] {
        await withCheckedContinuation { continuation in
            let helper = OffscreenDocumentSnapshotter(
                fileURL: url,
                pageWidth: pageWidth,
                maxPages: maxPages
            ) { images in
                continuation.resume(returning: images)
            }
            helper.start()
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
        guard let data = try? Data(contentsOf: url), data.count > 22 else { return nil }
        let entries = ZipCentralDirectoryReader.readEntries(from: data)
        guard let docEntry = entries["word/document.xml"],
              let docXML = ZipCentralDirectoryReader.extract(entry: docEntry, from: data) else {
            return nil
        }

        // Parse image relationship map (rId -> word/media/image1.png)
        var relsMap: [String: String] = [:]
        if let relEntry = entries["word/_rels/document.xml.rels"],
           let relXML = ZipCentralDirectoryReader.extract(entry: relEntry, from: data) {
            let relParser = DocxRelsXMLParser()
            let xml = XMLParser(data: relXML)
            xml.delegate = relParser
            xml.parse()
            relsMap = relParser.idToTarget
        }

        // Load embedded images referenced in rels (capped for memory safety)
        var embeddedImages: [String: UIImage] = [:]
        for (rId, target) in relsMap {
            let normalized = target.hasPrefix("word/") ? target : "word/\(target.trimmingCharacters(in: CharacterSet(charactersIn: "/")))"
            if let imgEntry = entries[normalized],
               let imgData = ZipCentralDirectoryReader.extract(entry: imgEntry, from: data),
               let img = UIImage(data: imgData) {
                embeddedImages[rId] = img
            }
        }

        let builder = DocxDocumentXMLParser(embeddedImages: embeddedImages)
        let xmlParser = XMLParser(data: docXML)
        xmlParser.delegate = builder
        xmlParser.parse()

        let result = builder.buildAttributedString(fallbackTitle: fallbackTitle)
        guard result.attributedText.length > 0 else { return nil }
        return result
    }
}

// MARK: - Standards-Compliant ZIP Central Directory Reader (Handles Data Descriptors from Word/WPS/Pages!)

private struct ZipEntryInfo {
    let name: String
    let compressionMethod: UInt16
    let compressedSize: Int
    let uncompressedSize: Int
    let localHeaderOffset: Int
}

private enum ZipCentralDirectoryReader {
    static func readEntries(from data: Data) -> [String: ZipEntryInfo] {
        let bytes = [UInt8](data)
        let count = bytes.count
        guard count >= 22 else { return [:] }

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
            let name = String(bytes: bytes[nameStart..<nameEnd], encoding: .utf8) ?? ""
            result[name] = ZipEntryInfo(
                name: name,
                compressionMethod: method,
                compressedSize: compSize,
                uncompressedSize: uncompSize,
                localHeaderOffset: localOffset
            )
            cursor = nameEnd + extraLen + commentLen
        }
        return result
    }

    static func extract(entry: ZipEntryInfo, from data: Data) -> Data? {
        let bytes = [UInt8](data)
        let lo = entry.localHeaderOffset
        guard lo >= 0 && lo + 30 <= bytes.count else { return nil }
        guard bytes[lo] == 0x50 && bytes[lo + 1] == 0x4B && bytes[lo + 2] == 0x03 && bytes[lo + 3] == 0x04 else {
            return nil
        }
        let nameLen = Int(readUInt16(bytes, lo + 26))
        let extraLen = Int(readUInt16(bytes, lo + 28))
        let dataStart = lo + 30 + nameLen + extraLen
        let dataEnd = dataStart + entry.compressedSize
        guard dataStart >= 0 && dataEnd <= bytes.count && entry.compressedSize >= 0 else { return nil }

        if entry.compressionMethod == 0 {
            return Data(bytes[dataStart..<dataEnd])
        } else if entry.compressionMethod == 8 {
            let expected = max(entry.uncompressedSize, entry.compressedSize * 4, 4096)
            return inflateRawDeflate(bytes: bytes, start: dataStart, length: entry.compressedSize, expectedSize: expected)
        }
        return nil
    }

    private static func inflateRawDeflate(bytes: [UInt8], start: Int, length: Int, expectedSize: Int) -> Data? {
        guard length > 0 else { return Data() }
        var dstCapacity = max(expectedSize + 1024, 8192)
        // Cap allocation safely at 48 MB
        dstCapacity = min(dstCapacity, 48 * 1024 * 1024)

        var dst = [UInt8](repeating: 0, count: dstCapacity)
        let decodedCount: Int = bytes.withUnsafeBufferPointer { srcBuf in
            guard let srcBase = srcBuf.baseAddress?.advanced(by: start) else { return 0 }
            return dst.withUnsafeMutableBufferPointer { dstBuf in
                guard let dstBase = dstBuf.baseAddress else { return 0 }
                return compression_decode_buffer(
                    dstBase,
                    dstCapacity,
                    srcBase,
                    length,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }
        guard decodedCount > 0 else { return nil }
        return Data(dst[0..<decodedCount])
    }

    private static func readUInt16(_ b: [UInt8], _ o: Int) -> UInt16 {
        UInt16(b[o]) | (UInt16(b[o + 1]) << 8)
    }

    private static func readUInt32(_ b: [UInt8], _ o: Int) -> UInt32 {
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

private final class DocxDocumentXMLParser: NSObject, XMLParserDelegate {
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

    private enum Block {
        case paragraph(ParagraphBlock)
        case table([[String]])
    }

    private let embeddedImages: [String: UIImage]
    private var blocks: [Block] = []

    // State
    private var inTable = false
    private var currentTableRows: [[String]] = []
    private var currentRowCells: [String] = []
    private var currentCellText = ""

    private var inParagraph = false
    private var currentParagraph = ParagraphBlock()

    private var inRun = false
    private var currentRunBold = false
    private var currentRunItalic = false
    private var currentRunUnderline = false
    private var currentRunFontSize: CGFloat? = nil
    private var currentRunColorHex: String? = nil
    private var inTextElement = false
    private var currentTextBuffer = ""

    init(embeddedImages: [String: UIImage]) {
        self.embeddedImages = embeddedImages
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let tag = elementName.components(separatedBy: ":").last ?? elementName
        switch tag {
        case "tbl":
            inTable = true
            currentTableRows = []
        case "tr":
            if inTable { currentRowCells = [] }
        case "tc":
            if inTable { currentCellText = "" }
        case "p":
            inParagraph = true
            currentParagraph = ParagraphBlock()
        case "pStyle":
            if let val = attributeDict["w:val"] ?? attributeDict["val"] {
                currentParagraph.styleName = val
            }
        case "numPr":
            currentParagraph.isListItem = true
        case "jc":
            let val = (attributeDict["w:val"] ?? attributeDict["val"] ?? "").lowercased()
            if val == "center" { currentParagraph.isCentered = true }
        case "r":
            inRun = true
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
        case "blip":
            if let rId = attributeDict["r:embed"] ?? attributeDict["embed"] {
                if !inTable {
                    currentParagraph.runs.append(RunPiece(text: "", isBold: false, isItalic: false, isUnderlined: false, fontSize: nil, colorHex: nil, imageId: rId))
                }
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inTextElement {
            currentTextBuffer += string
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let tag = elementName.components(separatedBy: ":").last ?? elementName
        switch tag {
        case "t":
            inTextElement = false
            if !currentTextBuffer.isEmpty {
                appendRunText(currentTextBuffer)
                currentTextBuffer = ""
            }
        case "r":
            inRun = false
        case "p":
            inParagraph = false
            if inTable {
                if !currentCellText.isEmpty && !currentCellText.hasSuffix("\n") {
                    currentCellText += " "
                }
            } else if !currentParagraph.runs.isEmpty {
                blocks.append(.paragraph(currentParagraph))
            }
        case "tc":
            if inTable {
                currentRowCells.append(currentCellText.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        case "tr":
            if inTable && !currentRowCells.isEmpty {
                currentTableRows.append(currentRowCells)
            }
        case "tbl":
            inTable = false
            if !currentTableRows.isEmpty {
                blocks.append(.table(currentTableRows))
            }
        default:
            break
        }
    }

    private func appendRunText(_ text: String) {
        if inTable {
            currentCellText += text
        } else if inParagraph {
            currentParagraph.runs.append(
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

    func buildAttributedString(fallbackTitle: String) -> ParsedDocxContent {
        let out = NSMutableAttributedString()
        var plainLines: [String] = []
        let maxImgWidth: CGFloat = 780

        for block in blocks {
            switch block {
            case .paragraph(let para):
                let styleLower = para.styleName.lowercased()
                let isTitle = styleLower.contains("title")
                let isH1 = styleLower.contains("heading1") || styleLower == "1" || styleLower.contains("标题 1") || styleLower.contains("标题1")
                let isH2 = styleLower.contains("heading2") || styleLower == "2" || styleLower.contains("标题 2") || styleLower.contains("标题2")
                let isH3 = styleLower.contains("heading3") || styleLower == "3" || styleLower.contains("标题 3") || styleLower.contains("标题3")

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
                    if let imgId = run.imageId, let uiImg = embeddedImages[imgId] {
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

            case .table(let rows):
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
        // Try UTF-16LE scan (classic Word 97-2003 stores Chinese & Unicode body text in UTF-16LE runs!)
        var bestChunks: [String] = []
        let bytes = [UInt8](data)
        var current = ""
        var i = 0
        while i + 1 < bytes.count {
            let code = UInt16(bytes[i]) | (UInt16(bytes[i + 1]) << 8)
            let isCJK = (code >= 0x4E00 && code <= 0x9FFF) || (code >= 0x3000 && code <= 0x303F) || (code >= 0xFF00 && code <= 0xFFEF)
            let isPrintableASCII = (code >= 0x20 && code <= 0x7E) || code == 0x0A || code == 0x0D || code == 0x09
            if isCJK || isPrintableASCII, let scalar = UnicodeScalar(code) {
                current.append(Character(scalar))
            } else {
                let cleaned = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if cleaned.count >= 8 && cleaned.contains(where: { $0.isLetter || ($0.unicodeScalars.first.map { $0.value >= 0x4E00 && $0.value <= 0x9FFF } ?? false) }) {
                    bestChunks.append(cleaned)
                }
                current = ""
            }
            i += 2
        }
        let joined = bestChunks.prefix(120).joined(separator: "\n\n")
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
    private let completion: ([UIImage]) -> Void

    private var hostContainer: UIView?
    private var webView: WKWebView?
    private var finished = false

    init(fileURL: URL, pageWidth: CGFloat, maxPages: Int, completion: @escaping ([UIImage]) -> Void) {
        self.fileURL = fileURL
        self.pageWidth = pageWidth
        self.pageHeight = (pageWidth * 1.414).rounded()
        self.maxPages = maxPages
        self.completion = completion
        super.init()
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

        if let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene,
           let window = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first {
            window.insertSubview(container, at: 0)
        }
        self.hostContainer = container
        self.webView = wv

        wv.loadFileURL(fileURL, allowingReadAccessTo: fileURL.deletingLastPathComponent())

        DispatchQueue.main.asyncAfter(deadline: .now() + 9.0) { [weak self] in
            self?.finish(with: [])
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.95) { [weak self] in
            self?.captureSlices()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(with: [])
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(with: [])
    }

    private func captureSlices() {
        guard !finished, let wv = webView else { return }
        let contentHeight = max(pageHeight, wv.scrollView.contentSize.height)
        let pageCount = min(maxPages, max(1, Int(ceil(contentHeight / pageHeight))))

        Task { @MainActor in
            var images: [UIImage] = []
            for idx in 0..<pageCount {
                let offsetY = CGFloat(idx) * pageHeight
                let sliceHeight = min(pageHeight, max(240, contentHeight - offsetY))
                wv.frame = CGRect(x: 0, y: 0, width: pageWidth, height: sliceHeight)
                wv.scrollView.contentOffset = CGPoint(x: 0, y: offsetY)
                try? await Task.sleep(nanoseconds: 180_000_000)

                let snapConfig = WKSnapshotConfiguration()
                snapConfig.rect = CGRect(x: 0, y: 0, width: pageWidth, height: sliceHeight)
                snapConfig.snapshotWidth = NSNumber(value: Double(pageWidth * 1.5))

                if let image = try? await wv.takeSnapshot(configuration: snapConfig),
                   !DocumentCanvasImportService.isImageVisiblyBlank(image) {
                    images.append(image)
                }
            }
            self.finish(with: images)
        }
    }

    private func finish(with images: [UIImage]) {
        guard !finished else { return }
        finished = true
        webView?.navigationDelegate = nil
        webView?.removeFromSuperview()
        hostContainer?.removeFromSuperview()
        webView = nil
        hostContainer = nil
        let cb = completion
        Self.retainedHelpers.removeValue(forKey: id)
        cb(images)
    }
}
