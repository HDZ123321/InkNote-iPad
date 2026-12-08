import SwiftUI
import UniformTypeIdentifiers

struct HomeGalleryView: View {
    @EnvironmentObject private var store: DraftStore
    let onOpenDraft: (UUID) -> Void

    @State private var isGridView = true
    @State private var isSelectMode = false
    @State private var selectedIds: Set<UUID> = []

    @State private var isShowingImporter = false
    @State private var isShowingSettings = false
    @State private var isShowingFolderSheet = false
    @State private var newFolderName = ""

    @State private var renamingDraft: Draft?
    @State private var renameText = ""

    @State private var backupShareFile: ShareableFile?
    @State private var toastMessage: String?

    private let columns = [
        GridItem(.adaptive(minimum: 175, maximum: 220), spacing: 20)
    ]

    var body: some View {
        VStack(spacing: 0) {
            topNavigationBar
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 8)

            // Header row: Bold title + filter/sort pills (matching Prodrafts home screen)
            HStack(alignment: .firstTextBaseline) {
                Text("InkNote")
                    .font(.system(size: 36, weight: .bold))

                Spacer()

                HStack(spacing: 10) {
                    if store.homeTab == .trash {
                        if store.trashCount > 0 {
                            Button(role: .destructive) {
                                store.emptyTrash()
                            } label: {
                                Label("清空废纸篓", systemImage: "trash")
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.red)
                        }
                    } else {
                        // Draft Kind filter pill (4 Prodrafts note types)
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
                            HStack(spacing: 5) {
                                Text(store.selectedKindFilter?.shortName ?? "类型")
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.caption2)
                            }
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
                        }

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
                            HStack(spacing: 5) {
                                Text(activeFolderName)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.caption2)
                            }
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
                        }

