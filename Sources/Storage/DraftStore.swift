import Combine
import Foundation
import ImageIO
import OSLog
import PencilKit
import PDFKit
import SwiftUI
import UIKit

@MainActor
final class DraftStore: ObservableObject {
    private let logger = Logger(subsystem: "com.inknote.ipad", category: "DraftStore")
    @Published var folders: [Folder] = []
    @Published var drafts: [Draft] = [] {
        didSet { draftsMutationRevision &+= 1 }
    }
    @Published var settings: AppSettings = AppSettings()

    @Published var homeTab: HomeTab = .drafts
    @Published var selectedFolderId: UUID? = nil
    @Published var selectedKindFilter: DraftKind? = nil
    @Published var sortOption: DraftSortOption = .updatedDate
    @Published var searchText: String = ""
    @Published var thumbnailVersion: [UUID: Int] = [:]
    @Published var pendingIncomingFile: IncomingSharedFile? = nil
    @Published var incomingErrorMessage: String? = nil
    @Published var pendingDeepLinkDraftId: UUID? = nil
    /// Non-published to avoid broadcasting global SwiftUI redraws on every pan/zoom frame.
    var activeViewportCenter: CGPoint? = nil

    private struct SavedViewportRecord: Codable, Equatable {
        var centerX: Double
        var centerY: Double
        var zoomScale: Double
    }

    private struct DraftFilterCacheKey: Equatable {
        let revision: UInt64
        let tab: HomeTab
        let folderId: UUID?
        let kind: DraftKind?
        let sort: DraftSortOption
        let query: String
    }

    private var draftsMutationRevision: UInt64 = 0
    private var cachedFilterKey: DraftFilterCacheKey? = nil
    private var cachedFilteredDrafts: [Draft] = []
    /// Non-published viewport store persisted separately to viewports.json so pan/zoom saves NEVER trigger full-app SwiftUI redraws or metadata.json rewrites!
    private var persistedViewports: [UUID: SavedViewportRecord] = [:]
    private var viewportsSaveWorkItem: DispatchWorkItem? = nil
    private var hasPendingViewportFileWrite: Bool = false

    private var incomingFileQueue: [IncomingSharedFile] = []
    private var recentlyStagedInboxPaths: [String: Date] = [:]
    private var metadataLoadFailed = false
    private var keychainLoadFailed = false
    private var drawingMutationCounters: [UUID: UInt64] = [:]

    private struct PageDrawingKey: Hashable, Sendable {
        let draftId: UUID
        let pageId: UUID
    }

    private let fm = FileManager.default
    private let ioQueue = DispatchQueue(label: "com.inknote.store.io", qos: .utility)
    private var metadataSaveWorkItem: DispatchWorkItem?
    private var drawingSaveWorkItems: [UUID: DispatchWorkItem] = [:]
    private var drawingSaveGenerations: [UUID: UInt64] = [:]
    private var pageDrawingSaveWorkItems: [PageDrawingKey: DispatchWorkItem] = [:]
    private var thumbnailWorkItems: [UUID: DispatchWorkItem] = [:]
    private var viewportSaveWorkItems: [UUID: DispatchWorkItem] = [:]
    private var pendingDrawingsToFlush: [UUID: PKDrawing] = [:]
    private var pendingPageDrawingsToFlush: [PageDrawingKey: PKDrawing] = [:]
    private var pageDrawingSaveGenerations: [PageDrawingKey: UInt64] = [:]
    private var pendingViewports: [UUID: (center: CGPoint, zoom: CGFloat)] = [:]
    private var hasPendingMetadataWrite = false
    private var settingsSaveWorkItem: DispatchWorkItem? = nil
    private var hasPendingSettingsWrite = false
    private var lastSavedKeychainAPIKey: String? = nil

