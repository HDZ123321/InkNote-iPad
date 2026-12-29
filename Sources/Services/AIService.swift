import Foundation
import UIKit

enum AIQuickAction: String, CaseIterable, Identifiable {
    case translate
    case explainConcept
    case summarize
    case solveProblem
    case dictation
    case quiz
    case flashcards
    case mindMap
    case makeTable
    case extractFormulas

    var id: String { rawValue }

    var title: String {
        switch self {
        case .translate: return "翻译这段话"
        case .explainConcept: return "解释概念"
        case .summarize: return "总结笔记"
        case .solveProblem: return "讲解这道题"
        case .dictation: return "生成默写题"
        case .quiz: return "出几道选择题"
        case .flashcards: return "制作闪卡"
        case .mindMap: return "生成思维导图"
        case .makeTable: return "生成对比表格"
        case .extractFormulas: return "提炼公式卡片"
        }
    }

    var systemImage: String {
        switch self {
        case .translate: return "character.bubble"
        case .explainConcept: return "lightbulb"
        case .summarize: return "text.alignleft"
        case .solveProblem: return "function"
        case .dictation: return "pencil.and.outline"
        case .quiz: return "list.bullet.rectangle"
        case .flashcards: return "rectangle.on.rectangle.angled"
        case .mindMap: return "point.3.connected.trianglepath.dotted"
        case .makeTable: return "tablecells"
        case .extractFormulas: return "x.squareroot"
        }
    }

    var isStudyTool: Bool {
        switch self {
        case .dictation, .quiz, .flashcards, .mindMap, .makeTable, .extractFormulas: return true
        default: return false
        }
    }

    var promptTemplate: String {
        switch self {
        case .translate:
            return "请将我当前画布中的笔记内容流畅准确地翻译成中文（如已是中文则翻译为英文），保留关键术语："
        case .explainConcept:
            return "请用通俗易懂的方式，结合例子详细解释我画布笔记中的核心概念："
        case .summarize:
            return "请帮我提炼并分点总结当前画布中的笔记要点（适合直接贴回画布复习）："
        case .solveProblem:
            return "请一步一步详细讲解我画布中的这道题目，严格按 `## 题目识别`、`## 思路拆解`、`## 关键步骤`（1. 2. 分步）、`## 最终结论`、`## 易错提醒` 分块排版；所有公式、分数（必须用 \\frac{分子}{分母}）、上下标与积分限一律用标准 LaTeX `$...$` 或独立行 `$$...$$` 输出："
        case .dictation:
            return "请根据我的笔记内容，生成 5 道适合背诵检查的填空/默写题，并在最后附上参考答案："
        case .quiz:
            return "请根据我的笔记内容，出 4 道带解析的单项选择题检验我的掌握程度："
        case .flashcards:
            return "请基于我的笔记生成 5–8 张高价值复习抽背闪卡，严格只按以下格式逐组输出（不要输出多余开场白或编号前缀）：\nQ: 清晰具体的问题\nA: 简洁准确的答案"
        case .mindMap:
            return "请将我的笔记整理成标准的 Markdown 层级思维导图大纲（仅使用 # 中心主题、## 一级分支 和 - / 缩进 - 表示层级，不要额外废话），以便我直接导入画布生成思维导图："
        case .makeTable:
            return "请将当前画布中的核心知识点整理为一个清晰的标准 Markdown 对比表格（使用 `| 维度 | 对象A | 对象B |` 格式，控制在 3–5 列、4–8 行，单元格精炼），以便我一键插入画布对比表格："
        case .extractFormulas:
            return "请提取并规范整理当前画布涉及的全部核心数学/物理/化学公式，每条公式用独立 LaTeX 块 `$$...$$` 输出并附一句简要物理/数学含义："
        }
    }
}

struct AIMessage: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var isUser: Bool
    var content: String
    var createdAt: Date = Date()
    var canImportAsMindMap: Bool = false
    var attachedImageHint: String? = nil
    var reasoningSummary: String? = nil

    init(
        id: UUID = UUID(),
        isUser: Bool,
        content: String,
        createdAt: Date = Date(),
        canImportAsMindMap: Bool = false,
        attachedImageHint: String? = nil,
        reasoningSummary: String? = nil
    ) {
        self.id = id
        self.isUser = isUser
        self.content = content
        self.createdAt = createdAt
        self.canImportAsMindMap = canImportAsMindMap
        self.attachedImageHint = attachedImageHint
        self.reasoningSummary = reasoningSummary
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        isUser = try c.decodeIfPresent(Bool.self, forKey: .isUser) ?? false
        content = try c.decodeIfPresent(String.self, forKey: .content) ?? ""
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        canImportAsMindMap = try c.decodeIfPresent(Bool.self, forKey: .canImportAsMindMap) ?? false
        attachedImageHint = try c.decodeIfPresent(String.self, forKey: .attachedImageHint)
        reasoningSummary = try c.decodeIfPresent(String.self, forKey: .reasoningSummary)
    }
}

