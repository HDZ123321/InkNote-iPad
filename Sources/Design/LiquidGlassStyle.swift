import CoreMotion
import SwiftUI
import UIKit

// MARK: - Unified iPadOS 26 Liquid Glass 3.0 Studio Optical Design System
// Combines Apple's native iPadOS 26 `.glassEffect` / `GlassEffectContainer` GPU refraction
// with Metal 3 Fresnel optical shaders, CoreMotion tilt-responsive studio key lighting,
// dual-bevel crystal meniscus rims, chromatic dispersion, and tactile gel physics.

// MARK: - Bilal Material Polarity & Control Size Scale

/// Material polarity:
/// - `.clear`: bright, high-transparency crystal glass for controls over canvases or vibrant backdrops.
/// - `.tinted`: slightly denser, legible glass for navigation tracks, pills, and text-bearing surfaces.
enum LiquidGlassMaterialMode: String, Sendable {
    case clear
    case tinted
}

/// Strict control height rhythm (`sm: 32pt`, `md: 40pt`, `lg: 48pt`).
enum LiquidGlassControlSize: Sendable {
    case sm
    case md
    case lg

    var height: CGFloat {
        switch self {
        case .sm: return 32
        case .md: return 40
        case .lg: return 48
        }
    }

    var horizontalPadding: CGFloat {
        switch self {
        case .sm: return 12
        case .md: return 16
        case .lg: return 20
        }
    }

    var iconFontSize: CGFloat {
        switch self {
        case .sm: return 14
        case .md: return 16
        case .lg: return 19
        }
    }
}

// MARK: - CoreMotion Dynamic Studio Key-Light Tracker (Low-Power 15Hz Gravity Optical Axis)

/// Tracks subtle iPad tilt via CoreMotion (15Hz damped low-power sampling) so Liquid Glass specular
/// catchlights and prismatic chromatic rims glide realistically as the user moves their iPad.
/// Automatically suspends in background, Eco mode, Reduce Motion, or simulator (0Hz idle cost).
@MainActor
final class LiquidGlassMotionLight: ObservableObject {
    static let shared = LiquidGlassMotionLight()

    /// Default studio top-leading key light angle (-38° in radians).
    static let defaultAngleRadians: Double = -0.663

    @Published private(set) var lightAngleRadians: Double = LiquidGlassMotionLight.defaultAngleRadians

    private let manager = CMMotionManager()
    private let motionQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.inknote.liquidglass.motionlight"
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .utility
        return q
    }()
    private var isRunning = false
    private var desiredEnabled = false
    private var isSuspendedForWriting = false
    private var observerCount: Int = 0
    private var lastMovementTime: CFTimeInterval = 0
    private var isIdleThrottled = false

    private init() {}

    var lightAngleDegrees: Double {
        lightAngleRadians * 180.0 / .pi
    }

    /// Top-leading directional gradient start point driven by live tilt.
    var specularStartPoint: UnitPoint {
        let dx = cos(lightAngleRadians) * 0.48
        let dy = sin(lightAngleRadians) * 0.48
        return UnitPoint(x: 0.5 - dx, y: 0.5 + dy)
    }

    /// Opposing caustic bounce gradient end point driven by live tilt.
    var specularEndPoint: UnitPoint {
        let dx = cos(lightAngleRadians) * 0.48
        let dy = sin(lightAngleRadians) * 0.48
        return UnitPoint(x: 0.5 + dx, y: 0.5 - dy)
    }

    func setEnabled(_ enabled: Bool) {
        desiredEnabled = enabled
        updateMotionState()
    }

    func retainObserver() {
        observerCount += 1
        updateMotionState()
    }

    func releaseObserver() {
        observerCount = max(0, observerCount - 1)
        updateMotionState()
    }

    /// Temporarily pauses motion-light updates while actively drawing on canvas to lock ProMotion power & latency.
    func setSuspendedForWriting(_ suspended: Bool) {
        guard isSuspendedForWriting != suspended else { return }
        isSuspendedForWriting = suspended
        updateMotionState()
    }

    private func updateMotionState() {
        if desiredEnabled && observerCount > 0 && !isSuspendedForWriting {
            startIfAvailable()
        } else {
            stopAndReset(resetAngle: !desiredEnabled)
        }
    }

    private func startIfAvailable() {
        guard !isRunning else { return }
        guard manager.isDeviceMotionAvailable else { return }
        isRunning = true
        isIdleThrottled = false
        lastMovementTime = CFAbsoluteTimeGetCurrent()
        manager.deviceMotionUpdateInterval = 1.0 / 12.0
        manager.startDeviceMotionUpdates(to: motionQueue) { [weak self] motion, _ in
            guard let motion else { return }
            let gx = motion.gravity.x
            let gy = motion.gravity.y
            Task { @MainActor [weak self] in
                self?.applyGravity(gx: gx, gy: gy)
            }
        }
    }

    private func stopAndReset(resetAngle: Bool = true) {
        if isRunning {
            manager.stopDeviceMotionUpdates()
            isRunning = false
            isIdleThrottled = false
        }
        if resetAngle && abs(lightAngleRadians - Self.defaultAngleRadians) > 0.005 {
            lightAngleRadians = Self.defaultAngleRadians
        }
    }

    private func screenOrientedGravity(gx: Double, gy: Double) -> (Double, Double) {
        let orientation = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first(where: { $0.activationState == .foregroundActive })?.interfaceOrientation
            ?? UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first?.interfaceOrientation
            ?? .portrait
        switch orientation {
        case .landscapeLeft:
            // Home/USB-C on left: screen +X maps to device -Y, screen +Y maps to device +X
            return (-gy, gx)
        case .landscapeRight:
            // Home/USB-C on right: screen +X maps to device +Y, screen +Y maps to device -X
            return (gy, -gx)
        case .portraitUpsideDown:
            return (-gx, -gy)
        default:
            return (gx, gy)
        }
    }

    private func applyGravity(gx: Double, gy: Double) {
        let (sx, sy) = screenOrientedGravity(gx: gx, gy: gy)
        // Gentle bounded tilt modulation around the studio key light (-38° ± 38°).
        let clampedX = max(-0.85, min(0.85, sx))
        let clampedY = max(-0.85, min(0.85, sy))
        let targetAngle = Self.defaultAngleRadians + clampedX * 0.65 - (clampedY + 0.45) * 0.32

        // Exponential smoothing for silky optical glide without jitter.
        let nextAngle = lightAngleRadians + (targetAngle - lightAngleRadians) * 0.18
        let now = CFAbsoluteTimeGetCurrent()

        // Hysteresis threshold (0.045 rad ≈ 2.6°) prevents micro-hand-tremor ProMotion wakeups.
        if abs(nextAngle - lightAngleRadians) > 0.045 {
            lightAngleRadians = nextAngle
            lastMovementTime = now
            if isIdleThrottled {
                isIdleThrottled = false
                manager.deviceMotionUpdateInterval = 1.0 / 12.0
            }
        } else if !isIdleThrottled && (now - lastMovementTime) > 2.5 {
            // Auto step-down to 4Hz when iPad rests on a desk
            isIdleThrottled = true
            manager.deviceMotionUpdateInterval = 1.0 / 4.0
        }
    }
}

