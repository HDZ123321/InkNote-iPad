import SwiftUI

/// Flagship studio-grade 3D realistic pen & eraser vector illustrations with cylindrical shading,
/// metallic trim rings, sculpted fountain nibs with breather holes, hexagonal cedar wood pencils,
/// translucent highlighter ink chambers, and 4-edge orientation support.
struct RealisticPenGraphicView: View {
    let tool: CanvasToolKind
    let accentColor: Color
    let isSelected: Bool
    var sizeScale: CGFloat = 1.0
    /// Rotation angle in degrees: 0 = pointing down (Top dock), 180 = pointing up (Bottom dock),
    /// -90 = pointing right (Left dock), +90 = pointing left (Right dock).
    var rotationDegrees: Double = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private var popOffset: CGSize {
        let delta: CGFloat = isSelected ? 5.2 * sizeScale : 0
        let rad = rotationDegrees * .pi / 180.0
        return CGSize(
            width: -CGFloat(sin(rad)) * delta,
            height: CGFloat(cos(rad)) * delta
        )
    }

    private var isHighLuminanceInk: Bool {
        let ui = UIColor(accentColor)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        if ui.getRed(&r, green: &g, blue: &b, alpha: &a) {
            return (0.299 * r + 0.587 * g + 0.114 * b) > 0.80
        }
        return false
    }

