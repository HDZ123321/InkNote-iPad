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
        case aiProvider
        case aiCapabilities
        case aiOutline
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
                        Toggle("", isOn: settingBinding(\.pencilOnly))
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
            .background(Color(uiColor: .secondarySystemBackground).opacity(0.45))
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    closeButton
                }
            }
            .navigationDestination(for: SettingsDestination.self) { dest in
                destinationView(for: dest)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            closeButton
                        }
                    }
            }
            .onAppear {
                cacheSize = store.cacheSizeDescription()
                if let initial = initialSection, navigationPath.isEmpty {
                    navigationPath = [initial]
                }
            }
        }
    }

    private var closeButton: some View {
        Button {
            dismiss()
        } label: {
            Image(systemName: "xmark")
                .font(.subheadline.bold())
                .foregroundStyle(.primary)
                .frame(width: 32, height: 32)
                .liquidGlassCircle(interactive: true)
        }
        .buttonStyle(.plain)
    }

    private func settingBinding<T>(_ keyPath: WritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(
            get: { store.settings[keyPath: keyPath] },
            set: {
                store.settings[keyPath: keyPath] = $0
                store.saveSettings()
            }
        )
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

    // MARK: - Sub-pages (Matching All 10 Prodrafts Screenshots 1:1)

    @ViewBuilder
    private func destinationView(for destination: SettingsDestination) -> some View {
        switch destination {

        // 1. 外观与显示 (Screenshot #6)
        case .appearance:
            Form {
                Section {
                    Picker("外观与显示", selection: settingBinding(\.appearanceMode)) {
                        ForEach(AppAppearanceMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    Toggle("状态栏", isOn: settingBinding(\.showStatusBar))
                    Toggle("笔盒", isOn: settingBinding(\.showPenBox))

                    Picker("笔样式", selection: settingBinding(\.penBoxStyle)) {
                        ForEach(PenBoxVisualStyle.allCases) { style in
                            Text(style.rawValue).tag(style)
                        }
                    }

                    // Live Visual Pen Style Preview (写实 vs 图标)
                    HStack(spacing: 16) {
                        Button {
                            store.settings.penBoxStyle = .realistic
                            store.saveSettings()
                        } label: {
                            VStack(spacing: 8) {
                                HStack(spacing: 10) {
                                    RealisticPenGraphicView(tool: .pen, accentColor: .blue, isSelected: true)
                                    RealisticPenGraphicView(tool: .fountainPen, accentColor: .red, isSelected: false)
                                    RealisticPenGraphicView(tool: .highlighter, accentColor: .orange, isSelected: false)
                                }
                                .frame(height: 44)
                                Text("写实")
                                    .font(.caption.weight(store.settings.penBoxStyle == .realistic ? .bold : .regular))
                                    .foregroundStyle(store.settings.penBoxStyle == .realistic ? Color.accentColor : .secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 12)
                                    .strokeBorder(store.settings.penBoxStyle == .realistic ? Color.accentColor : Color.clear, lineWidth: 2)
                            )
                        }
                        .buttonStyle(.plain)

                        Button {
                            store.settings.penBoxStyle = .icon
                            store.saveSettings()
                        } label: {
                            VStack(spacing: 8) {
                                HStack(spacing: 12) {
                                    Image(systemName: "pencil.tip")
                                        .foregroundStyle(.blue)
                                        .padding(6)
                                        .background(Color.blue.opacity(0.12), in: Circle())
                                    Image(systemName: "scribble.variable")
                                        .foregroundStyle(.red)
                                    Image(systemName: "highlighter")
                                        .foregroundStyle(.orange)
                                }
                                .font(.body)
                                .frame(height: 44)
                                Text("图标")
                                    .font(.caption.weight(store.settings.penBoxStyle == .icon ? .bold : .regular))
                                    .foregroundStyle(store.settings.penBoxStyle == .icon ? Color.accentColor : .secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 12)
                                    .strokeBorder(store.settings.penBoxStyle == .icon ? Color.accentColor : Color.clear, lineWidth: 2)
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    Picker("您喜欢的圆角样式", selection: settingBinding(\.toolbarCornerStyle)) {
                        ForEach(ToolbarCornerStyle.allCases) { style in
                            Text(style.rawValue).tag(style)
                        }
                    }

                    // Live Corner Style Preview (半圆 vs 圆角)
                    HStack(spacing: 14) {
                        Button {
                            store.settings.toolbarCornerStyle = .capsule
                            store.saveSettings()
                        } label: {
                            Capsule()
                                .fill(Color.accentColor.opacity(0.18))
                                .frame(height: 36)
                                .overlay(
                                    Capsule().stroke(store.settings.toolbarCornerStyle == .capsule ? Color.accentColor : .clear, lineWidth: 2)
                                )
                        }
                        .buttonStyle(.plain)

                        Button {
                            store.settings.toolbarCornerStyle = .rounded
                            store.saveSettings()
                        } label: {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.accentColor.opacity(0.18))
                                .frame(height: 36)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .stroke(store.settings.toolbarCornerStyle == .rounded ? Color.accentColor : .clear, lineWidth: 2)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 4)
                }

                Section("新建草稿默认画布与纹理") {
                    Picker("默认画布配色", selection: settingBinding(\.defaultCanvasTheme)) {
                        ForEach(CanvasTheme.allCases) { theme in
                            Text(theme.displayName).tag(theme)
                        }
                    }
                    Picker("默认纸张样式", selection: settingBinding(\.defaultPaperStyle)) {
                        ForEach(PaperStyle.allCases) { style in
                            Label(style.displayName, systemImage: style.systemImage).tag(style)
                        }
                    }
                }
            }
            .navigationTitle("外观与显示")

        // 2. 书写与工具 (Screenshots #5 & #7)
        case .writingTools:
            Form {
                Section("笔与书写") {
                    Toggle(isOn: settingBinding(\.showNativePencilBar)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("显示原生笔")
                            Text("是否显示系统 Pencil 工具栏")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Toggle(isOn: settingBinding(\.perfectShapeEnabled)) {
                        Text("完美形状")
                    }

                    Toggle(isOn: settingBinding(\.handwritingBeautify)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("手写美化")
                            Text("自动优化新写入文字的整齐度，并尽量保留原有书写风格")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Toggle("马克笔的混合模式", isOn: settingBinding(\.markerBlendMode))
                }

                Section("橡皮擦") {
                    Picker("涂抹擦除", selection: settingBinding(\.scribbleEraseMode)) {
                        ForEach(ScribbleEraseMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }

                    Toggle(isOn: settingBinding(\.eraserAutoDeselect)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("自动取消选择")
                            Text("橡皮擦抹一笔后自动切回上一支常用笔")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Toggle("轻捏时临时擦除", isOn: settingBinding(\.squeezeTempErase))
                }

                Section("手写字体") {
                    Picker("手写字体", selection: settingBinding(\.handwritingFont)) {
                        ForEach(HandwritingFontChoice.allCases) { font in
                            Text(font.rawValue).tag(font)
                        }
                    }

                    Toggle(isOn: settingBinding(\.smartFontSizeAlign)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("智能字号对齐")
                            Text("美化后的字号与上次相差不超过 5 pt 时，沿用上次的字号。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Stepper("默认字号：\(Int(store.settings.defaultFontSize)) pt", value: settingBinding(\.defaultFontSize), in: 14...36, step: 2)
                }
            }
            .navigationTitle("书写与工具")

        // 3. 手势与操作 (Screenshot #4)
        case .gestures:
            Form {
                Section {
                    HStack {
                        Text(store.settings.pencilOnly ? "防误触已打开" : "防误触已关闭")
                        Spacer()
                        Text("书写时，不允许滑动或缩放画布")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Picker("画布撤销操作", selection: settingBinding(\.undoGesture)) {
                        ForEach(UndoGestureMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                }

                Section {
                    Toggle(isOn: settingBinding(\.presentationTouchDots)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("演示模式")
                            Text("在触摸屏幕时，显示触碰点")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("通用") {
                    Toggle(isOn: settingBinding(\.lockScaleRatio)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("锁定比例尺")
                            Text("屏幕方向锁定，锁定方向同时锁定缩放比例")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Picker("画布滑动灵敏度", selection: settingBinding(\.scrollSensitivity)) {
                        ForEach(CanvasScrollSensitivity.allCases) { sens in
                            Text(sens.rawValue).tag(sens)
                        }
                    }

                    Toggle("显示左下角缩放指示器", isOn: settingBinding(\.showZoomBadge))
                }

                Section {
                    Toggle(isOn: settingBinding(\.keepScreenAwake)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("保持屏幕活跃")
                            Text("开启时，会忽略 iOS 睡眠计时器")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("手势与操作")

        // 4. 编辑与媒体 (Screenshots #1 & #3)
        case .media:
            Form {
                Section {
                    Toggle("自动对齐矫正", isOn: settingBinding(\.autoAlignSnap))
                    Toggle(isOn: settingBinding(\.showAlignmentGuides)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("参考线")
                            Text("打开后，将智能显示对齐参考线")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("默认媒体选项") {
                    Toggle("圆角", isOn: settingBinding(\.mediaRoundedCorners))

                    Toggle(isOn: settingBinding(\.compressImagesInfinite)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("压缩添加的图片 (无限文稿)")
                            Text("压缩将占用更小的内存，但可能会损失一些清晰度，应用于无限文稿")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Toggle(isOn: settingBinding(\.compressImagesNotes)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("压缩添加的图片 (笔记)")
                            Text("压缩将占用更小的内存，但可能会损失一些清晰度，应用于笔记/PDF")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Toggle(isOn: settingBinding(\.gifPauseByDefault)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("GIF 支持暂停或者播放")
                            Text("如果打开，默认 GIF 将是暂停")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("扫描文稿") {
                    Picker("图片排布方向", selection: settingBinding(\.scanLayoutDirection)) {
                        ForEach(ScanLayoutDirection.allCases) { dir in
                            Text(dir.rawValue).tag(dir)
                        }
                    }
                }
            }
            .navigationTitle("编辑与媒体")

        // 5. AI 设置 (Screenshot #2)
        case .ai:
            Form {
                Section {
                    NavigationLink(value: SettingsDestination.aiProvider) {
                        HStack {
                            Text("AI 服务")
                            Spacer()
                            Text(store.settings.aiAPIKey.isEmpty ? "待配置" : store.settings.aiModel)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section {
                    Picker("回复风格", selection: settingBinding(\.aiReplyStyle)) {
                        ForEach(AIReplyStyle.allCases) { style in
                            Text(style.rawValue).tag(style)
                        }
                    }
                } header: {
                    Text("聊天偏好")
                } footer: {
                    Text("仅影响普通聊天。简洁突出重点，深入展开分析；不会开启深度思考。")
                }

                Section {
                    Picker("套索引用方式", selection: settingBinding(\.aiLassoReferenceMode)) {
                        ForEach(LassoReferenceMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                }

                Section {
                    NavigationLink(value: SettingsDestination.aiCapabilities) {
                        Text("管理 AI 能力")
                            .foregroundStyle(Color.accentColor)
                    }
                    NavigationLink(value: SettingsDestination.aiOutline) {
                        Text("AI 大纲偏好设置")
                    }
                }

                Section {
                    Text("AI 助手支持任何 OpenAI 兼容接口（OpenAI / DeepSeek / Gemini / 本地 Ollama），你的 API Key 与笔记数据均保存在 iPad 本地，不会经过中转服务器。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("AI 服务与隐私")
                }
            }
            .navigationTitle("AI 设置")

        case .aiProvider:
            Form {
                Section("OpenAI 兼容接口配置") {
                    TextField("Base URL", text: settingBinding(\.aiBaseURL))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("API Key (sk-...)", text: settingBinding(\.aiAPIKey))
                    TextField("模型名称", text: settingBinding(\.aiModel))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section("快捷预设") {
                    Button("OpenAI (gpt-4o-mini)") {
                        store.settings.aiBaseURL = "https://api.openai.com/v1"
                        store.settings.aiModel = "gpt-4o-mini"
                        store.saveSettings()
                    }
                    Button("DeepSeek (deepseek-chat)") {
                        store.settings.aiBaseURL = "https://api.deepseek.com/v1"
                        store.settings.aiModel = "deepseek-chat"
                        store.saveSettings()
                    }
                    Button("Gemini OpenAI 兼容 (gemini-2.5-flash)") {
                        store.settings.aiBaseURL = "https://generativelanguage.googleapis.com/v1beta/openai"
                        store.settings.aiModel = "gemini-2.5-flash"
                        store.saveSettings()
                    }
                }
            }
            .navigationTitle("AI 服务")

        case .aiCapabilities:
            Form {
                Section("选择在 AI 助手中显示的快捷指令") {
                    ForEach(AIQuickAction.allCases) { action in
                        Toggle(isOn: Binding(
                            get: { !store.settings.aiDisabledActions.contains(action.rawValue) },
                            set: { enabled in
                                if enabled {
                                    store.settings.aiDisabledActions.removeAll { $0 == action.rawValue }
                                } else if !store.settings.aiDisabledActions.contains(action.rawValue) {
                                    store.settings.aiDisabledActions.append(action.rawValue)
                                }
                                store.saveSettings()
                            }
                        )) {
                            Label(action.title, systemImage: action.systemImage)
                        }
                    }
                }
            }
            .navigationTitle("管理 AI 能力")

        case .aiOutline:
            Form {
                Stepper("生成大纲最大层级：\(store.settings.aiOutlineMaxDepth) 级", value: settingBinding(\.aiOutlineMaxDepth), in: 2...5)
            }
            .navigationTitle("AI 大纲偏好设置")

        // 6. 思维导图和流程图 (Screenshot #10)
        case .mindMap:
            Form {
                Section {
                    Picker("连接样式", selection: settingBinding(\.mindMapConnectorStyle)) {
                        ForEach(MindMapConnectorStyle.allCases) { s in
                            Text(s.rawValue).tag(s)
                        }
                    }

                    Picker("添加节点样式", selection: settingBinding(\.mindMapNewNodeStyle)) {
                        ForEach(MindMapNewNodeStyle.allCases) { s in
                            Text(s.rawValue).tag(s)
                        }
                    }

                    Picker("紧凑程度", selection: settingBinding(\.mindMapDensity)) {
                        ForEach(MindMapDensity.allCases) { d in
                            Text(d.rawValue).tag(d)
                        }
                    }
                } footer: {
                    Text("思维导图默认选项")
                }

                Section {
                    Toggle("显示连接符", isOn: settingBinding(\.mindMapShowConnectors))
                } footer: {
                    Text("脑图选项")
                }
            }
            .navigationTitle("思维导图和流程图")

        // 7. 手写识别与搜索 (Screenshot #9)
        case .handwritingOCR:
            Form {
                Section {
                    Toggle("手写识别与搜索 (无限文稿)", isOn: settingBinding(\.ocrInfiniteEnabled))
                    Toggle("手写识别与搜索 (笔记)", isOn: settingBinding(\.ocrNotesEnabled))
                } header: {
                    Text("该功能可能导致发热和耗电！")
                } footer: {
                    Text("⚠️ 重要提示：\n开启后支持搜索手写和拉直笔迹。需要注意的是，启用该功能后，体积较大的手写内容会涉及很多实时计算，可能出现发热或耗电加快甚至闪退的情况，请按需开启。")
                }

                Section {
                    Button {
                        runBatchOCR()
                    } label: {
                        HStack {
                            Text("立即对所有草稿建立离线手写索引")
                            Spacer()
                            if isRunningBatchOCR { ProgressView() }
                        }
                    }
                    .disabled(isRunningBatchOCR)
                }
            }
            .navigationTitle("手写识别与搜索")

        // 8. 其他辅助工具 (Screenshot #8)
        case .utilities:
            Form {
                Section {
                    Toggle("标尺", isOn: settingBinding(\.showRulerTool))
                    Toggle("PPT 视图", isOn: settingBinding(\.enablePPTView))
                } footer: {
                    Text("开启「标尺」会在画布上显示可自由拖动和双指旋转的半透明标尺；开启「PPT 视图」可在画布右上角菜单一键进入基于大头针的逐帧演示模式。")
                }
            }
            .navigationTitle("其他辅助工具")

        case .whatsNew:
            Form {
                Section("InkNote 3.0 液态玻璃版") {
                    Label("原生 iPadOS 26 Liquid Glass 实时折射工具栏与悬浮卡片", systemImage: "sparkles.rectangle.stack")
                    Label("写实笔盒 vs 图标笔盒实时切换 & 工具栏圆角样式自定义", systemImage: "paintbrush")
                    Label("完整 8 大 Prodrafts 设置子页面，开关全部真实生效", systemImage: "slider.horizontal.3")
                    Label("可拖动/旋转玻璃标尺 & 基于大头针的 PPT 演示视图", systemImage: "ruler")
                    Label("四大文稿形态（无限/竖直/分页 PDF/文本文稿）全支持", systemImage: "square.stack.3d.up")
                }
            }
            .navigationTitle("新功能")

        case .about:
            Form {
                Section {
                    HStack {
                        Text("应用名称")
                        Spacer()
                        Text("InkNote").foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("版本")
                        Spacer()
                        Text("3.0.0 (Liquid Glass · iPadOS 26)").foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("核心引擎")
                        Spacer()
                        Text("SwiftUI + PencilKit + PDFKit + Vision").foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("关于")
        }
    }

    private func runBatchOCR() {
        isRunningBatchOCR = true
        let allDrafts = store.drafts.filter { !$0.isTrashed }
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