// MARK: - Global Liquid Glass Environment Configuration

struct LiquidGlassConfig: Equatable, Sendable {
    var qualityMode: LiquidGlassQualityMode = .balanced
    var chromaticRim: Bool = true
    var interactivePhysics: Bool = true
    var motionTiltHighlight: Bool = true
    var powerSavingActive: Bool = false

    init(
        qualityMode: LiquidGlassQualityMode = .balanced,
        chromaticRim: Bool = true,
        interactivePhysics: Bool = true,
        motionTiltHighlight: Bool = true,
        powerSavingActive: Bool = false
    ) {
        self.qualityMode = qualityMode
        self.chromaticRim = powerSavingActive ? false : chromaticRim
        self.interactivePhysics = powerSavingActive ? false : interactivePhysics
        self.motionTiltHighlight = powerSavingActive ? false : motionTiltHighlight
        self.powerSavingActive = powerSavingActive
    }

    init(from settings: AppSettings, powerSavingActive: Bool = false) {
        let isSaving = powerSavingActive || settings.performanceProfile == .eco
        self.qualityMode = settings.liquidGlassStyle
        self.chromaticRim = isSaving ? false : settings.glassChromaticRim
        self.interactivePhysics = isSaving ? false : settings.glassInteractivePhysics
        self.motionTiltHighlight = isSaving ? false : settings.glassMotionTiltHighlight
        self.powerSavingActive = isSaving
    }
}

private struct LiquidGlassConfigKey: EnvironmentKey {
    static let defaultValue = LiquidGlassConfig()
}

extension EnvironmentValues {
    var liquidGlassConfig: LiquidGlassConfig {
        get { self[LiquidGlassConfigKey.self] }
        set { self[LiquidGlassConfigKey.self] = newValue }
    }
}

// MARK: - Unified Refraction & Cohesion Container

/// Groups adjacent Liquid Glass elements into a single unified refraction & morphing context on iPadOS 26+.
struct LiquidGlassContainer<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: () -> Content

    init(spacing: CGFloat = 14, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

/// Binds a Liquid Glass surface to a morphing identity on iPadOS 26+ so transitions melt cleanly between states.
private struct LiquidGlassMorphIDModifier: ViewModifier {
    let id: String
    let namespace: Namespace.ID

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffectID(id, in: namespace)
        } else {
            content
        }
    }
}

extension View {
    func liquidGlassMorphID(_ id: String, in namespace: Namespace.ID) -> some View {
        modifier(LiquidGlassMorphIDModifier(id: id, namespace: namespace))
    }
}

// MARK: - Metal 3 Optical Glass Surface & Shimmer Overlays

/// Applies `inkLiquidGlassOptics` Metal shader cleanly inside the clipped glass silhouette
/// (premultiplied-alpha safe, zero bleed outside shape bounds).
struct LiquidGlassMetalOpticsLayer<S: InsettableShape>: View {
    let shape: S
    let tint: Color?
    let isClear: Bool
    let isDark: Bool
    let chromaticRim: Bool
    let lightAngleRadians: Double
    let intensity: Double
    var cornerRadius: CGFloat? = nil

    var body: some View {
        GeometryReader { proxy in
            let w = max(proxy.size.width, 1)
            let h = max(proxy.size.height, 1)
            let baseAlphaVal: Double = {
                if tint != nil {
                    return isDark ? 0.24 : 0.16
                }
                if isDark {
                    return isClear ? 0.09 : 0.12
                }
                return isClear ? 0.18 : 0.28
            }()
            let baseFill: Color = (tint ?? Color.white).opacity(baseAlphaVal)
            let resolvedRadius: Float = {
                if let r = cornerRadius { return Float(max(0, r)) }
                if S.self == Capsule.self || S.self == Circle.self { return -1.0 }
                return Float(min(min(w, h) * 0.5, 24.0))
            }()

            shape
                .fill(baseFill)
                .colorEffect(
                    ShaderLibrary.inkLiquidGlassOptics(
                        .float2(Float(w), Float(h)),
                        .float(resolvedRadius),
                        .float(Float(baseAlphaVal)),
                        .float(Float(lightAngleRadians)),
                        .float(Float(intensity)),
                        .float(chromaticRim ? 1.0 : 0.0),
                        .float(isDark ? 1.0 : 0.0)
                    )
                )
        }
        .allowsHitTesting(false)
    }
}

/// Animated silk-smooth diagonal glass caustic shimmer powered by `inkLiquidGlassShimmer` Metal shader.
/// Plays a graceful 2-cycle caustic entrance sweep when revealed, then detaches from the display link for 0Hz idle GPU power.
struct LiquidGlassShimmerBand<S: Shape>: View {
    let shape: S
    var duration: Double = 3.6
    var strength: Double = 0.26
    var active: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.liquidGlassConfig) private var glassConfig
    @Environment(\.scenePhase) private var scenePhase
    @State private var isScrollVisible: Bool = true
    @State private var pulseActive: Bool = false
    @State private var pulseOriginTime: TimeInterval = Date.timeIntervalSinceReferenceDate
    @State private var pulseTask: Task<Void, Never>? = nil

    private var canAnimate: Bool {
        active && isScrollVisible && scenePhase == .active && !reduceMotion && !glassConfig.powerSavingActive
    }

    private func triggerCausticSweep() {
        pulseTask?.cancel()
        guard canAnimate else {
            pulseActive = false
            return
        }
        pulseOriginTime = Date.timeIntervalSinceReferenceDate
        pulseActive = true
        let sweepSeconds = max(1.6, duration * 2.0)
        pulseTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(sweepSeconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            pulseActive = false
        }
    }

    var body: some View {
        Group {
            if pulseActive && canAnimate {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                    let elapsed = max(0, timeline.date.timeIntervalSinceReferenceDate - pulseOriginTime)
                    let phase = (elapsed / max(0.8, duration)).truncatingRemainder(dividingBy: 1.0)
                    GeometryReader { proxy in
                        let w = max(proxy.size.width, 1)
                        let h = max(proxy.size.height, 1)
                        shape
                            .fill(Color.white.opacity(0.04))
                            .colorEffect(
                                ShaderLibrary.inkLiquidGlassShimmer(
                                    .float2(Float(w), Float(h)),
                                    .float(Float(phase < 0 ? phase + 1.0 : phase)),
                                    .float(Float(strength))
                                )
                            )
                    }
                }
                .allowsHitTesting(false)
            }
        }
        .modifier(ScrollVisibilityTrackerModifier(isVisible: $isScrollVisible))
        .onAppear { triggerCausticSweep() }
        .onDisappear {
            pulseTask?.cancel()
            pulseActive = false
        }
        .onChange(of: active) { _, nowActive in
            if nowActive { triggerCausticSweep() } else { pulseTask?.cancel(); pulseActive = false }
        }
        .onChange(of: isScrollVisible) { _, visible in
            if visible { triggerCausticSweep() } else { pulseTask?.cancel(); pulseActive = false }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { triggerCausticSweep() } else { pulseTask?.cancel(); pulseActive = false }
        }
    }
}

