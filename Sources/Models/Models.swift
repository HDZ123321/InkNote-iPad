import Foundation
import SwiftUI

// MARK: - Four Core Note Types (Matching Prodrafts Manual)

enum DraftKind: String, Codable, CaseIterable, Identifiable {
    case infinite
    case vertical
    case pagedPDF
    case document

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .infinite: return "无限文稿"
        case .vertical: return "竖直文稿"
        case .pagedPDF: return "分页 / PDF"
        case .document: return "文本文稿"
        }
    }

    var shortName: String {
        switch self {
        case .infinite: return "无限"
        case .vertical: return "竖直"
        case .pagedPDF: return "分页"
        case .document: return "文档"
        }
    }

    var systemImage: String {
        switch self {
        case .infinite: return "infinity"
        case .vertical: return "arrow.up.and.down.text.horizontal"
        case .pagedPDF: return "doc.on.doc"
        case .document: return "doc.text"
        }
    }
}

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
    case cornell
    case coordinate
    case musicStaff
    case todoColumns

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .blank: return "空白"
        case .lined: return "横线"
        case .grid: return "方格"
        case .dotted: return "点阵"
        case .cornell: return "康奈尔"
        case .coordinate: return "坐标系"
        case .musicStaff: return "五线谱"
        case .todoColumns: return "四象限"
        }
    }

    var systemImage: String {
        switch self {
        case .blank: return "rectangle"
        case .lined: return "line.3.horizontal"
        case .grid: return "grid"
        case .dotted: return "circle.grid.3x3"
        case .cornell: return "rectangle.split.2x1"
        case .coordinate: return "plus.viewfinder"
        case .musicStaff: return "music.note.list"
        case .todoColumns: return "square.grid.2x2"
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
    case laser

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
        case .laser: return "激光笔"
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
        case .laser: return "wand.and.rays"
        }
    }
}

// MARK: - Canvas Size Presets (Infinite + Standard Paper Sizes)

enum CanvasSizePreset: String, Codable, CaseIterable, Identifiable {
    case infinite
    case verticalInfinite
    case a4Portrait
    case a4Landscape
    case a5Portrait
    case b5Portrait
    case letterPortrait
    case slide16x9
    case ipad4x3
    case square1x1

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .infinite: return "无限画布"
        case .verticalInfinite: return "竖向长画布"
        case .a4Portrait: return "A4 竖版"
        case .a4Landscape: return "A4 横版"
        case .a5Portrait: return "A5 便携本"
        case .b5Portrait: return "B5 笔记本"
        case .letterPortrait: return "Letter 信纸"
        case .slide16x9: return "16:9 演示板"
        case .ipad4x3: return "4:3 屏幕比例"
        case .square1x1: return "1:1 正方形"
        }
    }

    var subtitle: String {
        switch self {
        case .infinite: return "无边界自由延展"
        case .verticalInfinite: return "固定宽度 · 竖向延伸"
        case .a4Portrait: return "210 × 297 mm"
        case .a4Landscape: return "297 × 210 mm"
        case .a5Portrait: return "148 × 210 mm"
        case .b5Portrait: return "176 × 250 mm"
        case .letterPortrait: return "8.5 × 11 in"
        case .slide16x9: return "1920 × 1080"
        case .ipad4x3: return "1600 × 1200"
        case .square1x1: return "1200 × 1200"
        }
    }

    var dimensions: CGSize {
        switch self {
        case .infinite: return CGSize(width: 6000, height: 6000)
        case .verticalInfinite: return CGSize(width: 1080, height: 4800)
        case .a4Portrait: return CGSize(width: 1190, height: 1684)
        case .a4Landscape: return CGSize(width: 1684, height: 1190)
        case .a5Portrait: return CGSize(width: 840, height: 1190)
        case .b5Portrait: return CGSize(width: 998, height: 1416)
        case .letterPortrait: return CGSize(width: 1224, height: 1584)
        case .slide16x9: return CGSize(width: 1920, height: 1080)
        case .ipad4x3: return CGSize(width: 1600, height: 1200)
        case .square1x1: return CGSize(width: 1200, height: 1200)
        }
    }

    var isFixedPaper: Bool {
        self != .infinite && self != .verticalInfinite
    }

    var draftKind: DraftKind {
        self == .verticalInfinite ? .vertical : .infinite
    }

    var previewAspectRatio: CGFloat {
        switch self {
        case .infinite: return 1.18
        case .verticalInfinite: return 0.62
        default:
            let s = dimensions
            return s.width / max(1, s.height)
        }
    }
}

enum EraserBehaviorMode: String, Codable, CaseIterable, Identifiable {
    case pixel = "像素渐擦"
    case stroke = "整笔擦除"
    var id: String { rawValue }
}

struct ToolBrushConfig: Codable, Equatable {
    var colorHex: String
    var width: Double
    var opacity: Double = 1.0

    init(colorHex: String, width: Double, opacity: Double = 1.0) {
        self.colorHex = colorHex
        self.width = width
        self.opacity = opacity
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? "#1C1C1E"
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? 3.5
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 1.0
    }
}

// MARK: - Canvas Embedded Objects

struct CanvasTextItem: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var text: String = "点击输入文字..."
    var x: Double
    var y: Double
    var width: Double = 280
    var height: Double? = nil
    var fontSize: Double = 20
    var colorHex: String = "#1C1C1E"
    var isBold: Bool = false
    var isUnderlined: Bool = false
    var isSticky: Bool = false
    var stickyColorHex: String = "#FFF3B0"
    var rotationDegrees: Double = 0
    /// Optional structured AI study-card metadata (backward-compatible decodeIfPresent)
    var cardTitle: String? = nil
    var cardAccentHex: String? = nil
    var cardIconName: String? = nil

    init(
        id: UUID = UUID(),
        text: String = "点击输入文字...",
        x: Double,
        y: Double,
        width: Double = 280,
        height: Double? = nil,
        fontSize: Double = 20,
        colorHex: String = "#1C1C1E",
        isBold: Bool = false,
        isUnderlined: Bool = false,
        isSticky: Bool = false,
        stickyColorHex: String = "#FFF3B0",
        rotationDegrees: Double = 0,
        cardTitle: String? = nil,
        cardAccentHex: String? = nil,
        cardIconName: String? = nil
    ) {
        self.id = id
        self.text = text
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.fontSize = fontSize
        self.colorHex = colorHex
        self.isBold = isBold
        self.isUnderlined = isUnderlined
        self.isSticky = isSticky
        self.stickyColorHex = stickyColorHex
        self.rotationDegrees = rotationDegrees
        self.cardTitle = cardTitle
        self.cardAccentHex = cardAccentHex
        self.cardIconName = cardIconName
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 1200
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 1200
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? 280
        height = try c.decodeIfPresent(Double.self, forKey: .height)
        fontSize = try c.decodeIfPresent(Double.self, forKey: .fontSize) ?? 20
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? "#1C1C1E"
        isBold = try c.decodeIfPresent(Bool.self, forKey: .isBold) ?? false
        isUnderlined = try c.decodeIfPresent(Bool.self, forKey: .isUnderlined) ?? false
        isSticky = try c.decodeIfPresent(Bool.self, forKey: .isSticky) ?? false
        stickyColorHex = try c.decodeIfPresent(String.self, forKey: .stickyColorHex) ?? "#FFF3B0"
        rotationDegrees = try c.decodeIfPresent(Double.self, forKey: .rotationDegrees) ?? 0
        cardTitle = try c.decodeIfPresent(String.self, forKey: .cardTitle)
        cardAccentHex = try c.decodeIfPresent(String.self, forKey: .cardAccentHex)
        cardIconName = try c.decodeIfPresent(String.self, forKey: .cardIconName)
    }
}

struct CanvasImageItem: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var fileName: String
    var x: Double
    var y: Double
    var width: Double = 320
    var height: Double = 240
    var rotationDegrees: Double = 0
    var opacity: Double = 1.0
    var cornerRadius: Double = 12
    var isAspectLocked: Bool = true
    var hasBorder: Bool = false

    init(
        id: UUID = UUID(),
        fileName: String,
        x: Double,
        y: Double,
        width: Double = 320,
        height: Double = 240,
        rotationDegrees: Double = 0,
        opacity: Double = 1.0,
        cornerRadius: Double = 12,
        isAspectLocked: Bool = true,
        hasBorder: Bool = false
    ) {
        self.id = id
        self.fileName = fileName
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.rotationDegrees = rotationDegrees
        self.opacity = opacity
        self.cornerRadius = cornerRadius
        self.isAspectLocked = isAspectLocked
        self.hasBorder = hasBorder
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        fileName = (try? c.decodeIfPresent(String.self, forKey: .fileName)) ?? ""
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 1200
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 1200
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? 320
        height = try c.decodeIfPresent(Double.self, forKey: .height) ?? 240
        rotationDegrees = try c.decodeIfPresent(Double.self, forKey: .rotationDegrees) ?? 0
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 1.0
        cornerRadius = try c.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? 12
        isAspectLocked = try c.decodeIfPresent(Bool.self, forKey: .isAspectLocked) ?? true
        hasBorder = try c.decodeIfPresent(Bool.self, forKey: .hasBorder) ?? false
    }
}

/// Interactive embedded local file card (PDF / Word / Office / RTF) pasted onto the canvas
struct CanvasFileCardItem: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var fileName: String
    var displayName: String
    var fileExtension: String
    var x: Double
    var y: Double
    var width: Double = 560
    var height: Double = 720

    init(
        id: UUID = UUID(),
        fileName: String,
        displayName: String,
        fileExtension: String,
        x: Double,
        y: Double,
        width: Double = 560,
        height: Double = 720
    ) {
        self.id = id
        self.fileName = fileName
        self.displayName = displayName
        self.fileExtension = fileExtension
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        fileName = try c.decodeIfPresent(String.self, forKey: .fileName) ?? ""
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? "未命名文档"
        fileExtension = try c.decodeIfPresent(String.self, forKey: .fileExtension) ?? ""
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 1200
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 1200
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? 560
        height = try c.decodeIfPresent(Double.self, forKey: .height) ?? 720
    }
}

/// Incoming file shared into InkNote from iPadOS Files / WPS / WeChat / Safari
struct IncomingSharedFile: Identifiable, Equatable {
    let id = UUID()
    let stagedURL: URL
    let fileName: String
    let displayName: String
    let fileExtension: String

