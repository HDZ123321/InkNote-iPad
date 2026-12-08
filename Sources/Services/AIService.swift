import Foundation

enum AIQuickAction: String, CaseIterable, Identifiable {
    case translate
    case explainConcept
    case summarize
    case solveProblem
    case dictation
    case quiz
    case flashcards
    case mindMap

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
        }
    }

    var isStudyTool: Bool {
        switch self {
        case .dictation, .quiz, .flashcards, .mindMap: return true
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
            return "请帮我提炼并分点总结当前画布中的笔记要点："
        case .solveProblem:
            return "请一步一步详细讲解我画布中的这道题目，给出思路、公式推导和最终答案："
        case .dictation:
            return "请根据我的笔记内容，生成 5 道适合背诵检查的填空/默写题，并在最后附上参考答案："
        case .quiz:
            return "请根据我的笔记内容，出 4 道带解析的单项选择题检验我的掌握程度："
        case .flashcards:
            return "请将我的笔记整理成「正面问题 / 背面答案」格式的复习闪卡（5~8 组）："
        case .mindMap:
            return "请将我的笔记整理成标准的 Markdown 层级思维导图大纲（仅使用 # 中心主题 和 - / 缩进 - 表示层级，不要额外废话），以便我直接导入画布生成思维导图："
        }
    }
}

struct AIMessage: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var isUser: Bool
    var content: String
    var createdAt: Date = Date()
    var canImportAsMindMap: Bool = false
}

enum AIServiceError: LocalizedError {
    case missingAPIKey
    case invalidURL
    case httpError(Int, String)
    case emptyResponse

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
        }
    }
}

enum AIService {
    static func sendChat(
        history: [AIMessage],
        userPrompt: String,
        canvasContext: String,
        settings: AppSettings
    ) async throws -> String {
        let key = settings.aiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw AIServiceError.missingAPIKey
        }

        let base = settings.aiBaseURL
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/chat/completions") else {
            throw AIServiceError.invalidURL
        }

        var payloadMessages: [[String: Any]] = [
            [
                "role": "system",
                "content": "你是 InkNote iPad 无边草稿笔记应用中的内置学习与效率 AI 助手。风格要求：\(settings.aiReplyStyle.systemInstruction) 适合在 iPad 侧边悬浮窗口阅读。"
            ]
        ]

        if !canvasContext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payloadMessages.append([
                "role": "system",
                "content": "以下是用户当前画布上的文字、思维导图与手写 OCR 识别内容，供你作为上下文参考：\n\(canvasContext)"
            ])
        }

        for msg in history.suffix(8) {
            payloadMessages.append([
                "role": msg.isUser ? "user" : "assistant",
                "content": msg.content
            ])
        }

        payloadMessages.append([
            "role": "user",
            "content": userPrompt
        ])

        let body: [String: Any] = [
            "model": settings.aiModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "gpt-4o-mini" : settings.aiModel,
            "messages": payloadMessages,
            "temperature": 0.6
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = 45

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let errText = String(data: data, encoding: .utf8) ?? ""
            throw AIServiceError.httpError(http.statusCode, errText)
        }

        if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
           let choices = json["choices"] as? [[String: Any]],
           let first = choices.first,
           let message = first["message"] as? [String: Any],
           let content = message["content"] as? String {
            return content.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        throw AIServiceError.emptyResponse
    }
}
