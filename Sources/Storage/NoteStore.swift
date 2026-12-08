import Foundation
import PencilKit
import SwiftUI

@MainActor
final class NoteStore: ObservableObject {
    @Published var folders: [Folder] = []
    @Published var notes: [Note] = []
    @Published var selectedSidebarItem: SidebarItem? = .allNotes
    @Published var selectedNoteId: UUID?
    @Published var searchText: String = ""

    private let fileManager = FileManager.default
    private let baseDirectory: URL
    private let drawingsDirectory: URL
    private let metadataURL: URL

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
        let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!
        self.baseDirectory = docs.appendingPathComponent("InkNoteData", isDirectory: true)
        self.drawingsDirectory = baseDirectory.appendingPathComponent("drawings", isDirectory: true)
        self.metadataURL = baseDirectory.appendingPathComponent("metadata.json")

        ensureDirectories()
        loadAll()

        if notes.isEmpty && folders.isEmpty {
            seedWelcomeData()
        }

        if selectedNoteId == nil {
            selectedNoteId = filteredNotes.first?.id
        }
    }

    // MARK: - Computed Queries

    var filteredNotes: [Note] {
        var list = notes

        switch selectedSidebarItem ?? .allNotes {
        case .allNotes:
            break
        case .pinned:
            list = list.filter { $0.isPinned }
        case .folder(let folderId):
            list = list.filter { $0.folderId == folderId }
        }

        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            list = list.filter { note in
                note.title.localizedCaseInsensitiveContains(query) ||
                note.bodyText.localizedCaseInsensitiveContains(query)
            }
        }

        return list.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned {
                return lhs.isPinned && !rhs.isPinned
            }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    var currentFolderTitle: String {
        switch selectedSidebarItem ?? .allNotes {
        case .allNotes:
            return "全部笔记"
        case .pinned:
            return "已置顶"
        case .folder(let id):
            return folders.first(where: { $0.id == id })?.name ?? "笔记本"
        }
    }

    func note(for id: UUID?) -> Note? {
        guard let id else { return nil }
        return notes.first(where: { $0.id == id })
    }

    func noteCount(in folderId: UUID) -> Int {
        notes.filter { $0.folderId == folderId }.count
    }

    var pinnedCount: Int {
        notes.filter { $0.isPinned }.count
    }

    // MARK: - Folder CRUD

    @discardableResult
    func createFolder(name: String, icon: String = "folder") -> Folder {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let folder = Folder(name: clean.isEmpty ? "新建笔记本" : clean, icon: icon)
        folders.append(folder)
        persistMetadata()
        return folder
    }

    func deleteFolder(_ folder: Folder) {
        folders.removeAll { $0.id == folder.id }
        for idx in notes.indices where notes[idx].folderId == folder.id {
            notes[idx].folderId = nil
        }
        if selectedSidebarItem == .folder(folder.id) {
            selectedSidebarItem = .allNotes
        }
        persistMetadata()
    }

    // MARK: - Note CRUD

    @discardableResult
    func createNote(paperStyle: PaperStyle = .lined) -> Note {
        var targetFolderId: UUID? = nil
        if case .folder(let id) = selectedSidebarItem {
            targetFolderId = id
        }
        let note = Note(
            folderId: targetFolderId,
            title: "",
            bodyText: "",
            paperStyle: paperStyle,
            isPinned: selectedSidebarItem == .pinned
        )
        notes.insert(note, at: 0)
        selectedNoteId = note.id
        persistMetadata()
        return note
    }

    func updateNote(_ updated: Note) {
        guard let idx = notes.firstIndex(where: { $0.id == updated.id }) else { return }
        var copy = updated
        copy.updatedAt = Date()
        notes[idx] = copy
        persistMetadata()
    }

    func togglePin(noteId: UUID) {
        guard let idx = notes.firstIndex(where: { $0.id == noteId }) else { return }
        notes[idx].isPinned.toggle()
        notes[idx].updatedAt = Date()
        persistMetadata()
    }

    func moveNote(noteId: UUID, toFolder folderId: UUID?) {
        guard let idx = notes.firstIndex(where: { $0.id == noteId }) else { return }
        notes[idx].folderId = folderId
        notes[idx].updatedAt = Date()
        persistMetadata()
    }

    func deleteNote(noteId: UUID) {
        notes.removeAll { $0.id == noteId }
        let drawingURL = drawingFileURL(for: noteId)
        try? fileManager.removeItem(at: drawingURL)
        if selectedNoteId == noteId {
            selectedNoteId = filteredNotes.first?.id
        }
        persistMetadata()
    }

    // MARK: - PencilKit Drawing Persistence

    func loadDrawing(for noteId: UUID) -> PKDrawing {
        let url = drawingFileURL(for: noteId)
        guard let data = try? Data(contentsOf: url),
              let drawing = try? PKDrawing(data: data) else {
            return PKDrawing()
        }
        return drawing
    }

    func saveDrawing(_ drawing: PKDrawing, for noteId: UUID) {
        let url = drawingFileURL(for: noteId)
        let data = drawing.dataRepresentation()
        do {
            try data.write(to: url, options: .atomic)
            if let idx = notes.firstIndex(where: { $0.id == noteId }) {
                notes[idx].updatedAt = Date()
                persistMetadata()
            }
        } catch {
            print("[NoteStore] Failed to save drawing: \(error)")
        }
    }

    // MARK: - Full JSON Backup & Restore

    func exportBackupJSON() throws -> URL {
        var drawingMap: [String: String] = [:]
        for note in notes {
            let url = drawingFileURL(for: note.id)
            if let data = try? Data(contentsOf: url), !data.isEmpty {
                drawingMap[note.id.uuidString] = data.base64EncodedString()
            }
        }
        let payload = BackupPayload(
            folders: folders,
            notes: notes,
            drawings: drawingMap
        )
        let data = try encoder.encode(payload)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let fileName = "InkNote-Backup-\(formatter.string(from: Date())).json"
        let tempURL = fileManager.temporaryDirectory.appendingPathComponent(fileName)
        try data.write(to: tempURL, options: .atomic)
        return tempURL
    }

    func importBackupJSON(from url: URL) throws -> Int {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing { url.stopAccessingSecurityScopedResource() }
        }
        let data = try Data(contentsOf: url)
        let payload = try decoder.decode(BackupPayload.self, from: data)

        // Merge folders by id
        var existingFolderIds = Set(folders.map(\.id))
        for folder in payload.folders where !existingFolderIds.contains(folder.id) {
            folders.append(folder)
            existingFolderIds.insert(folder.id)
        }

        // Merge or update notes by id
        var importedCount = 0
        for incoming in payload.notes {
            if let idx = notes.firstIndex(where: { $0.id == incoming.id }) {
                if incoming.updatedAt > notes[idx].updatedAt {
                    notes[idx] = incoming
                    importedCount += 1
                }
            } else {
                notes.append(incoming)
                importedCount += 1
            }

            if let b64 = payload.drawings[incoming.id.uuidString],
               let rawDrawing = Data(base64Encoded: b64) {
                try? rawDrawing.write(to: drawingFileURL(for: incoming.id), options: .atomic)
            }
        }

        persistMetadata()
        if selectedNoteId == nil {
            selectedNoteId = filteredNotes.first?.id
        }
        return importedCount
    }

    // MARK: - Private Helpers

    private func ensureDirectories() {
        try? fileManager.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: drawingsDirectory, withIntermediateDirectories: true)
    }

    private func drawingFileURL(for noteId: UUID) -> URL {
        drawingsDirectory.appendingPathComponent("\(noteId.uuidString).pkdrawing")
    }

    private func loadAll() {
        guard let data = try? Data(contentsOf: metadataURL),
              let snapshot = try? decoder.decode(StoreSnapshot.self, from: data) else {
            return
        }
        self.folders = snapshot.folders
        self.notes = snapshot.notes
    }

    private func persistMetadata() {
        let snapshot = StoreSnapshot(folders: folders, notes: notes)
        do {
            let data = try encoder.encode(snapshot)
            try data.write(to: metadataURL, options: .atomic)
        } catch {
            print("[NoteStore] Failed to persist metadata: \(error)")
        }
    }

    private func seedWelcomeData() {
        let studyFolder = Folder(name: "学习笔记", icon: "book")
        let workFolder = Folder(name: "工作灵感", icon: "lightbulb")
        folders = [studyFolder, workFolder]

        let welcome = Note(
            folderId: studyFolder.id,
            title: "欢迎使用 InkNote",
            bodyText: """
            这是一份专为你定制的 iPad 原生手写 + 打字混合笔记应用：

            1. 顶部一键切换「打字」与「手写」模式：
               - 在打字模式下正常输入文字，已写好的手写批注会清晰叠加在页面上。
               - 在手写模式下自动呼出 Apple PencilKit 原生笔刷工具栏。
            2. 开启「仅 Pencil」后，手指可自然上下滚动页面，Apple Pencil 随时落笔书写。
            3. 支持空白、横线、方格、点阵 4 种纸张模板，以及延长画布高度。
            4. 点击右上角分享按钮，可导出高清 PDF、Markdown 或全量 JSON 备份。
            """,
            paperStyle: .lined,
            isPinned: true
        )
        notes = [welcome]
        selectedNoteId = welcome.id
        persistMetadata()
    }
}
