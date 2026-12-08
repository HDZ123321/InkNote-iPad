import Foundation
import PDFKit
import UIKit
import WebKit

/// Renders imported PDFs, Word (.docx/.doc), PowerPoint, Excel, RTF, and images into crisp canvas images
/// so users can paste shared documents directly onto any active InkNote canvas and annotate with Apple Pencil.
@MainActor
enum DocumentCanvasImportService {

    /// Renders up to `maxPages` pages of a PDF into crisp UIImages ready to be pasted onto a canvas.
    /// Uses `.cropBox` + `page.transform(for: .cropBox)` so rotated (90/270) & cropped PDFs have ZERO blank top gaps or clipped edges!
    static func renderPDFPages(url: URL, maxPages: Int = 12, targetWidth: CGFloat = 1400) -> [UIImage] {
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

    /// Uses an offscreen WKWebView (which natively renders .docx, .doc, .pptx, .xlsx, .rtf, .html on iPadOS)
    /// to snapshot the document into high-DPI page slices for direct Apple Pencil annotation on the canvas.
    static func renderOfficeDocumentImages(url: URL, pageWidth: CGFloat = 960, maxPages: Int = 8) async -> [UIImage] {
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
}

@MainActor
private final class OffscreenDocumentSnapshotter: NSObject, WKNavigationDelegate {
    private static var retainedHelpers: [UUID: OffscreenDocumentSnapshotter] = [:]

    private let id = UUID()
    private let fileURL: URL
    private let pageWidth: CGFloat
    private let pageHeight: CGFloat
    private let maxPages: Int
    private let completion: ([UIImage]) -> Void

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
        let wv = WKWebView(frame: CGRect(x: -pageWidth - 40, y: 0, width: pageWidth, height: pageHeight), configuration: config)
        wv.navigationDelegate = self
        wv.isOpaque = true
        wv.alpha = 0.01
        wv.isUserInteractionEnabled = false
        wv.backgroundColor = .white
        wv.scrollView.backgroundColor = .white
        wv.scrollView.showsVerticalScrollIndicator = false
        wv.scrollView.showsHorizontalScrollIndicator = false
        // Attach invisibly to active window so iPadOS 26 WebKit actually renders Office documents for takeSnapshot!
        if let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene,
           let window = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first {
            window.addSubview(wv)
        }
        self.webView = wv

        wv.loadFileURL(fileURL, allowingReadAccessTo: fileURL.deletingLastPathComponent())

        // Safety timeout so we never hang
        DispatchQueue.main.asyncAfter(deadline: .now() + 9.0) { [weak self] in
            self?.finish(with: [])
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Wait briefly for WebKit Office document layout to settle
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { [weak self] in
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
                try? await Task.sleep(nanoseconds: 140_000_000)

                let snapConfig = WKSnapshotConfiguration()
                snapConfig.rect = CGRect(x: 0, y: 0, width: pageWidth, height: sliceHeight)
                snapConfig.snapshotWidth = NSNumber(value: Double(pageWidth * 2.0))

                if let image = try? await wv.takeSnapshot(configuration: snapConfig) {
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
        webView = nil
        let cb = completion
        Self.retainedHelpers.removeValue(forKey: id)
        cb(images)
    }
}
