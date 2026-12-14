import SwiftUI
import UIKit

// MARK: - Unified iPadOS 26 Liquid Glass 2.0 Optical Design System
// Combines Apple's native iPadOS 26 `.glassEffect` / `GlassEffectContainer` GPU refraction
// with optical rim craft, prismatic dispersion, studio top-reflection, and press-origin internal
// illumination distilled from bilalgursen/liquid-glass.

// MARK: - Bilal Material Polarity & Control Size Scale (`bilalgursen/liquid-glass`)

/// Material polarity matching `bilalgursen/liquid-glass`:
/// - `.clear`: bright, high-transparency glass for controls over photography, canvases, or vibrant backdrops.
/// - `.tinted`: slightly denser, legible glass for navigation tracks, pills, and text-bearing surfaces.
enum LiquidGlassMaterialMode: String, Sendable {
    case clear
    case tinted
}

/// Strict control height rhythm matching `bilalgursen/liquid-glass` (`sm: 32pt`, `md: 40pt`, `lg: 48pt`).
/// Everything sharing a row should share a single control size.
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

// MARK: - Global Liquid Glass Environment Configuration

struct LiquidGlassConfig: Equatable, Sendable {
    var qualityMode: LiquidGlassQualityMode = .balanced
    var chromaticRim: Bool = true
    var interactivePhysics: Bool = true
    var powerSavingActive: Bool = false

    init(
        qualityMode: LiquidGlassQualityMode = .balanced,
        chromaticRim: Bool = true,
        interactivePhysics: Bool = true,
        powerSavingActive: Bool = false
    ) {
        self.qualityMode = qualityMode
        self.chromaticRim = powerSavingActive ? false : chromaticRim
        self.interactivePhysics = powerSavingActive ? false : interactivePhysics
        self.powerSavingActive = powerSavingActive
    }

