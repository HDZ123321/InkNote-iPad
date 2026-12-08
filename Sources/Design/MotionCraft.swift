import SwiftUI

// MARK: - InkNote Design Engineering Motion & Physics System
// Distilled from Emil Kowalski's Design Engineering & Apple Designing Fluid Interfaces principles:
// 1. Tactile pointer-down feedback (scale 0.96, 140ms ease-out) on every interactive control
// 2. Critically damped springs (bounce: 0) for UI state changes; reserve bounce (~0.16) strictly for physical drag momentum
// 3. Origin-aware blur-masked materialization (scale 0.94 + opacity + subtle 3pt blur) — never scale(0)
// 4. Two-phase gestures: pure 1:1 tracking while finger is down (0ms spring lag), momentum projection on release
// 5. Rubber-band soft boundaries & full Reduce Motion accessibility support

enum InkMotion {
    /// Instant tactile button press compression (140ms ease-out — right inside the 100–160ms sweet spot).
    static let tactilePress = Animation.easeOut(duration: 0.14)

    /// Critically damped UI popover / menu / inspector reveal (<300ms, zero fake bounce).
    static let popover = Animation.spring(duration: 0.24, bounce: 0.0)

    /// Critically damped segmented pill & selection indicator glide.
    static let segment = Animation.spring(duration: 0.24, bounce: 0.0)

    /// Critically damped drawer / floating sheet expand & dismiss.
    static let drawer = Animation.spring(duration: 0.30, bounce: 0.0)

    /// Sonner-inspired interruptible toast entrance & exit.
    static let toast = Animation.spring(duration: 0.34, bounce: 0.0)

    /// Physical momentum spring — reserved strictly for flick & drag-release snapping.
    static let momentumSnap = Animation.spring(duration: 0.38, bounce: 0.16)

    /// Gently swaps spring/positional motion for a 180ms crossfade when Reduce Motion is enabled.
    static func adaptive(_ animation: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.18) : animation
    }
}

// MARK: - Physical Drag & Boundary Math

enum InkPhysics {
    /// Apple / Emil rubber-band resistance past a soft boundary (never a dead wall).
    static func rubberBand(overshoot: CGFloat, dimension: CGFloat = 240, constant: CGFloat = 0.55) -> CGFloat {
        guard overshoot != 0, dimension > 0 else { return 0 }
        let sign: CGFloat = overshoot < 0 ? -1 : 1
        let absOver = abs(overshoot)
        return sign * (absOver * dimension * constant) / (dimension + constant * absOver)
    }

    /// Clamps a value to [minVal, maxVal] while allowing soft rubber-band over-drag beyond bounds.
    static func rubberBandClamp(_ value: CGFloat, min minVal: CGFloat, max maxVal: CGFloat, dimension: CGFloat = 200) -> CGFloat {
        if value < minVal {
            return minVal + rubberBand(overshoot: value - minVal, dimension: dimension)
        }
        if value > maxVal {
            return maxVal + rubberBand(overshoot: value - maxVal, dimension: dimension)
        }
        return value
    }

    /// Blends release point with SwiftUI's momentum-projected endpoint so quick flicks snap cleanly to target edges.
    static func blendedDropPoint(current: CGPoint, predicted: CGPoint, weight: CGFloat = 0.42) -> CGPoint {
        let clampedDeltaX = max(-360, min(360, (predicted.x - current.x) * weight))
        let clampedDeltaY = max(-360, min(360, (predicted.y - current.y) * weight))
        return CGPoint(x: current.x + clampedDeltaX, y: current.y + clampedDeltaY)
    }
}

// MARK: - Tactile Press Button Style (Instant Pointer-Down Scale Feedback)

struct TactilePressButtonStyle: ButtonStyle {
    let pressedScale: CGFloat
    let pressedOpacity: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(scale: CGFloat = 0.96, opacity: Double = 0.88) {
        self.pressedScale = scale
        self.pressedOpacity = opacity
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? pressedScale : 1.0)
            .opacity(configuration.isPressed ? pressedOpacity : 1.0)
            .animation(InkMotion.tactilePress, value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == TactilePressButtonStyle {
    static var tactile: TactilePressButtonStyle { TactilePressButtonStyle() }

    static func tactile(_ scale: CGFloat) -> TactilePressButtonStyle {
        TactilePressButtonStyle(scale: scale)
    }
}

// MARK: - Origin-Aware Blur-Scale Materialization Transition

private struct InkMaterializeModifier: ViewModifier {
    let scale: CGFloat
    let anchor: UnitPoint
    let blurRadius: CGFloat
    let opacity: Double

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale, anchor: anchor)
            .blur(radius: blurRadius)
            .opacity(opacity)
    }
}

extension AnyTransition {
    /// Materializes Liquid Glass surfaces from their trigger anchor (`scale 0.94 + subtle 3pt blur + opacity`),
    /// gracefully falling back to pure opacity crossfade under Reduce Motion.
    static func inkMaterialize(anchor: UnitPoint = .center, reduceMotion: Bool = false) -> AnyTransition {
        if reduceMotion {
            return .opacity
        }
        return .modifier(
            active: InkMaterializeModifier(scale: 0.94, anchor: anchor, blurRadius: 3.0, opacity: 0.0),
            identity: InkMaterializeModifier(scale: 1.0, anchor: anchor, blurRadius: 0.0, opacity: 1.0)
        )
    }
}
