import Foundation
import ImageIO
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
    /// Automatically splits sparse/huge infinite-canvas drawings into spatial chunks (max 12)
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
            if Task.isCancelled { return "" }
            let rendered = await renderDrawingChunk(drawing, rect: rect, maxDim: maxDim, darkCanvas: darkCanvas)
            var recognized = await recognizeText(from: rendered.image)
            var didRetrySmallCluster = false
            var finalScale = rendered.scale
            var finalPixelSize = rendered.pixelSize

            // Small/light/angled stroke cluster retry: upscale cleanly to 2.0x with 64pt white margin and disable language correction
            let clusterWidth = rect.maxX - rect.minX
            let clusterHeight = rect.maxY - rect.minY
            if !Task.isCancelled,
               recognized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               drawing.strokes.count >= 1,
               (drawing.bounds.width >= 10 || drawing.bounds.height >= 10),
               clusterWidth < 900,
               clusterHeight < 700 {
                let retryRect = drawing.bounds.insetBy(dx: -64, dy: -64)
                if retryRect.width > 4, retryRect.height > 4, retryRect.width.isFinite, retryRect.height.isFinite {
                    didRetrySmallCluster = true
                    let retryRendered = await renderDrawingChunk(drawing, rect: retryRect, maxDim: maxDim, forcedScale: 2.0, darkCanvas: darkCanvas)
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

        // Infinite-canvas gap-aware spatial clustering (never slices characters mid-stroke; up to 32 chunks in reading order)
        let chunks = clusterStrokes(drawing.strokes, origin: drawing.bounds.origin, bandSize: 1400, maxChunks: 32)
        var results: [String] = []
        var chunkScales: [CGFloat] = []

        for chunkStrokes in chunks {
            if Task.isCancelled { return "" }
            let subDrawing = PKDrawing(strokes: chunkStrokes)
            guard !subDrawing.bounds.isNull,
                  !subDrawing.bounds.isEmpty,
                  !subDrawing.bounds.isInfinite,
                  subDrawing.bounds.width.isFinite,
                  subDrawing.bounds.height.isFinite else { continue }
            let chunkRect = subDrawing.bounds.insetBy(dx: -padding, dy: -padding)
            guard chunkRect.width > 4, chunkRect.height > 4 else { continue }

            let rendered = await renderDrawingChunk(subDrawing, rect: chunkRect, maxDim: maxDim, darkCanvas: darkCanvas)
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
        struct StrokeCluster {
            var bounds: CGRect
            var strokes: [PKStroke]
        }

        let valid: [(bounds: CGRect, stroke: PKStroke)] = strokes.compactMap { s in
            let b = s.renderBounds
            guard !b.isNull, !b.isEmpty, b.minX.isFinite, b.minY.isFinite, b.width.isFinite, b.height.isFinite else {
                return nil
            }
            return (b, s)
        }.sorted { lhs, rhs in
            if abs(lhs.bounds.midY - rhs.bounds.midY) > 48 {
                return lhs.bounds.midY < rhs.bounds.midY
            }
            return lhs.bounds.minX < rhs.bounds.minX
        }

        var clusters: [StrokeCluster] = []
        let maxClusterSpan = max(900, bandSize)

        for item in valid {
            var mergedIdx: Int? = nil
            // Scan recent clusters first for fast O(N) paragraph/column grouping without splitting CJK glyphs across grid seams
            let scanStart = max(0, clusters.count - 18)
            for idx in stride(from: clusters.count - 1, through: scanStart, by: -1) {
                let cb = clusters[idx].bounds
                let expanded = cb.insetBy(dx: -160, dy: -96)
                guard expanded.intersects(item.bounds) else { continue }
                let candidateUnion = cb.union(item.bounds)
                if candidateUnion.width <= maxClusterSpan && candidateUnion.height <= maxClusterSpan {
                    mergedIdx = idx
                    break
                }
            }
            if let idx = mergedIdx {
                clusters[idx].bounds = clusters[idx].bounds.union(item.bounds)
                clusters[idx].strokes.append(item.stroke)
            } else {
                clusters.append(StrokeCluster(bounds: item.bounds, strokes: [item.stroke]))
            }
        }

        let ordered: [StrokeCluster]
        if clusters.count <= maxChunks {
            ordered = clusters
        } else {
            ordered = Array(clusters.sorted { $0.strokes.count > $1.strokes.count }.prefix(maxChunks))
        }

        return ordered.sorted { a, b in
            let rowBandA = Int(floor((a.bounds.minY - origin.y) / 260.0))
            let rowBandB = Int(floor((b.bounds.minY - origin.y) / 260.0))
            if rowBandA != rowBandB { return rowBandA < rowBandB }
            return a.bounds.minX < b.bounds.minX
        }.map(\.strokes)
    }

    private static func colorLuminance(_ color: UIColor) -> CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        if color.getRed(&r, green: &g, blue: &b, alpha: &a) {
            return 0.299 * r + 0.587 * g + 0.114 * b
        }
        var white: CGFloat = 0
        if color.getWhite(&white, alpha: &a) {
            return white
        }
        return 0.0
    }

    /// Re-colors light/white ink strokes to high-contrast charcoal black so white-on-dark handwriting
    /// remains 100% legible when rasterized on white for Apple Vision OCR, while keeping translucent highlighters from obscuring text.
    private static func highContrastDrawingForOCR(_ drawing: PKDrawing, darkCanvas: Bool) -> PKDrawing {
        let darkInk = UIColor(white: 0.08, alpha: 1.0)
        var changed = false
        let mapped: [PKStroke] = drawing.strokes.compactMap { stroke in
            if stroke.ink.inkType == .marker {
                // Keep soft translucent marker highlights out of high-contrast black ink so underlying handwriting remains readable
                changed = true
                return nil
            }
            let lum = colorLuminance(stroke.ink.color)
            if darkCanvas || lum > 0.72 {
                changed = true
                var copy = stroke
                copy.ink = PKInk(stroke.ink.inkType, color: darkInk)
                return copy
            }
            return stroke
        }
        if mapped.isEmpty && !drawing.strokes.isEmpty {
            return drawing
        }
        return changed ? PKDrawing(strokes: mapped) : drawing
    }

    private static func renderDrawingChunk(
        _ drawing: PKDrawing,
        rect: CGRect,
        maxDim: CGFloat,
        forcedScale: CGFloat? = nil,
        darkCanvas: Bool = false
    ) async -> (image: UIImage, scale: CGFloat, pixelSize: CGSize) {
        let maxFitScale = maxDim / max(rect.width, rect.height)
        let targetScale = forcedScale ?? maxFitScale
        let renderScale = max(0.25, min(2.0, min(targetScale, maxFitScale)))
        let pixelSize = CGSize(
            width: max(1, min(maxDim, ceil(rect.width * renderScale))),
            height: max(1, min(maxDim, ceil(rect.height * renderScale)))
        )

        let contrastDrawing = highContrastDrawingForOCR(drawing, darkCanvas: darkCanvas)
        // Perform only PKDrawing rasterization on MainActor; composite the white backing off-main to keep UI 120Hz.
        let inkImage: UIImage = await MainActor.run {
            var img: UIImage = UIImage()
            UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                img = contrastDrawing.image(from: rect, scale: renderScale)
            }
            return img
        }
        let renderedImage: UIImage = await Task.detached(priority: .userInitiated) {
            autoreleasepool {
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1.0
                format.opaque = true
                let renderer = UIGraphicsImageRenderer(size: pixelSize, format: format)
                return renderer.image { ctx in
                    let outRect = CGRect(origin: .zero, size: pixelSize)
                    UIColor.white.setFill()
                    ctx.fill(outRect)
                    inkImage.draw(in: outRect)
                }
            }
        }.value
        return (renderedImage, renderScale, pixelSize)
    }

    private static func cgOrientation(from orientation: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }

    /// Recognizes text from any UIImage using on-device Apple Vision OCR (preserving EXIF image orientation).
    static func recognizeText(from image: UIImage, usesLanguageCorrection: Bool = true) async -> String {
        if Task.isCancelled { return "" }
        guard let cgImage = image.cgImage else { return "" }
        let orientation = cgOrientation(from: image.imageOrientation)

        return await Task.detached(priority: .userInitiated) {
            if Task.isCancelled { return "" }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = usesLanguageCorrection
            request.automaticallyDetectsLanguage = true
            request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]

            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
            do {
                try handler.perform([request])
                if Task.isCancelled { return "" }
                let observations = request.results ?? []
                // Sort observations top-to-bottom (Vision normalized Y is bottom-up) and left-to-right on the same line
                let sortedObs = observations.sorted { lhs, rhs in
                    let lb = lhs.boundingBox
                    let rb = rhs.boundingBox
                    let lineTolerance = max(0.012, min(lb.height, rb.height) * 0.55)
                    if abs(lb.midY - rb.midY) > lineTolerance {
                        return lb.midY > rb.midY
                    }
                    return lb.minX < rb.minX
                }
                let lines = sortedObs.compactMap { $0.topCandidates(1).first?.string }
                return lines.joined(separator: "\n")
            } catch {
                DiagnosticsService.log(.error, level: .error, source: "HandwritingOCR", "Vision OCR 执行异常: \(error.localizedDescription)")
                return ""
            }
        }.value
    }
}

