import SwiftUI
import UIKit
import QuartzCore

// MARK: - 1. Travelling Optical Lens Segmented Control (`GlassTabs` + `GlassLens`)

private struct TravellingTabFrameKey: PreferenceKey {
    static var defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// Segmented control inspired by bilalgursen/liquid-glass `GlassTabs` + `GlassLens`:
/// - Tapping another segment swells the highlight into a clear optical lens as it travels, then settles with a brief flash.
/// - Dragging a finger horizontally grabs the swollen clear optical lens live across options with haptic detents.
/// - Strictly preserves intrinsic `HStack` height & width (never uses `.position(...)` inside an unconstrained `ZStack`).
struct LiquidGlassTravellingTabs<Item: Identifiable & Hashable>: View {
    let items: [Item]
    @Binding var selection: Item
    let title: (Item) -> String
    var badgeCount: ((Item) -> Int)? = nil
    var darkSurface: Bool = false
    var compact: Bool = false
    var embeddedInGlass: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.liquidGlassConfig) private var glassConfig

    @State private var spaceID: UUID = UUID()
    @State private var frames: [Int: CGRect] = [:]
    @State private var isDraggingLens: Bool = false
    @State private var didDragSwitch: Bool = false
    @State private var dragEndTimestamp: CFTimeInterval = 0
    @State private var dragCenterX: CGFloat? = nil
    @State private var isTravelling: Bool = false
    @State private var landingFlashOpacity: Double = 0.0
    @State private var travelTask: Task<Void, Never>? = nil
    @State private var flashTask: Task<Void, Never>? = nil
    @GestureState private var isGestureActive: Bool = false

    private var selectedIndex: Int {
        items.firstIndex(of: selection) ?? 0
    }

    private var lensActive: Bool {
        (isDraggingLens || isTravelling) && glassConfig.interactivePhysics && !reduceMotion
    }

    private var resolvedLensRect: CGRect? {
        guard let base = frames[selectedIndex] else { return nil }
        if isDraggingLens, let cx = dragCenterX {
            let minX = frames.values.map(\.minX).min() ?? base.minX
            let maxX = frames.values.map(\.maxX).max() ?? base.maxX
            let clampedCenter = min(max(cx, minX + base.width * 0.5), maxX - base.width * 0.5)
            return CGRect(
                x: clampedCenter - base.width * 0.5,
                y: base.minY,
                width: base.width,
                height: base.height
            )
        }
        return base
    }