    init(from settings: AppSettings, powerSavingActive: Bool = false) {
        let isSaving = powerSavingActive || settings.performanceProfile == .eco
        self.qualityMode = settings.liquidGlassStyle
        self.chromaticRim = isSaving ? false : settings.glassChromaticRim
        self.interactivePhysics = isSaving ? false : settings.glassInteractivePhysics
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
/// Follows bilalgursen/liquid-glass cohesion rules: keep separate glass controls >= 8pt apart, or group them inside one container.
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

// MARK: - Optical Specular Rim & Chromatic Prismatic Overlay

/// Renders bilalgursen/liquid-glass's signature studio lighting finish over any glass shape:
/// - On iPadOS 26+ (`nativeGlassMode == true`): NEVER paints a milky white fill veil over Apple's native
///   `.glassEffect`; renders only a razor-thin (`0.75pt`–`0.95pt`) dual-catchlight specular rim (`shine`)
///   and optional whisper-subtle `0.65pt` RGB chromatic dispersion hairline (`dispersion`).
/// - On iOS 17–25 fallback (`nativeGlassMode == false`): renders the full optical model including
///   upper-leading top reflection sheen, lower caustic bounce, prismatic hairline, and dual-catchlight rim.
struct LiquidGlassOpticalRimOverlay<S: InsettableShape>: View {
    let shape: S
    let isClear: Bool
    let tint: Color?
    let chromaticRim: Bool
    let isDarkSurface: Bool
    var nativeGlassMode: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    private var darkLook: Bool {
        isDarkSurface || colorScheme == .dark
    }

    var body: some View {
        ZStack {
            if !nativeGlassMode {
                // 1. Delicate studio top-leading reflection veil (fallback & non-native optical lenses only)
                shape
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: Color.white.opacity(topSheenOpacity), location: 0.0),
                                .init(color: Color.white.opacity(topSheenOpacity * 0.25), location: 0.32),
                                .init(color: Color.clear, location: 0.68)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                // 2. Subtle bottom inner-caustic warm bounce (mirrors `causticStrength: 0.08`)
                if isClear {
                    shape
                        .inset(by: 1.0)
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.clear,
                                    Color.clear,
                                    (tint ?? Color.white).opacity(darkLook ? 0.14 : 0.28)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1.0
                        )
                }
            }

            // 3. Optional chromatic prismatic dispersion hairline (mirrors RGB `bent()` split)
            if chromaticRim {
                shape
                    .inset(by: 0.45)
                    .strokeBorder(
                        AngularGradient(
                            gradient: Gradient(stops: [
                                .init(color: Color(red: 0.42, green: 0.86, blue: 1.0).opacity(prismaticOpacity), location: 0.0),
                                .init(color: Color.white.opacity(prismaticOpacity * 1.1), location: 0.14),
                                .init(color: Color(red: 1.0, green: 0.84, blue: 0.56).opacity(prismaticOpacity * 0.82), location: 0.32),
                                .init(color: Color.clear, location: 0.48),
                                .init(color: Color(red: 0.66, green: 0.60, blue: 1.0).opacity(prismaticOpacity * 0.86), location: 0.64),
                                .init(color: Color(red: 0.36, green: 0.82, blue: 1.0).opacity(prismaticOpacity * 0.90), location: 0.82),
                                .init(color: Color(red: 0.42, green: 0.86, blue: 1.0).opacity(prismaticOpacity), location: 1.0)
                            ]),
                            center: .center,
                            angle: .degrees(-35)
                        ),
                        lineWidth: nativeGlassMode ? 0.65 : 0.85
                    )
            }

            // 4. Precision studio dual-catchlight specular rim (bright upper-leading key + lower-trailing echo)
            shape
                .strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(rimTopOpacity), location: 0.0),
                            .init(color: Color.white.opacity(rimMidOpacity), location: 0.34),
                            .init(color: Color.black.opacity(nativeGlassMode ? (darkLook ? 0.12 : 0.03) : (darkLook ? 0.22 : 0.05)), location: 0.64),
                            .init(color: (tint ?? Color.white).opacity(rimBounceOpacity), location: 1.0)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: nativeGlassMode ? (isClear ? 0.95 : 0.75) : (isClear ? 1.05 : 0.9)
                )
        }
        .allowsHitTesting(false)
    }

    private var topSheenOpacity: Double {
        if isDarkSurface { return 0.11 }
        if isClear { return darkLook ? 0.14 : 0.24 }
        return darkLook ? 0.09 : 0.16
    }

    private var prismaticOpacity: Double {
        if nativeGlassMode {
            if isDarkSurface { return 0.18 }
            return isClear ? (darkLook ? 0.24 : 0.28) : (darkLook ? 0.16 : 0.20)
        }
        if isDarkSurface { return 0.22 }
        if isClear { return darkLook ? 0.30 : 0.38 }
        return darkLook ? 0.22 : 0.28
    }

    private var rimTopOpacity: Double {
        if nativeGlassMode {
            if isDarkSurface { return 0.36 }
            return isClear ? (darkLook ? 0.46 : 0.76) : (darkLook ? 0.32 : 0.62)
        }
        if isDarkSurface { return 0.44 }
        if isClear { return darkLook ? 0.56 : 0.92 }
        return darkLook ? 0.40 : 0.82
    }

    private var rimMidOpacity: Double {
        if nativeGlassMode {
            return darkLook ? 0.06 : 0.14
        }
        if isDarkSurface { return 0.12 }
        return darkLook ? 0.10 : 0.24
    }

    private var rimBounceOpacity: Double {
        if nativeGlassMode {
            if isDarkSurface { return 0.18 }
            return isClear ? (darkLook ? 0.22 : 0.34) : (darkLook ? 0.14 : 0.24)
        }
        if isDarkSurface { return 0.22 }
        if isClear { return darkLook ? 0.26 : 0.48 }
        return darkLook ? 0.18 : 0.36
    }
}

// MARK: - Primary Liquid Glass 2.0 Surface Modifier