/// Safe pure-Swift mathematical expression evaluator (no Obj-C NSExpression crash risk).
enum MathEvaluator {
    enum EvalResult: Equatable, Sendable {
        case value(Double)
        case divideByZero
        case domainError
        case overflow
        case syntaxError

        var errorMessage: String? {
            switch self {
            case .value: return nil
            case .divideByZero: return "不能除以 0"
            case .domainError: return "超出定义域"
            case .overflow: return "数值溢出"
            case .syntaxError: return "表达式格式有误"
            }
        }
    }

    private static let multiplyXRegex = try? NSRegularExpression(pattern: #"(?<=[\d\)%π\s])[xX](?=[\d\(√π\s\-])"#)
    private static let formatterLock = NSLock()
    private static let cachedNumberFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.maximumFractionDigits = 8
        formatter.minimumFractionDigits = 0
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        return formatter
    }()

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
        if let regex = multiplyXRegex {
            let fullRange = NSRange(s.startIndex..<s.endIndex, in: s)
            s = regex.stringByReplacingMatches(in: s, range: fullRange, withTemplate: "*")
        }

        s = s
            .replacingOccurrences(of: "π", with: "pi")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\t", with: "")

        if let eqIdx = s.firstIndex(of: "=") {
            s = String(s[..<eqIdx])
        }