    var isImage: Bool {
        ["png", "jpg", "jpeg", "heic", "webp", "gif", "bmp", "tiff"].contains(fileExtension)
    }
    var isPDF: Bool { fileExtension == "pdf" }
    var isOfficeOrRichDoc: Bool {
        ["docx", "doc", "rtf", "rtfd", "pptx", "ppt", "xlsx", "xls", "pages", "html", "htm", "wps", "et", "dps"].contains(fileExtension)
    }
    var isPlainTextOrMarkdown: Bool {
        ["txt", "md", "markdown"].contains(fileExtension)
    }
    var isBackupJSON: Bool { fileExtension == "json" }
}

/// Review occlusion tape (胶带遮挡与揭示)
struct CanvasTapeItem: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var x: Double
    var y: Double
    var width: Double = 220
    var height: Double = 46
    var colorHex: String = "#FFCC00"
    var label: String = "轻点揭示"
    var isRevealed: Bool = false

    init(
        id: UUID = UUID(),
        x: Double,
        y: Double,
        width: Double = 220,
        height: Double = 46,
        colorHex: String = "#FFCC00",
        label: String = "轻点揭示",
        isRevealed: Bool = false
    ) {
        self.id = id
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.colorHex = colorHex
        self.label = label
        self.isRevealed = isRevealed
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 1200
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 1200
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? 220
        height = try c.decodeIfPresent(Double.self, forKey: .height) ?? 46
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? "#FFCC00"
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? "轻点揭示"
        isRevealed = try c.decodeIfPresent(Bool.self, forKey: .isRevealed) ?? false
    }
}

enum CanvasShapeKind: String, Codable, CaseIterable, Identifiable {
    case rectangle
    case roundedRect
    case circle
    case diamond
    case triangle
    case arrowRight

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .rectangle: return "矩形"
        case .roundedRect: return "圆角矩形"
        case .circle: return "椭圆 / 圆"
        case .diamond: return "菱形"
        case .triangle: return "三角形"
        case .arrowRight: return "箭头"
        }
    }

    var systemImage: String {
        switch self {
        case .rectangle: return "rectangle"
        case .roundedRect: return "app"
        case .circle: return "circle"
        case .diamond: return "diamond"
        case .triangle: return "triangle"
        case .arrowRight: return "arrow.right"
        }
    }
}

struct CanvasShapeItem: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var kind: CanvasShapeKind = .roundedRect
    var x: Double
    var y: Double
    var width: Double = 180
    var height: Double = 110
    var strokeColorHex: String = "#007AFF"
    var fillOpacity: Double = 0.14
    var label: String = ""
    var rotationDegrees: Double = 0

    init(
        id: UUID = UUID(),
        kind: CanvasShapeKind = .roundedRect,
        x: Double,
        y: Double,
        width: Double = 180,
        height: Double = 110,
        strokeColorHex: String = "#007AFF",
        fillOpacity: Double = 0.14,
        label: String = "",
        rotationDegrees: Double = 0
    ) {
        self.id = id
        self.kind = kind
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.strokeColorHex = strokeColorHex
        self.fillOpacity = fillOpacity
        self.label = label
        self.rotationDegrees = rotationDegrees
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        kind = (try? c.decodeIfPresent(CanvasShapeKind.self, forKey: .kind)) ?? .roundedRect
        x = (try? c.decodeIfPresent(Double.self, forKey: .x)) ?? 1200
        y = (try? c.decodeIfPresent(Double.self, forKey: .y)) ?? 1200
        width = (try? c.decodeIfPresent(Double.self, forKey: .width)) ?? 180
        height = (try? c.decodeIfPresent(Double.self, forKey: .height)) ?? 110
        strokeColorHex = (try? c.decodeIfPresent(String.self, forKey: .strokeColorHex)) ?? "#007AFF"
        fillOpacity = (try? c.decodeIfPresent(Double.self, forKey: .fillOpacity)) ?? 0.14
        label = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? ""
        rotationDegrees = (try? c.decodeIfPresent(Double.self, forKey: .rotationDegrees)) ?? 0
    }
}

struct CanvasTableItem: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var x: Double
    var y: Double
    var title: String = "对比表格"
    var rows: [[String]] = [
        ["项目", "要点", "备注"],
        ["概念 A", "", ""],
        ["概念 B", "", ""]
    ]
    var columnWidth: Double = 140
    var rowHeight: Double? = nil

    init(
        id: UUID = UUID(),
        x: Double,
        y: Double,
        title: String = "对比表格",
        rows: [[String]] = [
            ["项目", "要点", "备注"],
            ["概念 A", "", ""],
            ["概念 B", "", ""]
        ],
        columnWidth: Double = 140,
        rowHeight: Double? = nil
    ) {
        self.id = id
        self.x = x
        self.y = y
        self.title = title
        self.rows = rows
        self.columnWidth = columnWidth
        self.rowHeight = rowHeight
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 1200
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 1200
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "对比表格"
        rows = try c.decodeIfPresent([[String]].self, forKey: .rows) ?? [["项目", "要点", "备注"], ["概念 A", "", ""]]
        columnWidth = try c.decodeIfPresent(Double.self, forKey: .columnWidth) ?? 140
        rowHeight = try c.decodeIfPresent(Double.self, forKey: .rowHeight)
    }
}

/// Sticker / Stamp placed on canvas (贴纸与学习素材)
struct CanvasStickerItem: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var text: String
    var symbolName: String? = nil
    var colorHex: String = "#FF9500"
    var isBadge: Bool = true
    var x: Double
    var y: Double
    var scale: Double = 1.0
    var rotationDegrees: Double = 0

    init(
        id: UUID = UUID(),
        text: String,
        symbolName: String? = nil,
        colorHex: String = "#FF9500",
        isBadge: Bool = true,
        x: Double,
        y: Double,
        scale: Double = 1.0,
        rotationDegrees: Double = 0
    ) {
        self.id = id
        self.text = text
        self.symbolName = symbolName
        self.colorHex = colorHex
        self.isBadge = isBadge
        self.x = x
        self.y = y
        self.scale = scale
        self.rotationDegrees = rotationDegrees
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        symbolName = try c.decodeIfPresent(String.self, forKey: .symbolName)
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? "#FF9500"
        isBadge = try c.decodeIfPresent(Bool.self, forKey: .isBadge) ?? true
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 1200
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 1200
        scale = try c.decodeIfPresent(Double.self, forKey: .scale) ?? 1.0
        rotationDegrees = try c.decodeIfPresent(Double.self, forKey: .rotationDegrees) ?? 0
    }
}

/// Reusable user-created custom sticker in the personal Sticker Pack
struct CustomStickerPreset: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var text: String
    var symbolName: String? = nil
    var colorHex: String = "#007AFF"
    var isBadge: Bool = true

    init(
        id: UUID = UUID(),
        text: String,
        symbolName: String? = nil,
        colorHex: String = "#007AFF",
        isBadge: Bool = true
    ) {
        self.id = id
        self.text = text
        self.symbolName = symbolName
        self.colorHex = colorHex
        self.isBadge = isBadge
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        symbolName = try c.decodeIfPresent(String.self, forKey: .symbolName)
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? "#007AFF"
        isBadge = try c.decodeIfPresent(Bool.self, forKey: .isBadge) ?? true
    }
}

/// Embedded live Web Card on canvas (画布网页卡片)
struct CanvasWebCardItem: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var title: String = "网页卡片"
    var urlString: String = "https://zh.wikipedia.org"
    var x: Double
    var y: Double
    var width: Double = 460
    var height: Double = 360

    init(
        id: UUID = UUID(),
        title: String = "网页卡片",
        urlString: String = "https://zh.wikipedia.org",
        x: Double,
        y: Double,
        width: Double = 460,
        height: Double = 360
    ) {
        self.id = id
        self.title = title
        self.urlString = urlString
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "网页卡片"
        urlString = try c.decodeIfPresent(String.self, forKey: .urlString) ?? "https://zh.wikipedia.org"
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 1200
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 1200
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? 460
        height = try c.decodeIfPresent(Double.self, forKey: .height) ?? 360
    }
}

/// Math Formula Card on canvas (画布数学公式)
struct CanvasFormulaItem: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var formula: String = "E = mc²"
    var caption: String = "公式标注"
    var x: Double
    var y: Double
    var width: Double? = nil
    var height: Double? = nil
    var fontSize: Double = 26
    var accentHex: String = "#5856D6"

    init(
        id: UUID = UUID(),
        formula: String = "E = mc²",
        caption: String = "公式标注",
        x: Double,
        y: Double,
        width: Double? = nil,
        height: Double? = nil,
        fontSize: Double = 26,
        accentHex: String = "#5856D6"
    ) {
        self.id = id
        self.formula = formula
        self.caption = caption
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.fontSize = fontSize
        self.accentHex = accentHex
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        formula = try c.decodeIfPresent(String.self, forKey: .formula) ?? "E = mc²"
        caption = try c.decodeIfPresent(String.self, forKey: .caption) ?? "公式标注"
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 1200
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 1200
        width = try c.decodeIfPresent(Double.self, forKey: .width)
        height = try c.decodeIfPresent(Double.self, forKey: .height)
        fontSize = try c.decodeIfPresent(Double.self, forKey: .fontSize) ?? 26
        accentHex = try c.decodeIfPresent(String.self, forKey: .accentHex) ?? "#5856D6"
    }
}

struct MindMapNode: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var title: String
    var colorHex: String = "#1C1C1E"
    var fontSize: Double? = nil
    var isBold: Bool? = nil
    var isUnderlined: Bool = false
    var fillStyle: String = "plain" // "plain" | "pill" | "card"
    var side: String = "right"      // "right" | "left" (used for direct children of root)
    var isCollapsed: Bool = false
    var children: [MindMapNode] = []

    init(
        id: UUID = UUID(),
        title: String,
        colorHex: String = "#1C1C1E",
        fontSize: Double? = nil,
        isBold: Bool? = nil,
        isUnderlined: Bool = false,
        fillStyle: String = "plain",
        side: String = "right",
        isCollapsed: Bool = false,
        children: [MindMapNode] = []
    ) {
        self.id = id
        self.title = title
        self.colorHex = colorHex
        self.fontSize = fontSize
        self.isBold = isBold
        self.isUnderlined = isUnderlined
        self.fillStyle = fillStyle
        self.side = side
        self.isCollapsed = isCollapsed
        self.children = children
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? "#1C1C1E"
        fontSize = try c.decodeIfPresent(Double.self, forKey: .fontSize)
        isBold = try c.decodeIfPresent(Bool.self, forKey: .isBold)
        isUnderlined = try c.decodeIfPresent(Bool.self, forKey: .isUnderlined) ?? false
        fillStyle = try c.decodeIfPresent(String.self, forKey: .fillStyle) ?? "plain"
        side = try c.decodeIfPresent(String.self, forKey: .side) ?? "right"
        isCollapsed = try c.decodeIfPresent(Bool.self, forKey: .isCollapsed) ?? false
        children = try c.decodeIfPresent([MindMapNode].self, forKey: .children) ?? []
    }
}