    var body: some View {
        let darkLook = darkSurface || colorScheme == .dark
        let hPad: CGFloat = compact ? 11 : 16
        let vPad: CGFloat = compact ? 6 : 9
        let minH: CGFloat = compact ? 28 : 36

        HStack(spacing: 4) {
            ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                let isSelected = (selection == item)
                Button {
                    selectItem(at: idx, triggerTravelLens: true)
                } label: {
                    HStack(spacing: 4) {
                        Text(title(item))
                            .font((compact ? Font.caption : Font.subheadline).weight(.semibold))
                            .lineLimit(1)
                        if let count = badgeCount?(item), count > 0 {
                            Text("\(count)")
                                .font(.caption2.bold().monospacedDigit())
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.red.opacity(0.88), in: Capsule())
                                .foregroundStyle(.white)
                        }
                    }
                    .foregroundStyle(
                        isSelected
                            ? (darkLook ? Color.white : Color.accentColor)
                            : (darkLook ? Color.white.opacity(0.76) : Color.primary.opacity(0.80))
                    )
                    .padding(.horizontal, hPad)
                    .padding(.vertical, vPad)
                    .frame(minHeight: minH)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: TravellingTabFrameKey.self,
                            value: [idx: proxy.frame(in: .named(spaceID))]
                        )
                    }
                )
            }
        }
        .background(alignment: .topLeading) {
            // Travelling Optical Lens anchored inside background with `.offset` so the component NEVER expands beyond HStack's intrinsic size
            if let rect = resolvedLensRect {
                travellingLensPill(rect: rect, darkLook: darkLook)
            }
        }
        .coordinateSpace(name: spaceID)
        .padding(4)
        .background {
            if darkSurface {
                Capsule()
                    .fill(Color.white.opacity(0.10))
                    .overlay(
                        Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
                    )
            }
        }
        .modifier(TravellingTabsOuterGlassModifier(applyOuterGlass: !darkSurface, embeddedInGlass: embeddedInGlass))
        .onPreferenceChange(TravellingTabFrameKey.self) { updated in
            let pruned = updated.filter { $0.key >= 0 && $0.key < items.count }
            if frames != pruned {
                frames = pruned
            }
        }
        .onChange(of: items.count) { _, newCount in
            let pruned = frames.filter { $0.key >= 0 && $0.key < newCount }
            if frames != pruned {
                frames = pruned
            }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 10, coordinateSpace: .named(spaceID))
                .updating($isGestureActive) { _, state, _ in
                    state = true
                }
                .onChanged { value in
                    guard !items.isEmpty else { return }
                    let dx = abs(value.translation.width)
                    let dy = abs(value.translation.height)
                    if !isDraggingLens {
                        // Directional arbitration: only hijack as lens drag for deliberate horizontal swipes
                        guard dx > 12 && dx > dy * 1.5 else { return }
                        didDragSwitch = false
                        withAnimation(InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion)) {
                            isDraggingLens = true
                        }
                    }
                    dragCenterX = value.location.x
                    if let hitIndex = nearestItemIndex(forX: value.location.x),
                       hitIndex < items.count,
                       items[hitIndex] != selection {
                        didDragSwitch = true
                        UISelectionFeedbackGenerator().selectionChanged()
                        withAnimation(InkMotion.adaptive(InkMotion.glassSlide, reduceMotion: reduceMotion)) {
                            selection = items[hitIndex]
                        }
                    }
                }
                .onEnded { value in
                    guard isDraggingLens else { return }
                    if let hitIndex = nearestItemIndex(forX: value.location.x),
                       hitIndex < items.count,
                       items[hitIndex] != selection {
                        didDragSwitch = true
                        selection = items[hitIndex]
                    }
                    dragEndTimestamp = CACurrentMediaTime()
                    withAnimation(InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion)) {
                        isDraggingLens = false
                        dragCenterX = nil
                    }
                    triggerLandingFlash()
                    didDragSwitch = false
                }
        )
        .onChange(of: isGestureActive) { _, active in
            if !active && (isDraggingLens || dragCenterX != nil) {
                dragEndTimestamp = CACurrentMediaTime()
                withAnimation(InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion)) {
                    isDraggingLens = false
                    dragCenterX = nil
                }
                didDragSwitch = false
            }
        }
        .onDisappear {
            travelTask?.cancel()
            travelTask = nil
            flashTask?.cancel()
            flashTask = nil
            isDraggingLens = false
            didDragSwitch = false
            dragCenterX = nil
            isTravelling = false
            landingFlashOpacity = 0.0
        }
    }

    @ViewBuilder
    private func travellingLensPill(rect: CGRect, darkLook: Bool) -> some View {
        let swellW: CGFloat = lensActive ? rect.width * 1.07 : rect.width
        let swellH: CGFloat = lensActive ? rect.height * 1.20 : rect.height
        // Coordinate space sits directly on the inner HStack: zero magic padding offset needed
        let offsetX = rect.minX - (swellW - rect.width) * 0.5
        let offsetY = rect.minY - (swellH - rect.height) * 0.5

        ZStack {
            if lensActive {
                // High-transparency optical glass lens (no nested `.glassEffect` inside outer track)
                Capsule()
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: Color.white.opacity(darkLook ? 0.24 : 0.56), location: 0.0),
                                .init(color: Color.white.opacity(darkLook ? 0.08 : 0.22), location: 0.45),
                                .init(color: Color.white.opacity(darkLook ? 0.14 : 0.34), location: 1.0)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        Capsule()
                            .fill(
                                RadialGradient(
                                    colors: [
                                        Color.white.opacity(darkLook ? 0.22 : 0.46),
                                        Color.clear
                                    ],
                                    center: .center,
                                    startRadius: 2,
                                    endRadius: max(swellW, swellH) * 0.65
                                )
                            )
                    )
                    .overlay {
                        LiquidGlassOpticalRimOverlay(
                            shape: Capsule(),
                            isClear: true,
                            tint: nil,
                            chromaticRim: glassConfig.chromaticRim,
                            isDarkSurface: darkLook,
                            nativeGlassMode: false
                        )
                    }
                    .shadow(color: Color.black.opacity(darkLook ? 0.28 : 0.12), radius: 8, y: 3)
            } else {
                // Crisp luminous crystal resting pill over tinted recessed glass track
                Capsule()
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(
                                    color: darkSurface
                                        ? Color.white.opacity(0.30)
                                        : (darkLook ? Color.white.opacity(0.26) : Color.white.opacity(0.98)),
                                    location: 0.0
                                ),
                                .init(
                                    color: darkSurface
                                        ? Color.white.opacity(0.18)
                                        : (darkLook ? Color.white.opacity(0.16) : Color(red: 0.95, green: 0.97, blue: 1.0).opacity(0.92)),
                                    location: 1.0
                                )
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        Capsule()
                            .inset(by: 1.0)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(darkLook ? 0.28 : 0.72),
                                        Color.clear
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.75
                            )
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(darkLook ? 0.48 : 1.0),
                                        Color.black.opacity(darkLook ? 0.22 : 0.05),
                                        Color.white.opacity(darkLook ? 0.14 : 0.45)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.95
                            )
                    )
                    .shadow(color: Color.black.opacity(darkLook ? 0.22 : 0.05), radius: 2, y: 1)
                    .shadow(color: Color.black.opacity(darkLook ? 0.30 : 0.11), radius: 6, y: 2.5)
            }

            // Brief `GLOW_BRIEF` luminous landing flash
            if landingFlashOpacity > 0.01 {
                Capsule()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color.white.opacity(landingFlashOpacity),
                                Color.clear
                            ],
                            center: .center,
                            startRadius: 2,
                            endRadius: max(swellW, swellH) * 0.7
                        )
                    )
            }
        }
        .frame(width: swellW, height: swellH)
        .offset(x: offsetX, y: offsetY)
        .allowsHitTesting(false)
        .animation(
            isDraggingLens
                ? .interactiveSpring(response: 0.14, dampingFraction: 0.88)
                : InkMotion.adaptive(InkMotion.glassSlide, reduceMotion: reduceMotion),
            value: rect
        )
        .animation(InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion), value: lensActive)
    }

    private func nearestItemIndex(forX x: CGFloat) -> Int? {
        frames.min(by: { abs($0.value.midX - x) < abs($1.value.midX - x) })?.key
    }

    private func selectItem(at idx: Int, triggerTravelLens: Bool) {
        guard !isDraggingLens && !didDragSwitch && (CACurrentMediaTime() - dragEndTimestamp) > 0.14 else { return }
        guard idx < items.count else { return }
        let target = items[idx]
        guard target != selection else { return }

        UISelectionFeedbackGenerator().selectionChanged()
        travelTask?.cancel()

        if triggerTravelLens && glassConfig.interactivePhysics && !reduceMotion {
            withAnimation(InkMotion.glassPress) {
                isTravelling = true
            }
            withAnimation(InkMotion.glassSlide) {
                selection = target
            }
            travelTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 240_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(InkMotion.glassPress) {
                    isTravelling = false
                }
                triggerLandingFlash()
            }
        } else {
            withAnimation(InkMotion.adaptive(InkMotion.segment, reduceMotion: reduceMotion)) {
                selection = target
            }
        }
    }

    private func triggerLandingFlash() {
        guard glassConfig.interactivePhysics && !reduceMotion else { return }
        flashTask?.cancel()
        withAnimation(.easeOut(duration: 0.07)) {
            landingFlashOpacity = 0.42
        }
        flashTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 75_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(InkMotion.glassBriefFlash) {
                landingFlashOpacity = 0.0
            }
        }
    }
}