/// Extracts structured Markdown pipe tables (`| A | B |`) from AI replies for 1-tap `CanvasTableItem` insertion.
enum AIMarkdownTableExtractor {
    struct ParsedTable: Hashable {
        let title: String
        let rows: [[String]]
    }

    static func extract(from text: String) -> ParsedTable? {
        let lines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")

        var idx = 0
        var lastHeading = ""
        while idx < lines.count {
            let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") {
                lastHeading = trimmed
                    .drop(while: { $0 == "#" || $0 == " " })
                    .trimmingCharacters(in: .whitespaces)
                idx += 1
                continue
            }

            if idx + 1 < lines.count,
               isPipeRow(trimmed),
               isSeparatorRow(lines[idx + 1].trimmingCharacters(in: .whitespaces)) {
                let headerCells = parsePipeCells(trimmed)
                if headerCells.count >= 2 && headerCells.count <= 8 {
                    var parsedRows: [[String]] = [headerCells]
                    var cursor = idx + 2
                    while cursor < lines.count && parsedRows.count < 24 {
                        let rowLine = lines[cursor].trimmingCharacters(in: .whitespaces)
                        guard isPipeRow(rowLine), !isSeparatorRow(rowLine) else { break }
                        var cells = parsePipeCells(rowLine)
                        if cells.count < headerCells.count {
                            cells.append(contentsOf: Array(repeating: "", count: headerCells.count - cells.count))
                        } else if cells.count > headerCells.count {
                            cells = Array(cells.prefix(headerCells.count))
                        }
                        if cells.contains(where: { !$0.isEmpty }) {
                            parsedRows.append(cells)
                        }
                        cursor += 1
                    }
                    if parsedRows.count >= 2 {
                        let title = lastHeading.isEmpty ? "AI 对比表格" : String(lastHeading.prefix(24))
                        return ParsedTable(title: title, rows: parsedRows)
                    }
                }
            }
            idx += 1
        }
        return nil
    }

    private static func isPipeRow(_ line: String) -> Bool {
        guard line.contains("|") else { return false }
        let cells = parsePipeCells(line)
        return cells.count >= 2
    }

    private static func isSeparatorRow(_ line: String) -> Bool {
        guard line.contains("|") && line.contains("-") else { return false }
        let cells = parsePipeCells(line)
        guard cells.count >= 2 else { return false }
        return cells.allSatisfy { cell in
            let compact = cell.replacingOccurrences(of: " ", with: "")
            guard compact.count >= 2 else { return false }
            return compact.allSatisfy { $0 == "-" || $0 == ":" }
        }
    }

    private static func parsePipeCells(_ line: String) -> [String] {
        var working = line.trimmingCharacters(in: .whitespaces)
        if working.hasPrefix("|") { working.removeFirst() }
        if working.hasSuffix("|") && !working.hasSuffix("\\|") { working.removeLast() }
        var rawCells: [String] = []
        var cur = ""
        var inDollar = false
        var inDoubleDollar = false
        var inParen = false
        let chars = Array(working)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "\\" && i + 1 < chars.count {
                let next = chars[i + 1]
                if next == "|" {
                    cur.append("|")
                    i += 2
                    continue
                }
                if next == "$" {
                    cur.append("$")
                    i += 2
                    continue
                }
                if next == "(" && !inDollar && !inDoubleDollar {
                    inParen = true
                    cur.append("\\(")
                    i += 2
                    continue
                }
                if next == ")" && inParen {
                    inParen = false
                    cur.append("\\)")
                    i += 2
                    continue
                }
            }
            if c == "$" && !inParen {
                if i + 1 < chars.count && chars[i + 1] == "$" && !inDollar {
                    inDoubleDollar.toggle()
                    cur.append("$$")
                    i += 2
                    continue
                }
                if !inDoubleDollar {
                    inDollar.toggle()
                    cur.append(c)
                    i += 1
                    continue
                }
            }
            if c == "|" && !inDollar && !inDoubleDollar && !inParen {
                rawCells.append(cur)
                cur = ""
                i += 1
                continue
            }
            cur.append(c)
            i += 1
        }
        rawCells.append(cur)
        return rawCells.map { raw in
            var clean = raw.trimmingCharacters(in: .whitespaces)
            clean = clean.replacingOccurrences(of: "**", with: "")
            clean = clean.replacingOccurrences(of: "__", with: "")
            clean = clean.replacingOccurrences(of: "`", with: "")
            clean = clean.replacingOccurrences(of: "<br>", with: "\n")
            clean = clean.replacingOccurrences(of: "<br/>", with: "\n")
            return clean
        }
    }
}

