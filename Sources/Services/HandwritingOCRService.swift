import Foundation
import PencilKit
import UIKit
import Vision

enum HandwritingOCRService {
    /// Recognizes handwritten text from a PKDrawing using on-device Apple Vision OCR.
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
        let renderScale = max(0.1, min(2.0, maxDim / max(rect.width, rect.height)))
        let pixelSize = CGSize(
            width: max(1, min(maxDim, ceil(rect.width * renderScale))),
            height: max(1, min(maxDim, ceil(rect.height * renderScale)))
        )

        // Render high-contrast image on white background on the main actor with clamped bitmap dimensions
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

        let recognized = await recognizeText(from: renderedImage)
        let elapsedMs = Int(((CFAbsoluteTimeGetCurrent() - startTime) * 1000.0).rounded())
        DiagnosticsService.log(
            .perf,
            level: elapsedMs > 1500 ? .warn : .info,
            source: "HandwritingOCR",
            "手写 OCR 完成 | 位图 \(Int(pixelSize.width))×\(Int(pixelSize.height))px | 笔画 \(drawing.strokes.count) | 识别 \(recognized.count) 字 | 耗时 \(elapsedMs)ms"
        )
        return recognized
    }

    /// Recognizes text from any UIImage using on-device Apple Vision OCR.
    static func recognizeText(from image: UIImage) async -> String {
        guard let cgImage = image.cgImage else { return "" }

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]

                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                do {
                    try handler.perform([request])
                    let observations = (request.results as? [VNRecognizedTextObservation]) ?? []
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
            .replacingOccurrences(of: "x", with: "*")
            .replacingOccurrences(of: "X", with: "*")
            .replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "（", with: "(")
            .replacingOccurrences(of: "）", with: ")")
            .replacingOccurrences(of: "＝", with: "=")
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
                case "abs": return abs(arg)
                default: return nil
                }
            }

            return nil
        }
    }
}