private struct ScrollVisibilityTrackerModifier: ViewModifier {
    @Binding var isVisible: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollVisibilityChange(threshold: 0.05) { visible in
                if isVisible != visible {
                    isVisible = visible
                }
            }
        } else {
            content
        }
    }
}

/// Isolated observer wrapper so glass rims ONLY subscribe to `LiquidGlassMotionLight.shared`
/// when dynamic tilt lighting is actually enabled (zero CoreMotion polling when no subscriber is mounted).
private struct LiquidGlassMotionLightSubscriber<Content: View>: View {
    @ObservedObject private var motionLight = LiquidGlassMotionLight.shared
    @State private var isRetained = false
    let content: (Double, UnitPoint, UnitPoint) -> Content

    var body: some View {
        content(
            motionLight.lightAngleRadians,
            motionLight.specularStartPoint,
            motionLight.specularEndPoint
        )
        .onAppear {
            if !isRetained {
                isRetained = true
                LiquidGlassMotionLight.shared.retainObserver()
            }
        }
        .onDisappear {
            if isRetained {
                isRetained = false
                LiquidGlassMotionLight.shared.releaseObserver()
            }
        }
    }
}

// MARK: - Optical Specular Dual-Bevel Rim & Chromatic Prismatic Overlay (Liquid Glass 3.0)