private struct TravellingTabsOuterGlassModifier: ViewModifier {
    let applyOuterGlass: Bool
    let embeddedInGlass: Bool
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if applyOuterGlass {
            if embeddedInGlass {
                let dark = colorScheme == .dark
                content
                    .background(
                        Capsule()
                            .fill(Color.primary.opacity(dark ? 0.12 : 0.065))
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                dark ? Color.white.opacity(0.16) : Color.black.opacity(0.09),
                                lineWidth: 0.65
                            )
                            .allowsHitTesting(false)
                    )
            } else {
                // Tinted recessed glass track so the active pill pops crisply over plain panels.
                // Container holding multiple Buttons MUST use interactive: false.
                content
                    .background(
                        Capsule()
                            .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.055))
                    )
                    .liquidGlassPill(
                        interactive: false,
                        tint: colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.035),
                        material: .tinted
                    )
            }
        } else {
            content
        }
    }
}

// MARK: - 2. Expanding Refracting Lens Slider (`RangeSlider`)

/// Liquid Glass range slider modeled after bilalgursen/liquid-glass `RangeSlider`:
/// - At rest: sleek frosted white pill thumb on a recessed glass track.
/// - While held & dragged: swells into a crystal-clear optical magnifying lens (`52×32pt`)
///   so the colored track refracts through the glass, with velocity-driven squash & stretch!
struct LiquidGlassSlider: View {
    @Binding var value: CGFloat
    let range: ClosedRange<CGFloat>
    var step: CGFloat = 0
    var tint: Color = .accentColor
    var trackHeight: CGFloat = 10
    var onEditingChanged: ((Bool) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.liquidGlassConfig) private var glassConfig

    @State private var isDragging: Bool = false
    @State private var yieldedToScroll: Bool = false
    @State private var velocityX: CGFloat = 0
    @State private var lastDragX: CGFloat? = nil
    @State private var lastDragTime: TimeInterval = 0
    @State private var hitBoundaryHaptic: Bool = false
    @State private var hapticGenerator = UIImpactFeedbackGenerator(style: .light)
    @GestureState private var isGestureActive: Bool = false

    private var normalized: CGFloat {
        let span = max(range.upperBound - range.lowerBound, 0.0001)
        return min(1, max(0, (value - range.lowerBound) / span))
    }

    init(
        value: Binding<CGFloat>,
        in range: ClosedRange<CGFloat>,
        step: CGFloat = 0,
        tint: Color = .accentColor,
        trackHeight: CGFloat = 10,
        onEditingChanged: ((Bool) -> Void)? = nil
    ) {
        self._value = value
        self.range = range
        self.step = step
        self.tint = tint
        self.trackHeight = trackHeight
        self.onEditingChanged = onEditingChanged
    }

    init(
        value: Binding<Double>,
        in range: ClosedRange<Double>,
        step: Double = 0,
        tint: Color = .accentColor,
        trackHeight: CGFloat = 10,
        onEditingChanged: ((Bool) -> Void)? = nil
    ) {
        self._value = Binding<CGFloat>(
            get: { CGFloat(value.wrappedValue) },
            set: { value.wrappedValue = Double($0) }
        )
        self.range = CGFloat(range.lowerBound)...CGFloat(range.upperBound)
        self.step = CGFloat(step)
        self.tint = tint
        self.trackHeight = trackHeight
        self.onEditingChanged = onEditingChanged
    }