enum AIServiceError: LocalizedError {
    case missingAPIKey
    case invalidURL
    case httpError(Int, String)
    case emptyResponse
    case visionUnsupported(String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "尚未配置 AI API Key。请点击右上角「设置 → AI 设置」填入你的 OpenAI 兼容接口地址和密钥（支持 OpenAI / DeepSeek / Gemini 等）。"
        case .invalidURL:
            return "AI 接口地址格式无效，请在「AI 设置」中检查 Base URL。"
        case .httpError(let code, let body):
            return "请求失败 (HTTP \(code))：\(String(body.prefix(240)))"
        case .emptyResponse:
            return "AI 未返回有效内容，请稍后重试。"
        case .visionUnsupported(let model):
            return "当前配置的模型「\(model)」不支持图片视觉识图，无法读取套索截图。请在「AI 设置」中切换多模态识图模型（如 gpt-4o-mini / gpt-4o / gemini-2.5-flash / qwen-vl-max），或点击顶部切换至「网页豆包」直接发图！"
        }
    }
}

struct AIStreamResult {
    let answer: String
    let reasoning: String?
    let didFallbackFromVision: Bool
}

enum AIService {
    private static let maxCanvasContextChars = 16_000

    static func normalizedChatCompletionsURL(from rawBaseURL: String) -> URL? {
        let trimmed = rawBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = components.host,
              !host.isEmpty else {
            return nil
        }
        var cleanPath = components.path
        while cleanPath.hasSuffix("/") {
            cleanPath.removeLast()
        }
        if !cleanPath.lowercased().hasSuffix("/chat/completions") {
            cleanPath += "/chat/completions"
        }
        components.path = cleanPath
        return components.url
    }

    private static func isLocalNetworkHost(_ host: String) -> Bool {
        let lower = host.lowercased()
        if lower == "localhost" || lower == "127.0.0.1" || lower == "::1" || lower.hasSuffix(".local") {
            return true
        }
        if lower.hasPrefix("192.168.") || lower.hasPrefix("10.") {
            return true
        }
        if lower.hasPrefix("172.") {
            let parts = lower.split(separator: ".")
            if parts.count >= 2, let second = Int(parts[1]), (16...31).contains(second) {
                return true
            }
        }
        return false
    }

    private static func isReasoningModel(_ model: String) -> Bool {
        let lower = model.lowercased()
        return lower.hasPrefix("o1")
            || lower.hasPrefix("o3")
            || lower.hasPrefix("o4")
            || lower.hasPrefix("gpt-5")
            || lower.contains("deepseek-reasoner")
            || lower.contains("deepseek-r1")
            || lower.hasSuffix("-r1")
            || lower.contains("-r1-")
            || lower.contains("/r1")
            || lower.contains("qwq")
            || lower.contains("gemini-2.5-pro")
            || lower.contains("claude-3-7")
            || lower.contains("claude-sonnet-4")
            || lower.contains("claude-opus-4")
    }

