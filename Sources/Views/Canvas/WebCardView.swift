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

/// Interactive draggable & resizable Web Card directly embedded on the infinite canvas.
struct CanvasWebCardView: View {
    let item: CanvasWebCardItem
    let isInteractive: Bool
    let onUpdate: (CanvasWebCardItem) -> Void
    let onDelete: () -> Void

    @State private var dragOffset: CGSize = .zero
    @State private var urlDraft: String = ""
    @State private var reloadToken: Int = 0

    var body: some View {
        VStack(spacing: 0) {
            // Glass header bar (draggable)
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
                .buttonStyle(.plain)

                if isInteractive {
                    Button {
                        var copy = item
                        copy.width = max(320, min(900, copy.width * 1.15))
                        copy.height = max(240, min(800, copy.height * 1.15))
                        onUpdate(copy)
                    } label: {
                        Image(systemName: "plus.magnifyingglass")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)

                    Button {
                        var copy = item
                        copy.width = max(320, min(900, copy.width * 0.88))
                        copy.height = max(240, min(800, copy.height * 0.88))
                        onUpdate(copy)
                    } label: {
                        Image(systemName: "minus.magnifyingglass")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)

                    Button(role: .destructive, action: onDelete) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(.ultraThinMaterial)
            .contentShape(Rectangle())
            .gesture(
                DragGesture()
                    .onChanged { val in
                        guard isInteractive else { return }
                        dragOffset = val.translation
                    }
                    .onEnded { val in
                        guard isInteractive else { return }
                        var copy = item
                        copy.x += Double(val.translation.width)
                        copy.y += Double(val.translation.height)
                        onUpdate(copy)
                        dragOffset = .zero
                    }
            )

            Divider()

            EmbeddedWKWebView(urlString: item.urlString, reloadToken: reloadToken)
                .allowsHitTesting(isInteractive)
        }
        .frame(width: CGFloat(item.width), height: CGFloat(item.height))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(isInteractive ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.14), lineWidth: isInteractive ? 1.8 : 1)
        )
        .shadow(color: .black.opacity(0.12), radius: 12, y: 5)
        .position(
            x: CGFloat(item.x) + CGFloat(item.width) / 2 + dragOffset.width,
            y: CGFloat(item.y) + CGFloat(item.height) / 2 + dragOffset.height
        )
        .onAppear { urlDraft = item.urlString }
    }
}
