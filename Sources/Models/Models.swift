import Foundation
import SwiftUI

// MARK: - Canvas Appearance

enum CanvasTheme: String, Codable, CaseIterable, Identifiable {
    case eyeCareGreen
    case pureWhite
    case warmPaper
    case midnightBlack
    case skyTint

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .eyeCareGreen: return "护眼绿"
        case .pureWhite: return "纯净白"
        case .warmPaper: return "暖米纸"
        case .midnightBlack: return "夜览黑"
        case .skyTint: return "淡天蓝"
        }
    }

    var uiColor: UIColor {
        switch self {
        case .eyeCareGreen: return UIColor(red: 0.878, green: 0.969, blue: 0.886, alpha: 1.0)
        case .pureWhite: return UIColor(red: 0.992, green: 0.992, blue: 0.996, alpha: 1.0)
        case .warmPaper: return UIColor(red: 0.980, green: 0.961, blue: 0.914, alpha: 1.0)
        case .midnightBlack: return UIColor(red: 0.055, green: 0.055, blue: 0.065, alpha: 1.0)
        case .skyTint: return UIColor(red: 0.914, green: 0.953, blue: 0.988, alpha: 1.0)
        }
    }

    var color: Color { Color(uiColor: uiColor) }

    var isDark: Bool { self == .midnightBlack }

    var patternStrokeColor: UIColor {
        isDark
            ? UIColor.white.withAlphaComponent(0.11)
            : UIColor.black.withAlphaComponent(0.08)
    }

    var defaultTextColorHex: String {
        isDark ? "#F2F2F7" : "#1C1C1E"
    }
}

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
        case .blank: return "rectangle"
        case .lined: return "line.3.horizontal"
        case .grid: return "grid"
        case .dotted: return "circle.grid.3x3"
        }
    }
}

// MARK: - Drawing Tool Model

enum CanvasToolKind: String, CaseIterable, Identifiable {
    case select
    case pen
    case fountainPen
    case pencil
    case highlighter
    case eraser
    case lasso

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .select: return "选择与编辑"
        case .pen: return "圆珠笔"
        case .fountainPen: return "钢笔"
        case .pencil: return "铅笔"
        case .highlighter: return "荧光笔"
        case .eraser: return "橡皮擦"
        case .lasso: return "套索"
        }
    }

    var systemImage: String {
        switch self {
        case .select: return "cursorarrow"
        case .pen: return "pencil.tip"
        case .fountainPen: return "scribble.variable"
        case .pencil: return "pencil"
        case .highlighter: return "highlighter"
        case .eraser: return "eraser"
        case .lasso: return "lasso"
        }
    }
}

// MARK: - Canvas Embedded Objects

struct CanvasTextItem: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var text: String = "点击输入文字..."
    var x: Double
    var y: Double
    var width: Double = 280
    var fontSize: Double = 20
    var colorHex: String = "#1C1C1E"
    var isSticky: Bool = false
    var stickyColorHex: String = "#FFF3B0"
}

struct CanvasImageItem: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var fileName: String
    var x: Double
    var y: Double
    var width: Double = 320
    var height: Double = 240
}

struct MindMapNode: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var title: String
    var colorHex: String = "#007AFF"
    var isCollapsed: Bool = false
    var children: [MindMapNode] = []
}