/// Renders InkNote's signature Liquid Glass 3.0 studio lighting finish over any glass shape:
/// - On iPadOS 26+ (`nativeGlassMode == true`): NEVER clouds Apple's native `.glassEffect` refraction
///   with a milky veil; adds razor-sharp dual-bevel crystal thickness rings (outer key specular +
///   inner 1.35pt meniscus bevel), tilt-responsive RGB chromatic prism dispersion, and opposing caustic echo.
/// - On iOS 17–25 fallback & internal optical lenses (`nativeGlassMode == false`): engages the Metal 3
///   `inkLiquidGlassOptics` Fresnel shader plus top meniscus dome highlight, lower caustic bounce,
///   dual-bevel thickness rings, and chromatic prism dispersion.
struct LiquidGlassOpticalRimOverlay<S: InsettableShape>: View {
    let shape: S
    let isClear: Bool
    let tint: Color?
    let chromaticRim: Bool
    let isDarkSurface: Bool
    var nativeGlassMode: Bool = false
    var cornerRadius: CGFloat? = nil
    /// Only enable live CoreMotion tilt subscription on hero surfaces (nav bar, brand icon, preview stage)
    /// to eliminate global 15Hz re-render storms across dozens of secondary buttons.
    var trackMotionLight: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.liquidGlassConfig) private var glassConfig
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var darkLook: Bool {
        isDarkSurface || colorScheme == .dark
    }

    var body: some View {
        if trackMotionLight && glassConfig.motionTiltHighlight && !glassConfig.powerSavingActive && !reduceMotion {
            LiquidGlassMotionLightSubscriber { angleRad, keyStart, keyEnd in
                rimContent(activeAngleRad: angleRad, keyStart: keyStart, keyEnd: keyEnd)
            }
        } else {
            rimContent(
                activeAngleRad: LiquidGlassMotionLight.defaultAngleRadians,
                keyStart: .topLeading,
                keyEnd: .bottomTrailing
            )
        }
    }

    @ViewBuilder
    private func rimContent(activeAngleRad: Double, keyStart: UnitPoint, keyEnd: UnitPoint) -> some View {
        let activeAngleDeg = activeAngleRad * 180.0 / .pi
        ZStack {
            if !nativeGlassMode {
                // 1. Native Metal 3 Fresnel / meniscus / caustic / micro-crystal surface optics
                if !glassConfig.powerSavingActive {
                    LiquidGlassMetalOpticsLayer(
                        shape: shape,
                        tint: tint,
                        isClear: isClear,
                        isDark: darkLook,
                        chromaticRim: chromaticRim,
                        lightAngleRadians: activeAngleRad,
                        intensity: isClear ? 1.05 : 0.82,
                        cornerRadius: cornerRadius
                    )
                } else {
                    shape
                        .fill(
                            LinearGradient(
                                stops: [
                                    .init(color: Color.white.opacity(topSheenOpacity), location: 0.0),
                                    .init(color: Color.white.opacity(topSheenOpacity * 0.25), location: 0.34),
                                    .init(color: Color.clear, location: 0.70)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }

                // 2. Sculpted inner caustic bottom-arc bounce
                if isClear {
                    shape
                        .inset(by: 1.2)
                        .strokeBorder(
                            LinearGradient(
                                stops: [
                                    .init(color: Color.clear, location: 0.0),
                                    .init(color: Color.clear, location: 0.56),
                                    .init(color: (tint ?? Color(red: 0.80, green: 0.94, blue: 1.0)).opacity(darkLook ? 0.20 : 0.36), location: 1.0)
                                ],
                                startPoint: keyStart,
                                endPoint: keyEnd
                            ),
                            lineWidth: 1.15
                        )
                }
            }

            // 3. Secondary recessed inner bevel meniscus ring
            shape
                .inset(by: 1.35)
                .strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(innerBevelTopOpacity), location: 0.0),
                            .init(color: Color.clear, location: 0.42),
                            .init(color: Color.black.opacity(darkLook ? 0.14 : 0.035), location: 0.72),
                            .init(color: Color.white.opacity(innerBevelBottomOpacity), location: 1.0)
                        ],
                        startPoint: keyStart,
                        endPoint: keyEnd
                    ),
                    lineWidth: nativeGlassMode ? 0.55 : 0.9
                )

            // 4. Tilt-responsive chromatic prismatic dispersion hairline (delicate on native iOS 26 glass)
            if chromaticRim {
                shape
                    .inset(by: 0.45)
                    .strokeBorder(
                        AngularGradient(
                            gradient: Gradient(stops: [
                                .init(color: Color(red: 0.36, green: 0.88, blue: 1.0).opacity(prismaticOpacity), location: 0.0),
                                .init(color: Color.white.opacity(prismaticOpacity * 1.15), location: 0.13),
                                .init(color: Color(red: 1.0, green: 0.86, blue: 0.54).opacity(prismaticOpacity * 0.85), location: 0.29),
                                .init(color: Color.clear, location: 0.46),
                                .init(color: Color(red: 0.68, green: 0.56, blue: 1.0).opacity(prismaticOpacity * 0.88), location: 0.62),
                                .init(color: Color(red: 0.30, green: 0.84, blue: 1.0).opacity(prismaticOpacity * 0.92), location: 0.81),
                                .init(color: Color(red: 0.36, green: 0.88, blue: 1.0).opacity(prismaticOpacity), location: 1.0)
                            ]),
                            center: .center,
                            angle: .degrees(activeAngleDeg)
                        ),
                        lineWidth: nativeGlassMode ? 0.55 : 0.95
                    )
            }

            // 5. Primary outer studio specular rim — skipped in nativeGlassMode because iPadOS 26 `.glassEffect`
            // already synthesizes a physically accurate outer specular highlight (eliminating double white halos!).
            if !nativeGlassMode {
                shape
                    .strokeBorder(
                        LinearGradient(
                            stops: [
                                .init(color: Color.white.opacity(rimTopOpacity), location: 0.0),
                                .init(color: Color.white.opacity(rimMidOpacity), location: 0.28),
                                .init(color: Color.black.opacity(darkLook ? 0.24 : 0.065), location: 0.62),
                                .init(color: (tint ?? Color.white).opacity(rimBounceOpacity), location: 1.0)
                            ],
                            startPoint: keyStart,
                            endPoint: keyEnd
                        ),
                        lineWidth: isClear ? 1.15 : 0.95
                    )
            }
        }
        .allowsHitTesting(false)
    }

    private var topSheenOpacity: Double {
        if isDarkSurface { return 0.12 }
        if isClear { return darkLook ? 0.16 : 0.26 }
        return darkLook ? 0.10 : 0.18
    }

    private var innerBevelTopOpacity: Double {
        if nativeGlassMode {
            if isDarkSurface { return 0.12 }
            return isClear ? (darkLook ? 0.14 : 0.22) : (darkLook ? 0.10 : 0.16)
        }
        if isDarkSurface { return 0.22 }
        return isClear ? (darkLook ? 0.26 : 0.54) : (darkLook ? 0.18 : 0.38)
    }

    private var innerBevelBottomOpacity: Double {
        if nativeGlassMode {
            return darkLook ? 0.07 : 0.12
        }
        return darkLook ? 0.14 : 0.26
    }

    private var prismaticOpacity: Double {
        if nativeGlassMode {
            if isDarkSurface { return 0.16 }
            return isClear ? (darkLook ? 0.18 : 0.20) : (darkLook ? 0.13 : 0.15)
        }
        if isDarkSurface { return 0.28 }
        if isClear { return darkLook ? 0.36 : 0.46 }
        return darkLook ? 0.26 : 0.34
    }

    private var rimTopOpacity: Double {
        if nativeGlassMode {
            if isDarkSurface { return 0.44 }
            return isClear ? (darkLook ? 0.54 : 0.84) : (darkLook ? 0.38 : 0.70)
        }
        if isDarkSurface { return 0.50 }
        if isClear { return darkLook ? 0.62 : 0.96 }
        return darkLook ? 0.46 : 0.86
    }

    private var rimMidOpacity: Double {
        if nativeGlassMode {
            return darkLook ? 0.08 : 0.18
        }
        if isDarkSurface { return 0.14 }
        return darkLook ? 0.12 : 0.28
    }

    private var rimBounceOpacity: Double {
        if nativeGlassMode {
            if isDarkSurface { return 0.22 }
            return isClear ? (darkLook ? 0.26 : 0.40) : (darkLook ? 0.18 : 0.28)
        }
        if isDarkSurface { return 0.26 }
        if isClear { return darkLook ? 0.32 : 0.54 }
        return darkLook ? 0.22 : 0.40
    }
}

// MARK: - Primary Liquid Glass 3.0 Surface Modifier