        // Auto-close unmatched trailing '(' so inputs like `sin(30` evaluate cleanly
        var openCount = 0
        for ch in s {
            if ch == "(" { openCount += 1 }
            else if ch == ")" { openCount = max(0, openCount - 1) }
        }
        if openCount > 0 && openCount <= 8 {
            s += String(repeating: ")", count: openCount)
        }
        return s
    }

    static func evaluateDetailed(_ raw: String) -> EvalResult {
        let normalized = normalizeExpression(raw)
        guard !normalized.isEmpty else { return .syntaxError }
        var parser = Parser(input: normalized)
        let res = parser.parseExpression()
        switch res {
        case .value(let val):
            guard parser.isAtEnd else { return .syntaxError }
            if val.isNaN { return .domainError }
            if !val.isFinite { return .overflow }
            return .value(val)
        default:
            return res
        }
    }

    static func evaluate(_ raw: String) -> Double? {
        if case .value(let v) = evaluateDetailed(raw) {
            return v
        }
        return nil
    }

    static func formatNumber(_ value: Double) -> String {
        if value.isNaN || value.isInfinite { return "错误" }
        let cleaned = abs(value) < 1e-12 ? 0.0 : value
        if abs(cleaned - cleaned.rounded()) < 1e-9 && abs(cleaned) < 1e15 {
            return String(format: "%.0f", cleaned.rounded())
        }
        if abs(cleaned) >= 1e12 || (abs(cleaned) > 0 && abs(cleaned) < 1e-6) {
            return String(format: "%.6g", cleaned)
        }
        return formatterLock.withLock {
            cachedNumberFormatter.string(from: NSNumber(value: cleaned)) ?? "\(cleaned)"
        }
    }

    private struct Parser {
        let chars: [Character]
        var index: Int = 0
        var depth: Int = 0
        private let maxDepth = 64

        init(input: String) {
            self.chars = Array(input)
        }

        var isAtEnd: Bool { index >= chars.count }
        var current: Character? { isAtEnd ? nil : chars[index] }

        private func startsImplicitFactor(_ ch: Character) -> Bool {
            ch == "(" || ch == "√" || ch.isLetter
        }

        mutating func parseExpression() -> EvalResult {
            guard depth < maxDepth else { return .syntaxError }
            depth += 1
            defer { depth -= 1 }

            let firstRes = parseTerm()
            guard case .value(var left) = firstRes else { return firstRes }
            while let ch = current, ch == "+" || ch == "-" {
                index += 1
                let rightRes = parseTerm()
                guard case .value(let right) = rightRes else { return rightRes }
                left = (ch == "+") ? (left + right) : (left - right)
                if !left.isFinite { return .overflow }
            }
            return .value(left)
        }

        mutating func parseTerm() -> EvalResult {
            let firstRes = parseUnary()
            guard case .value(var left) = firstRes else { return firstRes }
            while let ch = current {
                if ch == "*" || ch == "/" {
                    index += 1
                    let rightRes = parseUnary()
                    guard case .value(let right) = rightRes else { return rightRes }
                    if ch == "/" {
                        guard right != 0 else { return .divideByZero }
                        left /= right
                    } else {
                        left *= right
                    }
                    if !left.isFinite { return .overflow }
                } else if startsImplicitFactor(ch) {
                    // Implicit multiplication: 2pi, 2(3+4), 2√9, 2sin(30), (a)(b)
                    let rightRes = parsePower()
                    guard case .value(let right) = rightRes else { return rightRes }
                    left *= right
                    if !left.isFinite { return .overflow }
                } else {
                    break
                }
            }
            return .value(left)
        }

        /// Unary operators have LOWER precedence than `^` on the left (`-2^2 == -(2^2) == -4`)
        /// while right-hand exponents call `parseUnary()` (`2^-3 == 0.125`).
        mutating func parseUnary() -> EvalResult {
            guard depth < maxDepth else { return .syntaxError }
            depth += 1
            defer { depth -= 1 }

            if current == "+" {
                index += 1
                return parseUnary()
            }
            if current == "-" {
                index += 1
                let res = parseUnary()
                guard case .value(let v) = res else { return res }
                return .value(-v)
            }
            if current == "√" {
                index += 1
                let res = parseUnary()
                guard case .value(let v) = res else { return res }
                guard v >= 0 else { return .domainError }
                return .value(sqrt(v))
            }
            return parsePower()
        }

        mutating func parsePower() -> EvalResult {
            let baseRes = parsePostfix()
            guard case .value(let base) = baseRes else { return baseRes }
            if current == "^" {
                index += 1
                let expRes = parseUnary()
                guard case .value(let expVal) = expRes else { return expRes }
                let result = pow(base, expVal)
                if result.isNaN { return .domainError }
                if !result.isFinite { return .overflow }
                return .value(result)
            }
            return .value(base)
        }

        mutating func parsePostfix() -> EvalResult {
            let primaryRes = parsePrimary()
            guard case .value(var val) = primaryRes else { return primaryRes }
            while current == "%" {
                index += 1
                val /= 100.0
            }
            return .value(val)
        }

        mutating func parsePrimary() -> EvalResult {
            guard let ch = current else { return .syntaxError }

            if ch == "(" {
                index += 1
                let inner = parseExpression()
                guard case .value(let val) = inner else { return inner }
                guard current == ")" else { return .syntaxError }
                index += 1
                return .value(val)
            }

            if ch.isNumber || ch == "." {
                var numStr = ""
                var hasDot = false
                while let c = current, c.isNumber || (c == "." && !hasDot) {
                    if c == "." { hasDot = true }
                    numStr.append(c)
                    index += 1
                }
                // Scientific notation (`1e+20`, `2.5E-4`) — only consume `e`/`E` when followed by exponent digits
                if let expChar = current, expChar == "e" || expChar == "E" {
                    var look = index + 1
                    if look < chars.count && (chars[look] == "+" || chars[look] == "-") {
                        look += 1
                    }
                    if look < chars.count && chars[look].isNumber {
                        numStr.append(expChar)
                        index += 1
                        if let sign = current, sign == "+" || sign == "-" {
                            numStr.append(sign)
                            index += 1
                        }
                        while let d = current, d.isNumber {
                            numStr.append(d)
                            index += 1
                        }
                    }
                }
                guard let parsed = Double(numStr) else { return .syntaxError }
                if !parsed.isFinite { return .overflow }
                return .value(parsed)
            }

            if ch.isLetter {
                var ident = ""
                while let c = current, c.isLetter {
                    ident.append(c)
                    index += 1
                }
                let lower = ident.lowercased()
                if lower == "pi" { return .value(Double.pi) }
                if lower == "e" { return .value(M_E) }
                // Parse parenthesized argument strictly inside `(...)` so `sin(30)^2` evaluates as `(sin(30))^2`
                // and check radian mode (`pi`) per-argument so `pi + sin(30)` keeps `sin(30)` in degrees!
                let argStart = index
                let argRes: EvalResult
                if current == "(" {
                    index += 1
                    let inner = parseExpression()
                    guard case .value(let v) = inner else { return inner }
                    guard current == ")" else { return .syntaxError }
                    index += 1
                    argRes = .value(v)
                } else {
                    argRes = parseUnary()
                }
                let argEnd = min(chars.count, max(argStart, index))
                let argSlice = String(chars[argStart..<argEnd]).lowercased()
                let argUsesRadians = argSlice.contains("pi")
                guard case .value(let arg) = argRes else { return argRes }
                switch lower {
                case "sqrt":
                    guard arg >= 0 else { return .domainError }
                    return .value(sqrt(arg))
                case "sin":
                    let deg = argUsesRadians ? (arg * 180.0 / Double.pi) : arg
                    let norm = ((deg.truncatingRemainder(dividingBy: 360.0)) + 360.0).truncatingRemainder(dividingBy: 360.0)
                    if abs(norm) < 1e-7 || abs(norm - 180.0) < 1e-7 || abs(norm - 360.0) < 1e-7 { return .value(0) }
                    return .value(sin(argUsesRadians ? arg : (arg * Double.pi / 180.0)))
                case "cos":
                    let deg = argUsesRadians ? (arg * 180.0 / Double.pi) : arg
                    let norm = ((deg.truncatingRemainder(dividingBy: 360.0)) + 360.0).truncatingRemainder(dividingBy: 360.0)
                    if abs(norm - 90.0) < 1e-7 || abs(norm - 270.0) < 1e-7 { return .value(0) }
                    return .value(cos(argUsesRadians ? arg : (arg * Double.pi / 180.0)))
                case "tan":
                    let deg = argUsesRadians ? (arg * 180.0 / Double.pi) : arg
                    let norm = ((deg.truncatingRemainder(dividingBy: 180.0)) + 180.0).truncatingRemainder(dividingBy: 180.0)
                    if abs(norm - 90.0) < 1e-7 { return .domainError }
                    if abs(norm) < 1e-7 || abs(norm - 180.0) < 1e-7 { return .value(0) }
                    let val = tan(argUsesRadians ? arg : (arg * Double.pi / 180.0))
                    return val.isFinite ? .value(val) : .domainError
                case "ln":
                    guard arg > 0 else { return .domainError }
                    return .value(log(arg))
                case "log":
                    guard arg > 0 else { return .domainError }
                    return .value(log10(arg))
                case "exp":
                    let val = exp(arg)
                    return val.isFinite ? .value(val) : .overflow
                case "abs":
                    return .value(abs(arg))
                default:
                    return .syntaxError
                }
            }

            return .syntaxError
        }
    }
}