struct MindMapCanvasItem: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var x: Double
    var y: Double
    var scale: Double = 1.0
    var themeStyle: String = "minimal" // "minimal" (Prodrafts clean gray curves) | "colorful" | "cards"
    var root: MindMapNode

    init(
        id: UUID = UUID(),
        x: Double,
        y: Double,
        scale: Double = 1.0,
        themeStyle: String = "minimal",
        root: MindMapNode
    ) {
        self.id = id
        self.x = x
        self.y = y
        self.scale = scale
        self.themeStyle = themeStyle
        self.root = root
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 1200
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 1200
        scale = try c.decodeIfPresent(Double.self, forKey: .scale) ?? 1.0
        themeStyle = try c.decodeIfPresent(String.self, forKey: .themeStyle) ?? "minimal"
        root = (try? c.decodeIfPresent(MindMapNode.self, forKey: .root)) ?? MindMapNode(title: "未命名导图", colorHex: "#1C1C1E", fontSize: 24, isBold: true)
    }

    static func defaultMap(at x: Double, y: Double) -> MindMapCanvasItem {
        MindMapCanvasItem(
            x: x,
            y: y,
            scale: 1.0,
            themeStyle: "minimal",
            root: MindMapNode(
                title: "一个概念",
                colorHex: "#1C1C1E",
                fontSize: 28,
                isBold: true,
                children: [
                    MindMapNode(title: "任何问题或话题", colorHex: "#1C1C1E", fontSize: 17),
                    MindMapNode(title: "一个想法", colorHex: "#1C1C1E", fontSize: 17),
                    MindMapNode(title: "一个念头", colorHex: "#1C1C1E", fontSize: 17)
                ]
            )
        )
    }

    static func fromMarkdown(_ text: String, at x: Double, y: Double) -> MindMapCanvasItem {
        let palette = ["#34C759", "#FF9500", "#AF52DE", "#FF2D55", "#5AC8FA", "#007AFF"]
        let maxNodes = 64
        let maxTitleLength = 96

        let rawLines = text
            .components(separatedBy: .newlines)
            .map { $0.replacingOccurrences(of: "\t", with: "  ") }
            .filter { line in
                let t = line.trimmingCharacters(in: .whitespaces)
                return !t.isEmpty && !t.hasPrefix("```") && t != "---" && t != "***" && t != "___"
            }

        guard !rawLines.isEmpty else { return defaultMap(at: x, y: y) }

        struct ParsedLine {
            let level: Int
            let title: String
        }

        // Preserve mathematical Unicode symbols (√, →, ⇒, ↔, ±, ×, ÷, ≤, ≥, ≠, ≈, ∫, ∑, π, Δ, ∞, ², ³, etc.)
        // while removing only Markdown emphasis/code wrappers.
        func cleanNodeTitle(_ raw: String) -> String {
            var s = raw
                .replacingOccurrences(of: "**", with: "")
                .replacingOccurrences(of: "__", with: "")
                .replacingOccurrences(of: "`", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if s.hasPrefix("> ") {
                s = String(s.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            }
            if s.count > maxTitleLength {
                s = String(s.prefix(maxTitleLength - 1)) + "…"
            }
            return s
        }

        func stripListMarker(_ trimmed: String) -> (text: String, isListItem: Bool) {
            for prefix in ["- [ ] ", "- [x] ", "- [X] ", "- ", "* ", "+ ", "• ", "· "] {
                if trimmed.hasPrefix(prefix) {
                    return (String(trimmed.dropFirst(prefix.count)), true)
                }
            }
            // Match ordered list markers like "1. ", "2) " without touching math expressions like "1.5"
            var idx = trimmed.startIndex
            var digitCount = 0
            while idx < trimmed.endIndex, trimmed[idx].isASCII, trimmed[idx].isNumber {
                idx = trimmed.index(after: idx)
                digitCount += 1
            }
            if digitCount > 0 && digitCount <= 3 && idx < trimmed.endIndex {
                let marker = trimmed[idx]
                let nextIdx = trimmed.index(after: idx)
                if marker == "、" && nextIdx < trimmed.endIndex {
                    let rest = String(trimmed[nextIdx...]).trimmingCharacters(in: .whitespaces)
                    if !rest.isEmpty {
                        return (rest, true)
                    }
                }
                if (marker == "." || marker == ")") && nextIdx < trimmed.endIndex && trimmed[nextIdx] == " " {
                    return (String(trimmed[trimmed.index(after: nextIdx)...]), true)
                }
            }
            return (trimmed, false)
        }

        var parsed: [ParsedLine] = []
        parsed.reserveCapacity(min(rawLines.count, maxNodes))
        var lastHeadingLevel = 0

        for line in rawLines {
            if parsed.count >= maxNodes { break }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") {
                let hashes = trimmed.prefix(while: { $0 == "#" }).count
                let title = cleanNodeTitle(String(trimmed.dropFirst(hashes)))
                if !title.isEmpty {
                    let level = min(4, max(0, hashes - 1))
                    lastHeadingLevel = level
                    parsed.append(ParsedLine(level: level, title: title))
                }
            } else {
                let leadingSpaces = line.prefix(while: { $0 == " " }).count
                let stripped = stripListMarker(trimmed)
                let clean = cleanNodeTitle(stripped.text)
                if !clean.isEmpty {
                    let indentLevel = leadingSpaces / 2
                    let baseDepth = lastHeadingLevel + 1
                    let level = min(4, max(1, baseDepth + indentLevel))
                    parsed.append(ParsedLine(level: level, title: clean))
                }
            }
        }

        guard !parsed.isEmpty else { return defaultMap(at: x, y: y) }

        var rootTitle = "思维导图"
        var startIndex = 0
        var depthShift = 0
        if parsed[0].level == 0 || parsed.count == 1 {
            rootTitle = parsed[0].title
            startIndex = 1
        } else if parsed[0].level == 1 && parsed.dropFirst().allSatisfy({ $0.level >= 2 }) {
            // Single-root indented bullet outline (e.g. exported via renderMarkdown)
            rootTitle = parsed[0].title
            startIndex = 1
            depthShift = 1
        }

        var root = MindMapNode(title: rootTitle, colorHex: "#007AFF", children: [])

        func insert(node: MindMapNode, atDepth depth: Int, into parent: inout MindMapNode, currentDepth: Int) {
            if currentDepth + 1 >= depth || parent.children.isEmpty {
                var colored = node
                colored.colorHex = (currentDepth == 0)
                    ? palette[parent.children.count % palette.count]
                    : parent.colorHex
                parent.children.append(colored)
            } else {
                let lastIdx = parent.children.count - 1
                insert(node: node, atDepth: depth, into: &parent.children[lastIdx], currentDepth: currentDepth + 1)
            }
        }

        for idx in startIndex..<parsed.count {
            let item = parsed[idx]
            insert(node: MindMapNode(title: item.title), atDepth: max(1, item.level - depthShift), into: &root, currentDepth: 0)
        }

        // Balance bidirectional layout when there are >= 4 primary branches so wide mind maps stay compact on canvas
        if root.children.count >= 4 {
            for idx in root.children.indices {
                root.children[idx].side = (idx % 2 == 0) ? "right" : "left"
            }
        }

        return MindMapCanvasItem(x: x, y: y, root: root)
    }
}

/// Visual canvas pin (大头针) + viewport bookmark
struct DraftBookmark: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var pinX: Double = 1200
    var pinY: Double = 1200
    var colorHex: String = "#FF3B30"
    var offsetX: Double
    var offsetY: Double
    var zoomScale: Double
    var createdAt: Date = Date()

    init(
        id: UUID = UUID(),
        name: String,
        pinX: Double = 1200,
        pinY: Double = 1200,
        colorHex: String = "#FF3B30",
        offsetX: Double,
        offsetY: Double,
        zoomScale: Double,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.pinX = pinX
        self.pinY = pinY
        self.colorHex = colorHex
        self.offsetX = offsetX
        self.offsetY = offsetY
        self.zoomScale = zoomScale
        self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "视图"
        pinX = try c.decodeIfPresent(Double.self, forKey: .pinX) ?? 1200
        pinY = try c.decodeIfPresent(Double.self, forKey: .pinY) ?? 1200
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? "#FF3B30"
        offsetX = try c.decodeIfPresent(Double.self, forKey: .offsetX) ?? 0
        offsetY = try c.decodeIfPresent(Double.self, forKey: .offsetY) ?? 0
        zoomScale = try c.decodeIfPresent(Double.self, forKey: .zoomScale) ?? 1.0
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }
}

/// Audio recording attached to a draft
struct AudioRecordingItem: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var title: String
    var fileName: String
    var duration: Double
    var createdAt: Date = Date()

    init(
        id: UUID = UUID(),
        title: String,
        fileName: String,
        duration: Double,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.fileName = fileName
        self.duration = duration
        self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "课堂录音"
        fileName = try c.decodeIfPresent(String.self, forKey: .fileName) ?? ""
        duration = try c.decodeIfPresent(Double.self, forKey: .duration) ?? 0
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }
}

/// Page item for Paged Notes & Imported PDFs
struct DraftPage: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var pdfPageIndex: Int? = nil // non-nil when backed by imported PDF file
    var paperStyle: PaperStyle = .lined
    var rotationDegrees: Int = 0
    var isBookmarked: Bool = false
    var label: String = ""

    init(
        id: UUID = UUID(),
        pdfPageIndex: Int? = nil,
        paperStyle: PaperStyle = .lined,
        rotationDegrees: Int = 0,
        isBookmarked: Bool = false,
        label: String = ""
    ) {
        self.id = id
        self.pdfPageIndex = pdfPageIndex
        self.paperStyle = paperStyle
        self.rotationDegrees = rotationDegrees
        self.isBookmarked = isBookmarked
        self.label = label
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        pdfPageIndex = try c.decodeIfPresent(Int.self, forKey: .pdfPageIndex)
        paperStyle = (try? c.decodeIfPresent(PaperStyle.self, forKey: .paperStyle)) ?? .lined
        rotationDegrees = try c.decodeIfPresent(Int.self, forKey: .rotationDegrees) ?? 0
        isBookmarked = try c.decodeIfPresent(Bool.self, forKey: .isBookmarked) ?? false
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
    }
}

// MARK: - Flashcard (Learn Mode)

struct LearnFlashcard: Identifiable, Hashable {
    let id = UUID()
    let front: String
    let back: String

