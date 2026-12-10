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

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.liquidGlassConfig) private var glassConfig

    @State private var frames: [Int: CGRect] = [:]
    @State private var isDraggingLens: Bool = false
    @State private var dragCenterX: CGFloat? = nil
    @State private var isTravelling: Bool = false
    @State private var landingFlashOpacity: Double = 0.0
    @State private var travelTask: Task<Void, Never>? = nil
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
                            ? (darkSurface ? Color.white : Color.accentColor)
                            : (darkSurface ? Color.white.opacity(0.72) : Color.primary.opacity(0.80))
                    )
                    .padding(.horizontal, hPad)
                    .padding(.vertical, vPad)
                    .frame(minHeight: minH)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: TravellingTabFrameKey.self,
                            value: [idx: proxy.frame(in: .named("TravellingTabsSpace"))]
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
        .modifier(TravellingTabsOuterGlassModifier(applyOuterGlass: !darkSurface))
        .onPreferenceChange(TravellingTabFrameKey.self) { updated in
            if frames != updated {
                frames = updated
            }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 8, coordinateSpace: .named("TravellingTabsSpace"))
                .updating($isGestureActive) { _, state, _ in
                    state = true
                }
                .onChanged { value in
                    guard !items.isEmpty else { return }
                    if !isDraggingLens {
                        withAnimation(InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion)) {
                            isDraggingLens = true
                        }
                    }
                    dragCenterX = value.location.x
                    if let hitIndex = nearestItemIndex(forX: value.location.x),
                       hitIndex < items.count,
                       items[hitIndex] != selection {
                        UISelectionFeedbackGenerator().selectionChanged()
                        withAnimation(InkMotion.adaptive(InkMotion.glassSlide, reduceMotion: reduceMotion)) {
                            selection = items[hitIndex]
                        }
                    }
                }
                .onEnded { value in
                    guard isDraggingLens else { return }
                    if let hitIndex = nearestItemIndex(forX: value.location.x), hitIndex < items.count {
                        selection = items[hitIndex]
                    }
                    withAnimation(InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion)) {
                        isDraggingLens = false
                        dragCenterX = nil
                    }
                    triggerLandingFlash()
                }
        )
        .coordinateSpace(name: "TravellingTabsSpace")
        .onChange(of: isGestureActive) { _, active in
            if !active && (isDraggingLens || dragCenterX != nil) {
                withAnimation(InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion)) {
                    isDraggingLens = false
                    dragCenterX = nil
                }
            }
        }
        .onDisappear {
            travelTask?.cancel()
            isDraggingLens = false
            dragCenterX = nil
            isTravelling = false
        }
    }

    @ViewBuilder
    private func travellingLensPill(rect: CGRect, darkLook: Bool) -> some View {
        let swellW: CGFloat = lensActive ? rect.width * 1.09 : rect.width
        let swellH: CGFloat = lensActive ? rect.height * 1.24 : rect.height
        // Subtract the 4pt outer padding offset since TravellingTabsSpace sits on the padded container
        let offsetX = (rect.minX - 4) - (swellW - rect.width) * 0.5
        let offsetY = (rect.minY - 4) - (swellH - rect.height) * 0.5

        ZStack {
            if lensActive {
                // High-transparency optical glass lens (no nested `.glassEffect` inside outer `.liquidGlassPill` to avoid double-refraction artifacts)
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
                            isDarkSurface: darkLook
                        )
                    }
                    .shadow(color: Color.black.opacity(darkLook ? 0.28 : 0.12), radius: 8, y: 3)
            } else {
                // Crisp resting frosted highlight pill
                Capsule()
                    .fill(
                        darkSurface
                            ? Color.white.opacity(0.22)
                            : (darkLook ? Color.white.opacity(0.14) : Color.white.opacity(0.78))
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(darkLook ? 0.34 : 0.90),
                                        Color.white.opacity(darkLook ? 0.08 : 0.22)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.85
                            )
                    )
                    .shadow(color: Color.black.opacity(darkLook ? 0.24 : 0.08), radius: 5, y: 2)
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
        withAnimation(.easeOut(duration: 0.07)) {
            landingFlashOpacity = 0.42
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 75_000_000)
            withAnimation(InkMotion.glassBriefFlash) {
                landingFlashOpacity = 0.0
            }
        }
    }
}

