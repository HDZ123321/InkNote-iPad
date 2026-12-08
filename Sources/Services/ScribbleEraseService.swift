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
        mode: ScribbleEraseMode
    ) -> Result? {
        guard mode != .off else { return nil }
        let allStrokes = newDrawing.strokes
        guard allStrokes.count >= 2, let scribble = allStrokes.last else { return nil }

        let pts = samplePoints(from: scribble)
        guard pts.count >= 14 else { return nil }

        // Require meaningful scribble size & back-and-forth zig-zag motion
        let bbox = scribble.renderBounds
        let diag = hypot(bbox.width, bbox.height)
        guard diag >= 28 && diag <= 620 else { return nil }

        let pathLen = polylineLength(pts)
        let densityRatio = pathLen / max(1, diag)
        let minReversals = (mode == .immediate) ? 3 : 4
        let minDensity: CGFloat = (mode == .immediate) ? 2.45 : 2.95

        guard densityRatio >= minDensity else { return nil }

        let reversals = countSharpReversals(points: pts, minStep: 7.0)
        guard reversals >= minReversals else { return nil }

        // Find earlier strokes that actually intersect this scribble's points
        let expandedBox = bbox.insetBy(dx: -12, dy: -12)
        var remaining: [PKStroke] = []
        var erased: [PKStroke] = []

        for idx in 0..<(allStrokes.count - 1) {
            let candidate = allStrokes[idx]
            if candidate.renderBounds.intersects(expandedBox) && strokesOverlap(scribblePoints: pts, target: candidate, threshold: 16.0) {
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
        var prevDir: CGVector? = nil
        for i in 1..<anchors.count {
            let dx = anchors[i].x - anchors[i - 1].x
            let dy = anchors[i].y - anchors[i - 1].y
            let len = hypot(dx, dy)
            guard len > 0.1 else { continue }
            let dir = CGVector(dx: dx / len, dy: dy / len)
            if let prev = prevDir {
                let dot = prev.dx * dir.dx + prev.dy * dir.dy
                // cos(115°) ≈ -0.422
                if dot < -0.42 {
                    reversals += 1
                }
            }
            prevDir = dir
        }
        return reversals
    }

    private static func strokesOverlap(scribblePoints: [CGPoint], target: PKStroke, threshold: CGFloat) -> Bool {
        let targetPts = samplePoints(from: target)
        let threshSq = threshold * threshold
        for sp in scribblePoints {
            for tp in targetPts {
                let dx = sp.x - tp.x
                let dy = sp.y - tp.y
                if dx * dx + dy * dy <= threshSq {
                    return true
                }
            }
        }
        return false
    }
}
