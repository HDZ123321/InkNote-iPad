import Foundation
import PencilKit
import UIKit

/// Hold-to-Snap Perfect Shape Recognizer (完美形状拟合引擎).
/// Converts a hand-drawn PKStroke (after the user pauses ~0.4s at stroke end) into a clean
/// straight line, arrow, circle, ellipse, triangle, rectangle, square, or smooth arc while
/// preserving the original PKInk, color, opacity, and average stroke width.
enum PerfectShapeRecognizer {

    struct SnapResult {
        let stroke: PKStroke
        let shapeName: String
    }

    static func recognizeAndSnap(stroke: PKStroke) -> SnapResult? {
        let rawPoints = samplePoints(from: stroke)
        guard rawPoints.count >= 6 else { return nil }

        let bbox = boundingBox(of: rawPoints)
        let diag = hypot(bbox.width, bbox.height)
        guard diag >= 26 else { return nil }

        let pathLen = polylineLength(rawPoints)
        guard pathLen >= 28 else { return nil }

        let avgSize = averagePointSize(of: stroke)
        let startPt = rawPoints.first!
        let endPt = rawPoints.last!
        let endGap = hypot(endPt.x - startPt.x, endPt.y - startPt.y)

        // 1. Check Arrow (open stroke with a straight shaft + sharp barb at the end)
        if endGap > diag * 0.25, let arrowPoints = detectArrow(points: rawPoints, diag: diag) {
            return SnapResult(
                stroke: buildPKStroke(points: arrowPoints, ink: stroke.ink, pointSize: avgSize),
                shapeName: "箭头"
            )
        }

        // 2. Check Straight Line (very low max deviation from segment start->end)
        let lineDev = maxPerpendicularDistance(points: rawPoints, a: startPt, b: endPt)
        if endGap > diag * 0.65 && lineDev <= max(10.0, diag * 0.085) {
            let snappedEnd = snapLineAngle(from: startPt, to: endPt)
            let dense = interpolatePolyline([startPt, snappedEnd], step: 4.0)
            return SnapResult(
                stroke: buildPKStroke(points: dense, ink: stroke.ink, pointSize: avgSize),
                shapeName: "直线"
            )
        }

        // 3. Closed shapes (start and end reasonably close, or path loops around centroid)
        let isClosed = endGap <= max(32.0, diag * 0.34)
        if isClosed {
            let simplified = rdpSimplify(points: rawPoints + [startPt], epsilon: max(8.0, diag * 0.065))
            let corners = dedupeClosedCorners(simplified, minDist: max(18.0, diag * 0.14))

            // 3a. Check Circle / Ellipse first by radial fit
            let center = CGPoint(x: bbox.midX, y: bbox.midY)
            let rx = max(8.0, bbox.width * 0.5)
            let ry = max(8.0, bbox.height * 0.5)
            let ellipseErr = normalizedEllipseError(points: rawPoints, center: center, rx: rx, ry: ry)

            // 3b. Polygon corner count
            if corners.count == 3 && ellipseErr > 0.11 {
                let tri = interpolatePolyline([corners[0], corners[1], corners[2], corners[0]], step: 4.0)
                return SnapResult(
                    stroke: buildPKStroke(points: tri, ink: stroke.ink, pointSize: avgSize),
                    shapeName: "三角形"
                )
            }

            if corners.count == 4 && ellipseErr > 0.10 {
                let rectCorners = snapRectangle(from: bbox, corners: corners)
                let isSquare = abs(bbox.width - bbox.height) / max(1, max(bbox.width, bbox.height)) < 0.14
                let poly = interpolatePolyline(rectCorners + [rectCorners[0]], step: 4.0)
                return SnapResult(
                    stroke: buildPKStroke(points: poly, ink: stroke.ink, pointSize: avgSize),
                    shapeName: isSquare ? "正方形" : "矩形"
                )
            }

            if ellipseErr <= 0.22 {
                let aspect = rx / max(1, ry)
                let isCircle = aspect >= 0.82 && aspect <= 1.22
                let finalRx = isCircle ? (rx + ry) * 0.5 : rx
                let finalRy = isCircle ? (rx + ry) * 0.5 : ry
                let pts = buildEllipsePoints(center: center, rx: finalRx, ry: finalRy, segments: 96)
                return SnapResult(
                    stroke: buildPKStroke(points: pts, ink: stroke.ink, pointSize: avgSize),
                    shapeName: isCircle ? "正圆" : "椭圆"
                )
            }

            // Fallback closed polygon (3..5 vertices)
            if corners.count >= 3 && corners.count <= 5 {
                let poly = interpolatePolyline(corners + [corners[0]], step: 4.0)
                let name = corners.count == 3 ? "三角形" : (corners.count == 4 ? "四边形" : "多边形")
                return SnapResult(
                    stroke: buildPKStroke(points: poly, ink: stroke.ink, pointSize: avgSize),
                    shapeName: name
                )
            }
        }

        // 4. Open 2-segment crisp angle / polyline (e.g., L-shape or V-shape)
        let openCorners = rdpSimplify(points: rawPoints, epsilon: max(9.0, diag * 0.075))
        if openCorners.count == 3 {
            let dense = interpolatePolyline(openCorners, step: 4.0)
            return SnapResult(
                stroke: buildPKStroke(points: dense, ink: stroke.ink, pointSize: avgSize),
                shapeName: "折线"
            )
        }

        // 5. Smooth quadratic Bézier arc fallback when user explicitly held at stroke end
        let midPt = rawPoints[rawPoints.count / 2]
        let control = CGPoint(
            x: 2 * midPt.x - 0.5 * (startPt.x + endPt.x),
            y: 2 * midPt.y - 0.5 * (startPt.y + endPt.y)
        )
        let arcPts = buildQuadraticBezier(p0: startPt, p1: control, p2: endPt, steps: 64)
        return SnapResult(
            stroke: buildPKStroke(points: arcPts, ink: stroke.ink, pointSize: avgSize),
            shapeName: "平滑曲线"
        )
    }