/// Applies genuine Apple iPadOS 26 Liquid Glass (`glassEffect`) enhanced with Liquid Glass 3.0
/// dual-bevel crystal rims, tilt-responsive prismatic dispersion, and dual-layer ambient/contact shadows —
/// plus a Metal 3 Fresnel optical engine for iOS 17–25.
struct LiquidGlassModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let interactive: Bool
    let tint: Color?
    let clear: Bool
    let material: LiquidGlassMaterialMode?
    let shadowRadius: CGFloat
    let showOpticalRim: Bool
    let cornerRadiusHint: CGFloat?
    let trackMotionLight: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.liquidGlassConfig) private var glassConfig
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var effectiveClear: Bool {
        if reduceTransparency { return false }
        if let material {
            return material == .clear
        }
        if clear { return true }
        return glassConfig.qualityMode == .clearOptical && tint == nil
    }

    private var frostedBoostOpacity: Double {
        guard glassConfig.qualityMode == .frostedSoft, !effectiveClear else { return 0.0 }
        return colorScheme == .dark ? 0.14 : 0.22
    }

    func body(content: Content) -> some View {
        if reduceTransparency {
            let opaqueBase: Color = {
                if let tint {
                    return tint.opacity(colorScheme == .dark ? 0.34 : 0.20)
                }
                return colorScheme == .dark
                    ? Color(uiColor: .secondarySystemGroupedBackground).opacity(0.96)
                    : Color(uiColor: .systemBackground).opacity(0.96)
            }()
            content
                .background(
                    shape.fill(opaqueBase)
                        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.34 : 0.12), radius: shadowRadius * 0.65, y: 2)
                )
                .overlay(
                    shape.strokeBorder(
                        Color.primary.opacity(colorSchemeContrast == .increased ? 0.42 : 0.18),
                        lineWidth: colorSchemeContrast == .increased ? 1.25 : 0.85
                    )
                    .allowsHitTesting(false)
                )
        } else if #available(iOS 26.0, *) {
            content
                .glassEffect(resolvedGlass, in: shape)
                .overlay {
                    if showOpticalRim {
                        LiquidGlassOpticalRimOverlay(
                            shape: shape,
                            isClear: effectiveClear,
                            tint: tint,
                            chromaticRim: glassConfig.powerSavingActive ? false : glassConfig.chromaticRim,
                            isDarkSurface: false,
                            nativeGlassMode: true,
                            cornerRadius: cornerRadiusHint,
                            trackMotionLight: trackMotionLight
                        )
                    }
                }
                .overlay {
                    if colorSchemeContrast == .increased {
                        shape.strokeBorder(Color.primary.opacity(0.32), lineWidth: 1.0)
                            .allowsHitTesting(false)
                    }
                }
        } else {
            let effectiveShadowRadius = glassConfig.powerSavingActive ? shadowRadius * 0.5 : shadowRadius
            content
                .background(
                    ZStack {
                        shape.fill(effectiveClear ? .ultraThinMaterial : (glassConfig.qualityMode == .frostedSoft ? .thickMaterial : .regularMaterial))
                        if frostedBoostOpacity > 0 {
                            shape.fill(colorScheme == .dark ? Color(white: 0.16).opacity(frostedBoostOpacity) : Color.white.opacity(frostedBoostOpacity * 1.1))
                        }
                        if let tint {
                            // Tinted crystal glass: richer core thinning gracefully toward the beveled rim
                            shape.fill(
                                RadialGradient(
                                    colors: [
                                        tint.opacity(colorScheme == .dark ? 0.34 : 0.24),
                                        tint.opacity(colorScheme == .dark ? 0.16 : 0.10)
                                    ],
                                    center: .center,
                                    startRadius: 2,
                                    endRadius: 145
                                )
                            )
                        }
                    }
                    // Dual-layer studio elevation: crisp contact shadow + soft floating ambient shadow
                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.26 : 0.06), radius: 2.5, y: 1)
                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.38 : 0.12), radius: effectiveShadowRadius, y: effectiveShadowRadius * 0.48)
                )
                .overlay {
                    if showOpticalRim {
                        LiquidGlassOpticalRimOverlay(
                            shape: shape,
                            isClear: effectiveClear,
                            tint: tint,
                            chromaticRim: glassConfig.powerSavingActive ? false : glassConfig.chromaticRim,
                            isDarkSurface: false,
                            nativeGlassMode: false,
                            cornerRadius: cornerRadiusHint,
                            trackMotionLight: trackMotionLight
                        )
                    }
                }
                .overlay {
                    if colorSchemeContrast == .increased {
                        shape.strokeBorder(Color.primary.opacity(0.32), lineWidth: 1.0)
                            .allowsHitTesting(false)
                    }
                }
        }
    }

    @available(iOS 26.0, *)
    private var resolvedGlass: Glass {
        var g: Glass = effectiveClear ? .clear : .regular
        if let tint {
            let alpha = UIColor(tint).cgColor.alpha
            let normalizedTint = alpha > 0.45
                ? tint.opacity(colorScheme == .dark ? 0.34 : 0.24)
                : tint
            g = g.tint(normalizedTint)
        } else if frostedBoostOpacity > 0 {
            let softTint = colorScheme == .dark
                ? Color(white: 0.14).opacity(frostedBoostOpacity * 1.6)
                : Color.white.opacity(frostedBoostOpacity * 1.4)
            g = g.tint(softTint)
        }
        if interactive && !glassConfig.powerSavingActive {
            g = g.interactive(true)
        }
        return g
    }
}

extension View {
    func liquidGlass<S: InsettableShape>(
        in shape: S,
        interactive: Bool = false,
        tint: Color? = nil,
        clear: Bool = false,
        material: LiquidGlassMaterialMode? = nil,
        shadowRadius: CGFloat = 12,
        showOpticalRim: Bool = true,
        cornerRadiusHint: CGFloat? = nil,
        trackMotionLight: Bool = false
    ) -> some View {
        modifier(
            LiquidGlassModifier(
                shape: shape,
                interactive: interactive,
                tint: tint,
                clear: clear,
                material: material,
                shadowRadius: shadowRadius,
                showOpticalRim: showOpticalRim,
                cornerRadiusHint: cornerRadiusHint,
                trackMotionLight: trackMotionLight
            )
        )
    }

    func liquidGlassPill(
        interactive: Bool = true,
        tint: Color? = nil,
        clear: Bool = false,
        material: LiquidGlassMaterialMode? = nil,
        trackMotionLight: Bool = false
    ) -> some View {
        liquidGlass(in: Capsule(), interactive: interactive, tint: tint, clear: clear, material: material, shadowRadius: 11, cornerRadiusHint: nil, trackMotionLight: trackMotionLight)
    }

    func liquidGlassCircle(
        interactive: Bool = true,
        tint: Color? = nil,
        clear: Bool = false,
        material: LiquidGlassMaterialMode? = nil,
        trackMotionLight: Bool = false
    ) -> some View {
        liquidGlass(in: Circle(), interactive: interactive, tint: tint, clear: clear, material: material, shadowRadius: 11, cornerRadiusHint: nil, trackMotionLight: trackMotionLight)
    }

    func liquidGlassCard(
        cornerRadius: CGFloat = 28,
        interactive: Bool = false,
        tint: Color? = nil,
        clear: Bool = false,
        material: LiquidGlassMaterialMode? = nil,
        trackMotionLight: Bool = false
    ) -> some View {
        liquidGlass(
            in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
            interactive: interactive,
            tint: tint,
            clear: clear,
            material: material,
            shadowRadius: 20,
            cornerRadiusHint: cornerRadius,
            trackMotionLight: trackMotionLight
        )
    }
}

// MARK: - Studio Crystal UI Components (Icon Badges, Ink Beads, Brand Emblem, Ambient Mesh)

/// Jewel-like Liquid Glass icon badge for settings rows, long-press tiles, and menu cards.
/// Features a deep chromatic gradient core, curved glass dome highlight, inner caustic glow,
/// crisp specular bevel rim, and soft tinted ambient elevation.
struct LiquidGlassIconBadge: View {
    let systemName: String
    let tint: Color
    var secondaryTint: Color? = nil
    var size: CGFloat = 32
    var iconScale: CGFloat = 0.47
    var cornerRadius: CGFloat? = nil

    @Environment(\.colorScheme) private var colorScheme

    private var resolvedCorner: CGFloat {
        cornerRadius ?? (size * 0.285)
    }