private struct TravellingTabsOuterGlassModifier: ViewModifier {
    let applyOuterGlass: Bool
    func body(content: Content) -> some View {
        if applyOuterGlass {
            // IMPORTANT: Container holding multiple Buttons MUST use interactive: false
            content.liquidGlassPill(interactive: false)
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
    @State private var velocityX: CGFloat = 0
    @State private var lastDragX: CGFloat? = nil
    @State private var lastDragTime: TimeInterval = 0
    @State private var hitBoundaryHaptic: Bool = false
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
                .position(x: thumbCenterX, y: geo.size.height * 0.5)
            }
            .frame(height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isGestureActive) { _, state, _ in
                        state = true
                    }
                    .onChanged { drag in
                        let now = CACurrentMediaTime()
                        if !isDragging {
                            withAnimation(InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion)) {
                                isDragging = true
                            }
                            onEditingChanged?(true)
                            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.45)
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
                    .onEnded { _ in
                        resetSliderGesture()
                    }
            )
            .onChange(of: isGestureActive) { _, active in
                if !active && isDragging {
                    resetSliderGesture()
                }
            }
        }
        .frame(height: 36)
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
                // Crystal-clear magnifying glass lens while dragging
                Capsule()
                    .fill(Color.clear)
                    .liquidGlass(
                        in: Capsule(),
                        interactive: false,
                        tint: nil,
                        clear: true,
                        shadowRadius: 12,
                        showOpticalRim: true
                    )
                    .overlay(
                        Capsule()
                            .fill(
                                RadialGradient(
                                    colors: [
                                        Color.white.opacity(colorScheme == .dark ? 0.16 : 0.28),
                                        Color.clear
                                    ],
                                    center: .center,
                                    startRadius: 1,
                                    endRadius: width * 0.55
                                )
                            )
                    )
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

            // Morphing Frosted Knob <-> Clear Optical Lens Droplet
            ZStack {
                if lensClearActive {
                    Capsule()
                        .fill(Color.clear)
                        .liquidGlass(
                            in: Capsule(),
                            interactive: false,
                            tint: nil,
                            clear: true,
                            shadowRadius: 8,
                            showOpticalRim: true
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
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($isGestureActive) { _, state, _ in
                    state = true
                }
                .onChanged { drag in
                    if !isPressed {
                        withAnimation(InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion)) {
                            isPressed = true
                        }
                    }
                    let dx = drag.translation.width
                    if abs(dx) > 3 {
                        let start: CGFloat = isOn ? 1.0 : 0.0
                        dragProgress = min(1.0, max(0.0, start + dx / max(travel, 1)))
                    }
                }
                .onEnded { drag in
                    let dx = drag.translation.width
                    let predictedDx = drag.predictedEndTranslation.width
                    let nextValue: Bool
                    if abs(dx) <= 3 {
                        nextValue = !isOn
                    } else if abs(predictedDx - dx) > 18 {
                        nextValue = (predictedDx - dx) > 0
                    } else {
                        nextValue = (dragProgress ?? (isOn ? 1 : 0)) > 0.5
                    }

                    let changed = (nextValue != isOn)
                    dragProgress = nil

                    if changed {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.65)
                        triggerCrossingLens()
                    }
                    withAnimation(InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion)) {
                        isOn = nextValue
                        isPressed = false
                    }
                }
        )
        .onChange(of: isGestureActive) { _, active in
            if !active && (isPressed || dragProgress != nil) {
                withAnimation(InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion)) {
                    isPressed = false
                    dragProgress = nil
                }
            }
        }
        .accessibilityElement()
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(isOn ? "已开启" : "已关闭")
        .onDisappear {
            crossingTask?.cancel()
            isPressed = false
            dragProgress = nil
            isCrossing = false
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
    let onConfirm: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.liquidGlassConfig) private var glassConfig

    @State private var progress: CGFloat = 0
    @State private var isDragging: Bool = false
    @State private var isCompleted: Bool = false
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
                // Recessed Frosted Track
                Capsule()
                    .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(colorScheme == .dark ? 0.22 : 0.72),
                                        Color.black.opacity(colorScheme == .dark ? 0.30 : 0.08)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.9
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

                // Sliding Refracting Glass Droplet Thumb
                if !isCompleted {
                    ZStack {
                        if activeLens {
                            Capsule()
                                .fill(Color.clear)
                                .liquidGlass(in: Capsule(), interactive: false, tint: tint.opacity(0.35), clear: true, shadowRadius: 10)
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
            .gesture(
                DragGesture(minimumDistance: 2)
                    .updating($isGestureActive) { _, state, _ in
                        state = true
                    }
                    .onChanged { drag in
                        guard !isCompleted else { return }
                        if !isDragging {
                            withAnimation(InkMotion.adaptive(InkMotion.glassPress, reduceMotion: reduceMotion)) {
                                isDragging = true
                            }
                            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.5)
                        }
                        let raw = drag.translation.width / maxTravel
                        progress = min(1.0, max(0.0, raw))
                    }
                    .onEnded { _ in
                        guard !isCompleted else { return }
                        if progress >= 0.82 {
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
                                withAnimation(InkMotion.adaptive(InkMotion.glassGelRelease, reduceMotion: reduceMotion)) {
                                    isCompleted = false
                                    progress = 0.0
                                }
                            }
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
                    withAnimation(InkMotion.adaptive(InkMotion.glassGelRelease, reduceMotion: reduceMotion)) {
                        isDragging = false
                        progress = 0.0
                    }
                }
            }
        }
        .frame(height: trackHeight)
        .onDisappear {
            resetTask?.cancel()
            isDragging = false
            if !isCompleted { progress = 0 }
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
            } else {
                Image(systemName: icon)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(tint)
                    .frame(width: 24, height: 24)
                    .background(tint.opacity(colorScheme == .dark ? 0.24 : 0.14), in: Circle())
                    .overlay(
                        Circle().strokeBorder(tint.opacity(0.32), lineWidth: 0.7)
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
