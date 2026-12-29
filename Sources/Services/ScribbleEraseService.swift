import Foundation
import PencilKit
import UIKit

/// Detects intentional back-and-forth scribble-to-erase (涂抹擦除) gestures drawn over existing ink.
/// Carefully tuned to avoid false positives during fast Chinese/English handwriting:
/// requires >= 3 sharp direction reversals (> 115°), high path-to-diagonal density, AND overlap with >= 1 existing stroke.
enum ScribbleEraseService {

    struct Result {
        let remainingStrokes: [PKStroke]
        let erasedStrokes: [PKStroke]
    }

    static func evaluate(
        newDrawing: PKDrawing,
        mode: ScribbleEraseMode,
        zoomScale: CGFloat = 1.0
    ) -> Result? {
        guard mode != .off else { return nil }
        let allStrokes = newDrawing.strokes
        guard allStrokes.count >= 2, let scribble = allStrokes.last else { return nil }
        // Never treat highlighter/marker strokes as scribble-to-erase
        guard scribble.ink.inkType != .marker else { return nil }

        let pts = samplePoints(from: scribble)
        guard pts.count >= 14 else { return nil }

        let invScale = 1.0 / max(0.2, min(5.0, zoomScale))

        // Require meaningful scribble size & back-and-forth zig-zag motion normalized to screen space
        let bbox = scribble.renderBounds
        let diag = hypot(bbox.width, bbox.height)
        guard diag >= 24.0 * invScale && diag <= 660.0 * invScale else { return nil }

        let pathLen = polylineLength(pts)
        let densityRatio = pathLen / max(1, diag)
        let minReversals = 4
        let minDensity: CGFloat = (mode == .auto) ? 2.90 : 3.15

        guard densityRatio >= minDensity else { return nil }

        let reversals = countSharpReversals(points: pts, minStep: max(2.0, 7.0 * invScale))
        guard reversals >= minReversals else { return nil }

        // Find earlier strokes that actually intersect this scribble's points/segments (width-aware & safely clamped)
        let scribbleWidth = scribble.path.first?.size.width ?? 4.0
        let pad = min(28.0, max(5.0, 12.0 * invScale + scribbleWidth * 0.5))
        let overlapThreshold = min(26.0, max(6.0, 14.0 * invScale + scribbleWidth * 0.5))
        let expandedBox = bbox.insetBy(dx: -pad, dy: -pad)
        var remaining: [PKStroke] = []
        var erased: [PKStroke] = []

        for idx in 0..<(allStrokes.count - 1) {
            let candidate = allStrokes[idx]
            if candidate.renderBounds.intersects(expandedBox) && strokesOverlap(scribblePoints: pts, scribbleDiag: diag, target: candidate, threshold: overlapThreshold) {
                erased.append(candidate)
            } else {
                remaining.append(candidate)
            }
        }

        // Only trigger scribble erase if it actually crossed existing ink!
        guard !erased.isEmpty else { return nil }
        erased.append(scribble)
        return Result(remainingStrokes: remaining, erasedStrokes: erased)
    }

    private static func samplePoints(from stroke: PKStroke) -> [CGPoint] {
        let path = stroke.path
        let count = path.count
        guard count > 0 else { return [] }
        let step = max(1, count / 96)
        var pts: [CGPoint] = []
        var i = 0
        while i < count {
            pts.append(path[i].location.applying(stroke.transform))
            i += step
        }
        if let last = path.last {
            pts.append(last.location.applying(stroke.transform))
        }
        return pts
    }