    var body: some View {
        let activeLens = isDragging && glassConfig.interactivePhysics && !reduceMotion
        let restW: CGFloat = 32
        let restH: CGFloat = 22
        let lensW: CGFloat = 52
        let lensH: CGFloat = 32
        let thumbW = activeLens ? lensW : restW
        let thumbH = activeLens ? lensH : restH
        let stretch = activeLens ? InkPhysics.lensVelocityStretch(velocityX: velocityX) : (scaleX: 1.0, scaleY: 1.0)

        GeometryReader { geo in
            let trackWidth = max(geo.size.width, 40)
            let travelMin = restW * 0.5
            let travelMax = max(travelMin, trackWidth - restW * 0.5)
            let thumbCenterX = travelMin + normalized * (travelMax - travelMin)
            let visualMinX = activeLens ? max(travelMin, lensW * 0.5 - 6) : travelMin
            let visualMaxX = activeLens ? max(visualMinX, min(travelMax, trackWidth - lensW * 0.5 + 6)) : travelMax
            let visualThumbCenterX = min(max(thumbCenterX, visualMinX), visualMaxX)
            let fillWidth = max(trackHeight, min(trackWidth, thumbCenterX + (activeLens ? 2 : 0)))

            ZStack(alignment: .leading) {
                // Recessed Glass Track
                Capsule()
                    .fill(colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10))
                    .frame(height: trackHeight)
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.12 : 0.45), lineWidth: 0.6)
                    )

                // Vivid Accent Track Fill (visible straight through the clear glass lens when held!)
                Capsule()
                    .fill(tint.gradient)
                    .frame(width: fillWidth, height: trackHeight)
                    .overlay(
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.32), Color.clear],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                    )

                // Morphing Frosted Pill <-> Swollen Crystal-Clear Optical Lens Thumb
                sliderThumb(
                    activeLens: activeLens,
                    width: thumbW,
                    height: thumbH,
                    scaleX: stretch.scaleX,
                    scaleY: stretch.scaleY
                )
                .position(x: visualThumbCenterX, y: geo.size.height * 0.5)
            }
            .frame(height: geo.size.height)
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .updating($isGestureActive) { _, state, _ in
                        state = true
                    }
                    .onChanged { drag in
                        guard !yieldedToScroll else { return }
                        let now = CACurrentMediaTime()
                        let dx = abs(drag.translation.width)
                        let dy = abs(drag.translation.height)
                        if !isDragging {
                            // Pending arbitration: yield vertical drags cleanly BEFORE mutating value!
                            if dy > 6 && dy > dx * 1.2 {
                                yieldedToScroll = true
                                return
                            }
                            guard dx > 4 && dx >= dy else { return }
                            hapticGenerator.prepare()
                            withAnimation(InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion)) {
                                isDragging = true
                            }
                            onEditingChanged?(true)
                            hapticGenerator.impactOccurred(intensity: 0.45)
                        }
                        if let prevX = lastDragX {
                            let dt = max(now - lastDragTime, 0.008)
                            let instantV = (drag.location.x - prevX) / CGFloat(dt)
                            velocityX = velocityX * 0.55 + instantV * 0.45
                        }
                        lastDragX = drag.location.x
                        lastDragTime = now

                        let frac = min(1, max(0, (drag.location.x - travelMin) / max(travelMax - travelMin, 1)))
                        updateValue(forFraction: frac)
                    }
                    .onEnded { drag in
                        let totalMove = hypot(drag.translation.width, drag.translation.height)
                        if !isDragging && !yieldedToScroll && totalMove < 6 {
                            // Clean tap-to-jump without interfering with ScrollView vertical drags
                            let frac = min(1, max(0, (drag.location.x - travelMin) / max(travelMax - travelMin, 1)))
                            onEditingChanged?(true)
                            hapticGenerator.impactOccurred(intensity: 0.42)
                            updateValue(forFraction: frac)
                            onEditingChanged?(false)
                        }
                        yieldedToScroll = false
                        guard isDragging else { return }
                        resetSliderGesture()
                    }
            )
            .onChange(of: isGestureActive) { _, active in
                if !active {
                    yieldedToScroll = false
                    if isDragging {
                        resetSliderGesture()
                    }
                }
            }
        }
        .frame(height: 36)
        .onDisappear {
            if isDragging {
                resetSliderGesture()
            } else {
                velocityX = 0
                lastDragX = nil
                hitBoundaryHaptic = false
            }
        }
        .accessibilityElement()
        .accessibilityValue("\(Int((normalized * 100).rounded()))%")
        .accessibilityAdjustableAction { direction in
            let delta = step > 0 ? step : (range.upperBound - range.lowerBound) * 0.05
            switch direction {
            case .increment:
                value = min(range.upperBound, value + delta)
            case .decrement:
                value = max(range.lowerBound, value - delta)
            @unknown default:
                break
            }
        }
    }

    private func resetSliderGesture() {
        withAnimation(InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion)) {
            isDragging = false
            velocityX = 0
        }
        lastDragX = nil
        hitBoundaryHaptic = false
        onEditingChanged?(false)
    }

    @ViewBuilder
    private func sliderThumb(
        activeLens: Bool,
        width: CGFloat,
        height: CGFloat,
        scaleX: CGFloat,
        scaleY: CGFloat
    ) -> some View {
        ZStack {
            if activeLens {
                // Crystal-clear magnifying optical glass lens while dragging (zero nested `.glassEffect` double-blur!)
                Capsule()
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: Color.white.opacity(colorScheme == .dark ? 0.22 : 0.44), location: 0.0),
                                .init(color: Color.white.opacity(colorScheme == .dark ? 0.06 : 0.12), location: 0.48),
                                .init(color: Color.white.opacity(colorScheme == .dark ? 0.14 : 0.26), location: 1.0)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        Capsule()
                            .fill(
                                RadialGradient(
                                    colors: [
                                        Color.white.opacity(colorScheme == .dark ? 0.16 : 0.30),
                                        Color.clear
                                    ],
                                    center: .center,
                                    startRadius: 1,
                                    endRadius: width * 0.55
                                )
                            )
                    )
                    .overlay {
                        LiquidGlassOpticalRimOverlay(
                            shape: Capsule(),
                            isClear: true,
                            tint: nil,
                            chromaticRim: glassConfig.chromaticRim,
                            isDarkSurface: colorScheme == .dark,
                            nativeGlassMode: false
                        )
                    }
                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.32 : 0.14), radius: 10, y: 4)
            } else {
                // Crisp frosted white pill at rest (matches bilalgursen/liquid-glass resting thumb)
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white,
                                Color(red: 0.93, green: 0.94, blue: 0.96)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white, Color.black.opacity(0.08)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.8
                            )
                    )
                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.42 : 0.18), radius: 5, y: 2.5)
            }
        }
        .frame(width: width, height: height)
        .scaleEffect(x: scaleX, y: scaleY)
        .animation(InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion), value: activeLens)
    }

    private func updateValue(forFraction frac: CGFloat) {
        var next = range.lowerBound + frac * (range.upperBound - range.lowerBound)
        if step > 0 {
            next = (next / step).rounded() * step
        }
        next = min(range.upperBound, max(range.lowerBound, next))
        if (next == range.lowerBound || next == range.upperBound) && !hitBoundaryHaptic {
            hitBoundaryHaptic = true
            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
        } else if next > range.lowerBound && next < range.upperBound {
            hitBoundaryHaptic = false
        }
        value = next
    }
}

// MARK: - 3. Clear-Lens Crossing Toggle (`Switch`)