    private var resolvedSecondary: Color {
        secondaryTint ?? tint.opacity(0.76)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: resolvedCorner, style: .continuous)
        ZStack {
            // 1. Rich jewel gradient body
            shape
                .fill(
                    LinearGradient(
                        colors: [tint, resolvedSecondary],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            // 2. Curved liquid-glass upper dome specular reflection
            shape
                .fill(
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(colorScheme == .dark ? 0.36 : 0.46), location: 0.0),
                            .init(color: Color.white.opacity(0.10), location: 0.42),
                            .init(color: Color.clear, location: 0.56)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

            // 3. Subtle opposing caustic glow at bottom-right
            shape
                .fill(
                    RadialGradient(
                        colors: [Color.white.opacity(0.24), Color.clear],
                        center: .bottomTrailing,
                        startRadius: 0,
                        endRadius: size * 0.72
                    )
                )

            // 4. Precision crystal bevel rim
            shape
                .strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(0.74), location: 0.0),
                            .init(color: Color.white.opacity(0.18), location: 0.45),
                            .init(color: Color.black.opacity(0.18), location: 1.0)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.85
                )

            // 5. Crisp floating white symbol with micro-emboss shadow
            Image(systemName: systemName)
                .font(.system(size: size * iconScale, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.white)
                .shadow(color: Color.black.opacity(0.20), radius: 1.2, y: 0.8)
        }
        .frame(width: size, height: size)
        .shadow(color: tint.opacity(colorScheme == .dark ? 0.34 : 0.28), radius: size * 0.16, y: size * 0.08)
    }
}

/// Glossy optical glass ink bead for favorite color dots, tool color swatches, and palettes.
struct LiquidGlassInkBead: View {
    let color: Color
    var size: CGFloat = 20
    var isSelected: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            if isSelected {
                Circle()
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.accentColor, Color.accentColor.opacity(0.55)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 2.1
                    )
                    .frame(width: size + 6, height: size + 6)
                    .shadow(color: Color.accentColor.opacity(0.28), radius: 4, y: 1)
            }

            ZStack {
                Circle()
                    .fill(color)

                // Deep bottom caustic shading inside bead
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color.white.opacity(0.32), Color.clear, Color.black.opacity(0.22)],
                            center: UnitPoint(x: 0.34, y: 0.28),
                            startRadius: 0.5,
                            endRadius: size * 0.68
                        )
                    )

                // Crisp upper-left glass meniscus crescent highlight
                Ellipse()
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.78), Color.white.opacity(0.05)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: size * 0.56, height: size * 0.30)
                    .offset(x: -size * 0.08, y: -size * 0.24)
                    .rotationEffect(.degrees(-22))

                // Outer refractive rim
                Circle()
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(colorScheme == .dark ? 0.55 : 0.85),
                                Color.black.opacity(0.18)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.85
                    )
            }
            .frame(width: size, height: size)
            .shadow(color: color.opacity(0.32), radius: 3, y: 1.5)
        }
    }
}

/// High-resolution Liquid Glass brand emblem rendering `BrandIcon` (auto Light/Dark) inside
/// an Apple squircle with dual-bevel crystal frame, chromatic rim, and optional caustic shimmer.
struct LiquidGlassBrandIconView: View {
    var size: CGFloat = 44
    var showShimmer: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.liquidGlassConfig) private var glassConfig

    private var cornerRadius: CGFloat {
        size * 0.235
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            if UIImage(named: "BrandIcon") != nil {
                Image("BrandIcon")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(shape)
            } else {
                // High-craft vector fallback if asset is ever missing
                shape
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.24, green: 0.78, blue: 0.90), Color(red: 0.14, green: 0.38, blue: 0.92)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay {
                        Image(systemName: "scribble.variable")
                            .font(.system(size: size * 0.48, weight: .bold))
                            .foregroundStyle(.white)
                    }
            }

            if showShimmer {
                LiquidGlassShimmerBand(shape: shape, duration: 4.4, strength: 0.22, active: true)
                    .clipShape(shape)
            }

            LiquidGlassOpticalRimOverlay(
                shape: shape,
                isClear: true,
                tint: nil,
                chromaticRim: glassConfig.chromaticRim,
                isDarkSurface: colorScheme == .dark,
                nativeGlassMode: true,
                cornerRadius: size * 0.24,
                trackMotionLight: true
            )
        }
        .frame(width: size, height: size)
        .shadow(
            color: (colorScheme == .dark ? Color.cyan : Color.blue).opacity(colorScheme == .dark ? 0.32 : 0.22),
            radius: size * 0.22,
            y: size * 0.10
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.42 : 0.12), radius: size * 0.08, y: size * 0.04)
    }
}

/// Luminous studio aurora backdrop engineered specifically to feed rich, calm optical colors
/// into floating iPadOS 26 Liquid Glass bars and sheets.
struct LiquidGlassAmbientMeshBackdrop: View {
    var intensity: Double = 1.0
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground)

            // Primary studio wash
            LinearGradient(
                colors: colorScheme == .dark
                    ? [
                        Color(red: 0.05, green: 0.09, blue: 0.18).opacity(0.95 * intensity),
                        Color(red: 0.05, green: 0.06, blue: 0.10).opacity(0.90 * intensity),
                        Color(red: 0.04, green: 0.10, blue: 0.14).opacity(0.85 * intensity)
                    ]
                    : [
                        Color(red: 0.88, green: 0.96, blue: 0.95).opacity(0.68 * intensity),
                        Color(red: 0.92, green: 0.95, blue: 1.00).opacity(0.55 * intensity),
                        Color(red: 0.96, green: 0.94, blue: 1.00).opacity(0.42 * intensity)
                    ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // Soft optical refraction light pools near top navigation area
            GeometryReader { geo in
                let w = max(geo.size.width, 320)
                let h = max(geo.size.height, 320)
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    (colorScheme == .dark ? Color(red: 0.14, green: 0.56, blue: 0.88) : Color(red: 0.36, green: 0.86, blue: 0.78))
                                        .opacity((colorScheme == .dark ? 0.20 : 0.22) * intensity),
                                    Color.clear
                                ],
                                center: .center,
                                startRadius: 10,
                                endRadius: w * 0.36
                            )
                        )
                        .frame(width: w * 0.72, height: w * 0.72)
                        .position(x: w * 0.18, y: h * 0.10)

                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    (colorScheme == .dark ? Color(red: 0.34, green: 0.28, blue: 0.92) : Color(red: 0.44, green: 0.62, blue: 1.0))
                                        .opacity((colorScheme == .dark ? 0.20 : 0.18) * intensity),
                                    Color.clear
                                ],
                                center: .center,
                                startRadius: 10,
                                endRadius: w * 0.38
                            )
                        )
                        .frame(width: w * 0.76, height: w * 0.76)
                        .position(x: w * 0.84, y: h * 0.16)

                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    (colorScheme == .dark ? Color(red: 0.10, green: 0.46, blue: 0.62) : Color(red: 0.76, green: 0.64, blue: 0.98))
                                        .opacity((colorScheme == .dark ? 0.12 : 0.13) * intensity),
                                    Color.clear
                                ],
                                center: .center,
                                startRadius: 10,
                                endRadius: w * 0.34
                            )
                        )
                        .frame(width: w * 0.68, height: w * 0.68)
                        .position(x: w * 0.52, y: h * 0.82)
                }
            }
            .allowsHitTesting(false)
        }
    }
}

