import SwiftUI

struct PaperBackgroundView: View {
    let style: PaperStyle
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            paperBaseColor
            if style != .blank {
                Canvas { context, size in
                    switch style {
                    case .blank:
                        break
                    case .lined:
                        let spacing: CGFloat = 34
                        var path = Path()
                        var y: CGFloat = 110
                        while y < size.height - 16 {
                            path.move(to: CGPoint(x: 28, y: y))
                            path.addLine(to: CGPoint(x: size.width - 28, y: y))
                            y += spacing
                        }
                        context.stroke(path, with: .color(lineColor), lineWidth: 0.8)

                    case .grid:
                        let spacing: CGFloat = 28
                        var path = Path()
                        var x: CGFloat = spacing
                        while x < size.width {
                            path.move(to: CGPoint(x: x, y: 0))
                            path.addLine(to: CGPoint(x: x, y: size.height))
                            x += spacing
                        }
                        var y: CGFloat = spacing
                        while y < size.height {
                            path.move(to: CGPoint(x: 0, y: y))
                            path.addLine(to: CGPoint(x: size.width, y: y))
                            y += spacing
                        }
                        context.stroke(path, with: .color(lineColor), lineWidth: 0.7)

                    case .dotted:
                        let spacing: CGFloat = 28
                        var y: CGFloat = spacing
                        while y < size.height {
                            var x: CGFloat = spacing
                            while x < size.width {
                                let dotRect = CGRect(x: x - 1.2, y: y - 1.2, width: 2.4, height: 2.4)
                                context.fill(Path(ellipseIn: dotRect), with: .color(dotColor))
                                x += spacing
                            }
                            y += spacing
                        }
                    }
                }
                .allowsHitTesting(false)
            }
        }
    }

    private var paperBaseColor: Color {
        colorScheme == .dark
            ? Color(red: 0.11, green: 0.11, blue: 0.12)
            : Color(red: 0.995, green: 0.992, blue: 0.985)
    }

    private var lineColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.09)
            : Color.black.opacity(0.09)
    }

    private var dotColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.18)
            : Color.black.opacity(0.18)
    }
}
