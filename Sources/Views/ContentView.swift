import SwiftUI

struct ShareableFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct ActivityShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let popover = controller.popoverPresentationController {
            let anchorView = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
                .first(where: \.isKeyWindow)?
                .rootViewController?.view ?? controller.view
            popover.sourceView = anchorView
            let bounds = anchorView?.bounds ?? CGRect(x: 0, y: 0, width: 320, height: 320)
            popover.sourceRect = CGRect(
                x: bounds.midX,
                y: bounds.midY,
                width: 1,
                height: 1
            )
            popover.permittedArrowDirections = []
        }
        let sharedURL = url
        controller.completionWithItemsHandler = { _, _, _, _ in
            // Safely clean up per-export temporary folder once sharing finishes or cancels
            if sharedURL.path.contains("/InkNoteExports/") {
                let parent = sharedURL.deletingLastPathComponent()
                DispatchQueue.global(qos: .utility).async {
                    try? FileManager.default.removeItem(at: sharedURL)
                    if parent.lastPathComponent != "InkNoteExports" {
                        let contents = (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? []
                        if contents.isEmpty {
                            try? FileManager.default.removeItem(at: parent)
                        }
                    }
                }
            }
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct ContentView: View {
    @EnvironmentObject private var store: DraftStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var activeDraftId: UUID? = nil
    @State private var isProcessingIncoming = false
    @State private var incomingStatusToast: String? = nil
    @State private var incomingToastIsError: Bool = false
    @State private var toastDismissTask: Task<Void, Never>? = nil
    @State private var toastSwipeOffsetY: CGFloat = 0
    @GestureState private var isToastDragging = false
    @State private var incomingLayoutDirection: ScanLayoutDirection = .horizontal
    @State private var incomingRememberLayoutDefault: Bool = false

    private var activeCanvasDraft: Draft? {
        guard let id = activeDraftId, let d = store.draft(for: id) else { return nil }
        return (d.kind == .infinite || d.kind == .vertical) ? d : nil
    }

    private var latestCanvasDraft: Draft? {
        store.drafts.first(where: { !$0.isTrashed && ($0.kind == .infinite || $0.kind == .vertical) })
    }

    var body: some View {
        ZStack {
            if let draftId = activeDraftId, let activeDraft = store.draft(for: draftId), !activeDraft.isTrashed {
                switch activeDraft.kind {
                case .infinite, .vertical:
                    CanvasWorkspaceView(draftId: draftId) {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            activeDraftId = nil
                        }
                    }
                    .id(draftId)
                    .transition(.opacity)

                case .pagedPDF:
                    PagedPDFEditorView(draftId: draftId) {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            activeDraftId = nil
                        }
                    }
                    .id(draftId)
                    .transition(.opacity)

                case .document:
                    TextDocumentEditorView(draftId: draftId) {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            activeDraftId = nil
                        }
                    }
                    .id(draftId)
                    .transition(.opacity)
                }
            } else {
                HomeGalleryView { draftId in
                    withAnimation(.easeInOut(duration: 0.22)) {
                        activeDraftId = draftId
                    }
                }
                .transition(.opacity)
            }

            // Liquid Glass Incoming Shared File Overlay (when user shares PDF / Word / Image from Files / WPS / WeChat)
            if let incoming = store.pendingIncomingFile {
                Color.black.opacity(0.25)
                    .ignoresSafeArea()
                    .onTapGesture {
                        if !isProcessingIncoming {
                            store.dismissPendingIncomingFile(deleteStagedFile: true)
                        }
                    }

                incomingFileGlassCard(incoming)
                    .transition(.inkMaterialize(anchor: .center, reduceMotion: reduceMotion))
                    .zIndex(99)
            }

            // Transient Liquid Glass Status Toast (Sonner-style: enters from bottom, swipe down to dismiss!)
            if let toast = incomingStatusToast {
                VStack {
                    Spacer()
                    HStack(spacing: 8) {
                        Image(systemName: incomingToastIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(incomingToastIsError ? Color.orange : Color.green)
                        Text(toast)
                            .font(.subheadline.weight(.medium))
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .liquidGlassPill(interactive: false)
                    .offset(y: toastSwipeOffsetY)
                    .gesture(
                        DragGesture(minimumDistance: 4, coordinateSpace: .global)
                            .updating($isToastDragging) { _, state, _ in
                                state = true
                            }
                            .onChanged { val in
                                let dy = val.translation.height
                                toastSwipeOffsetY = dy >= 0 ? dy : InkPhysics.rubberBand(overshoot: dy, dimension: 80)
                            }
                            .onEnded { val in
                                if val.translation.height > 36 || val.predictedEndTranslation.height > 80 {
                                    toastDismissTask?.cancel()
                                    withAnimation(InkMotion.adaptive(InkMotion.toast, reduceMotion: reduceMotion)) {
                                        incomingStatusToast = nil
                                        toastSwipeOffsetY = 0
                                    }
                                } else {
                                    withAnimation(InkMotion.adaptive(InkMotion.momentumSnap, reduceMotion: reduceMotion)) {
                                        toastSwipeOffsetY = 0
                                    }
                                }
                            }
                    )
                    .onChange(of: isToastDragging) { _, active in
                        if !active && toastSwipeOffsetY != 0 {
                            withAnimation(InkMotion.adaptive(InkMotion.momentumSnap, reduceMotion: reduceMotion)) {
                                toastSwipeOffsetY = 0
                            }
                        }
                    }
                    .padding(.bottom, 34)
                }
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                .zIndex(100)
            }
        }
        .statusBarHidden(!store.settings.showStatusBar)
        .animation(InkMotion.adaptive(InkMotion.popover, reduceMotion: reduceMotion), value: store.pendingIncomingFile?.id)
        .animation(InkMotion.adaptive(InkMotion.toast, reduceMotion: reduceMotion), value: incomingStatusToast)
        .onChange(of: store.pendingIncomingFile?.id, initial: true) { _, newId in
            if newId != nil {
                let targetCanvas = activeCanvasDraft ?? latestCanvasDraft
                let targetIsVertical = (targetCanvas?.sizePreset == .verticalInfinite || targetCanvas?.kind == .vertical)
                incomingLayoutDirection = targetIsVertical ? .vertical : store.settings.scanLayoutDirection
                incomingRememberLayoutDefault = false
            }
        }
        .onChange(of: store.incomingErrorMessage, initial: true) { _, err in
            if let err {
                showToast(err, isError: true)
                store.incomingErrorMessage = nil
            }
        }
        .onChange(of: store.pendingDeepLinkDraftId, initial: true) { _, targetId in
            if let targetId, let d = store.draft(for: targetId), !d.isTrashed {
                withAnimation(.easeInOut(duration: 0.22)) {
                    activeDraftId = targetId
                }
                store.pendingDeepLinkDraftId = nil
            }
        }
    }

    @ViewBuilder
    private func incomingFileGlassCard(_ file: IncomingSharedFile) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: iconForExtension(file.fileExtension))
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(colorForExtension(file.fileExtension).gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text("收到分享文件")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(file.fileExtension == "dat" ? file.displayName : "\(file.displayName).\(file.fileExtension)")
                        .font(.headline)
                        .lineLimit(2)
                }
                Spacer()
                Button {
                    store.dismissPendingIncomingFile(deleteStagedFile: true)
                } label: {
                    Image(systemName: "xmark")
                        .font(.subheadline.bold())
                        .foregroundStyle(.primary)
                        .frame(width: 32, height: 32)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.liquidGlassPress)
                .disabled(isProcessingIncoming)
            }

            if isProcessingIncoming {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在解析并贴入画布，请稍候...")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 18)
            } else {
                VStack(spacing: 10) {
                    // Multi-page layout direction picker (Vertical vs Horizontal) for PDF & Word/Office shares
                    if file.isPDF || file.isOfficeOrRichDoc {
                        VStack(alignment: .leading, spacing: 8) {
                            ViewThatFits(in: .horizontal) {
                                HStack {
                                    Label("多页画布排布方向", systemImage: "square.grid.2x2")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    LiquidGlassTravellingTabs(
                                        items: [ScanLayoutDirection.vertical, ScanLayoutDirection.horizontal],
                                        selection: $incomingLayoutDirection,
                                        title: { $0 == .vertical ? "竖向（上→下）" : "横向（左→右）" },
                                        compact: true,
                                        embeddedInGlass: true
                                    )
                                }
                                VStack(alignment: .leading, spacing: 6) {
                                    Label("多页画布排布方向", systemImage: "square.grid.2x2")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    LiquidGlassTravellingTabs(
                                        items: [ScanLayoutDirection.vertical, ScanLayoutDirection.horizontal],
                                        selection: $incomingLayoutDirection,
                                        title: { $0 == .vertical ? "竖向（上→下）" : "横向（左→右）" },
                                        compact: true,
                                        embeddedInGlass: true
                                    )
                                }
                            }

                            if let target = (activeCanvasDraft ?? latestCanvasDraft),
                               (target.sizePreset == .verticalInfinite || target.kind == .vertical),
                               incomingLayoutDirection == .horizontal {
                                HStack(spacing: 6) {
                                    Image(systemName: "info.circle.fill")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                    Text("目标画布为竖向长画布，横向排布将自动升级为无限画布以防裁切")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }

                            if store.settings.askImportLayoutDirection {
                                HStack(spacing: 8) {
                                    Text("设为默认不再询问")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    LiquidGlassSwitch(isOn: $incomingRememberLayoutDefault, tint: .accentColor, compact: true)
                                }
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    if let currentCanvas = activeCanvasDraft {
                        incomingActionButton(
                            title: "贴到当前画布「\(currentCanvas.displayTitle)」",
                            subtitle: "转为高清页面贴入画布，直接用 Apple Pencil 涂写批注",
                            icon: "doc.on.clipboard.fill",
                            tint: .accentColor,
                            primary: true
                        ) {
                            performPaste(file: file, into: currentCanvas.id, asCard: false, useActiveViewport: true)
                        }

                        if file.isPDF || file.isOfficeOrRichDoc {
                            incomingActionButton(
                                title: "作为可滚动文档卡片贴到当前画布",
                                subtitle: "保留原文件可上下翻阅，随时一键转为可涂写图片",
                                icon: "rectangle.inset.filled.and.person.filled",
                                tint: .indigo,
                                primary: false
                            ) {
                                performPaste(file: file, into: currentCanvas.id, asCard: true, useActiveViewport: true)
                            }
                        }
                    } else {
                        if let latest = latestCanvasDraft {
                            incomingActionButton(
                                title: "贴到最近画布「\(latest.displayTitle)」",
                                subtitle: "自动打开并贴入画布中心，可直接手写批注",
                                icon: "doc.on.clipboard.fill",
                                tint: .accentColor,
                                primary: true
                            ) {
                                activeDraftId = latest.id
                                performPaste(file: file, into: latest.id, asCard: false, useActiveViewport: false)
                            }
                        }

                        incomingActionButton(
                            title: "新建画布并贴入该文件",
                            subtitle: "创建新的无限画布，立即把文档页面贴入画布",
                            icon: "plus.rectangle.on.rectangle",
                            tint: .teal,
                            primary: latestCanvasDraft == nil
                        ) {
                            let created = store.createDraft(kind: .infinite, title: file.displayName)
                            activeDraftId = created.id
                            performPaste(file: file, into: created.id, asCard: false, useActiveViewport: false, createdDraftToCleanupOnFailure: created.id)
                        }
                    }

                    if file.isPDF || file.isPlainTextOrMarkdown || file.isBackupJSON {
                        incomingActionButton(
                            title: file.isPDF ? "导入为独立分页 PDF 笔记本" : (file.isBackupJSON ? "恢复 JSON 备份" : "导入为独立 Markdown 文档"),
                            subtitle: "以原生分页/文档视图单独打开",
                            icon: "folder.badge.plus",
                            tint: .orange,
                            primary: false
                        ) {
                            guard !isProcessingIncoming else { return }
                            isProcessingIncoming = true
                            let stagedURL = file.stagedURL
                            Task { @MainActor in
                                defer { isProcessingIncoming = false }
                                do {
                                    let res = try store.importFile(from: stagedURL)
                                    store.dismissPendingIncomingFile(deleteStagedFile: true)
                                    if let newId = res.createdDraftId {
                                        activeDraftId = newId
                                    }
                                    showToast(res.message)
                                } catch {
                                    store.dismissPendingIncomingFile(deleteStagedFile: true)
                                    showToast("导入失败：\(error.localizedDescription)", isError: true)
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(22)
        .frame(maxWidth: 440)
        .liquidGlassCard(cornerRadius: 30, interactive: false)
        .padding(.horizontal, 16)
    }

    private func incomingActionButton(title: String, subtitle: String, icon: String, tint: Color, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(primary ? .white : tint)
                    .frame(width: 36, height: 36)
                    .background(primary ? tint : tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(primary ? tint.opacity(0.12) : Color.primary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(primary ? tint.opacity(0.35) : Color.primary.opacity(0.08), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.tactile(0.97))
    }

    private func performPaste(
        file: IncomingSharedFile,
        into draftId: UUID,
        asCard: Bool,
        useActiveViewport: Bool,
        createdDraftToCleanupOnFailure: UUID? = nil
    ) {
        isProcessingIncoming = true
        let chosenDirection = incomingLayoutDirection
        if (file.isPDF || file.isOfficeOrRichDoc) && incomingRememberLayoutDefault {
            store.settings.scanLayoutDirection = chosenDirection
            store.settings.askImportLayoutDirection = false
            store.saveSettings()
        }
        let pasteCenter: CGPoint? = useActiveViewport ? store.activeViewportCenter : nil
        Task {
            let msg = await store.pasteFileOntoCanvas(
                file,
                draftId: draftId,
                at: pasteCenter,
                asInteractiveCard: asCard,
                layoutDirection: chosenDirection
            )
            await MainActor.run {
                isProcessingIncoming = false
                let failed = msg.hasPrefix("无法") || msg.hasPrefix("未找到") || msg.hasPrefix("目标画布已")
                if failed, let createdId = createdDraftToCleanupOnFailure {
                    if activeDraftId == createdId { activeDraftId = nil }
                    store.permanentlyDeleteDraft(draftId: createdId)
                }
                store.dismissPendingIncomingFile(deleteStagedFile: true)
                showToast(msg, isError: failed)
            }
        }
    }

    private func showToast(_ text: String, isError: Bool = false) {
        toastDismissTask?.cancel()
        toastSwipeOffsetY = 0
        incomingToastIsError = isError
        incomingStatusToast = text
        toastDismissTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: isError ? 4_500_000_000 : 3_200_000_000)
            guard !Task.isCancelled else { return }
            if incomingStatusToast == text {
                incomingStatusToast = nil
            }
        }
    }

    private func iconForExtension(_ ext: String) -> String {
        switch ext.lowercased() {
        case "pdf": return "doc.richtext.fill"
        case "doc", "docx", "rtf", "wps": return "doc.text.fill"
        case "ppt", "pptx", "dps": return "rectangle.on.rectangle.angled"
        case "xls", "xlsx", "et": return "tablecells.fill"
        case "png", "jpg", "jpeg", "heic", "webp": return "photo.fill"
        default: return "doc.fill"
        }
    }

    private func colorForExtension(_ ext: String) -> Color {
        switch ext.lowercased() {
        case "pdf": return .red
        case "doc", "docx", "rtf", "wps": return .blue
        case "ppt", "pptx", "dps": return .orange
        case "xls", "xlsx", "et": return .green
        case "png", "jpg", "jpeg", "heic", "webp": return .purple
        default: return .indigo
        }
    }
}
