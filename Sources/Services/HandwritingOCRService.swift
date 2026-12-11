import Foundation
import PencilKit
import UIKit
import Vision

enum HandwritingOCRService {
    private struct SpatialCellKey: Hashable {
        let row: Int
        let col: Int
    }

    /// Recognizes handwritten text within the current viewport first (crisp 1.5x–2.0x scale on infinite canvases).
    /// When `visibleRect` is provided, filters strokes intersecting `visibleRect.insetBy(dx: -80, dy: -80)`.
    static func recognizeText(from drawing: PKDrawing, visibleRect: CGRect?, darkCanvas: Bool = false) async -> String {
        guard !drawing.strokes.isEmpty else { return "" }

        if let visibleRect,
           !visibleRect.isNull,
           !visibleRect.isEmpty,
           visibleRect.width.isFinite,
           visibleRect.height.isFinite,
           visibleRect.width > 4,
           visibleRect.height > 4 {
            let searchRect = visibleRect.insetBy(dx: -80, dy: -80)
            let visibleStrokes = drawing.strokes.filter { $0.renderBounds.intersects(searchRect) }
            guard !visibleStrokes.isEmpty else { return "" }
            let viewportDrawing = PKDrawing(strokes: visibleStrokes)
            return await recognizeText(from: viewportDrawing, darkCanvas: darkCanvas)
        }

        return await recognizeText(from: drawing, darkCanvas: darkCanvas)
    }

    /// Recognizes handwritten text from a PKDrawing using on-device Apple Vision OCR.
    /// Automatically splits sparse/huge infinite-canvas drawings into spatial chunks (max 6)
    /// whenever single-shot scale drops below 0.75x so strokes never shrink to unreadable pixels.
    static func recognizeText(from drawing: PKDrawing, darkCanvas: Bool = false) async -> String {
        guard !drawing.strokes.isEmpty,
              !drawing.bounds.isNull,
              !drawing.bounds.isEmpty,
              !drawing.bounds.isInfinite,
              drawing.bounds.width.isFinite,
              drawing.bounds.height.isFinite else { return "" }

        let startTime = CFAbsoluteTimeGetCurrent()
        let padding: CGFloat = 40
        let rect = drawing.bounds.insetBy(dx: -padding, dy: -padding)
        guard rect.width > 4, rect.height > 4, rect.width.isFinite, rect.height.isFinite else { return "" }

        let maxDim: CGFloat = 2048
        let singleShotScale = max(0.1, min(2.0, maxDim / max(rect.width, rect.height)))

        if singleShotScale >= 0.75 {
            let rendered = await renderDrawingChunk(drawing, rect: rect, maxDim: maxDim)
            var recognized = await recognizeText(from: rendered.image)
            var didRetrySmallCluster = false
            var finalScale = rendered.scale
            var finalPixelSize = rendered.pixelSize

            // Small/light/angled stroke cluster retry: upscale cleanly to 2.0x with 64pt white margin and disable language correction
            let clusterWidth = rect.maxX - rect.minX
            let clusterHeight = rect.maxY - rect.minY
            if recognized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               drawing.strokes.count >= 1,
               (drawing.bounds.width >= 10 || drawing.bounds.height >= 10),
               clusterWidth < 900,
               clusterHeight < 700 {
                let retryRect = drawing.bounds.insetBy(dx: -64, dy: -64)
                if retryRect.width > 4, retryRect.height > 4, retryRect.width.isFinite, retryRect.height.isFinite {
                    didRetrySmallCluster = true
                    let retryRendered = await renderDrawingChunk(drawing, rect: retryRect, maxDim: maxDim, forcedScale: 2.0)
                    finalScale = retryRendered.scale
                    finalPixelSize = retryRendered.pixelSize
                    let retryText = await recognizeText(from: retryRendered.image, usesLanguageCorrection: false)
                    if !retryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        recognized = retryText
                    }
                }
            }

            let elapsedMs = Int(((CFAbsoluteTimeGetCurrent() - startTime) * 1000.0).rounded())
            let retryNote = didRetrySmallCluster ? " | 2.0x/+64pt 重试" : ""
            DiagnosticsService.log(
                .perf,
                level: elapsedMs > 1500 ? .warn : .info,
                source: "HandwritingOCR",
                "手写 OCR 完成 | 分块 1 | 缩放 \(String(format: "%.2fx", finalScale)) | 位图 \(Int(finalPixelSize.width))×\(Int(finalPixelSize.height))px | 笔画 \(drawing.strokes.count) | 识别 \(recognized.count) 字\(retryNote) | 耗时 \(elapsedMs)ms"
            )
            return recognized
        }

        // Infinite-canvas spatial chunking (1400pt bands/grid, max 6 chunks ordered top-to-bottom)
        let chunks = clusterStrokes(drawing.strokes, origin: drawing.bounds.origin, bandSize: 1400, maxChunks: 6)
        var results: [String] = []
        var chunkScales: [CGFloat] = []