/// Liquid Glass Switch inspired by bilalgursen/liquid-glass `Switch`:
/// - At rest: glossy frosted white pill knob inside an accent/neutral recessed track.
/// - While tapped, held, dragged, or crossing the track: the knob swells into clear refracting
///   optical glass (`38×28pt`) so the track color shines and bends directly through the glass droplet!
struct LiquidGlassSwitch: View {
    @Binding var isOn: Bool
    var tint: Color = Color(red: 0.20, green: 0.78, blue: 0.35)
    var compact: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.liquidGlassConfig) private var glassConfig

    @State private var isPressed: Bool = false
    @State private var isCrossing: Bool = false
    @State private var isHorizontalDragging: Bool = false
    @State private var didHandleDrag: Bool = false
    @State private var dragProgress: CGFloat? = nil
    @State private var crossingTask: Task<Void, Never>? = nil
    @GestureState private var isGestureActive: Bool = false

    private var trackW: CGFloat { compact ? 48 : 56 }
    private var trackH: CGFloat { compact ? 27 : 31 }
    private var restKnobW: CGFloat { compact ? 25 : 29 }
    private var restKnobH: CGFloat { compact ? 21 : 25 }
    private var pad: CGFloat { (trackH - restKnobH) * 0.5 }
    private var travel: CGFloat { trackW - restKnobW - pad * 2 }

    private var currentProgress: CGFloat {
        dragProgress ?? (isOn ? 1.0 : 0.0)
    }

    private var lensClearActive: Bool {
        (isPressed || isCrossing || dragProgress != nil) && glassConfig.interactivePhysics && !reduceMotion
    }

    var body: some View {
        let knobW = lensClearActive ? restKnobW * 1.32 : restKnobW
        let knobH = lensClearActive ? restKnobH * 1.24 : restKnobH
        let knobCenterX = pad + restKnobW * 0.5 + currentProgress * travel

        ZStack(alignment: .leading) {
            // Recessed Track
            Capsule()
                .fill(colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.12))
                .overlay(
                    Capsule()
                        .fill(tint.gradient)
                        .opacity(Double(min(1, max(0, currentProgress))))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.14 : 0.42), lineWidth: 0.7)
                )
                .frame(width: trackW, height: trackH)

            // Morphing Frosted Knob <-> Clear Optical Lens Droplet (zero nested `.glassEffect` blur)
            ZStack {
                if lensClearActive {
                    Capsule()
                        .fill(
                            LinearGradient(
                                stops: [
                                    .init(color: Color.white.opacity(colorScheme == .dark ? 0.24 : 0.48), location: 0.0),
                                    .init(color: Color.white.opacity(colorScheme == .dark ? 0.06 : 0.12), location: 0.5),
                                    .init(color: Color.white.opacity(colorScheme == .dark ? 0.16 : 0.28), location: 1.0)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(
                            Capsule()
                                .fill(
                                    RadialGradient(
                                        colors: [Color.white.opacity(0.28), Color.clear],
                                        center: .center,
                                        startRadius: 1,
                                        endRadius: knobW * 0.55
                                    )
                                )
                        )
                        .overlay {
                            LiquidGlassOpticalRimOverlay(
                                shape: Capsule(),
                                isClear: true,
                                tint: nil,
                                chromaticRim: glassConfig.chromaticRim,
                                isDarkSurface: colorScheme == .dark,
                                nativeGlassMode: false
                            )
                        }
                        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.14), radius: 7, y: 2.5)
                } else {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [Color.white, Color(red: 0.94, green: 0.95, blue: 0.97)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(Color.white.opacity(0.85), lineWidth: 0.7)
                        )
                        .shadow(color: Color.black.opacity(0.22), radius: 3.5, y: 1.5)
                }
            }
            .frame(width: knobW, height: knobH)
            .position(x: knobCenterX, y: trackH * 0.5)
            .allowsHitTesting(false)
            .animation(
                dragProgress != nil
                    ? .interactiveSpring(response: 0.12, dampingFraction: 0.92)
                    : InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion),
                value: knobCenterX
            )
            .animation(InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion), value: lensClearActive)
        }
        .frame(width: trackW, height: trackH)
        .contentShape(Rectangle().inset(by: -6))
        .onTapGesture {
            guard !didHandleDrag && !isHorizontalDragging else { return }
            toggleSwitch()
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 10)
                .updating($isGestureActive) { _, state, _ in
                    state = true
                }
                .onChanged { drag in
                    let dx = drag.translation.width
                    let dy = drag.translation.height
                    if !isHorizontalDragging {
                        // Directional arbitration: never hijack vertical ScrollView scrolling!
                        guard abs(dx) > 8 && abs(dx) > abs(dy) * 1.35 else { return }
                        isHorizontalDragging = true
                        withAnimation(InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion)) {
                            isPressed = true
                        }
                    }
                    let start: CGFloat = isOn ? 1.0 : 0.0
                    dragProgress = min(1.0, max(0.0, start + dx / max(travel, 1)))
                }
                .onEnded { drag in
                    guard isHorizontalDragging else { return }
                    let dx = drag.translation.width
                    let predictedDx = drag.predictedEndTranslation.width
                    let nextValue: Bool
                    if abs(predictedDx - dx) > 18 {
                        nextValue = (predictedDx - dx) > 0
                    } else {
                        nextValue = (dragProgress ?? (isOn ? 1 : 0)) > 0.5
                    }

                    let changed = (nextValue != isOn)
                    isHorizontalDragging = false
                    didHandleDrag = true
                    dragProgress = nil

                    if changed {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.65)
                        triggerCrossingLens()
                    }
                    withAnimation(InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion)) {
                        isOn = nextValue
                        isPressed = false
                    }
                    DispatchQueue.main.async {
                        didHandleDrag = false
                    }
                }
        )
        .onChange(of: isGestureActive) { _, active in
            if !active && (isPressed || isHorizontalDragging || dragProgress != nil) {
                isHorizontalDragging = false
                withAnimation(InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion)) {
                    isPressed = false
                    dragProgress = nil
                }
                DispatchQueue.main.async {
                    didHandleDrag = false
                }
            }
        }
        .accessibilityElement()
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(isOn ? "已开启" : "已关闭")
        .onChange(of: isOn) { _, _ in
            // Play crossing lens animation even when toggled via external row tap
            if !didHandleDrag && !isHorizontalDragging && !isCrossing {
                triggerCrossingLens()
            }
        }
        .onDisappear {
            crossingTask?.cancel()
            isPressed = false
            isHorizontalDragging = false
            didHandleDrag = false
            dragProgress = nil
            isCrossing = false
        }
    }

    private func toggleSwitch() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.65)
        triggerCrossingLens()
        withAnimation(InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion)) {
            isOn.toggle()
        }
    }

    private func triggerCrossingLens() {
        guard glassConfig.interactivePhysics && !reduceMotion else { return }
        crossingTask?.cancel()
        withAnimation(InkMotion.glassPress) {
            isCrossing = true
        }
        crossingTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 210_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(InkMotion.glassPress) {
                isCrossing = false
            }
        }
    }
}

// MARK: - 4. Deliberate Slide-to-Confirm Track (`GlassSlideToConfirm`)

