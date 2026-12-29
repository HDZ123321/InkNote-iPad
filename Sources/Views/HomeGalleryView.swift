import SwiftUI
import UniformTypeIdentifiers

struct HomeGalleryView: View {
    @EnvironmentObject private var store: DraftStore
    @Environment(\.colorScheme) private var colorScheme
    let onOpenDraft: (UUID) -> Void

    @State private var isGridView = true
    @State private var isSelectMode = false
    @State private var selectedIds: Set<UUID> = []

    @State private var isShowingImporter = false
    @State private var isShowingSettings = false
    @State private var isShowingNewDraftSheet = false
    @State private var isShowingFolderSheet = false
    @State private var newFolderName = ""
    @State private var renamingFolder: Folder? = nil
    @State private var renameFolderText = ""
    @State private var deletingFolder: Folder? = nil
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var renamingDraft: Draft?
    @State private var renameText = ""

    @State private var backupShareFile: ShareableFile?
    @State private var toastMessage: String?
    @State private var toastIsError: Bool = false
    @State private var toastDismissTask: Task<Void, Never>? = nil
    @State private var isDropTargeted: Bool = false
    @State private var isExpandedCompactSearch: Bool = false
    @State private var trashActionDraft: Draft? = nil
    @State private var permanentDeleteDraft: Draft? = nil
    @State private var isConfirmingEmptyTrash = false
    @State private var isConfirmingBatchPermanentDelete = false
    @State private var isImportingDocument = false
    @State private var pendingImportURL: URL? = nil
    @State private var searchInput: String = ""
    @State private var searchDebounceTask: Task<Void, Never>? = nil
    @State private var undoTrashedDraftIds: [UUID] = []
    @State private var undoTrashToastMessage: String? = nil
    @State private var undoTrashToastTask: Task<Void, Never>? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        attachSheetsAndAlerts(attachTrashDialogs(mainGalleryContent))
    }

    private func gridColumns(isNarrow: Bool) -> [GridItem] {
        [GridItem(.adaptive(minimum: isNarrow ? 142 : 175, maximum: 220), spacing: isNarrow ? 16 : 22)]
    }

    @ViewBuilder
    private func batchSelectionBar(displayedDrafts: [Draft], hPad: CGFloat) -> some View {
        let allDisplayedIds = Set(displayedDrafts.map(\.id))
        let allSelected = !allDisplayedIds.isEmpty && allDisplayedIds.isSubset(of: selectedIds)
        let selectedDraftsList = displayedDrafts.filter { selectedIds.contains($0.id) }
        let allSelectedFavorited = !selectedDraftsList.isEmpty && selectedDraftsList.allSatisfy(\.isFavorite)

        HStack(spacing: 14) {
            Text("已选择 \(selectedIds.count) 项")
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()

            Button(allSelected ? "取消全选" : "全选") {
                if allSelected {
                    selectedIds.removeAll()
                } else {
                    selectedIds = allDisplayedIds
                }
            }
            .font(.subheadline.weight(.medium))
            .disabled(allDisplayedIds.isEmpty)

            Spacer()

            if store.homeTab == .trash {
                Button("还原") {
                    let count = selectedIds.count
                    for id in selectedIds {
                        store.restoreFromTrash(draftId: id)
                    }
                    selectedIds.removeAll()
                    isSelectMode = false
                    if count > 0 {
                        showGalleryToast("已还原 \(count) 份草稿")
                    }
                }
                .disabled(selectedIds.isEmpty)
            } else {
                if !store.folders.isEmpty {
                    Menu("移动到分类") {
                        Button("未分类") {
                            store.moveDrafts(selectedIds, toFolder: nil)
                            selectedIds.removeAll()
                            isSelectMode = false
                        }
                        ForEach(store.folders) { folder in
                            Button(folder.name) {
                                store.moveDrafts(selectedIds, toFolder: folder.id)
                                selectedIds.removeAll()
                                isSelectMode = false
                            }
                        }
                    }
                    .font(.subheadline.weight(.medium))
                    .disabled(selectedDraftsList.isEmpty)
                }

                Button(allSelectedFavorited ? "取消收藏" : "收藏") {
                    let targetFav = !allSelectedFavorited
                    for d in selectedDraftsList where d.isFavorite != targetFav {
                        store.toggleFavorite(draftId: d.id)
                    }
                    selectedIds.removeAll()
                    isSelectMode = false
                }
                .disabled(selectedDraftsList.isEmpty)
            }

            Button(store.homeTab == .trash ? "永久删除" : "移到废纸篓", role: .destructive) {
                if store.homeTab == .trash {
                    isConfirmingBatchPermanentDelete = true
                } else {
                    let movedIds = Array(selectedIds)
                    for id in movedIds {
                        store.moveToTrash(draftId: id)
                    }
                    selectedIds.removeAll()
                    isSelectMode = false
                    presentUndoTrashToast(ids: movedIds, label: "已将 \(movedIds.count) 份草稿移入废纸篓")
                }
            }
            .disabled(selectedIds.isEmpty)

            Button("完成") {
                selectedIds.removeAll()
                isSelectMode = false
            }
            .bold()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .liquidGlassPill(interactive: false)
        .padding(.horizontal, hPad)
        .padding(.bottom, 16)
    }

    private var emptyGalleryStateView: some View {
        let isSearching = !store.searchText.isEmpty
        let titleText: String = {
            if isSearching { return "未找到匹配草稿" }
            switch store.homeTab {
            case .trash: return "废纸篓为空"
            case .favorites: return "还没有收藏的草稿"
            case .drafts: return "开启一张新的灵感画布"
            }
        }()
        let subtitleText: String = {
            if isSearching { return "支持搜索标题、文本框、思维导图和已识别的手写笔记内容" }
            if store.homeTab == .trash {
                return "移入废纸篓的文稿会暂时保留在这里，随时可以还原"
            }
            return "支持无限无边画布、A4/B5 学科纸张、PDF 批注、Word 导入与 AI 深度联动"
        }()

        return VStack(spacing: 18) {
            if !isSearching && store.homeTab != .trash {
                LiquidGlassBrandIconView(size: 78, showShimmer: true)
            } else {
                LiquidGlassIconBadge(
                    systemName: isSearching ? "magnifyingglass" : "trash.fill",
                    tint: isSearching ? .blue : .pink,
                    secondaryTint: isSearching ? .indigo : .red,
                    size: 64,
                    iconScale: 0.44,
                    cornerRadius: 18
                )
            }

            VStack(spacing: 6) {
                Text(titleText)
                    .font(.title3.bold())
                    .foregroundStyle(.primary)

                Text(subtitleText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }

            if !isSearching && store.homeTab != .trash {
                HStack(spacing: 12) {
                    Button {
                        isShowingNewDraftSheet = true
                    } label: {
                        Label("新建画布 / 文稿", systemImage: "plus")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 20)
                            .frame(height: 44)
                            .background(Color.accentColor.gradient, in: Capsule())
                            .overlay(
                                Capsule().strokeBorder(Color.white.opacity(0.45), lineWidth: 0.9)
                            )
                            .shadow(color: Color.accentColor.opacity(0.30), radius: 10, y: 4)
                    }
                    .buttonStyle(.liquidGlassPress)

                    Button {
                        isShowingImporter = true
                    } label: {
                        Label("导入 PDF / Word", systemImage: "square.and.arrow.down")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 18)
                            .frame(height: 44)
                            .liquidGlassPill(interactive: false)
                    }
                    .buttonStyle(.liquidGlassPress)
                    .disabled(isImportingDocument)
                }
                .padding(.top, 4)
            }
        }
        .padding(.horizontal, 36)
        .padding(.vertical, 34)
        .liquidGlassCard(cornerRadius: 32, interactive: false)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 26)
        .padding(.top, 56)
    }

    private func formattedSearchSnippet(for draft: Draft) -> String? {
        guard !store.searchText.isEmpty,
              let hit = draft.searchSnippet(matching: store.searchText) else {
            return nil
        }
        return "\(hit.source)：\(hit.excerpt)"
    }

    private func draftsGridSection(displayedDrafts: [Draft], isNarrow: Bool, hPad: CGFloat) -> some View {
        LazyVGrid(columns: gridColumns(isNarrow: isNarrow), alignment: .leading, spacing: isNarrow ? 18 : 26) {
            ForEach(displayedDrafts) { draft in
                let hitSnippet = formattedSearchSnippet(for: draft)
                DraftGridCard(
                    draft: draft,
                    searchSnippet: hitSnippet,
                    cachedThumbnail: store.cachedThumbnailImage(for: draft.id, maxPixelSize: 480),
                    loadThumbnailAsync: { await store.loadThumbnailImageAsync(for: draft.id, maxPixelSize: 480) },
                    thumbVersion: store.thumbnailVersion[draft.id] ?? 0,
                    isSelectMode: isSelectMode,
                    isSelected: selectedIds.contains(draft.id),
                    onTap: {
                        if isSelectMode {
                            toggleSelection(draft.id)
                        } else if draft.isTrashed {
                            trashActionDraft = draft
                        } else {
                            onOpenDraft(draft.id)
                        }
                    },
                    onToggleFavorite: {
                        store.toggleFavorite(draftId: draft.id)
                    }
                )
                .contextMenu { draftContextMenu(for: draft) }
            }
        }
        .padding(.horizontal, hPad)
        .padding(.bottom, 56)
    }

    private func draftsListSection(displayedDrafts: [Draft], hPad: CGFloat) -> some View {
        LazyVStack(spacing: 12) {
            ForEach(displayedDrafts) { draft in
                draftListRow(draft)
            }
        }
        .padding(.horizontal, hPad)
        .padding(.bottom, 56)
    }

    private func draftListRow(_ draft: Draft) -> some View {
        let isRowSelected = selectedIds.contains(draft.id)
        let hitSnippet = formattedSearchSnippet(for: draft)
        return HStack(spacing: 12) {
            Button {
                if isSelectMode {
                    toggleSelection(draft.id)
                } else if draft.isTrashed {
                    trashActionDraft = draft
                } else {
                    onOpenDraft(draft.id)
                }
            } label: {
                HStack(spacing: 14) {
                    if isSelectMode {
                        Image(systemName: isRowSelected ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(isRowSelected ? Color.accentColor : .secondary)
                    }

                    DraftListThumbnailView(
                        draft: draft,
                        cachedThumbnail: store.cachedThumbnailImage(for: draft.id, maxPixelSize: 120),
                        loadThumbnailAsync: { await store.loadThumbnailImageAsync(for: draft.id, maxPixelSize: 120) },
                        thumbVersion: store.thumbnailVersion[draft.id] ?? 0
                    )

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(draft.displayTitle)
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(draft.kind.shortName)
                                .font(.caption2.bold())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.12), in: Capsule())
                                .foregroundStyle(Color.accentColor)
                        }
                        if let hitSnippet {
                            Text(hitSnippet)
                                .font(.caption)
                                .foregroundStyle(Color.accentColor)
                                .lineLimit(1)
                        }
                        Text(Self.formatCardDate(draft.updatedAt))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !isSelectMode && !draft.isTrashed {
                Button {
                    store.toggleFavorite(draftId: draft.id)
                } label: {
                    Image(systemName: draft.isFavorite ? "star.fill" : "star")
                        .foregroundStyle(draft.isFavorite ? .orange : .secondary)
                        .frame(width: 34, height: 34)
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay(
                            Circle().strokeBorder(
                                colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08),
                                lineWidth: 0.65
                            )
                        )
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.tactile(0.90))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .plainSurfacePanel(cornerRadius: 20)
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(isRowSelected ? Color.accentColor : Color.clear, lineWidth: 2)
        )
        .contextMenu { draftContextMenu(for: draft) }
    }

    private var topScrollEdgeVeil: some View {
        LinearGradient(
            stops: [
                .init(color: Color(uiColor: .systemBackground).opacity(0.90), location: 0.0),
                .init(color: Color(uiColor: .systemBackground).opacity(0.62), location: 0.45),
                .init(color: Color(uiColor: .systemBackground).opacity(0.18), location: 0.78),
                .init(color: Color(uiColor: .systemBackground).opacity(0.0), location: 1.0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: 82)
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var undoTrashToastOverlay: some View {
        if let undoMsg = undoTrashToastMessage, !undoTrashedDraftIds.isEmpty {
            VStack {
                Spacer()
                HStack(spacing: 12) {
                    Image(systemName: "trash")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.orange)
                    Text(undoMsg)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Button("撤销") {
                        undoLastTrashAction()
                    }
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .liquidGlassPill(interactive: false)
                .padding(.bottom, 28)
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .zIndex(38)
        }
    }

    private var importingDocumentOverlay: some View {
        VStack {
            Spacer()
            LiquidGlassToastPill(
                icon: "doc.fill",
                message: "正在解析文档并生成高清画布页...",
                tint: .accentColor,
                isLoading: true
            )
            .padding(.bottom, 36)
        }
        .transition(.inkMaterialize(anchor: .bottom))
        .zIndex(40)
    }

    @ViewBuilder
    private var galleryToastOverlay: some View {
        if let msg = toastMessage, !isImportingDocument {
            VStack {
                Spacer()
                LiquidGlassToastPill(
                    icon: toastIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
                    message: msg,
                    tint: toastIsError ? .orange : .green
                )
                .onTapGesture {
                    toastDismissTask?.cancel()
                    withAnimation(InkMotion.toast) { toastMessage = nil }
                }
                .padding(.bottom, undoTrashToastMessage != nil ? 86 : 30)
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .zIndex(39)
        }
    }

    private var dropImportOverlay: some View {
        ZStack {
            Color.accentColor.opacity(0.10).ignoresSafeArea()
            VStack(spacing: 12) {
                LiquidGlassIconBadge(
                    systemName: "square.and.arrow.down.on.square.fill",
                    tint: .accentColor,
                    secondaryTint: .cyan,
                    size: 56,
                    iconScale: 0.48,
                    cornerRadius: 16
                )
                Text("松开以导入到 InkNote")
                    .font(.headline)
                Text("支持 PDF、Word、PPT、Excel、WPS、Markdown 与图片")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
            .liquidGlassCard(cornerRadius: 28, interactive: false)
        }
        .allowsHitTesting(false)
        .transition(.opacity)
        .zIndex(45)
    }

    private func showGalleryToast(_ message: String, isError: Bool = false) {
        toastDismissTask?.cancel()
        toastIsError = isError
        withAnimation(InkMotion.toast) {
            toastMessage = message
        }
        toastDismissTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: isError ? 4_200_000_000 : 3_000_000_000)
            guard !Task.isCancelled else { return }
            if toastMessage == message {
                withAnimation(InkMotion.toast) {
                    toastMessage = nil
                }
            }
        }
    }

    @ViewBuilder
    private func importLayoutPickerOverlay(for importURL: URL) -> some View {
        Color.black.opacity(0.24)
            .ignoresSafeArea()
            .onTapGesture { pendingImportURL = nil }
            .zIndex(48)

        ImportLayoutPickerView(
            fileName: importURL.deletingPathExtension().lastPathComponent,
            fileExtension: importURL.pathExtension.lowercased(),
            initialDirection: store.settings.scanLayoutDirection,
            showPDFNotebookOption: true,
            onConfirm: { direction, setAsDefault, asPagedPDF in
                pendingImportURL = nil
                if !asPagedPDF {
                    store.settings.scanLayoutDirection = direction
                }
                if setAsDefault {
                    store.settings.askImportLayoutDirection = false
                    if importURL.pathExtension.lowercased() == "pdf" {
                        store.settings.defaultPDFImportAsCanvas = !asPagedPDF
                    }
                }
                store.saveSettings()
                executeImportFile(importURL, layoutDirection: direction, importPDFAsCanvas: !asPagedPDF)
            },
            onCancel: {
                pendingImportURL = nil
            }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transition(.inkMaterialize(anchor: .center, reduceMotion: reduceMotion))
        .zIndex(49)
    }

    private var mainGalleryContent: some View {
        GeometryReader { geo in
            let isNarrow = geo.size.width < 680 || horizontalSizeClass == .compact
            let isUltraCompact = geo.size.width < 560
            let hPad: CGFloat = isNarrow ? 16 : 26
            ZStack(alignment: .top) {
            // Subtle iPadOS 26 luminous ambient backdrop so Liquid Glass refracts beautifully
            ambientBackdrop
                .ignoresSafeArea()

            // Main scrollable content passing beneath the floating Liquid Glass header
            let displayedDrafts = store.filteredDrafts
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // Spacer for floating top glass bar
                    Color.clear.frame(height: isNarrow ? 64 : 68)

                    // Bold Brand Emblem + Title + Filter/Sort Liquid Glass Pills
                    Group {
                        if isNarrow {
                            VStack(alignment: .leading, spacing: 12) {
                                brandHeaderTitle(isNarrow: true)
                                ScrollView(.horizontal, showsIndicators: false) {
                                    galleryFilterControls
                                }
                            }
                        } else {
                            HStack(alignment: .center) {
                                brandHeaderTitle(isNarrow: false)
                                Spacer()
                                galleryFilterControls
                            }
                        }
                    }
                    .padding(.horizontal, hPad)
                    .padding(.top, 12)
                    .padding(.bottom, 18)

                    // Batch selection glass bar
                    if isSelectMode {
                        batchSelectionBar(displayedDrafts: displayedDrafts, hPad: hPad)
                    }

                    // Drafts grid or list
                    if displayedDrafts.isEmpty {
                        emptyGalleryStateView
                    } else if isGridView {
                        draftsGridSection(displayedDrafts: displayedDrafts, isNarrow: isNarrow, hPad: hPad)
                    } else {
                        draftsListSection(displayedDrafts: displayedDrafts, hPad: hPad)
                    }
                }
            }

            // Eased top scroll-edge gradient veil (scroll edge effect, not a hard divider!)
            topScrollEdgeVeil
                .zIndex(9)

            // Floating iPadOS 26 Liquid Glass Navigation Bar (floats over scrolled content!)
            topLiquidGlassNavBar(isCompactWidth: isNarrow, isUltraCompactWidth: isUltraCompact)
                .padding(.horizontal, isNarrow ? 12 : 20)
                .padding(.top, 12)
                .zIndex(10)

            undoTrashToastOverlay
            galleryToastOverlay

            if isImportingDocument {
                importingDocumentOverlay
            }

            if isDropTargeted {
                dropImportOverlay
            }

            if let importURL = pendingImportURL {
                importLayoutPickerOverlay(for: importURL)
            }
        }
        }
        .onDrop(of: [.fileURL, .pdf, .image, .plainText], isTargeted: $isDropTargeted) { providers in
            handleDroppedProviders(providers)
        }
        .onChange(of: store.pendingIncomingFile?.id) { _, newId in
            if newId != nil {
                isShowingSettings = false
                isShowingNewDraftSheet = false
                isShowingImporter = false
                pendingImportURL = nil
            }
        }
        .onAppear {
            if searchInput != store.searchText {
                searchInput = store.searchText
            }
        }
        .onChange(of: searchInput) { _, newValue in
            searchDebounceTask?.cancel()
            if newValue.isEmpty {
                store.searchText = ""
                return
            }
            searchDebounceTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 220_000_000)
                guard !Task.isCancelled else { return }
                if store.searchText != newValue {
                    store.searchText = newValue
                }
            }
        }
        .onDisappear {
            searchDebounceTask?.cancel()
            undoTrashToastTask?.cancel()
            toastDismissTask?.cancel()
        }
        .onChange(of: store.homeTab) { _, _ in
            isSelectMode = false
            selectedIds.removeAll()
        }
        .onChange(of: store.searchText) { _, _ in
            pruneHiddenSelections()
        }
        .onChange(of: store.selectedKindFilter) { _, _ in
            pruneHiddenSelections()
        }
        .onChange(of: store.selectedFolderId) { _, _ in
            pruneHiddenSelections()
        }
    }

    private func brandHeaderTitle(isNarrow: Bool) -> some View {
        HStack(spacing: isNarrow ? 10 : 13) {
            LiquidGlassBrandIconView(size: isNarrow ? 38 : 44, showShimmer: false)
            VStack(alignment: .leading, spacing: 1) {
                Text("InkNote")
                    .font(.system(size: isNarrow ? 28 : 34, weight: .bold, design: .rounded))
                    .tracking(-0.8)
                Text(store.homeTab == .trash ? "最近删除的文稿" : (store.homeTab == .favorites ? "精选收藏笔记本" : "液态玻璃无限手写工作室"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var galleryFilterControls: some View {
        LiquidGlassContainer(spacing: 10) {
            HStack(spacing: 10) {
                if store.homeTab == .trash {
                    if store.trashCount > 0 {
                        Button(role: .destructive) {
                            isConfirmingEmptyTrash = true
                        } label: {
                            Label("清空废纸篓", systemImage: "trash")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.red)
                                .padding(.horizontal, 16)
                                .frame(height: 40)
                                .liquidGlassPill(interactive: false, tint: .red)
                        }
                        .buttonStyle(.liquidGlassPress)
                    }
                } else {
                    Menu {
                        Button {
                            store.selectedKindFilter = nil
                        } label: {
                            Label("全部类型", systemImage: store.selectedKindFilter == nil ? "checkmark" : "square.stack")
                        }
                        Divider()
                        ForEach(DraftKind.allCases) { kind in
                            Button {
                                store.selectedKindFilter = kind
                            } label: {
                                Label(kind.displayName, systemImage: store.selectedKindFilter == kind ? "checkmark" : kind.systemImage)
                            }
                        }
                    } label: {
                        glassFilterLabel(store.selectedKindFilter?.shortName ?? "类型")
                    }
                    .tint(.primary)

                    Menu {
                        Button {
                            store.selectedFolderId = nil
                        } label: {
                            Label("全部", systemImage: store.selectedFolderId == nil ? "checkmark" : "tray.full")
                        }
                        if !store.folders.isEmpty {
                            Divider()
                            ForEach(store.folders) { folder in
                                Menu {
                                    Button {
                                        store.selectedFolderId = folder.id
                                    } label: {
                                        Label("筛选此分类", systemImage: store.selectedFolderId == folder.id ? "checkmark" : folder.icon)
                                    }
                                    Button {
                                        renamingFolder = folder
                                        renameFolderText = folder.name
                                    } label: {
                                        Label("重命名分类", systemImage: "pencil")
                                    }
                                    Button(role: .destructive) {
                                        deletingFolder = folder
                                    } label: {
                                        Label("删除分类", systemImage: "trash")
                                    }
                                } label: {
                                    Label(folder.name, systemImage: store.selectedFolderId == folder.id ? "checkmark" : folder.icon)
                                } primaryAction: {
                                    store.selectedFolderId = folder.id
                                }
                            }
                        }
                        Divider()
                        Button {
                            newFolderName = ""
                            isShowingFolderSheet = true
                        } label: {
                            Label("新建分类...", systemImage: "folder.badge.plus")
                        }
                    } label: {
                        glassFilterLabel(activeFolderName)
                    }
                    .tint(.primary)

                    Menu {
                        ForEach(DraftSortOption.allCases) { opt in
                            Button {
                                store.sortOption = opt
                            } label: {
                                Label(opt.displayName, systemImage: store.sortOption == opt ? "checkmark" : "arrow.up.arrow.down")
                            }
                        }
                    } label: {
                        glassFilterLabel(store.sortOption.displayName)
                    }
                    .tint(.primary)

                    Button {
                        withAnimation(InkMotion.popover) {
                            isGridView.toggle()
                        }
                    } label: {
                        Image(systemName: isGridView ? "square.grid.2x2" : "list.bullet")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 40, height: 40)
                            .contentShape(Circle())
                            .liquidGlassCircle(interactive: false)
                    }
                    .buttonStyle(.liquidGlassPress)
                }
            }
        }
    }

    private func presentUndoTrashToast(ids: [UUID], label: String) {
        guard !ids.isEmpty else { return }
        undoTrashToastTask?.cancel()
        undoTrashedDraftIds = ids
        withAnimation(InkMotion.toast) {
            undoTrashToastMessage = label
        }
        undoTrashToastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(InkMotion.toast) {
                undoTrashToastMessage = nil
                undoTrashedDraftIds = []
            }
        }
    }

    private func undoLastTrashAction() {
        undoTrashToastTask?.cancel()
        let toRestore = undoTrashedDraftIds
        for id in toRestore {
            store.restoreFromTrash(draftId: id)
        }
        withAnimation(InkMotion.toast) {
            undoTrashToastMessage = nil
            undoTrashedDraftIds = []
        }
    }

    private func attachTrashDialogs<Content: View>(_ content: Content) -> some View {
        let s1 = attachSingleTrashDialog(content)
        let s2 = attachEmptyTrashDialog(s1)
        let s3 = attachBatchDeleteDialog(s2)
        let s4 = attachPermanentDeleteDialog(s3)
        return attachDeleteFolderDialog(s4)
    }

    private func attachSingleTrashDialog<Content: View>(_ content: Content) -> some View {
        let dialogTitle: String = "废纸篓中的草稿「\(trashActionDraft?.displayTitle ?? "")」"
        let presented = Binding<Bool>(
            get: { trashActionDraft != nil },
            set: { if !$0 { trashActionDraft = nil } }
        )
        return content.confirmationDialog(dialogTitle, isPresented: presented, titleVisibility: .visible) {
            if let target = trashActionDraft {
                Button("还原草稿") {
                    store.restoreFromTrash(draftId: target.id)
                    showGalleryToast("已还原「\(target.displayTitle)」")
                }
                Button("永久删除", role: .destructive) {
                    store.permanentlyDeleteDraft(draftId: target.id)
                }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func attachEmptyTrashDialog<Content: View>(_ content: Content) -> some View {
        let dialogTitle: String = "确定清空废纸篓中的所有 \(store.trashCount) 份草稿吗？"
        return content.confirmationDialog(dialogTitle, isPresented: $isConfirmingEmptyTrash, titleVisibility: .visible) {
            Button("永久清空废纸篓", role: .destructive) {
                store.emptyTrash()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("此操作不可撤销，所有已删除草稿的笔迹与附件将被永久清除。")
        }
    }

    private func attachBatchDeleteDialog<Content: View>(_ content: Content) -> some View {
        let count = selectedIds.count
        let dialogTitle: String = "确定永久删除选中的 \(count) 份草稿吗？"
        let actionLabel: String = "永久删除 \(count) 项"
        return content.confirmationDialog(dialogTitle, isPresented: $isConfirmingBatchPermanentDelete, titleVisibility: .visible) {
            Button(actionLabel, role: .destructive) {
                for id in selectedIds {
                    store.permanentlyDeleteDraft(draftId: id)
                }
                selectedIds.removeAll()
                isSelectMode = false
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("永久删除后无法恢复。")
        }
    }

    private func attachPermanentDeleteDialog<Content: View>(_ content: Content) -> some View {
        let dialogTitle: String = "确定永久删除「\(permanentDeleteDraft?.displayTitle ?? "")」吗？"
        let presented = Binding<Bool>(
            get: { permanentDeleteDraft != nil },
            set: { if !$0 { permanentDeleteDraft = nil } }
        )
        return content.confirmationDialog(dialogTitle, isPresented: presented, titleVisibility: .visible) {
            if let target = permanentDeleteDraft {
                Button("永久删除", role: .destructive) {
                    store.permanentlyDeleteDraft(draftId: target.id)
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("永久删除后无法恢复。")
        }
    }

    private func attachDeleteFolderDialog<Content: View>(_ content: Content) -> some View {
        let dialogTitle: String = "确定删除分类「\(deletingFolder?.name ?? "")」吗？"
        let presented = Binding<Bool>(
            get: { deletingFolder != nil },
            set: { if !$0 { deletingFolder = nil } }
        )
        return content.confirmationDialog(dialogTitle, isPresented: presented, titleVisibility: .visible) {
            if let folder = deletingFolder {
                Button("删除分类", role: .destructive) {
                    store.deleteFolder(folder)
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("分类下的草稿不会被删除，将自动归入「全部」。")
        }
    }

    private func attachSheetsAndAlerts<Content: View>(_ content: Content) -> some View {
        let s1 = attachGallerySheets(content)
        let s2 = attachNewFolderAlert(s1)
        let s3 = attachRenameFolderAlert(s2)
        return attachRenameDraftAlert(s3)
    }

    private func attachGallerySheets<Content: View>(_ content: Content) -> some View {
        content
            .background {
                Color.clear
                    .sheet(isPresented: $isShowingImporter) {
                        NativeDocumentPickerSheet(
                            allowsMultipleSelection: true,
                            onPicked: { url in
                                isShowingImporter = false
                                handlePickedImportFile(url)
                            },
                            onPickedMultiple: { urls in
                                isShowingImporter = false
                                handlePickedImportFiles(urls)
                            },
                            onCancelled: {
                                isShowingImporter = false
                            }
                        )
                    }
            }
            .sheet(isPresented: $isShowingNewDraftSheet) {
                NewDraftSheetView { createdId in
                    onOpenDraft(createdId)
                }
                .environmentObject(store)
                .presentationBackground(.clear)
                .presentationCornerRadius(34)
            }
            .sheet(isPresented: $isShowingSettings) {
                SettingsModalView()
                    .environmentObject(store)
                    .presentationBackground(.clear)
                    .presentationCornerRadius(34)
            }
            .sheet(item: $backupShareFile) { file in
                ActivityShareSheet(url: file.url)
            }
    }

    private func attachNewFolderAlert<Content: View>(_ content: Content) -> some View {
        content.alert("新建分类", isPresented: $isShowingFolderSheet) {
            TextField("分类名称", text: $newFolderName)
            Button("取消", role: .cancel) {}
            Button("创建") {
                let f = store.createFolder(name: newFolderName)
                store.selectedFolderId = f.id
            }
        }
    }

    private func attachRenameFolderAlert<Content: View>(_ content: Content) -> some View {
        let presented = Binding<Bool>(
            get: { renamingFolder != nil },
            set: { if !$0 { renamingFolder = nil } }
        )
        return content.alert("重命名分类", isPresented: presented) {
            TextField("分类名称", text: $renameFolderText)
            Button("取消", role: .cancel) {}
            Button("保存") {
                if let folder = renamingFolder {
                    store.renameFolder(folder, newName: renameFolderText)
                }
            }
        }
    }

    private func attachRenameDraftAlert<Content: View>(_ content: Content) -> some View {
        let presented = Binding<Bool>(
            get: { renamingDraft != nil },
            set: { if !$0 { renamingDraft = nil } }
        )
        return content.alert("重命名草稿", isPresented: presented) {
            TextField("输入新名称", text: $renameText)
            Button("取消", role: .cancel) {}
            Button("保存") {
                if let target = renamingDraft {
                    store.renameDraft(draftId: target.id, newTitle: renameText)
                }
            }
        }
    }

    private func attachToastAlert<Content: View>(_ content: Content) -> some View {
        let presented = Binding<Bool>(
            get: { toastMessage != nil },
            set: { if !$0 { toastMessage = nil } }
        )
        let msg: String = toastMessage ?? ""
        return content.alert("提示", isPresented: presented) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(msg)
        }
    }

    // MARK: - Ambient Backdrop

    private var ambientBackdrop: some View {
        LiquidGlassAmbientMeshBackdrop(intensity: 1.0)
    }

    // MARK: - Top Floating Liquid Glass Navigation Bar

    private func topLiquidGlassNavBar(isCompactWidth: Bool, isUltraCompactWidth: Bool = false) -> some View {
        LiquidGlassContainer(spacing: isCompactWidth ? 6 : 12) {
            HStack(spacing: isCompactWidth ? 6 : 12) {
                // Left Menu Circle
                Menu {
                    Button { isShowingSettings = true } label: {
                        Label("设置与外观", systemImage: "gearshape")
                    }
                    Button {
                        do {
                            let url = try store.exportBackupJSON()
                            backupShareFile = ShareableFile(url: url)
                        } catch {
                            showGalleryToast("导出备份失败：\(error.localizedDescription)", isError: true)
                        }
                    } label: {
                        Label("导出全量备份 (JSON)", systemImage: "square.and.arrow.up")
                    }
                    Button { isShowingImporter = true } label: {
                        Label("导入 PDF / 备份 / Markdown / 图片", systemImage: "square.and.arrow.down")
                    }
                    .disabled(isImportingDocument)
                    Divider()
                    Button {
                        newFolderName = ""
                        isShowingFolderSheet = true
                    } label: {
                        Label("新建分类", systemImage: "folder.badge.plus")
                    }
                } label: {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: isCompactWidth ? 16 : 18, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: isCompactWidth ? 40 : 48, height: isCompactWidth ? 40 : 48)
                        .liquidGlassCircle(interactive: true)
                }
                .tint(.primary)

                Spacer(minLength: isCompactWidth ? 4 : 8)

                // Center Segmented Liquid Glass Pill: 草稿 | 收藏夹 | 废纸篓
                LiquidGlassSegmentedControl(
                    items: HomeTab.allCases,
                    selection: $store.homeTab,
                    title: \.displayName,
                    badgeCount: { tab in tab == .trash ? store.trashCount : 0 }
                )
                .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: isCompactWidth ? 4 : 8)

                // Right Liquid Glass Controls: Select, 导入, +, 搜索
                HStack(spacing: isCompactWidth ? 6 : 10) {
                    Button {
                        withAnimation(InkMotion.popover) {
                            isSelectMode.toggle()
                            if !isSelectMode { selectedIds.removeAll() }
                        }
                    } label: {
                        Image(systemName: isSelectMode ? "checkmark.circle.fill" : "checkmark.circle")
                            .font(.system(size: isCompactWidth ? 16 : 18, weight: .semibold))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(isSelectMode ? Color.accentColor : .primary)
                            .frame(width: isCompactWidth ? 40 : 48, height: isCompactWidth ? 40 : 48)
                            .contentShape(Circle())
                            .liquidGlassCircle(interactive: false, tint: isSelectMode ? .accentColor : nil)
                    }
                    .buttonStyle(.liquidGlassPress)

                    Button {
                        isShowingImporter = true
                    } label: {
                        if isCompactWidth {
                            Image(systemName: "square.and.arrow.down")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 40, height: 40)
                                .contentShape(Circle())
                                .liquidGlassCircle(interactive: false)
                        } else {
                            Text("导入")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .padding(.horizontal, 18)
                                .frame(height: 48)
                                .contentShape(Capsule())
                                .liquidGlassPill(interactive: false)
                        }
                    }
                    .buttonStyle(.liquidGlassPress)
                    .disabled(isImportingDocument)
                    .opacity(isImportingDocument ? 0.55 : 1.0)

                    Menu {
                        Button {
                            isShowingNewDraftSheet = true
                        } label: {
                            Label("选择画布规格与模板新建...", systemImage: "rectangle.grid.2x2")
                        }
                        Divider()
                        Section("快捷新建画布") {
                            Button {
                                let d = store.createDraft(kind: .infinite, sizePreset: .infinite)
                                onOpenDraft(d.id)
                            } label: {
                                Label("无限画布", systemImage: "infinity")
                            }
                            Button {
                                let d = store.createDraft(kind: .infinite, sizePreset: .a4Portrait)
                                onOpenDraft(d.id)
                            } label: {
                                Label("A4 竖版纸张", systemImage: "doc.plaintext")
                            }
                            Button {
                                let d = store.createDraft(kind: .infinite, sizePreset: .b5Portrait)
                                onOpenDraft(d.id)
                            } label: {
                                Label("B5 笔记本纸张", systemImage: "book.closed")
                            }
                            Button {
                                let d = store.createDraft(kind: .infinite, sizePreset: .slide16x9)
                                onOpenDraft(d.id)
                            } label: {
                                Label("16:9 演示白板", systemImage: "rectangle.ratio.16.to.9")
                            }
                        }
                        Section("其他文稿") {
                            Button {
                                let d = store.createDraft(kind: .pagedPDF)
                                onOpenDraft(d.id)
                            } label: {
                                Label("分页 / PDF 笔记本", systemImage: "doc.on.doc")
                            }
                            Button {
                                let d = store.createDraft(kind: .document)
                                onOpenDraft(d.id)
                            } label: {
                                Label("Markdown 文本文稿", systemImage: "doc.text")
                            }
                            Button { isShowingImporter = true } label: {
                                Label("导入 PDF / Word / 图片...", systemImage: "square.and.arrow.down")
                            }
                            .disabled(isImportingDocument)
                        }
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 48, height: 48)
                            .liquidGlassCircle(interactive: false)
                    } primaryAction: {
                        isShowingNewDraftSheet = true
                    }
                    .tint(.accentColor)

                    if isUltraCompactWidth && !isExpandedCompactSearch && searchInput.isEmpty {
                        Button {
                            withAnimation(InkMotion.popover) {
                                isExpandedCompactSearch = true
                            }
                        } label: {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 40, height: 40)
                                .contentShape(Circle())
                                .liquidGlassCircle(interactive: false)
                        }
                        .buttonStyle(.liquidGlassPress)
                    } else {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                            TextField("搜索", text: $searchInput)
                                .font(.subheadline)
                            if !searchInput.isEmpty || isExpandedCompactSearch {
                                Button {
                                    withAnimation(InkMotion.glassPress) {
                                        searchInput = ""
                                        store.searchText = ""
                                        isExpandedCompactSearch = false
                                    }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 24, height: 24)
                                        .background(Color.primary.opacity(0.08), in: Circle())
                                }
                                .buttonStyle(.liquidGlassPress)
                                .transition(.scale(scale: 0.45).combined(with: .opacity))
                            }
                        }
                        .animation(InkMotion.glassPress, value: searchInput.isEmpty)
                        .padding(.horizontal, isCompactWidth ? 11 : 16)
                        .frame(minWidth: isCompactWidth ? 96 : 130, idealWidth: isCompactWidth ? 132 : 210, maxWidth: isCompactWidth ? 160 : 220)
                        .frame(height: isCompactWidth ? 40 : 48)
                        .liquidGlassPill(interactive: false)
                    }
                }
            }
        }
    }

    private func handlePickedImportFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        if urls.count == 1 {
            handlePickedImportFile(urls[0])
            return
        }
        isImportingDocument = true
        let direction = store.settings.scanLayoutDirection
        let pdfAsCanvas = store.settings.defaultPDFImportAsCanvas
        Task {
            var successCount = 0
            var failCount = 0
            var lastCreatedId: UUID? = nil
            for url in urls {
                let ext = url.pathExtension.lowercased()
                do {
                    let res = try await store.importFileAsync(
                        from: url,
                        layoutDirection: direction,
                        importPDFAsCanvas: ext == "pdf" ? pdfAsCanvas : true
                    )
                    successCount += 1
                    if let cid = res.createdDraftId { lastCreatedId = cid }
                } catch {
                    failCount += 1
                }
            }
            await MainActor.run {
                isImportingDocument = false
                if failCount == 0 {
                    showGalleryToast("已成功批量导入 \(successCount) 份文件")
                    if urls.count == 1, let cid = lastCreatedId {
                        onOpenDraft(cid)
                    }
                } else {
                    showGalleryToast("已导入 \(successCount) 份，\(failCount) 份失败", isError: true)
                }
            }
        }
    }

    private func handleDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        let supported = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
            || $0.hasItemConformingToTypeIdentifier(UTType.pdf.identifier)
            || $0.hasItemConformingToTypeIdentifier(UTType.image.identifier)
            || $0.hasItemConformingToTypeIdentifier(UTType.plainText.identifier)
        }
        guard !supported.isEmpty else { return false }
        Task {
            var collectedURLs: [URL] = []
            for provider in supported {
                if let url = await Self.extractDroppedFileURL(from: provider) {
                    collectedURLs.append(url)
                }
            }
            await MainActor.run {
                if collectedURLs.isEmpty {
                    showGalleryToast("无法读取拖入的文件内容", isError: true)
                } else {
                    handlePickedImportFiles(collectedURLs)
                }
            }
        }
        return true
    }

    nonisolated private static func extractDroppedFileURL(from provider: NSItemProvider) async -> URL? {
        let candidateTypes: [UTType] = [.pdf, .fileURL, .image, .plainText]
        for type in candidateTypes where provider.hasItemConformingToTypeIdentifier(type.identifier) {
            if let copied: URL = await withCheckedContinuation({ cont in
                provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
                    guard let url else {
                        cont.resume(returning: nil)
                        return
                    }
                    let fm = FileManager.default
                    let dir = fm.temporaryDirectory
                        .appendingPathComponent("InkNoteDropped", isDirectory: true)
                        .appendingPathComponent(UUID().uuidString, isDirectory: true)
                    let name = url.lastPathComponent.isEmpty ? "dropped.\(type.preferredFilenameExtension ?? "dat")" : url.lastPathComponent
                    let dst = dir.appendingPathComponent(name)
                    do {
                        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                        try fm.copyItem(at: url, to: dst)
                        cont.resume(returning: dst)
                    } catch {
                        cont.resume(returning: nil)
                    }
                }
            }) {
                return copied
            }
        }
        return nil
    }

    private func handlePickedImportFile(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        let multiPageExts = ["pdf", "docx", "doc", "rtf", "rtfd", "pptx", "ppt", "xlsx", "xls", "pages", "html", "htm", "wps", "et", "dps"]
        if multiPageExts.contains(ext) && store.settings.askImportLayoutDirection {
            withAnimation(InkMotion.adaptive(InkMotion.popover, reduceMotion: reduceMotion)) {
                pendingImportURL = url
            }
            return
        }
        executeImportFile(
            url,
            layoutDirection: store.settings.scanLayoutDirection,
            importPDFAsCanvas: ext == "pdf" ? store.settings.defaultPDFImportAsCanvas : true
        )
    }

    private func executeImportFile(_ url: URL, layoutDirection: ScanLayoutDirection, importPDFAsCanvas: Bool) {
        isImportingDocument = true
        Task {
            do {
                let imported = try await store.importFileAsync(
                    from: url,
                    layoutDirection: layoutDirection,
                    importPDFAsCanvas: importPDFAsCanvas
                )
                await MainActor.run {
                    isImportingDocument = false
                    if let newId = imported.createdDraftId {
                        onOpenDraft(newId)
                    } else {
                        showGalleryToast(imported.message)
                    }
                }
            } catch {
                await MainActor.run {
                    isImportingDocument = false
                    showGalleryToast("导入失败：\(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    private func glassFilterLabel(_ text: String) -> some View {
        HStack(spacing: 5) {
            Text(text)
                .lineLimit(1)
            Image(systemName: "chevron.up.chevron.down")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.primary)
        .padding(.horizontal, 14)
        .frame(height: 40)
        .fixedSize(horizontal: true, vertical: false)
        .liquidGlassPill(interactive: false)
    }

    private func pruneHiddenSelections() {
        guard isSelectMode, !selectedIds.isEmpty else { return }
        let visibleIds = Set(store.filteredDrafts.map(\.id))
        selectedIds.formIntersection(visibleIds)
    }

    private var activeFolderName: String {
        if let fid = store.selectedFolderId, let f = store.folders.first(where: { $0.id == fid }) {
            return f.name
        }
        return "全部"
    }

    private func toggleSelection(_ id: UUID) {
        if selectedIds.contains(id) {
            selectedIds.remove(id)
        } else {
            selectedIds.insert(id)
        }
    }

    @ViewBuilder
    private func draftContextMenu(for draft: Draft) -> some View {
        if draft.isTrashed {
            Button {
                store.restoreFromTrash(draftId: draft.id)
            } label: {
                Label("还原草稿", systemImage: "arrow.uturn.backward")
            }

            Button(role: .destructive) {
                permanentDeleteDraft = draft
            } label: {
                Label("永久删除", systemImage: "trash.slash")
            }
        } else {
            Button {
                renamingDraft = draft
                renameText = draft.title
            } label: {
                Label("重命名", systemImage: "pencil")
            }

            Button {
                store.toggleFavorite(draftId: draft.id)
            } label: {
                Label(draft.isFavorite ? "取消收藏" : "加入收藏夹", systemImage: draft.isFavorite ? "star.slash" : "star")
            }

            Button {
                store.duplicateDraft(draftId: draft.id)
            } label: {
                Label("创建副本", systemImage: "doc.on.doc")
            }

            if !store.folders.isEmpty {
                Menu("移动到分类") {
                    Button("未分类") {
                        store.mutateDraft(id: draft.id, bumpDate: false) { copy in
                            copy.folderId = nil
                        }
                    }
                    ForEach(store.folders) { folder in
                        Button(folder.name) {
                            store.mutateDraft(id: draft.id, bumpDate: false) { copy in
                                copy.folderId = folder.id
                            }
                        }
                    }
                }
            }

            Divider()

            Button(role: .destructive) {
                store.moveToTrash(draftId: draft.id)
                presentUndoTrashToast(ids: [draft.id], label: "已移入废纸篓「\(draft.displayTitle)」")
            } label: {
                Label("移到废纸篓", systemImage: "trash")
            }
        }
    }

    private static let todayDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "'今天' HH:mm"
        return df
    }()

    private static let fullDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy/M/d HH:mm"
        return df
    }()

    static func formatCardDate(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) {
            return todayDateFormatter.string(from: date)
        } else {
            return fullDateFormatter.string(from: date)
        }
    }
}

