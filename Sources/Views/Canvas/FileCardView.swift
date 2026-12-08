import SwiftUI
import WebKit

/// Interactive local document card (PDF, Word .docx/.doc, PowerPoint, Excel, RTF) pasted directly onto a canvas.
struct CanvasFileCard: View {
    let item: CanvasFileCardItem
    let fileURL: URL
    let isInteractive: Bool
    let onMove: (Double, Double) -> Void
    let onScale: (Double) -> Void
    let onRasterizeToImages: () -> Void
    let onDelete: () -> Void

    @State private var dragOffset: CGSize = .zero
    @State private var isRasterizing = false

    private var badgeColor: Color {
        switch item.fileExtension.lowercased() {
        case "pdf": return .red
        case "doc", "docx", "rtf": return .blue
        case "ppt", "pptx": return .orange
        case "xls", "xlsx": return .green
        default: return .indigo
        }
    }

    private var badgeIcon: String {
        switch item.fileExtension.lowercased() {
        case "pdf": return "doc.richtext.fill"
        case "doc", "docx", "rtf": return "doc.text.fill"
        case "ppt", "pptx": return "rectangle.on.rectangle.angled"
        case "xls", "xlsx": return "tablecells.fill"
        default: return "doc.fill"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top liquid-glass-like handle bar
            HStack(spacing: 8) {
                Image(systemName: badgeIcon)
                    .font(.caption.bold())
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(badgeColor.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    Text(item.displayName)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Text(item.fileExtension.uppercased() + " · 可滚动预览")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if isInteractive {
                    Button {
                        isRasterizing = true
                        onRasterizeToImages()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                            isRasterizing = false
                        }
                    } label: {
                        HStack(spacing: 4) {
                            if isRasterizing {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "pencil.tip.crop.circle")
                                    .font(.caption)
                            }
                            Text("转为可涂写页")
                                .font(.caption2.weight(.semibold))
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)

                    Button { onScale(0.88) } label: {
                        Image(systemName: "minus.magnifyingglass")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 26)
                    }
                    .buttonStyle(.plain)

                    Button { onScale(1.14) } label: {
                        Image(systemName: "plus.magnifyingglass")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 26)
                    }
                    .buttonStyle(.plain)

                    Button(action: onDelete) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)

            Divider()

            LocalFileWebPreview(fileURL: fileURL)
                .allowsHitTesting(isInteractive)
        }
        .frame(width: item.width, height: item.height)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(isInteractive ? Color.accentColor.opacity(0.45) : Color.black.opacity(0.10), lineWidth: isInteractive ? 1.5 : 1)
        )
        .shadow(color: .black.opacity(0.12), radius: 12, y: 5)
        .position(
            x: item.x + item.width / 2 + dragOffset.width,
            y: item.y + item.height / 2 + dragOffset.height
        )
        .gesture(
            DragGesture()
                .onChanged { value in
                    guard isInteractive else { return }
                    dragOffset = value.translation
                }
                .onEnded { value in
                    guard isInteractive else { return }
                    onMove(value.translation.width, value.translation.height)
                    dragOffset = .zero
                }
        )
    }
}

private struct LocalFileWebPreview: UIViewRepresentable {
    let fileURL: URL

    func makeUIView(context: Context) -> WKWebView {
        let wv = WKWebView(frame: .zero)
        wv.backgroundColor = .white
        wv.isOpaque = true
        wv.scrollView.bounces = true
        wv.loadFileURL(fileURL, allowingReadAccessTo: fileURL.deletingLastPathComponent())
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if uiView.url != fileURL {
            uiView.loadFileURL(fileURL, allowingReadAccessTo: fileURL.deletingLastPathComponent())
        }
    }
}
