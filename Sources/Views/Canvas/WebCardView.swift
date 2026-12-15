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

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.stopLoading()
        webView.pauseAllMediaPlayback()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.loadHTMLString("", baseURL: nil)
    }

    private func loadRequest(into webView: WKWebView) {
        var clean = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let lower = clean.lowercased()
        if !lower.hasPrefix("http://") && !lower.hasPrefix("https://") {
            clean = "https://" + clean
        }
        guard let url = URL(string: clean),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return }
        webView.load(URLRequest(url: url))
    }

    final class Coordinator {
        var lastURL: String = ""
        var lastToken: Int = -1
    }
}

/// Interactive draggable & 4-corner drag-resizable Web Card directly embedded on the infinite canvas.
struct CanvasWebCardView: View {
    let item: CanvasWebCardItem
    let isInteractive: Bool
    let isSelected: Bool
    let canvasZoomScale: CGFloat
    let onSelect: () -> Void
    let onUpdate: (CanvasWebCardItem) -> Void
    let onDuplicate: () -> Void
    let onDelete: () -> Void

    @State private var dragOffset: CGSize = .zero
    @State private var isDragging = false
    @State private var liveRectDelta: CGRect = .zero
    @State private var isResizing = false
    @State private var isEditingURL = false
    @FocusState private var isURLFocused: Bool
    @State private var urlDraft: String = ""
    @State private var reloadToken: Int = 0
    @GestureState private var isDragGestureActive = false
    @GestureState private var isResizeGestureActive = false

    private let handlePad: CGFloat = 34
    private var effectiveW: CGFloat { max(240, min(1400, CGFloat(item.width) + liveRectDelta.width)) }
    private var effectiveH: CGFloat { max(180, min(1400, CGFloat(item.height) + liveRectDelta.height)) }
    private var handleScale: CGFloat { max(0.28, min(1.85, 1.0 / max(0.35, canvasZoomScale))) }
    private var isTransforming: Bool { isDragging || isResizing }