        for chunkStrokes in chunks {
            let subDrawing = PKDrawing(strokes: chunkStrokes)
            guard !subDrawing.bounds.isNull,
                  !subDrawing.bounds.isEmpty,
                  !subDrawing.bounds.isInfinite,
                  subDrawing.bounds.width.isFinite,
                  subDrawing.bounds.height.isFinite else { continue }
            let chunkRect = subDrawing.bounds.insetBy(dx: -padding, dy: -padding)
            guard chunkRect.width > 4, chunkRect.height > 4 else { continue }

            let rendered = await renderDrawingChunk(subDrawing, rect: chunkRect, maxDim: maxDim)
            chunkScales.append(rendered.scale)

            let text = await recognizeText(from: rendered.image)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                results.append(text)
            }
        }

        let joined = results.joined(separator: "\n")
        let avgScale = chunkScales.isEmpty ? singleShotScale : (chunkScales.reduce(0, +) / CGFloat(chunkScales.count))
        let elapsedMs = Int(((CFAbsoluteTimeGetCurrent() - startTime) * 1000.0).rounded())
        DiagnosticsService.log(
            .perf,
            level: elapsedMs > 2500 ? .warn : .info,
            source: "HandwritingOCR",
            "手写分块 OCR 完成 | 分块 \(chunks.count) | 有效缩放 \(String(format: "%.2fx", avgScale)) (原单图 \(String(format: "%.2fx", singleShotScale))) | 笔画 \(drawing.strokes.count) | 识别 \(joined.count) 字 | 耗时 \(elapsedMs)ms"
        )
        return joined
    }

    private static func clusterStrokes(
        _ strokes: [PKStroke],
        origin: CGPoint,
        bandSize: CGFloat,
        maxChunks: Int
    ) -> [[PKStroke]] {
        var buckets: [SpatialCellKey: [PKStroke]] = [:]
        for stroke in strokes {
            let b = stroke.renderBounds
            guard !b.isNull, b.midX.isFinite, b.midY.isFinite else { continue }
            let row = Int(floor((b.midY - origin.y) / bandSize))
            let col = Int(floor((b.midX - origin.x) / bandSize))
            buckets[SpatialCellKey(row: row, col: col), default: []].append(stroke)
        }

        let selectedKeys: [SpatialCellKey]
        if buckets.count <= maxChunks {
            selectedKeys = buckets.keys.sorted { ($0.row, $0.col) < ($1.row, $1.col) }
        } else {
            // Keep the densest spatial clusters while preserving top-to-bottom reading order
            let densest = buckets
                .sorted { $0.value.count > $1.value.count }
                .prefix(maxChunks)
                .map(\.key)
            selectedKeys = densest.sorted { ($0.row, $0.col) < ($1.row, $1.col) }
        }

        return selectedKeys.compactMap { buckets[$0] }
    }

    private static func renderDrawingChunk(
        _ drawing: PKDrawing,
        rect: CGRect,
        maxDim: CGFloat,
        forcedScale: CGFloat? = nil
    ) async -> (image: UIImage, scale: CGFloat, pixelSize: CGSize) {
        let maxFitScale = maxDim / max(rect.width, rect.height)
        let targetScale = forcedScale ?? maxFitScale
        let renderScale = max(0.25, min(2.0, min(targetScale, maxFitScale)))
        let pixelSize = CGSize(
            width: max(1, min(maxDim, ceil(rect.width * renderScale))),
            height: max(1, min(maxDim, ceil(rect.height * renderScale)))
        )

        let renderedImage: UIImage = await MainActor.run {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            format.opaque = true
            let renderer = UIGraphicsImageRenderer(size: pixelSize, format: format)
            return renderer.image { ctx in
                let outRect = CGRect(origin: .zero, size: pixelSize)
                UIColor.white.setFill()
                ctx.fill(outRect)

                var inkImage: UIImage?
                UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                    inkImage = drawing.image(from: rect, scale: renderScale)
                }
                inkImage?.draw(in: outRect)
            }
        }
        return (renderedImage, renderScale, pixelSize)
    }

    /// Recognizes text from any UIImage using on-device Apple Vision OCR.
    static func recognizeText(from image: UIImage, usesLanguageCorrection: Bool = true) async -> String {
        guard let cgImage = image.cgImage else { return "" }

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = usesLanguageCorrection
                request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]

                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                do {
                    try handler.perform([request])
                    let observations = request.results ?? []
                    let lines = observations.compactMap { $0.topCandidates(1).first?.string }
                    continuation.resume(returning: lines.joined(separator: "\n"))
                } catch {
                    DiagnosticsService.log(.error, level: .error, source: "HandwritingOCR", "Vision OCR 执行异常: \(error.localizedDescription)")
                    continuation.resume(returning: "")
                }
            }
        }
    }
}

