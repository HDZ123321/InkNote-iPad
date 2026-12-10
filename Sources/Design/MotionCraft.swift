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

    // MARK: - Bilal Liquid Glass Physics Springs (ported from bilalgursen/liquid-glass)

    /// Rest <-> Pressed optical lens morph (`PRESS: omega 16, zeta 0.6`).
    static let glassPress = Animation.interpolatingSpring(stiffness: 256, damping: 19.2)

    /// Travelling segmented lens glide (`SPRINGS.slide: omega 14, zeta 0.75`).
    static let glassSlide = Animation.interpolatingSpring(stiffness: 196, damping: 21.0)

    /// Gel release rebound (`PULL.release: 0.50s, releaseBounce: 0.42`).
    static let glassGelRelease = Animation.spring(duration: 0.46, bounce: 0.36)

    /// Internal press-origin light rise (`LIGHT.rise: 0.24s, riseBounce: 0.20`).
    static let glassLightRise = Animation.spring(duration: 0.24, bounce: 0.20)

    /// Internal press-origin light fade (`LIGHT.fade: 0.42s`, zero bounce).
    static let glassLightFade = Animation.easeOut(duration: 0.42)

    /// Brief optical landing flash when a travelling lens or slide-to-confirm settles (`GLOW_BRIEF`).
    static let glassBriefFlash = Animation.easeOut(duration: 0.26)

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

    /// Bilal `PULL` volume-preserving gel stretch along a drag vector.
    /// Stretches along the pull axis (`stretch = 0.5 * |pull| / size`, capped at `maxStretch`)
    /// and thins orthogonally by `1 / sqrt(1 + stretch)` so the liquid glass droplet conserves area.
    static func gelStretch(
        translation: CGSize,
        controlSize: CGSize,
        isSmall: Bool = true
    ) -> (offset: CGSize, scaleX: CGFloat, scaleY: CGFloat) {
        let longest = max(controlSize.width, controlSize.height, 36)
        let reach = isSmall
            ? (4.0 + 0.15 * longest)
            : min(10.0, 3.0 + 0.04 * longest)
        let ox = rubberBand(overshoot: translation.width, dimension: reach, constant: 0.55)
        let oy = rubberBand(overshoot: translation.height, dimension: reach, constant: 0.55)

        let maxStretch: CGFloat = isSmall ? 0.16 : 0.10
        let sxRaw = min(maxStretch, 0.5 * abs(ox) / max(controlSize.width, 32))
        let syRaw = min(maxStretch, 0.5 * abs(oy) / max(controlSize.height, 32))

        // Conserve liquid area: stretch along active axis, thin orthogonally by sqrt
        let scaleX = (1.0 + sxRaw) / sqrt(1.0 + syRaw)
        let scaleY = (1.0 + syRaw) / sqrt(1.0 + sxRaw)
        return (CGSize(width: ox, height: oy), scaleX, scaleY)
    }

    /// Velocity-driven squash & stretch for sliding lenses (`RangeSlider`: `stretchX = 1 + |s|`, `stretchY = 1 - 0.45 * |s|`).
    static func lensVelocityStretch(velocityX: CGFloat, strength: CGFloat = 1.0) -> (scaleX: CGFloat, scaleY: CGFloat) {
        let clamped = min(0.14, abs(velocityX) * 0.00014 * strength)
        return (1.0 + clamped, 1.0 - clamped * 0.45)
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