// MARK: - Plain Surface Panel ("Glass on the controls, plain panels")

/// Lightweight semantic panel with delicate studio specular top-edge bevel so glass controls inside pop cleanly.
struct LiquidGlassPlainPanelModifier: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(
                shape.fill(
                    colorScheme == .dark
                        ? Color(uiColor: .secondarySystemGroupedBackground).opacity(0.84)
                        : Color(uiColor: .systemBackground).opacity(0.88)
                )
            )
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: colorScheme == .dark ? Color.white.opacity(0.18) : Color.white.opacity(0.90), location: 0.0),
                            .init(color: colorScheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.06), location: 0.55),
                            .init(color: colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08), location: 1.0)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.75
                )
                .allowsHitTesting(false)
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.18 : 0.03), radius: 2, y: 1)
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.22 : 0.055), radius: 10, y: 3)
    }
}

extension View {
    func plainSurfacePanel(cornerRadius: CGFloat = 20) -> some View {
        modifier(LiquidGlassPlainPanelModifier(cornerRadius: cornerRadius))
    }

    func liquidGlassPlainPanel(cornerRadius: CGFloat = 20) -> some View {
        plainSurfacePanel(cornerRadius: cornerRadius)
    }
}

// MARK: - Zoom-Safe Canvas Floating Bar Surface (Zero `.glassEffect` Distortion in Zoomed UIHostingController)

/// Lightweight, zoom-invariant floating toolbar surface for canvas object action bars living
/// inside the zoomed `6000×30000` `UIHostingController`.
struct CanvasFloatingBarSurfaceModifier: ViewModifier {
    let cornerRadius: CGFloat?
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let rimGradient = LinearGradient(
            stops: [
                .init(color: Color.white.opacity(colorScheme == .dark ? 0.36 : 0.78), location: 0.0),
                .init(color: Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.09), location: 0.52),
                .init(color: Color.white.opacity(colorScheme == .dark ? 0.20 : 0.42), location: 1.0)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        let innerBevel = LinearGradient(
            colors: [
                Color.white.opacity(colorScheme == .dark ? 0.12 : 0.36),
                Color.clear
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        let contactShadow = Color.black.opacity(colorScheme == .dark ? 0.24 : 0.06)
        let ambientShadow = Color.black.opacity(colorScheme == .dark ? 0.36 : 0.12)

        if let cornerRadius {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(
                    shape.inset(by: 1.0)
                        .strokeBorder(innerBevel, lineWidth: 0.75)
                        .allowsHitTesting(false)
                )
                .overlay(
                    shape
                        .strokeBorder(rimGradient, lineWidth: 0.85)
                        .allowsHitTesting(false)
                )
                .shadow(color: contactShadow, radius: 2, y: 1)
                .shadow(color: ambientShadow, radius: 12, y: 5)
        } else {
            content
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(
                    Capsule().inset(by: 1.0)
                        .strokeBorder(innerBevel, lineWidth: 0.75)
                        .allowsHitTesting(false)
                )
                .overlay(
                    Capsule()
                        .strokeBorder(rimGradient, lineWidth: 0.85)
                        .allowsHitTesting(false)
                )
                .shadow(color: contactShadow, radius: 2, y: 1)
                .shadow(color: ambientShadow, radius: 12, y: 5)
        }
    }
}

extension View {
    func canvasFloatingBarSurface(cornerRadius: CGFloat? = nil) -> some View {
        modifier(CanvasFloatingBarSurfaceModifier(cornerRadius: cornerRadius))
    }
}

// MARK: - Smoked Obsidian Liquid Glass (Calculator & Focus Timer)

/// Smoked obsidian dark Liquid Glass card with deep sapphire-charcoal refraction,
/// crisp dual-bevel specular rim, and tilt-driven iridescent prism edge.
struct DarkLiquidGlassCardModifier: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.liquidGlassConfig) private var glassConfig
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if reduceTransparency {
            content
                .background(
                    shape.fill(Color(red: 0.08, green: 0.09, blue: 0.13))
                        .shadow(color: .black.opacity(0.38), radius: 14, y: 6)
                )
                .overlay(
                    shape.strokeBorder(
                        Color.white.opacity(colorSchemeContrast == .increased ? 0.45 : 0.22),
                        lineWidth: colorSchemeContrast == .increased ? 1.25 : 0.85
                    )
                    .allowsHitTesting(false)
                )
        } else if #available(iOS 26.0, *) {
            content
                .glassEffect(
                    .regular.tint(Color(red: 0.055, green: 0.06, blue: 0.095).opacity(0.84)),
                    in: shape
                )
                .overlay {
                    LiquidGlassOpticalRimOverlay(
                        shape: shape,
                        isClear: false,
                        tint: Color(red: 0.72, green: 0.88, blue: 1.0),
                        chromaticRim: glassConfig.powerSavingActive ? false : glassConfig.chromaticRim,
                        isDarkSurface: true,
                        nativeGlassMode: true,
                        cornerRadius: cornerRadius
                    )
                }
        } else {
            let shadowR: CGFloat = glassConfig.powerSavingActive ? 12 : 24
            content
                .background(
                    ZStack {
                        shape.fill(.ultraThinMaterial)
                        shape.fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.07, green: 0.08, blue: 0.12).opacity(0.88),
                                    Color(red: 0.04, green: 0.045, blue: 0.07).opacity(0.90)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    }
                    .shadow(color: .black.opacity(0.28), radius: 3, y: 1)
                    .shadow(color: .black.opacity(0.38), radius: shadowR, y: shadowR * 0.52)
                )
                .overlay {
                    LiquidGlassOpticalRimOverlay(
                        shape: shape,
                        isClear: false,
                        tint: Color(red: 0.72, green: 0.88, blue: 1.0),
                        chromaticRim: glassConfig.powerSavingActive ? false : glassConfig.chromaticRim,
                        isDarkSurface: true,
                        nativeGlassMode: false,
                        cornerRadius: cornerRadius
                    )
                }
        }
    }
}

extension View {
    func darkLiquidGlassCard(cornerRadius: CGFloat = 28) -> some View {
        modifier(DarkLiquidGlassCardModifier(cornerRadius: cornerRadius))
    }
}

// MARK: - Internal Press Illumination Button Style ("Press" Verb)