                        // Sort pill
                        Menu {
                            ForEach(DraftSortOption.allCases) { opt in
                                Button {
                                    store.sortOption = opt
                                } label: {
                                    Label(opt.displayName, systemImage: store.sortOption == opt ? "checkmark" : "")
                                }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Text(store.sortOption.displayName)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.caption2)
                            }
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
                        }

                        // Grid / List toggle
                        Button {
                            withAnimation(.snappy) { isGridView.toggle() }
                        } label: {
                            Image(systemName: isGridView ? "square.grid.2x2" : "list.bullet")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                                .frame(width: 36, height: 36)
                                .background(Color(uiColor: .secondarySystemBackground), in: Circle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 16)

            // Batch selection action bar
            if isSelectMode {
                HStack(spacing: 14) {
                    Text("已选择 \(selectedIds.count) 项")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Button("收藏") {
                        for id in selectedIds { store.toggleFavorite(draftId: id) }
                        selectedIds.removeAll()
                        isSelectMode = false
                    }
                    .disabled(selectedIds.isEmpty)

                    Button("删除", role: .destructive) {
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
                .padding(.horizontal, 24)
                .padding(.vertical, 10)
                .background(Color(uiColor: .secondarySystemBackground))
            }

            // Main content area
            if store.filteredDrafts.isEmpty {
                Spacer()
                ContentUnavailableView {
                    Label(
                        store.searchText.isEmpty ? "暂无草稿" : "未找到匹配草稿",
                        systemImage: store.searchText.isEmpty ? "scribble.variable" : "magnifyingglass"
                    )
                } description: {
                    Text(store.searchText.isEmpty ? "点击右上角 + 创建一张新的无边草稿纸" : "支持搜索标题、文本框、导图和已识别的手写内容")
                } actions: {
                    if store.searchText.isEmpty {
                        Button {
                            let created = store.createDraft()
                            onOpenDraft(created.id)
                        } label: {
                            Label("新建草稿", systemImage: "plus")
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                Spacer()
            } else if isGridView {
                ScrollView {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 24) {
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
                                        store.restoreFromTrash(draftId: draft.id)
                                        toastMessage = "已从废纸篓还原「\(draft.displayTitle)」"
                                    } else {
                                        onOpenDraft(draft.id)
                                    }
                                },
                                onToggleFavorite: {
                                    store.toggleFavorite(draftId: draft.id)
                                }
                            )
                            .contextMenu {
                                draftContextMenu(for: draft)
                            }
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 8)
                }
            } else {
                List {
                    ForEach(store.filteredDrafts) { draft in
                        Button {
                            if isSelectMode {
                                toggleSelection(draft.id)
                            } else {
                                onOpenDraft(draft.id)
                            }
                        } label: {
                            HStack(spacing: 14) {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(draft.canvasTheme.color)
                                    .frame(width: 48, height: 48)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10)
                                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                                    )

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(draft.displayTitle)
                                        .font(.headline)
                                        .foregroundStyle(.primary)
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
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .contextMenu { draftContextMenu(for: draft) }
                    }
                }
                .listStyle(.plain)
            }
        }
        .background(Color(uiColor: .systemBackground))
        .fileImporter(
            isPresented: $isShowingImporter,
            allowedContentTypes: [.pdf, .json, .plainText, .image],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                do {
                    let imported = try store.importFile(from: url)
                    if let newId = imported.createdDraftId {
                        onOpenDraft(newId)
                    } else {
                        toastMessage = imported.message
                    }
                } catch {
                    toastMessage = "导入失败：\(error.localizedDescription)"
                }
            case .failure(let error):
                toastMessage = "选择文件失败：\(error.localizedDescription)"
            }
        }
        .sheet(isPresented: $isShowingSettings) {
            SettingsModalView()
                .environmentObject(store)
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

    // MARK: - Top Floating Capsule Bar (matching Screenshot #5)

    private var topNavigationBar: some View {
        HStack(spacing: 12) {
            // Left menu circle
            Menu {
                Button {
                    isShowingSettings = true
                } label: {
                    Label("设置与 AI 配置", systemImage: "gearshape")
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

                Button {
                    isShowingImporter = true
                } label: {
                    Label("导入备份 / Markdown / 图片", systemImage: "square.and.arrow.down")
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
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 40, height: 40)
                    .background(Color(uiColor: .secondarySystemBackground), in: Circle())
            }

            Spacer()

            // Center Segmented Pill: 草稿 | 收藏夹
            HStack(spacing: 4) {
                ForEach(HomeTab.allCases) { tab in
                    Button {
                        withAnimation(.snappy) { store.homeTab = tab }
                    } label: {
                        Text(tab.displayName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(store.homeTab == tab ? Color.accentColor : Color.primary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(
                                Capsule().fill(store.homeTab == tab ? Color(uiColor: .systemBackground) : Color.clear)
                                    .shadow(color: store.homeTab == tab ? .black.opacity(0.06) : .clear, radius: 4, y: 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .background(Color(uiColor: .secondarySystemBackground), in: Capsule())

            Spacer()

            // Right utility pills: Select, 导入, +, 搜索
            HStack(spacing: 10) {
                Button {
                    withAnimation(.snappy) {
                        isSelectMode.toggle()
                        if !isSelectMode { selectedIds.removeAll() }
                    }
                } label: {
                    Image(systemName: isSelectMode ? "checkmark.circle.fill" : "checkmark.circle")
                        .font(.body.weight(.medium))
                        .foregroundStyle(isSelectMode ? Color.accentColor : .primary)
                        .frame(width: 40, height: 40)
                        .background(Color(uiColor: .secondarySystemBackground), in: Circle())
                }
                .buttonStyle(.plain)

                Button {
                    isShowingImporter = true
                } label: {
                    Text("导入")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 16)
                        .frame(height: 40)
                        .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
                }
                .buttonStyle(.plain)

                Menu {
                    Section("新建四种文稿") {
                        ForEach(DraftKind.allCases) { kind in
                            Button {
                                let d = store.createDraft(kind: kind)
                                onOpenDraft(d.id)
                            } label: {
                                Label("新建\(kind.displayName)", systemImage: kind.systemImage)
                            }
                        }
                    }
                    Section("快速导入") {
                        Button {
                            isShowingImporter = true
                        } label: {
                            Label("导入 PDF 进行批注...", systemImage: "doc.richtext")
                        }
                    }
                    Section("无限画布配色") {
                        ForEach(CanvasTheme.allCases) { theme in
                            Button {
                                let d = store.createDraft(kind: .infinite, theme: theme)
                                onOpenDraft(d.id)
                            } label: {
                                Label("无限画布 · \(theme.displayName)", systemImage: "square.fill")
                            }
                        }
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 40, height: 40)
                        .background(Color(uiColor: .secondarySystemBackground), in: Circle())
                } primaryAction: {
                    let d = store.createDraft(kind: .infinite)
                    onOpenDraft(d.id)
                }

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("搜索", text: $store.searchText)
                        .font(.subheadline)
                    if !store.searchText.isEmpty {
                        Button {
                            store.searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .frame(width: 210, height: 40)
                .background(Color(uiColor: .secondarySystemBackground), in: Capsule())
            }
        }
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

// MARK: - Thumbnail Grid Card

private struct DraftGridCard: View {
    let draft: Draft
    let thumbnail: UIImage?
    let thumbVersion: Int
    let isSelectMode: Bool
    let isSelected: Bool
    let onTap: () -> Void
    let onToggleFavorite: () -> Void

    var body: some View {
        VStack(spacing: 8) {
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
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(
                            isSelected ? Color.accentColor : Color.primary.opacity(0.08),
                            lineWidth: isSelected ? 3 : 1
                        )
                )
                .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
                .overlay(alignment: .topLeading) {
                    if draft.kind != .infinite {
                        Text(draft.kind == .pagedPDF && draft.pdfFileName != nil ? "PDF" : draft.kind.shortName)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.55), in: Capsule())
                            .padding(8)
                    }
                }

                // Star favorite button at bottom-right (matching Prodrafts screenshot)
                if !isSelectMode {
                    Button(action: onToggleFavorite) {
                        Image(systemName: draft.isFavorite ? "star.fill" : "star")
                            .font(.body)
                            .foregroundStyle(draft.isFavorite ? Color.orange : Color.white.opacity(0.9))
                            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                            .padding(10)
                    }
                    .buttonStyle(.plain)
                } else {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isSelected ? Color.accentColor : .white)
                        .shadow(color: .black.opacity(0.3), radius: 2)
                        .padding(10)
                }
            }

            VStack(spacing: 2) {
                Text(draft.displayTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(HomeGalleryView.formatCardDate(draft.updatedAt))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
    }
}