    static func parse(from aiReply: String) -> [LearnFlashcard] {
        let lines = aiReply.components(separatedBy: .newlines)
        var cards: [LearnFlashcard] = []
        var currentFrontLines: [String] = []
        var currentBackLines: [String] = []
        var state: Int = 0 // 0 = idle, 1 = reading front, 2 = reading back

        func flushCardIfReady() {
            let front = currentFrontLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            let back = currentBackLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !front.isEmpty && !back.isEmpty {
                cards.append(LearnFlashcard(front: front, back: back))
            }
            currentFrontLines.removeAll()
            currentBackLines.removeAll()
            state = 0
        }

        func normalizeCardLine(_ raw: String) -> String {
            var line = raw
                .replacingOccurrences(of: "**", with: "")
                .replacingOccurrences(of: "__", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("#") {
                let hashes = line.prefix(while: { $0 == "#" }).count
                line = String(line.dropFirst(hashes)).trimmingCharacters(in: .whitespaces)
            }
            for prefix in ["- ", "* ", "+ ", "• ", "· ", "> "] {
                if line.hasPrefix(prefix) {
                    line = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                    break
                }
            }
            // Strip optional leading numbered list prefix such as "1. ", "1) ", or "1、"
            var idx = line.startIndex
            var digits = 0
            while idx < line.endIndex, line[idx].isASCII, line[idx].isNumber {
                idx = line.index(after: idx)
                digits += 1
            }
            if digits > 0 && digits <= 3 && idx < line.endIndex {
                let ch = line[idx]
                let next = line.index(after: idx)
                if ch == "、" && next < line.endIndex {
                    line = String(line[next...]).trimmingCharacters(in: .whitespaces)
                } else if (ch == "." || ch == ")") && next < line.endIndex && line[next] == " " {
                    line = String(line[line.index(after: next)...]).trimmingCharacters(in: .whitespaces)
                }
            }
            return line
        }

        let frontPrefixes = ["q", "question", "front", "问", "问题", "正面", "正面问题", "题目", "考点"]
        let backPrefixes = ["a", "answer", "back", "答", "答案", "背面", "背面答案", "解析", "解答"]

        func matchLabel(_ line: String, prefixes: [String]) -> (matched: Bool, body: String) {
            // Support bracketed labels like 【正面】xxx or [Q1] xxx
            if (line.hasPrefix("【") || line.hasPrefix("[")) {
                let closeChar: Character = line.hasPrefix("【") ? "】" : "]"
                if let closeIdx = line.firstIndex(of: closeChar) {
                    let inside = String(line[line.index(after: line.startIndex)..<closeIdx])
                        .filter { !($0.isASCII && $0.isNumber) && !$0.isWhitespace }
                        .lowercased()
                    if prefixes.contains(inside) {
                        var rest = String(line[line.index(after: closeIdx)...]).trimmingCharacters(in: .whitespaces)
                        if rest.hasPrefix(":") || rest.hasPrefix("：") {
                            rest = String(rest.dropFirst()).trimmingCharacters(in: .whitespaces)
                        }
                        return (true, rest)
                    }
                }
            }

            // Support colon labels ("Q: xxx", "正面问题：xxx") or "Q1. xxx"
            if let colonIdx = line.firstIndex(where: { $0 == ":" || $0 == "：" }) {
                let rawLabel = String(line[..<colonIdx]).trimmingCharacters(in: .whitespaces)
                let cleanedLabel = rawLabel
                    .filter { !($0.isASCII && $0.isNumber) && !$0.isWhitespace && $0 != "【" && $0 != "】" && $0 != "[" && $0 != "]" }
                    .lowercased()
                let lowerLine = line.lowercased()
                let matched = prefixes.contains(where: { prefix in
                    cleanedLabel == prefix || lowerLine.hasPrefix(prefix + ":") || lowerLine.hasPrefix(prefix + "：")
                })
                if matched {
                    let body = String(line[line.index(after: colonIdx)...])
                        .replacingOccurrences(of: "**", with: "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    return (true, body)
                }
            }

            // Support "Q1. xxx" / "A1. xxx"
            if let sepIdx = line.firstIndex(where: { $0 == "." || $0 == "、" }) {
                let rawLabel = String(line[..<sepIdx]).trimmingCharacters(in: .whitespaces)
                let cleanedLabel = rawLabel.filter { !($0.isASCII && $0.isNumber) && !$0.isWhitespace }.lowercased()
                if prefixes.contains(cleanedLabel) && rawLabel.count <= 8 {
                    let body = String(line[line.index(after: sepIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    return (true, body)
                }
            }

            return (false, "")
        }

        for raw in lines {
            let line = normalizeCardLine(raw)
            if line.isEmpty {
                if state == 2 && !currentBackLines.isEmpty {
                    flushCardIfReady()
                }
                continue
            }
            if line == "---" || line == "***" || line == "___" {
                if state == 2 { flushCardIfReady() }
                continue
            }

            let frontHit = matchLabel(line, prefixes: frontPrefixes)
            if frontHit.matched {
                if state == 2 { flushCardIfReady() }
                else {
                    currentFrontLines.removeAll()
                    currentBackLines.removeAll()
                }
                state = 1
                if !frontHit.body.isEmpty {
                    // Handle single-line "正面：xxx / 背面：yyy"
                    if let splitRange = frontHit.body.range(of: "背面：") ?? frontHit.body.range(of: "背面:") ?? frontHit.body.range(of: "A:") ?? frontHit.body.range(of: "A：") {
                        let f = String(frontHit.body[..<splitRange.lowerBound]).trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "/|｜;；")))
                        let b = String(frontHit.body[splitRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !f.isEmpty { currentFrontLines.append(f) }
                        if !b.isEmpty {
                            currentBackLines.append(b)
                            state = 2
                        }
                    } else {
                        currentFrontLines.append(frontHit.body)
                    }
                }
                continue
            }

            let backHit = matchLabel(line, prefixes: backPrefixes)
            if backHit.matched && (state == 1 || !currentFrontLines.isEmpty) {
                state = 2
                if !backHit.body.isEmpty {
                    currentBackLines.append(backHit.body)
                }
                continue
            }

            // Multiline continuation for front or back
            if state == 1 {
                currentFrontLines.append(line)
            } else if state == 2 {
                currentBackLines.append(line)
            }
        }
        flushCardIfReady()
        return cards
    }
}

// MARK: - Folder & Draft

struct Folder: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var icon: String = "folder"
    var createdAt: Date = Date()

    init(id: UUID = UUID(), name: String, icon: String = "folder", createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.icon = icon
        self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "未命名文件夹"
        icon = try c.decodeIfPresent(String.self, forKey: .icon) ?? "folder"
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }
}

struct Draft: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var folderId: UUID?
    var kind: DraftKind = .infinite
    var title: String = "未命名"
    var isFavorite: Bool = false
    var deletedAt: Date? = nil // Non-nil means in Trash (废纸篓)

    var canvasTheme: CanvasTheme = .eyeCareGreen
    var paperStyle: PaperStyle = .blank
    var sizePreset: CanvasSizePreset = .infinite
    var canvasWidth: Double = 3200
    var canvasHeight: Double = 3200

    // Infinite / Vertical canvas objects
    var textItems: [CanvasTextItem] = []
    var imageItems: [CanvasImageItem] = []
    var fileCardItems: [CanvasFileCardItem] = []
    var tapeItems: [CanvasTapeItem] = []
    var shapeItems: [CanvasShapeItem] = []
    var tableItems: [CanvasTableItem] = []
    var stickerItems: [CanvasStickerItem] = []
    var webCardItems: [CanvasWebCardItem] = []
    var formulaItems: [CanvasFormulaItem] = []
    var mindMaps: [MindMapCanvasItem] = []
    var bookmarks: [DraftBookmark] = []
    var recordings: [AudioRecordingItem] = []

    // Paged / PDF fields
    var pdfFileName: String? = nil
    var pages: [DraftPage] = []
    var lastPageIndex: Int = 0

    // Rich Text Document fields
    var documentMarkdown: String = ""

    // Last saved viewport state (Task 1: restore exact position & zoom on reopen)
    var lastViewportCenterX: Double? = nil
    var lastViewportCenterY: Double? = nil
    var lastZoomScale: Double? = nil

    var recognizedText: String = ""
    /// Extracted PDF full-text index stored separately so per-page handwriting OCR never wipes PDF searchability.
    var pdfExtractedText: String = ""
    var aiChatHistory: [AIMessage] = []
    var doubaoChatHistory: [AIMessage] = []
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "未命名" : trimmed
    }

    var isTrashed: Bool { deletedAt != nil }

    func matchesSearchQuery(_ rawQuery: String) -> Bool {
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return true }
        if title.localizedCaseInsensitiveContains(q) { return true }
        return searchSnippet(matching: q) != nil
    }