/// Deliberate slide-to-confirm Liquid Glass control inspired by bilalgursen/liquid-glass `GlassSlideToConfirm`:
/// prevents accidental taps on destructive or heavy actions (clear cache, empty trash, clear ink).
struct LiquidGlassSlideToConfirm: View {
    let title: String
    var successTitle: String = "已完成"
    var icon: String = "chevron.right.2"
    var tint: Color = .red
    var isBusy: Bool = false
    var shimmerActive: Bool = true
    let onConfirm: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.liquidGlassConfig) private var glassConfig

    @State private var progress: CGFloat = 0
    @State private var isDragging: Bool = false
    @State private var isCompleted: Bool = false
    @State private var crossedThresholdHaptic: Bool = false
    @State private var completionGlow: Double = 0
    @State private var resetTask: Task<Void, Never>? = nil
    @GestureState private var isGestureActive: Bool = false

    private let trackHeight: CGFloat = 50
    private let thumbRestW: CGFloat = 50
    private let thumbRestH: CGFloat = 42

    var body: some View {
        let activeLens = isDragging && glassConfig.interactivePhysics && !reduceMotion
        let thumbW: CGFloat = activeLens ? 62 : thumbRestW
        let thumbH: CGFloat = activeLens ? 46 : thumbRestH

        GeometryReader { geo in
            let w = max(geo.size.width, 160)
            let inset: CGFloat = 4
            let maxTravel = max(w - thumbRestW - inset * 2, 1)
            let currentCenterX = inset + thumbRestW * 0.5 + progress * maxTravel
            let fillW = min(w, max(trackHeight, currentCenterX + thumbRestW * 0.5))

            ZStack(alignment: .leading) {
                // Recessed Frosted Track with Metal Optical Caustic Shimmer Cue
                Capsule()
                    .fill(colorScheme == .dark ? Color.white.opacity(0.085) : Color.black.opacity(0.055))
                    .overlay {
                        LiquidGlassShimmerBand(
                            shape: Capsule(),
                            duration: 2.9,
                            strength: colorScheme == .dark ? 0.20 : 0.26,
                            active: shimmerActive && !isDragging && !isCompleted && !isBusy
                        )
                        .clipShape(Capsule())
                    }
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(colorScheme == .dark ? 0.26 : 0.78),
                                        Color.black.opacity(colorScheme == .dark ? 0.32 : 0.09)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.95
                            )
                    )

                // Expanding Tinted Liquid Glass Wake
                if progress > 0.01 || isCompleted {
                    Capsule()
                        .fill(tint.opacity(isCompleted ? 0.88 : (0.28 + 0.52 * Double(progress))))
                        .frame(width: isCompleted ? w : fillW, height: trackHeight)
                        .animation(isDragging ? nil : InkMotion.glassPress, value: isCompleted)
                }

                // Centered Prompt / Completion Label
                HStack(spacing: 6) {
                    if isCompleted {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                        Text(successTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                    } else {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(progress > 0.55 ? Color.white : Color.primary.opacity(0.76))
                            .opacity(max(0.25, 1.0 - Double(progress) * 0.65))
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.leading, isCompleted ? 0 : 24)
                .allowsHitTesting(false)

                // Luminous Completion Flash (`GLOW_BRIEF`)
                if completionGlow > 0.01 {
                    Capsule()
                        .fill(
                            RadialGradient(
                                colors: [Color.white.opacity(completionGlow), Color.clear],
                                center: .center,
                                startRadius: 4,
                                endRadius: w * 0.65
                            )
                        )
                        .allowsHitTesting(false)
                }

                // Sliding Refracting Glass Droplet Thumb (pure optical glass lens to avoid `.glassEffect` churn during drag)
                if !isCompleted {
                    ZStack {
                        if activeLens {
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        stops: [
                                            .init(color: tint.opacity(0.45), location: 0.0),
                                            .init(color: Color.white.opacity(colorScheme == .dark ? 0.16 : 0.34), location: 0.5),
                                            .init(color: tint.opacity(0.32), location: 1.0)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .overlay {
                                    LiquidGlassOpticalRimOverlay(
                                        shape: Capsule(),
                                        isClear: true,
                                        tint: tint,
                                        chromaticRim: glassConfig.chromaticRim,
                                        isDarkSurface: colorScheme == .dark,
                                        nativeGlassMode: false
                                    )
                                }
                                .shadow(color: tint.opacity(0.28), radius: 10, y: 3)
                        } else {
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [Color.white, Color(red: 0.93, green: 0.94, blue: 0.97)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.9), lineWidth: 0.8))
                                .shadow(color: Color.black.opacity(0.18), radius: 5, y: 2)
                        }

                        Image(systemName: icon)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(activeLens ? Color.white : tint)
                    }
                    .frame(width: thumbW, height: thumbH)
                    .position(x: currentCenterX, y: trackHeight * 0.5)
                    .animation(InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion), value: activeLens)
                }
            }
            .frame(height: trackHeight)
            .contentShape(Capsule())
            .simultaneousGesture(
                DragGesture(minimumDistance: 6)
                    .updating($isGestureActive) { _, state, _ in
                        state = true
                    }
                    .onChanged { drag in
                        guard !isCompleted && !isBusy else { return }
                        if !isDragging {
                            // Require drag to originate near the left thumb and move predominantly horizontally
                            guard drag.startLocation.x <= thumbRestW + 32 else { return }
                            let dx = drag.translation.width
                            let dy = abs(drag.translation.height)
                            guard dx > 6 && dx > dy * 1.25 else { return }
                            crossedThresholdHaptic = false
                            withAnimation(InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion)) {
                                isDragging = true
                            }
                            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.5)
                        }
                        let raw = drag.translation.width / maxTravel
                        let clamped = min(1.0, max(0.0, raw))
                        if clamped >= 0.82 && !crossedThresholdHaptic {
                            crossedThresholdHaptic = true
                            UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.85)
                        } else if clamped < 0.72 && crossedThresholdHaptic {
                            crossedThresholdHaptic = false
                        }
                        progress = clamped
                    }
                    .onEnded { _ in
                        guard !isCompleted && !isBusy, isDragging else { return }
                        crossedThresholdHaptic = false
                        if progress >= 0.82 {
                            triggerConfirmAction()
                        } else {
                            withAnimation(InkMotion.adaptive(InkMotion.glassGelRelease, reduceMotion: reduceMotion)) {
                                isDragging = false
                                progress = 0.0
                            }
                        }
                    }
            )
            .onChange(of: isGestureActive) { _, active in
                if !active && isDragging && !isCompleted {
                    crossedThresholdHaptic = false
                    withAnimation(InkMotion.adaptive(InkMotion.glassGelRelease, reduceMotion: reduceMotion)) {
                        isDragging = false
                        progress = 0.0
                    }
                }
            }
            .onChange(of: isBusy) { _, busy in
                if !busy && isCompleted && resetTask == nil {
                    withAnimation(InkMotion.adaptive(InkMotion.glassGelRelease, reduceMotion: reduceMotion)) {
                        isCompleted = false
                        progress = 0.0
                    }
                }
            }
        }
        .frame(height: trackHeight)
        .accessibilityElement()
        .accessibilityLabel(title)
        .accessibilityValue(isCompleted ? successTitle : "滑动确认")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            guard !isCompleted else { return }
            triggerConfirmAction()
        }
        .onDisappear {
            resetTask?.cancel()
            resetTask = nil
            isDragging = false
            isCompleted = false
            progress = 0
            completionGlow = 0
        }
    }

    private func triggerConfirmAction() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        withAnimation(InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion)) {
            progress = 1.0
            isDragging = false
            isCompleted = true
            completionGlow = 0.55
        }
        onConfirm()
        resetTask?.cancel()
        resetTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 140_000_000)
            withAnimation(InkMotion.glassLightFade) {
                completionGlow = 0.0
            }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            resetTask = nil
            guard !isBusy else { return }
            withAnimation(InkMotion.adaptive(InkMotion.glassGelRelease, reduceMotion: reduceMotion)) {
                isCompleted = false
                progress = 0.0
            }
        }
    }
}

