import SwiftUI

// MARK: - Unified iPadOS 26 Liquid Glass 2.0 Optical Design System
// Combines Apple's native iPadOS 26 `.glassEffect` / `GlassEffectContainer` GPU refraction
// with optical rim craft, prismatic dispersion, studio top-reflection, and press-origin internal
// illumination distilled from bilalgursen/liquid-glass.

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
/// 1. Subtle upper-leading top reflection sheen (`topReflection: 0.30`)
/// 2. Crisp 0.95pt dual-catchlight directional rim (`MIRROR.bounce: 0.60`)
/// 3. Optional micro-prismatic RGB dispersion hairline (`dispersion: 0.12`)
struct LiquidGlassOpticalRimOverlay<S: InsettableShape>: View {
    let shape: S
    let isClear: Bool
    let tint: Color?
    let chromaticRim: Bool
    let isDarkSurface: Bool

    @Environment(\.colorScheme) private var colorScheme

    private var darkLook: Bool {
        isDarkSurface || colorScheme == .dark
    }

    var body: some View {
        ZStack {
            // 1. Delicate studio top-leading reflection veil (mirrors `topReflection` in engine.ts)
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
                        lineWidth: 1.1
                    )
            }

            // 3. Optional chromatic prismatic dispersion hairline (mirrors RGB `bent()` split)
            if chromaticRim {
                shape
                    .inset(by: 0.45)
                    .strokeBorder(
                        AngularGradient(
                            gradient: Gradient(stops: [
                                .init(color: Color(red: 0.42, green: 0.86, blue: 1.0).opacity(prismaticOpacity), location: 0.0),
                                .init(color: Color.white.opacity(prismaticOpacity * 1.15), location: 0.14),
                                .init(color: Color(red: 1.0, green: 0.84, blue: 0.56).opacity(prismaticOpacity * 0.85), location: 0.32),
                                .init(color: Color.clear, location: 0.48),
                                .init(color: Color(red: 0.66, green: 0.60, blue: 1.0).opacity(prismaticOpacity * 0.90), location: 0.64),
                                .init(color: Color(red: 0.36, green: 0.82, blue: 1.0).opacity(prismaticOpacity * 0.95), location: 0.82),
                                .init(color: Color(red: 0.42, green: 0.86, blue: 1.0).opacity(prismaticOpacity), location: 1.0)
                            ]),
                            center: .center,
                            angle: .degrees(-35)
                        ),
                        lineWidth: 0.9
                    )
            }

            // 4. Precision studio dual-catchlight specular rim (bright upper-leading + bounced lower-trailing)
            shape
                .strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(rimTopOpacity), location: 0.0),
                            .init(color: Color.white.opacity(rimMidOpacity), location: 0.36),
                            .init(color: Color.black.opacity(darkLook ? 0.22 : 0.05), location: 0.64),
                            .init(color: (tint ?? Color.white).opacity(rimBounceOpacity), location: 1.0)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: isClear ? 1.05 : 0.9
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
        if isDarkSurface { return 0.22 }
        if isClear { return darkLook ? 0.30 : 0.38 }
        return darkLook ? 0.22 : 0.28
    }

    private var rimTopOpacity: Double {
        if isDarkSurface { return 0.44 }
        if isClear { return darkLook ? 0.56 : 0.92 }
        return darkLook ? 0.40 : 0.82
    }

    private var rimMidOpacity: Double {
        if isDarkSurface { return 0.12 }
        return darkLook ? 0.10 : 0.24
    }

    private var rimBounceOpacity: Double {
        if isDarkSurface { return 0.22 }
        if isClear { return darkLook ? 0.26 : 0.48 }
        return darkLook ? 0.18 : 0.36
    }
}

// MARK: - Primary Liquid Glass 2.0 Surface Modifier