    var body: some View {
        ZStack {
            // Zero-offscreen RadialGradient optical glow behind the selected pen tip (replaces costly .blur)
            if isSelected {
                let glowColor = (tool == .eraser) ? Color(red: 0.96, green: 0.48, blue: 0.54) : accentColor
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                glowColor.opacity(colorScheme == .dark ? 0.42 : 0.28),
                                glowColor.opacity(0.0)
                            ],
                            center: .center,
                            startRadius: 1 * sizeScale,
                            endRadius: 16 * sizeScale
                        )
                    )
                    .frame(width: 32 * sizeScale, height: 28 * sizeScale)
                    .offset(y: 12 * sizeScale)
                    .allowsHitTesting(false)
            }

            VStack(spacing: 0) {
                switch tool {
                case .pen:
                    ballpointPenGraphic
                case .pencil:
                    hexagonalPencilGraphic
                case .highlighter:
                    translucentHighlighterGraphic
                case .fountainPen:
                    luxuryFountainPenGraphic
                case .eraser:
                    artEraserGraphic
                default:
                    Image(systemName: tool.systemImage)
                        .font(.system(size: 18 * sizeScale, weight: .semibold))
                        .symbolRenderingMode(.hierarchical)
                }
            }
            .drawingGroup(opaque: false)
        }
        .rotationEffect(.degrees(rotationDegrees))
        .shadow(
            color: .black.opacity(isSelected ? (colorScheme == .dark ? 0.42 : 0.24) : (colorScheme == .dark ? 0.28 : 0.12)),
            radius: isSelected ? 5.5 * sizeScale : 2.5 * sizeScale,
            y: isSelected ? 3 * sizeScale : 1.5 * sizeScale
        )
        .offset(popOffset)
        .scaleEffect(isSelected ? 1.13 : 0.95)
        .animation(reduceMotion ? .none : .spring(response: 0.26, dampingFraction: 0.72), value: isSelected)
        .animation(reduceMotion ? .none : .spring(response: 0.36, dampingFraction: 0.78), value: rotationDegrees)
    }

    // MARK: - 1. Precision Ceramic & Titanium Gel/Ballpoint Pen

    private var ballpointPenGraphic: some View {
        VStack(spacing: 0) {
            // Subtle click crown cap
            Capsule()
                .fill(
                    LinearGradient(
                        colors: [Color(white: 0.84), Color(white: 0.98), Color(white: 0.70)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: 9.5 * sizeScale, height: 3.2 * sizeScale)
                .offset(y: 1.0 * sizeScale)

            // Cylindrical pearl-white ceramic barrel with 6-stop studio lighting
            ZStack(alignment: .bottom) {
                UnevenRoundedRectangle(
                    topLeadingRadius: 4.5 * sizeScale,
                    bottomLeadingRadius: 1.5 * sizeScale,
                    bottomTrailingRadius: 1.5 * sizeScale,
                    topTrailingRadius: 4.5 * sizeScale,
                    style: .continuous
                )
                .fill(
                    LinearGradient(
                        stops: [
                            .init(color: Color(white: 0.82), location: 0.0),
                            .init(color: Color.white, location: 0.26),
                            .init(color: Color(white: 0.96), location: 0.50),
                            .init(color: Color(white: 0.84), location: 0.78),
                            .init(color: Color(white: 0.90), location: 1.0)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: 14.5 * sizeScale, height: 24.5 * sizeScale)
                .overlay(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 4.5 * sizeScale,
                        bottomLeadingRadius: 1.5 * sizeScale,
                        bottomTrailingRadius: 1.5 * sizeScale,
                        topTrailingRadius: 4.5 * sizeScale,
                        style: .continuous
                    )
                    .strokeBorder(Color.black.opacity(0.11), lineWidth: 0.55)
                )

                // Slim vertical metallic clip highlight on right side
                RoundedRectangle(cornerRadius: 1 * sizeScale, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(white: 0.74), Color.white, Color(white: 0.62)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: 2.2 * sizeScale, height: 11 * sizeScale)
                    .offset(x: 4.2 * sizeScale, y: -11 * sizeScale)

                // Vivid ink-indicator ring framed by twin chrome micro-collars
                VStack(spacing: 0) {
                    Rectangle()
                        .fill(Color(white: 0.76))
                        .frame(width: 14.5 * sizeScale, height: 0.9 * sizeScale)
                    Rectangle()
                        .fill(accentColor)
                        .overlay(
                            LinearGradient(
                                stops: [
                                    .init(color: Color.black.opacity(0.22), location: 0.0),
                                    .init(color: Color.white.opacity(0.45), location: 0.28),
                                    .init(color: Color.clear, location: 0.60),
                                    .init(color: Color.black.opacity(0.18), location: 1.0)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: 14.5 * sizeScale, height: 5.2 * sizeScale)
                    Rectangle()
                        .fill(Color(white: 0.72))
                        .frame(width: 14.5 * sizeScale, height: 1.1 * sizeScale)
                }
                .offset(y: -3.5 * sizeScale)
            }

            // Sculpted curved metallic grip cone + ink bead tip
            ZStack(alignment: .bottom) {
                CurvedPenConeShape()
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: Color(white: 0.74), location: 0.0),
                                .init(color: Color(white: 0.98), location: 0.30),
                                .init(color: Color(white: 0.86), location: 0.62),
                                .init(color: Color(white: 0.68), location: 1.0)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: 13.5 * sizeScale, height: 11.5 * sizeScale)
                    .overlay(
                        CurvedPenConeShape()
                            .stroke(Color.black.opacity(0.12), lineWidth: 0.45)
                    )

                // Precision ink nib tip (subtle dark rim for white/light-yellow ink on light surfaces)
                TriangleTipShape()
                    .fill(accentColor)
                    .overlay(
                        TriangleTipShape()
                            .fill(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.45), Color.clear],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    )
                    .overlay(
                        TriangleTipShape()
                            .stroke(isHighLuminanceInk ? Color.black.opacity(0.28) : Color.clear, lineWidth: 0.55)
                    )
                    .frame(width: 5.2 * sizeScale, height: 4.8 * sizeScale)
            }
        }
    }

    // MARK: - 2. Three-Facet Hexagonal Cedar Wood Graphite Pencil

    private var hexagonalPencilGraphic: some View {
        VStack(spacing: 0) {
            // Brushed brass/silver ferrule with knurled ridges
            ZStack {
                UnevenRoundedRectangle(
                    topLeadingRadius: 2.5 * sizeScale,
                    bottomLeadingRadius: 0,
                    bottomTrailingRadius: 0,
                    topTrailingRadius: 2.5 * sizeScale,
                    style: .continuous
                )
                .fill(
                    LinearGradient(
                        stops: [
                            .init(color: Color(red: 0.72, green: 0.68, blue: 0.60), location: 0.0),
                            .init(color: Color(red: 0.96, green: 0.93, blue: 0.86), location: 0.32),
                            .init(color: Color(red: 0.68, green: 0.64, blue: 0.56), location: 0.78),
                            .init(color: Color(red: 0.80, green: 0.76, blue: 0.68), location: 1.0)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: 14.4 * sizeScale, height: 5.2 * sizeScale)

                VStack(spacing: 1.3 * sizeScale) {
                    Rectangle().fill(Color.black.opacity(0.22)).frame(width: 14.4 * sizeScale, height: 0.6 * sizeScale)
                    Rectangle().fill(Color.black.opacity(0.22)).frame(width: 14.4 * sizeScale, height: 0.6 * sizeScale)
                }
            }

            // Classic 3-facet hexagonal painted barrel (richer accent tint for clear color legibility)
            HStack(spacing: 0) {
                // Left sunlit bevel
                Rectangle()
                    .fill(Color(white: 0.84))
                    .overlay(accentColor.opacity(0.36))
                    .frame(width: 4.1 * sizeScale, height: 21 * sizeScale)
                // Center bright primary facet
                Rectangle()
                    .fill(Color(white: 0.76))
                    .overlay(accentColor.opacity(0.52))
                    .overlay(
                        LinearGradient(
                            colors: [Color.white.opacity(0.30), Color.clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: 6.2 * sizeScale, height: 21 * sizeScale)
                // Right shadow facet
                Rectangle()
                    .fill(Color(white: 0.58))
                    .overlay(accentColor.opacity(0.56))
                    .frame(width: 4.1 * sizeScale, height: 21 * sizeScale)
            }
            .overlay(alignment: .bottom) {
                // Accent color band at collar
                Rectangle()
                    .fill(accentColor.opacity(0.88))
                    .overlay(
                        LinearGradient(
                            colors: [Color.white.opacity(0.35), Color.clear, Color.black.opacity(0.22)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: 14.4 * sizeScale, height: 2.6 * sizeScale)
            }
            .overlay(
                Rectangle().stroke(Color.black.opacity(0.12), lineWidth: 0.45)
            )

            // Scalloped sharpened cedar wood cone + graphite core tip
            ZStack(alignment: .bottom) {
                ScallopedWoodConeShape()
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: Color(red: 0.96, green: 0.86, blue: 0.72), location: 0.0),
                                .init(color: Color(red: 0.99, green: 0.92, blue: 0.80), location: 0.34),
                                .init(color: Color(red: 0.84, green: 0.71, blue: 0.56), location: 0.78),
                                .init(color: Color(red: 0.76, green: 0.62, blue: 0.48), location: 1.0)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: 14.4 * sizeScale, height: 12.2 * sizeScale)
                    .overlay(
                        ScallopedWoodConeShape()
                            .stroke(Color.black.opacity(0.12), lineWidth: 0.45)
                    )

                // Sharpened colored/graphite tip
                TriangleTipShape()
                    .fill(accentColor)
                    .overlay(
                        TriangleTipShape()
                            .fill(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.42), Color.clear, Color.black.opacity(0.22)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                    )
                    .frame(width: 5.8 * sizeScale, height: 5.4 * sizeScale)
            }
        }
    }

    // MARK: - 3. Translucent Crystal Highlighter with Visible Ink Chamber & Chisel Felt Nib

    private var translucentHighlighterGraphic: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                // Translucent frosted flat body
                UnevenRoundedRectangle(
                    topLeadingRadius: 4.5 * sizeScale,
                    bottomLeadingRadius: 2.2 * sizeScale,
                    bottomTrailingRadius: 2.2 * sizeScale,
                    topTrailingRadius: 4.5 * sizeScale,
                    style: .continuous
                )
                .fill(
                    LinearGradient(
                        stops: [
                            .init(color: Color(white: 0.88), location: 0.0),
                            .init(color: Color.white, location: 0.25),
                            .init(color: Color(white: 0.94), location: 0.62),
                            .init(color: Color(white: 0.80), location: 1.0)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: 18 * sizeScale, height: 25 * sizeScale)
                .overlay(
                    // Internal glowing translucent ink window
                    RoundedRectangle(cornerRadius: 2.5 * sizeScale, style: .continuous)
                        .fill(accentColor.opacity(0.32))
                        .overlay(
                            RoundedRectangle(cornerRadius: 2.5 * sizeScale, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [Color.white.opacity(0.55), Color.clear],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                        )
                        .frame(width: 8 * sizeScale, height: 12 * sizeScale)
                        .offset(y: -4.2 * sizeScale)
                )
                .overlay(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 4.5 * sizeScale,
                        bottomLeadingRadius: 2.2 * sizeScale,
                        bottomTrailingRadius: 2.2 * sizeScale,
                        topTrailingRadius: 4.5 * sizeScale,
                        style: .continuous
                    )
                    .strokeBorder(Color.black.opacity(0.11), lineWidth: 0.55)
                )

                // Vibrant color grip collar
                UnevenRoundedRectangle(
                    topLeadingRadius: 1 * sizeScale,
                    bottomLeadingRadius: 2.2 * sizeScale,
                    bottomTrailingRadius: 2.2 * sizeScale,
                    topTrailingRadius: 1 * sizeScale,
                    style: .continuous
                )
                .fill(accentColor)
                .overlay(
                    LinearGradient(
                        stops: [
                            .init(color: Color.black.opacity(0.16), location: 0.0),
                            .init(color: Color.white.opacity(0.48), location: 0.26),
                            .init(color: Color.clear, location: 0.58),
                            .init(color: Color.black.opacity(0.18), location: 1.0)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: 18 * sizeScale, height: 8.5 * sizeScale)
            }

            // Tapered translucent feeder neck
            TrapezoidNeckShape()
                .fill(
                    LinearGradient(
                        colors: [Color(white: 0.84), Color.white, Color(white: 0.78)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: 13.5 * sizeScale, height: 3.4 * sizeScale)

            // 35° angled neon chisel felt nib with crisp glowing bevel edge
            ChiselTipShape()
                .fill(accentColor)
                .overlay(
                    ChiselTipShape()
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.45), Color.clear, Color.black.opacity(0.14)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
                .overlay(
                    ChiselTipShape()
                        .stroke(isHighLuminanceInk ? Color.black.opacity(0.26) : Color.clear, lineWidth: 0.55)
                )
                .frame(width: 10.5 * sizeScale, height: 7.4 * sizeScale)
        }
    }

    // MARK: - 4. Luxury Obsidian Lacquer Fountain Pen with Sculpted Two-Tone Gold/Rhodium Nib

    private var luxuryFountainPenGraphic: some View {
        VStack(spacing: 0) {
            // Obsidian lacquer barrel with sharp vertical studio specular stripe
            ZStack(alignment: .bottom) {
                UnevenRoundedRectangle(
                    topLeadingRadius: 5 * sizeScale,
                    bottomLeadingRadius: 1.5 * sizeScale,
                    bottomTrailingRadius: 1.5 * sizeScale,
                    topTrailingRadius: 5 * sizeScale,
                    style: .continuous
                )
                .fill(
                    LinearGradient(
                        stops: [
                            .init(color: Color(red: 0.14, green: 0.15, blue: 0.18), location: 0.0),
                            .init(color: Color(red: 0.44, green: 0.46, blue: 0.52), location: 0.24),
                            .init(color: Color(red: 0.20, green: 0.21, blue: 0.25), location: 0.50),
                            .init(color: Color(red: 0.10, green: 0.11, blue: 0.14), location: 0.82),
                            .init(color: Color(red: 0.24, green: 0.26, blue: 0.30), location: 1.0)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: 15 * sizeScale, height: 22.5 * sizeScale)
                .overlay(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 5 * sizeScale,
                        bottomLeadingRadius: 1.5 * sizeScale,
                        bottomTrailingRadius: 1.5 * sizeScale,
                        topTrailingRadius: 5 * sizeScale,
                        style: .continuous
                    )
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5)
                )

                // Champagne gold twin bands flanking ink color ring
                VStack(spacing: 0) {
                    Rectangle()
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.78, green: 0.64, blue: 0.36), Color(red: 1.0, green: 0.94, blue: 0.74), Color(red: 0.68, green: 0.54, blue: 0.28)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: 15 * sizeScale, height: 1.6 * sizeScale)

                    Rectangle()
                        .fill(accentColor)
                        .overlay(
                            LinearGradient(
                                colors: [Color.black.opacity(0.25), Color.white.opacity(0.38), Color.black.opacity(0.25)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: 15 * sizeScale, height: 3.4 * sizeScale)

                    Rectangle()
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.78, green: 0.64, blue: 0.36), Color(red: 1.0, green: 0.94, blue: 0.74), Color(red: 0.68, green: 0.54, blue: 0.28)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: 14.2 * sizeScale, height: 1.8 * sizeScale)
                }
            }

            // Sculpted curved-shoulder fountain pen nib with central ink slit & circular breather hole
            ZStack {
                FountainNibShape()
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: Color(red: 0.74, green: 0.76, blue: 0.80), location: 0.0),
                                .init(color: Color(red: 0.98, green: 0.98, blue: 1.0), location: 0.32),
                                .init(color: Color(red: 0.82, green: 0.80, blue: 0.74), location: 0.66),
                                .init(color: Color(red: 0.56, green: 0.58, blue: 0.64), location: 1.0)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .overlay(
                        FountainNibShape()
                            .stroke(Color.black.opacity(0.24), lineWidth: 0.45)
                    )
                    .frame(width: 13.5 * sizeScale, height: 14.5 * sizeScale)

                // Ink slit from breather hole to tip
                Rectangle()
                    .fill(Color.black.opacity(0.55))
                    .frame(width: 0.95 * sizeScale, height: 7.5 * sizeScale)
                    .offset(y: 3.2 * sizeScale)

                // Breather hole tinted subtly with ink color
                Circle()
                    .fill(accentColor)
                    .overlay(Circle().stroke(Color.black.opacity(0.45), lineWidth: 0.55))
                    .frame(width: 2.8 * sizeScale, height: 2.8 * sizeScale)
                    .offset(y: -0.6 * sizeScale)

                // Tiny iridium ink glint at extreme tip
                Circle()
                    .fill(accentColor)
                    .frame(width: 2.2 * sizeScale, height: 2.2 * sizeScale)
                    .offset(y: 6.4 * sizeScale)
            }
        }
    }

    // MARK: - 5. Dual-Tone Art Paper-Sleeve Eraser

    private var artEraserGraphic: some View {
        VStack(spacing: 0) {
            // Crisp ivory folded cardstock sleeve with subtle cobalt studio stripe
            ZStack(alignment: .bottom) {
                UnevenRoundedRectangle(
                    topLeadingRadius: 4.5 * sizeScale,
                    bottomLeadingRadius: 1.2 * sizeScale,
                    bottomTrailingRadius: 1.2 * sizeScale,
                    topTrailingRadius: 4.5 * sizeScale,
                    style: .continuous
                )
                .fill(
                    LinearGradient(
                        stops: [
                            .init(color: Color(red: 0.91, green: 0.92, blue: 0.94), location: 0.0),
                            .init(color: Color.white, location: 0.28),
                            .init(color: Color(red: 0.96, green: 0.96, blue: 0.97), location: 0.68),
                            .init(color: Color(red: 0.84, green: 0.86, blue: 0.89), location: 1.0)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: 17.5 * sizeScale, height: 18.5 * sizeScale)
                .overlay(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 4.5 * sizeScale,
                        bottomLeadingRadius: 1.2 * sizeScale,
                        bottomTrailingRadius: 1.2 * sizeScale,
                        topTrailingRadius: 4.5 * sizeScale,
                        style: .continuous
                    )
                    .strokeBorder(Color.black.opacity(0.11), lineWidth: 0.55)
                )

                // Twin crisp stationery bands
                VStack(spacing: 1.6 * sizeScale) {
                    Rectangle()
                        .fill(Color(red: 0.16, green: 0.50, blue: 0.96).opacity(0.82))
                        .frame(width: 17.5 * sizeScale, height: 2.8 * sizeScale)
                    Rectangle()
                        .fill(Color(red: 0.12, green: 0.24, blue: 0.42).opacity(0.35))
                        .frame(width: 17.5 * sizeScale, height: 1.0 * sizeScale)
                }
                .offset(y: -2.4 * sizeScale)
            }

            // Soft sculpted rose-coral rubber tip with bevelled highlight edge
            UnevenRoundedRectangle(
                topLeadingRadius: 0.8 * sizeScale,
                bottomLeadingRadius: 5.2 * sizeScale,
                bottomTrailingRadius: 5.2 * sizeScale,
                topTrailingRadius: 0.8 * sizeScale,
                style: .continuous
            )
            .fill(
                LinearGradient(
                    stops: [
                        .init(color: Color(red: 0.98, green: 0.56, blue: 0.58), location: 0.0),
                        .init(color: Color(red: 1.0, green: 0.72, blue: 0.72), location: 0.30),
                        .init(color: Color(red: 0.96, green: 0.54, blue: 0.56), location: 0.68),
                        .init(color: Color(red: 0.84, green: 0.40, blue: 0.44), location: 1.0)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .frame(width: 16.5 * sizeScale, height: 14.8 * sizeScale)
            .overlay(alignment: .top) {
                // Cast shadow from sleeve rim onto rubber
                Rectangle()
                    .fill(Color.black.opacity(0.14))
                    .frame(height: 1.8 * sizeScale)
            }
            .overlay(
                UnevenRoundedRectangle(
                    topLeadingRadius: 0.8 * sizeScale,
                    bottomLeadingRadius: 5.2 * sizeScale,
                    bottomTrailingRadius: 5.2 * sizeScale,
                    topTrailingRadius: 0.8 * sizeScale,
                    style: .continuous
                )
                .strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5)
            )
        }
    }
}

// MARK: - Precision Pen Vector Shapes

private struct TriangleTipShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

private struct CurvedPenConeShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addQuadCurve(
            to: CGPoint(x: rect.midX + rect.width * 0.14, y: rect.maxY),
            control: CGPoint(x: rect.maxX - rect.width * 0.08, y: rect.midY + rect.height * 0.15)
        )
        p.addLine(to: CGPoint(x: rect.midX - rect.width * 0.14, y: rect.maxY))
        p.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.minY),
            control: CGPoint(x: rect.minX + rect.width * 0.08, y: rect.midY + rect.height * 0.15)
        )
        p.closeSubpath()
        return p
    }
}

private struct ScallopedWoodConeShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let w = rect.width
        let dip = rect.height * 0.15
        // Three gentle scalloped arcs where hexagonal paint meets sharpened wood
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addQuadCurve(
            to: CGPoint(x: rect.minX + w * 0.30, y: rect.minY),
            control: CGPoint(x: rect.minX + w * 0.15, y: rect.minY + dip)
        )
        p.addQuadCurve(
            to: CGPoint(x: rect.minX + w * 0.70, y: rect.minY),
            control: CGPoint(x: rect.midX, y: rect.minY + dip * 1.25)
        )
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.maxX - w * 0.15, y: rect.minY + dip)
        )
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

private struct TrapezoidNeckShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - rect.width * 0.16, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + rect.width * 0.16, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

private struct ChiselTipShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + rect.width * 0.06, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - rect.width * 0.06, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - rect.width * 0.14, y: rect.maxY - rect.height * 0.34))
        p.addLine(to: CGPoint(x: rect.minX + rect.width * 0.12, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

private struct FountainNibShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let baseHalf = rect.width * 0.34
        let shoulderHalf = rect.width * 0.50
        let shoulderY = rect.minY + rect.height * 0.36
        p.move(to: CGPoint(x: rect.midX - baseHalf, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX + baseHalf, y: rect.minY))
        // Right flaring shoulder curving smoothly to fine point
        p.addCurve(
            to: CGPoint(x: rect.midX + shoulderHalf, y: shoulderY),
            control1: CGPoint(x: rect.midX + baseHalf * 1.15, y: rect.minY + rect.height * 0.16),
            control2: CGPoint(x: rect.midX + shoulderHalf, y: shoulderY - rect.height * 0.10)
        )
        p.addQuadCurve(
            to: CGPoint(x: rect.midX, y: rect.maxY),
            control: CGPoint(x: rect.midX + shoulderHalf * 0.72, y: rect.minY + rect.height * 0.72)
        )
        // Left symmetric curve back to base
        p.addQuadCurve(
            to: CGPoint(x: rect.midX - shoulderHalf, y: shoulderY),
            control: CGPoint(x: rect.midX - shoulderHalf * 0.72, y: rect.minY + rect.height * 0.72)
        )
        p.addCurve(
            to: CGPoint(x: rect.midX - baseHalf, y: rect.minY),
            control1: CGPoint(x: rect.midX - shoulderHalf, y: shoulderY - rect.height * 0.10),
            control2: CGPoint(x: rect.midX - baseHalf * 1.15, y: rect.minY + rect.height * 0.16)
        )
        p.closeSubpath()
        return p
    }
}