    /// Encodes a UIImage onto an opaque white backing at exact pixel dimensions (1x scale)
    /// and enforces a <=1.2 MB JPEG budget to prevent transparent-ink blackouts and HTTP 413 errors.
    static func encodeImageAsJPEGDataURL(_ image: UIImage, maxDimension: CGFloat = 1600, quality: CGFloat = 0.84) -> String? {
        let scale = max(1.0, image.scale)
        let pixelW = image.size.width * scale
        let pixelH = image.size.height * scale
        guard pixelW > 4, pixelH > 4, pixelW.isFinite, pixelH.isFinite else { return nil }

        func renderOpaqueWhite(maxSideLimit: CGFloat) -> UIImage {
            let maxSide = max(pixelW, pixelH)
            let ratio = maxSide > maxSideLimit ? (maxSideLimit / maxSide) : 1.0
            let targetSize = CGSize(
                width: max(1, (pixelW * ratio).rounded()),
                height: max(1, (pixelH * ratio).rounded())
            )
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            format.opaque = true
            return UIGraphicsImageRenderer(size: targetSize, format: format).image { ctx in
                UIColor.white.setFill()
                ctx.fill(CGRect(origin: .zero, size: targetSize))
                image.draw(in: CGRect(origin: .zero, size: targetSize))
            }
        }

        let maxBytes = 1_200_000
        var dim = maxDimension
        var q = min(0.92, max(0.35, quality))
        var bestData: Data? = nil

        for attempt in 0..<4 {
            let rendered = renderOpaqueWhite(maxSideLimit: dim)
            if let data = rendered.jpegData(compressionQuality: q), !data.isEmpty {
                bestData = data
                if data.count <= maxBytes {
                    break
                }
            }
            if attempt % 2 == 0 {
                q = max(0.46, q - 0.16)
            } else {
                dim = max(768, (dim * 0.75).rounded())
            }
        }

        guard let finalData = bestData, !finalData.isEmpty else { return nil }
        return "data:image/jpeg;base64,\(finalData.base64EncodedString())"
    }

    private static func extractReasoningString(from dict: [String: Any]) -> String? {
        for key in ["reasoning_content", "reasoning", "thinking"] {
            if let str = dict[key] as? String, !str.isEmpty {
                return str
            }
        }
        return nil
    }