// MARK: - 5. Arriving Liquid Glass Toast Pill (`GlassToaster`)

/// Frosted Liquid Glass notification pill with luminous icon halo and optional swipe-up dismiss.
struct LiquidGlassToastPill: View {
    let icon: String
    let message: String
    var tint: Color = .accentColor
    var isLoading: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 10) {
            if isLoading {
                ProgressView()
                    .controlSize(.small)
                    .tint(tint)
                    .frame(width: 24, height: 24)
            } else {
                LiquidGlassIconBadge(
                    systemName: icon,
                    tint: tint,
                    size: 24,
                    iconScale: 0.50,
                    cornerRadius: 12
                )
            }

            Text(message)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
        }
        .padding(.leading, 10)
        .padding(.trailing, 16)
        .padding(.vertical, 8)
        .liquidGlassPill(interactive: false)
    }
}

// MARK: - 6. Shared Single-Body Button Group (`GlassButtonGroup` — "Share" Verb)

private struct GlassButtonGroupPressKey: EnvironmentKey {
    static let defaultValue: ((Bool) -> Void)? = nil
}

private extension EnvironmentValues {
    var glassButtonGroupPressHandler: ((Bool) -> Void)? {
        get { self[GlassButtonGroupPressKey.self] }
        set { self[GlassButtonGroupPressKey.self] = newValue }
    }
}

/// Hairline separator for placing inside a `LiquidGlassButtonGroup` (never nests glass-on-glass).
struct LiquidGlassButtonGroupSeparator: View {
    var vertical: Bool = true
    var length: CGFloat = 20

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle()
            .fill(colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.10))
            .frame(
                width: vertical ? 0.75 : length,
                height: vertical ? length : 0.75
            )
            .allowsHitTesting(false)
    }
}

/// Interior button style for items placed inside `LiquidGlassButtonGroup`:
/// illuminates gently inside the shared body and notifies the enclosing glass body to swell subtly.
struct LiquidGlassButtonGroupItemStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.glassButtonGroupPressHandler) private var pressHandler

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                Capsule()
                    .fill(
                        configuration.isPressed
                            ? (colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.07))
                            : Color.clear
                    )
            )
            .onChange(of: configuration.isPressed) { _, pressed in
                pressHandler?(pressed)
            }
    }
}

extension ButtonStyle where Self == LiquidGlassButtonGroupItemStyle {
    static var liquidGlassGroupItem: LiquidGlassButtonGroupItemStyle { LiquidGlassButtonGroupItemStyle() }
}

/// Unified single body of Liquid Glass (`GlassButtonGroup` — "Share" verb) holding plain interior items
/// separated by `LiquidGlassButtonGroupSeparator`, with gentle whole-body swell on press — never nesting glass-on-glass!
struct LiquidGlassButtonGroup<Content: View>: View {
    var size: LiquidGlassControlSize = .md
    var material: LiquidGlassMaterialMode = .clear
    var cornerRadius: CGFloat? = nil
    var tint: Color? = nil
    var spacing: CGFloat = 2
    @ViewBuilder let content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.liquidGlassConfig) private var glassConfig

    @State private var pressedCount: Int = 0

    private var isAnyItemPressed: Bool { pressedCount > 0 }

    var body: some View {
        let activePhysics = glassConfig.interactivePhysics && !reduceMotion
        let bodyContent = HStack(spacing: spacing) {
            content()
        }
        .padding(.horizontal, 4)
        .frame(minHeight: size.height)
        .environment(\.glassButtonGroupPressHandler) { pressed in
            if pressed {
                pressedCount += 1
            } else {
                pressedCount = max(0, pressedCount - 1)
            }
        }

        Group {
            if let cornerRadius {
                bodyContent
                    .liquidGlassCard(
                        cornerRadius: cornerRadius,
                        interactive: false,
                        tint: tint,
                        material: material
                    )
            } else {
                bodyContent
                    .liquidGlassPill(
                        interactive: false,
                        tint: tint,
                        material: material
                    )
            }
        }
        .scaleEffect((isAnyItemPressed && activePhysics) ? 1.022 : 1.0)
        .animation(InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion), value: isAnyItemPressed)
        .onDisappear {
            pressedCount = 0
        }
    }
}

// MARK: - 7. Merging Async Action Button (`GlassActionButton` — "Merge" Verb)