    private func normalizedURLString(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            return trimmed
        }
        return "https://" + trimmed
    }

    private func commitAndLoadURL() {
        let normalized = normalizedURLString(urlDraft)
        guard !normalized.isEmpty else {
            urlDraft = item.urlString
            isURLFocused = false
            isEditingURL = false
            return
        }
        urlDraft = normalized
        var copy = item
        copy.urlString = normalized
        onUpdate(copy)
        reloadToken += 1
        isURLFocused = false
        isEditingURL = false
    }

    var body: some View {
        let centerX = CGFloat(item.x) + CGFloat(item.width) * 0.5 + dragOffset.width + liveRectDelta.origin.x
        let centerY = CGFloat(item.y) + CGFloat(item.height) * 0.5 + dragOffset.height + liveRectDelta.origin.y

        ZStack {
            webStage
            webFloatingTopBar
        }
        .position(x: centerX, y: centerY)
        .transaction { txn in
            if isTransforming { txn.animation = nil }
        }
        .zIndex(isSelected ? 52 : 2)
        .onAppear { urlDraft = item.urlString }
        .onChange(of: item.urlString) { _, newURL in
            if !isEditingURL && urlDraft != newURL {
                urlDraft = newURL
            }
        }
        .onChange(of: isSelected) { _, sel in
            if !sel {
                isEditingURL = false
                isURLFocused = false
            }
        }
        .onChange(of: isDragGestureActive) { _, active in
            if !active && (isDragging || dragOffset != .zero) {
                isDragging = false
                dragOffset = .zero
            }
        }
        .onChange(of: isResizeGestureActive) { _, active in
            if !active && (isResizing || liveRectDelta != .zero) {
                isResizing = false
                liveRectDelta = .zero
            }
        }
    }

    private var webHeaderBar: some View {
        let showBlue = isInteractive && isSelected
        let editingActive = showBlue && isEditingURL

        return HStack(spacing: 8) {
            Image(systemName: "globe")
                .font(.caption.bold())
                .foregroundStyle(Color.accentColor)

            if editingActive {
                TextField("输入网址...", text: $urlDraft)
                    .font(.caption)
                    .textFieldStyle(.plain)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .focused($isURLFocused)
                    .onSubmit {
                        commitAndLoadURL()
                    }

                Button {
                    commitAndLoadURL()
                } label: {
                    Text("载入")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.accentColor, in: Capsule())
                }
                .buttonStyle(.plain)
            } else {
                Text(item.title.isEmpty ? item.urlString : item.title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial)
    }

    private var webStage: some View {
        let stageW = effectiveW + handlePad * 2
        let stageH = effectiveH + handlePad * 2
        let showBlue = isInteractive && isSelected
        let editingActive = showBlue && isEditingURL

        return ZStack {
            VStack(spacing: 0) {
                webHeaderBar
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        guard isInteractive && !editingActive else { return }
                        onSelect()
                        urlDraft = item.urlString
                        isEditingURL = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { isURLFocused = true }
                    }
                    .onTapGesture(count: 1) {
                        guard isInteractive && !editingActive else { return }
                        withAnimation(InkMotion.popover) { onSelect() }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 2, coordinateSpace: .named("CanvasObjectsSpace"))
                            .updating($isDragGestureActive) { _, state, _ in
                                state = true
                            }
                            .onChanged { val in
                                guard isInteractive && !editingActive else { return }
                                if !isSelected { onSelect() }
                                isDragging = true
                                dragOffset = val.translation
                            }
                            .onEnded { val in
                                guard isInteractive && !editingActive else { return }
                                isDragging = false
                                var copy = item
                                copy.x += Double(val.translation.width)
                                copy.y += Double(val.translation.height)
                                onUpdate(copy)
                                dragOffset = .zero
                            },
                        including: editingActive ? .subviews : .all
                    )

                Divider()

                EmbeddedWKWebView(urlString: item.urlString, reloadToken: reloadToken)
                    .allowsHitTesting(isInteractive && !isTransforming)
            }
            .frame(width: effectiveW, height: effectiveH)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(showBlue ? Color(hex: "#007AFF") : Color.primary.opacity(0.14), lineWidth: showBlue ? 1.8 : 1)
                    .allowsHitTesting(false)
            )
            .shadow(color: .black.opacity(0.12), radius: 12, y: 5)

            if showBlue {
                webCornerHandle(signX: -1, signY: -1, color: Color(hex: "#007AFF"))
                    .position(x: handlePad, y: handlePad)
                webCornerHandle(signX: 1, signY: -1, color: Color(hex: "#007AFF"))
                    .position(x: handlePad + effectiveW, y: handlePad)
                webCornerHandle(signX: -1, signY: 1, color: Color(hex: "#007AFF"))
                    .position(x: handlePad, y: handlePad + effectiveH)
                webCornerHandle(signX: 1, signY: 1, color: Color(hex: "#34C759"))
                    .position(x: handlePad + effectiveW, y: handlePad + effectiveH)
            }
        }
        .frame(width: stageW, height: stageH)
    }

    @ViewBuilder
    private var webFloatingTopBar: some View {
        if isInteractive && isSelected && !isTransforming {
            let barScale = max(0.32, min(1.75, 1.0 / max(0.35, canvasZoomScale)))
            let offsetY = -(effectiveH * 0.5 + 24 + 16 * barScale)

            HStack(spacing: 2) {
                ProdraftsToolbarIconButton(icon: isEditingURL ? "checkmark.circle.fill" : "pencil", isActive: isEditingURL) {
                    if isEditingURL {
                        commitAndLoadURL()
                    } else {
                        urlDraft = item.urlString
                        isEditingURL = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { isURLFocused = true }
                    }
                }
                .help("编辑网址")

                ProdraftsToolbarIconButton(icon: "arrow.clockwise") {
                    reloadToken += 1
                }
                .help("刷新网页")

                Divider().frame(height: 18).padding(.horizontal, 3)

                ProdraftsToolbarIconButton(icon: "plus.square.on.square") {
                    onDuplicate()
                }

                ProdraftsToolbarIconButton(icon: "trash", tint: .red) {
                    onDelete()
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .canvasFloatingBarSurface()
            .scaleEffect(barScale, anchor: .bottom)
            .offset(y: offsetY)
            .transition(.inkMaterialize(anchor: .bottom))
        }
    }

    private func webCornerHandle(signX: CGFloat, signY: CGFloat, color: Color) -> some View {
        let hitSide = min(48 * handleScale, max(28, min(effectiveW, effectiveH) * 0.42))
        return ProdraftsSelectionDot(color: color, size: 11 * min(1.3, handleScale))
            .frame(width: hitSide, height: hitSide)
            .contentShape(Circle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("CanvasObjectsSpace"))
                    .updating($isResizeGestureActive) { _, state, _ in
                        state = true
                    }
                    .onChanged { val in
                        isResizing = true
                        let anchorX = signX > 0 ? CGFloat(item.x) : CGFloat(item.x + item.width)
                        let anchorY = signY > 0 ? CGFloat(item.y) : CGFloat(item.y + item.height)
                        let cornerX = signX > 0 ? CGFloat(item.x + item.width) : CGFloat(item.x)
                        let cornerY = signY > 0 ? CGFloat(item.y + item.height) : CGFloat(item.y)
                        let desiredW = ((val.location.x + (cornerX - val.startLocation.x)) - anchorX) * signX
                        let desiredH = ((val.location.y + (cornerY - val.startLocation.y)) - anchorY) * signY
                        let newW = max(240, min(1400, desiredW))
                        let newH = max(180, min(1400, desiredH))
                        let dw = newW - CGFloat(item.width)
                        let dh = newH - CGFloat(item.height)
                        liveRectDelta = CGRect(x: dw * 0.5 * signX, y: dh * 0.5 * signY, width: dw, height: dh)
                    }
                    .onEnded { _ in
                        var copy = item
                        let newW = max(240, min(1400, item.width + Double(liveRectDelta.width)))
                        let newH = max(180, min(1400, item.height + Double(liveRectDelta.height)))
                        let newCX = item.x + item.width * 0.5 + Double(liveRectDelta.origin.x)
                        let newCY = item.y + item.height * 0.5 + Double(liveRectDelta.origin.y)
                        copy.width = newW
                        copy.height = newH
                        copy.x = newCX - newW * 0.5
                        copy.y = newCY - newH * 0.5
                        onUpdate(copy)
                        liveRectDelta = .zero
                        isResizing = false
                    }
            )
    }
}