    /// Lightweight searchable text excerpt showing why a draft matched a Home Gallery search query (covers all 13 canvas & doc object types).
    func searchSnippet(matching query: String) -> (source: String, excerpt: String)? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return nil }
        func makeExcerpt(from text: String, source: String) -> (String, String)? {
            guard !text.isEmpty,
                  let range = text.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) else { return nil }
            let start = text.index(range.lowerBound, offsetBy: -18, limitedBy: text.startIndex) ?? text.startIndex
            let end = text.index(range.upperBound, offsetBy: 34, limitedBy: text.endIndex) ?? text.endIndex
            let clean = String(text[start..<end])
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\r", with: " ")
                .trimmingCharacters(in: .whitespaces)
            let prefix = start > text.startIndex ? "…" : ""
            let suffix = end < text.endIndex ? "…" : ""
            return (source, "\(prefix)\(clean)\(suffix)")
        }
        if let hit = makeExcerpt(from: documentMarkdown, source: "正文") { return hit }
        if let hit = makeExcerpt(from: recognizedText, source: "手写") { return hit }
        if let hit = makeExcerpt(from: pdfExtractedText, source: "PDF") { return hit }
        for item in textItems {
            if let ct = item.cardTitle, let hit = makeExcerpt(from: ct, source: "卡片") { return hit }
            if let hit = makeExcerpt(from: item.text, source: "文本") { return hit }
        }
        func findMindMap(_ node: MindMapNode) -> String? {
            if node.title.localizedCaseInsensitiveContains(q) { return node.title }
            for child in node.children {
                if let found = findMindMap(child) { return found }
            }
            return nil
        }
        for map in mindMaps {
            if let found = findMindMap(map.root) {
                return ("导图", found)
            }
        }
        for tbl in tableItems {
            if let hit = makeExcerpt(from: tbl.title, source: "表格") { return hit }
            for row in tbl.rows {
                for cell in row {
                    if let hit = makeExcerpt(from: cell, source: "表格") { return hit }
                }
            }
        }
        for f in formulaItems {
            if let hit = makeExcerpt(from: f.caption, source: "公式") { return hit }
            if let hit = makeExcerpt(from: f.formula, source: "公式") { return hit }
        }
        for s in shapeItems {
            if let hit = makeExcerpt(from: s.label, source: "图形") { return hit }
        }
        for t in tapeItems {
            if let hit = makeExcerpt(from: t.label, source: "胶带") { return hit }
        }
        for fc in fileCardItems {
            if let hit = makeExcerpt(from: fc.displayName, source: "附件") { return hit }
        }
        for wc in webCardItems {
            if let hit = makeExcerpt(from: wc.title, source: "网页") { return hit }
            if let hit = makeExcerpt(from: wc.urlString, source: "网页") { return hit }
        }
        for st in stickerItems {
            if let hit = makeExcerpt(from: st.text, source: "贴纸") { return hit }
        }
        for bm in bookmarks {
            if let hit = makeExcerpt(from: bm.title, source: "书签") { return hit }
        }
        for rec in recordings {
            if let hit = makeExcerpt(from: rec.title, source: "录音") { return hit }
        }
        return nil
    }

    /// Shifts every canvas object & saved view/bookmark when an infinite canvas dynamically expands left or upward.
    mutating func shiftAllCanvasContent(dx: Double, dy: Double) {
        guard dx != 0 || dy != 0 else { return }
        for i in textItems.indices { textItems[i].x += dx; textItems[i].y += dy }
        for i in imageItems.indices { imageItems[i].x += dx; imageItems[i].y += dy }
        for i in fileCardItems.indices { fileCardItems[i].x += dx; fileCardItems[i].y += dy }
        for i in tapeItems.indices { tapeItems[i].x += dx; tapeItems[i].y += dy }
        for i in shapeItems.indices { shapeItems[i].x += dx; shapeItems[i].y += dy }
        for i in tableItems.indices { tableItems[i].x += dx; tableItems[i].y += dy }
        for i in stickerItems.indices { stickerItems[i].x += dx; stickerItems[i].y += dy }
        for i in webCardItems.indices { webCardItems[i].x += dx; webCardItems[i].y += dy }
        for i in formulaItems.indices { formulaItems[i].x += dx; formulaItems[i].y += dy }
        for i in mindMaps.indices { mindMaps[i].x += dx; mindMaps[i].y += dy }
        for i in bookmarks.indices {
            bookmarks[i].pinX += dx
            bookmarks[i].pinY += dy
            let s = max(0.1, bookmarks[i].zoomScale)
            bookmarks[i].offsetX += dx * s
            bookmarks[i].offsetY += dy * s
        }
        if let vx = lastViewportCenterX {
            lastViewportCenterX = vx + dx
        }
        if let vy = lastViewportCenterY {
            lastViewportCenterY = vy + dy
        }
    }

    init(
        id: UUID = UUID(),
        folderId: UUID? = nil,
        kind: DraftKind = .infinite,
        title: String = "未命名",
        isFavorite: Bool = false,
        deletedAt: Date? = nil,
        canvasTheme: CanvasTheme = .eyeCareGreen,
        paperStyle: PaperStyle = .blank,
        sizePreset: CanvasSizePreset = .infinite,
        canvasWidth: Double = 3200,
        canvasHeight: Double = 3200,
        textItems: [CanvasTextItem] = [],
        imageItems: [CanvasImageItem] = [],
        fileCardItems: [CanvasFileCardItem] = [],
        tapeItems: [CanvasTapeItem] = [],
        shapeItems: [CanvasShapeItem] = [],
        tableItems: [CanvasTableItem] = [],
        stickerItems: [CanvasStickerItem] = [],
        webCardItems: [CanvasWebCardItem] = [],
        formulaItems: [CanvasFormulaItem] = [],
        mindMaps: [MindMapCanvasItem] = [],
        bookmarks: [DraftBookmark] = [],
        recordings: [AudioRecordingItem] = [],
        pdfFileName: String? = nil,
        pages: [DraftPage] = [],
        lastPageIndex: Int = 0,
        documentMarkdown: String = "",
        lastViewportCenterX: Double? = nil,
        lastViewportCenterY: Double? = nil,
        lastZoomScale: Double? = nil,
        recognizedText: String = "",
        pdfExtractedText: String = "",
        aiChatHistory: [AIMessage] = [],
        doubaoChatHistory: [AIMessage] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.folderId = folderId
        self.kind = kind
        self.title = title
        self.isFavorite = isFavorite
        self.deletedAt = deletedAt
        self.canvasTheme = canvasTheme
        self.paperStyle = paperStyle
        self.sizePreset = sizePreset
        self.canvasWidth = canvasWidth
        self.canvasHeight = canvasHeight
        self.textItems = textItems
        self.imageItems = imageItems
        self.fileCardItems = fileCardItems
        self.tapeItems = tapeItems
        self.shapeItems = shapeItems
        self.tableItems = tableItems
        self.stickerItems = stickerItems
        self.webCardItems = webCardItems
        self.formulaItems = formulaItems
        self.mindMaps = mindMaps
        self.bookmarks = bookmarks
        self.recordings = recordings
        self.pdfFileName = pdfFileName
        self.pages = pages
        self.lastPageIndex = max(0, lastPageIndex)
        self.documentMarkdown = documentMarkdown
        self.lastViewportCenterX = lastViewportCenterX
        self.lastViewportCenterY = lastViewportCenterY
        self.lastZoomScale = lastZoomScale
        self.recognizedText = recognizedText
        self.pdfExtractedText = pdfExtractedText
        self.aiChatHistory = aiChatHistory
        self.doubaoChatHistory = doubaoChatHistory
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        folderId = try? c.decodeIfPresent(UUID.self, forKey: .folderId)
        kind = (try? c.decodeIfPresent(DraftKind.self, forKey: .kind)) ?? .infinite
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? "未命名"
        isFavorite = (try? c.decodeIfPresent(Bool.self, forKey: .isFavorite)) ?? false
        deletedAt = try? c.decodeIfPresent(Date.self, forKey: .deletedAt)
        canvasTheme = (try? c.decodeIfPresent(CanvasTheme.self, forKey: .canvasTheme)) ?? .eyeCareGreen
        paperStyle = (try? c.decodeIfPresent(PaperStyle.self, forKey: .paperStyle)) ?? .blank
        sizePreset = (try? c.decodeIfPresent(CanvasSizePreset.self, forKey: .sizePreset)) ?? (kind == .vertical ? .verticalInfinite : .infinite)
        canvasWidth = (try? c.decodeIfPresent(Double.self, forKey: .canvasWidth)) ?? 3200
        canvasHeight = (try? c.decodeIfPresent(Double.self, forKey: .canvasHeight)) ?? 3200
        textItems = c.decodeLossyArray(forKey: .textItems)
        imageItems = c.decodeLossyArray(forKey: .imageItems)
        fileCardItems = c.decodeLossyArray(forKey: .fileCardItems)
        tapeItems = c.decodeLossyArray(forKey: .tapeItems)
        shapeItems = c.decodeLossyArray(forKey: .shapeItems)
        tableItems = c.decodeLossyArray(forKey: .tableItems)
        stickerItems = c.decodeLossyArray(forKey: .stickerItems)
        webCardItems = c.decodeLossyArray(forKey: .webCardItems)
        formulaItems = c.decodeLossyArray(forKey: .formulaItems)
        mindMaps = c.decodeLossyArray(forKey: .mindMaps)
        bookmarks = c.decodeLossyArray(forKey: .bookmarks)
        recordings = c.decodeLossyArray(forKey: .recordings)
        pdfFileName = try? c.decodeIfPresent(String.self, forKey: .pdfFileName)
        pages = c.decodeLossyArray(forKey: .pages)
        lastPageIndex = max(0, (try? c.decodeIfPresent(Int.self, forKey: .lastPageIndex)) ?? 0)
        documentMarkdown = (try? c.decodeIfPresent(String.self, forKey: .documentMarkdown)) ?? ""
        lastViewportCenterX = try? c.decodeIfPresent(Double.self, forKey: .lastViewportCenterX)
        lastViewportCenterY = try? c.decodeIfPresent(Double.self, forKey: .lastViewportCenterY)
        lastZoomScale = try? c.decodeIfPresent(Double.self, forKey: .lastZoomScale)
        recognizedText = (try? c.decodeIfPresent(String.self, forKey: .recognizedText)) ?? ""
        pdfExtractedText = (try? c.decodeIfPresent(String.self, forKey: .pdfExtractedText)) ?? ""
        aiChatHistory = c.decodeLossyArray(forKey: .aiChatHistory)
        doubaoChatHistory = c.decodeLossyArray(forKey: .doubaoChatHistory)
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? Date()
        updatedAt = (try? c.decodeIfPresent(Date.self, forKey: .updatedAt)) ?? Date()
    }
}

// MARK: - Prodrafts Preference Enums

enum AppAppearanceMode: String, Codable, CaseIterable, Identifiable {
    case auto = "自动"
    case light = "浅色"
    case dark = "深色"
    var id: String { rawValue }

    var colorScheme: ColorScheme? {
        switch self {
        case .auto: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum PenBoxVisualStyle: String, Codable, CaseIterable, Identifiable {
    case realistic = "写实"
    case icon = "图标"
    var id: String { rawValue }
}

enum ToolbarCornerStyle: String, Codable, CaseIterable, Identifiable {
    case capsule = "半圆"
    case rounded = "圆角"
    var id: String { rawValue }
}

enum LiquidGlassQualityMode: String, Codable, CaseIterable, Identifiable {
    case clearOptical = "高透折射"
    case balanced = "标准液态"
    case frostedSoft = "柔和磨砂"
    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .clearOptical: return "高透光学折射，画布色彩直接穿透变形"
        case .balanced: return "折射清晰度与文字可读性均衡（推荐）"
        case .frostedSoft: return "更高磨砂柔焦，强光与密集笔记下更护眼"
        }
    }
}

enum PerformanceProfileMode: String, CaseIterable, Identifiable, Codable {
    case balanced = "智能平衡"
    case highPerformance = "极致画质"
    case eco = "长续航冷静"

    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .balanced: return "针对 iPad Air M3 60Hz 优化，兼顾锐利显示与温控续航"
        case .highPerformance: return "更高缩放倍率清晰度与完整光学特效，耗电略高"
        case .eco: return "降低 GPU 折射与光效负载，显著减少机身发热与掉电"
        }
    }
}

enum UndoGestureMode: String, Codable, CaseIterable, Identifiable {
    case doubleTap = "双击"
    case off = "关闭"
    var id: String { rawValue }
}

