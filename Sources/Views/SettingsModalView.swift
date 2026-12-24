import SwiftUI
import UIKit

struct SettingsModalView: View {
    @EnvironmentObject private var store: DraftStore
    @ObservedObject private var diagnostics = DiagnosticsService.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    var initialSection: SettingsDestination? = nil

    @State private var cacheSize: String = "计算中..."
    @State private var statusBanner: String?
    @State private var isRunningBatchOCR = false
    @State private var batchOCRStatus: String? = nil
    @State private var batchOCRTask: Task<Void, Never>? = nil
    @State private var isTestingAI = false
    @State private var aiTestResult: (ok: Bool, text: String)? = nil
    @State private var aiTestTask: Task<Void, Never>? = nil
    @State private var debouncedSaveTask: Task<Void, Never>? = nil
    @State private var navigationPath: [SettingsDestination] = []

    private var appVersionDisplayString: String {
        let marketing = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "5.1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "41"
        return "\(marketing) (Build \(build))"
    }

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
        case diagnostics
        case whatsNew
        case about
    }

    var body: some View {
        NavigationStack(path: $navigationPath) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let banner = statusBanner {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                            Text(banner)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.primary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .settingsGlassSurface(colorScheme: colorScheme, cornerRadius: 16)
                    }

                    // Top 3-Tier Stylus & Palm-Rejection Mode Hero Card
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            settingsIconBadge(icon: store.settings.stylusInputMode.systemImage, tint: .blue)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("手写笔输入与防误触模式")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(store.settings.stylusInputMode.subtitle)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        LiquidGlassTravellingTabs(
                            items: StylusInputMode.allCases,
                            selection: settingBinding(\.stylusInputMode),
                            title: \.shortTitle,
                            compact: false
                        )
                        .frame(maxWidth: .infinity)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .settingsGlassSurface(colorScheme: colorScheme)

                    // 使用体验
                    sectionHeader("使用体验")
                    VStack(spacing: 0) {
                        settingsRow(icon: "sun.max.fill", tint: .orange, secondaryTint: .yellow, title: "外观与显示", destination: .appearance)
                        glassDivider
                        settingsRow(icon: "pencil.tip.crop.circle.fill", tint: .blue, secondaryTint: .cyan, title: "书写与工具", destination: .writingTools)
                        glassDivider
                        settingsRow(icon: "hand.tap.fill", tint: .teal, secondaryTint: .mint, title: "手势与操作", destination: .gestures)
                        glassDivider
                        settingsRow(icon: "photo.stack.fill", tint: .purple, secondaryTint: .pink, title: "编辑与媒体", destination: .media)
                    }
                    .settingsGlassSurface(colorScheme: colorScheme)

                    // AI 设置
                    VStack(spacing: 0) {
                        settingsRow(icon: "sparkles", tint: .indigo, secondaryTint: .cyan, title: "AI 设置", destination: .ai)
                    }
                    .settingsGlassSurface(colorScheme: colorScheme)

                    // 功能
                    sectionHeader("功能")
                    VStack(spacing: 0) {
                        settingsRow(icon: "point.3.connected.trianglepath.dotted", tint: .green, secondaryTint: .teal, title: "思维导图和流程图", destination: .mindMap)
                        glassDivider
                        settingsRow(icon: "text.viewfinder", tint: .cyan, secondaryTint: .blue, title: "手写识别与搜索", destination: .handwritingOCR)
                        glassDivider
                        settingsRow(icon: "ruler.fill", tint: .orange, secondaryTint: .red, title: "其他辅助工具", destination: .utilities)
                        glassDivider
                        diagnosticsSettingsRow
                    }
                    .settingsGlassSurface(colorScheme: colorScheme)

                    // 清理缓存（液态玻璃滑动确认）
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 14) {
                            settingsIconBadge(icon: "trash.fill", tint: .pink)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("清理临时缓存")
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(.primary)
                                Text("清理导出缓存并重建画布缩略图，不会删除您的草稿")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(cacheSize)
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Color.primary.opacity(0.07), in: Capsule())
                        }

                        LiquidGlassSlideToConfirm(
                            title: "向右滑动清理缓存",
                            successTitle: "已清理并重建缩略图",
                            icon: "sparkles",
                            tint: .pink
                        ) {
                            cacheSize = "清理中..."
                            store.clearCache {
                                Task { @MainActor in
                                    cacheSize = await store.cacheSizeDescriptionAsync()
                                }
                            }
                            statusBanner = "已清理临时导出缓存、孤立媒体并重建缩略图。"
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .settingsGlassSurface(colorScheme: colorScheme)

                    // 新功能 & 关于
                    VStack(spacing: 0) {
                        settingsRow(icon: "wand.and.stars", tint: .orange, secondaryTint: .pink, title: "新功能", destination: .whatsNew)
                        glassDivider
                        settingsRow(icon: "info.circle.fill", tint: .blue, secondaryTint: .indigo, title: "关于", destination: .about)
                    }
                    .settingsGlassSurface(colorScheme: colorScheme)
                }
                .padding(20)
            }
            .scrollContentBackground(.hidden)
            .background(settingsLiquidGlassBackdrop)
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    closeButton
                }
            }
            .navigationDestination(for: SettingsDestination.self) { dest in
                destinationView(for: dest)
                    .scrollContentBackground(.hidden)
                    .background(settingsLiquidGlassBackdrop)
                    .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            closeButton
                        }
                    }
            }
            .onAppear {
                Task { @MainActor in
                    cacheSize = await store.cacheSizeDescriptionAsync()
                }
                if let initial = initialSection, navigationPath.isEmpty {
                    navigationPath = [initial]
                }
            }
            .onDisappear {
                if debouncedSaveTask != nil {
                    debouncedSaveTask?.cancel()
                    debouncedSaveTask = nil
                    store.saveSettings()
                }
                batchOCRTask?.cancel()
                batchOCRTask = nil
                aiTestTask?.cancel()
                aiTestTask = nil
                isRunningBatchOCR = false
            }
        }
        .background(settingsLiquidGlassBackdrop)
    }

    // MARK: - Liquid Glass Styling Helpers

    private var settingsLiquidGlassBackdrop: some View {
        ZStack {
            LiquidGlassAmbientMeshBackdrop(intensity: 0.78)
            Rectangle().fill(.ultraThinMaterial)
        }
        .ignoresSafeArea()
    }

    private var glassRowFill: Color {
        colorScheme == .dark ? Color.white.opacity(0.08) : Color.white.opacity(0.62)
    }

    private var glassDivider: some View {
        Divider()
            .opacity(colorScheme == .dark ? 0.25 : 0.45)
            .padding(.leading, 60)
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

    private func settingsIconBadge(icon: String, tint: Color, secondaryTint: Color? = nil) -> some View {
        LiquidGlassIconBadge(
            systemName: icon,
            tint: tint,
            secondaryTint: secondaryTint,
            size: 32,
            iconScale: 0.46,
            cornerRadius: 9.5
        )
    }

    private func settingBinding<T>(_ keyPath: WritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(
            get: { store.settings[keyPath: keyPath] },
            set: {
                store.settings[keyPath: keyPath] = $0
                store.saveSettings()
                DiagnosticsService.shared.applySettings(store.settings)
            }
        )
    }

    private func debouncedTextBinding(_ keyPath: WritableKeyPath<AppSettings, String>) -> Binding<String> {
        Binding(
            get: { store.settings[keyPath: keyPath] },
            set: { newValue in
                store.settings[keyPath: keyPath] = newValue
                debouncedSaveTask?.cancel()
                debouncedSaveTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    guard !Task.isCancelled else { return }
                    store.saveSettings()
                    debouncedSaveTask = nil
                }
            }
        )
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.leading, 12)
            .padding(.bottom, -10)
    }

    private var diagnosticsSettingsRow: some View {
        let hasCrash = diagnostics.lastCrashSummary != nil
        let hasHitches = diagnostics.hitchCount > 0
        return NavigationLink(value: SettingsDestination.diagnostics) {
            HStack(spacing: 14) {
                settingsIconBadge(icon: "gauge.with.dots.needle.67percent", tint: .mint)
                Text("性能与诊断日志")
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                Spacer()
                if hasCrash {
                    Label("异常退出", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.red)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.red.opacity(0.14), in: Capsule())
                } else if hasHitches {
                    Text("\(diagnostics.hitchCount) 卡顿")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.orange.opacity(0.14), in: Capsule())
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func glassToggleRow(
        _ title: String,
        subtitle: String? = nil,
        isOn: Binding<Bool>,
        tint: Color = Color(red: 0.20, green: 0.78, blue: 0.35)
    ) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.55)
                withAnimation(InkMotion.glassPress) {
                    isOn.wrappedValue.toggle()
                }
            }

            LiquidGlassSwitch(isOn: isOn, tint: tint, compact: true)
        }
        .padding(.vertical, 2)
    }

    private func settingsRow(icon: String, tint: Color, secondaryTint: Color? = nil, title: String, destination: SettingsDestination) -> some View {
        NavigationLink(value: destination) {
            HStack(spacing: 14) {
                settingsIconBadge(icon: icon, tint: tint, secondaryTint: secondaryTint)
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Sub-pages (Full Liquid Glass Forms)

    @ViewBuilder
    private func destinationView(for destination: SettingsDestination) -> some View {
        switch destination {

        // 1. 外观与显示
        case .appearance:
            Form {
                Section("液态玻璃 3.0 光学引擎（Metal 3 · 动态天光）") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("光学折射质感")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Label("Metal 3", systemImage: "cpu.fill")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.cyan)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.cyan.opacity(0.14), in: Capsule())
                        }
                        LiquidGlassTravellingTabs(
                            items: LiquidGlassQualityMode.allCases,
                            selection: settingBinding(\.liquidGlassStyle),
                            title: \.rawValue,
                            compact: false
                        )
                        .frame(maxWidth: .infinity)
                        Text(store.settings.liquidGlassStyle.subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)

                    glassToggleRow(
                        "棱镜色散光边",
                        subtitle: "在玻璃双层倒角边缘呈现细微的 RGB 棱镜色散与双高光反射",
                        isOn: settingBinding(\.glassChromaticRim),
                        tint: .cyan
                    )

                    glassToggleRow(
                        "动态倾斜高光（陀螺仪光轴）",
                        subtitle: "轻晃 iPad 时玻璃高光与彩虹色散随真实重力光轴丝滑流转（后台零耗电）",
                        isOn: settingBinding(\.glassMotionTiltHighlight),
                        tint: .indigo
                    )

                    glassToggleRow(
                        "触控内发光与液态透镜物理",
                        subtitle: "开启按钮按压内发光、滑块与开关光学膨胀透镜、浮窗果冻牵引弹性",
                        isOn: settingBinding(\.glassInteractivePhysics),
                        tint: .blue
                    )

                    LiquidGlassLivePreviewStage()
                        .padding(.vertical, 4)
                }
                .listRowBackground(glassRowFill)

                Section {
                    Picker("外观与显示", selection: settingBinding(\.appearanceMode)) {
                        ForEach(AppAppearanceMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    glassToggleRow("状态栏", isOn: settingBinding(\.showStatusBar))
                    glassToggleRow("笔盒", isOn: settingBinding(\.showPenBox))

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
                                .frame(height: 46)
                                Text("写实")
                                    .font(.caption.weight(store.settings.penBoxStyle == .realistic ? .bold : .regular))
                                    .foregroundStyle(store.settings.penBoxStyle == .realistic ? Color.accentColor : .secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(store.settings.penBoxStyle == .realistic ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: store.settings.penBoxStyle == .realistic ? 2 : 1)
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
                                        .padding(7)
                                        .background(Color.blue.opacity(0.14), in: Circle())
                                    Image(systemName: "scribble.variable")
                                        .foregroundStyle(.red)
                                    Image(systemName: "highlighter")
                                        .foregroundStyle(.orange)
                                }
                                .font(.body.weight(.semibold))
                                .frame(height: 46)
                                Text("图标")
                                    .font(.caption.weight(store.settings.penBoxStyle == .icon ? .bold : .regular))
                                    .foregroundStyle(store.settings.penBoxStyle == .icon ? Color.accentColor : .secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(store.settings.penBoxStyle == .icon ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: store.settings.penBoxStyle == .icon ? 2 : 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    Picker("您喜欢的圆角样式", selection: settingBinding(\.toolbarCornerStyle)) {
                        ForEach(ToolbarCornerStyle.allCases) { style in
                            Text(style.rawValue).tag(style)
                        }
                    }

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
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.accentColor.opacity(0.18))
                                .frame(height: 36)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(store.settings.toolbarCornerStyle == .rounded ? Color.accentColor : .clear, lineWidth: 2)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 4)
                }
                .listRowBackground(glassRowFill)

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
                .listRowBackground(glassRowFill)
            }
            .navigationTitle("外观与显示")

        // 2. 书写与工具
        case .writingTools:
            Form {
                Section("笔与书写") {
                    glassToggleRow(
                        "显示原生笔",
                        subtitle: "是否显示系统 Pencil 工具栏",
                        isOn: settingBinding(\.showNativePencilBar)
                    )

                    glassToggleRow(
                        "完美形状",
                        subtitle: "画完直线、圆、矩形或箭头后停顿片刻自动规整为矢量图形",
                        isOn: settingBinding(\.perfectShapeEnabled)
                    )

                    glassToggleRow("马克笔的混合模式", isOn: settingBinding(\.markerBlendMode))
                }
                .listRowBackground(glassRowFill)

                Section("橡皮擦") {
                    Picker("默认擦除模式", selection: settingBinding(\.eraserMode)) {
                        ForEach(EraserBehaviorMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }

                    glassToggleRow(
                        "擦除粒子与渐隐动画",
                        subtitle: "擦除时展示橡皮光环、橡皮屑及笔迹渐隐效果",
                        isOn: settingBinding(\.eraserAnimationEnabled)
                    )

                    Picker("涂抹擦除", selection: settingBinding(\.scribbleEraseMode)) {
                        ForEach(ScribbleEraseMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }

                    glassToggleRow(
                        "自动取消选择",
                        subtitle: "橡皮擦抹一笔后自动切回上一支常用笔",
                        isOn: settingBinding(\.eraserAutoDeselect)
                    )

                    glassToggleRow("轻捏时临时擦除", isOn: settingBinding(\.squeezeTempErase))
                }
                .listRowBackground(glassRowFill)

                Section("手写字体") {
                    Picker("手写字体", selection: settingBinding(\.handwritingFont)) {
                        ForEach(HandwritingFontChoice.allCases) { font in
                            Text(font.rawValue).tag(font)
                        }
                    }

                    Stepper("默认字号：\(Int(store.settings.defaultFontSize)) pt", value: settingBinding(\.defaultFontSize), in: 14...36, step: 2)
                }
                .listRowBackground(glassRowFill)
            }
            .navigationTitle("书写与工具")

        // 3. 手势与操作
        case .gestures:
            Form {
                Section("手写笔与防误触") {
                    Picker("输入模式", selection: settingBinding(\.stylusInputMode)) {
                        ForEach(StylusInputMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }

                    Text(store.settings.stylusInputMode.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Picker("画布撤销操作", selection: settingBinding(\.undoGesture)) {
                        ForEach(UndoGestureMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                }
                .listRowBackground(glassRowFill)

                Section("通用") {
                    Picker("画布滑动灵敏度", selection: settingBinding(\.scrollSensitivity)) {
                        ForEach(CanvasScrollSensitivity.allCases) { sens in
                            Text(sens.rawValue).tag(sens)
                        }
                    }

                    glassToggleRow("显示左下角缩放指示器", isOn: settingBinding(\.showZoomBadge))
                }
                .listRowBackground(glassRowFill)

                Section {
                    glassToggleRow(
                        "保持屏幕活跃",
                        subtitle: "开启时，会忽略 iOS 睡眠计时器",
                        isOn: settingBinding(\.keepScreenAwake)
                    )
                }
                .listRowBackground(glassRowFill)
            }
            .navigationTitle("手势与操作")

        // 4. 编辑与媒体
        case .media:
            Form {
                Section {
                    glassToggleRow("自动对齐矫正", isOn: settingBinding(\.autoAlignSnap))
                    glassToggleRow(
                        "参考线",
                        subtitle: "打开后，将智能显示对齐参考线",
                        isOn: settingBinding(\.showAlignmentGuides)
                    )
                }
                .listRowBackground(glassRowFill)

                Section("默认媒体选项") {
                    glassToggleRow("圆角", isOn: settingBinding(\.mediaRoundedCorners))

                    glassToggleRow(
                        "压缩添加的图片 (无限文稿)",
                        subtitle: "压缩将占用更小的内存，但可能会损失一些清晰度，应用于无限文稿",
                        isOn: settingBinding(\.compressImagesInfinite)
                    )

                    glassToggleRow(
                        "压缩添加的图片 (笔记)",
                        subtitle: "压缩将占用更小的内存，但可能会损失一些清晰度，应用于笔记/PDF",
                        isOn: settingBinding(\.compressImagesNotes)
                    )
                }
                .listRowBackground(glassRowFill)

                Section("扫描文稿与导入贴图") {
                    Picker("默认多页排布方向", selection: settingBinding(\.scanLayoutDirection)) {
                        ForEach(ScanLayoutDirection.allCases) { dir in
                            Text(dir.rawValue).tag(dir)
                        }
                    }

                    glassToggleRow(
                        "导入 PDF / Word 时询问排布方向",
                        subtitle: "每次导入多页文档时弹出横向/竖向可视化排布选择器",
                        isOn: settingBinding(\.askImportLayoutDirection),
                        tint: .accentColor
                    )

                    if !store.settings.askImportLayoutDirection {
                        glassToggleRow(
                            "导入 PDF 默认贴入无限画布",
                            subtitle: "关闭时将默认以独立分页 PDF 笔记本方式打开",
                            isOn: settingBinding(\.defaultPDFImportAsCanvas),
                            tint: .indigo
                        )
                    }
                }
                .listRowBackground(glassRowFill)
            }
            .navigationTitle("编辑与媒体")

        // 5. AI 设置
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
                .listRowBackground(glassRowFill)

                Section {
                    Picker("回复风格", selection: settingBinding(\.aiReplyStyle)) {
                        ForEach(AIReplyStyle.allCases) { style in
                            Text(style.rawValue).tag(style)
                        }
                    }

                    Picker("默认窗口布局", selection: settingBinding(\.aiDefaultLayoutMode)) {
                        ForEach(AIPanelLayoutMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }

                    glassToggleRow(
                        "流式实时输出（打字机效果）",
                        subtitle: "边生成边显示，支持随时中断保留已生成内容",
                        isOn: settingBinding(\.aiStreamingEnabled),
                        tint: .accentColor
                    )

                    glassToggleRow(
                        "多模态画布 / 套索识图",
                        subtitle: "圈选题目或点「拍视野」时附带高清截图，模型不支持时自动回退 OCR",
                        isOn: settingBinding(\.aiVisionEnabled),
                        tint: .indigo
                    )
                } header: {
                    Text("聊天与 iPad 分屏偏好")
                } footer: {
                    Text("开启「右侧分屏」时，AI 抽屉会自动避让画布工具栏并支持左边缘拖拽调宽。")
                }
                .listRowBackground(glassRowFill)

                Section {
                    Picker("套索引用方式", selection: settingBinding(\.aiLassoReferenceMode)) {
                        ForEach(LassoReferenceMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                }
                .listRowBackground(glassRowFill)

                Section {
                    NavigationLink(value: SettingsDestination.aiCapabilities) {
                        Text("管理 AI 能力")
                    }
                    NavigationLink(value: SettingsDestination.aiOutline) {
                        Text("AI 大纲偏好设置")
                    }
                }
                .listRowBackground(glassRowFill)

                Section("网页版豆包（Doubao Web）") {
                    Picker("悬浮 AI 助手默认模式", selection: settingBinding(\.preferredAIMode)) {
                        ForEach(AIAssistantMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }

                    glassToggleRow("豆包使用原生液态玻璃界面（网页作为后端引擎）", isOn: settingBinding(\.doubaoNativeUIMode), tint: .accentColor)

                    glassToggleRow("豆包默认使用桌面端排版（完整扫码视图）", isOn: settingBinding(\.doubaoUseDesktopUA), tint: .indigo)

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("InkNote 专属豆包适配提示词")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Button("恢复默认") {
                                store.settings.doubaoCustomPrompt = AppSettings.defaultDoubaoAdaptationPrompt
                                store.saveSettings()
                            }
                            .buttonStyle(.borderless)
                            .font(.caption.weight(.semibold))
                        }

                        TextEditor(text: debouncedTextBinding(\.doubaoCustomPrompt))
                            .font(.caption)
                            .frame(minHeight: 110)
                            .scrollContentBackground(.hidden)
                            .padding(8)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .padding(.vertical, 4)
                }
                .listRowBackground(glassRowFill)

                Section {
                    Text("AI 助手支持 OpenAI 兼容 API 与内置网页版豆包（持久化扫码登录）。你的 API Key、豆包登录 Cookie 与笔记数据均仅保存在本地 iPad。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("AI 服务与隐私")
                }
                .listRowBackground(glassRowFill)
            }
            .navigationTitle("AI 设置")

        case .aiProvider:
            Form {
                Section("OpenAI 兼容接口配置") {
                    TextField("Base URL", text: debouncedTextBinding(\.aiBaseURL))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("API Key (sk-...)", text: debouncedTextBinding(\.aiAPIKey))
                    TextField("模型名称", text: debouncedTextBinding(\.aiModel))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button {
                        debouncedSaveTask?.cancel()
                        debouncedSaveTask = nil
                        store.saveSettings()
                        runAIConnectionTest()
                    } label: {
                        HStack(spacing: 8) {
                            if isTestingAI {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "bolt.horizontal.circle.fill")
                                    .foregroundStyle(Color.accentColor)
                            }
                            Text(isTestingAI ? "正在测试接口连通性..." : "测试接口连接")
                                .fontWeight(.semibold)
                        }
                    }
                    .disabled(isTestingAI || store.settings.aiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if let res = aiTestResult {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: res.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(res.ok ? .green : .orange)
                            Text(res.text)
                                .font(.caption)
                                .foregroundStyle(res.ok ? .primary : .secondary)
                        }
                    }
                }
                .listRowBackground(glassRowFill)

                Section("快捷预设（支持视觉识图与深度推理）") {
                    Button("OpenAI (gpt-4o-mini · 支持识图)") {
                        store.settings.aiBaseURL = "https://api.openai.com/v1"
                        store.settings.aiModel = "gpt-4o-mini"
                        store.saveSettings()
                    }
                    Button("OpenAI 旗舰视觉 (gpt-4o)") {
                        store.settings.aiBaseURL = "https://api.openai.com/v1"
                        store.settings.aiModel = "gpt-4o"
                        store.saveSettings()
                    }
                    Button("DeepSeek 对话 (deepseek-chat)") {
                        store.settings.aiBaseURL = "https://api.deepseek.com/v1"
                        store.settings.aiModel = "deepseek-chat"
                        store.saveSettings()
                    }
                    Button("DeepSeek 推理 (deepseek-reasoner · 思考过程)") {
                        store.settings.aiBaseURL = "https://api.deepseek.com/v1"
                        store.settings.aiModel = "deepseek-reasoner"
                        store.saveSettings()
                    }
                    Button("Gemini OpenAI 兼容 (gemini-2.5-flash · 支持识图)") {
                        store.settings.aiBaseURL = "https://generativelanguage.googleapis.com/v1beta/openai"
                        store.settings.aiModel = "gemini-2.5-flash"
                        store.saveSettings()
                    }
                    Button("通义千问视觉 (qwen-vl-max)") {
                        store.settings.aiBaseURL = "https://dashscope.aliyuncs.com/compatible-mode/v1"
                        store.settings.aiModel = "qwen-vl-max"
                        store.saveSettings()
                    }
                    Button("Kimi / Moonshot (moonshot-v1-8k)") {
                        store.settings.aiBaseURL = "https://api.moonshot.cn/v1"
                        store.settings.aiModel = "moonshot-v1-8k"
                        store.saveSettings()
                    }
                    Button("火山豆包 Ark (doubao-1-5-pro-32k)") {
                        store.settings.aiBaseURL = "https://ark.cn-beijing.volces.com/api/v3"
                        store.settings.aiModel = "doubao-1-5-pro-32k"
                        store.saveSettings()
                    }
                }
                .listRowBackground(glassRowFill)
            }
            .navigationTitle("AI 服务")

        case .aiCapabilities:
            Form {
                Section("选择在 AI 助手中显示的快捷指令") {
                    ForEach(AIQuickAction.allCases) { action in
                        HStack(spacing: 12) {
                            Label(action.title, systemImage: action.systemImage)
                            Spacer(minLength: 8)
                            LiquidGlassSwitch(
                                isOn: Binding(
                                    get: { !store.settings.aiDisabledActions.contains(action.rawValue) },
                                    set: { enabled in
                                        if enabled {
                                            store.settings.aiDisabledActions.removeAll { $0 == action.rawValue }
                                        } else if !store.settings.aiDisabledActions.contains(action.rawValue) {
                                            store.settings.aiDisabledActions.append(action.rawValue)
                                        }
                                        store.saveSettings()
                                    }
                                ),
                                tint: .indigo,
                                compact: true
                            )
                        }
                        .padding(.vertical, 2)
                    }
                }
                .listRowBackground(glassRowFill)
            }
            .navigationTitle("管理 AI 能力")

        case .aiOutline:
            Form {
                Section {
                    Stepper("生成大纲最大层级：\(store.settings.aiOutlineMaxDepth) 级", value: settingBinding(\.aiOutlineMaxDepth), in: 2...5)
                }
                .listRowBackground(glassRowFill)
            }
            .navigationTitle("AI 大纲偏好设置")

        // 6. 思维导图和流程图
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
                .listRowBackground(glassRowFill)

                Section {
                    glassToggleRow("显示连接符", isOn: settingBinding(\.mindMapShowConnectors))
                } footer: {
                    Text("脑图选项")
                }
                .listRowBackground(glassRowFill)
            }
            .navigationTitle("思维导图和流程图")

        // 7. 手写识别与搜索
        case .handwritingOCR:
            Form {
                Section {
                    glassToggleRow("手写识别与搜索 (无限文稿)", isOn: settingBinding(\.ocrInfiniteEnabled), tint: .cyan)
                    glassToggleRow("手写识别与搜索 (笔记)", isOn: settingBinding(\.ocrNotesEnabled), tint: .cyan)
                } header: {
                    Text("该功能可能导致发热和耗电！")
                } footer: {
                    Text("⚠️ 重要提示：\n开启后支持搜索手写和拉直笔迹。需要注意的是，启用该功能后，体积较大的手写内容会涉及很多实时计算，可能出现发热或耗电加快甚至闪退的情况，请按需开启。")
                }
                .listRowBackground(glassRowFill)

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

                    if let batchOCRStatus {
                        HStack(spacing: 8) {
                            Image(systemName: isRunningBatchOCR ? "hourglass" : "checkmark.circle.fill")
                                .foregroundStyle(isRunningBatchOCR ? .orange : .green)
                            Text(batchOCRStatus)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .listRowBackground(glassRowFill)
            }
            .navigationTitle("手写识别与搜索")

        // 8. 其他辅助工具
        case .utilities:
            Form {
                Section {
                    glassToggleRow("标尺", isOn: settingBinding(\.showRulerTool), tint: .orange)
                    glassToggleRow("PPT 视图", isOn: settingBinding(\.enablePPTView), tint: .orange)
                } footer: {
                    Text("开启「标尺」会呼出原生 PencilKit 标尺（支持双指自由旋转并沿尺边直画精准直线）；开启「PPT 视图」可在画布右上角菜单一键进入基于大头针的逐帧演示模式。")
                }
                .listRowBackground(glassRowFill)
            }
            .navigationTitle("其他辅助工具")

        // 9. 性能与诊断日志
        case .diagnostics:
            DiagnosticsLogView()

        case .whatsNew:
            Form {
                Section("InkNote 5.1.0 全量深度检修 · 画布/AI/公式/导入导出/液态玻璃全方位加固") {
                    Label("液态玻璃 3.0 光学内核与交互修复：修正 Metal 3 着色器光轴方向与纯白过曝饱和问题，补齐 Reduce Transparency / 高对比度适配、滑块与确认轨竖滑让权、切后台停流光省电与 VoiceOver 无障碍动作", systemImage: "sparkles.rectangle.stack.fill")
                    Label("数据零丢失与防 Watchdog 闪退架构：Keychain 错误码精准区分锁屏暂不可用，元数据滚动双备份 + 模型容错解码防损坏丢稿，切后台全异步刷盘消除 0x8badf00d，设置落盘差量防抖、后台孤儿文件自动回收与深度链接跳转", systemImage: "lock.shield.fill")
                    Label("无限画布、手写笔与全卡片引擎大修：修复收起导航球回弹、替换原生 PencilKit 标尺、禁止涂抹误擦荧光笔、消除低倍率画布失控扩张、补齐旋转后缩放方向映射、按弧长重采样与顶点锚定提升完美图形拟合精度", systemImage: "pencil.and.outline")
                    Label("AI 双引擎与原生矢量排版满血进化：修复豆包新一轮回退抓取旧答案、嵌套真分数与 .pstrut 单下标还原、不定积分防误伤、AI 多图白底压缩防黑底/413、原生数学引擎扩展 \\boxed/\\overset/\\binom/\\ce 与单遍 Markdown+LaTeX 混排", systemImage: "function")
                    Label("PDF/Word/Markdown/导出与浮窗全面打磨：分页 PDF 捏合防漂移 + 后台抽文本 + 退出释放内存、Markdown 全功能预览与矢量公式、PDF 导出 14400pt 合规缩放 + 矢量导图/AI卡片/美化公式、3D 翻牌闪卡与科学计算器全边界修复", systemImage: "doc.richtext.fill")
                }
                .listRowBackground(glassRowFill)

                Section("InkNote 5.0.1 真分数与定积分四层无损提取 · 行内矢量混排 · 学习卡片前端重构") {
                    Label("彻底根治分数与积分粘连（如 7/3 变 73、∫12x2dx）：豆包网页引擎升级四层无损提取——真实 DOM React Fiber 源码直取、完整 MathML (<munderover>/<munder>/<mfrac>)、以及纯视觉 .katex-html 按 CSS top 物理坐标逆向 AST 还原器，分数、上下标、根号与矩阵 100% 精准还原为标准 LaTeX", systemImage: "function")
                    Label("行内图文 + 矢量真分数流式混排（InlineMathRichTextView）：无论独立公式行（单 $ 与双 $$ 自动识别）还是嵌入步骤文字中的行内分数、定积分求值竖线（\\Big|_1^2）与多行对齐推导（aligned），均以出版级上下横线矢量分数渲染，并彻底修复中文紧贴标点导致 **[1,2]** 星号裸露的问题", systemImage: "text.badge.checkmark")
                    Label("AI 前端面板视觉质感大升级：彩色学习卡片移除外层冗余灰底套娃（横向阅读空间立增 26pt），豆包顶部引擎栏收拢为清爽单行胶囊释放更多视野，增强关键步骤时间轴导引线、最终结论翡翠绿高亮徽章与每轮强约束 LaTeX 输出护栏", systemImage: "rectangle.3.group.fill")
                }
                .listRowBackground(glassRowFill)

                Section("InkNote 5.0.0 原生矢量数学排版 · AI 彩色学习卡片贴画布 · 豆包深度闭环") {
                    Label("出版级原生矢量数学排版引擎（NativeMathFormulaView）：纯 SwiftUI 递归 LaTeX 引擎，零 WebView 内存负担、放大 500% 全矢量无锯齿；支持真水平分数线（\\frac）、矢量根号盖帽（\\sqrt[n]）、大积分/求和/极限上下限堆栈、任意字母上下标、矩阵与分段函数括号，全面覆盖画布公式卡片、公式录入实时预览与 AI 气泡公式", systemImage: "function")
                    Label("AI 视觉学习卡片单卡 / 整套彩色直贴画布：每张视觉卡片右上角新增一键「贴画布」，多卡回复底部提供「整套卡片贴画布(N)」，按语义配色（蓝/靛/紫/绿/橙/青）自动双列排布在套索题目正下方或视口中央，卡片内同步原生矢量公式排版与编号步骤", systemImage: "rectangle.3.group.fill")
                    Label("豆包原生控制与交互闭环：顶栏新增「深度思考」「联网搜索」一键透传开关（免切网页）；按草稿本地持久化保存豆包原生对话记录（重进 App 零丢失）；全气泡支持「编辑重发」与单条回复「重试」", systemImage: "brain.head.profile")
                }
                .listRowBackground(glassRowFill)

                Section("InkNote 4.10.0 豆包流式秒结防卡死 · 公式防碎行 · 结构化可视化学习卡片") {
                    Label("彻底修复豆包网页跑完但界面仍显示「回复中」：移除常驻 streaming 类名与空闲语音按钮 SVG 矩形误报，新增回复底部操作栏 0.65 秒秒结与 4 秒绝对静止保底，回复完毕立刻解锁底部画布操作栏", systemImage: "bolt.badge.checkmark.fill")
                    Label("根治公式竖排碎裂（如 x / 2 / =i / 2）：新增 MathML 递归转标准 LaTeX 还原器、HTML 上下标内联保护与 Swift 端断行公式自动缝合，独立公式优雅居中排版并自带一键「贴公式」按钮", systemImage: "function")
                    Label("全新 InkNote 结构化可视化学习卡片引擎（双引擎通用）：自动按「题目识别 / 思路拆解 / 关键步骤 / 核心公式 / 最终结论 / 易错提醒」渲染为彩色语义模块卡片，内置圆形序号步骤条、原生可横向滚动对比表格、气泡内可点翻面交互闪卡，并支持一键切换卡片/原文视图", systemImage: "rectangle.3.group.fill")
                }
                .listRowBackground(glassRowFill)

                Section("InkNote 4.9.1 修复豆包将思考过程误抓为正文的问题") {
                    Label("深度思考与正式正文精准分离：全面识别豆包混淆类名下的折叠思考卡片与阶段标题（如「分析用户输入意图」「已深度思考」「联网搜索」），拆离至上方可折叠「思考过程」栏，正式正文仅提取非思考回答块（修复原先 querySelector 仅取首个思考块的问题）", systemImage: "brain.head.profile")
                    Label("杜绝思考阶段提前结束：新增回复底部操作栏（复制/点赞/重新生成）与输入框方形停止图标检测，在正式回答尚未输出前绝不提前结束；支持把最后一条用户消息后的多段节点（独立思考卡 + 回答卡）合并解析", systemImage: "checkmark.circle.fill")
                    Label("轻量日常对话免冗长前置：对「你好」等日常短问候不再硬塞整段格式规范与残留上下文，降低豆包无谓进入意图分析的耗时", systemImage: "bolt.fill")
                }
                .listRowBackground(glassRowFill)

                Section("InkNote 4.9.0 原生 AI 界面驱动豆包网页后端 · 双引擎无缝统一") {
                    Label("网页豆包升级为「InkNote 原生液态玻璃前端 + 后台网页引擎」架构：在原生界面直接提问、发送套索高清截图或点击快捷学习指令，底层自动透传至保活的豆包网页端并实时流式回传回复", systemImage: "sparkles.tv.fill")
                    Label("深度思考过程自动拆离折叠与富文本原生排版：自动提取 KaTeX/MathJax LaTeX 公式、Markdown 表格、代码块与思考过程；每条豆包回复下方直接解锁「插入画布 / 便利贴 / 转思维导图 / 转对比表格 / 转公式卡片 / 闪卡练习」一键操作", systemImage: "brain.head.profile")
                    Label("智能登录/验证态探针与零重载网页切换：实时监测豆包引擎就绪、需扫码登录或人机验证状态；点击顶部「网页 / 去扫码登录」瞬间展开底层实景网页，扫码或切换深度思考后点「返回原生对话」无缝衔接并支持一键同步会话", systemImage: "qrcode.viewfinder")
                }
                .listRowBackground(glassRowFill)

                Section("InkNote 4.8.3 修复放大后无法缩小根因 · AI 套索对话框发送按钮重构") {
                    Label("根除 CoreGraphics CGRect.width/height 隐式取绝对值导致的「只能放大不能缩小」致命缺陷：将全画布对象（图片、导入 PDF 页、文档卡片、文本框、便利贴、公式、形状、网页卡片、遮挡胶带）的缩放差值由 CGRect 改为有符号专用结构 CanvasResizeDelta，先放大后再任意缩小到最小 48pt 丝滑跟手、绝不锁死或反向变大", systemImage: "arrow.down.right.and.arrow.up.left")
                    Label("重构 AI 套索选区对话框与发送按钮防溢出架构：API 助手左侧上下文胶囊纳入横向滚动区，右下角醒目蓝底「↑ 发送」与附件条「发图讲解」按钮独立锁定高优先级、窄屏/弹出键盘也永不裁切或消失；移除顶部与底部重复套索预览条，释放更多对话高度", systemImage: "paperplane.circle.fill")
                    Label("网页豆包套索直发增强：合并重复提示栏为单行高清缩略图发送条，支持「立即发图给豆包」（自动等待图片上传完成后连续检测并点击发送）与「贴入编辑 / 复制原图」自由切换", systemImage: "camera.viewfinder")
                }
                .listRowBackground(glassRowFill)

                Section("InkNote 4.8.2 原生 UIKit 世界坐标拖拽缩放 · 彻底终结缩小反放大") {
                    Label("彻底绕过 SwiftUI CoordinateSpace 在缩放画布内的坐标漂移与反馈环：全部画布对象（图片、导入 PDF 页、文档卡片、文本框、便利贴、形状、公式、贴纸、思维导图、网页卡片、遮挡胶带）的四角缩放手柄重构为原生 UIKit 即时世界坐标手势（直接读取静止画布容器坐标）", systemImage: "arrow.down.right.and.arrow.up.left")
                    Label("几何级单调防反转算法：等比缩放升级为全域连续几何平均公式，任意角度往里缩小到或越过对边时平滑锁定在最小尺寸，手不松开也绝不会反向变大；同时锁定拖拽期间手柄热区与旋转手柄避让，杜绝手势跳变", systemImage: "lock.square.stack.fill")
                    Label("双指缩放无冲突加固：画布与分页 PDF 在双指捏合过程中禁止重复改写 contentInset 与 minimumZoomScale，并修复旋转图片后的单指命中区计算", systemImage: "hand.pinch.fill")
                }
                .listRowBackground(glassRowFill)

                Section("InkNote 4.8.1 图片/PDF 缩放反放大根治 · 套索高清纯图直发 AI") {
                    Label("彻底修复图片、导入 PDF 页与全画布框体缩到一定程度反而放大的根因：全卡片升级为固定对角锚点 + 单调等比对角线投影缩放（绝不翻号或裁切变形），同步防抓手重叠，并修复双指缩小画布与分页 PDF 时的弹性反弹放大", systemImage: "arrow.down.right.and.arrow.up.left")
                    Label("套索问 AI 全面升级为「高清选区原图直发」：不再将易错本地 OCR 乱码塞给 AI；支持圈选手写笔迹或直接圈选 PDF/图片题目区域，最高 1800px 高清无 UI 遮挡原图直发多模态 API 助手或一键注入网页豆包", systemImage: "camera.viewfinder")
                }
                .listRowBackground(glassRowFill)

                Section("InkNote 4.8.0 液态玻璃 3.0 光学引擎 · 旗舰图标与全应用素材重铸") {
                    Label("液态玻璃 3.0 Studio 光学引擎：内置原生 Metal 3 菲涅尔光学与流光着色器、双层水晶倒角高光、CoreMotion 15Hz 陀螺仪动态倾斜光轴（轻晃 iPad 时色散高光随光线流动）与双层悬浮阴影", systemImage: "sparkles.rectangle.stack.fill")
                    Label("全新 iPadOS 26 旗舰三态软件图标：重绘浅色水晶蓝晶、深色黑曜流光、纯色光学浮雕三套 1024px 超清 AppIcon，并在首页与关于页呈现液态玻璃品牌徽章", systemImage: "app.badge.checkmark.fill")
                    Label("工业设计级 3D 拟物笔具与菜单图标：重绘圆珠笔金属笔夹、三棱六角雪松木铅笔、晶透墨仓荧光笔、双肩铱金呼吸孔钢笔与双效纸套美术橡皮；全面升级 Apple Pencil Pro 轻捏轮盘、笔触检查器、琉璃墨珠色点与长按水晶菜单", systemImage: "pencil.tip.crop.circle.fill")
                    Label("全套手账与学科素材精雕：贴纸库扩充至 5 大类（3D 滴胶学习勋章、手账打卡印记、30 枚学术衬线理工符号、精选表情与可换图标自定义贴纸）；纸张模板与新建画布全面实景微缩预览；遮挡胶带升级手撕锯齿和纸胶带质感", systemImage: "square.grid.2x2.fill")
                }
                .listRowBackground(glassRowFill)

                Section("InkNote 4.7.0 iPad 旗舰交互体验 · AI 多模态流式深度融合") {
                    Label("AI 实时流式输出与推理过程折叠：全面支持 SSE 打字机流式生成、随时中断保留已生成文本，以及 DeepSeek-R1 等推理模型的「思考过程」折叠展示，并按草稿独立持久化保存历史对话", systemImage: "bolt.horizontal.circle.fill")
                    Label("画布/套索/PDF 视觉识图直连 AI 与网页豆包：套索圈选题目或点击「拍视野 / 拍画布图」，自动合成高清无 UI 遮挡截屏（含底层 PDF + 手写笔迹），直发多模态 API 或自动注入豆包输入框（不支持识图模型自动回退 OCR）", systemImage: "camera.viewfinder")
                    Label("富文本 Markdown + 一键转画布对比表格 / 便利贴 / 公式：AI 助手气泡原生渲染标题、列表、代码块与美化公式；自动识别 Markdown 表格，一键转为可编辑画布对比表格", systemImage: "tablecells.fill")
                    Label("iPad 真右侧分屏避让与拖拽调宽：AI 切换「右侧分屏」时自动避让画布悬浮笔盒与右下角 PPT 视图按钮，支持拖拽抽屉左边缘实时调节分屏宽度", systemImage: "rectangle.righthalf.inset.filled")
                    Label("iPad 书写与导航效率倍增：新增左下角缩放导航与「一键适配全画布内容」、专注全屏书写模式（Zen Mode）、宽屏笔盒常用色块 1 键直切、完整妙控键盘快捷键（⌘Z / ⌘K / ⌘F / ⌘0 / ⌘9 / ⌘1–7 / ⌘.），并为分页 PDF 编辑器补齐内置 AI 助手与接口连通测试", systemImage: "ipad.landscape")
                }
                .listRowBackground(glassRowFill)

                Section("InkNote 4.6.0 全量深度体检 · 稳定性/PDF 导出/豆包抓图/安全与流畅度大升级") {
                    Label("核心数据安全与持久化加固：AI API Key 迁移至 iOS Keychain 安全存储；全部数据模型补齐向前兼容解码；元数据自动备份防损坏恢复、原子级并发变更防竞态覆盖、媒体/文件引用计数防误删泄漏", systemImage: "lock.shield.fill")
                    Label("PDF 批注与导出引擎根因级重构：修复真机导出批注 PDF 线程崩溃与旋转/裁切页坐标错位，分页 PDF 编辑器切页零串笔迹、双队列独立加载主视图与缩略图、搜索精准映射插入空白页", systemImage: "doc.richtext.fill")
                    Label("画布内核与全对象卡片打磨：修复竖向画布与定宽纸张缩放居中公式、Apple Pencil Pro 轻捏跟随笔尖弹出快捷盘、完善撤销栈与第三方笔防误触，全卡片支持异步降采样加载与手势中断防卡死", systemImage: "pencil.and.outline")
                    Label("豆包网页版与 AI 助手全面修复：修复离屏节点导致列表/段落抓取失效的根因，升级多实例所有权隔离、推理模型自动兼容、代码/货币公式防误判与非遮挡底部回填条", systemImage: "sparkles.rectangle.stack.fill")
                    Label("悬浮工具与交互细节精修：彻底消除计时器空白撑高、计算器表达式引擎全面增强（隐式乘法/科学计数法/精确特殊角）、首页危险删除二次确认与 120Hz 异步缩略图", systemImage: "wrench.and.screwdriver.fill")
                }
                .listRowBackground(glassRowFill)

                Section("InkNote 4.5.0 AI 与豆包深度适配 · 零卡顿回填 · 三轮精修") {
                    Label("消除 1,789ms 主线程卡顿与小笔画 OCR 升级：剪贴板读取全面迁移至异步后台线程、思维导图 Markdown 解析后台异步构建（支持节点限幅与左右自动平衡），画布插入采用非动画事务批处理；单簇小笔画识别为 0 字时自动以 2.0x + 64pt 留白高清重试（关闭语言纠错防止误吞符号）", systemImage: "bolt.shield.fill")
                    Label("数学公式面板与卡片全面精修：录入面板强化 √( 快捷结构助手与未闭合括号「插入自动补全 )」提示，支持一次联合提取最多 8 条去重公式（覆盖块级/行内 LaTeX 与数理化方程行），公式卡片按内容动态宽高自适应（340–540 × 120–210）并深度清洗 KaTeX / MathJax 排版指令", systemImage: "function")
                    Label("网页豆包与 API 助手深度适配：全新多策略 DOM 抓取器（原生保留 KaTeX / 公式属性与多段落、标题、列表、代码、表格清晰分段）、新增豆包流式生成实时状态监测与回复完成自动提醒、可选「仅填入 / 自动发送」、上下文范围切换、发送后「回复后点此」一键回填（画布 / 导图 / 闪卡 / 公式），以及 API 助手全文/焦点上下文切换与快捷动作状态反馈", systemImage: "sparkles.rectangle.stack")
                }
                .listRowBackground(glassRowFill)

                Section("InkNote 4.4.0 全功能深度精修 · 倒计时/数学公式/无限画布OCR/全卡片零掉焦大升级") {
                    Label("秒表与专注倒计时全面重构：支持自由自定义倒计时时长与快捷预设，计时中自动切换顶部胶囊实时读秒与到时提醒，全面采用 60Hz 低功耗驱动并杜绝手势中断卡死", systemImage: "timer")
                    Label("数学公式卡片与 LaTeX 编辑器大升级：全新独立公式录入弹窗与画布内双击编辑，支持常用模板、符号快输与实时美化预览，彻底消除编辑时失焦与手势冲突", systemImage: "function")
                    Label("无限画布空间分块 OCR & 视口优先识别：超大画布自动按空间网格分块识别并优先解析当前视口，彻底解决手写字缩太小识别率骤降问题，同步强化 PDF 分页编辑、录音、导出与豆包助手稳定性", systemImage: "text.viewfinder")
                    Label("全卡片零掉焦 & 画布工具栏无畸变重构：文本框、便利贴、公式、形状标注、表格、网页网址与思维导图节点全部改为提交时落盘且编辑态零手势劫持；所有画布内对象工具栏全面迁移至缩放无畸变 .canvasFloatingBarSurface()", systemImage: "rectangle.and.pencil.and.ellipsis")
                    Label("交互物理与细节满血收官：智能套索升级 60Hz 刷新与 @GestureState 中断恢复、Learn 闪卡新增安全越界防护与掌握度进度条、全应用统一原生液态玻璃按压膨胀手感", systemImage: "sparkles.rectangle.stack.fill")
                }
                .listRowBackground(glassRowFill)

                Section("InkNote 4.3.0 内存与卡顿根因根治 · 原生液态玻璃 2.1 光学重构") {
                    Label("彻底消除大画布缩略图/PDF 导出/套索转图的显存 OOM 与主线程冻结：全链路安全限幅笔迹光栅化分辨率（缩略图 ≤540px、套索 ≤2048px、PDF 导出 ≤4096px），跳过无变更重复渲染并以真实像素字节计入 NSCache 上限", systemImage: "bolt.shield.fill")
                    Label("画布对象层与遮挡胶带层轻量化签名比对：彻底停止保存视口/缩放微调时的 6000×30000 视图树重建，公式卡片改用画布自适应轻量磨砂面板防缩放伪影，并全面移除阻断 iPadOS 26 实时折射的 compositingGroup", systemImage: "square.stack.3d.up.slash")
                    Label("深度集成 bilalgursen/liquid-glass 全套交互原语：消除 iPadOS 26 原生 .glassEffect 叠层雾感与玻璃套玻璃（支持 embeddedInGlass 内嵌轨道），全面上线共享玻璃按钮组（GlassButtonGroup）、融合异步按钮（GlassActionButton）、镜面复选框（GlassCheckbox）与原生按压膨胀内发光", systemImage: "sparkles.rectangle.stack.fill")
                    Label("全面落实「玻璃在控件，面板归纯净」：首页筛选栏统一 40pt 控件节奏、设置开关支持整行文字轻触切换、光学体验区支持实时试玩全部液态玻璃控件，消除 26+ 并发 .glassEffect 过绘", systemImage: "ipad.landscape")
                }
                .listRowBackground(glassRowFill)

                Section("InkNote 4.2.0 iPad Air 7 (M3) 深度优化 · 全维度诊断日志中心") {
                    Label("iPad Air 7 (M3) 专项温控与续航调优：新增「智能平衡 / 极致画质 / 长续航冷静」三档性能策略，自动响应机身温控与低电量状态动态降低液态玻璃 GPU 负载", systemImage: "cpu.fill")
                    Label("8GB 统一内存与 60Hz 渲染优化：动态限幅画布高倍率显存占用、优化 CATiledLayer 瓦片层级、消除无意义的视图树重建、缓存 Apple Pencil Pro 悬停光标路径并移除后台空转计时器", systemImage: "memorychip")
                    Label("全维度诊断日志中心：覆盖功能日志、闪退/信号/OOM 异常退出哨兵、主线程卡顿监测（仅前台零后台耗电）、实时内存/温控/掉电遥测与一键导出完整诊断报告", systemImage: "gauge.with.dots.needle.67percent")
                }
                .listRowBackground(glassRowFill)

                Section("InkNote 4.1.4 豆包「发画布」闪退彻底修复 · OCR 内存与线程安全加固") {
                    Label("修复网页豆包点击「发画布」菜单指令闪退：手写 OCR 渲染移回主线程并严格限制位图尺寸（≤2048px），杜绝大画布显存越界与 OOM", systemImage: "checkmark.shield.fill")
                    Label("修复 Vision OCR 异步回调潜在双重 resume 风险，并将画布上下文读取改为 @MainActor 快照与增量更新，不再打断当前视口", systemImage: "cpu.fill")
                    Label("优化豆包菜单关闭与输入注入时序：等待菜单收起后再更新状态与聚焦网页输入框，增强 JS 注入容错与画布公式上下文支持", systemImage: "paperplane.fill")
                }
                .listRowBackground(glassRowFill)

                Section("InkNote 4.1.3 AI 面板稳定性 · KaTeX 公式精准提取与可读渲染") {
                    Label("修复切换 API 助手与网页豆包时的越界裁切：自动平滑校正悬浮窗位置，避免底部操作栏与输入框移出屏幕", systemImage: "rectangle.inset.filled")
                    Label("修复 API 助手「重新生成」丢失思维导图导入标记，并增加并发请求防重入保护避免连点重复发送", systemImage: "arrow.clockwise.circle.fill")
                    Label("升级网页豆包 KaTeX/MathJax 公式抓取：完整保留 LaTeX 定界符并消除 MathML 与视觉层文本重复", systemImage: "function")
                    Label("修复单字符行内公式（如 $x$）跨定界符误匹配正文问题，新增常用 LaTeX 符号美化让公式卡片更易读", systemImage: "wand.and.sparkles")
                }
                .listRowBackground(glassRowFill)

                Section("InkNote 4.1.2 AI 面板大面积空白彻底修复 · 三档分屏 · 划选抓取与公式直插") {
                    Label("修复 AI 面板顶部大面积空白：约束标题拖拽区固定高度，网页豆包与 API 助手视口立即扩大近 3 倍", systemImage: "rectangle.expand.vertical")
                    Label("三档自适应窗口布局：支持「悬浮窗 / 右侧全高分屏 / 宽屏大视图」一键循环切换，双击顶部把手亦可快速切换", systemImage: "rectangle.righthalf.inset.filled")
                    Label("豆包网页版增强：新增顶部「一键新建对话」按钮、优先抓取网页划选文本插入画布、以及从回复/剪贴板一键提取 LaTeX 公式卡片", systemImage: "function")
                    Label("API 助手体验升级：对话底部新增快捷追问胶囊（总结要点/转导图/出闪卡/通俗举例/重新生成），每条回复支持一键复制与公式卡片提取", systemImage: "sparkles")
                }
                .listRowBackground(glassRowFill)

                Section("InkNote 4.1.1 视口精准恢复 · 网页豆包大屏适配 · 手势级防误触") {
                    Label("视口恢复彻底修复：首帧布局完成后精准恢复上次停留位置与缩放比例，退出/切后台同步落盘，异步 OCR 局部更新绝不覆盖视口", systemImage: "viewfinder.circle.fill")
                    Label("网页版豆包体验重构：支持常规/宽屏自适应大视口、标准 iPhone 移动单列排版、A-/A+ 网页缩放、单行极简胶囊栏与零重载持久化状态", systemImage: "sparkles.tv.fill")
                    Label("手势级第三方笔手掌防误触：在 PKDrawingGestureRecognizer 代理层拦截大面积手掌触控，同时完整保留双指缩放与平移", systemImage: "hand.raised.fingers.spread.fill")
                    Label("竖向长画布导入保护：默认推荐竖向居中排布，选择横向排布时清晰提示并自动升级为无限画布防止裁切", systemImage: "rectangle.portrait.and.arrow.right")
                }
                .listRowBackground(glassRowFill)

                Section("InkNote 4.1 视口记忆 · 竖向居中 · 导入排版 · 第三方笔 · 网页豆包") {
                    Label("画布视口记忆：自动保存最后停留位置与缩放比例，退出重进或后台返回精准回到原位", systemImage: "viewfinder.circle.fill")
                    Label("竖向长画布居中与两侧桌面留白：任意缩放在屏幕中央优雅呈现，向下自动延展零跳动", systemImage: "rectangle.center.inset.filled")
                    Label("PDF / Word 导入排布选择：支持可视化选择竖向或横向排布、设为默认不再询问，超宽自动扩界防裁切", systemImage: "square.grid.2x2.fill")
                    Label("三档手写笔模式：Apple Pencil 专属（含悬停笔尖预览）、第三方触控笔软件防误触、自由手写，书写期间零重绘更跟手", systemImage: "applepencil.and.scribble")
                    Label("内置网页版豆包 AI 助手：持久化扫码登录、InkNote 专属适配提示词一键填入、画布/套索一键提问与回复一键转文本框/思维导图/闪卡", systemImage: "sparkles.tv.fill")
                }
                .listRowBackground(glassRowFill)

                Section("InkNote 4.0 液态玻璃 2.0 光学与物理引擎全面升级") {
                    Label("多层次光学液态玻璃引擎：在 iPadOS 26 原生实时折射之上，融入工作室双高光倒角、顶面反射柔光、棱镜微色散光边与深色黑曜石玻璃", systemImage: "sparkles.rectangle.stack.fill")
                    Label("游走透镜分段器（Travelling Lens Tabs）：首页标签、橡皮模式与计时器均支持点击或按住手指横向拖动，高透光学透镜实时膨胀掠过文字", systemImage: "capsule.inset.filled")
                    Label("折射膨胀滑块与开关（Lens Slider & Switch）：笔宽/透明度/橡皮滑块按住自动膨胀为高透折射透镜并随速度液态拉伸；开关划动时旋钮化作透明液滴折射轨道色", systemImage: "slider.horizontal.3")
                    Label("触控内发光、果冻弹性牵引与滑动确认：全界面按钮引入按压内发光回弹、浮窗胶囊果冻拉伸、清理缓存滑动确认轨道与全新设置光学实验室", systemImage: "hand.point.up.left.and.text.fill")
                }
                .listRowBackground(glassRowFill)

                Section("InkNote 3.9 全框体统一交互与真遮挡胶带") {
                    Label("所有画布框体统一单击选中 / 双击编辑，48pt 缩放补偿抓手，彻底告别 Apple Pencil 误写干扰拖拽缩放", systemImage: "arrow.up.left.and.arrow.down.right")
                    Label("独立顶层 100% 不透明背题遮挡胶带，真正完全盖住手写笔迹与文字", systemImage: "eye.slash.fill")
                    Label("公式卡片同步放大卡片与公式、对比表格精准列宽与增删行列、几何形状自由缩放删除", systemImage: "tablecells.fill")
                }
                .listRowBackground(glassRowFill)

                Section("InkNote 3.6 Prodrafts 级画布对象与极简思维导图") {
                    Label("全新图片选中交互：四角蓝点拖拽缩放、右侧橙点自由旋转、顶部液态玻璃工具栏（AI识图/全屏预览/圆角裁剪/透明度相框/转导图/复制剪切删除）", systemImage: "photo.badge.checkmark")
                    Label("文本框与便利贴自由调节：左右蓝点调宽、右下绿点调宽高、顶部浮动字号/粗体下划线/颜色/便签底色条", systemImage: "text.viewfinder")
                    Label("Prodrafts 极简贝塞尔思维导图：无框排版 + 丝滑 S 型贝塞尔分支曲线，支持整图框选缩放与单节点双向蓝钮快添子节点/同级节点", systemImage: "point.3.connected.trianglepath.dotted")
                }
                .listRowBackground(glassRowFill)

                Section("InkNote 3.5 真无限画布 · PPT 视图直达 · 长按画布菜单") {
                    Label("Design Engineering 动效与手感精雕：全按钮 140ms 触觉按压缩放、导航栏纯 1:1 零延迟跟手+甩动惯性投影磁吸、弹窗锚点模糊显现、橡皮筋边界阻尼、下滑关闭视图抽屉与等宽数字防抖", systemImage: "wand.and.stars")
                    Label("真正动态扩展的无限画布：向四面任意滑动或书写自动无缝延展（CATiledLayer 零卡顿低内存），竖向画布自动向下延展", systemImage: "infinity")
                    Label("右下角一键「+」添加 PPT 视图：随时保存当前画布位置，点击视图列表即可平滑飞跃直达该位置", systemImage: "play.rectangle.on.rectangle.fill")
                    Label("手指长按画布弹出液态玻璃快捷菜单：就地粘贴图片/文本、插入文本框/便利贴/文件/胶带/导图/表格/公式/PPT 视图", systemImage: "hand.tap.fill")
                    Label("全面修复：彻底消除计算器/计时器/标尺拖拽残影，修复 AI 界面上下滑动与自由拖动，修复首页导入按钮与系统分享导入", systemImage: "wrench.and.screwdriver.fill")
                }
                .listRowBackground(glassRowFill)

                Section("InkNote 3.4 手写核心体验大升级") {
                    Label("画完停顿自动变完美形状：支持直线、箭头、正圆、椭圆、三角形、矩形/正方形与平滑曲线", systemImage: "hexagon.fill")
                    Label("智能套索悬浮菜单：圈选手写即可移动、缩放、一键改色、转文字、直接问 AI、转贴纸或动画删除", systemImage: "lasso.badge.sparkles")
                    Label("涂抹擦除 + Apple Pencil 快捷手势：笔迹上来回涂抹即刻擦除，支持 Pencil 双击切橡皮与 Pencil Pro 轻捏环形快捷盘", systemImage: "applepencil.and.scribble")
                }
                .listRowBackground(glassRowFill)

                Section("InkNote 3.3 液态玻璃旗舰版") {
                    Label("大号液态玻璃双导航栏：长按收起为单个悬浮图标，自由拖拽至屏幕任意位置", systemImage: "menubar.dock.rectangle")
                    Label("长按笔具调色与粗细：每支笔独立记忆配色和笔宽，支持自定义取色器", systemImage: "paintbrush.pointed.fill")
                    Label("动态橡皮擦：支持像素渐擦与整笔擦除，带橡皮光环、橡皮屑与笔迹渐隐动画", systemImage: "eraser.line.dashed")
                    Label("多规格画布创建：支持无限画布、A4/A5/B5/Letter/16:9/4:3/1:1 等常见纸张规格", systemImage: "rectangle.grid.2x2.fill")
                    Label("全界面液态玻璃设置与文件分享：支持 PDF / Word 等直接分享到 InkNote 并贴入画布", systemImage: "doc.badge.arrow.up.fill")
                }
                .listRowBackground(glassRowFill)
            }
            .navigationTitle("新功能")

        case .about:
            Form {
                Section {
                    VStack(spacing: 14) {
                        LiquidGlassBrandIconView(size: 88, showShimmer: true)
                            .padding(.top, 6)

                        VStack(spacing: 4) {
                            Text("InkNote")
                                .font(.system(size: 26, weight: .bold, design: .rounded))
                                .tracking(-0.5)
                            Text("iPadOS 26 液态玻璃 3.0 无限手写工作室")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Text("v\(appVersionDisplayString)")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 0.8))

                        HStack(spacing: 8) {
                            ForEach(["Metal 3", "PencilKit", "PDFKit", "Vision OCR", "AI Vision"], id: \.self) { tech in
                                Text(tech)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.primary.opacity(0.06), in: Capsule())
                            }
                        }
                        .padding(.bottom, 4)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                .listRowBackground(glassRowFill)

                Section {
                    HStack {
                        Text("应用名称")
                        Spacer()
                        Text("InkNote").foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("版本")
                        Spacer()
                        Text("\(appVersionDisplayString) · 液态玻璃 3.0 旗舰版").foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("光学与图形引擎")
                        Spacer()
                        Text("iPadOS 26 Liquid Glass + Metal 3 + CoreMotion").foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("核心框架")
                        Spacer()
                        Text("SwiftUI + PencilKit + PDFKit + WebKit + Vision").foregroundStyle(.secondary)
                    }
                }
                .listRowBackground(glassRowFill)
            }
            .navigationTitle("关于")
        }
    }

    private func runBatchOCR() {
        batchOCRTask?.cancel()
        isRunningBatchOCR = true
        let targetDrafts = store.drafts.filter { !$0.isTrashed && $0.kind != .document }
        batchOCRStatus = "正在扫描 \(targetDrafts.count) 份画布与笔记..."
        DiagnosticsService.log(.feature, level: .info, source: "BatchOCR", "开始批量手写索引，共 \(targetDrafts.count) 篇非纯文本草稿")
        batchOCRTask = Task { @MainActor in
            var indexedCount = 0
            var skippedEmptyCount = 0
            for (idx, draft) in targetDrafts.enumerated() {
                guard !Task.isCancelled else { break }
                batchOCRStatus = "正在处理 (\(idx + 1)/\(targetDrafts.count))：\(draft.displayTitle)"
                var recognizedChunks: [String] = []
                if draft.kind == .pagedPDF {
                    var hasAnyPageStroke = false
                    for page in draft.pages {
                        guard !Task.isCancelled else { break }
                        let pageDrawing = store.loadPageDrawing(draftId: draft.id, pageId: page.id)
                        guard !pageDrawing.strokes.isEmpty else { continue }
                        hasAnyPageStroke = true
                        let text = await HandwritingOCRService.recognizeText(from: pageDrawing, darkCanvas: draft.canvasTheme.isDark)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if !text.isEmpty {
                            recognizedChunks.append(text)
                        }
                    }
                    if !hasAnyPageStroke {
                        skippedEmptyCount += 1
                        continue
                    }
                } else {
                    let drawing = store.loadDrawing(for: draft.id)
                    guard !drawing.strokes.isEmpty else {
                        skippedEmptyCount += 1
                        continue
                    }
                    let recognized = await HandwritingOCRService.recognizeText(from: drawing, darkCanvas: draft.canvasTheme.isDark)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !recognized.isEmpty {
                        recognizedChunks.append(recognized)
                    }
                }
                guard !Task.isCancelled else { break }
                let clean = recognizedChunks.joined(separator: "\n")
                if !clean.isEmpty {
                    // Preserve existing imported PDF / Office text while merging newly recognized handwriting
                    let existing = store.draft(for: draft.id)?.recognizedText.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if existing.isEmpty || draft.kind == .infinite || draft.kind == .vertical {
                        store.updateRecognizedText(clean, for: draft.id)
                    } else if !existing.contains(clean) {
                        store.updateRecognizedText("\(existing)\n\n\(clean)", for: draft.id)
                    }
                    indexedCount += 1
                }
            }
            guard !Task.isCancelled else {
                isRunningBatchOCR = false
                return
            }
            isRunningBatchOCR = false
            let summary = "已完成手写索引：更新 \(indexedCount) 篇，跳过无笔迹 \(skippedEmptyCount) 篇"
            batchOCRStatus = summary
            statusBanner = summary
            DiagnosticsService.log(.feature, level: .info, source: "BatchOCR", summary)
        }
    }

    private func runAIConnectionTest() {
        aiTestTask?.cancel()
        isTestingAI = true
        aiTestResult = nil
        let snapshot = store.settings
        aiTestTask = Task { @MainActor in
            let res = await AIService.testConnection(settings: snapshot)
            guard !Task.isCancelled else { return }
            isTestingAI = false
            aiTestResult = (res.ok, res.message)
        }
    }
}

private struct LiquidGlassLivePreviewStage: View {
    private enum PreviewTab: String, CaseIterable, Identifiable {
        case optics = "折射"
        case lens = "透镜"
        case gel = "果冻"
        var id: String { rawValue }
    }

    @State private var tab: PreviewTab = .optics
    @State private var sliderVal: CGFloat = 0.62
    @State private var switchOn: Bool = true
    @State private var checkOn: Bool = true
    @State private var selectedGroupIcon: Int = 0

    var body: some View {
        VStack(spacing: 11) {
            HStack(spacing: 10) {
                Text("实时光学体验区（折射 · 透镜 · 共享体 · 勾选）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.94))
                    .lineLimit(1)
                Spacer(minLength: 4)
                LiquidGlassSwitch(isOn: $switchOn, tint: .cyan, compact: true)
            }

            LiquidGlassTravellingTabs(
                items: PreviewTab.allCases,
                selection: $tab,
                title: \.rawValue,
                darkSurface: true,
                compact: true,
                embeddedInGlass: false
            )

            LiquidGlassSlider(value: $sliderVal, in: 0...1, tint: .white, trackHeight: 11)

            HStack(spacing: 10) {
                LiquidGlassCheckbox(isChecked: $checkOn, tint: .cyan)
                Text("镜面勾选")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.55)
                        withAnimation(InkMotion.glassPress) {
                            checkOn.toggle()
                        }
                    }

                Spacer(minLength: 6)

                LiquidGlassButtonGroup(size: .sm, material: .clear, spacing: 2) {
                    previewGroupButton(index: 0, systemName: "sparkles")
                    LiquidGlassButtonGroupSeparator(length: 14)
                    previewGroupButton(index: 1, systemName: "wand.and.stars")
                    LiquidGlassButtonGroupSeparator(length: 14)
                    previewGroupButton(index: 2, systemName: "drop.fill")
                }
            }
        }
        .padding(14)
        .background {
            // Vivid luminous optical mesh backdrop so Liquid Glass 3.0 refraction, tilt prism & shimmer shine
            let stageShape = RoundedRectangle(cornerRadius: 22, style: .continuous)
            ZStack {
                stageShape
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.10, green: 0.56, blue: 0.96),
                                Color(red: 0.42, green: 0.30, blue: 0.94),
                                Color(red: 0.94, green: 0.36, blue: 0.62)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Circle()
                    .fill(Color.yellow.opacity(0.58))
                    .frame(width: 120, height: 120)
                    .blur(radius: 26)
                    .offset(x: 92, y: -42)
                Circle()
                    .fill(Color.cyan.opacity(0.72))
                    .frame(width: 132, height: 132)
                    .blur(radius: 28)
                    .offset(x: -96, y: 48)
                Circle()
                    .fill(Color.mint.opacity(0.45))
                    .frame(width: 96, height: 96)
                    .blur(radius: 22)
                    .offset(x: 18, y: 54)
                LiquidGlassShimmerBand(shape: stageShape, duration: 5.2, strength: 0.16, active: true)
            }
            .clipShape(stageShape)
            .overlay(
                stageShape.strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.55), Color.white.opacity(0.14)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.0
                )
            )
            .shadow(color: Color.indigo.opacity(0.24), radius: 12, y: 5)
        }
    }

    private func previewGroupButton(index: Int, systemName: String) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.5)
            withAnimation(InkMotion.glassPress) {
                selectedGroupIcon = index
            }
        } label: {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(selectedGroupIcon == index ? Color.white : Color.white.opacity(0.76))
                .frame(width: 30, height: 26)
                .background(
                    Capsule()
                        .fill(selectedGroupIcon == index ? Color.white.opacity(0.22) : Color.clear)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.liquidGlassGroupItem)
    }
}

private extension View {
    func settingsGlassSurface(colorScheme: ColorScheme, cornerRadius: CGFloat = 22) -> some View {
        self.plainSurfacePanel(cornerRadius: cornerRadius)
    }
}