// MARK: - Liquid Glass Draft Card

private struct DraftGridCard: View {
    let draft: Draft
    let searchSnippet: String?
    let cachedThumbnail: UIImage?
    let loadThumbnailAsync: () async -> UIImage?
    let thumbVersion: Int
    let isSelectMode: Bool
    let isSelected: Bool
    let onTap: () -> Void
    let onToggleFavorite: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var loadedThumbnail: UIImage? = nil

    var body: some View {
        let activeThumbnail = loadedThumbnail ?? cachedThumbnail
        VStack(spacing: 10) {
            // Thumbnail with independent top-right badge & bottom-right favorite button (no hardcoded vertical padding)
            ZStack(alignment: .bottomTrailing) {
                Button(action: onTap) {
                    ZStack(alignment: .bottomTrailing) {
                        Group {
                            if let activeThumbnail {
                                Image(uiImage: activeThumbnail)
                                    .resizable()
                                    .scaledToFill()
                            } else if draft.kind == .document {
                                draft.canvasTheme.color
                            } else {
                                PaperStyleMiniPreview(theme: draft.canvasTheme, style: draft.paperStyle)
                            }
                        }
                        .aspectRatio(1.0, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .strokeBorder(
                                    isSelected
                                    ? AnyShapeStyle(Color.accentColor)
                                    : AnyShapeStyle(
                                        LinearGradient(
                                            stops: [
                                                .init(color: Color.white.opacity(colorScheme == .dark ? 0.30 : 0.92), location: 0.0),
                                                .init(color: Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08), location: 0.55),
                                                .init(color: Color.white.opacity(colorScheme == .dark ? 0.14 : 0.52), location: 1.0)
                                            ],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    ),
                                    lineWidth: isSelected ? 3 : 1.1
                                )
                        )
                        .shadow(color: .black.opacity(colorScheme == .dark ? 0.24 : 0.05), radius: 2.5, y: 1.5)
                        .shadow(color: .black.opacity(colorScheme == .dark ? 0.34 : 0.11), radius: 14, y: 6)
                        .overlay(alignment: .topTrailing) {
                            if draft.kind != .infinite {
                                HStack(spacing: 3.5) {
                                    Image(systemName: draft.kind == .pagedPDF && draft.pdfFileName != nil ? "doc.richtext.fill" : draft.kind.systemImage)
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(draft.kind == .pagedPDF ? Color.red : Color.accentColor)
                                    Text(draft.kind == .pagedPDF && draft.pdfFileName != nil ? "PDF" : draft.kind.shortName)
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(.primary)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.ultraThinMaterial, in: Capsule())
                                .overlay(
                                    Capsule().strokeBorder(
                                        LinearGradient(
                                            colors: [Color.white.opacity(colorScheme == .dark ? 0.34 : 0.82), Color.primary.opacity(0.10)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        ),
                                        lineWidth: 0.75
                                    )
                                )
                                .padding(10)
                            }
                        }

                        if !isSelectMode && draft.isTrashed {
                            Text("已删除")
                                .font(.caption2.bold())
                                .foregroundStyle(.red)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(.ultraThinMaterial, in: Capsule())
                                .overlay(
                                    Capsule().strokeBorder(
                                        Color.red.opacity(0.28),
                                        lineWidth: 0.65
                                    )
                                )
                                .padding(10)
                        } else if isSelectMode {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(isSelected ? Color.accentColor : .white)
                                .shadow(color: .black.opacity(0.3), radius: 3)
                                .padding(10)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .buttonStyle(.tactile(0.97))

                // Independent Favorite Star Button layered cleanly on thumbnail bottom-right (44x44pt tap target)
                if !isSelectMode && !draft.isTrashed {
                    Button(action: onToggleFavorite) {
                        Image(systemName: draft.isFavorite ? "star.fill" : "star")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(draft.isFavorite ? Color.orange : Color.primary.opacity(0.75))
                            .frame(width: 32, height: 32)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay(
                                Circle().strokeBorder(
                                    colorScheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.10),
                                    lineWidth: 0.65
                                )
                            )
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.liquidGlassPress)
                    .padding(4)
                }
            }

            Button(action: onTap) {
                VStack(spacing: 2) {
                    Text(draft.displayTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if let searchSnippet {
                        Text(searchSnippet)
                            .font(.caption2)
                            .foregroundStyle(Color.accentColor)
                            .lineLimit(1)
                    }

                    Text(HomeGalleryView.formatCardDate(draft.updatedAt))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .task(id: "\(draft.id.uuidString)-\(thumbVersion)") {
            let img = await loadThumbnailAsync()
            if !Task.isCancelled {
                loadedThumbnail = img
            }
        }
    }
}

private struct DraftListThumbnailView: View {
    let draft: Draft
    let cachedThumbnail: UIImage?
    let loadThumbnailAsync: () async -> UIImage?
    let thumbVersion: Int

    @State private var loadedThumbnail: UIImage? = nil

    var body: some View {
        let activeThumbnail = loadedThumbnail ?? cachedThumbnail
        Group {
            if let activeThumbnail {
                Image(uiImage: activeThumbnail)
                    .resizable()
                    .scaledToFill()
            } else if draft.kind == .document {
                draft.canvasTheme.color
            } else {
                PaperStyleMiniPreview(theme: draft.canvasTheme, style: draft.paperStyle)
            }
        }
        .frame(width: 50, height: 50)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .task(id: "\(draft.id.uuidString)-\(thumbVersion)") {
            let img = await loadThumbnailAsync()
            if !Task.isCancelled {
                loadedThumbnail = img
            }
        }
    }
}
