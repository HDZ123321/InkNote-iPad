import SwiftUI
import WebKit

private struct EmbeddedWKWebView: UIViewRepresentable {
    let urlString: String
    let reloadToken: Int

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = true
        loadRequest(into: web)
        return web
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        if context.coordinator.lastURL != urlString || context.coordinator.lastToken != reloadToken {
            context.coordinator.lastURL = urlString
            context.coordinator.lastToken = reloadToken
            loadRequest(into: webView)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    private func loadRequest(into webView: WKWebView) {
        var clean = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.lowercased().hasPrefix("http://") && !clean.lowercased().hasPrefix("https://") {
            clean = "https://" + clean
        }
        guard let url = URL(string: clean) else { return }
        webView.load(URLRequest(url: url))
    }

    final class Coordinator {
        var lastURL: String = ""
        var lastToken: Int = -1
    }
}

/// Interactive draggable & drag-resizable Web Card directly embedded on the infinite canvas.
struct CanvasWebCardView: View {
    let item: CanvasWebCardItem
    let isInteractive: Bool
    let onUpdate: (CanvasWebCardItem) -> Void
    let onDelete: () -> Void

    @State private var dragOffset: CGSize = .zero
    @State private var isDragging = false
    @State private var liveSizeDelta: CGSize = .zero
    @State private var isResizing = false
    @State private var urlDraft: String = ""
    @State private var reloadToken: Int = 0

    private let handlePad: CGFloat = 20
    private var effectiveW: CGFloat { max(300, min(1400, CGFloat(item.width) + liveSizeDelta.width)) }
    private var effectiveH: CGFloat { max(220, min(1400, CGFloat(item.height) + liveSizeDelta.height)) }

    var body: some View {
        let centerX = CGFloat(item.x) + effectiveW * 0.5 + dragOffset.width
        let centerY = CGFloat(item.y) + effectiveH * 0.5 + dragOffset.height

        ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                // Glass header bar (draggable in CanvasObjectsSpace -> zero lag/ghosting!)
                HStack(spacing: 8) {
                    Image(systemName: "globe")
                        .font(.caption.bold())
                        .foregroundStyle(Color.accentColor)

                    if isInteractive {
                        TextField("输入网址...", text: $urlDraft)
                            .font(.caption)
                            .textFieldStyle(.plain)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onSubmit {
                                var copy = item
                                copy.urlString = urlDraft
                                onUpdate(copy)
                                reloadToken += 1
                            }
                    } else {
                        Text(item.title.isEmpty ? item.urlString : item.title)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Spacer()
                    }

                    Button {
                        reloadToken += 1
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption)
                    }
                    .buttonStyle(.tactile(0.90))

                    if isInteractive {
                        Button {
                            var copy = item
                            copy.width = max(300, min(1400, copy.width * 1.15))
                            copy.height = max(220, min(1400, copy.height * 1.15))
                            onUpdate(copy)
                        } label: {
                            Image(systemName: "plus.magnifyingglass")
                                .font(.caption)
                        }
                        .buttonStyle(.tactile(0.90))

                        Button {
                            var copy = item
                            copy.width = max(300, min(1400, copy.width * 0.88))
                            copy.height = max(220, min(1400, copy.height * 0.88))
                            onUpdate(copy)
                        } label: {
                            Image(systemName: "minus.magnifyingglass")
                                .font(.caption)
                        }
                        .buttonStyle(.tactile(0.90))

                        Button(role: .destructive, action: onDelete) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.tactile(0.90))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(.ultraThinMaterial)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 3, coordinateSpace: .named("CanvasObjectsSpace"))
                        .onChanged { val in
                            guard isInteractive else { return }
                            isDragging = true
                            dragOffset = val.translation
                        }
                        .onEnded { val in
                            guard isInteractive else { return }
                            isDragging = false
                            var copy = item
                            copy.x += Double(val.translation.width)
                            copy.y += Double(val.translation.height)
                            onUpdate(copy)
                            dragOffset = .zero
                        }
                )

                Divider()

                EmbeddedWKWebView(urlString: item.urlString, reloadToken: reloadToken)
                    .allowsHitTesting(isInteractive && !isDragging && !isResizing)
            }
            .frame(width: effectiveW, height: effectiveH)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(isInteractive ? Color(hex: "#007AFF").opacity(0.6) : Color.primary.opacity(0.14), lineWidth: isInteractive ? 1.8 : 1)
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
                                var copy = item
                                copy.width = max(300, min(1400, item.width + Double(val.translation.width)))
                                copy.height = max(220, min(1400, item.height + Double(val.translation.height)))
                                onUpdate(copy)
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
        .onAppear { urlDraft = item.urlString }
    }
}