/// Applies genuine Apple iPadOS 26 Liquid Glass (`glassEffect`) enhanced with bilalgursen/liquid-glass
/// hairline specular rim & micro-prismatic dispersion — plus an optical fallback for iOS 17–25.
struct LiquidGlassModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let interactive: Bool
    let tint: Color?
    let clear: Bool
    let material: LiquidGlassMaterialMode?
    let shadowRadius: CGFloat
    let showOpticalRim: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.liquidGlassConfig) private var glassConfig

    private var effectiveClear: Bool {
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
        if #available(iOS 26.0, *) {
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
                            nativeGlassMode: true
                        )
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
                            // Tinted glass: vivid in the center, thinning slightly toward the rim (`edgeClear`)
                            shape.fill(
                                RadialGradient(
                                    colors: [
                                        tint.opacity(colorScheme == .dark ? 0.30 : 0.22),
                                        tint.opacity(colorScheme == .dark ? 0.16 : 0.10)
                                    ],
                                    center: .center,
                                    startRadius: 2,
                                    endRadius: 140
                                )
                            )
                        }
                    }
                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.32 : 0.10), radius: effectiveShadowRadius, y: effectiveShadowRadius * 0.45)
                )
                .overlay {
                    if showOpticalRim {
                        LiquidGlassOpticalRimOverlay(
                            shape: shape,
                            isClear: effectiveClear,
                            tint: tint,
                            chromaticRim: glassConfig.powerSavingActive ? false : glassConfig.chromaticRim,
                            isDarkSurface: false,
                            nativeGlassMode: false
                        )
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
        showOpticalRim: Bool = true
    ) -> some View {
        modifier(
            LiquidGlassModifier(
                shape: shape,
                interactive: interactive,
                tint: tint,
                clear: clear,
                material: material,
                shadowRadius: shadowRadius,
                showOpticalRim: showOpticalRim
            )
        )
    }

    func liquidGlassPill(
        interactive: Bool = true,
        tint: Color? = nil,
        clear: Bool = false,
        material: LiquidGlassMaterialMode? = nil
    ) -> some View {
        liquidGlass(in: Capsule(), interactive: interactive, tint: tint, clear: clear, material: material, shadowRadius: 10)
    }

    func liquidGlassCircle(
        interactive: Bool = true,
        tint: Color? = nil,
        clear: Bool = false,
        material: LiquidGlassMaterialMode? = nil
    ) -> some View {
        liquidGlass(in: Circle(), interactive: interactive, tint: tint, clear: clear, material: material, shadowRadius: 10)
    }

    func liquidGlassCard(
        cornerRadius: CGFloat = 28,
        interactive: Bool = false,
        tint: Color? = nil,
        clear: Bool = false,
        material: LiquidGlassMaterialMode? = nil
    ) -> some View {
        liquidGlass(
            in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
            interactive: interactive,
            tint: tint,
            clear: clear,
            material: material,
            shadowRadius: 18
        )
    }
}

// MARK: - Plain Surface Panel ("Glass on the controls, plain panels")

/// Lightweight semantic panel matching `bilalgursen/liquid-glass`'s layout discipline:
/// never wrap sidebars, inspectors, settings groups, or long scrolling lists in live GPU `.glassEffect`.
/// Zero live refraction cost and crisp visual contrast so the glass controls *inside* pop!
struct LiquidGlassPlainPanelModifier: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(
                shape.fill(
                    colorScheme == .dark
                        ? Color(uiColor: .secondarySystemGroupedBackground).opacity(0.86)
                        : Color(uiColor: .systemBackground).opacity(0.90)
                )
            )
            .overlay(
                shape.strokeBorder(
                    colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.07),
                    lineWidth: 0.65
                )
            )
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.16 : 0.04),
                radius: 8,
                y: 2
            )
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
/// Renders `.ultraThinMaterial` + crisp specular hairline border + subtle shadow, avoiding
/// iPadOS 26 `.glassEffect` refractive distortion and GPU VRAM bloat at high zoom levels.
struct CanvasFloatingBarSurfaceModifier: ViewModifier {
    let cornerRadius: CGFloat?
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let rimGradient = LinearGradient(
            stops: [
                .init(color: Color.white.opacity(colorScheme == .dark ? 0.28 : 0.62), location: 0.0),
                .init(color: Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.10), location: 0.55),
                .init(color: Color.white.opacity(colorScheme == .dark ? 0.14 : 0.30), location: 1.0)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        let shadowColor = Color.black.opacity(colorScheme == .dark ? 0.30 : 0.10)

        if let cornerRadius {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(
                    shape
                        .strokeBorder(rimGradient, lineWidth: 0.8)
                        .allowsHitTesting(false)
                )
                .shadow(color: shadowColor, radius: 10, y: 4)
        } else {
            content
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(rimGradient, lineWidth: 0.8)
                        .allowsHitTesting(false)
                )
                .shadow(color: shadowColor, radius: 10, y: 4)
        }
    }
}

extension View {
    func canvasFloatingBarSurface(cornerRadius: CGFloat? = nil) -> some View {
        modifier(CanvasFloatingBarSurfaceModifier(cornerRadius: cornerRadius))
    }
}

// MARK: - Smoked Obsidian Liquid Glass (Calculator & Focus Timer)