/// Applies genuine Apple iPadOS 26 Liquid Glass (`glassEffect`) enhanced with bilalgursen/liquid-glass
/// optical specular rim, top-reflection sheen, and micro-prismatic dispersion — plus an optical fallback for iOS 17–25.
struct LiquidGlassModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let interactive: Bool
    let tint: Color?
    let clear: Bool
    let shadowRadius: CGFloat
    let showOpticalRim: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.liquidGlassConfig) private var glassConfig

    private var effectiveClear: Bool {
        if clear { return true }
        return glassConfig.qualityMode == .clearOptical && tint == nil
    }

    private var frostedBoostOpacity: Double {
        guard glassConfig.qualityMode == .frostedSoft, !clear else { return 0.0 }
        return colorScheme == .dark ? 0.14 : 0.26
    }

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .background {
                    if frostedBoostOpacity > 0 {
                        shape
                            .fill(colorScheme == .dark ? Color(white: 0.14).opacity(frostedBoostOpacity) : Color.white.opacity(frostedBoostOpacity))
                            .allowsHitTesting(false)
                    }
                }
                .glassEffect(resolvedGlass, in: shape)
                .overlay {
                    if showOpticalRim {
                        LiquidGlassOpticalRimOverlay(
                            shape: shape,
                            isClear: effectiveClear,
                            tint: tint,
                            chromaticRim: glassConfig.powerSavingActive ? false : glassConfig.chromaticRim,
                            isDarkSurface: false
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
                )
                .overlay {
                    if showOpticalRim {
                        LiquidGlassOpticalRimOverlay(
                            shape: shape,
                            isClear: effectiveClear,
                            tint: tint,
                            chromaticRim: glassConfig.powerSavingActive ? false : glassConfig.chromaticRim,
                            isDarkSurface: false
                        )
                    }
                }
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.32 : 0.10), radius: effectiveShadowRadius, y: effectiveShadowRadius * 0.45)
        }
    }

    @available(iOS 26.0, *)
    private var resolvedGlass: Glass {
        var g: Glass = effectiveClear ? .clear : .regular
        if let tint {
            g = g.tint(tint)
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
        shadowRadius: CGFloat = 12,
        showOpticalRim: Bool = true
    ) -> some View {
        modifier(
            LiquidGlassModifier(
                shape: shape,
                interactive: interactive,
                tint: tint,
                clear: clear,
                shadowRadius: shadowRadius,
                showOpticalRim: showOpticalRim
            )
        )
    }

    func liquidGlassPill(interactive: Bool = true, tint: Color? = nil, clear: Bool = false) -> some View {
        liquidGlass(in: Capsule(), interactive: interactive, tint: tint, clear: clear, shadowRadius: 10)
    }

    func liquidGlassCircle(interactive: Bool = true, tint: Color? = nil, clear: Bool = false) -> some View {
        liquidGlass(in: Circle(), interactive: interactive, tint: tint, clear: clear, shadowRadius: 10)
    }

    func liquidGlassCard(cornerRadius: CGFloat = 28, interactive: Bool = false, tint: Color? = nil, clear: Bool = false) -> some View {
        liquidGlass(
            in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
            interactive: interactive,
            tint: tint,
            clear: clear,
            shadowRadius: 18
        )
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
                        isDarkSurface: true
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
                .shadow(color: .black.opacity(0.32), radius: shadowR, y: shadowR * 0.55)
        }
    }
}

extension View {
    func darkLiquidGlassCard(cornerRadius: CGFloat = 28) -> some View {
        modifier(DarkLiquidGlassCardModifier(cornerRadius: cornerRadius))
    }
}

// MARK: - Bilal `LIGHT` Internal Press Illumination Button Style

/// Reproduces bilalgursen/liquid-glass's `LIGHT` press illumination + gentle gel swell:
/// pressing illuminates the glass from within (`rise: 0.24s`), releasing lets the glow bloom and fade (`fade: 0.42s`).
/// Safe inside `ScrollView`, `Menu`, and multi-button toolbars (never blocks touch or scroll gestures).
struct LiquidGlassPressButtonStyle: ButtonStyle {
    let pressedScale: CGFloat
    let cornerRadius: CGFloat
    let glowTint: Color

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.liquidGlassConfig) private var glassConfig

    init(scale: CGFloat = 0.96, cornerRadius: CGFloat = 999, glowTint: Color = .white) {
        self.pressedScale = scale
        self.cornerRadius = cornerRadius
        self.glowTint = glowTint
    }

    func makeBody(configuration: Configuration) -> some View {
        let activePhysics = glassConfig.interactivePhysics && !reduceMotion
        let glowStrength: Double = colorScheme == .dark ? 0.18 : 0.30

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
                                endRadius: 80
                            )
                        )
                        .allowsHitTesting(false)
                        .animation(
                            configuration.isPressed ? InkMotion.glassLightRise : InkMotion.glassLightFade,
                            value: configuration.isPressed
                        )
                }
            }
            .scaleEffect(
                x: (configuration.isPressed && activePhysics) ? pressedScale : 1.0,
                y: (configuration.isPressed && activePhysics) ? max(0.92, pressedScale - 0.01) : 1.0
            )
            .opacity(configuration.isPressed ? 0.92 : 1.0)
            .animation(
                configuration.isPressed ? InkMotion.tactilePress : (activePhysics ? InkMotion.glassPress : InkMotion.tactilePress),
                value: configuration.isPressed
            )
    }
}

extension ButtonStyle where Self == LiquidGlassPressButtonStyle {
    static var liquidGlassPress: LiquidGlassPressButtonStyle { LiquidGlassPressButtonStyle() }

    static func liquidGlassPress(
        scale: CGFloat = 0.96,
        cornerRadius: CGFloat = 999,
        glowTint: Color = .white
    ) -> LiquidGlassPressButtonStyle {
        LiquidGlassPressButtonStyle(scale: scale, cornerRadius: cornerRadius, glowTint: glowTint)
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

    var body: some View {
        LiquidGlassTravellingTabs(
            items: items,
            selection: $selection,
            title: title,
            badgeCount: badgeCount,
            darkSurface: darkSurface,
            compact: compact
        )
    }
}