/// Reproduces Liquid Glass press physics:
/// pressing swells the glass subtly (`1.035`) while illuminating it from within with optical caustic bloom.
struct LiquidGlassPressButtonStyle: ButtonStyle {
    let pressedScale: CGFloat
    let cornerRadius: CGFloat
    let glowTint: Color
    let material: LiquidGlassMaterialMode
    let swell: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.liquidGlassConfig) private var glassConfig

    init(
        scale: CGFloat? = nil,
        swell: Bool = true,
        cornerRadius: CGFloat = 999,
        glowTint: Color = .white,
        material: LiquidGlassMaterialMode = .clear
    ) {
        if let scale {
            self.pressedScale = scale
            self.swell = scale >= 1.0
        } else {
            self.swell = swell
            self.pressedScale = swell ? 1.035 : 0.96
        }
        self.cornerRadius = cornerRadius
        self.glowTint = glowTint
        self.material = material
    }

    func makeBody(configuration: Configuration) -> some View {
        let activePhysics = glassConfig.interactivePhysics && !reduceMotion
        let baseGlow: Double = colorScheme == .dark ? 0.24 : 0.36
        let glowStrength: Double = material == .tinted ? baseGlow * 0.85 : baseGlow
        let scaleX: CGFloat = (configuration.isPressed && activePhysics) ? pressedScale : 1.0
        let scaleY: CGFloat = (configuration.isPressed && activePhysics)
            ? (pressedScale >= 1.0 ? pressedScale : max(0.92, pressedScale - 0.01))
            : 1.0

        configuration.label
            .overlay {
                if glassConfig.interactivePhysics {
                    ZStack {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(
                                RadialGradient(
                                    colors: [
                                        glowTint.opacity(configuration.isPressed ? glowStrength : 0.0),
                                        glowTint.opacity(configuration.isPressed ? glowStrength * 0.36 : 0.0),
                                        Color.clear
                                    ],
                                    center: .center,
                                    startRadius: 2,
                                    endRadius: 88
                                )
                            )
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(
                                glowTint.opacity(configuration.isPressed ? (colorScheme == .dark ? 0.42 : 0.65) : 0.0),
                                lineWidth: 1.0
                            )
                    }
                    .allowsHitTesting(false)
                    .animation(
                        configuration.isPressed ? InkMotion.glassLightRise : InkMotion.glassLightFade,
                        value: configuration.isPressed
                    )
                }
            }
            .scaleEffect(x: scaleX, y: scaleY)
            .opacity(configuration.isPressed ? (swell ? 0.98 : 0.92) : 1.0)
            .hoverEffect(.highlight)
            .animation(
                activePhysics ? InkMotion.glassPress : InkMotion.tactilePress,
                value: configuration.isPressed
            )
    }
}

extension ButtonStyle where Self == LiquidGlassPressButtonStyle {
    static var liquidGlassPress: LiquidGlassPressButtonStyle { LiquidGlassPressButtonStyle() }

    static func liquidGlassPress(
        scale: CGFloat? = nil,
        swell: Bool = true,
        cornerRadius: CGFloat = 999,
        glowTint: Color = .white,
        material: LiquidGlassMaterialMode = .clear
    ) -> LiquidGlassPressButtonStyle {
        LiquidGlassPressButtonStyle(
            scale: scale,
            swell: swell,
            cornerRadius: cornerRadius,
            glowTint: glowTint,
            material: material
        )
    }
}

// MARK: - Elastic Gel-Stretch Modifier (Standalone Floating Controls)

struct LiquidGlassGelPullModifier: ViewModifier {
    let isSmall: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.liquidGlassConfig) private var glassConfig

    @State private var measuredSize: CGSize = CGSize(width: 120, height: 44)
    @State private var pullOffset: CGSize = .zero
    @State private var scaleX: CGFloat = 1.0
    @State private var scaleY: CGFloat = 1.0
    @State private var isPulling: Bool = false
    @GestureState private var isGestureActive: Bool = false

    func body(content: Content) -> some View {
        let enabled = glassConfig.interactivePhysics && !reduceMotion
        content
            .background(
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { measuredSize = proxy.size }
                        .onChange(of: proxy.size) { _, newSize in
                            if newSize.width > 8 && newSize.height > 8 {
                                measuredSize = newSize
                            }
                        }
                }
            )
            .scaleEffect(x: scaleX, y: scaleY)
            .offset(pullOffset)
            .simultaneousGesture(
                DragGesture(minimumDistance: 8, coordinateSpace: .global)
                    .updating($isGestureActive) { _, state, _ in
                        state = true
                    }
                    .onChanged { value in
                        guard enabled else { return }
                        isPulling = true
                        let gel = InkPhysics.gelStretch(
                            translation: value.translation,
                            controlSize: measuredSize,
                            isSmall: isSmall
                        )
                        // Direct 1:1 tracking with 0ms spring lag while finger is down
                        pullOffset = gel.offset
                        scaleX = gel.scaleX
                        scaleY = gel.scaleY
                    }
                    .onEnded { _ in
                        resetPull()
                    }
            )
            .onChange(of: isGestureActive) { _, active in
                if !active && (isPulling || pullOffset != .zero || scaleX != 1.0 || scaleY != 1.0) {
                    resetPull()
                }
            }
            .onDisappear {
                if isPulling || pullOffset != .zero || scaleX != 1.0 || scaleY != 1.0 {
                    isPulling = false
                    pullOffset = .zero
                    scaleX = 1.0
                    scaleY = 1.0
                }
            }
    }

    private func resetPull() {
        isPulling = false
        withAnimation(InkMotion.adaptive(InkMotion.glassGelRelease, reduceMotion: reduceMotion)) {
            pullOffset = .zero
            scaleX = 1.0
            scaleY = 1.0
        }
    }
}

extension View {
    func liquidGlassGelPull(isSmall: Bool = false) -> some View {
        modifier(LiquidGlassGelPullModifier(isSmall: isSmall))
    }
}

// MARK: - Segmented Control Compatibility Alias (Powered by LiquidGlassTravellingTabs!)

struct LiquidGlassSegmentedControl<Item: Identifiable & Hashable>: View {
    let items: [Item]
    @Binding var selection: Item
    let title: (Item) -> String
    var badgeCount: ((Item) -> Int)? = nil
    var darkSurface: Bool = false
    var compact: Bool = false
    var embeddedInGlass: Bool = false

    var body: some View {
        LiquidGlassTravellingTabs(
            items: items,
            selection: $selection,
            title: title,
            badgeCount: badgeCount,
            darkSurface: darkSurface,
            compact: compact,
            embeddedInGlass: embeddedInGlass
        )
    }
}
