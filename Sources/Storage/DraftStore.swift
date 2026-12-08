import Foundation
import PencilKit
import SwiftUI
import UIKit

@MainActor
final class DraftStore: ObservableObject {
    @Published var folders: [Folder] = []
    @Published var drafts: [Draft] = []
    @Published var settings: AppSettings = AppSettings()

    @Published var homeTab: HomeTab = .drafts
    @Published var selectedFolderId: UUID? = nil
    @Published var sortOption: DraftSortOption = .updatedDate
    @Published var searchText: String = ""
    @Published var thumbnailVersion: [UUID: Int] = [:]

    private let fm = FileManager.default
    private let baseDir: URL
    private let drawingsDir: URL
    private let thumbnailsDir: URL
    private let mediaDir: URL
    private let metadataURL: URL
    private let settingsURL: URL

    private let encoder: JSONEncoder = {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return enc
    }()

    private let decoder: JSONDecoder = {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return dec
    }()

    init() {
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        self.baseDir = docs.appendingPathComponent("InkNoteProData", isDirectory: true)
        self.drawingsDir = baseDir.appendingPathComponent("drawings", isDirectory: true)
        self.thumbnailsDir = baseDir.appendingPathComponent("thumbnails", isDirectory: true)
        self.mediaDir = baseDir.appendingPathComponent("media", isDirectory: true)
        self.metadataURL = baseDir.appendingPathComponent("metadata.json")
        self.settingsURL = baseDir.appendingPathComponent("settings.json")

        ensureDirectories()
        loadSettings()
        loadAll()

        if drafts.isEmpty {
            seedWelcomeDrafts()
        }
    }

    // MARK: - Queries

    var filteredDrafts: [Draft] {
        var result = drafts

        if homeTab == .favorites {
            result = result.filter { $0.isFavorite }
        }

        if let folderId = selectedFolderId {
            result = result.filter { $0.folderId == folderId }
        }

        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            result = result.filter { draft in
                draft.title.localizedCaseInsensitiveContains(query) ||
                draft.recognizedText.localizedCaseInsensitiveContains(query) ||
                draft.textItems.contains(where: { $0.text.localizedCaseInsensitiveContains(query) }) ||
                draft.mindMaps.contains(where: { Self.mindMapContains($0.root, query: query) })
            }
        }

        switch sortOption {
        case .updatedDate:
            result.sort { $0.updatedAt > $1.updatedAt }
        case .createdDate:
            result.sort { $0.createdAt > $1.createdAt }
        case .title:
            result.sort { $0.displayTitle.localizedCompare($1.displayTitle) == .orderedAscending }
        }