enum CanvasScrollSensitivity: String, Codable, CaseIterable, Identifiable {
    case slow = "慢"
    case medium = "适中"
    case fast = "快"
    var id: String { rawValue }
}

enum ScribbleEraseMode: String, Codable, CaseIterable, Identifiable {
    case hold = "按住"
    case auto = "自动"
    case off = "关闭"
    var id: String { rawValue }
}

enum HandwritingFontChoice: String, Codable, CaseIterable, Identifiable {
    case classic = "经典手写"
    case rounded = "圆体"
    case serif = "宋体衬线"
    case mono = "等宽字体"
    var id: String { rawValue }

    var fontDesign: Font.Design {
        switch self {
        case .classic: return .default
        case .rounded: return .rounded
        case .serif: return .serif
        case .mono: return .monospaced
        }
    }
}

enum ScanLayoutDirection: String, Codable, CaseIterable, Identifiable {
    case horizontal = "水平"
    case vertical = "竖直"
    var id: String { rawValue }
}

/// Three-tier stylus input mode: native Apple Pencil, third-party capacitive/active stylus with software palm rejection, or free finger+pen writing.
enum StylusInputMode: String, Codable, CaseIterable, Identifiable {
    case applePencilOnly = "Apple Pencil 专属"
    case thirdPartyStylus = "第三方触控笔防误触"
    case fingerAndStylus = "自由手写"
    var id: String { rawValue }

    var shortTitle: String {
        switch self {
        case .applePencilOnly: return "Apple Pencil"
        case .thirdPartyStylus: return "第三方笔"
        case .fingerAndStylus: return "自由手写"
        }
    }

    var subtitle: String {
        switch self {
        case .applePencilOnly: return "硬件级防误触，仅 Apple Pencil 落笔，单指即可自由平移画布"
        case .thirdPartyStylus: return "兼容第三方主动/电容笔，软件过滤手掌误触，双指平移与缩放"
        case .fingerAndStylus: return "手指与任意触控笔均可直接书写，双指平移与缩放"
        }
    }

    var systemImage: String {
        switch self {
        case .applePencilOnly: return "applepencil.gen2"
        case .thirdPartyStylus: return "pencil.and.outline"
        case .fingerAndStylus: return "hand.draw"
        }
    }
}

enum AIAssistantMode: String, Codable, CaseIterable, Identifiable {
    case api = "API 助手"
    case doubaoWeb = "网页豆包"
    var id: String { rawValue }
}

enum AIPanelLayoutMode: String, Codable, CaseIterable, Identifiable {
    case floating = "悬浮窗"
    case sideDock = "右侧分屏"
    case widescreen = "宽屏大视图"

    var id: String { rawValue }

    var next: AIPanelLayoutMode {
        switch self {
        case .floating: return .sideDock
        case .sideDock: return .widescreen
        case .widescreen: return .floating
        }
    }

    var systemImage: String {
        switch self {
        case .floating: return "rectangle.righthalf.inset.filled"
        case .sideDock: return "arrow.up.left.and.arrow.down.right"
        case .widescreen: return "rectangle.compress.vertical"
        }
    }

    var nextHelpText: String {
        switch self {
        case .floating: return "切换为右侧分屏（边写笔记边用 AI，不遮挡工具栏）"
        case .sideDock: return "展开宽屏大视图（适合桌面版与扫码）"
        case .widescreen: return "还原常规悬浮窗"
        }
    }
}

enum AIReplyStyle: String, Codable, CaseIterable, Identifiable {
    case standard = "默认"
    case concise = "简洁重点"
    case deep = "深入分析"
    case socratic = "引导讲解"
    var id: String { rawValue }

    var systemInstruction: String {
        switch self {
        case .standard: return "回答简洁突出重点，必要时展开分析。"
        case .concise: return "请尽量精炼，优先用短句和项目符号直接给出核心结论。"
        case .deep: return "请进行系统深入的剖析，给出原理、推导步骤与延伸案例。"
        case .socratic: return "请采用循循善诱的启发式教学方式，分步引导理解而非只丢答案。"
        }
    }
}

enum LassoReferenceMode: String, Codable, CaseIterable, Identifiable {
    case selectionImage = "选区图片"
    case ocrText = "识别文字"
    var id: String { rawValue }
}

enum MindMapConnectorStyle: String, Codable, CaseIterable, Identifiable {
    case curved = "曲线"
    case orthogonal = "折线"
    case straight = "直线"
    var id: String { rawValue }
}

enum MindMapNewNodeStyle: String, Codable, CaseIterable, Identifiable {
    case duplicateNode = "复制节点"
    case defaultColor = "默认样式"
    case rainbow = "彩虹配色"
    var id: String { rawValue }
}

enum MindMapDensity: String, Codable, CaseIterable, Identifiable {
    case compact = "紧凑"
    case medium = "适中"
    case spacious = "宽松"
    var id: String { rawValue }

    var verticalSpacing: CGFloat {
        switch self {
        case .compact: return 6
        case .medium: return 11
        case .spacious: return 18
        }
    }

    var horizontalSpacing: CGFloat {
        switch self {
        case .compact: return 14
        case .medium: return 22
        case .spacious: return 32
        }
    }
}

// MARK: - App Settings & Persistence Payloads

struct AppSettings: Codable, Equatable {
    // Core
    var stylusInputMode: StylusInputMode = .applePencilOnly {
        didSet {
            let expected = (stylusInputMode == .applePencilOnly)
            if pencilOnly != expected { pencilOnly = expected }
        }
    }
    var pencilOnly: Bool = true {
        didSet {
            if pencilOnly && stylusInputMode != .applePencilOnly {
                stylusInputMode = .applePencilOnly
            } else if !pencilOnly && stylusInputMode == .applePencilOnly {
                stylusInputMode = .fingerAndStylus
            }
        }
    }
    var defaultCanvasTheme: CanvasTheme = .eyeCareGreen
    var defaultPaperStyle: PaperStyle = .blank

    // 外观与显示
    var appearanceMode: AppAppearanceMode = .auto
    var showStatusBar: Bool = false
    var showPenBox: Bool = true
    var penBoxStyle: PenBoxVisualStyle = .realistic
    var toolbarCornerStyle: ToolbarCornerStyle = .capsule
    var liquidGlassStyle: LiquidGlassQualityMode = .balanced
    var glassChromaticRim: Bool = true
    var glassInteractivePhysics: Bool = true
    var glassMotionTiltHighlight: Bool = true

    // 书写与工具
    var showNativePencilBar: Bool = false
    var perfectShapeEnabled: Bool = true
    var handwritingBeautify: Bool = true
    var markerBlendMode: Bool = true
    var scribbleEraseMode: ScribbleEraseMode = .hold
    var eraserAutoDeselect: Bool = false
    var eraserMode: EraserBehaviorMode = .pixel
    var eraserWidth: Double = 26.0
    var eraserAnimationEnabled: Bool = true
    var toolConfigs: [String: ToolBrushConfig] = [
        "pen": ToolBrushConfig(colorHex: "#007AFF", width: 3.5, opacity: 1.0),
        "fountainPen": ToolBrushConfig(colorHex: "#1C1C1E", width: 4.5, opacity: 1.0),
        "pencil": ToolBrushConfig(colorHex: "#48484A", width: 5.0, opacity: 1.0),
        "highlighter": ToolBrushConfig(colorHex: "#FFCC00", width: 16.0, opacity: 0.38)
    ]
    var squeezeTempErase: Bool = false
    var handwritingFont: HandwritingFontChoice = .classic
    var smartFontSizeAlign: Bool = true
    var defaultFontSize: Double = 20

    // 手势与操作
    var undoGesture: UndoGestureMode = .doubleTap
    var presentationTouchDots: Bool = false
    var lockScaleRatio: Bool = true
    var scrollSensitivity: CanvasScrollSensitivity = .fast
    var keepScreenAwake: Bool = false
    var showZoomBadge: Bool = true

    // 编辑与媒体
    var autoAlignSnap: Bool = true
    var showAlignmentGuides: Bool = false
    var mediaRoundedCorners: Bool = true
    var compressImagesInfinite: Bool = true
    var compressImagesNotes: Bool = true
    var gifPauseByDefault: Bool = true
    var scanLayoutDirection: ScanLayoutDirection = .horizontal
    var askImportLayoutDirection: Bool = true
    var defaultPDFImportAsCanvas: Bool = true

    // AI 设置
    var aiBaseURL: String = "https://api.openai.com/v1"
    var aiAPIKey: String = ""
    var aiModel: String = "gpt-4o-mini"
    var aiReplyStyle: AIReplyStyle = .standard
    var aiLassoReferenceMode: LassoReferenceMode = .selectionImage
    var aiOutlineMaxDepth: Int = 3
    var aiDisabledActions: [String] = []
    var preferredAIMode: AIAssistantMode = .api
    var aiStreamingEnabled: Bool = true
    var aiVisionEnabled: Bool = true
    var aiDefaultLayoutMode: AIPanelLayoutMode = .floating
    var aiSideDockWidth: Double = 420
    var favoriteInkColors: [String] = ["#1C1C1E", "#007AFF", "#FF3B30", "#34C759"]
    var recentCustomPenColors: [String] = []
    var favoritePenPresets: [SavedPenPreset] = []
    var lastSelectedCanvasPresetRaw: String = CanvasSizePreset.infinite.rawValue
    var doubaoCustomPrompt: String = AppSettings.defaultDoubaoAdaptationPrompt
    var doubaoUseDesktopUA: Bool = false
    var doubaoNativeUIMode: Bool = true

    static let defaultDoubaoAdaptationPrompt: String = """
你现在作为 iPad 笔记软件 InkNote 的结构化数学与学科学习引擎，请严格按以下格式输出，InkNote 会自动把你的回复渲染为彩色可视化学习卡片与矢量公式：
1. 省去寒暄客套，按内容选用以下标准二级标题分块（每个 `## 标题` 独占一行）：
   - `## 题目识别` 或 `## 核心概念`
   - `## 思路拆解`
   - `## 关键步骤`（内部严格用 `1. ` `2. ` `3. ` 编号分步，每步的关键推导式单独换行用 `$$...$$` 展示）
   - `## 核心公式`
   - `## 最终结论`（把最终答案用独立 `$$...$$` 清晰写出）
   - `## 易错提醒`
2. 数学/物理/化学公式铁律（极其重要）：
   - 凡涉及变量、幂次、下标、分数、积分、根号、函数、区间（哪怕简单的 `$x^{2}$`、`$f(x)$`、`$[1, 2]$`），必须 100% 用标准 LaTeX `$...$` 包裹，严禁裸写纯文本如 `x2`；
   - 所有分数必须使用标准 `\\frac{分子}{分母}`（例如 `$\\frac{7}{3}$`、`$\\frac{1}{3}x^{3}$`），定积分必须使用 `\\int_{下限}^{上限}`，根号必须使用 `\\sqrt{...}`；
   - 独立算式与多步等式推导一律使用 `$$...$$` 独占一行（多行对齐可用 `\\begin{aligned} ... \\end{aligned}`），不要在 `$...$` 外层再套 `**...**`；
3. 需要对比概念时，直接输出标准 Markdown 表格（`| 维度 | 对象A | 对象B |`）；
4. 要求「思维导图」时，仅输出 `# 核心主题` / `## 一级分支` / `- 要点` 纯层级大纲；
5. 要求「复习闪卡」时，严格逐组输出 `Q: 问题` 换行 `A: 简洁答案`。
"""

