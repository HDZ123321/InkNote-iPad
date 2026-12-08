import Foundation
import CoreGraphics

enum PaperStyle: String, Codable, CaseIterable, Identifiable {
    case blank
    case lined
    case grid
    case dotted

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .blank: return "空白"
        case .lined: return "横线"
        case .grid: return "方格"
        case .dotted: return "点阵"
        }
    }

    var systemImage: String {
        switch self {
        case .blank: return "doc"
        case .lined: return "line.3.horizontal"
        case .grid: return "grid"
        case .dotted: return "circle.grid.3x3"
        }
    }
}

enum EditorMode: String, CaseIterable, Identifiable {
    case typing
    case drawing

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .typing: return "打字"
        case .drawing: return "手写"
        }
    }

    var systemImage: String {
        switch self {
        case .typing: return "keyboard"
        case .drawing: return "pencil.tip"
        }
    }
}

enum SidebarItem: Hashable, Identifiable {
    case allNotes
    case pinned
    case folder(UUID)

    var id: String {
        switch self {
        case .allNotes: return "allNotes"
        case .pinned: return "pinned"
        case .folder(let uuid): return "folder-\(uuid.uuidString)"
        }
    }
}

struct Folder: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var icon: String = "folder"
    var createdAt: Date = Date()
}

struct Note: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var folderId: UUID?
    var title: String
    var bodyText: String
    var paperStyle: PaperStyle = .lined
    var isPinned: Bool = false
    var canvasHeight: Double = 1400
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let firstLine = bodyText
            .split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true)
            .first
            .map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (firstLine?.isEmpty == false) ? firstLine! : "未命名笔记"
    }

    var previewSnippet: String {
        let trimmed = bodyText.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "手写或空白笔记" : trimmed
    }
}

struct StoreSnapshot: Codable {
    var folders: [Folder]
    var notes: [Note]
}

struct BackupPayload: Codable {
    var version: Int = 1
    var exportedAt: Date = Date()
    var folders: [Folder]
    var notes: [Note]
    /// Key: note.id.uuidString, Value: Base64-encoded PKDrawing dataRepresentation
    var drawings: [String: String]
}
