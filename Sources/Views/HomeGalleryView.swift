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

    @State private var renamingDraft: Draft?
    @State private var renameText = ""

    @State private var backupShareFile: ShareableFile?
    @State private var toastMessage: String?
    @State private var trashActionDraft: Draft? = nil
    @State private var isImportingDocument = false
    @State private var pendingImportURL: URL? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let columns = [
        GridItem(.adaptive(minimum: 175, maximum: 220), spacing: 22)
    ]

    var body: some View {
        ZStack(alignment: .top) {
            // Subtle iPadOS 26 luminous ambient backdrop so Liquid Glass refracts beautifully
            ambientBackdrop
                .ignoresSafeArea()

            // Main scrollable content passing beneath the floating Liquid Glass header
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // Spacer for floating top glass bar
                    Color.clear.frame(height: 68)

                    // Bold Title + Filter/Sort Liquid Glass Pills
                    HStack(alignment: .center) {
                        Text("InkNote")
                            .font(.system(size: 38, weight: .bold, design: .rounded))
                            .tracking(-0.8)

                        Spacer()

                        LiquidGlassContainer(spacing: 10) {
                            HStack(spacing: 10) {
                                if store.homeTab == .trash {
                                    if store.trashCount > 0 {
                                        Button(role: .destructive) {
                                            store.emptyTrash()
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
                                    // Kind filter pill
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

                                    // Folder filter pill
                                    Menu {
                                        Button {
                                            store.selectedFolderId = nil
                                        } label: {
                                            Label("全部", systemImage: store.selectedFolderId == nil ? "checkmark" : "tray.full")
                                        }
                                        if !store.folders.isEmpty {
                                            Divider()
                                            ForEach(store.folders) { folder in
                                                Button {
                                                    store.selectedFolderId = folder.id
                                                } label: {
                                                    Label(folder.name, systemImage: store.selectedFolderId == folder.id ? "checkmark" : folder.icon)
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

                                    // Sort pill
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

                                    // Grid / List toggle circle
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
                    .padding(.horizontal, 26)
                    .padding(.top, 12)
                    .padding(.bottom, 18)

                    // Batch selection glass bar
                    if isSelectMode {
                        HStack(spacing: 14) {
                            Text("已选择 \(selectedIds.count) 项")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            if store.homeTab != .trash {
                                Button("收藏") {
                                    for id in selectedIds { store.toggleFavorite(draftId: id) }
                                    selectedIds.removeAll()
                                    isSelectMode = false
                                }
                                .disabled(selectedIds.isEmpty)
                            }
                            Button(store.homeTab == .trash ? "永久删除" : "移到废纸篓", role: .destructive) {
                                for id in selectedIds {
                                    if store.homeTab == .trash {
                                        store.permanentlyDeleteDraft(draftId: id)
                                    } else {
                                        store.moveToTrash(draftId: id)
                                    }
                                }
                                selectedIds.removeAll()
                                isSelectMode = false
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
                        .padding(.horizontal, 26)
                        .padding(.bottom, 16)
                    }

                    // Drafts grid or list
                    if store.filteredDrafts.isEmpty {
                        VStack(spacing: 16) {
                            ContentUnavailableView {
                                Label(
                                    store.searchText.isEmpty ? (store.homeTab == .trash ? "废纸篓为空" : "暂无草稿") : "未找到匹配草稿",
                                    systemImage: store.searchText.isEmpty ? (store.homeTab == .trash ? "trash" : "scribble.variable") : "magnifyingglass"
                                )
                            } description: {
                                Text(store.searchText.isEmpty ? "点击右上角 + 创建一张新的无边草稿纸、PDF 批注或文本文稿" : "支持搜索标题、文本框、导图和已识别的手写内容")
                            } actions: {
                                if store.searchText.isEmpty && store.homeTab != .trash {
                                    Button {
                                        isShowingNewDraftSheet = true
                                    } label: {
                                        Label("新建草稿", systemImage: "plus")
                                            .font(.subheadline.weight(.semibold))
                                            .padding(.horizontal, 18)
                                            .frame(height: 40)
                                            .liquidGlassPill(interactive: false, tint: .accentColor)
                                    }
                                    .buttonStyle(.liquidGlassPress)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 90)
                    } else if isGridView {
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 26) {
                            ForEach(store.filteredDrafts) { draft in
                                DraftGridCard(
                                    draft: draft,
                                    thumbnail: store.thumbnailImage(for: draft.id),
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
                        .padding(.horizontal, 26)
                        .padding(.bottom, 40)
                    } else {
                        LazyVStack(spacing: 12) {
                            ForEach(store.filteredDrafts) { draft in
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
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(draft.canvasTheme.color)
                                            .frame(width: 50, height: 50)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 12)
                                                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                                            )

                                        VStack(alignment: .leading, spacing: 4) {
                                            HStack(spacing: 6) {
                                                Text(draft.displayTitle)
                                                    .font(.headline)
                                                    .foregroundStyle(.primary)
                                                Text(draft.kind.shortName)
                                                    .font(.caption2.bold())
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                                                    .foregroundStyle(Color.accentColor)
                                            }
                                            Text(Self.formatCardDate(draft.updatedAt))
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }

                                        Spacer()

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
                                        }
                                        .buttonStyle(.tactile(0.90))
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 12)
                                    .plainSurfacePanel(cornerRadius: 20)
                                }
                                .buttonStyle(.tactile(0.98))
                                .contextMenu { draftContextMenu(for: draft) }
                            }
                        }
                        .padding(.horizontal, 26)
                        .padding(.bottom, 40)
                    }
                }
            }

            // Eased top scroll-edge gradient veil (scroll edge effect, not a hard divider!)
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
            .zIndex(9)

            // Floating iPadOS 26 Liquid Glass Navigation Bar (floats over scrolled content!)
            topLiquidGlassNavBar
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .zIndex(10)

            if isImportingDocument {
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

            if let importURL = pendingImportURL {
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
                            if setAsDefault {
                                store.settings.askImportLayoutDirection = false
                            }
                            store.saveSettings()
                        }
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
        }
        .onChange(of: store.homeTab) { _, _ in
            isSelectMode = false
            selectedIds.removeAll()
        }
        .confirmationDialog(
            "废纸篓中的草稿「\(trashActionDraft?.displayTitle ?? "")」",
            isPresented: Binding(
                get: { trashActionDraft != nil },
                set: { if !$0 { trashActionDraft = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let target = trashActionDraft {
                Button("还原草稿") {
                    store.restoreFromTrash(draftId: target.id)
                    toastMessage = "已还原「\(target.displayTitle)」"
                }
                Button("永久删除", role: .destructive) {
                    store.permanentlyDeleteDraft(draftId: target.id)
                }
            }
            Button("取消", role: .cancel) {}
        }
        .background {
            Color.clear
                .sheet(isPresented: $isShowingImporter) {
                    NativeDocumentPickerSheet(
                        onPicked: { url in
                            isShowingImporter = false
                            handlePickedImportFile(url)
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
        .alert("新建分类", isPresented: $isShowingFolderSheet) {
            TextField("分类名称", text: $newFolderName)
            Button("取消", role: .cancel) {}
            Button("创建") {
                let f = store.createFolder(name: newFolderName)
                store.selectedFolderId = f.id
            }
        }
        .alert("重命名草稿", isPresented: Binding(
            get: { renamingDraft != nil },
            set: { if !$0 { renamingDraft = nil } }
        )) {
            TextField("输入新名称", text: $renameText)
            Button("取消", role: .cancel) {}
            Button("保存") {
                if let target = renamingDraft {
                    store.renameDraft(draftId: target.id, newTitle: renameText)
                }
            }
        }
        .alert("提示", isPresented: Binding(
            get: { toastMessage != nil },
            set: { if !$0 { toastMessage = nil } }
        )) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(toastMessage ?? "")
        }
    }

    // MARK: - Ambient Backdrop

    private var ambientBackdrop: some View {
        ZStack {
            Color(uiColor: .systemBackground)

            LinearGradient(
                colors: colorScheme == .dark
                    ? [Color.indigo.opacity(0.14), Color.teal.opacity(0.06), Color.clear]
                    : [Color(red: 0.88, green: 0.96, blue: 0.92).opacity(0.45), Color(red: 0.90, green: 0.94, blue: 1.0).opacity(0.28), Color.clear],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    // MARK: - Top Floating Liquid Glass Navigation Bar

    private var topLiquidGlassNavBar: some View {
        LiquidGlassContainer(spacing: 12) {
            HStack(spacing: 12) {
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
                            toastMessage = "导出备份失败：\(error.localizedDescription)"
                        }
                    } label: {
                        Label("导出全量备份 (JSON)", systemImage: "square.and.arrow.up")
                    }
                    Button { isShowingImporter = true } label: {
                        Label("导入 PDF / 备份 / Markdown / 图片", systemImage: "square.and.arrow.down")
                    }
                    Divider()
                    Button {
                        newFolderName = ""
                        isShowingFolderSheet = true
                    } label: {
                        Label("新建分类", systemImage: "folder.badge.plus")
                    }
                } label: {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 48, height: 48)
                        .liquidGlassCircle(interactive: true)
                }
                .tint(.primary)

                Spacer(minLength: 8)

                // Center Segmented Liquid Glass Pill: 草稿 | 收藏夹 | 废纸篓
                LiquidGlassSegmentedControl(
                    items: HomeTab.allCases,
                    selection: $store.homeTab,
                    title: \.displayName,
                    badgeCount: { tab in tab == .trash ? store.trashCount : 0 }
                )
                .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: 8)

                // Right Liquid Glass Controls: Select, 导入, +, 搜索
                HStack(spacing: 10) {
                    Button {
                        withAnimation(InkMotion.popover) {
                            isSelectMode.toggle()
                            if !isSelectMode { selectedIds.removeAll() }
                        }
                    } label: {
                        Image(systemName: isSelectMode ? "checkmark.circle.fill" : "checkmark.circle")
                            .font(.system(size: 18, weight: .semibold))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(isSelectMode ? Color.accentColor : .primary)
                            .frame(width: 48, height: 48)
                            .contentShape(Circle())
                            .liquidGlassCircle(interactive: false, tint: isSelectMode ? .accentColor : nil)
                    }
                    .buttonStyle(.liquidGlassPress)

                    Button {
                        isShowingImporter = true
                    } label: {
                        Text("导入")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 20)
                            .frame(height: 48)
                            .contentShape(Capsule())
                            .liquidGlassPill(interactive: false)
                    }
                    .buttonStyle(.liquidGlassPress)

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

                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        TextField("搜索", text: $store.searchText)
                            .font(.subheadline)
                        if !store.searchText.isEmpty {
                            Button {
                                withAnimation(InkMotion.glassPress) {
                                    store.searchText = ""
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
                    .animation(InkMotion.glassPress, value: store.searchText.isEmpty)
                    .padding(.horizontal, 16)
                    .frame(minWidth: 130, idealWidth: 210, maxWidth: 220)
                    .frame(height: 48)
                    .liquidGlassPill(interactive: false)
                }
            }
        }
    }

    private func handlePickedImportFile(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        let multiPageExts = ["pdf", "docx", "doc", "rtf", "rtfd", "pptx", "ppt", "xlsx", "xls", "pages", "html", "htm"]
        if multiPageExts.contains(ext) && store.settings.askImportLayoutDirection {
            withAnimation(InkMotion.adaptive(InkMotion.popover, reduceMotion: reduceMotion)) {
                pendingImportURL = url
            }
            return
        }
        executeImportFile(
            url,
            layoutDirection: store.settings.scanLayoutDirection,
            importPDFAsCanvas: ext == "pdf" ? false : true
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
                        toastMessage = imported.message
                    }
                }
            } catch {
                await MainActor.run {
                    isImportingDocument = false
                    toastMessage = "导入失败：\(error.localizedDescription)"
                }
            }
        }
    }

    private func glassFilterLabel(_ text: String) -> some View {
        HStack(spacing: 5) {
            Text(text)
            Image(systemName: "chevron.up.chevron.down")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.primary)
        .padding(.horizontal, 15)
        .frame(height: 40)
        .liquidGlassPill(interactive: false)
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
                store.permanentlyDeleteDraft(draftId: draft.id)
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
                        var copy = draft
                        copy.folderId = nil
                        store.updateDraft(copy, bumpDate: false)
                    }
                    ForEach(store.folders) { folder in
                        Button(folder.name) {
                            var copy = draft
                            copy.folderId = folder.id
                            store.updateDraft(copy, bumpDate: false)
                        }
                    }
                }
            }

            Divider()

            Button(role: .destructive) {
                store.moveToTrash(draftId: draft.id)
            } label: {
                Label("移到废纸篓", systemImage: "trash")
            }
        }
    }

    static func formatCardDate(_ date: Date) -> String {
        let cal = Calendar.current
        let df = DateFormatter()
        if cal.isDateInToday(date) {
            df.dateFormat = "'今天' HH:mm"
        } else {
            df.dateFormat = "yyyy/M/d HH:mm"
        }
        return df.string(from: date)
    }
}

// MARK: - Liquid Glass Draft Card

private struct DraftGridCard: View {
    let draft: Draft
    let thumbnail: UIImage?
    let thumbVersion: Int
    let isSelectMode: Bool
    let isSelected: Bool
    let onTap: () -> Void
    let onToggleFavorite: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 10) {
            // Thumbnail with independent top-right badge & bottom-right favorite button (no hardcoded vertical padding)
            ZStack(alignment: .bottomTrailing) {
                Button(action: onTap) {
                    ZStack(alignment: .bottomTrailing) {
                        Group {
                            if let thumbnail {
                                Image(uiImage: thumbnail)
                                    .resizable()
                                    .scaledToFill()
                            } else {
                                draft.canvasTheme.color
                            }
                        }
                        .id(thumbVersion)
                        .aspectRatio(1.0, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .strokeBorder(
                                    isSelected
                                    ? AnyShapeStyle(Color.accentColor)
                                    : AnyShapeStyle(
                                        LinearGradient(
                                            colors: [Color.white.opacity(0.7), Color.primary.opacity(0.08)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    ),
                                    lineWidth: isSelected ? 3 : 1
                                )
                        )
                        .shadow(color: .black.opacity(0.08), radius: 12, y: 5)
                        .overlay(alignment: .topTrailing) {
                            if draft.kind != .infinite {
                                Text(draft.kind == .pagedPDF && draft.pdfFileName != nil ? "PDF" : draft.kind.shortName)
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(.ultraThinMaterial, in: Capsule())
                                    .overlay(
                                        Capsule().strokeBorder(
                                            colorScheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.10),
                                            lineWidth: 0.65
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

                // Independent Favorite Star Button layered cleanly on thumbnail bottom-right (tapping star never triggers card open)
                if !isSelectMode && !draft.isTrashed {
                    Button(action: onToggleFavorite) {
                        Image(systemName: draft.isFavorite ? "star.fill" : "star")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(draft.isFavorite ? Color.orange : Color.primary.opacity(0.75))
                            .frame(width: 32, height: 32)
                            .contentShape(Circle())
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay(
                                Circle().strokeBorder(
                                    colorScheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.10),
                                    lineWidth: 0.65
                                )
                            )
                    }
                    .buttonStyle(.liquidGlassPress)
                    .padding(10)
                }
            }

            Button(action: onTap) {
                VStack(spacing: 2) {
                    Text(draft.displayTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(HomeGalleryView.formatCardDate(draft.updatedAt))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}