/// Safe pure-Swift mathematical expression evaluator (no Obj-C NSExpression crash risk).
enum MathEvaluator {
    static func normalizeExpression(_ raw: String) -> String {
        var s = raw
            .replacingOccurrences(of: "×", with: "*")
            .replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "（", with: "(")
            .replacingOccurrences(of: "）", with: ")")
            .replacingOccurrences(of: "＝", with: "=")

        // Only replace standalone 'x'/'X' multiplication signs between numbers/parens/spaces so identifiers like 'exp' are never corrupted
        if let regex = try? NSRegularExpression(pattern: #"(?<=[\d\)%π\s])[xX](?=[\d\(√π\s\-])"#) {
            let fullRange = NSRange(s.startIndex..<s.endIndex, in: s)
            s = regex.stringByReplacingMatches(in: s, range: fullRange, withTemplate: "*")
        }

        s = s
            .replacingOccurrences(of: "π", with: "pi")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\n", with: "")

        if let eqIdx = s.firstIndex(of: "=") {
            s = String(s[..<eqIdx])
        }
        return s
    }

    static func evaluate(_ raw: String) -> Double? {
        let normalized = normalizeExpression(raw)
        guard !normalized.isEmpty else { return nil }
        var parser = Parser(input: normalized)
        guard let value = parser.parseExpression(), parser.isAtEnd, value.isFinite else {
            return nil
        }
        return value
    }

    static func formatNumber(_ value: Double) -> String {
        if value.isNaN || value.isInfinite { return "错误" }
        if abs(value - value.rounded()) < 1e-9 && abs(value) < 1e15 {
            return String(format: "%.0f", value.rounded())
        }
        let formatter = NumberFormatter()
        formatter.maximumFractionDigits = 8
        formatter.minimumFractionDigits = 0
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    private struct Parser {
        let chars: [Character]
        var index: Int = 0

        init(input: String) {
            self.chars = Array(input)
        }

        var isAtEnd: Bool { index >= chars.count }
        var current: Character? { isAtEnd ? nil : chars[index] }

        mutating func parseExpression() -> Double? {
            guard var left = parseTerm() else { return nil }
            while let ch = current, ch == "+" || ch == "-" {
                index += 1
                guard let right = parseTerm() else { return nil }
                left = (ch == "+") ? (left + right) : (left - right)
            }
            return left
        }

        mutating func parseTerm() -> Double? {
            guard var left = parsePower() else { return nil }
            while let ch = current, ch == "*" || ch == "/" {
                index += 1
                guard let right = parsePower() else { return nil }
                if ch == "/" {
                    guard right != 0 else { return nil }
                    left /= right
                } else {
                    left *= right
                }
            }
            return left
        }

        mutating func parsePower() -> Double? {
            guard var base = parseUnary() else { return nil }
            if current == "^" {
                index += 1
                guard let exp = parsePower() else { return nil }
                base = pow(base, exp)
            }
            return base
        }

        mutating func parseUnary() -> Double? {
            if current == "+" {
                index += 1
                return parseUnary()
            }
            if current == "-" {
                index += 1
                guard let v = parseUnary() else { return nil }
                return -v
            }
            if current == "√" {
                index += 1
                guard let v = parseUnary(), v >= 0 else { return nil }
                return sqrt(v)
            }
            return parsePostfix()
        }

        mutating func parsePostfix() -> Double? {
            guard var val = parsePrimary() else { return nil }
            while current == "%" {
                index += 1
                val /= 100.0
            }
            return val
        }

        mutating func parsePrimary() -> Double? {
            guard let ch = current else { return nil }

            if ch == "(" {
                index += 1
                guard let val = parseExpression(), current == ")" else { return nil }
                index += 1
                return val
            }

            if ch.isNumber || ch == "." {
                var numStr = ""
                while let c = current, c.isNumber || c == "." {
                    numStr.append(c)
                    index += 1
                }
                return Double(numStr)
            }

            if ch.isLetter {
                var ident = ""
                while let c = current, c.isLetter {
                    ident.append(c)
                    index += 1
                }
                let lower = ident.lowercased()
                if lower == "pi" { return Double.pi }
                if lower == "e" { return M_E }
                guard let arg = parsePrimary() else { return nil }
                switch lower {
                case "sqrt": return arg >= 0 ? sqrt(arg) : nil
                case "sin": return sin(arg * Double.pi / 180.0)
                case "cos": return cos(arg * Double.pi / 180.0)
                case "tan": return tan(arg * Double.pi / 180.0)
                case "ln": return arg > 0 ? log(arg) : nil
                case "log": return arg > 0 ? log10(arg) : nil
                case "exp": return exp(arg)
                case "abs": return abs(arg)
                default: return nil
                }
            }

            return nil
        }
    }
}
