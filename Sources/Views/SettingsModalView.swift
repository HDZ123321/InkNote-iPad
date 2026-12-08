import SwiftUI

struct SettingsModalView: View {
    @EnvironmentObject private var store: DraftStore
    @Environment(\.dismiss) private var dismiss

    var initialSection: SettingsDestination? = nil

    @State private var cacheSize: String = "计算中..."
    @State private var statusBanner: String?
    @State private var isRunningBatchOCR = false
    @State private var navigationPath: [SettingsDestination] = []

    enum SettingsDestination: Hashable {
        case appearance
        case writingTools
        case gestures
        case media
        case ai
        case mindMap
        case handwritingOCR
        case utilities
        case whatsNew
        case about
    }

    var body: some View {
        NavigationStack(path: $navigationPath) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let banner = statusBanner {
                        Text(banner)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                    }

                    // Top Apple Pencil Toggle Card
                    HStack {
                        Text("只使用 Apple Pencil")
                            .font(.body.weight(.medium))
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { store.settings.pencilOnly },
                            set: {
                                store.settings.pencilOnly = $0
                                store.saveSettings()
                            }
                        ))
                        .labelsHidden()
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                    // 使用体验
                    sectionHeader("使用体验")
                    VStack(spacing: 0) {
                        settingsRow(icon: "sun.max", title: "外观与显示", destination: .appearance)
                        Divider().padding(.leading, 50)
                        settingsRow(icon: "pencil.tip", title: "书写与工具", destination: .writingTools)
                        Divider().padding(.leading, 50)
                        settingsRow(icon: "hand.point.up.left", title: "手势与操作", destination: .gestures)
                        Divider().padding(.leading, 50)
                        settingsRow(icon: "square.and.pencil", title: "编辑与媒体", destination: .media)
                    }
                    .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                    // AI 设置
                    VStack(spacing: 0) {
                        settingsRow(icon: "sparkle", title: "AI 设置", destination: .ai)
                    }
                    .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                    // 功能
                    sectionHeader("功能")
                    VStack(spacing: 0) {
                        settingsRow(icon: "point.3.connected.trianglepath.dotted", title: "思维导图和流程图", destination: .mindMap)
                        Divider().padding(.leading, 50)
                        settingsRow(icon: "text.viewfinder", title: "手写识别与搜索", destination: .handwritingOCR)
                        Divider().padding(.leading, 50)
                        settingsRow(icon: "ruler", title: "其他辅助工具", destination: .utilities)
                    }
                    .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                    // 清理缓存
                    Button {
                        store.clearCache()
                        cacheSize = store.cacheSizeDescription()
                        statusBanner = "已清理临时导出缓存并重建缩略图。"
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "trash")
                                .frame(width: 22)
                            Text("清理缓存")
                                .font(.body)
                            Spacer()
                            Text(cacheSize)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 14)
                        .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    // 新功能 & 关于
                    VStack(spacing: 0) {
                        settingsRow(icon: "sparkles", title: "新功能", destination: .whatsNew)
                        Divider().padding(.leading, 50)
                        settingsRow(icon: "info.circle", title: "关于", destination: .about)
                    }
                    .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .padding(20)
            }
            .background(Color(uiColor: .secondarySystemBackground))
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.subheadline.bold())
                            .foregroundStyle(.primary)
                            .frame(width: 30, height: 30)
                            .background(Color(uiColor: .tertiarySystemFill), in: Circle())
                    }
                }
            }
            .navigationDestination(for: SettingsDestination.self) { dest in
                destinationView(for: dest)
            }
            .onAppear {
                cacheSize = store.cacheSizeDescription()
                if let initial = initialSection, navigationPath.isEmpty {
                    navigationPath = [initial]
                }
            }
        }
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.leading, 12)
            .padding(.bottom, -10)
    }

    private func settingsRow(icon: String, title: String, destination: SettingsDestination) -> some View {
        NavigationLink(value: destination) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.body)
                    .frame(width: 22)
                Text(title)
                    .font(.body)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
    }

    @ViewBuilder
    private func destinationView(for destination: SettingsDestination) -> some View {
        switch destination {
        case .appearance:
            Form {
                Section("新建草稿默认背景色") {
                    ForEach(CanvasTheme.allCases) { theme in
                        Button {
                            store.settings.defaultCanvasTheme = theme
                            store.saveSettings()
                        } label: {
                            HStack {
                                Circle()
                                    .fill(theme.color)
                                    .frame(width: 22, height: 22)
                                    .overlay(Circle().stroke(Color.primary.opacity(0.2), lineWidth: 1))
                                Text(theme.displayName)
                                    .foregroundStyle(.primary)
                                Spacer()
                                if store.settings.defaultCanvasTheme == theme {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                    }
                }
                Section("屏幕与显示") {
                    Toggle("保持屏幕常亮（防止笔记时自动息屏）", isOn: Binding(
                        get: { store.settings.keepScreenAwake },
                        set: {
                            store.settings.keepScreenAwake = $0
                            store.saveSettings()
                        }
                    ))
                }
                Section("新建草稿默认纸张纹理") {
                    Picker("纸张样式", selection: Binding(
                        get: { store.settings.defaultPaperStyle },
                        set: {
                            store.settings.defaultPaperStyle = $0
                            store.saveSettings()
                        }
                    )) {
                        ForEach(PaperStyle.allCases) { style in
                            Label(style.displayName, systemImage: style.systemImage).tag(style)
                        }
                    }
                }
            }
            .navigationTitle("外观与显示")

        case .writingTools:
            Form {
                Section("Apple Pencil") {
                    Toggle("只使用 Apple Pencil 书写", isOn: Binding(
                        get: { store.settings.pencilOnly },
                        set: {
                            store.settings.pencilOnly = $0
                            store.saveSettings()
                        }
                    ))
                    Text("开启后，单指拖动即可平移无边画布，双指缩放，Apple Pencil 随时落笔书写，防误触体验最佳。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("默认文本框字号") {
                    Stepper("字号：\(Int(store.settings.defaultFontSize)) pt", value: Binding(
                        get: { store.settings.defaultFontSize },
                        set: {
                            store.settings.defaultFontSize = $0
                            store.saveSettings()
                        }
                    ), in: 14...36, step: 2)
                }
            }
            .navigationTitle("书写与工具")

        case .gestures:
            Form {
                Toggle("双指轻点画布撤销", isOn: Binding(
                    get: { store.settings.twoFingerUndo },
                    set: {
                        store.settings.twoFingerUndo = $0
                        store.saveSettings()
                    }
                ))
                Toggle("左下角显示缩放比例与锁", isOn: Binding(
                    get: { store.settings.showZoomBadge },
                    set: {
                        store.settings.showZoomBadge = $0
                        store.saveSettings()
                    }
                ))
            }
            .navigationTitle("手势与操作")

        case .media:
            Form {
                Section("媒体与对象说明") {
                    Text("在画布顶部左侧切换至「选择与编辑（箭头）」工具后，可以直接拖动文本框、便签、图片与思维导图，或缩放图片与增删导图节点。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("编辑与媒体")

        case .ai:
            Form {
                Section("OpenAI 兼容接口配置") {
                    TextField("Base URL", text: Binding(
                        get: { store.settings.aiBaseURL },
                        set: { store.settings.aiBaseURL = $0; store.saveSettings() }
                    ))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                    SecureField("API Key (sk-...)", text: Binding(
                        get: { store.settings.aiAPIKey },
                        set: { store.settings.aiAPIKey = $0; store.saveSettings() }
                    ))

                    TextField("模型名称（如 gpt-4o-mini / deepseek-chat）", text: Binding(
                        get: { store.settings.aiModel },
                        set: { store.settings.aiModel = $0; store.saveSettings() }
                    ))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                }

                Section("快捷预设") {
                    Button("填入 OpenAI 默认地址") {
                        store.settings.aiBaseURL = "https://api.openai.com/v1"
                        store.settings.aiModel = "gpt-4o-mini"
                        store.saveSettings()
                    }
                    Button("填入 DeepSeek 默认地址") {
                        store.settings.aiBaseURL = "https://api.deepseek.com/v1"
                        store.settings.aiModel = "deepseek-chat"
                        store.saveSettings()
                    }
                    Button("填入 Gemini OpenAI 兼容地址") {
                        store.settings.aiBaseURL = "https://generativelanguage.googleapis.com/v1beta/openai"
                        store.settings.aiModel = "gemini-2.5-flash"
                        store.saveSettings()
                    }
                }

                Section {
                    Text("所有 API Key 仅存储在你的 iPad 本地，不会上传至任何第三方服务器。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("AI 设置")

        case .mindMap:
            Form {
                Section("思维导图导入说明") {
                    Text("支持在画布上新建导图，或直接粘贴/导入 Markdown 标题（#、##）与缩进列表（-）自动排版。AI 助手的回复也可以一键转为思维导图插入画布。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("思维导图和流程图")

        case .handwritingOCR:
            Form {
                Toggle("退出画布时自动离线识别手写（用于搜索）", isOn: Binding(
                    get: { store.settings.autoOCR },
                    set: { store.settings.autoOCR = $0; store.saveSettings() }
                ))

                Section {
                    Button {
                        runBatchOCR()
                    } label: {
                        HStack {
                            Text("立即对所有草稿建立手写搜索索引")
                            Spacer()
                            if isRunningBatchOCR {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isRunningBatchOCR)
                } footer: {
                    Text("使用 Apple 原生 Vision 引擎在 iPad 本地离线识别中文与英文手写笔迹。")
                }
            }
            .navigationTitle("手写识别与搜索")

        case .utilities:
            Form {
                Section("已内置辅助工具") {
                    Label("悬浮科学 & AI 手写算式计算器", systemImage: "plus.forwardslash.minus")
                    Label("画布视口书签（快速定位超大画布区域）", systemImage: "mappin.and.ellipse")
                    Label("实时缩放比例指示器与防误触锁定", systemImage: "lock.open")
                }
            }
            .navigationTitle("其他辅助工具")

        case .whatsNew:
            Form {
                Section("InkNote 2.5 新特性（对标 Prodrafts 官方手册）") {
                    Label("四种笔记形态：无限画布、竖直文稿、分页 PDF 批注、文本文稿", systemImage: "square.stack.3d.up")
                    Label("复习遮挡胶带（点击揭示答案）与可视化大头针定位", systemImage: "rectangle.fill.on.rectangle.fill")
                    Label("激光笔渐隐演示、几何形状工具与可编辑画布表格", systemImage: "wand.and.rays")
                    Label("课堂录音与多倍速回放 + 悬浮秒表与番茄倒计时", systemImage: "waveform")
                    Label("AI Learn 互动翻转闪卡练习 + 废纸篓防误删恢复", systemImage: "rectangle.on.rectangle.angled")
                }
            }
            .navigationTitle("新功能")

        case .about:
            Form {
                Section {
                    HStack {
                        Text("应用名称")
                        Spacer()
                        Text("InkNote")
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("版本")
                        Spacer()
                        Text("2.5.0 (iPadOS 原生)")
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("核心引擎")
                        Spacer()
                        Text("SwiftUI + PencilKit + Vision")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("关于")
        }
    }

    private func runBatchOCR() {
        isRunningBatchOCR = true
        let allDrafts = store.drafts
        Task {
            for draft in allDrafts {
                let drawing = store.loadDrawing(for: draft.id)
                let recognized = await HandwritingOCRService.recognizeText(from: drawing, darkCanvas: draft.canvasTheme.isDark)
                var updated = draft
                updated.recognizedText = recognized
                await MainActor.run {
                    store.updateDraft(updated, bumpDate: false)
                }
            }
            await MainActor.run {
                isRunningBatchOCR = false
                statusBanner = "已完成 \(allDrafts.count) 篇草稿的离线手写索引！"
            }
        }
    }
}