    private static func polylineLength(_ pts: [CGPoint]) -> CGFloat {
        guard pts.count > 1 else { return 0 }
        var total: CGFloat = 0
        for i in 1..<pts.count {
            total += hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y)
        }
        return total
    }

    private static func countSharpReversals(points: [CGPoint], minStep: CGFloat) -> Int {
        // Resample into clean direction vectors spaced by at least `minStep`
        var anchors: [CGPoint] = [points[0]]
        for p in points.dropFirst() {
            if let last = anchors.last, hypot(p.x - last.x, p.y - last.y) >= minStep {
                anchors.append(p)
            }
        }
        guard anchors.count >= 4 else { return 0 }

        var reversals = 0
        var refDir: CGVector? = nil
        var prevDir: CGVector? = nil
        var signedCumulativeTurn: CGFloat = 0
        var lastTurnSign: Int = 0
        var unidirectionalLoops: Int = 0

        for i in 1..<anchors.count {
            let dx = anchors[i].x - anchors[i - 1].x
            let dy = anchors[i].y - anchors[i - 1].y
            let len = hypot(dx, dy)
            guard len > 0.1 else { continue }
            let dir = CGVector(dx: dx / len, dy: dy / len)
            if let ref = refDir, let stepPrev = prevDir {
                let refDot = max(-1.0, min(1.0, ref.dx * dir.dx + ref.dy * dir.dy))
                let stepDot = max(-1.0, min(1.0, stepPrev.dx * dir.dx + stepPrev.dy * dir.dy))
                let stepCross = stepPrev.dx * dir.dy - stepPrev.dy * dir.dx
                let signedStepAngle = atan2(stepCross, stepDot)

                if refDot < -0.45 {
                    // Instant sharp back-and-forth reversal (> 117°)
                    let turnSign = signedCumulativeTurn == 0
                        ? (signedStepAngle >= 0 ? 1 : -1)
                        : (signedCumulativeTurn >= 0 ? 1 : -1)
                    // Only suppress smooth circular continuation; sharp angle changes always count as zig-zag reversals
                    let isSharpKink = stepDot < 0.2
                    if isSharpKink || lastTurnSign == 0 || turnSign != lastTurnSign {
                        reversals += 1
                    } else {
                        unidirectionalLoops += 1
                    }
                    lastTurnSign = turnSign
                    refDir = dir
                    signedCumulativeTurn = 0
                } else {
                    // Track signed turning angle so circling a note (same-sign curvature) never mimics zig-zag scribbling
                    if signedCumulativeTurn != 0 && ((signedCumulativeTurn > 0) != (signedStepAngle > 0)) && abs(signedStepAngle) > 0.22 {
                        signedCumulativeTurn = signedStepAngle
                    } else {
                        signedCumulativeTurn += signedStepAngle
                    }
                    if abs(signedCumulativeTurn) >= 2.25 {
                        let turnSign = signedCumulativeTurn >= 0 ? 1 : -1
                        if lastTurnSign == 0 || turnSign != lastTurnSign {
                            // Genuine S-curve / rounded zig-zag switching direction
                            reversals += 1
                        } else {
                            // Continuous same-direction orbit (circling/highlighting key notes)
                            unidirectionalLoops += 1
                        }
                        lastTurnSign = turnSign
                        refDir = dir
                        signedCumulativeTurn = 0
                    }
                }
            } else {
                refDir = dir
            }
            prevDir = dir
        }
        // Reject pure circling strokes (e.g. looping around an answer) even if minor jitter added 1 stray reversal
        if unidirectionalLoops >= 2 && reversals < unidirectionalLoops + 2 {
            return 0
        }
        return reversals
    }

    private static func strokesOverlap(scribblePoints: [CGPoint], scribbleDiag: CGFloat, target: PKStroke, threshold: CGFloat) -> Bool {
        let targetPts = samplePoints(from: target)
        guard !targetPts.isEmpty else { return false }
        let targetBounds = target.renderBounds
        let targetDiag = hypot(targetBounds.width, targetBounds.height)
        // Protect large structural frames / axes from accidental 1-pixel edge grazing
        let requiredHitPoints = (targetDiag > max(120.0, scribbleDiag * 3.0)) ? 4 : 1
        var matchedPoints = 0
        let threshSq = threshold * threshold
        if targetPts.count == 1 {
            let tp = targetPts[0]
            for sp in scribblePoints {
                let dx = sp.x - tp.x
                let dy = sp.y - tp.y
                if dx * dx + dy * dy <= threshSq { return true }
            }
            return false
        }
        // Point-to-segment distance check ensures even sparse/snapped long straight strokes are reliably erased when genuinely scribbled over
        for sp in scribblePoints {
            for i in 0..<(targetPts.count - 1) {
                if pointToSegmentDistanceSquared(p: sp, a: targetPts[i], b: targetPts[i + 1]) <= threshSq {
                    matchedPoints += 1
                    if matchedPoints >= requiredHitPoints {
                        return true
                    }
                    break
                }
            }
        }
        return false
    }

    private static func pointToSegmentDistanceSquared(p: CGPoint, a: CGPoint, b: CGPoint) -> CGFloat {
        let abx = b.x - a.x
        let aby = b.y - a.y
        let abLenSq = abx * abx + aby * aby
        if abLenSq <= 0.0001 {
            let dx = p.x - a.x
            let dy = p.y - a.y
            return dx * dx + dy * dy
        }
        let t = max(0, min(1, ((p.x - a.x) * abx + (p.y - a.y) * aby) / abLenSq))
        let projX = a.x + t * abx
        let projY = a.y + t * aby
        let dx = p.x - projX
        let dy = p.y - projY
        return dx * dx + dy * dy
    }
}