    private let mediaImageCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 64
        cache.totalCostLimit = 120 * 1024 * 1024
        return cache
    }()
    private let thumbnailCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 120
        cache.totalCostLimit = 36 * 1024 * 1024
        return cache
    }()
    /// Optional callback registered by an open `CanvasWorkspaceView` so `clearCache()` never deletes media/files referenced in active Undo/Redo history.
    var activeWorkspaceReferencedFilesProvider: (() -> Set<String>)? = nil
    private var activeStagingFileNames: Set<String> = []
    private var protectedDataCancellable: AnyCancellable? = nil
    private var lastThumbnailSignatures: [UUID: String] = [:]
    private var memoryWarningCancellable: AnyCancellable? = nil
    private let baseDir: URL
    private let drawingsDir: URL
    private let thumbnailsDir: URL
    private let mediaDir: URL
    private let pdfsDir: URL
    private let audioDir: URL
    private let filesDir: URL
    private let metadataURL: URL
    private let metadataBackupURL: URL
    private let viewportsURL: URL
    private let settingsURL: URL

    private let encoder: JSONEncoder = {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        return enc
    }()

    private let prettyEncoder: JSONEncoder = {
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
        self.pdfsDir = baseDir.appendingPathComponent("pdfs", isDirectory: true)
        self.audioDir = baseDir.appendingPathComponent("audio", isDirectory: true)
        self.filesDir = baseDir.appendingPathComponent("files", isDirectory: true)
        self.metadataURL = baseDir.appendingPathComponent("metadata.json")
        self.metadataBackupURL = baseDir.appendingPathComponent("metadata.bak.json")
        self.viewportsURL = baseDir.appendingPathComponent("viewports.json")
        self.settingsURL = baseDir.appendingPathComponent("settings.json")

        ensureDirectories()
        loadSettings()
        loadAll()
        loadPersistedViewports()

        let hw = DiagnosticsService.shared.hardware
        mediaImageCache.totalCostLimit = hw.recommendedMediaCacheMB * 1024 * 1024
        thumbnailCache.totalCostLimit = hw.recommendedThumbCacheMB * 1024 * 1024

        memoryWarningCancellable = NotificationCenter.default
            .publisher(for: UIApplication.didReceiveMemoryWarningNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.purgeMemoryCaches(reason: "系统内存警告")
            }

        protectedDataCancellable = NotificationCenter.default
            .publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.keychainLoadFailed else { return }
                if case .success(let secureKey) = KeychainHelper.loadStringResult(account: Self.apiKeyKeychainAccount) {
                    self.keychainLoadFailed = false
                    if let secureKey, !secureKey.isEmpty, self.settings.aiAPIKey.isEmpty {
                        self.settings.aiAPIKey = secureKey
                        self.lastSavedKeychainAPIKey = secureKey
                    }
                }
            }

        UIApplication.shared.isIdleTimerDisabled = settings.keepScreenAwake

        if drafts.isEmpty && !metadataLoadFailed {
            seedWelcomeDrafts()
        }
    }

    // MARK: - Queries

    var filteredDrafts: [Draft] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = DraftFilterCacheKey(
            revision: draftsMutationRevision,
            tab: homeTab,
            folderId: selectedFolderId,
            kind: selectedKindFilter,
            sort: sortOption,
            query: query
        )
        if cachedFilterKey == key {
            return cachedFilteredDrafts
        }

        var result: [Draft]
        switch homeTab {
        case .drafts:
            result = drafts.filter { !$0.isTrashed }
        case .favorites:
            result = drafts.filter { !$0.isTrashed && $0.isFavorite }
        case .trash:
            result = drafts.filter { $0.isTrashed }
        }

        if homeTab != .trash {
            if let folderId = selectedFolderId {
                result = result.filter { $0.folderId == folderId }
            }
            if let kindFilter = selectedKindFilter {
                result = result.filter { $0.kind == kindFilter }
            }
        }

        if !query.isEmpty {
            result = result.filter { $0.matchesSearchQuery(query) }
        }

        switch sortOption {
        case .updatedDate:
            result.sort { $0.updatedAt > $1.updatedAt }
        case .createdDate:
            result.sort { $0.createdAt > $1.createdAt }
        case .title:
            result.sort { $0.displayTitle.localizedCompare($1.displayTitle) == .orderedAscending }
        }

        cachedFilterKey = key
        cachedFilteredDrafts = result
        return result
    }

    func moveDrafts(_ ids: Set<UUID>, toFolder folderId: UUID?) {
        guard !ids.isEmpty else { return }
        var changed = false
        for i in drafts.indices where ids.contains(drafts[i].id) {
            if drafts[i].folderId != folderId {
                drafts[i].folderId = folderId
                drafts[i].updatedAt = Date()
                changed = true
            }
        }
        if changed {
            persistMetadata()
        }
    }

    var trashCount: Int {
        drafts.filter(\.isTrashed).count
    }

    private static func mindMapContains(_ node: MindMapNode, query: String) -> Bool {
        if node.title.localizedCaseInsensitiveContains(query) { return true }
        return node.children.contains { mindMapContains($0, query: query) }
    }

    func draft(for id: UUID) -> Draft? {
        drafts.first(where: { $0.id == id })
    }

    // MARK: - Settings (API Key stored securely in Keychain, never plaintext in Documents/settings.json)

    private static let apiKeyKeychainAccount = "inknote.ai.apiKey"

    func saveSettings(immediate: Bool = false) {
        UIApplication.shared.isIdleTimerDisabled = settings.keepScreenAwake
        DiagnosticsService.shared.applySettings(settings)
        let trimmedKey = settings.aiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedKey != lastSavedKeychainAPIKey && (!trimmedKey.isEmpty || !keychainLoadFailed) {
            let res = KeychainHelper.saveString(trimmedKey, account: Self.apiKeyKeychainAccount)
            if case .success = res {
                keychainLoadFailed = false
                lastSavedKeychainAPIKey = trimmedKey
            }
        }
        hasPendingSettingsWrite = true
        settingsSaveWorkItem?.cancel()
        settingsSaveWorkItem = nil

        if immediate {
            writeSettingsNow(async: false)
            return
        }

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.settingsSaveWorkItem = nil
            self.writeSettingsNow(async: true)
        }
        settingsSaveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: work)
    }

    private func writeSettingsNow(async: Bool) {
        hasPendingSettingsWrite = false
        var sanitized = settings
        sanitized.aiAPIKey = ""
        let url = settingsURL
        let log = logger
        guard let data = try? encoder.encode(sanitized) else { return }
        let block: @Sendable () -> Void = {
            do {
                try data.write(to: url, options: .atomic)
            } catch {
                log.error("Failed to save settings: \(error.localizedDescription, privacy: .public)")
                DiagnosticsService.log(.error, level: .error, source: "DraftStore", "保存设置失败: \(error.localizedDescription)")
            }
        }
        if async {
            ioQueue.async(execute: block)
        } else {
            ioQueue.sync(execute: block)
        }
    }

    /// Parses `inknote://draft/<uuid>` deep links and routes to the matching active draft.
    func handleDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == "inknote" else { return }
        let host = url.host?.lowercased() ?? ""
        let pathParts = url.pathComponents.filter { $0 != "/" }
        let candidateIdStr: String? = (host == "draft") ? pathParts.first : (pathParts.first == "draft" ? pathParts.dropFirst().first : nil)
        if let idStr = candidateIdStr,
           let targetId = UUID(uuidString: idStr),
           let target = draft(for: targetId),
           !target.isTrashed {
            pendingDeepLinkDraftId = targetId
            DiagnosticsService.log(.feature, level: .info, source: "AppURL", "深度链接跳转草稿: \(target.displayTitle)")
        } else {
            DiagnosticsService.log(.feature, level: .warn, source: "AppURL", "无法匹配深度链接目标: \(url.absoluteString)")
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

    func renameFolder(_ folder: Folder, newName: String) {
        guard let idx = folders.firstIndex(where: { $0.id == folder.id }) else { return }
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        folders[idx].name = clean
        persistMetadata()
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

    // MARK: - Draft CRUD & Trash

    @discardableResult
    func createDraft(
        kind: DraftKind = .infinite,
        title: String = "未命名",
        theme: CanvasTheme? = nil,
        paperStyle: PaperStyle? = nil,
        sizePreset: CanvasSizePreset? = nil,
        folderId: UUID? = nil
    ) -> Draft {
        let resolvedPreset: CanvasSizePreset = sizePreset ?? (kind == .vertical ? .verticalInfinite : .infinite)
        let resolvedKind: DraftKind = (kind == .pagedPDF || kind == .document) ? kind : resolvedPreset.draftKind
        let chosenTheme = theme ?? (resolvedKind == .pagedPDF || resolvedKind == .document ? .pureWhite : settings.defaultCanvasTheme)
        let chosenPaper = paperStyle ?? (resolvedKind == .vertical || resolvedKind == .pagedPDF ? .lined : settings.defaultPaperStyle)

        var draft = Draft(
            folderId: folderId ?? selectedFolderId,
            kind: resolvedKind,
            title: title,
            isFavorite: homeTab == .favorites,
            canvasTheme: chosenTheme,
            paperStyle: chosenPaper,
            sizePreset: resolvedPreset
        )

        switch resolvedKind {
        case .infinite, .vertical:
            let dims = resolvedPreset.dimensions
            draft.canvasWidth = Double(dims.width)
            draft.canvasHeight = Double(dims.height)
        case .pagedPDF:
            draft.pages = [DraftPage(paperStyle: chosenPaper)]
        case .document:
            draft.documentMarkdown = "# \(title == "未命名" ? "新文本文稿" : title)\n\n在此开始整理长篇笔记、会议纪要或学习总结...\n\n## 核心要点\n- [ ] 待办事项 1\n- [ ] 待办事项 2\n"
        }

        drafts.insert(draft, at: 0)
        persistMetadata()
        regenerateThumbnail(for: draft, drawing: PKDrawing())
        DiagnosticsService.log(.feature, level: .info, source: "DraftStore", "新建草稿「\(draft.displayTitle)」(\(draft.kind.rawValue), \(draft.sizePreset.rawValue))")
        return draft
    }

    func updateDraft(_ updated: Draft, bumpDate: Bool = true, preserveViewport: Bool = true) {
        guard let idx = drafts.firstIndex(where: { $0.id == updated.id }) else { return }
        var copy = updated
        if preserveViewport {
            if let pending = pendingViewports[updated.id] {
                copy.lastViewportCenterX = Double(pending.center.x)
                copy.lastViewportCenterY = Double(pending.center.y)
                copy.lastZoomScale = Double(pending.zoom)
            } else if let existingX = drafts[idx].lastViewportCenterX,
                      let existingY = drafts[idx].lastViewportCenterY,
                      let existingZ = drafts[idx].lastZoomScale {
                // Always prefer the store's latest committed viewport over potentially stale Draft snapshots
                copy.lastViewportCenterX = existingX
                copy.lastViewportCenterY = existingY
                copy.lastZoomScale = existingZ
            }
        } else {
            viewportSaveWorkItems.removeValue(forKey: updated.id)?.cancel()
            pendingViewports.removeValue(forKey: updated.id)
        }
        if bumpDate {
            copy.updatedAt = Date()
        }
        drafts[idx] = copy
        persistMetadata()
    }

    /// Atomic in-place mutation against the latest stored Draft so concurrent edits, deletions,
    /// OCR results, and viewport updates NEVER get overwritten by stale value snapshots.
    func mutateDraft(
        id draftId: UUID,
        bumpDate: Bool = true,
        preserveViewport: Bool = true,
        _ body: (inout Draft) -> Void
    ) {
        guard let idx = drafts.firstIndex(where: { $0.id == draftId }) else { return }
        var latest = drafts[idx]
        body(&latest)
        if !preserveViewport {
            viewportSaveWorkItems.removeValue(forKey: draftId)?.cancel()
            pendingViewports.removeValue(forKey: draftId)
        } else if let pending = pendingViewports[draftId] {
            latest.lastViewportCenterX = Double(pending.center.x)
            latest.lastViewportCenterY = Double(pending.center.y)
            latest.lastZoomScale = Double(pending.zoom)
        }
        if bumpDate {
            latest.updatedAt = Date()
        }
        drafts[idx] = latest
        persistMetadata()
    }

    func currentDrawingGeneration(for draftId: UUID) -> UInt64 {
        drawingMutationCounters[draftId] ?? 0
    }

    /// Partial update for asynchronous OCR recognized text so background OCR NEVER overwrites newer viewport state, canvas objects, or newer drawing revisions.
    func updateRecognizedText(_ text: String, for draftId: UUID, expectedGeneration: UInt64? = nil) {
        if let expected = expectedGeneration, (drawingMutationCounters[draftId] ?? 0) != expected {
            return
        }
        guard let idx = drafts.firstIndex(where: { $0.id == draftId }) else { return }
        guard drafts[idx].recognizedText != text else { return }
        drafts[idx].recognizedText = text
        persistMetadata()
    }

    /// Partial update for per-draft persisted AI conversation history (capped to the latest 30 turns to keep metadata lean).
    func updateAIChatHistory(_ messages: [AIMessage], for draftId: UUID) {
        guard let idx = drafts.firstIndex(where: { $0.id == draftId }) else { return }
        let trimmed = Array(messages.suffix(30))
        guard drafts[idx].aiChatHistory != trimmed else { return }
        drafts[idx].aiChatHistory = trimmed
        persistMetadata()
    }

    /// Partial update for per-draft persisted Doubao native bridge conversation history (capped to latest 30 turns).
    func updateDoubaoChatHistory(_ messages: [AIMessage], for draftId: UUID) {
        guard let idx = drafts.firstIndex(where: { $0.id == draftId }) else { return }
        let trimmed = Array(messages.suffix(30))
        guard drafts[idx].doubaoChatHistory != trimmed else { return }
        drafts[idx].doubaoChatHistory = trimmed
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
        copy.deletedAt = nil
        copy.createdAt = Date()
        copy.updatedAt = Date()

        // Duplicate PDF file & per-page drawings for pagedPDF drafts
        var pdfCopySucceeded = (source.pdfFileName == nil)
        if let srcPdf = source.pdfFileName {
            let newPdf = "\(UUID().uuidString).pdf"
            if (try? fm.copyItem(at: pdfURL(named: srcPdf), to: pdfURL(named: newPdf))) != nil {
                copy.pdfFileName = newPdf
                pdfCopySucceeded = true
            } else {
                copy.pdfFileName = nil
                pdfCopySucceeded = false
            }
        }
        // Deep-copy audio recordings so deleting one copy never breaks the original
        var copiedRecordings: [AudioRecordingItem] = []
        for var rec in source.recordings {
            let newAudio = "rec-\(UUID().uuidString).m4a"
            if (try? fm.copyItem(at: audioURL(named: rec.fileName), to: audioURL(named: newAudio))) != nil {
                rec.id = UUID()
                rec.fileName = newAudio
                copiedRecordings.append(rec)
            }
        }
        copy.recordings = copiedRecordings

        // Deep-copy embedded image media files & regenerate item UUIDs
        var copiedImages: [CanvasImageItem] = []
        for var imgItem in source.imageItems {
            let ext = URL(fileURLWithPath: imgItem.fileName).pathExtension
            let safeExt = ext.isEmpty ? "jpg" : ext
            let newFileName = "\(UUID().uuidString).\(safeExt)"
            if (try? fm.copyItem(at: mediaURL(named: imgItem.fileName), to: mediaURL(named: newFileName))) != nil {
                imgItem.id = UUID()
                imgItem.fileName = newFileName
                copiedImages.append(imgItem)
            }
        }
        copy.imageItems = copiedImages

        // Deep-copy embedded file cards & regenerate item UUIDs
        var copiedFileCards: [CanvasFileCardItem] = []
        for var cardItem in source.fileCardItems {
            let ext = URL(fileURLWithPath: cardItem.fileName).pathExtension
            let safeExt = ext.isEmpty ? (cardItem.fileExtension.isEmpty ? "dat" : cardItem.fileExtension) : ext
            let newFileName = "\(UUID().uuidString).\(safeExt)"
            if (try? fm.copyItem(at: fileURL(named: cardItem.fileName), to: fileURL(named: newFileName))) != nil {
                cardItem.id = UUID()
                cardItem.fileName = newFileName
                copiedFileCards.append(cardItem)
            }
        }
        copy.fileCardItems = copiedFileCards

        // Regenerate remaining object UUIDs so SwiftUI identifiers never collide between source & copy
        copy.textItems = source.textItems.map { var item = $0; item.id = UUID(); return item }
        copy.tapeItems = source.tapeItems.map { var item = $0; item.id = UUID(); return item }
        copy.shapeItems = source.shapeItems.map { var item = $0; item.id = UUID(); return item }
        copy.tableItems = source.tableItems.map { var item = $0; item.id = UUID(); return item }
        copy.stickerItems = source.stickerItems.map { var item = $0; item.id = UUID(); return item }
        copy.webCardItems = source.webCardItems.map { var item = $0; item.id = UUID(); return item }
        copy.formulaItems = source.formulaItems.map { var item = $0; item.id = UUID(); return item }
        copy.mindMaps = source.mindMaps.map { var item = $0; item.id = UUID(); return item }
        copy.bookmarks = source.bookmarks.map { var item = $0; item.id = UUID(); return item }

        var newPages: [DraftPage] = []
        var firstPageDrawingForThumb = PKDrawing()
        for (idx, page) in source.pages.enumerated() {
            var newPage = page
            newPage.id = UUID()
            if !pdfCopySucceeded {
                newPage.pdfPageIndex = nil
            }
            let pageDrawing = loadPageDrawing(draftId: source.id, pageId: page.id)
            if idx == 0 {
                firstPageDrawingForThumb = pageDrawing
            }
            if !pageDrawing.strokes.isEmpty {
                savePageDrawing(pageDrawing, draftId: copy.id, pageId: newPage.id)
            }
            newPages.append(newPage)
        }
        copy.pages = newPages

        if let srcVP = latestViewportState(for: source.id) {
            persistedViewports[copy.id] = SavedViewportRecord(centerX: srcVP.centerX, centerY: srcVP.centerY, zoomScale: srcVP.zoomScale)
            persistViewportsFile(async: true)
        }

        drafts.insert(copy, at: 0)
        if copy.kind == .infinite || copy.kind == .vertical {
            let drawing = loadDrawing(for: source.id)
            saveDrawing(drawing, for: copy.id)
            regenerateThumbnail(for: copy, drawing: drawing, force: true)
        } else if copy.kind == .pagedPDF, !copy.pages.isEmpty {
            regenerateThumbnail(for: copy, drawing: firstPageDrawingForThumb, force: true)
        } else {
            regenerateThumbnail(for: copy, drawing: PKDrawing(), force: true)
        }
        persistMetadata()
    }

    /// Moves a draft to Trash (废纸篓).
    func moveToTrash(draftId: UUID) {
        guard let idx = drafts.firstIndex(where: { $0.id == draftId }) else { return }
        drafts[idx].deletedAt = Date()
        persistMetadata()
    }

    /// Restores a draft from Trash.
    func restoreFromTrash(draftId: UUID) {
        guard let idx = drafts.firstIndex(where: { $0.id == draftId }) else { return }
        drafts[idx].deletedAt = nil
        persistMetadata()
    }

    /// Permanently deletes a draft and safely cleans up unreferenced associated files on ioQueue (prevents zombie rewrites).
    func permanentlyDeleteDraft(draftId: UUID) {
        let target = draft(for: draftId)
        drafts.removeAll { $0.id == draftId }

        drawingSaveWorkItems.removeValue(forKey: draftId)?.cancel()
        drawingSaveGenerations.removeValue(forKey: draftId)
        thumbnailWorkItems.removeValue(forKey: draftId)?.cancel()
        viewportSaveWorkItems.removeValue(forKey: draftId)?.cancel()
        pendingDrawingsToFlush.removeValue(forKey: draftId)
        pendingViewports.removeValue(forKey: draftId)
        if persistedViewports.removeValue(forKey: draftId) != nil {
            scheduleViewportsFileWrite()
        }
        drawingMutationCounters.removeValue(forKey: draftId)
        for key in Array(pageDrawingSaveWorkItems.keys) where key.draftId == draftId {
            pageDrawingSaveWorkItems.removeValue(forKey: key)?.cancel()
        }
        for key in Array(pendingPageDrawingsToFlush.keys) where key.draftId == draftId {
            pendingPageDrawingsToFlush.removeValue(forKey: key)
        }
        for key in Array(pageDrawingSaveGenerations.keys) where key.draftId == draftId {
            pageDrawingSaveGenerations.removeValue(forKey: key)
        }
        thumbnailCache.removeObject(forKey: draftId.uuidString as NSString)
        for b in stride(from: 120, through: 540, by: 120) {
            thumbnailCache.removeObject(forKey: "\(draftId.uuidString)#\(b)" as NSString)
        }
        lastThumbnailSignatures.removeValue(forKey: draftId)

        var urlsToRemove: [URL] = [
            drawingURL(for: draftId),
            thumbnailURL(for: draftId)
        ]

        if let target {
            for page in target.pages {
                urlsToRemove.append(pageDrawingURL(draftId: draftId, pageId: page.id))
            }
            let remainingAudio = Set(drafts.flatMap { $0.recordings.map(\.fileName) })
            for rec in target.recordings where !remainingAudio.contains(rec.fileName) {
                urlsToRemove.append(audioURL(named: rec.fileName))
            }
            let remainingPdfs = Set(drafts.compactMap(\.pdfFileName))
            if let pdf = target.pdfFileName, !remainingPdfs.contains(pdf) {
                urlsToRemove.append(pdfURL(named: pdf))
            }
            let remainingMedia = Set(drafts.flatMap { $0.imageItems.map(\.fileName) })
            for img in target.imageItems where !remainingMedia.contains(img.fileName) {
                evictMediaImageCache(named: img.fileName)
                urlsToRemove.append(mediaDir.appendingPathComponent(img.fileName))
            }
            let remainingFiles = Set(drafts.flatMap { $0.fileCardItems.map(\.fileName) })
            for card in target.fileCardItems where !remainingFiles.contains(card.fileName) {
                urlsToRemove.append(fileURL(named: card.fileName))
            }
        }

        // Dispatch file deletions onto ioQueue so they run strictly AFTER any previously enqueued async writes.
        let removeList = urlsToRemove
        ioQueue.async {
            let localFM = FileManager.default
            for url in removeList {
                try? localFM.removeItem(at: url)
            }
        }
        persistMetadata()
        DiagnosticsService.log(.feature, level: .info, source: "DraftStore", "永久删除草稿 \(draftId.uuidString.prefix(8))")
    }

    private func evictMediaImageCache(named fileName: String) {
        mediaImageCache.removeObject(forKey: fileName as NSString)
        for bucket in stride(from: 400, through: 2800, by: 400) {
            mediaImageCache.removeObject(forKey: "\(fileName)#\(bucket)" as NSString)
        }
    }

    /// Safely deletes an embedded image file from mediaDir when no remaining draft references it.
    func cleanupMediaFileIfUnreferenced(_ fileName: String) {
        guard !fileName.isEmpty else { return }
        let stillReferenced = drafts.contains { draft in
            draft.imageItems.contains { $0.fileName == fileName }
        }
        guard !stillReferenced else { return }
        evictMediaImageCache(named: fileName)
        let url = mediaDir.appendingPathComponent(fileName)
        ioQueue.async {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Safely deletes an embedded file card document from filesDir when no remaining draft references it.
    func cleanupFileCardIfUnreferenced(_ fileName: String) {
        guard !fileName.isEmpty else { return }
        let stillReferenced = drafts.contains { draft in
            draft.fileCardItems.contains { $0.fileName == fileName }
        }
        guard !stillReferenced else { return }
        let url = fileURL(named: fileName)
        ioQueue.async {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Removes a deleted PDF/paged page's drawing file & pending write state.
    func deletePageDrawing(draftId: UUID, pageId: UUID) {
        let key = PageDrawingKey(draftId: draftId, pageId: pageId)
        pageDrawingSaveWorkItems.removeValue(forKey: key)?.cancel()
        pendingPageDrawingsToFlush.removeValue(forKey: key)
        pageDrawingSaveGenerations[key] = (pageDrawingSaveGenerations[key] ?? 0) &+ 1
        let url = pageDrawingURL(draftId: draftId, pageId: pageId)
        ioQueue.async {
            try? FileManager.default.removeItem(at: url)
        }
    }

    func emptyTrash() {
        let trashedIds = drafts.filter(\.isTrashed).map(\.id)
        for id in trashedIds {
            permanentlyDeleteDraft(draftId: id)
        }
    }

    // MARK: - High-Performance Async Drawings & Debounced Disk Persistence (Zero Main-Thread Stutter!)

    func loadDrawing(for draftId: UUID) -> PKDrawing {
        if let pending = pendingDrawingsToFlush[draftId] {
            return pending
        }
        let url = drawingURL(for: draftId)
        guard let data = try? Data(contentsOf: url),
              let drawing = try? PKDrawing(data: data) else {
            return PKDrawing()
        }
        return drawing
    }

    /// Saves Apple Pencil strokes asynchronously with debouncing so writing stays locked at 120Hz with zero UI re-renders!
    func saveDrawing(_ drawing: PKDrawing, for draftId: UUID) {
        pendingDrawingsToFlush[draftId] = drawing
        drawingMutationCounters[draftId] = (drawingMutationCounters[draftId] ?? 0) &+ 1
        let generation = (drawingSaveGenerations[draftId] ?? 0) &+ 1
        drawingSaveGenerations[draftId] = generation
        let url = drawingURL(for: draftId)
        let log = logger

        drawingSaveWorkItems[draftId]?.cancel()
        let writeWork = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.drawingSaveWorkItems.removeValue(forKey: draftId)
            let rawData = drawing.dataRepresentation()
            self.ioQueue.async { [weak self] in
                do {
                    try rawData.write(to: url, options: .atomic)
                    Task { @MainActor [weak self] in
                        guard let self, self.drawingSaveGenerations[draftId] == generation else { return }
                        self.pendingDrawingsToFlush.removeValue(forKey: draftId)
                    }
                } catch {
                    log.error("Failed to save drawing: \(error.localizedDescription, privacy: .public)")
                    DiagnosticsService.log(.error, level: .error, source: "DraftStore", "保存手写笔迹失败: \(error.localizedDescription)")
                }
            }
        }
        drawingSaveWorkItems[draftId] = writeWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32, execute: writeWork)

        // Debounced thumbnail update (1.8s after pen lifts) so rapid writing NEVER triggers bitmap rendering!
        thumbnailWorkItems[draftId]?.cancel()
        let thumbWork = DispatchWorkItem { [weak self] in
            guard let self, let current = self.draft(for: draftId) else { return }
            self.regenerateThumbnail(for: current, drawing: drawing)
        }
        thumbnailWorkItems[draftId] = thumbWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: thumbWork)
    }

    func loadPageDrawing(draftId: UUID, pageId: UUID) -> PKDrawing {
        let key = PageDrawingKey(draftId: draftId, pageId: pageId)
        if let pending = pendingPageDrawingsToFlush[key] {
            return pending
        }
        let url = pageDrawingURL(draftId: draftId, pageId: pageId)
        guard let data = try? Data(contentsOf: url),
              let drawing = try? PKDrawing(data: data) else {
            return PKDrawing()
        }
        return drawing
    }

    func pageDrawingFileURL(draftId: UUID, pageId: UUID) -> URL {
        pageDrawingURL(draftId: draftId, pageId: pageId)
    }

    func pendingPageDrawingData(draftId: UUID, pageId: UUID) -> Data? {
        pendingPageDrawingsToFlush[PageDrawingKey(draftId: draftId, pageId: pageId)]?.dataRepresentation()
    }

    /// Debounced page drawing persistence (serializes on MainActor inside debounced block, writes atomically on ioQueue).
    func savePageDrawing(_ drawing: PKDrawing, draftId: UUID, pageId: UUID) {
        let key = PageDrawingKey(draftId: draftId, pageId: pageId)
        pendingPageDrawingsToFlush[key] = drawing
        let generation = (pageDrawingSaveGenerations[key] ?? 0) &+ 1
        pageDrawingSaveGenerations[key] = generation

        let url = pageDrawingURL(draftId: draftId, pageId: pageId)
        let log = logger

        pageDrawingSaveWorkItems[key]?.cancel()
        let writeWork = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pageDrawingSaveWorkItems.removeValue(forKey: key)
            let rawData = drawing.dataRepresentation()
            self.ioQueue.async { [weak self] in
                do {
                    try rawData.write(to: url, options: .atomic)
                    Task { @MainActor [weak self] in
                        guard let self, self.pageDrawingSaveGenerations[key] == generation else { return }
                        self.pendingPageDrawingsToFlush.removeValue(forKey: key)
                    }
                } catch {
                    log.error("Failed to save page drawing: \(error.localizedDescription, privacy: .public)")
                    DiagnosticsService.log(.error, level: .error, source: "DraftStore", "保存分页笔迹失败: \(error.localizedDescription)")
                }
            }
        }
        pageDrawingSaveWorkItems[key] = writeWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32, execute: writeWork)

        thumbnailWorkItems[draftId]?.cancel()
        let thumbWork = DispatchWorkItem { [weak self] in
            guard let self, let current = self.draft(for: draftId), current.pages.first?.id == pageId else { return }
            self.regenerateThumbnail(for: current, drawing: drawing)
        }
        thumbnailWorkItems[draftId] = thumbWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: thumbWork)
    }

    func flushPageDrawingSaves(for specificDraftId: UUID? = nil, synchronous: Bool = false) {
        let matchingWorkKeys = pageDrawingSaveWorkItems.keys.filter { specificDraftId == nil || $0.draftId == specificDraftId }
        for key in matchingWorkKeys {
            pageDrawingSaveWorkItems.removeValue(forKey: key)?.cancel()
        }

        let matchingPendingKeys = Array(pendingPageDrawingsToFlush.keys.filter { specificDraftId == nil || $0.draftId == specificDraftId })
        let log = logger
        for key in matchingPendingKeys {
            guard let drawing = pendingPageDrawingsToFlush[key] else { continue }
            let generation = (pageDrawingSaveGenerations[key] ?? 0) &+ 1
            pageDrawingSaveGenerations[key] = generation
            let url = pageDrawingURL(draftId: key.draftId, pageId: key.pageId)
            let rawData = drawing.dataRepresentation()
            if synchronous {
                var wroteOK = false
                ioQueue.sync {
                    do {
                        try rawData.write(to: url, options: .atomic)
                        wroteOK = true
                    } catch {
                        log.error("Failed to flush page drawing: \(error.localizedDescription, privacy: .public)")
                        DiagnosticsService.log(.error, level: .error, source: "DraftStore", "刷新保存分页笔迹失败: \(error.localizedDescription)")
                    }
                }
                if wroteOK && pageDrawingSaveGenerations[key] == generation {
                    pendingPageDrawingsToFlush.removeValue(forKey: key)
                }
            } else {
                // Keep pending entry in memory until async write completes so intermediate loads never read stale disk data
                ioQueue.async { [weak self] in
                    do {
                        try rawData.write(to: url, options: .atomic)
                        Task { @MainActor [weak self] in
                            guard let self, self.pageDrawingSaveGenerations[key] == generation else { return }
                            self.pendingPageDrawingsToFlush.removeValue(forKey: key)
                        }
                    } catch {
                        log.error("Failed to flush page drawing: \(error.localizedDescription, privacy: .public)")
                        DiagnosticsService.log(.error, level: .error, source: "DraftStore", "刷新保存分页笔迹失败: \(error.localizedDescription)")
                    }
                }
            }
        }
    }

    /// Records the user's latest viewport center & zoom scale into decoupled lightweight viewports.json
    /// (ZERO `@Published drafts` mutations, ZERO full-app SwiftUI re-renders, ZERO metadata.json rewrites!).
    func saveViewportState(for draftId: UUID, center: CGPoint, zoomScale: CGFloat, immediate: Bool = false) {
        guard center.x.isFinite, center.y.isFinite, zoomScale.isFinite, zoomScale >= 0.04 else { return }
        pendingViewports[draftId] = (center: center, zoom: zoomScale)
        viewportSaveWorkItems[draftId]?.cancel()

        if immediate {
            commitPendingViewport(for: draftId, persistImmediately: true)
            return
        }

        let work = DispatchWorkItem { [weak self] in
            self?.commitPendingViewport(for: draftId, persistImmediately: true)
        }
        viewportSaveWorkItems[draftId] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
    }

    func shiftPersistedViewport(for draftId: UUID, dx: Double, dy: Double) {
        guard dx != 0 || dy != 0 else { return }
        if var pending = pendingViewports[draftId] {
            pending.center.x += CGFloat(dx)
            pending.center.y += CGFloat(dy)
            pendingViewports[draftId] = pending
        }
        if var rec = persistedViewports[draftId] {
            rec.centerX += dx
            rec.centerY += dy
            persistedViewports[draftId] = rec
            persistViewportsFile(async: true)
        }
    }

    func latestViewportState(for draftId: UUID) -> (centerX: Double, centerY: Double, zoomScale: Double)? {
        if let pending = pendingViewports[draftId] {
            return (Double(pending.center.x), Double(pending.center.y), Double(pending.zoom))
        }
        if let saved = persistedViewports[draftId],
           saved.centerX.isFinite, saved.centerY.isFinite, saved.zoomScale.isFinite, saved.zoomScale >= 0.04 {
            return (saved.centerX, saved.centerY, saved.zoomScale)
        }
        if let d = draft(for: draftId),
           let cx = d.lastViewportCenterX,
           let cy = d.lastViewportCenterY,
           let zs = d.lastZoomScale,
           cx.isFinite, cy.isFinite, zs.isFinite, zs >= 0.04 {
            return (cx, cy, zs)
        }
        return nil
    }

    private func commitPendingViewport(for draftId: UUID, persistImmediately: Bool) {
        viewportSaveWorkItems.removeValue(forKey: draftId)
        guard let pending = pendingViewports.removeValue(forKey: draftId) else { return }
        let newX = Double(pending.center.x)
        let newY = Double(pending.center.y)
        let newZ = Double(pending.zoom)
        let prev = persistedViewports[draftId]
        let changed =
            prev == nil ||
            abs((prev?.centerX ?? -1) - newX) > 0.5 ||
            abs((prev?.centerY ?? -1) - newY) > 0.5 ||
            abs((prev?.zoomScale ?? -1) - newZ) > 0.005
        guard changed else { return }
        persistedViewports[draftId] = SavedViewportRecord(centerX: newX, centerY: newY, zoomScale: newZ)
        hasPendingViewportFileWrite = true
        if persistImmediately {
            scheduleViewportsFileWrite()
        }
    }

    private func loadPersistedViewports() {
        guard fm.fileExists(atPath: viewportsURL.path),
              let data = try? Data(contentsOf: viewportsURL),
              let raw = try? decoder.decode([String: SavedViewportRecord].self, from: data) else {
            return
        }
        var loaded: [UUID: SavedViewportRecord] = [:]
        for (k, v) in raw {
            if let uuid = UUID(uuidString: k),
               v.centerX.isFinite, v.centerY.isFinite, v.zoomScale.isFinite, v.zoomScale >= 0.04 {
                loaded[uuid] = v
            }
        }
        persistedViewports = loaded
    }

    private func scheduleViewportsFileWrite() {
        viewportsSaveWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.persistViewportsFile(async: true)
        }
        viewportsSaveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func persistViewportsFile(async: Bool) {
        viewportsSaveWorkItem?.cancel()
        viewportsSaveWorkItem = nil
        hasPendingViewportFileWrite = false
        let activeIds = Set(drafts.map(\.id))
        var dict: [String: SavedViewportRecord] = [:]
        dict.reserveCapacity(persistedViewports.count)
        for (id, rec) in persistedViewports where activeIds.contains(id) {
            dict[id.uuidString] = rec
        }
        let snapshot = dict
        let url = viewportsURL
        let task: @Sendable () -> Void = {
            let enc = JSONEncoder()
            guard let data = try? enc.encode(snapshot) else { return }
            try? data.write(to: url, options: .atomic)
        }
        if async {
            ioQueue.async(execute: task)
        } else {
            ioQueue.sync(execute: task)
        }
    }

    /// Immediately flushes all debounced drawing/metadata/thumbnail/viewport writes (called on draft exit & app background).
    /// Pass `skipThumbnails: true` on app backgrounding to avoid blocking the main thread / triggering watchdog termination (`0x8badf00d`).
    func flushPendingSaves(
        for specificDraftId: UUID? = nil,
        latestDrawing: PKDrawing? = nil,
        isDrawingDirty: Bool = true,
        synchronous: Bool = false,
        skipThumbnails: Bool = false,
        completion: (() -> Void)? = nil
    ) {
        if let id = specificDraftId {
            commitPendingViewport(for: id, persistImmediately: false)
        } else {
            for id in Array(pendingViewports.keys) {
                commitPendingViewport(for: id, persistImmediately: false)
            }
        }

        if let id = specificDraftId, let drawing = latestDrawing,
           isDrawingDirty || pendingDrawingsToFlush[id] != nil {
            pendingDrawingsToFlush[id] = drawing
            drawingMutationCounters[id] = (drawingMutationCounters[id] ?? 0) &+ 1
            if let idx = drafts.firstIndex(where: { $0.id == id }) {
                drafts[idx].updatedAt = Date()
                hasPendingMetadataWrite = true
            }
        }

        for (id, item) in drawingSaveWorkItems {
            if specificDraftId == nil || specificDraftId == id {
                item.cancel()
            }
        }
        for (id, item) in thumbnailWorkItems {
            if specificDraftId == nil || specificDraftId == id {
                item.cancel()
            }
        }

        let targetIds = specificDraftId.map { [$0] } ?? Array(pendingDrawingsToFlush.keys)
        let log = logger
        for id in targetIds {
            if let drawing = pendingDrawingsToFlush[id] {
                let generation = (drawingSaveGenerations[id] ?? 0) &+ 1
                drawingSaveGenerations[id] = generation
                let url = drawingURL(for: id)
                let rawData = drawing.dataRepresentation()
                if synchronous {
                    let wroteOK: Bool = ioQueue.sync {
                        do {
                            try rawData.write(to: url, options: .atomic)
                            return true
                        } catch {
                            log.error("Failed to flush drawing: \(error.localizedDescription, privacy: .public)")
                            DiagnosticsService.log(.error, level: .error, source: "DraftStore", "刷新保存笔迹失败: \(error.localizedDescription)")
                            return false
                        }
                    }
                    if wroteOK && drawingSaveGenerations[id] == generation {
                        pendingDrawingsToFlush.removeValue(forKey: id)
                    }
                } else {
                    ioQueue.async { [weak self] in
                        do {
                            try rawData.write(to: url, options: .atomic)
                            Task { @MainActor [weak self] in
                                guard let self, self.drawingSaveGenerations[id] == generation else { return }
                                self.pendingDrawingsToFlush.removeValue(forKey: id)
                            }
                        } catch {
                            log.error("Failed to flush drawing: \(error.localizedDescription, privacy: .public)")
                            DiagnosticsService.log(.error, level: .error, source: "DraftStore", "刷新保存笔迹失败: \(error.localizedDescription)")
                        }
                    }
                }
                if !skipThumbnails, let current = draft(for: id) {
                    regenerateThumbnail(for: current, drawing: drawing)
                }
            }
            drawingSaveWorkItems.removeValue(forKey: id)
            thumbnailWorkItems.removeValue(forKey: id)
        }

        let flushedPagedDraftIds = Set(
            pendingPageDrawingsToFlush.keys
                .filter { specificDraftId == nil || $0.draftId == specificDraftId }
                .map(\.draftId)
        )
        flushPageDrawingSaves(for: specificDraftId, synchronous: synchronous)
        if !skipThumbnails {
            for pagedId in flushedPagedDraftIds {
                if let current = draft(for: pagedId), current.kind == .pagedPDF, let firstPage = current.pages.first {
                    let firstDrawing = loadPageDrawing(draftId: pagedId, pageId: firstPage.id)
                    regenerateThumbnail(for: current, drawing: firstDrawing)
                }
            }
        }

        if hasPendingViewportFileWrite || viewportsSaveWorkItem != nil {
            persistViewportsFile(async: !synchronous)
        }

        if hasPendingSettingsWrite || settingsSaveWorkItem != nil {
            settingsSaveWorkItem?.cancel()
            settingsSaveWorkItem = nil
            writeSettingsNow(async: !synchronous)
        }

        if hasPendingMetadataWrite || metadataSaveWorkItem != nil {
            metadataSaveWorkItem?.cancel()
            metadataSaveWorkItem = nil
            hasPendingMetadataWrite = false
            writeMetadataNow(async: !synchronous)
        } else if synchronous {
            // Drain any previously queued async metadata writes on ioQueue before returning
            ioQueue.sync {}
        }

        if let completion {
            if synchronous {
                completion()
            } else {
                ioQueue.async {
                    DispatchQueue.main.async {
                        completion()
                    }
                }
            }
        }
    }

    // MARK: - Cached Thumbnails (0.001ms RAM Lookups for 120Hz Home Gallery Scrolling!)

    private func decodedImageByteCost(_ image: UIImage) -> Int {
        if let cgImage = image.cgImage {
            return max(1, cgImage.bytesPerRow * cgImage.height)
        }
        let w = max(1, image.size.width * image.scale)
        let h = max(1, image.size.height * image.scale)
        return max(1, Int(w * h * 4))
    }

    private func thumbnailSignature(for draft: Draft, drawing: PKDrawing) -> String {
        let db = drawing.bounds
        let boundsSig: String
        if !db.isNull && !db.isEmpty && db.width.isFinite && db.height.isFinite {
            boundsSig = "\(Int(db.origin.x.rounded()))_\(Int(db.origin.y.rounded()))_\(Int(db.width.rounded()))_\(Int(db.height.rounded()))"
        } else {
            boundsSig = "empty"
        }
        let imgSig = "\(draft.imageItems.count)_\(draft.imageItems.first?.fileName ?? "")_\(draft.imageItems.last?.fileName ?? "")"
        let textSig = "\(draft.textItems.count)_\(draft.textItems.first?.text.prefix(40) ?? "")_\(draft.textItems.last?.text.count ?? 0)"
        let objSig = "\(draft.shapeItems.count)_\(draft.tableItems.count)_\(draft.formulaItems.count)_\(draft.mindMaps.count)_\(draft.tapeItems.count)_\(draft.stickerItems.count)_\(draft.fileCardItems.count)_\(draft.webCardItems.count)"
        let docSig = draft.kind == .document ? "\(draft.displayTitle)|\(draft.documentMarkdown.count)|\(draft.documentMarkdown.prefix(48))" : ""
        let pdfSig = draft.pdfFileName ?? ""
        return "\(draft.kind.rawValue)|\(draft.canvasTheme.rawValue)|\(draft.paperStyle.rawValue)|\(Int(draft.canvasWidth.rounded()))x\(Int(draft.canvasHeight.rounded()))|\(drawing.strokes.count)|\(boundsSig)|\(imgSig)|\(textSig)|\(objSig)|\(docSig)|\(pdfSig)"
    }

    func cachedThumbnailImage(for draftId: UUID, maxPixelSize: CGFloat = 540) -> UIImage? {
        let bucket = max(120, min(540, Int((maxPixelSize / 120.0).rounded(.up) * 120)))
        if let exact = thumbnailCache.object(forKey: "\(draftId.uuidString)#\(bucket)" as NSString) {
            return exact
        }
        return thumbnailCache.object(forKey: draftId.uuidString as NSString)
    }

    /// Loads & ImageIO-downsamples a thumbnail off the main thread with cancellation checks so 120Hz Home Gallery scrolling never stalls or wastes RAM.
    func loadThumbnailImageAsync(for draftId: UUID, maxPixelSize: CGFloat = 540) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        let bucket = max(120, min(540, Int((maxPixelSize / 120.0).rounded(.up) * 120)))
        let bucketKey = "\(draftId.uuidString)#\(bucket)" as NSString
        if let cached = thumbnailCache.object(forKey: bucketKey) {
            return cached
        }
        if bucket >= 540, let full = thumbnailCache.object(forKey: draftId.uuidString as NSString) {
            return full
        }
        let url = thumbnailURL(for: draftId)
        let decoded: UIImage? = await Task.detached(priority: .utility) {
            guard !Task.isCancelled else { return nil }
            return autoreleasepool {
                let srcOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
                if let src = CGImageSourceCreateWithURL(url as CFURL, srcOpts as CFDictionary) {
                    let thumbOpts: [CFString: Any] = [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceShouldCacheImmediately: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: bucket
                    ]
                    if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary) {
                        return UIImage(cgImage: cg)
                    }
                }
                guard !Task.isCancelled, let data = try? Data(contentsOf: url), let img = UIImage(data: data) else { return nil }
                return img.preparingForDisplay() ?? img
            }
        }.value
        guard !Task.isCancelled else { return nil }
        if let decoded {
            thumbnailCache.setObject(decoded, forKey: bucketKey, cost: decodedImageByteCost(decoded))
            if bucket >= 540 {
                thumbnailCache.setObject(decoded, forKey: draftId.uuidString as NSString, cost: decodedImageByteCost(decoded))
            }
        }
        return decoded
    }

    func thumbnailImage(for draftId: UUID) -> UIImage? {
        let key = draftId.uuidString as NSString
        if let cached = thumbnailCache.object(forKey: key) {
            return cached
        }
        let url = thumbnailURL(for: draftId)
        guard let data = try? Data(contentsOf: url), let img = UIImage(data: data) else { return nil }
        thumbnailCache.setObject(img, forKey: key, cost: decodedImageByteCost(img))
        return img
    }

    func regenerateThumbnail(for draft: Draft, drawing: PKDrawing, force: Bool = false) {
        let sig = thumbnailSignature(for: draft, drawing: drawing)
        let key = draft.id.uuidString as NSString
        let url = thumbnailURL(for: draft.id)
        if !force,
           lastThumbnailSignatures[draft.id] == sig,
           (thumbnailCache.object(forKey: key) != nil || fm.fileExists(atPath: url.path)) {
            return
        }

        let startTime = CFAbsoluteTimeGetCurrent()
        let size = CGSize(width: 540, height: 540)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)

        let img = renderer.image { ctx in
            let rect = CGRect(origin: .zero, size: size)
            draft.canvasTheme.uiColor.setFill()
            ctx.fill(rect)

            if draft.kind == .pagedPDF, let pdfName = draft.pdfFileName,
               let doc = loadPDFDocument(named: pdfName),
               let firstPDFIdx = draft.pages.first?.pdfPageIndex ?? (doc.pageCount > 0 ? 0 : nil),
               let firstPage = doc.page(at: firstPDFIdx) {
                let thumb = firstPage.thumbnail(of: size, for: .cropBox)
                thumb.draw(in: rect)
                if !drawing.strokes.isEmpty {
                    let editorSize = PDFDocumentService.editorCanvasSize(for: firstPage)
                    let editorRect = CGRect(origin: .zero, size: editorSize)
                    let safeScale = max(0.05, min(1.0, 540.0 / max(editorRect.width, editorRect.height, 1.0)))
                    var inkImage: UIImage?
                    UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                        inkImage = drawing.image(from: editorRect, scale: safeScale)
                    }
                    inkImage?.draw(in: rect)
                }
                return
            }

            if draft.kind == .document {
                let titlePara = NSMutableParagraphStyle()
                titlePara.lineBreakMode = .byTruncatingTail
                let titleAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 31, weight: .bold),
                    .foregroundColor: draft.canvasTheme.isDark ? UIColor.white : UIColor(white: 0.12, alpha: 1.0),
                    .paragraphStyle: titlePara
                ]
                let bodyPara = NSMutableParagraphStyle()
                bodyPara.lineSpacing = 6
                bodyPara.lineBreakMode = .byTruncatingTail
                let bodyAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 21.5, weight: .regular),
                    .foregroundColor: draft.canvasTheme.isDark ? UIColor(white: 0.78, alpha: 1.0) : UIColor(white: 0.30, alpha: 1.0),
                    .paragraphStyle: bodyPara
                ]
                let drawOptions: NSStringDrawingOptions = [.usesLineFragmentOrigin, .truncatesLastVisibleLine]
                // Reserve top-right clearance for the card's "文档" badge
                (draft.displayTitle as NSString).draw(
                    with: CGRect(x: 36, y: 39, width: 366, height: 45),
                    options: drawOptions,
                    attributes: titleAttrs,
                    context: nil
                )
                let dividerColor = draft.canvasTheme.isDark
                    ? UIColor.white.withAlphaComponent(0.14)
                    : UIColor.black.withAlphaComponent(0.08)
                dividerColor.setFill()
                ctx.fill(CGRect(x: 36, y: 96, width: 468, height: 1.5))

                let cleanBody = draft.documentMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
                (cleanBody as NSString).draw(
                    with: CGRect(x: 36, y: 114, width: 468, height: 366),
                    options: drawOptions,
                    attributes: bodyAttrs,
                    context: nil
                )
                return
            }

            // Infinite / Vertical / Blank Paged drawing preview
            let db = drawing.bounds
            let sourceRect: CGRect
            if !db.isNull && !db.isEmpty && db.width.isFinite && db.height.isFinite && db.width > 10 && db.height > 10 {
                let inset = db.insetBy(dx: -80, dy: -80)
                let side = max(inset.width, inset.height, 600)
                sourceRect = CGRect(x: inset.midX - side / 2, y: inset.midY - side / 2, width: side, height: side)
            } else {
                let cx = max(0, draft.canvasWidth * 0.5 - 500)
                let cy = max(0, draft.canvasHeight * 0.5 - 500)
                sourceRect = CGRect(x: cx, y: cy, width: 1000, height: 1000)
            }

            if !drawing.strokes.isEmpty,
               sourceRect.width.isFinite, sourceRect.height.isFinite,
               sourceRect.width > 0, sourceRect.height > 0 {
                let safeScale = max(0.02, min(1.0, 540.0 / max(sourceRect.width, sourceRect.height, 1.0)))
                let style: UIUserInterfaceStyle = draft.canvasTheme.isDark ? .dark : .light
                var strokeImage: UIImage?
                UITraitCollection(userInterfaceStyle: style).performAsCurrent {
                    strokeImage = drawing.image(from: sourceRect, scale: safeScale)
                }
                strokeImage?.draw(in: rect)
            }

            if drawing.strokes.isEmpty, let firstImg = draft.imageItems.first, let uiImg = loadMediaImage(named: firstImg.fileName) {
                uiImg.draw(in: rect.insetBy(dx: 42, dy: 42))
            } else if drawing.strokes.isEmpty, let firstText = draft.textItems.first {
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 30, weight: .medium),
                    .foregroundColor: draft.canvasTheme.isDark ? UIColor.white.withAlphaComponent(0.85) : UIColor.darkGray
                ]
                firstText.text.draw(in: rect.insetBy(dx: 36, dy: 42), withAttributes: attrs)
            }
        }

        lastThumbnailSignatures[draft.id] = sig
        thumbnailCache.setObject(img, forKey: key, cost: decodedImageByteCost(img))
        // Evict smaller downsampled thumbnail buckets for this draft so updated content is never stale
        for b in stride(from: 120, through: 540, by: 120) {
            thumbnailCache.removeObject(forKey: "\(draft.id.uuidString)#\(b)" as NSString)
        }
        thumbnailVersion[draft.id, default: 0] += 1
        // Encode PNG off the main thread on ioQueue so canvas exit/autosave never stalls UI
        ioQueue.async {
            autoreleasepool {
                if let png = img.pngData() {
                    try? png.write(to: url, options: .atomic)
                }
            }
        }

        let elapsedMs = Int(((CFAbsoluteTimeGetCurrent() - startTime) * 1000.0).rounded())
        DiagnosticsService.log(
            .perf,
            level: elapsedMs > 100 ? .warn : .debug,
            source: "Thumbnail",
            "缩略图生成「\(draft.displayTitle)」(\(drawing.strokes.count) 笔) 耗时 \(elapsedMs)ms"
        )
    }

    // MARK: - Media, PDF & Audio Files

    func saveMediaImage(_ image: UIImage, compressed: Bool = true) -> String? {
        let name = "\(UUID().uuidString).jpg"
        let url = mediaDir.appendingPathComponent(name)
        let quality: CGFloat = compressed ? 0.78 : 0.96
        guard let data = image.jpegData(compressionQuality: quality) else { return nil }
        do {
            try data.write(to: url, options: .atomic)
            // Cache only if reasonably sized so huge multi-megapixel imports never bloat mediaImageCache
            let maxSide = max(image.size.width * image.scale, image.size.height * image.scale)
            if maxSide <= 1800 {
                mediaImageCache.setObject(image, forKey: "\(name)#1600" as NSString, cost: decodedImageByteCost(image))
            }
            return name
        } catch {
            return nil
        }
    }

    /// Background JPEG compression & atomic disk write so picking photos, pasting images, or rasterizing lasso NEVER blocks the main thread.
    func saveMediaImageAsync(_ image: UIImage, compressed: Bool = true) async -> String? {
        let name = "\(UUID().uuidString).jpg"
        let url = mediaDir.appendingPathComponent(name)
        let quality: CGFloat = compressed ? 0.78 : 0.96
        let ok: Bool = await Task.detached(priority: .userInitiated) {
            autoreleasepool {
                guard let data = image.jpegData(compressionQuality: quality) else { return false }
                do {
                    try data.write(to: url, options: .atomic)
                    return true
                } catch {
                    return false
                }
            }
        }.value
        guard ok else { return nil }
        let maxSide = max(image.size.width * image.scale, image.size.height * image.scale)
        if maxSide <= 1800 {
            mediaImageCache.setObject(image, forKey: "\(name)#1600" as NSString, cost: decodedImageByteCost(image))
        }
        return name
    }

    /// Background image decode + JPEG persistence directly from raw Data (PhotosPicker / clipboard) with zero main-thread decoding.
    func saveMediaImageDataAsync(_ rawData: Data, compressed: Bool = true) async -> (fileName: String, pixelSize: CGSize)? {
        let name = "\(UUID().uuidString).jpg"
        let url = mediaDir.appendingPathComponent(name)
        let quality: CGFloat = compressed ? 0.78 : 0.96
        return await Task.detached(priority: .userInitiated) {
            autoreleasepool {
                guard let img = UIImage(data: rawData),
                      let jpeg = img.jpegData(compressionQuality: quality) else { return nil }
                do {
                    try jpeg.write(to: url, options: .atomic)
                    return (name, img.size)
                } catch {
                    return nil
                }
            }
        }.value
    }

    static func mediaDimensionBucket(for maxPixelDimension: CGFloat) -> Int {
        max(400, min(2800, Int((maxPixelDimension / 400.0).rounded(.up) * 400)))
    }

    func cachedMediaImage(named fileName: String, maxPixelDimension: CGFloat = 1600) -> UIImage? {
        let bucket = Self.mediaDimensionBucket(for: maxPixelDimension)
        if let exact = mediaImageCache.object(forKey: "\(fileName)#\(bucket)" as NSString) {
            return exact
        }
        // Check adjacent/higher resolution buckets so reopening canvas never flashes blank placeholders
        for candidate in [bucket, 1600, 1200, 2000, 2400, 800, 2800] where candidate != bucket {
            if let hit = mediaImageCache.object(forKey: "\(fileName)#\(candidate)" as NSString) {
                return hit
            }
        }
        return mediaImageCache.object(forKey: fileName as NSString)
    }

    /// Background ImageIO-downsampled image loader for canvas image cards (zero main-thread disk I/O or OOM thrash).
    func loadMediaImageDownsampledAsync(named fileName: String, maxPixelDimension: CGFloat = 1800) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        let bucket = Self.mediaDimensionBucket(for: maxPixelDimension)
        let cacheKey = "\(fileName)#\(bucket)" as NSString
        if let cached = mediaImageCache.object(forKey: cacheKey) {
            return cached
        }
        if let fullCached = mediaImageCache.object(forKey: fileName as NSString) {
            return fullCached
        }
        let url = mediaDir.appendingPathComponent(fileName)
        let decoded: UIImage? = await Task.detached(priority: .userInitiated) {
            guard !Task.isCancelled else { return nil }
            return autoreleasepool {
                let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
                if let src = CGImageSourceCreateWithURL(url as CFURL, sourceOpts as CFDictionary) {
                    let thumbOpts: [CFString: Any] = [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceShouldCacheImmediately: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: bucket
                    ]
                    if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary) {
                        return UIImage(cgImage: cg)
                    }
                }
                guard !Task.isCancelled, let data = try? Data(contentsOf: url), let img = UIImage(data: data) else { return nil }
                return img.preparingForDisplay() ?? img
            }
        }.value
        guard !Task.isCancelled else { return nil }
        if let decoded {
            mediaImageCache.setObject(decoded, forKey: cacheKey, cost: decodedImageByteCost(decoded))
        }
        return decoded
    }

    func loadMediaImage(named fileName: String) -> UIImage? {
        let key = fileName as NSString
        if let cached = mediaImageCache.object(forKey: key) {
            return cached
        }
        let url = mediaDir.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url), let image = UIImage(data: data) else { return nil }
        mediaImageCache.setObject(image, forKey: key, cost: decodedImageByteCost(image))
        return image
    }

    func mediaURL(named fileName: String) -> URL {
        mediaDir.appendingPathComponent(fileName)
    }

    func pdfURL(named fileName: String) -> URL {
        pdfsDir.appendingPathComponent(fileName)
    }

    func loadPDFDocument(named fileName: String) -> PDFDocument? {
        PDFDocument(url: pdfURL(named: fileName))
    }

    func audioURL(named fileName: String) -> URL {
        audioDir.appendingPathComponent(fileName)
    }

    func newAudioRecordingURL() -> (fileName: String, url: URL) {
        let name = "rec-\(UUID().uuidString).m4a"
        return (name, audioDir.appendingPathComponent(name))
    }

    func deleteAudioFile(named fileName: String) {
        guard !fileName.isEmpty else { return }
        let stillReferenced = drafts.contains { d in
            d.recordings.contains { $0.fileName == fileName }
        }
        guard !stillReferenced else { return }
        let url = audioURL(named: fileName)
        ioQueue.async {
            try? FileManager.default.removeItem(at: url)
        }
    }

    func fileURL(named fileName: String) -> URL {
        filesDir.appendingPathComponent(fileName)
    }

    /// Checks Documents/Inbox (where iPadOS & third-party apps like WeChat/WPS drop shared files) and stages them.
    func consumeDocumentsInboxIfNeeded() {
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        let inbox = docs.appendingPathComponent("Inbox", isDirectory: true)
        guard let files = try? fm.contentsOfDirectory(
            at: inbox,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        ), !files.isEmpty else { return }

        let now = Date()
        recentlyStagedInboxPaths = recentlyStagedInboxPaths.filter { now.timeIntervalSince($0.value) < 6.0 }

        let sorted = files.sorted {
            let d1 = (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            let d2 = (try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            return d1 < d2
        }
        for file in sorted {
            if recentlyStagedInboxPaths[file.path] != nil { continue }
            recentlyStagedInboxPaths[file.path] = now
            stageIncomingSharedFileAsync(file, quarantineInboxOnFailure: true)
        }
    }

    nonisolated private static func streamCopyFile(from src: URL, to dst: URL) -> Bool {
        guard let input = InputStream(url: src), let output = OutputStream(url: dst, append: false) else {
            return false
        }
        input.open()
        output.open()
        defer {
            input.close()
            output.close()
        }
        let bufSize = 128 * 1024
        var buffer = [UInt8](repeating: 0, count: bufSize)
        while input.hasBytesAvailable {
            let readCount = input.read(&buffer, maxLength: bufSize)
            if readCount < 0 { return false }
            if readCount == 0 { break }
            var written = 0
            while written < readCount {
                let w = buffer.withUnsafeBytes { raw -> Int in
                    guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return -1 }
                    return output.write(base.advanced(by: written), maxLength: readCount - written)
                }
                if w <= 0 { return false }
                written += w
            }
        }
        return true
    }

    nonisolated private static func coordinateAndStageToDest(source url: URL, dest: URL) -> Result<Void, Error> {
        let localFM = FileManager.default
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        var stagedSuccess = false
        var lastError: Error? = nil
        var coordError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordError) { coordinatedURL in
            do {
                if localFM.fileExists(atPath: dest.path) {
                    try localFM.removeItem(at: dest)
                }
                do {
                    try localFM.copyItem(at: coordinatedURL, to: dest)
                    stagedSuccess = true
                } catch {
                    if streamCopyFile(from: coordinatedURL, to: dest) {
                        stagedSuccess = true
                    } else {
                        lastError = error
                    }
                }
            } catch {
                lastError = error
            }
        }
        if !stagedSuccess {
            if streamCopyFile(from: url, to: dest) {
                stagedSuccess = true
            } else if lastError == nil {
                lastError = coordError
            }
        }
        if stagedSuccess {
            // Touch modification date so clearCache() orphan GC never mistakes a freshly staged old file as >5m stale
            try? localFM.setAttributes([.modificationDate: Date()], ofItemAtPath: dest.path)
            return .success(())
        }
        let err = lastError ?? NSError(domain: "InkNote", code: 257, userInfo: [NSLocalizedDescriptionKey: "权限不足或文件尚未从云端下载"])
        return .failure(err)
    }

    /// Pure sandbox staging helper (copies any picked/shared URL into `filesDir` without touching `pendingIncomingFile` UI queue).
    @discardableResult
    func stageFileToSandbox(_ url: URL) -> IncomingSharedFile? {
        guard url.isFileURL else { return nil }
        let ext = url.pathExtension.lowercased()
        let displayName = url.deletingPathExtension().lastPathComponent
        let safeExt = ext.isEmpty ? "dat" : ext
        let storedName = "\(UUID().uuidString).\(safeExt)"
        let dest = fileURL(named: storedName)
        activeStagingFileNames.insert(storedName)
        defer { activeStagingFileNames.remove(storedName) }

        switch Self.coordinateAndStageToDest(source: url, dest: dest) {
        case .success:
            if url.path.contains("/Documents/Inbox/") {
                recentlyStagedInboxPaths[url.path] = Date()
                try? fm.removeItem(at: url)
            }
            return IncomingSharedFile(
                stagedURL: dest,
                fileName: storedName,
                displayName: displayName.isEmpty ? "导入文件" : displayName,
                fileExtension: safeExt
            )
        case .failure(let err):
            let msg = err.localizedDescription
            logger.error("Failed to stage file: \(msg, privacy: .public)")
            incomingErrorMessage = "读取文件失败：\(msg)"
            return nil
        }
    }

    /// Off-main non-blocking file staging for `onOpenURL`, Split-View Drag & Drop, and large iCloud documents (128KB streaming copy, zero UI freeze!).
    func stageFileToSandboxAsync(_ url: URL) async -> IncomingSharedFile? {
        guard url.isFileURL else { return nil }
        let ext = url.pathExtension.lowercased()
        let displayName = url.deletingPathExtension().lastPathComponent
        let safeExt = ext.isEmpty ? "dat" : ext
        let storedName = "\(UUID().uuidString).\(safeExt)"
        let dest = fileURL(named: storedName)
        activeStagingFileNames.insert(storedName)
        defer { activeStagingFileNames.remove(storedName) }

        let outcome = await Task.detached(priority: .userInitiated) {
            Self.coordinateAndStageToDest(source: url, dest: dest)
        }.value

        switch outcome {
        case .success:
            if url.path.contains("/Documents/Inbox/") {
                recentlyStagedInboxPaths[url.path] = Date()
                try? fm.removeItem(at: url)
            }
            return IncomingSharedFile(
                stagedURL: dest,
                fileName: storedName,
                displayName: displayName.isEmpty ? "导入文件" : displayName,
                fileExtension: safeExt
            )
        case .failure(let err):
            let msg = err.localizedDescription
            logger.error("Failed to stage file async: \(msg, privacy: .public)")
            incomingErrorMessage = "读取文件失败：\(msg)"
            return nil
        }
    }

    func stageIncomingSharedFileAsync(_ url: URL, quarantineInboxOnFailure: Bool = false) {
        let baseDirCopy = baseDir
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let incoming = await self.stageFileToSandboxAsync(url) {
                if self.pendingIncomingFile == nil {
                    self.pendingIncomingFile = incoming
                } else {
                    self.incomingFileQueue.append(incoming)
                }
            } else if quarantineInboxOnFailure && url.path.contains("/Documents/Inbox/") {
                let quarantineDir = baseDirCopy.appendingPathComponent("InboxFailed", isDirectory: true)
                try? FileManager.default.createDirectory(at: quarantineDir, withIntermediateDirectories: true)
                let dest = quarantineDir.appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
                try? FileManager.default.moveItem(at: url, to: dest)
            }
        }
    }

    /// Stages an incoming file received via iPadOS Share / "Open In InkNote" into our local sandbox and enqueues the share UI prompt.
    @discardableResult
    func stageIncomingSharedFile(_ url: URL) -> IncomingSharedFile? {
        if url.path.contains("/Documents/Inbox/") {
            let now = Date()
            if let ts = recentlyStagedInboxPaths[url.path], now.timeIntervalSince(ts) < 6.0 {
                return nil
            }
        }
        guard let incoming = stageFileToSandbox(url) else { return nil }
        if pendingIncomingFile == nil {
            pendingIncomingFile = incoming
        } else {
            incomingFileQueue.append(incoming)
        }
        return incoming
    }

    /// Dismisses the current incoming shared file, optionally deleting its staged sandbox copy if unused,
    /// and promotes the next queued shared file if any.
    func dismissPendingIncomingFile(deleteStagedFile: Bool = true) {
        if let current = pendingIncomingFile, deleteStagedFile {
            cleanupFileCardIfUnreferenced(current.fileName)
        }
        if !incomingFileQueue.isEmpty {
            pendingIncomingFile = incomingFileQueue.removeFirst()
        } else {
            pendingIncomingFile = nil
        }
    }

    /// Decodes a plain text or markdown file with UTF-16 BOM -> UTF-8 -> GB18030 -> system fallback
    /// so even-length GBK files are NEVER misread as UTF-16 mojibake.
    private static func decodeTextFile(at url: URL) -> String? {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
        // 1. Only decode UTF-16 first when an explicit UTF-16 BOM is present
        if data.count >= 2 {
            let b0 = data[data.startIndex]
            let b1 = data[data.index(after: data.startIndex)]
            if (b0 == 0xFE && b1 == 0xFF) || (b0 == 0xFF && b1 == 0xFE) {
                if let utf16 = String(data: data, encoding: .utf16) {
                    return utf16
                }
            }
        }
        // 2. Standard UTF-8
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        // 3. GB18030 / GBK (common in Chinese Windows/WPS documents)
        let gbkEncoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        if let gbk = String(data: data, encoding: gbkEncoding) {
            return gbk
        }
        // 4. System encoding detector fallback
        var converted: NSString?
        let rawEncoding = NSString.stringEncoding(for: data, encodingOptions: nil, convertedString: &converted, usedLossyConversion: nil)
        if rawEncoding != 0, let result = converted as String? {
            return result
        }
        return nil
    }

    /// Non-recursive helper that inserts a file as an interactive document card on the target canvas.
    private func appendInteractiveFileCard(
        _ file: IncomingSharedFile,
        draftId: UUID,
        originX: Double,
        originY: Double
    ) -> String {
        guard var latest = draft(for: draftId), !latest.isTrashed else { return "未找到目标画布" }
        let cardW = min(640.0, max(420.0, latest.canvasWidth * 0.52))
        let cardH = cardW * 1.28
        latest.fileCardItems.append(
            CanvasFileCardItem(
                fileName: file.fileName,
                displayName: file.displayName,
                fileExtension: file.fileExtension,
                x: max(40, originX - cardW / 2),
                y: max(40, originY - cardH / 2),
                width: cardW,
                height: cardH
            )
        )
        updateDraft(latest)
        regenerateThumbnail(for: latest, drawing: loadDrawing(for: latest.id))
        return "已将「\(file.displayName).\(file.fileExtension)」以文档卡片形式贴到画布"
    }

    /// Pastes a PDF, Word (.docx/.doc), Office doc, image, or text file directly onto the target canvas as annotatable pages/items.
    func pasteFileOntoCanvas(
        _ file: IncomingSharedFile,
        draftId: UUID,
        at center: CGPoint? = nil,
        asInteractiveCard: Bool = false,
        layoutDirection: ScanLayoutDirection? = nil
    ) async -> String {
        guard let initialDraft = draft(for: draftId), !initialDraft.isTrashed else { return "未找到目标画布" }
        let originX = Double(center?.x ?? CGFloat(initialDraft.canvasWidth / 2))
        let originY = Double(center?.y ?? CGFloat(initialDraft.canvasHeight / 2))
        let resolvedDirection = layoutDirection ?? settings.scanLayoutDirection

        if asInteractiveCard {
            return appendInteractiveFileCard(file, draftId: draftId, originX: originX, originY: originY)
        }

        if file.isImage {
            if let data = try? Data(contentsOf: file.stagedURL),
               let img = UIImage(data: data),
               let savedName = saveMediaImage(img, compressed: initialDraft.kind == .infinite ? settings.compressImagesInfinite : settings.compressImagesNotes) {
                guard var latest = draft(for: draftId), !latest.isTrashed else {
                    cleanupMediaFileIfUnreferenced(savedName)
                    return "目标画布已关闭或删除"
                }
                let aspect = max(0.3, min(3.0, img.size.height / max(1, img.size.width)))
                let w = min(520.0, latest.canvasWidth * 0.6)
                let h = w * aspect
                latest.imageItems.append(
                    CanvasImageItem(fileName: savedName, x: max(40, originX - w / 2), y: max(40, originY - h / 2), width: w, height: h)
                )
                updateDraft(latest)
                regenerateThumbnail(for: latest, drawing: loadDrawing(for: latest.id))
                cleanupFileCardIfUnreferenced(file.fileName)
                return "已将图片「\(file.displayName)」贴到当前画布"
            }
            return "无法解析该图片文件"
        }

        if file.isPlainTextOrMarkdown {
            if let text = Self.decodeTextFile(at: file.stagedURL) {
                guard var latest = draft(for: draftId), !latest.isTrashed else { return "未找到目标画布" }
                let chunkLimit = 3600
                let capped = String(text.prefix(chunkLimit * 6))
                var chunks: [String] = []
                var start = capped.startIndex
                while start < capped.endIndex {
                    let end = capped.index(start, offsetBy: chunkLimit, limitedBy: capped.endIndex) ?? capped.endIndex
                    chunks.append(String(capped[start..<end]))
                    start = end
                }
                if chunks.isEmpty { chunks = [""] }
                var yCursor = max(40, originY - 140)
                for (idx, chunk) in chunks.enumerated() {
                    latest.textItems.append(
                        CanvasTextItem(
                            text: chunk,
                            x: max(40, originX - 250),
                            y: yCursor,
                            width: 500,
                            fontSize: 17,
                            colorHex: latest.canvasTheme.defaultTextColorHex,
                            isSticky: true,
                            stickyColorHex: "#FFFFFF",
                            cardTitle: chunks.count > 1 ? "\(file.displayName) (\(idx + 1)/\(chunks.count))" : nil
                        )
                    )
                    yCursor += 560
                }
                if yCursor + 220 > latest.canvasHeight && !latest.sizePreset.isFixedPaper {
                    latest.canvasHeight = min(32_000, yCursor + 360)
                }
                updateDraft(latest)
                regenerateThumbnail(for: latest, drawing: loadDrawing(for: latest.id))
                cleanupFileCardIfUnreferenced(file.fileName)
                return "已将文本「\(file.displayName)」贴到当前画布"
            }
            return "无法识别该文本文件的编码格式"
        }

        if file.isPDF {
            let stagedURL = file.stagedURL
            let targetMediaDir = mediaDir
            let batch = await Task.detached(priority: .userInitiated) {
                DocumentCanvasImportService.renderAndSavePDFBatch(
                    url: stagedURL,
                    into: targetMediaDir,
                    maxPages: 40,
                    targetWidth: 1400,
                    jpegQuality: 0.90
                )
            }.value
            if !batch.pages.isEmpty {
                guard let current = draft(for: draftId), !current.isTrashed else {
                    for page in batch.pages { cleanupMediaFileIfUnreferenced(page.fileName) }
                    return "目标画布已删除，已取消导入"
                }
                var result: (count: Int, upgradedToInfinite: Bool) = (0, false)
                mutateDraft(id: draftId) { latest in
                    result = appendSavedPageFiles(
                        batch.pages,
                        to: &latest,
                        around: CGPoint(x: originX, y: originY),
                        layoutDirection: resolvedDirection
                    )
                    if !batch.extractedText.isEmpty {
                        let existing = latest.recognizedText.trimmingCharacters(in: .whitespacesAndNewlines)
                        latest.recognizedText = existing.isEmpty ? batch.extractedText : "\(existing)\n\n\(batch.extractedText)"
                    }
                }
                if let refreshed = draft(for: draftId) {
                    regenerateThumbnail(for: refreshed, drawing: loadDrawing(for: refreshed.id))
                }
                cleanupFileCardIfUnreferenced(file.fileName)
                let dirLabel = resolvedDirection == .horizontal ? "横向" : "竖向"
                let upgradeNote = result.upgradedToInfinite ? "（已自动升级为无限画布）" : ""
                let truncNote = batch.totalPageCount > result.count ? "（原共 \(batch.totalPageCount) 页，已导入前 \(result.count) 页）" : ""
                return "已将 PDF「\(file.displayName)」共 \(result.count) 页以\(dirLabel)排布贴到当前画布\(upgradeNote)\(truncNote)，可直接用笔批注"
            }
        }

        if file.isOfficeOrRichDoc {
            let batch = await DocumentCanvasImportService.renderAndSaveOfficeBatch(
                url: file.stagedURL,
                into: mediaDir,
                maxPages: 32,
                jpegQuality: 0.90
            )
            if !batch.pages.isEmpty {
                guard let current = draft(for: draftId), !current.isTrashed else {
                    for page in batch.pages { cleanupMediaFileIfUnreferenced(page.fileName) }
                    return "目标画布已删除，已取消导入"
                }
                var result: (count: Int, upgradedToInfinite: Bool) = (0, false)
                mutateDraft(id: draftId) { latest in
                    result = appendSavedPageFiles(
                        batch.pages,
                        to: &latest,
                        around: CGPoint(x: originX, y: originY),
                        layoutDirection: resolvedDirection
                    )
                    if !batch.extractedText.isEmpty {
                        let existing = latest.recognizedText.trimmingCharacters(in: .whitespacesAndNewlines)
                        latest.recognizedText = existing.isEmpty ? batch.extractedText : "\(existing)\n\n\(batch.extractedText)"
                    }
                }
                if let refreshed = draft(for: draftId) {
                    regenerateThumbnail(for: refreshed, drawing: loadDrawing(for: refreshed.id))
                }
                cleanupFileCardIfUnreferenced(file.fileName)
                let dirLabel = resolvedDirection == .horizontal ? "横向" : "竖向"
                let upgradeNote = result.upgradedToInfinite ? "（已自动升级为无限画布）" : ""
                let truncNote = batch.totalPageCount > result.count ? "（原共 \(batch.totalPageCount) 页，已导入前 \(result.count) 页）" : ""
                return "已将文档「\(file.displayName).\(file.fileExtension)」解析为 \(result.count) 页（\(dirLabel)排布\(upgradeNote)）\(truncNote)贴到画布，可直接批注与 AI 提问"
            } else {
                // Non-recursive fallback: embed interactive QuickLook-capable document card
                return appendInteractiveFileCard(file, draftId: draftId, originX: originX, originY: originY)
            }
        }

        // Generic non-recursive fallback: interactive document card
        return appendInteractiveFileCard(file, draftId: draftId, originX: originX, originY: originY)
    }

    @discardableResult
    private func appendRenderedPages(
        _ images: [UIImage],
        to draft: inout Draft,
        around center: CGPoint,
        layoutDirection: ScanLayoutDirection? = nil
    ) -> (count: Int, upgradedToInfinite: Bool) {
        var savedPages: [SavedCanvasPageFile] = []
        savedPages.reserveCapacity(images.count)
        for img in images {
            autoreleasepool {
                guard let saved = saveMediaImage(img, compressed: false) else { return }
                let aspect = max(0.25, min(3.2, Double(img.size.height / max(1, img.size.width))))
                savedPages.append(SavedCanvasPageFile(fileName: saved, aspectRatio: aspect))
            }
        }
        return appendSavedPageFiles(savedPages, to: &draft, around: center, layoutDirection: layoutDirection)
    }

    @discardableResult
    private func appendSavedPageFiles(
        _ savedPages: [SavedCanvasPageFile],
        to draft: inout Draft,
        around center: CGPoint,
        layoutDirection: ScanLayoutDirection? = nil
    ) -> (count: Int, upgradedToInfinite: Bool) {
        let direction = layoutDirection ?? settings.scanLayoutDirection
        let isHorizontal = (direction == .horizontal)
        let isVerticalCanvas = (draft.sizePreset == .verticalInfinite || draft.kind == .vertical)
        let pageW: Double
        if draft.sizePreset.isFixedPaper {
            pageW = min(560.0, draft.canvasWidth * 0.72)
        } else if isVerticalCanvas && !isHorizontal {
            // Keep vertical multi-page imports centered cleanly inside fixed vertical paper width
            pageW = min(760.0, max(440.0, draft.canvasWidth - 120.0))
        } else {
            pageW = 520.0
        }

        let gap: Double = 28.0
        var cursorX: Double
        if isVerticalCanvas && !isHorizontal {
            cursorX = max(40.0, (draft.canvasWidth - pageW) * 0.5)
        } else {
            cursorX = max(40.0, Double(center.x) - pageW / 2)
        }
        var cursorY = max(40.0, Double(center.y) - 240.0)
        var maxRightX = cursorX
        var maxBottomY = cursorY
        var added = 0

        for page in savedPages {
            let aspect = max(0.25, min(3.2, page.aspectRatio))
            let pageH = pageW * aspect
            draft.imageItems.append(
                CanvasImageItem(fileName: page.fileName, x: cursorX, y: cursorY, width: pageW, height: pageH)
            )
            maxRightX = max(maxRightX, cursorX + pageW)
            maxBottomY = max(maxBottomY, cursorY + pageH)
            if isHorizontal {
                cursorX += pageW + gap
            } else {
                cursorY += pageH + gap
            }
            added += 1
        }

        // Safely expand canvas dimensions when imported pages extend beyond current bounds so pages are NEVER clipped.
        // If horizontal multi-page layout is chosen on a Vertical Infinite Canvas, upgrade to `.infinite` so fixed-width centering isn't distorted.
        let maxDimension: Double = 32_000
        var upgradedToInfinite = false
        if !draft.sizePreset.isFixedPaper {
            if isVerticalCanvas && isHorizontal && (added > 1 || maxRightX + 120 > draft.canvasWidth) {
                draft.sizePreset = .infinite
                draft.kind = .infinite
                upgradedToInfinite = true
                draft.canvasWidth = min(maxDimension, max(draft.canvasWidth, max(2400.0, maxRightX + 360.0)))
                draft.canvasHeight = min(maxDimension, max(draft.canvasHeight, maxBottomY + 420.0))
            } else if isVerticalCanvas && !isHorizontal {
                // Only grow downward for vertical infinite canvas
                if maxBottomY + 180 > draft.canvasHeight {
                    draft.canvasHeight = min(maxDimension, maxBottomY + 420.0)
                }
            } else {
                if maxRightX + 180 > draft.canvasWidth {
                    draft.canvasWidth = min(maxDimension, maxRightX + 360.0)
                }
                if maxBottomY + 180 > draft.canvasHeight {
                    draft.canvasHeight = min(maxDimension, maxBottomY + 420.0)
                }
            }
        }

        return (added, upgradedToInfinite)
    }

    // MARK: - Cache Management

    nonisolated private static func computeDirectoryBytes(in dirs: [URL]) -> Int64 {
        let localFM = FileManager.default
        var totalBytes: Int64 = 0
        for dir in dirs {
            if let enumerator = localFM.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey]) {
                for case let fileURL as URL in enumerator {
                    if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                        totalBytes += Int64(size)
                    }
                }
            }
        }
        return totalBytes
    }

    func cacheSizeDescriptionAsync() async -> String {
        let dirs = [thumbnailsDir, fm.temporaryDirectory]
        let bytes: Int64 = await Task.detached(priority: .utility) {
            Self.computeDirectoryBytes(in: dirs)
        }.value
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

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

    func purgeMemoryCaches(reason: String) {
        let beforeMB = DiagnosticsService.currentMemoryFootprintMB()
        mediaImageCache.removeAllObjects()
        thumbnailCache.removeAllObjects()
        let afterMB = DiagnosticsService.currentMemoryFootprintMB()
        DiagnosticsService.shared.refreshLiveTelemetry(writeSessionSnapshot: false)
        DiagnosticsService.log(.perf, level: .info, source: "DraftStore", "释放图像内存缓存（\(reason)）| 内存 \(beforeMB)MB → \(afterMB)MB")
    }

    func clearCache(onDiskCleared: (() -> Void)? = nil) {
        purgeMemoryCaches(reason: "清理临时缓存")
        lastThumbnailSignatures.removeAll()
        let thumbDir = thumbnailsDir
        let exportTmpDir = fm.temporaryDirectory.appendingPathComponent("InkNoteExports", isDirectory: true)
        let pickedTmpDir = fm.temporaryDirectory.appendingPathComponent("InkNotePicked", isDirectory: true)

        // Snapshot referenced asset sets for safe background orphan GC (including open workspace Undo/Redo & active staging!)
        let workspaceProtected = activeWorkspaceReferencedFilesProvider?() ?? []
        let referencedMedia = Set(drafts.flatMap { $0.imageItems.map(\.fileName) })
            .union(workspaceProtected)
        let referencedFiles = Set(drafts.flatMap { $0.fileCardItems.map(\.fileName) })
            .union(pendingIncomingFile.map { [$0.fileName] } ?? [])
            .union(incomingFileQueue.map(\.fileName))
            .union(activeStagingFileNames)
            .union(workspaceProtected)
        let referencedAudio = Set(drafts.flatMap { $0.recordings.map(\.fileName) })
        let referencedPdfs = Set(drafts.compactMap(\.pdfFileName))
        var referencedDrawings = Set(drafts.map { "\($0.id.uuidString).pkdrawing" })
        for d in drafts {
            for p in d.pages {
                referencedDrawings.insert("\(d.id.uuidString)-\(p.id.uuidString).pkdrawing")
            }
        }
        let mDir = mediaDir
        let fDir = filesDir
        let aDir = audioDir
        let pDir = pdfsDir
        let dDir = drawingsDir
        let bDir = baseDir
        let activeIds = drafts.filter { !$0.isTrashed }.map(\.id)

        ioQueue.async {
            let localFM = FileManager.default
            for dir in [thumbDir, exportTmpDir, pickedTmpDir] {
                if let items = try? localFM.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                    for item in items {
                        try? localFM.removeItem(at: item)
                    }
                }
            }
            // Garbage-collect unreferenced orphan files older than 5 minutes
            let cutoff = Date().addingTimeInterval(-300)
            let gcPairs: [(URL, Set<String>)] = [
                (mDir, referencedMedia),
                (fDir, referencedFiles),
                (aDir, referencedAudio),
                (pDir, referencedPdfs),
                (dDir, referencedDrawings)
            ]
            for (dir, keepSet) in gcPairs {
                if let items = try? localFM.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) {
                    for item in items where !keepSet.contains(item.lastPathComponent) {
                        let mdate = (try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                        if mdate < cutoff {
                            try? localFM.removeItem(at: item)
                        }
                    }
                }
            }
            // Cap .corrupted backups to latest 3
            if let rootItems = try? localFM.contentsOfDirectory(at: bDir, includingPropertiesForKeys: [.contentModificationDateKey]) {
                let corrupted = rootItems.filter { $0.lastPathComponent.contains(".corrupted-") }.sorted {
                    let d1 = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    let d2 = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    return d1 > d2
                }
                for old in corrupted.dropFirst(3) {
                    try? localFM.removeItem(at: old)
                }
            }
            if let onDiskCleared {
                DispatchQueue.main.async { onDiskCleared() }
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                var rebuilt = 0
                for draftId in activeIds {
                    guard let latest = self.draft(for: draftId), !latest.isTrashed else { continue }
                    let drawing: PKDrawing
                    if latest.kind == .pagedPDF, let firstPage = latest.pages.first {
                        drawing = self.loadPageDrawing(draftId: latest.id, pageId: firstPage.id)
                    } else if latest.kind == .document {
                        drawing = PKDrawing()
                    } else {
                        drawing = self.loadDrawing(for: latest.id)
                    }
                    self.regenerateThumbnail(for: latest, drawing: drawing, force: true)
                    rebuilt += 1
                    await Task.yield()
                }
                DiagnosticsService.log(.feature, level: .info, source: "DraftStore", "已清理磁盘缓存与孤儿文件，并异步重建 \(rebuilt) 份缩略图")
            }
        }
    }

    // MARK: - Backup & Multi-Format Import (PDF / Markdown / Image / JSON)

    func exportBackupJSON() throws -> URL {
        flushPendingSaves(synchronous: true)
        var drawingMap: [String: String] = [:]
        var pageDrawingMap: [String: String] = [:]
        for draft in drafts {
            let url = drawingURL(for: draft.id)
            if let data = try? Data(contentsOf: url), !data.isEmpty {
                drawingMap[draft.id.uuidString] = data.base64EncodedString()
            }
            for page in draft.pages {
                let pURL = pageDrawingURL(draftId: draft.id, pageId: page.id)
                if let pData = try? Data(contentsOf: pURL), !pData.isEmpty {
                    pageDrawingMap["\(draft.id.uuidString)-\(page.id.uuidString)"] = pData.base64EncodedString()
                }
            }
        }
        let payload = BackupPayload(folders: folders, drafts: drafts, drawings: drawingMap, pageDrawings: pageDrawingMap)
        let data = try prettyEncoder.encode(payload)
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd-HHmmss"
        let exportDir = fm.temporaryDirectory.appendingPathComponent("InkNoteExports", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: exportDir, withIntermediateDirectories: true)
        let url = exportDir.appendingPathComponent("InkNote-Backup-\(df.string(from: Date())).json")
        try data.write(to: url, options: .atomic)
        return url
    }

    /// Async unified importer (used by Home Gallery "导入") that natively renders PDF & Word (.docx/.doc/.rtf) / Office docs with explicit layout direction!
    func importFileAsync(
        from url: URL,
        layoutDirection: ScanLayoutDirection? = nil,
        importPDFAsCanvas: Bool = false
    ) async throws -> (message: String, createdDraftId: UUID?) {
        let ext = url.pathExtension.lowercased()
        let isOffice = ["docx", "doc", "rtf", "rtfd", "pptx", "ppt", "xlsx", "xls", "pages", "html", "htm", "wps", "et", "dps"].contains(ext)
        if isOffice || (ext == "pdf" && importPDFAsCanvas) {
            guard let staged = await stageFileToSandboxAsync(url) else {
                throw NSError(domain: "InkNote", code: 4, userInfo: [NSLocalizedDescriptionKey: incomingErrorMessage ?? "无法读取所选文档"])
            }
            let newDraft = createDraft(kind: .infinite, title: staged.displayName)
            let msg = await pasteFileOntoCanvas(
                staged,
                draftId: newDraft.id,
                at: CGPoint(x: newDraft.canvasWidth * 0.5, y: newDraft.canvasHeight * 0.5),
                asInteractiveCard: false,
                layoutDirection: layoutDirection
            )
            return (msg, newDraft.id)
        }
        return try importFile(from: url)
    }

    func importFile(from url: URL) throws -> (message: String, createdDraftId: UUID?) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        let ext = url.pathExtension.lowercased()
        let baseName = url.deletingPathExtension().lastPathComponent

        // Materialize coordinated copy if needed so iCloud / WPS files never fail with Error 257
        let fileManager = self.fm
        var readableURL = url
        let tempCopy = fileManager.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).\(ext.isEmpty ? "dat" : ext)")
        var coordErr: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordErr) { coordinated in
            if (try? fileManager.copyItem(at: coordinated, to: tempCopy)) != nil {
                readableURL = tempCopy
            } else if let data = try? Data(contentsOf: coordinated), (try? data.write(to: tempCopy, options: .atomic)) != nil {
                readableURL = tempCopy
            }
        }
        defer {
            if readableURL == tempCopy {
                try? fm.removeItem(at: tempCopy)
            }
        }

        if ext == "pdf" {
            let savedName = "\(UUID().uuidString).pdf"
            let dest = pdfURL(named: savedName)
            try fm.copyItem(at: readableURL, to: dest)

            guard let doc = PDFDocument(url: dest), doc.pageCount > 0 else {
                try? fm.removeItem(at: dest)
                throw NSError(domain: "InkNote", code: 3, userInfo: [NSLocalizedDescriptionKey: "无法打开该 PDF 文件"])
            }

            var pages: [DraftPage] = []
            var extractedText: [String] = []
            for i in 0..<doc.pageCount {
                pages.append(DraftPage(pdfPageIndex: i, paperStyle: .blank))
                if let pageText = doc.page(at: i)?.string, !pageText.isEmpty {
                    extractedText.append(pageText)
                }
            }

            var draft = Draft(
                folderId: selectedFolderId,
                kind: .pagedPDF,
                title: baseName,
                canvasTheme: .pureWhite,
                paperStyle: .blank,
                pdfFileName: savedName,
                pages: pages,
                recognizedText: "",
                pdfExtractedText: extractedText.joined(separator: "\n")
            )
            draft.updatedAt = Date()
            drafts.insert(draft, at: 0)
            persistMetadata()
            regenerateThumbnail(for: draft, drawing: PKDrawing())
            return ("已导入 PDF「\(baseName)」（共 \(doc.pageCount) 页）", draft.id)

        } else if ext == "json" {
            let data = try Data(contentsOf: readableURL)
            let payload = try decoder.decode(BackupPayload.self, from: data)
            var existingFolderIds = Set(folders.map(\.id))
            for folder in payload.folders where !existingFolderIds.contains(folder.id) {
                folders.append(folder)
                existingFolderIds.insert(folder.id)
            }
            var count = 0
            for incoming in payload.drafts {
                var shouldRestoreDrawing = false
                if let idx = drafts.firstIndex(where: { $0.id == incoming.id }) {
                    if incoming.updatedAt > drafts[idx].updatedAt {
                        drafts[idx] = incoming
                        count += 1
                        shouldRestoreDrawing = true
                    }
                } else {
                    drafts.append(incoming)
                    count += 1
                    shouldRestoreDrawing = true
                }
                if shouldRestoreDrawing {
                    drawingSaveWorkItems.removeValue(forKey: incoming.id)?.cancel()
                    pendingDrawingsToFlush.removeValue(forKey: incoming.id)
                    if let b64 = payload.drawings[incoming.id.uuidString],
                       let raw = Data(base64Encoded: b64) {
                        let targetURL = drawingURL(for: incoming.id)
                        ioQueue.sync {
                            try? raw.write(to: targetURL, options: .atomic)
                        }
                    }
                    for page in incoming.pages {
                        let pKey = "\(incoming.id.uuidString)-\(page.id.uuidString)"
                        let cacheKey = PageDrawingKey(draftId: incoming.id, pageId: page.id)
                        pageDrawingSaveWorkItems.removeValue(forKey: cacheKey)?.cancel()
                        pendingPageDrawingsToFlush.removeValue(forKey: cacheKey)
                        if let pb64 = payload.pageDrawings[pKey],
                           let pRaw = Data(base64Encoded: pb64) {
                            let targetPageURL = pageDrawingURL(draftId: incoming.id, pageId: page.id)
                            ioQueue.sync {
                                try? pRaw.write(to: targetPageURL, options: .atomic)
                            }
                        }
                    }
                    let previewDrawing = (incoming.kind == .pagedPDF && !incoming.pages.isEmpty)
                        ? loadPageDrawing(draftId: incoming.id, pageId: incoming.pages[0].id)
                        : loadDrawing(for: incoming.id)
                    regenerateThumbnail(for: incoming, drawing: previewDrawing, force: true)
                }
            }
            persistMetadata()
            return ("已恢复 \(count) 篇草稿", nil)

        } else if ext == "md" || ext == "markdown" || ext == "txt" {
            guard let content = Self.decodeTextFile(at: readableURL) else {
                throw NSError(domain: "InkNote", code: 5, userInfo: [NSLocalizedDescriptionKey: "无法识别该文本文件编码"])
            }
            var draft = createDraft(kind: .document, title: baseName)
            draft.documentMarkdown = content
            updateDraft(draft)
            regenerateThumbnail(for: draft, drawing: PKDrawing())
            return ("已将「\(baseName)」导入为文本文稿", draft.id)

        } else if ["png", "jpg", "jpeg", "heic", "webp", "gif", "bmp", "tiff"].contains(ext) {
            let data = try Data(contentsOf: readableURL)
            guard let img = UIImage(data: data), let fileName = saveMediaImage(img) else {
                throw NSError(domain: "InkNote", code: 2, userInfo: [NSLocalizedDescriptionKey: "无法读取图片文件"])
            }
            var draft = createDraft(kind: .infinite, title: baseName)
            let aspect = max(0.3, min(3.0, img.size.height / max(1, img.size.width)))
            let w = 520.0
            let h = w * aspect
            draft.imageItems.append(
                CanvasImageItem(
                    fileName: fileName,
                    x: draft.canvasWidth * 0.5 - w * 0.5,
                    y: draft.canvasHeight * 0.5 - h * 0.5,
                    width: w,
                    height: h
                )
            )
            updateDraft(draft)
            regenerateThumbnail(for: draft, drawing: PKDrawing())
            return ("已将图片导入为新草稿「\(baseName)」", draft.id)

        } else if ["docx", "doc", "rtf", "rtfd", "pptx", "ppt", "xlsx", "xls", "pages", "html", "htm", "wps", "et", "dps"].contains(ext) {
            let storedName = "\(UUID().uuidString).\(ext)"
            let dest = fileURL(named: storedName)
            try fm.copyItem(at: readableURL, to: dest)
            var draft = createDraft(kind: .infinite, title: baseName)
            let cardW = 640.0
            let cardH = 840.0
            draft.fileCardItems.append(
                CanvasFileCardItem(
                    fileName: storedName,
                    displayName: baseName,
                    fileExtension: ext,
                    x: draft.canvasWidth * 0.5 - cardW * 0.5,
                    y: draft.canvasHeight * 0.5 - cardH * 0.5,
                    width: cardW,
                    height: cardH
                )
            )
            updateDraft(draft)
            regenerateThumbnail(for: draft, drawing: PKDrawing())
            return ("已将文档「\(baseName).\(ext)」导入为新画布", draft.id)

        } else {
            throw NSError(domain: "InkNote", code: 1, userInfo: [NSLocalizedDescriptionKey: "支持导入 PDF、Word/Office、JSON 备份、Markdown/文本或图片文件"])
        }
    }

    // MARK: - Private

    private func ensureDirectories() {
        for dir in [baseDir, drawingsDir, thumbnailsDir, mediaDir, pdfsDir, audioDir, filesDir] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    private func drawingURL(for id: UUID) -> URL {
        drawingsDir.appendingPathComponent("\(id.uuidString).pkdrawing")
    }

    private func pageDrawingURL(draftId: UUID, pageId: UUID) -> URL {
        drawingsDir.appendingPathComponent("\(draftId.uuidString)-\(pageId.uuidString).pkdrawing")
    }

    private func thumbnailURL(for id: UUID) -> URL {
        thumbnailsDir.appendingPathComponent("\(id.uuidString).png")
    }

    private func loadSettings() {
        var loaded = AppSettings()
        if let data = try? Data(contentsOf: settingsURL) {
            if let decoded = try? decoder.decode(AppSettings.self, from: data) {
                loaded = decoded
            } else {
                DiagnosticsService.log(.error, level: .warn, source: "DraftStore", "settings.json 解码失败，已保留备份并使用默认设置")
                let corruptURL = baseDir.appendingPathComponent("settings.corrupted-\(Int(Date().timeIntervalSince1970)).json")
                try? fm.copyItem(at: settingsURL, to: corruptURL)
            }
        }
        // Migrate legacy plaintext API Key into Keychain and scrub it from settings.json ONLY after Keychain confirms success
        let legacyKey = loaded.aiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !legacyKey.isEmpty {
            let saveRes = KeychainHelper.saveString(legacyKey, account: Self.apiKeyKeychainAccount)
            loaded.aiAPIKey = legacyKey
            self.settings = loaded
            if case .success = saveRes {
                keychainLoadFailed = false
                lastSavedKeychainAPIKey = legacyKey
                saveSettings(immediate: true)
            } else {
                keychainLoadFailed = true
            }
        } else {
            switch KeychainHelper.loadStringResult(account: Self.apiKeyKeychainAccount) {
            case .success(let secureKey):
                keychainLoadFailed = false
                if let secureKey {
                    loaded.aiAPIKey = secureKey
                    lastSavedKeychainAPIKey = secureKey
                } else {
                    lastSavedKeychainAPIKey = ""
                }
            case .failure:
                keychainLoadFailed = true
            }
            self.settings = loaded
        }
    }

    private func loadAll() {
        guard fm.fileExists(atPath: metadataURL.path) else {
            // Check rolling backup if primary metadata is missing
            if fm.fileExists(atPath: metadataBackupURL.path),
               let bakData = try? Data(contentsOf: metadataBackupURL),
               let bakSnapshot = try? decoder.decode(StoreSnapshot.self, from: bakData) {
                self.folders = bakSnapshot.folders
                self.drafts = bakSnapshot.drafts
                DiagnosticsService.log(.error, level: .warn, source: "DraftStore", "主 metadata.json 缺失，已从滚动备份恢复 \(bakSnapshot.drafts.count) 篇草稿")
            }
            return
        }

        do {
            let data = try Data(contentsOf: metadataURL)
            let snapshot = try decoder.decode(StoreSnapshot.self, from: data)
            self.folders = snapshot.folders
            self.drafts = snapshot.drafts
            if snapshot.droppedDraftCount > 0 {
                let ts = Int(Date().timeIntervalSince1970)
                let corruptURL = baseDir.appendingPathComponent("metadata.corrupted-\(ts).json")
                try? fm.copyItem(at: metadataURL, to: corruptURL)
                DiagnosticsService.log(.error, level: .warn, source: "DraftStore", "有 \(snapshot.droppedDraftCount) 篇草稿索引异常被跳过，原索引已备份至 \(corruptURL.lastPathComponent)")
                self.incomingErrorMessage = "有 \(snapshot.droppedDraftCount) 篇笔记索引异常，已备份原索引文件以防丢失"
            }
        } catch {
            // NEVER silently wipe user data with welcome drafts! Preserve corrupted file and try backup.
            metadataLoadFailed = true
            let ts = Int(Date().timeIntervalSince1970)
            let corruptURL = baseDir.appendingPathComponent("metadata.corrupted-\(ts).json")
            try? fm.copyItem(at: metadataURL, to: corruptURL)
            logger.error("metadata.json decode failed: \(error.localizedDescription, privacy: .public)")
            DiagnosticsService.log(.error, level: .fault, source: "DraftStore", "metadata.json 解码失败，已备份至 \(corruptURL.lastPathComponent): \(error.localizedDescription)")

            if let bakData = try? Data(contentsOf: metadataBackupURL),
               let bakSnapshot = try? decoder.decode(StoreSnapshot.self, from: bakData) {
                self.folders = bakSnapshot.folders
                self.drafts = bakSnapshot.drafts
                self.metadataLoadFailed = false // Successfully recovered from rolling backup; safe to persist again
                self.incomingErrorMessage = "检测到上次数据索引异常，已自动从备份恢复 \(bakSnapshot.drafts.count) 篇笔记"
            } else {
                self.incomingErrorMessage = "读取笔记索引异常，已保留原数据备份 \(corruptURL.lastPathComponent) 防止覆盖"
            }
        }
    }

    private func persistMetadata() {
        guard !metadataLoadFailed else { return }
        hasPendingMetadataWrite = true
        metadataSaveWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.writeMetadataNow(async: true)
        }
        metadataSaveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func writeMetadataNow(async: Bool) {
        guard !metadataLoadFailed else {
            hasPendingMetadataWrite = false
            DiagnosticsService.log(.error, level: .warn, source: "DraftStore", "metadataLoadFailed 写锁激活中，已阻止覆写 metadata.json 保护原数据")
            return
        }
        hasPendingMetadataWrite = false
        let snapshot = StoreSnapshot(folders: folders, drafts: drafts)
        let url = metadataURL
        let backupURL = metadataBackupURL
        let log = logger
        let task: @Sendable () -> Void = {
            do {
                let enc = JSONEncoder()
                enc.dateEncodingStrategy = .iso8601
                let data = try enc.encode(snapshot)
                let localFM = FileManager.default
                if localFM.fileExists(atPath: url.path) {
                    let tempBak = backupURL.appendingPathExtension("tmp")
                    try? localFM.removeItem(at: tempBak)
                    if (try? localFM.copyItem(at: url, to: tempBak)) != nil {
                        _ = try? localFM.replaceItemAt(backupURL, withItemAt: tempBak)
                    }
                }
                try data.write(to: url, options: .atomic)
            } catch {
                log.error("Failed to persist metadata: \(error.localizedDescription, privacy: .public)")
                DiagnosticsService.log(.error, level: .error, source: "DraftStore", "保存 metadata.json 失败: \(error.localizedDescription)")
            }
        }
        if async {
            ioQueue.async(execute: task)
        } else {
            ioQueue.sync(execute: task)
        }
    }

    private func seedWelcomeDrafts() {
        let study = Folder(name: "学习草稿", icon: "book")
        let idea = Folder(name: "灵感导图", icon: "brain.head.profile")
        folders = [study, idea]

        var welcome = Draft(
            folderId: study.id,
            kind: .infinite,
            title: "欢迎使用 InkNote",
            isFavorite: true,
            canvasTheme: .eyeCareGreen,
            paperStyle: .blank,
            textItems: [
                CanvasTextItem(
                    text: "InkNote 全功能手写笔记工作台：\n• 四大文稿：无限画布、竖直画布、分页 PDF 批注、文本文稿\n• 复习神器：彩色遮挡胶带（轻点揭示答案）、大头针定位、AI 闪卡\n• 效率套件：激光笔、公式与对比表格、课堂录音回放、计算器 & 网页豆包",
                    x: 1120,
                    y: 1120,
                    width: 500,
                    fontSize: 19,
                    colorHex: "#1C1C1E",
                    isSticky: true,
                    stickyColorHex: "#FFFFFF"
                )
            ],
            tapeItems: [
                CanvasTapeItem(x: 1120, y: 1330, width: 260, height: 46, colorHex: "#FFCC00", label: "轻点胶带揭示复习要点")
            ],
            mindMaps: [
                MindMapCanvasItem.defaultMap(at: 1120, y: 1410)
            ]
        )
        welcome.updatedAt = Date()

        let docSample = Draft(
            folderId: idea.id,
            kind: .document,
            title: "文本文稿示例（Markdown）",
            isFavorite: false,
            canvasTheme: .pureWhite,
            paperStyle: .blank,
            documentMarkdown: """
            # 学习与项目总结

            使用 **文本文稿** 模式整理长篇笔记、读书笔记与会议纪要。

            ## 核心特性
            - 自动提取标题大纲，点击即可定位
            - 支持一键插入标题、待办清单、引用、代码块与表格
            - 实时统计字数与预计阅读时间
            - 支持查找替换与高清 PDF / Markdown 导出

            ## 待办事项
            - [x] 安装 InkNote 到 iPad
            - [ ] 导入一份 PDF 讲义体验分页批注
            - [ ] 在 AI 设置中填入自己的 API Key 体验 Learn 闪卡
            """
        )

        drafts = [welcome, docSample]
        persistMetadata()
        for d in drafts {
            regenerateThumbnail(for: d, drawing: PKDrawing())
        }
    }
}