    // 思维导图和流程图
    var mindMapConnectorStyle: MindMapConnectorStyle = .curved
    var mindMapNewNodeStyle: MindMapNewNodeStyle = .duplicateNode
    var mindMapDensity: MindMapDensity = .medium
    var mindMapShowConnectors: Bool = true

    // 手写识别与搜索
    var ocrInfiniteEnabled: Bool = false
    var ocrNotesEnabled: Bool = true

    // 其他辅助工具 & 素材收藏
    var showRulerTool: Bool = false
    var enablePPTView: Bool = true
    var customStickers: [CustomStickerPreset] = []
    var favoritePaperStyles: [PaperStyle] = [.blank, .lined, .cornell, .coordinate]

    // iPad Air M3 性能温控与诊断日志
    var performanceProfile: PerformanceProfileMode = .balanced
    var autoThermalThrottle: Bool = true
    var diagnosticsHitchMonitor: Bool = true
    var diagnosticsVerboseLogging: Bool = false

    // Legacy compatibility aliases
    var twoFingerUndo: Bool {
        get { undoGesture == .doubleTap }
        set { undoGesture = newValue ? .doubleTap : .off }
    }
    var autoOCR: Bool {
        get { ocrInfiniteEnabled || ocrNotesEnabled }
        set { ocrNotesEnabled = newValue }
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        let decodedPencilOnly = (try? c.decodeIfPresent(Bool.self, forKey: .pencilOnly)) ?? d.pencilOnly
        let decodedStylusMode = try? c.decodeIfPresent(StylusInputMode.self, forKey: .stylusInputMode)
        if let mode = decodedStylusMode {
            stylusInputMode = mode
            pencilOnly = (mode == .applePencilOnly)
        } else {
            pencilOnly = decodedPencilOnly
            stylusInputMode = decodedPencilOnly ? .applePencilOnly : .fingerAndStylus
        }
        defaultCanvasTheme = (try? c.decodeIfPresent(CanvasTheme.self, forKey: .defaultCanvasTheme)) ?? d.defaultCanvasTheme
        defaultPaperStyle = (try? c.decodeIfPresent(PaperStyle.self, forKey: .defaultPaperStyle)) ?? d.defaultPaperStyle
        appearanceMode = (try? c.decodeIfPresent(AppAppearanceMode.self, forKey: .appearanceMode)) ?? d.appearanceMode
        showStatusBar = (try? c.decodeIfPresent(Bool.self, forKey: .showStatusBar)) ?? d.showStatusBar
        showPenBox = (try? c.decodeIfPresent(Bool.self, forKey: .showPenBox)) ?? d.showPenBox
        penBoxStyle = (try? c.decodeIfPresent(PenBoxVisualStyle.self, forKey: .penBoxStyle)) ?? d.penBoxStyle
        toolbarCornerStyle = (try? c.decodeIfPresent(ToolbarCornerStyle.self, forKey: .toolbarCornerStyle)) ?? d.toolbarCornerStyle
        liquidGlassStyle = (try? c.decodeIfPresent(LiquidGlassQualityMode.self, forKey: .liquidGlassStyle)) ?? d.liquidGlassStyle
        glassChromaticRim = (try? c.decodeIfPresent(Bool.self, forKey: .glassChromaticRim)) ?? d.glassChromaticRim
        glassInteractivePhysics = (try? c.decodeIfPresent(Bool.self, forKey: .glassInteractivePhysics)) ?? d.glassInteractivePhysics
        glassMotionTiltHighlight = (try? c.decodeIfPresent(Bool.self, forKey: .glassMotionTiltHighlight)) ?? d.glassMotionTiltHighlight
        showNativePencilBar = (try? c.decodeIfPresent(Bool.self, forKey: .showNativePencilBar)) ?? d.showNativePencilBar
        perfectShapeEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .perfectShapeEnabled)) ?? d.perfectShapeEnabled
        handwritingBeautify = (try? c.decodeIfPresent(Bool.self, forKey: .handwritingBeautify)) ?? d.handwritingBeautify
        markerBlendMode = (try? c.decodeIfPresent(Bool.self, forKey: .markerBlendMode)) ?? d.markerBlendMode
        scribbleEraseMode = (try? c.decodeIfPresent(ScribbleEraseMode.self, forKey: .scribbleEraseMode)) ?? d.scribbleEraseMode
        eraserAutoDeselect = (try? c.decodeIfPresent(Bool.self, forKey: .eraserAutoDeselect)) ?? d.eraserAutoDeselect
        eraserMode = (try? c.decodeIfPresent(EraserBehaviorMode.self, forKey: .eraserMode)) ?? d.eraserMode
        eraserWidth = (try? c.decodeIfPresent(Double.self, forKey: .eraserWidth)) ?? d.eraserWidth
        eraserAnimationEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .eraserAnimationEnabled)) ?? d.eraserAnimationEnabled
        if let decodedTools = try? c.decodeIfPresent([String: ToolBrushConfig].self, forKey: .toolConfigs) {
            toolConfigs = d.toolConfigs.merging(decodedTools) { _, new in new }
        } else {
            toolConfigs = d.toolConfigs
        }
        squeezeTempErase = (try? c.decodeIfPresent(Bool.self, forKey: .squeezeTempErase)) ?? d.squeezeTempErase
        handwritingFont = (try? c.decodeIfPresent(HandwritingFontChoice.self, forKey: .handwritingFont)) ?? d.handwritingFont
        smartFontSizeAlign = (try? c.decodeIfPresent(Bool.self, forKey: .smartFontSizeAlign)) ?? d.smartFontSizeAlign
        defaultFontSize = (try? c.decodeIfPresent(Double.self, forKey: .defaultFontSize)) ?? d.defaultFontSize
        undoGesture = (try? c.decodeIfPresent(UndoGestureMode.self, forKey: .undoGesture)) ?? d.undoGesture
        presentationTouchDots = (try? c.decodeIfPresent(Bool.self, forKey: .presentationTouchDots)) ?? d.presentationTouchDots
        lockScaleRatio = (try? c.decodeIfPresent(Bool.self, forKey: .lockScaleRatio)) ?? d.lockScaleRatio
        scrollSensitivity = (try? c.decodeIfPresent(CanvasScrollSensitivity.self, forKey: .scrollSensitivity)) ?? d.scrollSensitivity
        keepScreenAwake = (try? c.decodeIfPresent(Bool.self, forKey: .keepScreenAwake)) ?? d.keepScreenAwake
        showZoomBadge = (try? c.decodeIfPresent(Bool.self, forKey: .showZoomBadge)) ?? d.showZoomBadge
        autoAlignSnap = (try? c.decodeIfPresent(Bool.self, forKey: .autoAlignSnap)) ?? d.autoAlignSnap
        showAlignmentGuides = (try? c.decodeIfPresent(Bool.self, forKey: .showAlignmentGuides)) ?? d.showAlignmentGuides
        mediaRoundedCorners = (try? c.decodeIfPresent(Bool.self, forKey: .mediaRoundedCorners)) ?? d.mediaRoundedCorners
        compressImagesInfinite = (try? c.decodeIfPresent(Bool.self, forKey: .compressImagesInfinite)) ?? d.compressImagesInfinite
        compressImagesNotes = (try? c.decodeIfPresent(Bool.self, forKey: .compressImagesNotes)) ?? d.compressImagesNotes
        gifPauseByDefault = (try? c.decodeIfPresent(Bool.self, forKey: .gifPauseByDefault)) ?? d.gifPauseByDefault
        scanLayoutDirection = (try? c.decodeIfPresent(ScanLayoutDirection.self, forKey: .scanLayoutDirection)) ?? d.scanLayoutDirection
        askImportLayoutDirection = (try? c.decodeIfPresent(Bool.self, forKey: .askImportLayoutDirection)) ?? d.askImportLayoutDirection
        defaultPDFImportAsCanvas = (try? c.decodeIfPresent(Bool.self, forKey: .defaultPDFImportAsCanvas)) ?? d.defaultPDFImportAsCanvas
        aiBaseURL = (try? c.decodeIfPresent(String.self, forKey: .aiBaseURL)) ?? d.aiBaseURL
        aiAPIKey = (try? c.decodeIfPresent(String.self, forKey: .aiAPIKey)) ?? d.aiAPIKey
        aiModel = (try? c.decodeIfPresent(String.self, forKey: .aiModel)) ?? d.aiModel
        aiReplyStyle = (try? c.decodeIfPresent(AIReplyStyle.self, forKey: .aiReplyStyle)) ?? d.aiReplyStyle
        aiLassoReferenceMode = (try? c.decodeIfPresent(LassoReferenceMode.self, forKey: .aiLassoReferenceMode)) ?? d.aiLassoReferenceMode
        aiOutlineMaxDepth = (try? c.decodeIfPresent(Int.self, forKey: .aiOutlineMaxDepth)) ?? d.aiOutlineMaxDepth
        aiDisabledActions = (try? c.decodeIfPresent([String].self, forKey: .aiDisabledActions)) ?? d.aiDisabledActions
        preferredAIMode = (try? c.decodeIfPresent(AIAssistantMode.self, forKey: .preferredAIMode)) ?? d.preferredAIMode
        aiStreamingEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .aiStreamingEnabled)) ?? d.aiStreamingEnabled
        aiVisionEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .aiVisionEnabled)) ?? d.aiVisionEnabled
        aiDefaultLayoutMode = (try? c.decodeIfPresent(AIPanelLayoutMode.self, forKey: .aiDefaultLayoutMode)) ?? d.aiDefaultLayoutMode
        aiSideDockWidth = (try? c.decodeIfPresent(Double.self, forKey: .aiSideDockWidth)) ?? d.aiSideDockWidth
        favoriteInkColors = (try? c.decodeIfPresent([String].self, forKey: .favoriteInkColors)) ?? d.favoriteInkColors
        recentCustomPenColors = (try? c.decodeIfPresent([String].self, forKey: .recentCustomPenColors)) ?? d.recentCustomPenColors
        favoritePenPresets = c.decodeLossyArray(forKey: .favoritePenPresets)
        lastSelectedCanvasPresetRaw = (try? c.decodeIfPresent(String.self, forKey: .lastSelectedCanvasPresetRaw)) ?? d.lastSelectedCanvasPresetRaw
        let decodedDoubaoPrompt = (try? c.decodeIfPresent(String.self, forKey: .doubaoCustomPrompt)) ?? d.doubaoCustomPrompt
        if decodedDoubaoPrompt.hasPrefix("你现在作为 iPad 笔记软件 InkNote 的结构化学习引擎")
            && !decodedDoubaoPrompt.contains("\\frac{分子}{分母}") {
            doubaoCustomPrompt = AppSettings.defaultDoubaoAdaptationPrompt
        } else {
            doubaoCustomPrompt = decodedDoubaoPrompt
        }
        doubaoUseDesktopUA = (try? c.decodeIfPresent(Bool.self, forKey: .doubaoUseDesktopUA)) ?? d.doubaoUseDesktopUA
        doubaoNativeUIMode = (try? c.decodeIfPresent(Bool.self, forKey: .doubaoNativeUIMode)) ?? d.doubaoNativeUIMode
        mindMapConnectorStyle = (try? c.decodeIfPresent(MindMapConnectorStyle.self, forKey: .mindMapConnectorStyle)) ?? d.mindMapConnectorStyle
        mindMapNewNodeStyle = (try? c.decodeIfPresent(MindMapNewNodeStyle.self, forKey: .mindMapNewNodeStyle)) ?? d.mindMapNewNodeStyle
        mindMapDensity = (try? c.decodeIfPresent(MindMapDensity.self, forKey: .mindMapDensity)) ?? d.mindMapDensity
        mindMapShowConnectors = (try? c.decodeIfPresent(Bool.self, forKey: .mindMapShowConnectors)) ?? d.mindMapShowConnectors
        ocrInfiniteEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .ocrInfiniteEnabled)) ?? d.ocrInfiniteEnabled
        ocrNotesEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .ocrNotesEnabled)) ?? d.ocrNotesEnabled
        showRulerTool = (try? c.decodeIfPresent(Bool.self, forKey: .showRulerTool)) ?? d.showRulerTool
        enablePPTView = (try? c.decodeIfPresent(Bool.self, forKey: .enablePPTView)) ?? d.enablePPTView
        customStickers = c.decodeLossyArray(forKey: .customStickers)
        let decodedFavPapers: [PaperStyle] = c.decodeLossyArray(forKey: .favoritePaperStyles)
        favoritePaperStyles = decodedFavPapers.isEmpty ? d.favoritePaperStyles : decodedFavPapers
        performanceProfile = (try? c.decodeIfPresent(PerformanceProfileMode.self, forKey: .performanceProfile)) ?? d.performanceProfile
        autoThermalThrottle = (try? c.decodeIfPresent(Bool.self, forKey: .autoThermalThrottle)) ?? d.autoThermalThrottle
        diagnosticsHitchMonitor = (try? c.decodeIfPresent(Bool.self, forKey: .diagnosticsHitchMonitor)) ?? d.diagnosticsHitchMonitor
        diagnosticsVerboseLogging = (try? c.decodeIfPresent(Bool.self, forKey: .diagnosticsVerboseLogging)) ?? d.diagnosticsVerboseLogging
    }
}