struct MindMapCanvasItem: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var x: Double
    var y: Double
    var root: MindMapNode

    static func defaultMap(at x: Double, y: Double) -> MindMapCanvasItem {
        MindMapCanvasItem(
            x: x,
            y: y,
            root: MindMapNode(
                title: "中心主题",
                colorHex: "#007AFF",
                children: [
                    MindMapNode(title: "分支主题 1", colorHex: "#34C759", children: [
                        MindMapNode(title: "要点 A", colorHex: "#34C759")
                    ]),
                    MindMapNode(title: "分支主题 2", colorHex: "#FF9500", children: [
                        MindMapNode(title: "要点 B", colorHex: "#FF9500")
                    ]),
                    MindMapNode(title: "分支主题 3", colorHex: "#AF52DE")
                ]
            )
        )
    }

    /// Parses Markdown headings (`#`, `##`) or indented bullet lists (`-`, `*`) into a MindMap tree.
    static func fromMarkdown(_ text: String, at x: Double, y: Double) -> MindMapCanvasItem {
        let palette = ["#34C759", "#FF9500", "#AF52DE", "#FF2D55", "#5AC8FA", "#007AFF"]
        let rawLines = text
            .components(separatedBy: .newlines)
            .map { $0.replacingOccurrences(of: "\t", with: "  ") }
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }

        guard !rawLines.isEmpty else { return defaultMap(at: x, y: y) }

        struct ParsedLine {
            let level: Int
            let title: String
        }

        var parsed: [ParsedLine] = []
        for line in rawLines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") {
                let hashes = trimmed.prefix(while: { $0 == "#" }).count
                let title = trimmed.dropFirst(hashes).trimmingCharacters(in: .whitespaces)
                if !title.isEmpty {
                    parsed.append(ParsedLine(level: max(0, hashes - 1), title: title))
                }
            } else {
                let leadingSpaces = line.prefix(while: { $0 == " " }).count
                var clean = trimmed
                for prefix in ["- ", "* ", "+ ", "• "] {
                    if clean.hasPrefix(prefix) {
                        clean = String(clean.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                        break
                    }
                }
                if !clean.isEmpty {
                    let level = max(1, (leadingSpaces / 2) + 1)
                    parsed.append(ParsedLine(level: level, title: clean))
                }
            }
        }

        guard !parsed.isEmpty else { return defaultMap(at: x, y: y) }

        var rootTitle = "思维导图"
        var startIndex = 0
        if parsed[0].level == 0 {
            rootTitle = parsed[0].title
            startIndex = 1
        } else if parsed.count == 1 {
            rootTitle = parsed[0].title
            startIndex = 1
        }

        var root = MindMapNode(title: rootTitle, colorHex: "#007AFF", children: [])

        func insert(node: MindMapNode, atDepth depth: Int, into parent: inout MindMapNode, currentDepth: Int) {
            if currentDepth + 1 >= depth || parent.children.isEmpty {
                var colored = node
                if currentDepth == 0 {
                    colored.colorHex = palette[parent.children.count % palette.count]
                } else {
                    colored.colorHex = parent.colorHex
                }
                parent.children.append(colored)
            } else {
                let lastIdx = parent.children.count - 1
                insert(node: node, atDepth: depth, into: &parent.children[lastIdx], currentDepth: currentDepth + 1)
            }
        }

        for idx in startIndex..<parsed.count {
            let item = parsed[idx]
            let newNode = MindMapNode(title: item.title)
            insert(node: newNode, atDepth: max(1, item.level), into: &root, currentDepth: 0)
        }

        return MindMapCanvasItem(x: x, y: y, root: root)
    }
}

struct DraftBookmark: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var offsetX: Double
    var offsetY: Double
    var zoomScale: Double
    var createdAt: Date = Date()
}

// MARK: - Folder & Draft

struct Folder: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var icon: String = "folder"
    var createdAt: Date = Date()
}

struct Draft: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var folderId: UUID?
    var title: String = "未命名"
    var isFavorite: Bool = false
    var canvasTheme: CanvasTheme = .eyeCareGreen
    var paperStyle: PaperStyle = .blank
    var canvasWidth: Double = 3200
    var canvasHeight: Double = 3200
    var textItems: [CanvasTextItem] = []
    var imageItems: [CanvasImageItem] = []
    var mindMaps: [MindMapCanvasItem] = []
    var bookmarks: [DraftBookmark] = []
    var recognizedText: String = ""
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "未命名" : trimmed
    }
}

// MARK: - App Settings & Persistence Payloads

struct AppSettings: Codable, Equatable {
    var pencilOnly: Bool = true
    var defaultCanvasTheme: CanvasTheme = .eyeCareGreen
    var defaultPaperStyle: PaperStyle = .blank
    var showZoomBadge: Bool = true
    var twoFingerUndo: Bool = true
    var autoOCR: Bool = true
    var defaultFontSize: Double = 20

    // AI settings (OpenAI-compatible endpoint, user-configurable)
    var aiBaseURL: String = "https://api.openai.com/v1"
    var aiAPIKey: String = ""
    var aiModel: String = "gpt-4o-mini"
    var aiSendCanvasImage: Bool = false
}

enum HomeTab: String, CaseIterable, Identifiable {
    case drafts
    case favorites

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .drafts: return "草稿"
        case .favorites: return "收藏夹"
        }
    }
}

enum DraftSortOption: String, CaseIterable, Identifiable {
    case updatedDate
    case createdDate
    case title

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .updatedDate: return "日期"
        case .createdDate: return "创建时间"
        case .title: return "名称"
        }
    }
}

struct StoreSnapshot: Codable {
    var folders: [Folder]
    var drafts: [Draft]
}

struct BackupPayload: Codable {
    var version: Int = 2
    var exportedAt: Date = Date()
    var folders: [Folder]
    var drafts: [Draft]
    var drawings: [String: String]
}

// MARK: - Color Hex Helper

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: Double
        if cleaned.count == 6 {
            r = Double((int >> 16) & 0xFF) / 255.0
            g = Double((int >> 8) & 0xFF) / 255.0
            b = Double(int & 0xFF) / 255.0
        } else {
            r = 0.1; g = 0.1; b = 0.12
        }
        self.init(red: r, green: g, blue: b)
    }
}

extension UIColor {
    convenience init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        if cleaned.count == 6 {
            self.init(
                red: CGFloat((int >> 16) & 0xFF) / 255.0,
                green: CGFloat((int >> 8) & 0xFF) / 255.0,
                blue: CGFloat(int & 0xFF) / 255.0,
                alpha: 1.0
            )
        } else {
            self.init(red: 0.1, green: 0.1, blue: 0.12, alpha: 1.0)
        }
    }
}