    // MARK: - Geometry Helpers

    private static func samplePoints(from stroke: PKStroke) -> [CGPoint] {
        let path = stroke.path
        let count = path.count
        guard count > 0 else { return [] }
        let strideStep = max(1, count / 160)
        var pts: [CGPoint] = []
        pts.reserveCapacity(min(count, 165))
        var i = 0
        while i < count {
            pts.append(path[i].location.applying(stroke.transform))
            i += strideStep
        }
        if let last = path.last {
            let lastPt = last.location.applying(stroke.transform)
            if pts.last != lastPt { pts.append(lastPt) }
        }
        return pts
    }

    private static func averagePointSize(of stroke: PKStroke) -> CGSize {
        let path = stroke.path
        guard path.count > 0 else { return CGSize(width: 4, height: 4) }
        var sumW: CGFloat = 0
        var sumH: CGFloat = 0
        let step = max(1, path.count / 24)
        var n: CGFloat = 0
        var i = 0
        while i < path.count {
            sumW += path[i].size.width
            sumH += path[i].size.height
            n += 1
            i += step
        }
        return CGSize(width: max(1.5, sumW / max(1, n)), height: max(1.5, sumH / max(1, n)))
    }

    private static func boundingBox(of points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points {
            if p.x < minX { minX = p.x }
            if p.x > maxX { maxX = p.x }
            if p.y < minY { minY = p.y }
            if p.y > maxY { maxY = p.y }
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private static func polylineLength(_ pts: [CGPoint]) -> CGFloat {
        guard pts.count > 1 else { return 0 }
        var total: CGFloat = 0
        for i in 1..<pts.count {
            total += hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y)
        }
        return total
    }

    private static func perpendicularDistance(point p: CGPoint, a: CGPoint, b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let len = hypot(dx, dy)
        guard len > 0.001 else { return hypot(p.x - a.x, p.y - a.y) }
        return abs(dy * p.x - dx * p.y + b.x * a.y - b.y * a.x) / len
    }

    private static func maxPerpendicularDistance(points: [CGPoint], a: CGPoint, b: CGPoint) -> CGFloat {
        var maxD: CGFloat = 0
        for p in points {
            let d = perpendicularDistance(point: p, a: a, b: b)
            if d > maxD { maxD = d }
        }
        return maxD
    }

    private static func snapLineAngle(from a: CGPoint, to b: CGPoint) -> CGPoint {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let len = hypot(dx, dy)
        guard len > 1 else { return b }
        let angle = atan2(dy, dx)
        let snapStep = CGFloat.pi / 4.0 // 45-degree increments (0, 45, 90, ...)
        let nearest = (angle / snapStep).rounded() * snapStep
        if abs(angle - nearest) < (7.0 * .pi / 180.0) {
            return CGPoint(x: a.x + cos(nearest) * len, y: a.y + sin(nearest) * len)
        }
        return b
    }

    /// Detects a single-stroke arrow: straight shaft from start -> tip, followed by a sharp return barb near the tip.
    private static func detectArrow(points: [CGPoint], diag: CGFloat) -> [CGPoint]? {
        guard points.count >= 12 else { return nil }
        let start = points[0]
        // Find point farthest from start as candidate tip
        var tipIdx = 0
        var maxDist: CGFloat = 0
        for i in 1..<points.count {
            let d = hypot(points[i].x - start.x, points[i].y - start.y)
            if d > maxDist {
                maxDist = d
                tipIdx = i
            }
        }
        guard tipIdx >= points.count * 55 / 100 && tipIdx < points.count - 3 else { return nil }
        let tip = points[tipIdx]
        let tailLen = polylineLength(Array(points[tipIdx...]))
        guard maxDist >= 48 && tailLen >= 14 && tailLen <= maxDist * 0.52 else { return nil }

        // Shaft must be reasonably straight
        let shaft = Array(points[0...tipIdx])
        let shaftDev = maxPerpendicularDistance(points: shaft, a: start, b: tip)
        guard shaftDev <= max(12.0, maxDist * 0.09) else { return nil }

        let snappedTip = snapLineAngle(from: start, to: tip)
        let angle = atan2(snappedTip.y - start.y, snappedTip.x - start.x)
        let headLen = max(16.0, min(34.0, maxDist * 0.16))
        let spread: CGFloat = 28.0 * .pi / 180.0
        let leftWing = CGPoint(
            x: snappedTip.x - cos(angle - spread) * headLen,
            y: snappedTip.y - sin(angle - spread) * headLen
        )
        let rightWing = CGPoint(
            x: snappedTip.x - cos(angle + spread) * headLen,
            y: snappedTip.y - sin(angle + spread) * headLen
        )

        // Single continuous polyline: start -> tip -> leftWing -> tip -> rightWing
        return interpolatePolyline([start, snappedTip, leftWing, snappedTip, rightWing], step: 3.5)
    }

    private static func normalizedEllipseError(points: [CGPoint], center: CGPoint, rx: CGFloat, ry: CGFloat) -> CGFloat {
        var totalErr: CGFloat = 0
        for p in points {
            let nx = (p.x - center.x) / rx
            let ny = (p.y - center.y) / ry
            let r = hypot(nx, ny)
            totalErr += abs(r - 1.0)
        }
        return totalErr / CGFloat(max(1, points.count))
    }

    private static func rdpSimplify(points: [CGPoint], epsilon: CGFloat) -> [CGPoint] {
        guard points.count > 2 else { return points }
        var maxDist: CGFloat = 0
        var index = 0
        let first = points.first!
        let last = points.last!
        for i in 1..<(points.count - 1) {
            let d = perpendicularDistance(point: points[i], a: first, b: last)
            if d > maxDist {
                maxDist = d
                index = i
            }
        }
        if maxDist > epsilon {
            let left = rdpSimplify(points: Array(points[0...index]), epsilon: epsilon)
            let right = rdpSimplify(points: Array(points[index...(points.count - 1)]), epsilon: epsilon)
            return Array(left.dropLast()) + right
        } else {
            return [first, last]
        }
    }

    private static func dedupeClosedCorners(_ pts: [CGPoint], minDist: CGFloat) -> [CGPoint] {
        var result: [CGPoint] = []
        for p in pts {
            if let last = result.last, hypot(p.x - last.x, p.y - last.y) < minDist {
                continue
            }
            result.append(p)
        }
        if result.count > 1, let first = result.first, let last = result.last,
           hypot(first.x - last.x, first.y - last.y) < minDist {
            result.removeLast()
        }
        return result
    }

    private static func snapRectangle(from bbox: CGRect, corners: [CGPoint]) -> [CGPoint] {
        // Snap cleanly to axis-aligned rectangle/square if roughly horizontal/vertical
        let isSquare = abs(bbox.width - bbox.height) / max(1, max(bbox.width, bbox.height)) < 0.14
        let w = isSquare ? (bbox.width + bbox.height) * 0.5 : bbox.width
        let h = isSquare ? w : bbox.height
        let rect = CGRect(x: bbox.midX - w * 0.5, y: bbox.midY - h * 0.5, width: w, height: h)
        return [
            CGPoint(x: rect.minX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.maxY)
        ]
    }

    private static func buildEllipsePoints(center: CGPoint, rx: CGFloat, ry: CGFloat, segments: Int) -> [CGPoint] {
        var pts: [CGPoint] = []
        pts.reserveCapacity(segments + 1)
        for i in 0...segments {
            let theta = (CGFloat(i) / CGFloat(segments)) * 2.0 * .pi
            pts.append(CGPoint(x: center.x + cos(theta) * rx, y: center.y + sin(theta) * ry))
        }
        return pts
    }

    private static func buildQuadraticBezier(p0: CGPoint, p1: CGPoint, p2: CGPoint, steps: Int) -> [CGPoint] {
        var pts: [CGPoint] = []
        pts.reserveCapacity(steps + 1)
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let mt = 1.0 - t
            let x = mt * mt * p0.x + 2 * mt * t * p1.x + t * t * p2.x
            let y = mt * mt * p0.y + 2 * mt * t * p1.y + t * t * p2.y
            pts.append(CGPoint(x: x, y: y))
        }
        return pts
    }

