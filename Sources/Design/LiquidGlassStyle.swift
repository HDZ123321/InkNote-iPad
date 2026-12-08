import SwiftUI

// MARK: - Unified iPadOS 26 Native Liquid Glass Design System

/// Groups adjacent Liquid Glass elements into a single unified refraction & morphing context on iPadOS 26+.
struct LiquidGlassContainer<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: () -> Content

    init(spacing: CGFloat = 16, @ViewBuilder content: @escaping () -> Content) {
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

/// Applies genuine Apple iPadOS 26 Liquid Glass (`glassEffect`) with a high-craft specular glass fallback for iOS 17–25.
struct LiquidGlassModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let interactive: Bool
    let tint: Color?
    let clear: Bool
    let shadowRadius: CGFloat

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .glassEffect(resolvedGlass, in: shape)
        } else {
            content
                .background(
                    ZStack {
                        shape.fill(clear ? .ultraThinMaterial : .regularMaterial)
                        if let tint {
                            shape.fill(tint.opacity(colorScheme == .dark ? 0.24 : 0.16))
                        }
                        shape.fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(colorScheme == .dark ? 0.18 : 0.55),
                                    Color.white.opacity(0.02)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    }
                )
                .overlay(
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(colorScheme == .dark ? 0.36 : 0.85),
                                Color.white.opacity(colorScheme == .dark ? 0.08 : 0.22),
                                Color.black.opacity(colorScheme == .dark ? 0.25 : 0.08)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.0
                    )
                )
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.32 : 0.10), radius: shadowRadius, y: shadowRadius * 0.45)
        }
    }

    @available(iOS 26.0, *)
    private var resolvedGlass: Glass {
        var g: Glass = clear ? .clear : .regular
        if let tint {
            g = g.tint(tint)
        }
        if interactive {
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
        shadowRadius: CGFloat = 12
    ) -> some View {
        modifier(LiquidGlassModifier(shape: shape, interactive: interactive, tint: tint, clear: clear, shadowRadius: shadowRadius))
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

/// Smoked dark Liquid Glass surface for Calculator & Focus Timer.
struct DarkLiquidGlassCardModifier: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .glassEffect(
                    .regular.tint(Color(red: 0.06, green: 0.06, blue: 0.08).opacity(0.84)),
                    in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                )
        } else {
            content
                .background(
                    ZStack {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(.ultraThinMaterial)
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(Color(red: 0.06, green: 0.06, blue: 0.08).opacity(0.84))
                    }
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.28), Color.white.opacity(0.06)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1
                        )
                )
                .shadow(color: .black.opacity(0.32), radius: 22, y: 12)
        }
    }
}

extension View {
    func darkLiquidGlassCard(cornerRadius: CGFloat = 28) -> some View {
        modifier(DarkLiquidGlassCardModifier(cornerRadius: cornerRadius))
    }
}

/// Animated Liquid Glass Segmented Control (matching iPadOS 26 Prodrafts 草稿 | 收藏夹 | 废纸篓 pill).
struct LiquidGlassSegmentedControl<Item: Identifiable & Hashable>: View {
    let items: [Item]
    @Binding var selection: Item
    let title: (Item) -> String
    var badgeCount: ((Item) -> Int)? = nil

    @Namespace private var pillNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 4) {
            ForEach(items) { item in
                let isSelected = (selection == item)
                Button {
                    withAnimation(InkMotion.adaptive(InkMotion.segment, reduceMotion: reduceMotion)) {
                        selection = item
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(title(item))
                            .font(.subheadline.weight(.semibold))
                        if let count = badgeCount?(item), count > 0 {
                            Text("\(count)")
                                .font(.caption2.bold().monospacedDigit())
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.red.opacity(0.85), in: Capsule())
                                .foregroundStyle(.white)
                        }
                    }
                    .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .frame(minHeight: 36)
                    .contentShape(Capsule())
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(Color.primary.opacity(0.10))
                                .matchedGeometryEffect(id: "ActiveGlassSegment", in: pillNamespace)
                        }
                    }
                }
                .buttonStyle(.tactile(0.97))
            }
        }
        .padding(4)
        // IMPORTANT: Container holding multiple Buttons MUST use interactive: false so iPadOS 26 Liquid Glass does not swallow child taps.
        .liquidGlassPill(interactive: false)
    }
}