enum HomeTab: String, CaseIterable, Identifiable {
    case drafts
    case favorites
    case trash

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .drafts: return "草稿"
        case .favorites: return "收藏夹"
        case .trash: return "废纸篓"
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

/// User-saved favorite pen brush preset (tool + color + width + opacity) for 1-tap switching.
struct SavedPenPreset: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var name: String = ""
    var toolRaw: String
    var colorHex: String
    var width: Double
    var opacity: Double

    enum CodingKeys: String, CodingKey {
        case id, name, toolRaw, colorHex, width, opacity
    }

    init(id: UUID = UUID(), name: String = "", toolRaw: String, colorHex: String, width: Double, opacity: Double) {
        self.id = id
        self.name = name
        self.toolRaw = toolRaw
        self.colorHex = colorHex
        self.width = width
        self.opacity = opacity
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        toolRaw = (try? c.decodeIfPresent(String.self, forKey: .toolRaw)) ?? CanvasToolKind.pen.rawValue
        colorHex = (try? c.decodeIfPresent(String.self, forKey: .colorHex)) ?? "#1C1C1E"
        let w = (try? c.decodeIfPresent(Double.self, forKey: .width)) ?? 4.0
        width = w.isFinite ? max(1.0, min(48.0, w)) : 4.0
        let op = (try? c.decodeIfPresent(Double.self, forKey: .opacity)) ?? 1.0
        opacity = op.isFinite ? max(0.08, min(1.0, op)) : 1.0
    }
}

/// Lossy JSON value consumer that safely advances unkeyed container index on ANY JSON type
/// (object, array, string, number, bool, or null) to prevent infinite decode loops.
private struct AnyDecodableDrop: Decodable {
    private struct DynamicKey: CodingKey {
        var stringValue: String
        var intValue: Int?
        init?(stringValue: String) { self.stringValue = stringValue; self.intValue = nil }
        init?(intValue: Int) { self.stringValue = "\(intValue)"; self.intValue = intValue }
    }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer() {
            if single.decodeNil() { return }
            if (try? single.decode(Bool.self)) != nil { return }
            if (try? single.decode(Int64.self)) != nil { return }
            if (try? single.decode(Double.self)) != nil { return }
            if (try? single.decode(String.self)) != nil { return }
        }
        if var unkeyed = try? decoder.unkeyedContainer() {
            while !unkeyed.isAtEnd {
                let before = unkeyed.currentIndex
                _ = try? unkeyed.decode(AnyDecodableDrop.self)
                if unkeyed.currentIndex == before { break }
            }
            return
        }
        if let keyed = try? decoder.container(keyedBy: DynamicKey.self) {
            for key in keyed.allKeys {
                _ = try? keyed.decode(AnyDecodableDrop.self, forKey: key)
            }
        }
    }
}

extension KeyedDecodingContainer {
    func decodeLossyArrayWithDroppedCount<T: Decodable>(forKey key: K) -> (items: [T], dropped: Int) {
        guard var unkeyed = try? nestedUnkeyedContainer(forKey: key) else {
            return (((try? decodeIfPresent([T].self, forKey: key)) ?? []), 0)
        }
        var decoded: [T] = []
        var dropped = 0
        while !unkeyed.isAtEnd {
            let beforeIndex = unkeyed.currentIndex
            if let item = try? unkeyed.decode(T.self) {
                decoded.append(item)
            } else {
                dropped += 1
                _ = try? unkeyed.decode(AnyDecodableDrop.self)
                if unkeyed.currentIndex == beforeIndex {
                    _ = try? unkeyed.superDecoder()
                    if unkeyed.currentIndex == beforeIndex {
                        break // Hard guard against non-advancing custom decoders
                    }
                }
            }
        }
        return (decoded, dropped)
    }

    func decodeLossyArray<T: Decodable>(forKey key: K) -> [T] {
        decodeLossyArrayWithDroppedCount(forKey: key).items
    }
}

struct StoreSnapshot: Codable {
    var folders: [Folder]
    var drafts: [Draft]
    var droppedDraftCount: Int = 0

    enum CodingKeys: String, CodingKey {
        case folders, drafts
    }

    init(folders: [Folder], drafts: [Draft]) {
        self.folders = folders
        self.drafts = drafts
        self.droppedDraftCount = 0
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        folders = c.decodeLossyArray(forKey: .folders)
        let res: (items: [Draft], dropped: Int) = c.decodeLossyArrayWithDroppedCount(forKey: .drafts)
        drafts = res.items
        droppedDraftCount = res.dropped
    }
}

struct BackupPayload: Codable {
    var version: Int = 3
    var exportedAt: Date = Date()
    var folders: [Folder]
    var drafts: [Draft]
    var drawings: [String: String]
    var pageDrawings: [String: String] = [:]
    var droppedDraftCount: Int = 0

    enum CodingKeys: String, CodingKey {
        case version, exportedAt, folders, drafts, drawings, pageDrawings
    }

    init(
        version: Int = 4,
        exportedAt: Date = Date(),
        folders: [Folder],
        drafts: [Draft],
        drawings: [String: String],
        pageDrawings: [String: String] = [:]
    ) {
        self.version = version
        self.exportedAt = exportedAt
        self.folders = folders
        self.drafts = drafts
        self.drawings = drawings
        self.pageDrawings = pageDrawings
        self.droppedDraftCount = 0
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 3
        exportedAt = (try? c.decodeIfPresent(Date.self, forKey: .exportedAt)) ?? Date()
        folders = c.decodeLossyArray(forKey: .folders)
        let res: (items: [Draft], dropped: Int) = c.decodeLossyArrayWithDroppedCount(forKey: .drafts)
        drafts = res.items
        droppedDraftCount = res.dropped
        drawings = (try? c.decodeIfPresent([String: String].self, forKey: .drawings)) ?? [:]
        pageDrawings = (try? c.decodeIfPresent([String: String].self, forKey: .pageDrawings)) ?? [:]
    }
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

    func toHexString() -> String {
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        if getRed(&r, green: &g, blue: &b, alpha: &a) {
            let ri = Int(max(0, min(255, (r * 255).rounded())))
            let gi = Int(max(0, min(255, (g * 255).rounded())))
            let bi = Int(max(0, min(255, (b * 255).rounded())))
            return String(format: "#%02X%02X%02X", ri, gi, bi)
        }
        var w: CGFloat = 0
        if getWhite(&w, alpha: &a) {
            let vi = Int(max(0, min(255, (w * 255).rounded())))
            return String(format: "#%02X%02X%02X", vi, vi, vi)
        }
        if let srgb = CGColorSpace(name: CGColorSpace.sRGB),
           let converted = cgColor.converted(to: srgb, intent: .defaultIntent, options: nil),
           let comps = converted.components, comps.count >= 3 {
            let ri = Int(max(0, min(255, (comps[0] * 255).rounded())))
            let gi = Int(max(0, min(255, (comps[1] * 255).rounded())))
            let bi = Int(max(0, min(255, (comps[2] * 255).rounded())))
            return String(format: "#%02X%02X%02X", ri, gi, bi)
        }
        return "#1C1C1E"
    }
}