    private static func extractAssistantContentAndReasoning(from json: [String: Any]) throws -> (answer: String, reasoning: String?)? {
        if let errObj = json["error"] as? [String: Any] {
            let msg = (errObj["message"] as? String)
                ?? (errObj["msg"] as? String)
                ?? String(describing: errObj)
            throw AIServiceError.httpError(200, msg)
        } else if let errStr = json["error"] as? String, !errStr.isEmpty {
            throw AIServiceError.httpError(200, errStr)
        }

        guard let choices = json["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any] else {
            return nil
        }

        var reasoning = extractReasoningString(from: message)?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if let strContent = message["content"] as? String {
            let cleaned = strContent.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty {
                return (cleaned, (reasoning?.isEmpty == false) ? reasoning : nil)
            }
        } else if let parts = message["content"] as? [[String: Any]] {
            var answerParts: [String] = []
            var thinkingParts: [String] = []
            for part in parts {
                let pType = (part["type"] as? String)?.lowercased() ?? ""
                if pType == "thinking" || pType == "reasoning" {
                    if let t = (part["thinking"] as? String) ?? (part["text"] as? String), !t.isEmpty {
                        thinkingParts.append(t)
                    }
                    continue
                }
                if let text = part["text"] as? String, !text.isEmpty {
                    answerParts.append(text)
                } else if let textObj = part["text"] as? [String: Any], let val = textObj["value"] as? String, !val.isEmpty {
                    answerParts.append(val)
                }
            }
            if (reasoning?.isEmpty ?? true), !thinkingParts.isEmpty {
                reasoning = thinkingParts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let joined = answerParts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty {
                return (joined, (reasoning?.isEmpty == false) ? reasoning : nil)
            }
        }

        if let reasoning, !reasoning.isEmpty {
            return (reasoning, nil)
        }
        return nil
    }

    private static func buildRequest(
        history: [AIMessage],
        userPrompt: String,
        canvasContext: String,
        imageDataURL: String?,
        stream: Bool,
        maxTokens: Int? = nil,
        settings: AppSettings
    ) throws -> URLRequest {
        guard let url = normalizedChatCompletionsURL(from: settings.aiBaseURL) else {
            throw AIServiceError.invalidURL
        }
        var key = settings.aiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.lowercased().hasPrefix("bearer ") {
            key = String(key.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let allowKeylessLocal = url.host.map { isLocalNetworkHost($0) } ?? false
        guard !key.isEmpty || allowKeylessLocal else {
            throw AIServiceError.missingAPIKey
        }

        let maxDepth = max(2, min(6, settings.aiOutlineMaxDepth))
        var systemSections: [String] = [
            "你是 InkNote iPad 无边草稿笔记应用中的内置学习与效率 AI 助手。风格要求：\(settings.aiReplyStyle.systemInstruction) 讲解题目或知识点时优先采用 `## 题目识别`、`## 思路拆解`、`## 关键步骤`、`## 最终结论`、`## 易错提醒` 分块输出（InkNote 会自动渲染为彩色学习卡片）。所有数学/物理/化学变量、上下标、根号、积分（`\\int_{a}^{b}`）与分数（必须用 `\\frac{分子}{分母}`）一律用标准 LaTeX `$...$` 或独立行 `$$...$$` 包裹，不要裸写 `x2` 也不要在 `$...$` 外套 `**`。对比表格用标准 Markdown 表格，思维导图大纲用 `# / ## / -` 层级且不超过 \(maxDepth) 级。"
        ]

        let trimmedContext = canvasContext.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedContext.isEmpty {
            let safeContext: String
            if trimmedContext.count > maxCanvasContextChars {
                safeContext = String(trimmedContext.prefix(maxCanvasContextChars)) + "\n…（上下文过长，已自动截断）"
            } else {
                safeContext = trimmedContext
            }
            systemSections.append("以下是用户当前画布/文档上的文字、公式、思维导图与手写 OCR 识别内容，供你作为上下文参考：\n\(safeContext)")
        }

        var payloadMessages: [[String: Any]] = [
            [
                "role": "system",
                "content": systemSections.joined(separator: "\n\n")
            ]
        ]

        // Sanitize history: drop empty turns, ensure alternating roles (no leading assistant, merge consecutive same-role turns)
        let nonEmpty = history.filter { !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        var recentHistory = Array(nonEmpty.suffix(8))
        while let first = recentHistory.first, !first.isUser {
            recentHistory.removeFirst()
        }
        while let last = recentHistory.last, last.isUser {
            recentHistory.removeLast()
        }
        var mergedHistory: [(isUser: Bool, content: String)] = []
        for msg in recentHistory {
            if let last = mergedHistory.last, last.isUser == msg.isUser {
                mergedHistory[mergedHistory.count - 1].content += "\n\n" + msg.content
            } else {
                mergedHistory.append((msg.isUser, msg.content))
            }
        }
        for msg in mergedHistory {
            payloadMessages.append([
                "role": msg.isUser ? "user" : "assistant",
                "content": msg.content
            ])
        }

        if let imageDataURL {
            let multimodalContent: [[String: Any]] = [
                ["type": "text", "text": userPrompt],
                [
                    "type": "image_url",
                    "image_url": [
                        "url": imageDataURL,
                        "detail": "high"
                    ]
                ]
            ]
            payloadMessages.append([
                "role": "user",
                "content": multimodalContent
            ])
        } else {
            payloadMessages.append([
                "role": "user",
                "content": userPrompt
            ])
        }

        let trimmedModel = settings.aiModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedModel = trimmedModel.isEmpty ? "gpt-4o-mini" : trimmedModel

        var body: [String: Any] = [
            "model": resolvedModel,
            "messages": payloadMessages,
            "stream": stream
        ]
        if !isReasoningModel(resolvedModel) {
            body["temperature"] = 0.6
            if let maxTokens {
                body["max_tokens"] = maxTokens
            }
        } else if let maxTokens {
            body["max_completion_tokens"] = max(maxTokens, 64)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if stream {
            request.setValue("text/event-stream, application/json", forHTTPHeaderField: "Accept")
        }
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = 120
        return request
    }

    private static func isVisionUnsupportedError(statusCode: Int, body: String) -> Bool {
        guard statusCode == 200 || statusCode == 400 || statusCode == 415 || statusCode == 422 else { return false }
        let lower = body.lowercased()
        return lower.contains("image")
            || lower.contains("vision")
            || lower.contains("multimodal")
            || lower.contains("unknown variant")
            || lower.contains("invalid_type")
            || lower.contains("expected a string")
            || lower.contains("image_url")
            || body.contains("不支持图片")
            || body.contains("不支持图像")
            || body.contains("不支持视觉")
            || body.contains("多模态")
    }

    /// Streams an OpenAI-compatible chat completion with real-time token callbacks, multimodal vision attachment,
    /// non-SSE JSON fallback, and automatic text-only retry when the configured model does not support Vision.
    static func streamChat(
        history: [AIMessage],
        userPrompt: String,
        canvasContext: String,
        attachedImage: UIImage? = nil,
        requireVision: Bool = false,
        settings: AppSettings,
        onPartial: @MainActor (String, String?) -> Void
    ) async throws -> AIStreamResult {
        // When an explicit image (e.g. Lasso selection screenshot or canvas snapshot) is attached, ALWAYS send it as vision image!
        let encodedImageURL: String? = attachedImage.flatMap { encodeImageAsJPEGDataURL($0) }

        do {
            let result = try await executeChatRequest(
                history: history,
                userPrompt: userPrompt,
                canvasContext: canvasContext,
                imageDataURL: encodedImageURL,
                stream: settings.aiStreamingEnabled,
                settings: settings,
                onPartial: onPartial
            )
            return AIStreamResult(answer: result.answer, reasoning: result.reasoning, didFallbackFromVision: false)
        } catch let AIServiceError.httpError(code, body) where encodedImageURL != nil && isVisionUnsupportedError(statusCode: code, body: body) {
            if requireVision {
                DiagnosticsService.log(.feature, level: .warn, source: "AI", "当前模型「\(settings.aiModel)」不支持套索图片识图 (HTTP \(code))，已中止回退防止误导")
                throw AIServiceError.visionUnsupported(settings.aiModel)
            }
            DiagnosticsService.log(.feature, level: .warn, source: "AI", "当前模型不支持图片视觉输入 (HTTP \(code))，已自动回退为纯文字上下文重试")
            let fallbackResult = try await executeChatRequest(
                history: history,
                userPrompt: userPrompt,
                canvasContext: canvasContext,
                imageDataURL: nil,
                stream: settings.aiStreamingEnabled,
                settings: settings,
                onPartial: onPartial
            )
            return AIStreamResult(answer: fallbackResult.answer, reasoning: fallbackResult.reasoning, didFallbackFromVision: true)
        }
    }

    private static func executeChatRequest(
        history: [AIMessage],
        userPrompt: String,
        canvasContext: String,
        imageDataURL: String?,
        stream: Bool,
        settings: AppSettings,
        onPartial: @MainActor (String, String?) -> Void
    ) async throws -> (answer: String, reasoning: String?) {
        let request = try buildRequest(
            history: history,
            userPrompt: userPrompt,
            canvasContext: canvasContext,
            imageDataURL: imageDataURL,
            stream: stream,
            settings: settings
        )

        if !stream {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                let errText = String(decoding: data, as: UTF8.self)
                throw AIServiceError.httpError(http.statusCode, errText)
            }
            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let parsed = try extractAssistantContentAndReasoning(from: json) {
                let split = splitInlineThinkTags(parsed.answer, existingReasoning: parsed.reasoning)
                await onPartial(split.answer, split.reasoning)
                return split
            }
            throw AIServiceError.emptyResponse
        }

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AIServiceError.emptyResponse
        }

        if !(200...299).contains(http.statusCode) {
            var errData = Data()
            for try await b in bytes {
                try Task.checkCancellation()
                errData.append(b)
                if errData.count >= 4096 { break }
            }
            let errText = String(decoding: errData, as: UTF8.self)
            throw AIServiceError.httpError(http.statusCode, errText)
        }

        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if contentType.contains("application/json") && !contentType.contains("event-stream") {
            var jsonData = Data()
            let maxJSONBytes = 4 * 1024 * 1024
            for try await b in bytes {
                try Task.checkCancellation()
                jsonData.append(b)
                if jsonData.count >= maxJSONBytes { break }
            }
            if let json = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
               let parsed = try extractAssistantContentAndReasoning(from: json) {
                let split = splitInlineThinkTags(parsed.answer, existingReasoning: parsed.reasoning)
                await onPartial(split.answer, split.reasoning)
                return split
            }
            throw AIServiceError.emptyResponse
        }

        var accumulatedAnswer = ""
        var accumulatedReasoning = ""
        var rawFallbackLines: [String] = []
        var lastEmitTime = CFAbsoluteTimeGetCurrent()
        var inInlineThinkTag = false
        var inlineTagBuffer = ""
        var truncatedByLength = false

        func feedAnswerChunk(_ chunk: String) {
            inlineTagBuffer += chunk
            while !inlineTagBuffer.isEmpty {
                if inInlineThinkTag {
                    if let closeRange = inlineTagBuffer.range(of: "</think>", options: .caseInsensitive) {
                        accumulatedReasoning += String(inlineTagBuffer[..<closeRange.lowerBound])
                        inlineTagBuffer = String(inlineTagBuffer[closeRange.upperBound...])
                        inInlineThinkTag = false
                    } else {
                        // Keep trailing 8 chars in case `</think>` is split across SSE chunks
                        if inlineTagBuffer.count > 8 {
                            let cut = inlineTagBuffer.index(inlineTagBuffer.endIndex, offsetBy: -8)
                            accumulatedReasoning += String(inlineTagBuffer[..<cut])
                            inlineTagBuffer = String(inlineTagBuffer[cut...])
                        }
                        break
                    }
                } else {
                    if let openRange = inlineTagBuffer.range(of: "<think>", options: .caseInsensitive) {
                        accumulatedAnswer += String(inlineTagBuffer[..<openRange.lowerBound])
                        inlineTagBuffer = String(inlineTagBuffer[openRange.upperBound...])
                        inInlineThinkTag = true
                    } else {
                        if inlineTagBuffer.count > 7 {
                            let cut = inlineTagBuffer.index(inlineTagBuffer.endIndex, offsetBy: -7)
                            accumulatedAnswer += String(inlineTagBuffer[..<cut])
                            inlineTagBuffer = String(inlineTagBuffer[cut...])
                        }
                        break
                    }
                }
            }
        }

        for try await rawLine in bytes.lines {
            try Task.checkCancellation()
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }

            let jsonPayload: String
            if line.hasPrefix("data:") {
                jsonPayload = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("event:") || line.hasPrefix("id:") || line.hasPrefix("retry:") || line.hasPrefix(":") {
                continue
            } else {
                // Buffer any non-SSE body lines so pretty-printed multiline JSON responses/errors still parse cleanly
                if rawFallbackLines.count < 512 {
                    rawFallbackLines.append(line)
                }
                guard line.hasPrefix("{") else { continue }
                jsonPayload = line
            }

            if jsonPayload == "[DONE]" { break }
            guard let payloadData = jsonPayload.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: payloadData) as? [String: Any] else {
                continue
            }

            if let errObj = obj["error"] as? [String: Any] {
                let msg = (errObj["message"] as? String) ?? (errObj["msg"] as? String) ?? String(describing: errObj)
                throw AIServiceError.httpError(200, msg)
            } else if let errStr = obj["error"] as? String, !errStr.isEmpty {
                throw AIServiceError.httpError(200, errStr)
            }

            guard let choices = obj["choices"] as? [[String: Any]], let first = choices.first else { continue }
            if let finishReason = first["finish_reason"] as? String, finishReason.lowercased() == "length" {
                truncatedByLength = true
            }
            var didAppend = false

            if let delta = first["delta"] as? [String: Any] {
                if let piece = delta["content"] as? String, !piece.isEmpty {
                    feedAnswerChunk(piece)
                    didAppend = true
                } else if let parts = delta["content"] as? [[String: Any]] {
                    for part in parts {
                        if let t = part["text"] as? String, !t.isEmpty {
                            feedAnswerChunk(t)
                            didAppend = true
                        } else if let textObj = part["text"] as? [String: Any], let val = textObj["value"] as? String, !val.isEmpty {
                            feedAnswerChunk(val)
                            didAppend = true
                        }
                    }
                }
                if let rPiece = extractReasoningString(from: delta), !rPiece.isEmpty {
                    accumulatedReasoning += rPiece
                    didAppend = true
                }
            } else if let msg = first["message"] as? [String: Any] {
                if let full = msg["content"] as? String, !full.isEmpty {
                    let split = splitInlineThinkTags(full, existingReasoning: extractReasoningString(from: msg))
                    accumulatedAnswer = split.answer
                    if let r = split.reasoning { accumulatedReasoning = r }
                    didAppend = true
                } else if let rFull = extractReasoningString(from: msg), !rFull.isEmpty {
                    accumulatedReasoning = rFull
                    didAppend = true
                }
            }

            if didAppend {
                let now = CFAbsoluteTimeGetCurrent()
                // 70ms (~14fps) keeps streaming smooth to the eye while cutting SwiftUI Markdown/Math relayout cost in half!
                if now - lastEmitTime >= 0.070 {
                    lastEmitTime = now
                    let rOpt = accumulatedReasoning.isEmpty ? nil : accumulatedReasoning
                    await onPartial(accumulatedAnswer, rOpt)
                }
            }
        }

        // Flush remaining buffered characters from `<think>` splitter
        if !inlineTagBuffer.isEmpty {
            if inInlineThinkTag {
                accumulatedReasoning += inlineTagBuffer
            } else {
                accumulatedAnswer += inlineTagBuffer
            }
            inlineTagBuffer = ""
        }

        var finalAnswer = accumulatedAnswer.trimmingCharacters(in: .whitespacesAndNewlines)
        if truncatedByLength && !finalAnswer.isEmpty {
            finalAnswer += "\n\n> 提示：模型本次输出已达到最大长度限制，回复末尾可能不完整，可继续发送「继续」。"
        }
        let finalReasoning = accumulatedReasoning.trimmingCharacters(in: .whitespacesAndNewlines)

        if !finalAnswer.isEmpty {
            let rOpt = finalReasoning.isEmpty ? nil : finalReasoning
            await onPartial(finalAnswer, rOpt)
            return (finalAnswer, rOpt)
        }
        if !finalReasoning.isEmpty {
            await onPartial(finalReasoning, nil)
            return (finalReasoning, nil)
        }

        // Last-resort parse if provider returned a single multiline JSON object despite text/plain headers
        if !rawFallbackLines.isEmpty,
           let joinedData = rawFallbackLines.joined(separator: "\n").data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: joinedData) as? [String: Any],
           let parsed = try extractAssistantContentAndReasoning(from: json) {
            let split = splitInlineThinkTags(parsed.answer, existingReasoning: parsed.reasoning)
            await onPartial(split.answer, split.reasoning)
            return split
        }

        throw AIServiceError.emptyResponse
    }

    private static func splitInlineThinkTags(_ text: String, existingReasoning: String?) -> (answer: String, reasoning: String?) {
        guard text.range(of: "<think>", options: .caseInsensitive) != nil else {
            return (text, existingReasoning)
        }
        var reasoningParts: [String] = []
        if let existing = existingReasoning, !existing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            reasoningParts.append(existing)
        }
        var answer = ""
        var cursor = text.startIndex
        while cursor < text.endIndex {
            if let open = text.range(of: "<think>", options: .caseInsensitive, range: cursor..<text.endIndex) {
                answer += String(text[cursor..<open.lowerBound])
                if let close = text.range(of: "</think>", options: .caseInsensitive, range: open.upperBound..<text.endIndex) {
                    let thinkChunk = String(text[open.upperBound..<close.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !thinkChunk.isEmpty { reasoningParts.append(thinkChunk) }
                    cursor = close.upperBound
                } else {
                    let thinkChunk = String(text[open.upperBound..<text.endIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !thinkChunk.isEmpty { reasoningParts.append(thinkChunk) }
                    cursor = text.endIndex
                }
            } else {
                answer += String(text[cursor..<text.endIndex])
                break
            }
        }
        let cleanAnswer = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanReasoning = reasoningParts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (cleanAnswer.isEmpty ? text : cleanAnswer, cleanReasoning.isEmpty ? nil : cleanReasoning)
    }

    static func sendChat(
        history: [AIMessage],
        userPrompt: String,
        canvasContext: String,
        settings: AppSettings
    ) async throws -> String {
        var nonStreamSettings = settings
        nonStreamSettings.aiStreamingEnabled = false
        let result = try await streamChat(
            history: history,
            userPrompt: userPrompt,
            canvasContext: canvasContext,
            attachedImage: nil,
            settings: nonStreamSettings,
            onPartial: { _, _ in }
        )
        return result.answer
    }

    /// Lightweight connectivity & auth verification for Settings -> AI 服务.
    static func testConnection(settings: AppSettings) async -> (ok: Bool, latencyMs: Int, message: String) {
        let start = CFAbsoluteTimeGetCurrent()
        do {
            var testSettings = settings
            testSettings.aiStreamingEnabled = false
            let request = try buildRequest(
                history: [],
                userPrompt: "Reply with OK only.",
                canvasContext: "",
                imageDataURL: nil,
                stream: false,
                maxTokens: 16,
                settings: testSettings
            )
            var shortReq = request
            shortReq.timeoutInterval = 25
            let (data, response) = try await URLSession.shared.data(for: shortReq)
            let elapsed = Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded())
            guard let http = response as? HTTPURLResponse else {
                return (false, elapsed, "未收到有效 HTTP 响应")
            }
            if !(200...299).contains(http.statusCode) {
                let body = String(decoding: data, as: UTF8.self)
                return (false, elapsed, "HTTP \(http.statusCode)：\(String(body.prefix(140)))")
            }
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let parsed = try extractAssistantContentAndReasoning(from: json),
               !parsed.answer.isEmpty {
                return (true, elapsed, "连接成功（\(elapsed) ms）· 模型 \(settings.aiModel)")
            }
            return (false, elapsed, "接口返回 200 但内容为空，请检查模型名称")
        } catch {
            let elapsed = Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded())
            return (false, elapsed, error.localizedDescription)
        }
    }
}