/// Smoked dark Liquid Glass surface tuned to bilalgursen/liquid-glass's DARK glass card spec:
/// deep obsidian tint + crisp 0.95pt upper-leading specular rim + subtle prismatic edge.
struct DarkLiquidGlassCardModifier: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.liquidGlassConfig) private var glassConfig

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(iOS 26.0, *) {
            content
                .glassEffect(
                    .regular.tint(Color(red: 0.06, green: 0.06, blue: 0.085).opacity(0.84)),
                    in: shape
                )
                .overlay {
                    LiquidGlassOpticalRimOverlay(
                        shape: shape,
                        isClear: false,
                        tint: Color.white,
                        chromaticRim: glassConfig.powerSavingActive ? false : glassConfig.chromaticRim,
                        isDarkSurface: true,
                        nativeGlassMode: true
                    )
                }
        } else {
            let shadowR: CGFloat = glassConfig.powerSavingActive ? 11 : 22
            content
                .background(
                    ZStack {
                        shape.fill(.ultraThinMaterial)
                        shape.fill(Color(red: 0.06, green: 0.06, blue: 0.085).opacity(0.86))
                    }
                    .shadow(color: .black.opacity(0.32), radius: shadowR, y: shadowR * 0.55)
                )
                .overlay {
                    LiquidGlassOpticalRimOverlay(
                        shape: shape,
                        isClear: false,
                        tint: Color.white,
                        chromaticRim: glassConfig.powerSavingActive ? false : glassConfig.chromaticRim,
                        isDarkSurface: true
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

// MARK: - Bilal `LIGHT` Internal Press Illumination Button Style ("Press" Verb)

/// Reproduces bilalgursen/liquid-glass's `GlassButton` ("Press" verb):
/// - Pressing SWELLS the glass gently (`scale: 1.035` by default when `swell: true`, or explicit custom `scale`)
///   while illuminating it from within (`LIGHT.rise: 0.24s` -> `LIGHT.fade: 0.42s`).
/// - Safe inside `ScrollView`, `Menu`, and multi-button toolbars (never blocks touch or scroll gestures).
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
        let baseGlow: Double = colorScheme == .dark ? 0.20 : 0.32
        let glowStrength: Double = material == .tinted ? baseGlow * 0.85 : baseGlow
        let scaleX: CGFloat = (configuration.isPressed && activePhysics) ? pressedScale : 1.0
        let scaleY: CGFloat = (configuration.isPressed && activePhysics)
            ? (pressedScale >= 1.0 ? pressedScale : max(0.92, pressedScale - 0.01))
            : 1.0

        configuration.label
            .overlay {
                if glassConfig.interactivePhysics {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            RadialGradient(
                                colors: [
                                    glowTint.opacity(configuration.isPressed ? glowStrength : 0.0),
                                    glowTint.opacity(configuration.isPressed ? glowStrength * 0.35 : 0.0),
                                    Color.clear
                                ],
                                center: .center,
                                startRadius: 2,
                                endRadius: 84
                            )
                        )
                        .allowsHitTesting(false)
                        .animation(
                            configuration.isPressed ? InkMotion.glassLightRise : InkMotion.glassLightFade,
                            value: configuration.isPressed
                        )
                }
            }
            .scaleEffect(x: scaleX, y: scaleY)
            .opacity(configuration.isPressed ? (swell ? 0.98 : 0.92) : 1.0)
            .animation(
                configuration.isPressed
                    ? (activePhysics ? InkMotion.glassPress : InkMotion.tactilePress)
                    : (activePhysics ? InkMotion.glassPress : InkMotion.tactilePress),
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

// MARK: - Bilal `PULL` Elastic Gel-Stretch Modifier (Standalone Floating Controls)

/// Gives a standalone floating pill or icon button bilalgursen/liquid-glass's elastic gel pull:
/// holding and nudging slightly pulls the glass through a rubber band (`resistance: 0.55`),
/// stretches it along the pull while thinning orthogonally (`1 / sqrt(1 + s)`), and snaps back like gel on release.
/// Only attach to standalone floating pills (never inside ScrollViews or draggable toolbars).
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
                        withAnimation(.interactiveSpring(response: 0.18, dampingFraction: 0.92)) {
                            pullOffset = gel.offset
                            scaleX = gel.scaleX
                            scaleY = gel.scaleY
                        }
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

/// Animated Liquid Glass Segmented Control powered by bilalgursen/liquid-glass's travelling lens (`GlassTabs` + `GlassLens`).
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