        return result
    }

    private static func mindMapContains(_ node: MindMapNode, query: String) -> Bool {
        if node.title.localizedCaseInsensitiveContains(query) { return true }
        return node.children.contains { mindMapContains($0, query: query) }
    }

    func draft(for id: UUID) -> Draft? {
        drafts.first(where: { $0.id == id })
    }

    // MARK: - Settings

    func saveSettings() {
        do {
            let data = try encoder.encode(settings)
            try data.write(to: settingsURL, options: .atomic)
        } catch {
            print("[DraftStore] Failed to save settings: \(error)")
        }
    }

    // MARK: - Folder CRUD

    @discardableResult
    func createFolder(name: String, icon: String = "folder") -> Folder {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let folder = Folder(name: clean.isEmpty ? "新建分类" : clean, icon: icon)
        folders.append(folder)
        persistMetadata()
        return folder
    }

    func deleteFolder(_ folder: Folder) {
        folders.removeAll { $0.id == folder.id }
        for idx in drafts.indices where drafts[idx].folderId == folder.id {
            drafts[idx].folderId = nil
        }
        if selectedFolderId == folder.id {
            selectedFolderId = nil
        }
        persistMetadata()
    }

    // MARK: - Draft CRUD

    @discardableResult
    func createDraft(
        title: String = "未命名",
        theme: CanvasTheme? = nil,
        paperStyle: PaperStyle? = nil,
        folderId: UUID? = nil
    ) -> Draft {
        let draft = Draft(
            folderId: folderId ?? selectedFolderId,
            title: title,
            isFavorite: homeTab == .favorites,
            canvasTheme: theme ?? settings.defaultCanvasTheme,
            paperStyle: paperStyle ?? settings.defaultPaperStyle
        )
        drafts.insert(draft, at: 0)
        persistMetadata()
        regenerateThumbnail(for: draft, drawing: PKDrawing())
        return draft
    }

    func updateDraft(_ updated: Draft, bumpDate: Bool = true) {
        guard let idx = drafts.firstIndex(where: { $0.id == updated.id }) else { return }
        var copy = updated
        if bumpDate {
            copy.updatedAt = Date()
        }
        drafts[idx] = copy
        persistMetadata()
    }

    func toggleFavorite(draftId: UUID) {
        guard let idx = drafts.firstIndex(where: { $0.id == draftId }) else { return }
        drafts[idx].isFavorite.toggle()
        persistMetadata()
    }

    func renameDraft(draftId: UUID, newTitle: String) {
        guard let idx = drafts.firstIndex(where: { $0.id == draftId }) else { return }
        let clean = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        drafts[idx].title = clean.isEmpty ? "未命名" : clean
        drafts[idx].updatedAt = Date()
        persistMetadata()
    }

    func duplicateDraft(draftId: UUID) {
        guard let source = draft(for: draftId) else { return }
        var copy = source
        copy.id = UUID()
        copy.title = "\(source.displayTitle) 副本"
        copy.createdAt = Date()
        copy.updatedAt = Date()
        drafts.insert(copy, at: 0)
        let drawing = loadDrawing(for: source.id)
        saveDrawing(drawing, for: copy.id)
        persistMetadata()
    }

    func deleteDraft(draftId: UUID) {
        drafts.removeAll { $0.id == draftId }
        try? fm.removeItem(at: drawingURL(for: draftId))
        try? fm.removeItem(at: thumbnailURL(for: draftId))
        persistMetadata()
    }

    // MARK: - Drawings & Thumbnails

    func loadDrawing(for draftId: UUID) -> PKDrawing {
        let url = drawingURL(for: draftId)
        guard let data = try? Data(contentsOf: url),
              let drawing = try? PKDrawing(data: data) else {
            return PKDrawing()
        }
        return drawing
    }

    func saveDrawing(_ drawing: PKDrawing, for draftId: UUID) {
        let url = drawingURL(for: draftId)
        do {
            try drawing.dataRepresentation().write(to: url, options: .atomic)
            if let idx = drafts.firstIndex(where: { $0.id == draftId }) {
                drafts[idx].updatedAt = Date()
                persistMetadata()
                regenerateThumbnail(for: drafts[idx], drawing: drawing)
            }
        } catch {
            print("[DraftStore] Failed to save drawing: \(error)")
        }
    }

    func thumbnailImage(for draftId: UUID) -> UIImage? {
        let url = thumbnailURL(for: draftId)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    func regenerateThumbnail(for draft: Draft, drawing: PKDrawing) {
        let size = CGSize(width: 360, height: 360)
        let renderer = UIGraphicsImageRenderer(size: size)
        let img = renderer.image { ctx in
            let rect = CGRect(origin: .zero, size: size)
            draft.canvasTheme.uiColor.setFill()
            ctx.fill(rect)

            // Focus on active ink bounds or center area
            let sourceRect: CGRect
            if !drawing.bounds.isNull && drawing.bounds.width > 10 && drawing.bounds.height > 10 {
                let inset = drawing.bounds.insetBy(dx: -80, dy: -80)
                let side = max(inset.width, inset.height, 600)
                sourceRect = CGRect(
                    x: inset.midX - side / 2,
                    y: inset.midY - side / 2,
                    width: side,
                    height: side
                )
            } else {
                sourceRect = CGRect(x: 900, y: 900, width: 1000, height: 1000)
            }

            let style: UIUserInterfaceStyle = draft.canvasTheme.isDark ? .dark : .light
            var strokeImage: UIImage?
            UITraitCollection(userInterfaceStyle: style).performAsCurrent {
                strokeImage = drawing.image(from: sourceRect, scale: 1.0)
            }
            strokeImage?.draw(in: rect)

            // Draw subtle preview hints for text boxes if canvas has no ink
            if drawing.strokes.isEmpty, let firstText = draft.textItems.first {
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 22, weight: .medium),
                    .foregroundColor: draft.canvasTheme.isDark ? UIColor.white.withAlphaComponent(0.85) : UIColor.darkGray
                ]
                let textRect = rect.insetBy(dx: 24, dy: 28)
                firstText.text.draw(in: textRect, withAttributes: attrs)
            }
        }

        if let png = img.pngData() {
            try? png.write(to: thumbnailURL(for: draft.id), options: .atomic)
            thumbnailVersion[draft.id, default: 0] += 1
        }
    }

    // MARK: - Media Storage

    func saveMediaImage(_ image: UIImage) -> String? {
        let name = "\(UUID().uuidString).jpg"
        let url = mediaDir.appendingPathComponent(name)
        guard let data = image.jpegData(compressionQuality: 0.85) else { return nil }
        do {
            try data.write(to: url, options: .atomic)
            return name
        } catch {
            print("[DraftStore] Failed to save media: \(error)")
            return nil
        }
    }

    func loadMediaImage(named fileName: String) -> UIImage? {
        let url = mediaDir.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    // MARK: - Cache Management

    func cacheSizeDescription() -> String {
        var totalBytes: Int64 = 0
        for dir in [thumbnailsDir, fm.temporaryDirectory] {
            if let enumerator = fm.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey]) {
                for case let fileURL as URL in enumerator {
                    if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                        totalBytes += Int64(size)
                    }
                }
            }
        }
        return ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
    }

    func clearCache() {
        for dir in [thumbnailsDir, fm.temporaryDirectory] {
            if let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                for item in items {
                    try? fm.removeItem(at: item)
                }
            }
        }
        for draft in drafts {
            let drawing = loadDrawing(for: draft.id)
            regenerateThumbnail(for: draft, drawing: drawing)
        }
    }

    // MARK: - Backup & Import

    func exportBackupJSON() throws -> URL {
        var drawingMap: [String: String] = [:]
        for draft in drafts {
            let url = drawingURL(for: draft.id)
            if let data = try? Data(contentsOf: url), !data.isEmpty {
                drawingMap[draft.id.uuidString] = data.base64EncodedString()
            }
        }
        let payload = BackupPayload(folders: folders, drafts: drafts, drawings: drawingMap)
        let data = try encoder.encode(payload)
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd-HHmmss"
        let url = fm.temporaryDirectory.appendingPathComponent("InkNote-Backup-\(df.string(from: Date())).json")
        try data.write(to: url, options: .atomic)
        return url
    }

    func importFile(from url: URL) throws -> String {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        let ext = url.pathExtension.lowercased()
        if ext == "json" {
            let data = try Data(contentsOf: url)
            let payload = try decoder.decode(BackupPayload.self, from: data)
            var existingFolderIds = Set(folders.map(\.id))
            for folder in payload.folders where !existingFolderIds.contains(folder.id) {
                folders.append(folder)
                existingFolderIds.insert(folder.id)
            }
            var count = 0
            for incoming in payload.drafts {
                if let idx = drafts.firstIndex(where: { $0.id == incoming.id }) {
                    if incoming.updatedAt > drafts[idx].updatedAt {
                        drafts[idx] = incoming
                        count += 1
                    }
                } else {
                    drafts.append(incoming)
                    count += 1
                }
                if let b64 = payload.drawings[incoming.id.uuidString],
                   let raw = Data(base64Encoded: b64) {
                    try? raw.write(to: drawingURL(for: incoming.id), options: .atomic)
                }
                let drawing = loadDrawing(for: incoming.id)
                regenerateThumbnail(for: incoming, drawing: drawing)
            }
            persistMetadata()
            return "已恢复 \(count) 篇草稿"
        } else if ext == "md" || ext == "txt" {
            let content = try String(contentsOf: url, encoding: .utf8)
            let title = url.deletingPathExtension().lastPathComponent
            var draft = createDraft(title: title)
            draft.mindMaps.append(MindMapCanvasItem.fromMarkdown(content, at: 1100, y: 1150))
            draft.textItems.append(CanvasTextItem(
                text: content,
                x: 1100,
                y: 1520,
                width: 460,
                fontSize: 18,
                colorHex: draft.canvasTheme.defaultTextColorHex
            ))
            updateDraft(draft)
            regenerateThumbnail(for: draft, drawing: PKDrawing())
            return "已导入「\(title)」并生成思维导图"
        } else if ["png", "jpg", "jpeg", "heic"].contains(ext) {
            let data = try Data(contentsOf: url)
            guard let img = UIImage(data: data), let fileName = saveMediaImage(img) else {
                throw NSError(domain: "InkNote", code: 2, userInfo: [NSLocalizedDescriptionKey: "无法读取图片文件"])
            }
            let title = url.deletingPathExtension().lastPathComponent
            var draft = createDraft(title: title)
            let aspect = max(0.3, min(3.0, img.size.height / max(1, img.size.width)))
            draft.imageItems.append(CanvasImageItem(fileName: fileName, x: 1150, y: 1150, width: 460, height: 460 * aspect))
            updateDraft(draft)
            regenerateThumbnail(for: draft, drawing: PKDrawing())
            return "已将图片导入为新草稿「\(title)」"
        } else {
            throw NSError(domain: "InkNote", code: 1, userInfo: [NSLocalizedDescriptionKey: "支持导入 .json 备份、.md/.txt 文本或图片文件"])
        }
    }

    // MARK: - Private

    private func ensureDirectories() {
        for dir in [baseDir, drawingsDir, thumbnailsDir, mediaDir] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    private func drawingURL(for id: UUID) -> URL {
        drawingsDir.appendingPathComponent("\(id.uuidString).pkdrawing")
    }

    private func thumbnailURL(for id: UUID) -> URL {
        thumbnailsDir.appendingPathComponent("\(id.uuidString).png")
    }

    private func loadSettings() {
        guard let data = try? Data(contentsOf: settingsURL),
              let loaded = try? decoder.decode(AppSettings.self, from: data) else { return }
        self.settings = loaded
    }

    private func loadAll() {
        guard let data = try? Data(contentsOf: metadataURL),
              let snapshot = try? decoder.decode(StoreSnapshot.self, from: data) else { return }
        self.folders = snapshot.folders
        self.drafts = snapshot.drafts
    }

    private func persistMetadata() {
        let snapshot = StoreSnapshot(folders: folders, drafts: drafts)
        do {
            let data = try encoder.encode(snapshot)
            try data.write(to: metadataURL, options: .atomic)
        } catch {
            print("[DraftStore] Failed to persist metadata: \(error)")
        }
    }

    private func seedWelcomeDrafts() {
        let study = Folder(name: "学习草稿", icon: "book")
        let idea = Folder(name: "灵感导图", icon: "brain.head.profile")
        folders = [study, idea]

        var welcome = Draft(
            folderId: study.id,
            title: "欢迎使用 InkNote 无边草稿",
            isFavorite: true,
            canvasTheme: .eyeCareGreen,
            paperStyle: .blank,
            textItems: [
                CanvasTextItem(
                    text: "欢迎来到无边草稿画布！\n• 顶部左侧悬浮条：切换圆珠笔、钢笔、铅笔、荧光笔、橡皮、套索与对象选择\n• 顶部右侧悬浮条：AI 助手、悬浮计算器、思维导图、插入图片、手写搜索与设置\n• 左下角显示实时缩放比例，可一键锁定画布防误触",
                    x: 1120,
                    y: 1120,
                    width: 480,
                    fontSize: 19,
                    colorHex: "#1C1C1E",
                    isSticky: true,
                    stickyColorHex: "#FFFFFF"
                )
            ],
            mindMaps: [
                MindMapCanvasItem.defaultMap(at: 1120, y: 1380)
            ]
        )
        welcome.updatedAt = Date()

        let darkBoard = Draft(
            folderId: idea.id,
            title: "暗黑灵感白板",
            isFavorite: true,
            canvasTheme: .midnightBlack,
            paperStyle: .dotted,
            textItems: [
                CanvasTextItem(
                    text: "夜览黑画布：适合高对比度荧光笔与数学草稿推导",
                    x: 1140,
                    y: 1160,
                    width: 420,
                    fontSize: 20,
                    colorHex: "#F2F2F7"
                )
            ]
        )

        drafts = [welcome, darkBoard]
        persistMetadata()
        for d in drafts {
            regenerateThumbnail(for: d, drawing: PKDrawing())
        }
    }
}
