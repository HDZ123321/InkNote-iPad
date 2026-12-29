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

    private struct StrokeMetrics {
        let size: CGSize
        let opacity: CGFloat
        let force: CGFloat
        let azimuth: CGFloat
        let altitude: CGFloat
    }

    static func recognizeAndSnap(stroke: PKStroke, zoomScale: CGFloat = 1.0) -> SnapResult? {
        let rawPoints = samplePoints(from: stroke)
        guard rawPoints.count >= 6 else { return nil }

        let invScale = 1.0 / max(0.2, min(5.0, zoomScale))
        let bbox = boundingBox(of: rawPoints)
        let diag = hypot(bbox.width, bbox.height)
        guard diag >= 26.0 * invScale else { return nil }

        let pathLen = polylineLength(rawPoints)
        guard pathLen >= 28.0 * invScale else { return nil }

        // Uniform arc-length resampling eliminates speed-induced point clustering at corners & stroke endpoints
        let points = resampleByArcLength(rawPoints, targetCount: 96)
        guard points.count >= 6 else { return nil }

        let metrics = averageMetrics(of: stroke)
        let interpStep = max(1.2, min(6.0, 4.0 * invScale))
        let startPt = points.first!
        let endPt = points.last!
        let endGap = hypot(endPt.x - startPt.x, endPt.y - startPt.y)

        // 1. Check Arrow (open stroke with a straight shaft + sharp barb at the end)
        if endGap > diag * 0.25, let arrowPoints = detectArrow(points: points, invScale: invScale, step: interpStep) {
            return SnapResult(
                stroke: buildPKStroke(points: arrowPoints, ink: stroke.ink, metrics: metrics),
                shapeName: "箭头"
            )
        }

        // 2. Check Straight Line (very low max deviation from segment start->end)
        let lineDev = maxPerpendicularDistance(points: points, a: startPt, b: endPt)
        if endGap > diag * 0.65 && lineDev <= max(10.0 * invScale, diag * 0.085) {
            let snappedEnd = snapLineAngle(from: startPt, to: endPt)
            let dense = interpolatePolyline([startPt, snappedEnd], step: interpStep)
            return SnapResult(
                stroke: buildPKStroke(points: dense, ink: stroke.ink, metrics: metrics),
                shapeName: "直线"
            )
        }

        // 3. Closed shapes (start and end reasonably close, or path loops around centroid)
        let isClosed = endGap <= max(32.0 * invScale, diag * 0.34)
        if isClosed {
            let center = CGPoint(x: bbox.midX, y: bbox.midY)
            // Anchor closed RDP at the point farthest from center so starting mid-edge never creates a phantom vertex!
            let corners = extractClosedCorners(
                points: points,
                center: center,
                epsilon: max(8.0 * invScale, diag * 0.062),
                minDist: max(18.0 * invScale, diag * 0.14)
            )

            // 3a. Check Circle / Ellipse radial fit using PCA rotation normalization (handles tilted ellipses too!)
            let pca = fitRotatedEllipse(points: points, minRadius: 8.0 * invScale)
            let ellipseErr = pca.error

            // 3b. Polygon corner count
            if corners.count == 3 && ellipseErr > 0.11 {
                let tri = interpolatePolyline([corners[0], corners[1], corners[2], corners[0]], step: interpStep)
                return SnapResult(
                    stroke: buildPKStroke(points: tri, ink: stroke.ink, metrics: metrics),
                    shapeName: "三角形"
                )
            }

            if corners.count == 4 && ellipseErr > 0.10 {
                let (rectCorners, shapeLabel) = snapQuadOrRectangle(from: bbox, corners: corners)
                let poly = interpolatePolyline(rectCorners + [rectCorners[0]], step: interpStep)
                return SnapResult(
                    stroke: buildPKStroke(points: poly, ink: stroke.ink, metrics: metrics),
                    shapeName: shapeLabel
                )
            }

            if ellipseErr <= 0.20 && hasSingleLoopWinding(points: points, center: pca.center) {
                let aspect = pca.rx / max(1, pca.ry)
                let isCircle = aspect >= 0.82 && aspect <= 1.22
                let finalRx = isCircle ? (pca.rx + pca.ry) * 0.5 : pca.rx
                let finalRy = isCircle ? (pca.rx + pca.ry) * 0.5 : pca.ry
                // Snap nearly axis-aligned ellipses cleanly to 0 / 90 degrees
                let quarter = CGFloat.pi * 0.5
                let nearestAxis = (pca.angle / quarter).rounded() * quarter
                let finalAngle = isCircle ? 0 : (abs(pca.angle - nearestAxis) <= (12.0 * .pi / 180.0) ? nearestAxis : pca.angle)
                let pts = buildEllipsePoints(center: pca.center, rx: finalRx, ry: finalRy, angle: finalAngle, segments: 96)
                return SnapResult(
                    stroke: buildPKStroke(points: pts, ink: stroke.ink, metrics: metrics),
                    shapeName: isCircle ? "正圆" : "椭圆"
                )
            }

            // Fallback closed polygon (3..5 vertices)
            if corners.count >= 3 && corners.count <= 5 {
                let poly = interpolatePolyline(corners + [corners[0]], step: interpStep)
                let name = corners.count == 3 ? "三角形" : (corners.count == 4 ? "四边形" : "多边形")
                return SnapResult(
                    stroke: buildPKStroke(points: poly, ink: stroke.ink, metrics: metrics),
                    shapeName: name
                )
            }
        }

        // 4. Open 2-segment crisp angle / polyline (e.g., L-shape or V-shape — verify each leg is genuinely straight)
        let openCorners = rdpSimplify(points: points, epsilon: max(9.0 * invScale, diag * 0.075))
        if openCorners.count == 3,
           let apexIdx = nearestPointIndex(in: points, to: openCorners[1]),
           apexIdx >= 6 && apexIdx <= points.count - 7 {
            let leg1 = Array(points[0...apexIdx])
            let leg2 = Array(points[apexIdx...])
            let len1 = hypot(openCorners[1].x - openCorners[0].x, openCorners[1].y - openCorners[0].y)
            let len2 = hypot(openCorners[2].x - openCorners[1].x, openCorners[2].y - openCorners[1].y)
            let dev1 = maxPerpendicularDistance(points: leg1, a: openCorners[0], b: openCorners[1])
            let dev2 = maxPerpendicularDistance(points: leg2, a: openCorners[1], b: openCorners[2])
            if len1 >= 18.0 * invScale && len2 >= 18.0 * invScale
                && dev1 <= max(8.0 * invScale, len1 * 0.09)
                && dev2 <= max(8.0 * invScale, len2 * 0.09) {
                let dense = interpolatePolyline(openCorners, step: interpStep)
                return SnapResult(
                    stroke: buildPKStroke(points: dense, ink: stroke.ink, metrics: metrics),
                    shapeName: "折线"
                )
            }
        }

        // 5. Smooth single-arch quadratic Bézier arc ONLY if free of S-curve inflections and tightly matched bidirectionally
        guard !hasCurvatureInflection(points: points) else {
            return nil
        }
        let midPt = points[points.count / 2]
        let control = CGPoint(
            x: 2 * midPt.x - 0.5 * (startPt.x + endPt.x),
            y: 2 * midPt.y - 0.5 * (startPt.y + endPt.y)
        )
        let arcPts = buildQuadraticBezier(p0: startPt, p1: control, p2: endPt, steps: 64)
        let maxArcErr = max(
            maxCurveDeviation(source: points, curve: arcPts),
            maxCurveDeviation(source: arcPts, curve: points)
        )
        guard maxArcErr <= max(10.0 * invScale, diag * 0.08) else {
            return nil
        }
        return SnapResult(
            stroke: buildPKStroke(points: arcPts, ink: stroke.ink, metrics: metrics),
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

    private static func averageMetrics(of stroke: PKStroke) -> StrokeMetrics {
        let path = stroke.path
        guard path.count > 0 else {
            return StrokeMetrics(size: CGSize(width: 4, height: 4), opacity: 1.0, force: 1.0, azimuth: 0, altitude: .pi / 2)
        }
        var sumW: CGFloat = 0
        var sumH: CGFloat = 0
        var sumOpacity: CGFloat = 0
        var sumForce: CGFloat = 0
        var sumAzimuthCos: CGFloat = 0
        var sumAzimuthSin: CGFloat = 0
        var sumAltitude: CGFloat = 0
        let step = max(1, path.count / 24)
        var n: CGFloat = 0
        var i = 0
        while i < path.count {
            let pt = path[i]
            sumW += pt.size.width
            sumH += pt.size.height
            sumOpacity += pt.opacity
            sumForce += pt.force
            sumAzimuthCos += cos(pt.azimuth)
            sumAzimuthSin += sin(pt.azimuth)
            sumAltitude += pt.altitude
            n += 1
            i += step
        }
        let denom = max(1, n)
        return StrokeMetrics(
            size: CGSize(width: max(1.5, sumW / denom), height: max(1.5, sumH / denom)),
            opacity: max(0.08, min(1.0, sumOpacity / denom)),
            force: max(0.1, min(4.0, sumForce / denom)),
            azimuth: atan2(sumAzimuthSin / denom, sumAzimuthCos / denom),
            altitude: max(0.15, min(.pi / 2, sumAltitude / denom))
        )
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
    private static func detectArrow(points: [CGPoint], invScale: CGFloat, step: CGFloat) -> [CGPoint]? {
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
        guard maxDist >= 48.0 * invScale && tailLen >= 14.0 * invScale && tailLen <= maxDist * 0.52 else { return nil }

        // Shaft must be reasonably straight
        let shaft = Array(points[0...tipIdx])
        let shaftDev = maxPerpendicularDistance(points: shaft, a: start, b: tip)
        guard shaftDev <= max(12.0 * invScale, maxDist * 0.09) else { return nil }

        // Verify the return barb forms an acute arrowhead angle (12°..62°) against the reversed shaft
        // so digits like "7" or checkmarks don't falsely snap into arrows.
        let tail = Array(points[tipIdx...])
        var barbTarget = tail.last ?? tip
        var barbBestDist: CGFloat = 0
        for pt in tail.dropFirst() {
            let d = hypot(pt.x - tip.x, pt.y - tip.y)
            if d > barbBestDist {
                barbBestDist = d
                barbTarget = pt
            }
        }
        guard barbBestDist >= 10.0 * invScale else { return nil }
        let revShaftX = (start.x - tip.x) / maxDist
        let revShaftY = (start.y - tip.y) / maxDist
        let barbDirX = (barbTarget.x - tip.x) / barbBestDist
        let barbDirY = (barbTarget.y - tip.y) / barbBestDist
        let cosBarb = max(-1.0, min(1.0, revShaftX * barbDirX + revShaftY * barbDirY))
        let barbAngleDeg = acos(cosBarb) * 180.0 / .pi
        guard barbAngleDeg >= 12.0 && barbAngleDeg <= 62.0 else { return nil }

        let snappedTip = snapLineAngle(from: start, to: tip)
        let angle = atan2(snappedTip.y - start.y, snappedTip.x - start.x)
        let headLen = max(16.0 * invScale, min(34.0 * invScale, maxDist * 0.16))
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
        return interpolatePolyline([start, snappedTip, leftWing, snappedTip, rightWing], step: max(1.0, step * 0.9))
    }

    private static func fitRotatedEllipse(
        points: [CGPoint],
        minRadius: CGFloat
    ) -> (center: CGPoint, rx: CGFloat, ry: CGFloat, angle: CGFloat, error: CGFloat) {
        let count = CGFloat(max(1, points.count))
        var meanX: CGFloat = 0
        var meanY: CGFloat = 0
        for p in points {
            meanX += p.x
            meanY += p.y
        }
        meanX /= count
        meanY /= count

        var covXX: CGFloat = 0
        var covYY: CGFloat = 0
        var covXY: CGFloat = 0
        for p in points {
            let dx = p.x - meanX
            let dy = p.y - meanY
            covXX += dx * dx
            covYY += dy * dy
            covXY += dx * dy
        }
        covXX /= count
        covYY /= count
        covXY /= count

        let theta = 0.5 * atan2(2.0 * covXY, covXX - covYY)
        let cosT = cos(-theta)
        let sinT = sin(-theta)

        var minU = CGFloat.greatestFiniteMagnitude
        var maxU = -CGFloat.greatestFiniteMagnitude
        var minV = CGFloat.greatestFiniteMagnitude
        var maxV = -CGFloat.greatestFiniteMagnitude
        for p in points {
            let dx = p.x - meanX
            let dy = p.y - meanY
            let u = dx * cosT - dy * sinT
            let v = dx * sinT + dy * cosT
            if u < minU { minU = u }
            if u > maxU { maxU = u }
            if v < minV { minV = v }
            if v > maxV { maxV = v }
        }

        let centerU = (minU + maxU) * 0.5
        let centerV = (minV + maxV) * 0.5
        let rx = max(minRadius, (maxU - minU) * 0.5)
        let ry = max(minRadius, (maxV - minV) * 0.5)

        // Transform local center back into world coordinates
        let cosFwd = cos(theta)
        let sinFwd = sin(theta)
        let worldCenter = CGPoint(
            x: meanX + centerU * cosFwd - centerV * sinFwd,
            y: meanY + centerU * sinFwd + centerV * cosFwd
        )

        var totalErr: CGFloat = 0
        for p in points {
            let dx = p.x - worldCenter.x
            let dy = p.y - worldCenter.y
            let u = dx * cosT - dy * sinT
            let v = dx * sinT + dy * cosT
            let r = hypot(u / rx, v / ry)
            totalErr += abs(r - 1.0)
        }
        return (worldCenter, rx, ry, theta, totalErr / count)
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

    private static func resampleByArcLength(_ pts: [CGPoint], targetCount: Int) -> [CGPoint] {
        guard pts.count >= 2, targetCount >= 2 else { return pts }
        let total = polylineLength(pts)
        guard total > 0.001 else { return pts }
        let step = total / CGFloat(targetCount - 1)
        var out: [CGPoint] = [pts[0]]
        out.reserveCapacity(targetCount)
        var accum: CGFloat = 0
        var prev = pts[0]
        var idx = 1
        while idx < pts.count && out.count < targetCount - 1 {
            let curr = pts[idx]
            let segLen = hypot(curr.x - prev.x, curr.y - prev.y)
            if segLen < 0.0001 {
                idx += 1
                continue
            }
            if accum + segLen >= step {
                let remain = step - accum
                let t = remain / segLen
                let interp = CGPoint(x: prev.x + (curr.x - prev.x) * t, y: prev.y + (curr.y - prev.y) * t)
                out.append(interp)
                prev = interp
                accum = 0
            } else {
                accum += segLen
                prev = curr
                idx += 1
            }
        }
        if let last = pts.last {
            out.append(last)
        }
        return out
    }

    private static func extractClosedCorners(
        points: [CGPoint],
        center: CGPoint,
        epsilon: CGFloat,
        minDist: CGFloat
    ) -> [CGPoint] {
        guard points.count >= 4 else { return points }
        // Rotate ring to start at the point farthest from the bounding-box center (a guaranteed vertex on triangles/rectangles)
        var farIdx = 0
        var maxDistSq: CGFloat = -1
        for i in 0..<points.count {
            let dx = points[i].x - center.x
            let dy = points[i].y - center.y
            let dSq = dx * dx + dy * dy
            if dSq > maxDistSq {
                maxDistSq = dSq
                farIdx = i
            }
        }
        var rotated: [CGPoint] = []
        rotated.reserveCapacity(points.count + 1)
        rotated.append(contentsOf: points[farIdx...])
        if farIdx > 0 {
            rotated.append(contentsOf: points[..<farIdx])
        }
        rotated.append(points[farIdx])

        let simplified = rdpSimplify(points: rotated, epsilon: epsilon)
        var corners = dedupeClosedCorners(simplified, minDist: minDist)

        // Prune nearly collinear pseudo-corners (interior turn angle < 22 degrees)
        var pruned = true
        while pruned && corners.count > 3 {
            pruned = false
            for i in 0..<corners.count {
                let prev = corners[(i - 1 + corners.count) % corners.count]
                let curr = corners[i]
                let next = corners[(i + 1) % corners.count]
                let v1x = curr.x - prev.x, v1y = curr.y - prev.y
                let v2x = next.x - curr.x, v2y = next.y - curr.y
                let len1 = hypot(v1x, v1y)
                let len2 = hypot(v2x, v2y)
                guard len1 > 0.001, len2 > 0.001 else { continue }
                let cosTurn = max(-1.0, min(1.0, (v1x * v2x + v1y * v2y) / (len1 * len2)))
                if cosTurn > cos(22.0 * .pi / 180.0) {
                    corners.remove(at: i)
                    pruned = true
                    break
                }
            }
        }
        return corners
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

    private static func snapQuadOrRectangle(from bbox: CGRect, corners: [CGPoint]) -> ([CGPoint], String) {
        guard corners.count == 4 else { return (corners, "四边形") }

        // Measure edge angles against horizontal/vertical axes; only axis-align when edges are roughly orthogonal to axes
        var axisAlignedEdges = 0
        for i in 0..<4 {
            let a = corners[i]
            let b = corners[(i + 1) % 4]
            let angle = atan2(b.y - a.y, b.x - a.x)
            let quarter = CGFloat.pi * 0.5
            let nearest = (angle / quarter).rounded() * quarter
            if abs(angle - nearest) <= (14.0 * .pi / 180.0) {
                axisAlignedEdges += 1
            }
        }

        if axisAlignedEdges >= 3 {
            // Derive clean axis-aligned rectangle from the 4 detected corners (less vulnerable to hand tremor tails than raw bbox)
            let xs = corners.map(\.x).sorted()
            let ys = corners.map(\.y).sorted()
            let leftX = (xs[0] + xs[1]) * 0.5
            let rightX = (xs[2] + xs[3]) * 0.5
            let topY = (ys[0] + ys[1]) * 0.5
            let bottomY = (ys[2] + ys[3]) * 0.5
            let baseW = max(12, rightX - leftX)
            let baseH = max(12, bottomY - topY)
            let midX = (leftX + rightX) * 0.5
            let midY = (topY + bottomY) * 0.5
            let isSquare = abs(baseW - baseH) / max(1, max(baseW, baseH)) < 0.14
            let w = isSquare ? (baseW + baseH) * 0.5 : baseW
            let h = isSquare ? w : baseH
            let rect = CGRect(x: midX - w * 0.5, y: midY - h * 0.5, width: w, height: h)
            let snapped = [
                CGPoint(x: rect.minX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.maxY),
                CGPoint(x: rect.minX, y: rect.maxY)
            ]
            return (snapped, isSquare ? "正方形" : "矩形")
        }

        // Check whether a rotated quad has 4 nearly right angles (72°..108°) and orthogonalize it into a crisp rotated rectangle
        var rightAngleCount = 0
        for i in 0..<4 {
            let prev = corners[(i + 3) % 4]
            let curr = corners[i]
            let next = corners[(i + 1) % 4]
            let v1x = prev.x - curr.x, v1y = prev.y - curr.y
            let v2x = next.x - curr.x, v2y = next.y - curr.y
            let l1 = hypot(v1x, v1y), l2 = hypot(v2x, v2y)
            if l1 > 1, l2 > 1 {
                let cosA = max(-1.0, min(1.0, (v1x * v2x + v1y * v2y) / (l1 * l2)))
                let deg = acos(cosA) * 180.0 / .pi
                if abs(deg - 90.0) <= 18.0 { rightAngleCount += 1 }
            }
        }

        let e0 = hypot(corners[1].x - corners[0].x, corners[1].y - corners[0].y)
        let e1 = hypot(corners[2].x - corners[1].x, corners[2].y - corners[1].y)
        let e2 = hypot(corners[3].x - corners[2].x, corners[3].y - corners[2].y)
        let e3 = hypot(corners[0].x - corners[3].x, corners[0].y - corners[3].y)

        if rightAngleCount >= 3 {
            let center = CGPoint(
                x: corners.map(\.x).reduce(0, +) * 0.25,
                y: corners.map(\.y).reduce(0, +) * 0.25
            )
            let axisAngle = atan2(corners[1].y - corners[0].y, corners[1].x - corners[0].x)
            let avgW = (e0 + e2) * 0.5
            let avgH = (e1 + e3) * 0.5
            let isSquare = abs(avgW - avgH) / max(1, max(avgW, avgH)) < 0.14
            let halfW = (isSquare ? (avgW + avgH) * 0.5 : avgW) * 0.5
            let halfH = (isSquare ? (avgW + avgH) * 0.5 : avgH) * 0.5
            let ux = cos(axisAngle), uy = sin(axisAngle)
            let vx = -uy, vy = ux
            let snapped = [
                CGPoint(x: center.x - ux * halfW - vx * halfH, y: center.y - uy * halfW - vy * halfH),
                CGPoint(x: center.x + ux * halfW - vx * halfH, y: center.y + uy * halfW - vy * halfH),
                CGPoint(x: center.x + ux * halfW + vx * halfH, y: center.y + uy * halfW + vy * halfH),
                CGPoint(x: center.x - ux * halfW + vx * halfH, y: center.y - uy * halfW + vy * halfH)
            ]
            return (snapped, isSquare ? "正方形" : "矩形")
        }

        let avgEdge = (e0 + e1 + e2 + e3) * 0.25
        let isDiamond = avgEdge > 1 && [e0, e1, e2, e3].allSatisfy { abs($0 - avgEdge) / avgEdge < 0.20 }
        return (corners, isDiamond ? "菱形" : "四边形")
    }

    private static func nearestPointIndex(in points: [CGPoint], to target: CGPoint) -> Int? {
        guard !points.isEmpty else { return nil }
        var bestIdx = 0
        var bestSq = CGFloat.greatestFiniteMagnitude
        for (i, p) in points.enumerated() {
            let dSq = (p.x - target.x) * (p.x - target.x) + (p.y - target.y) * (p.y - target.y)
            if dSq < bestSq {
                bestSq = dSq
                bestIdx = i
            }
        }
        return bestIdx
    }

    /// Rejects figure-8 loops or folded hairpins from being misclassified as ellipses.
    private static func hasSingleLoopWinding(points: [CGPoint], center: CGPoint) -> Bool {
        guard points.count >= 8 else { return false }
        var totalAngle: CGFloat = 0
        var prevAngle = atan2(points[0].y - center.y, points[0].x - center.x)
        for p in points.dropFirst() {
            let a = atan2(p.y - center.y, p.x - center.x)
            var delta = a - prevAngle
            while delta > .pi { delta -= 2.0 * .pi }
            while delta < -.pi { delta += 2.0 * .pi }
            totalAngle += delta
            prevAngle = a
        }
        let winding = abs(totalAngle)
        return winding >= 1.50 * .pi && winding <= 2.65 * .pi
    }

    /// Rejects S-curves and integral signs (`∫`) so they are never flattened into single-arch parabolas.
    private static func hasCurvatureInflection(points: [CGPoint]) -> Bool {
        guard points.count >= 24 else { return false }
        let strideStep = max(4, points.count / 8)
        var posTurns: CGFloat = 0
        var negTurns: CGFloat = 0
        var i = strideStep
        while i + strideStep < points.count {
            let p0 = points[i - strideStep]
            let p1 = points[i]
            let p2 = points[i + strideStep]
            let v1x = p1.x - p0.x, v1y = p1.y - p0.y
            let v2x = p2.x - p1.x, v2y = p2.y - p1.y
            let l1 = hypot(v1x, v1y), l2 = hypot(v2x, v2y)
            if l1 > 0.5 && l2 > 0.5 {
                let cross = v1x * v2y - v1y * v2x
                let dot = max(-1.0, min(1.0, (v1x * v2x + v1y * v2y) / (l1 * l2)))
                let angle = atan2(cross / (l1 * l2), dot)
                if angle > 0.08 { posTurns += angle }
                else if angle < -0.08 { negTurns += -angle }
            }
            i += strideStep / 2
        }
        return posTurns >= 0.42 && negTurns >= 0.42
    }

    private static func maxCurveDeviation(source: [CGPoint], curve: [CGPoint]) -> CGFloat {
        guard !source.isEmpty, !curve.isEmpty else { return .greatestFiniteMagnitude }
        var maxDistSq: CGFloat = 0
        for sp in source {
            var bestSq = CGFloat.greatestFiniteMagnitude
            for cp in curve {
                let dx = sp.x - cp.x
                let dy = sp.y - cp.y
                let dSq = dx * dx + dy * dy
                if dSq < bestSq { bestSq = dSq }
            }
            if bestSq > maxDistSq { maxDistSq = bestSq }
        }
        return sqrt(maxDistSq)
    }

    private static func buildEllipsePoints(
        center: CGPoint,
        rx: CGFloat,
        ry: CGFloat,
        angle: CGFloat = 0,
        segments: Int
    ) -> [CGPoint] {
        var pts: [CGPoint] = []
        pts.reserveCapacity(segments + 1)
        let cosA = cos(angle)
        let sinA = sin(angle)
        for i in 0...segments {
            let theta = (CGFloat(i) / CGFloat(segments)) * 2.0 * .pi
            let lx = cos(theta) * rx
            let ly = sin(theta) * ry
            pts.append(CGPoint(
                x: center.x + lx * cosA - ly * sinA,
                y: center.y + lx * sinA + ly * cosA
            ))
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

    private static func buildPKStroke(points: [CGPoint], ink: PKInk, metrics: StrokeMetrics) -> PKStroke {
        let now = Date()
        var controlPoints: [PKStrokePoint] = []
        controlPoints.reserveCapacity(points.count)
        for (idx, pt) in points.enumerated() {
            controlPoints.append(
                PKStrokePoint(
                    location: pt,
                    timeOffset: TimeInterval(idx) * 0.004,
                    size: metrics.size,
                    opacity: metrics.opacity,
                    force: metrics.force,
                    azimuth: metrics.azimuth,
                    altitude: metrics.altitude
                )
            )
        }
        let path = PKStrokePath(controlPoints: controlPoints, creationDate: now)
        return PKStroke(ink: ink, path: path)
    }
}
