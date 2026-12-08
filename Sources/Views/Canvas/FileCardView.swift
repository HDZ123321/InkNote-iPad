import QuickLook
import SwiftUI
import WebKit

/// Interactive local document card (PDF, Word .docx/.doc, PowerPoint, Excel, RTF) pasted directly onto a canvas.
/// Zero-ghosting header drag in CanvasObjectsSpace + bottom-right green drag resize handle!
struct CanvasFileCard: View {
    let item: CanvasFileCardItem
    let fileURL: URL
    let isInteractive: Bool
    let onMove: (Double, Double) -> Void
    let onResize: (Double, Double) -> Void
    let onScale: (Double) -> Void
    let onRasterizeToImages: () -> Void
    let onDelete: () -> Void

    @State private var dragOffset: CGSize = .zero
    @State private var isDragging = false
    @State private var liveSizeDelta: CGSize = .zero
    @State private var isResizing = false
    @State private var isRasterizing = false
    @State private var quickLookURL: URL? = nil

    private let handlePad: CGFloat = 20
    private var effectiveW: CGFloat { max(260, min(1400, CGFloat(item.width) + liveSizeDelta.width)) }
    private var effectiveH: CGFloat { max(300, min(1800, CGFloat(item.height) + liveSizeDelta.height)) }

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
        let centerX = CGFloat(item.x) + effectiveW * 0.5 + dragOffset.width
        let centerY = CGFloat(item.y) + effectiveH * 0.5 + dragOffset.height

        ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                // Draggable Top Handle Bar (ONLY header bar drags so WebView scrolls & buttons fire cleanly!)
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
                        Text(item.fileExtension.uppercased() + " · 拖标题移动 · 拖右下绿点放大")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if isInteractive {
                        Button {
                            quickLookURL = fileURL
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "eye")
                                    .font(.caption2)
                                Text("预览")
                                    .font(.caption2.weight(.semibold))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                            .foregroundStyle(.primary)
                        }
                        .buttonStyle(.tactile(0.94))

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
                        .buttonStyle(.tactile(0.94))

                        Button { onScale(0.88) } label: {
                            Image(systemName: "minus.magnifyingglass")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(width: 26, height: 26)
                        }
                        .buttonStyle(.tactile(0.90))

                        Button { onScale(1.14) } label: {
                            Image(systemName: "plus.magnifyingglass")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(width: 26, height: 26)
                        }
                        .buttonStyle(.tactile(0.90))

                        Button(action: onDelete) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.tactile(0.90))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 3, coordinateSpace: .named("CanvasObjectsSpace"))
                        .onChanged { value in
                            guard isInteractive else { return }
                            isDragging = true
                            dragOffset = value.translation
                        }
                        .onEnded { value in
                            guard isInteractive else { return }
                            isDragging = false
                            onMove(Double(value.translation.width), Double(value.translation.height))
                            dragOffset = .zero
                        }
                )

                Divider()

                LocalFileWebPreview(fileURL: fileURL)
                    .allowsHitTesting(isInteractive && !isDragging && !isResizing)
            }
            .frame(width: effectiveW, height: effectiveH)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(isInteractive ? Color(hex: "#007AFF").opacity(0.55) : Color.black.opacity(0.10), lineWidth: isInteractive ? 1.5 : 1)
                    .allowsHitTesting(false)
            )
            .shadow(color: .black.opacity(0.12), radius: 12, y: 5)
            .padding(handlePad)

            // Bottom-right green drag resize dot
            if isInteractive {
                ProdraftsSelectionDot(color: Color(hex: "#34C759"), size: 12)
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .named("CanvasObjectsSpace"))
                            .onChanged { val in
                                isResizing = true
                                liveSizeDelta = val.translation
                            }
                            .onEnded { val in
                                let newW = max(260, min(1400, item.width + Double(val.translation.width)))
                                let newH = max(300, min(1800, item.height + Double(val.translation.height)))
                                onResize(newW, newH)
                                liveSizeDelta = .zero
                                isResizing = false
                            }
                    )
            }
        }
        .position(x: centerX, y: centerY)
        .transaction { txn in
            if isDragging || isResizing { txn.animation = nil }
        }
        .quickLookPreview($quickLookURL)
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