/// Async Liquid Glass action button (`GlassActionButton` — "Merge" verb):
/// transitions `idle -> pending -> success ✓`, smoothly melting its trailing circular icon droplet
/// into the glass pill body during execution, flashing on completion, and resetting cleanly.
struct LiquidGlassActionButton: View {
    enum Phase: Equatable {
        case idle
        case pending
        case success
    }

    let title: String
    var pendingTitle: String? = nil
    var successTitle: String = "已完成"
    let icon: String
    var size: LiquidGlassControlSize = .md
    var tint: Color = .accentColor
    var material: LiquidGlassMaterialMode = .tinted
    let action: @MainActor () async -> Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.liquidGlassConfig) private var glassConfig

    @State private var phase: Phase = .idle
    @State private var flashOpacity: Double = 0.0
    @State private var runTask: Task<Void, Never>? = nil

    init(
        title: String,
        pendingTitle: String? = nil,
        successTitle: String = "已完成",
        icon: String,
        size: LiquidGlassControlSize = .md,
        tint: Color = .accentColor,
        material: LiquidGlassMaterialMode = .tinted,
        action: @escaping @MainActor () async -> Bool
    ) {
        self.title = title
        self.pendingTitle = pendingTitle
        self.successTitle = successTitle
        self.icon = icon
        self.size = size
        self.tint = tint
        self.material = material
        self.action = action
    }

    private var isMerged: Bool { phase != .idle }

    var body: some View {
        Button {
            triggerAction()
        } label: {
            LiquidGlassContainer(spacing: isMerged ? 0 : 8) {
                HStack(spacing: isMerged ? 0 : 8) {
                    HStack(spacing: 8) {
                        if phase == .pending {
                            ProgressView()
                                .controlSize(.small)
                                .tint(tint)
                        } else if phase == .success {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: size.iconFontSize, weight: .bold))
                                .foregroundStyle(.green)
                                .transition(.scale(scale: 0.5).combined(with: .opacity))
                        }

                        Text(currentLabel)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(phase == .success ? .green : .primary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, size.horizontalPadding)
                    .frame(height: size.height)
                    .overlay {
                        if flashOpacity > 0.01 {
                            Capsule()
                                .fill(Color.white.opacity(flashOpacity))
                                .allowsHitTesting(false)
                        }
                    }
                    .liquidGlassPill(
                        interactive: false,
                        tint: phase == .success ? Color.green.opacity(0.22) : tint.opacity(0.18),
                        material: material
                    )

                    if !isMerged {
                        Image(systemName: icon)
                            .font(.system(size: size.iconFontSize, weight: .semibold))
                            .foregroundStyle(tint)
                            .frame(width: size.height, height: size.height)
                            .liquidGlassCircle(
                                interactive: false,
                                tint: tint.opacity(0.18),
                                material: material
                            )
                            .transition(.scale(scale: 0.6).combined(with: .opacity))
                    }
                }
            }
            .animation(InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion), value: phase)
        }
        .buttonStyle(.tactile(0.97))
        .hoverEffect(.highlight)
        .disabled(phase != .idle)
        .onDisappear {
            runTask?.cancel()
            phase = .idle
            flashOpacity = 0
        }
    }

    private var currentLabel: String {
        switch phase {
        case .idle: return title
        case .pending: return pendingTitle ?? title
        case .success: return successTitle
        }
    }

    private func triggerAction() {
        guard phase == .idle else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
        withAnimation(InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion)) {
            phase = .pending
        }
        runTask?.cancel()
        runTask = Task { @MainActor in
            let ok = await action()
            guard !Task.isCancelled else { return }
            if ok {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.7)
                withAnimation(InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion)) {
                    phase = .success
                    flashOpacity = glassConfig.interactivePhysics && !reduceMotion ? 0.36 : 0.0
                }
                if flashOpacity > 0 {
                    try? await Task.sleep(nanoseconds: 90_000_000)
                    guard !Task.isCancelled else { return }
                    withAnimation(InkMotion.glassBriefFlash) {
                        flashOpacity = 0.0
                    }
                }
                try? await Task.sleep(nanoseconds: 1_250_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion)) {
                    phase = .idle
                }
            } else {
                withAnimation(InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion)) {
                    phase = .idle
                }
            }
        }
    }
}

// MARK: - 8. Clear-Cap Glass Checkbox (`Checkbox` — "Tick" Verb)

/// Compact `22pt` rounded-square Liquid Glass checkbox under a clear optical cap with spring checkmark.
struct LiquidGlassCheckbox: View {
    @Binding var isChecked: Bool
    var label: String? = nil
    var tint: Color = .accentColor

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.liquidGlassConfig) private var glassConfig

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.55)
            withAnimation(InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion)) {
                isChecked.toggle()
            }
        } label: {
            HStack(spacing: 10) {
                let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
                ZStack {
                    shape
                        .fill(
                            isChecked
                                ? AnyShapeStyle(tint.gradient)
                                : AnyShapeStyle(colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.06))
                        )

                    // Clear optical glass cap sheen + crisp specular rim
                    shape
                        .fill(
                            LinearGradient(
                                stops: [
                                    .init(color: Color.white.opacity(isChecked ? 0.34 : (colorScheme == .dark ? 0.14 : 0.40)), location: 0.0),
                                    .init(color: Color.clear, location: 0.55)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )

                    shape
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(isChecked ? 0.65 : (colorScheme == .dark ? 0.28 : 0.72)),
                                    isChecked ? tint.opacity(0.45) : Color.primary.opacity(0.16)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.9
                        )

                    if isChecked {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                            .transition(.scale(scale: 0.45).combined(with: .opacity))
                    }
                }
                .frame(width: 22, height: 22)
                .scaleEffect(isChecked && glassConfig.interactivePhysics && !reduceMotion ? 1.0 : 0.96)
                .shadow(color: isChecked ? tint.opacity(0.28) : Color.clear, radius: 4, y: 1.5)

                if let label {
                    Text(label)
                        .font(.body)
                        .foregroundStyle(.primary)
                }
            }
            .frame(minWidth: label == nil ? 38 : nil, minHeight: 38)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement()
        .accessibilityLabel(label ?? "复选框")
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(isChecked ? "已勾选" : "未勾选")
    }
}