    private static func interpolatePolyline(_ vertices: [CGPoint], step: CGFloat) -> [CGPoint] {
        guard vertices.count >= 2 else { return vertices }
        var out: [CGPoint] = []
        for i in 0..<(vertices.count - 1) {
            let a = vertices[i]
            let b = vertices[i + 1]
            let dist = hypot(b.x - a.x, b.y - a.y)
            let count = max(1, Int(ceil(dist / max(1.0, step))))
            for s in 0..<count {
                let t = CGFloat(s) / CGFloat(count)
                out.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
        }
        if let last = vertices.last { out.append(last) }
        return out
    }

    private static func buildPKStroke(points: [CGPoint], ink: PKInk, pointSize: CGSize) -> PKStroke {
        let now = Date()
        var controlPoints: [PKStrokePoint] = []
        controlPoints.reserveCapacity(points.count)
        for (idx, pt) in points.enumerated() {
            controlPoints.append(
                PKStrokePoint(
                    location: pt,
                    timeOffset: TimeInterval(idx) * 0.004,
                    size: pointSize,
                    opacity: 1.0,
                    force: 1.0,
                    azimuth: 0,
                    altitude: .pi / 2
                )
            )
        }
        let path = PKStrokePath(controlPoints: controlPoints, creationDate: now)
        return PKStroke(ink: ink, path: path)
    }
}
