import SwiftUI
import UIKit

struct SettingsModalView: View {
    @EnvironmentObject private var store: DraftStore
    @ObservedObject private var diagnostics = DiagnosticsService.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.liquidGlassConfig) private var glassConfig

    var initialSection: SettingsDestination? = nil

    @State private var cacheSize: String = "计算中..."
    @State private var isClearingCache = false
    @State private var statusBanner: String?
    @State private var statusBannerTask: Task<Void, Never>? = nil
    @State private var showOlderChangelog = false
    @State private var isRunningBatchOCR = false
    @State private var batchOCRStatus: String? = nil
    @State private var batchOCRTask: Task<Void, Never>? = nil
    @State private var isTestingAI = false
    @State private var aiTestResult: (ok: Bool, text: String)? = nil
    @State private var aiTestTask: Task<Void, Never>? = nil
    @State private var debouncedSaveTask: Task<Void, Never>? = nil
    @State private var navigationPath: [SettingsDestination] = []

    private var appVersionDisplayString: String {
        let marketing = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "5.3.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "43"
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
                            Spacer(minLength: 6)
                            Button {
                                statusBannerTask?.cancel()
                                withAnimation(.snappy) { statusBanner = nil }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2.bold())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 24, height: 24)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .settingsGlassSurface(colorScheme: colorScheme, cornerRadius: 16)
                        .transition(.opacity.combined(with: .move(edge: .top)))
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
                            tint: .pink,
                            isBusy: isClearingCache,
                            shimmerActive: navigationPath.isEmpty
                        ) {
                            guard !isClearingCache else { return }
                            isClearingCache = true
                            cacheSize = "清理中..."
                            store.clearCache {
                                Task { @MainActor in
                                    cacheSize = await store.cacheSizeDescriptionAsync()
                                    isClearingCache = false
                                }
                            }
                            showStatusBanner("已清理临时导出缓存、孤立媒体并重建缩略图。")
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
        }
        .background(settingsLiquidGlassBackdrop)
        .onAppear {
            Task { @MainActor in
                cacheSize = await store.cacheSizeDescriptionAsync()
            }
            if let initial = initialSection, navigationPath.isEmpty {
                navigationPath = [initial]
            }
        }
        .onDisappear {
            flushPendingDebouncedSave()
            statusBannerTask?.cancel()
            statusBannerTask = nil
            batchOCRTask?.cancel()
            batchOCRTask = nil
            aiTestTask?.cancel()
            aiTestTask = nil
            isRunningBatchOCR = false
        }
    }

    private func flushPendingDebouncedSave() {
        if debouncedSaveTask != nil {
            debouncedSaveTask?.cancel()
            debouncedSaveTask = nil
            store.saveSettings()
            DiagnosticsService.shared.applySettings(store.settings)
        }
    }

    private func showStatusBanner(_ message: String) {
        statusBannerTask?.cancel()
        withAnimation(.snappy) {
            statusBanner = message
        }
        statusBannerTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.snappy) {
                if statusBanner == message {
                    statusBanner = nil
                }
            }
        }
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
            flushPendingDebouncedSave()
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
                if glassConfig.powerSavingActive {
                    Section {
                        HStack(spacing: 10) {
                            Image(systemName: "leaf.fill")
                                .foregroundStyle(.green)
                            Text("当前处于节能/温控保护状态，棱镜色散、陀螺仪动态光轴与高频流光已自动降载以延长续航。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .listRowBackground(glassRowFill)
                }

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
                        subtitle: glassConfig.powerSavingActive
                            ? "节能保护生效中，已自动暂停棱镜色散"
                            : "在玻璃双层倒角边缘呈现细微的 RGB 棱镜色散与双高光反射",
                        isOn: settingBinding(\.glassChromaticRim),
                        tint: .cyan
                    )
                    .disabled(glassConfig.powerSavingActive)
                    .opacity(glassConfig.powerSavingActive ? 0.55 : 1.0)

                    glassToggleRow(
                        "动态倾斜高光（陀螺仪光轴）",
                        subtitle: glassConfig.powerSavingActive
                            ? "节能保护生效中，已自动暂停陀螺仪光轴"
                            : "轻晃 iPad 时玻璃高光与彩虹色散随真实重力光轴丝滑流转（后台零耗电）",
                        isOn: settingBinding(\.glassMotionTiltHighlight),
                        tint: .indigo
                    )
                    .disabled(glassConfig.powerSavingActive)
                    .opacity(glassConfig.powerSavingActive ? 0.55 : 1.0)

                    glassToggleRow(
                        "触控内发光与液态透镜物理",
                        subtitle: glassConfig.powerSavingActive
                            ? "节能保护生效中，已自动降载物理透镜特效"
                            : "开启按钮按压内发光、滑块与开关光学膨胀透镜、浮窗果冻牵引弹性",
                        isOn: settingBinding(\.glassInteractivePhysics),
                        tint: .blue
                    )
                    .disabled(glassConfig.powerSavingActive)
                    .opacity(glassConfig.powerSavingActive ? 0.55 : 1.0)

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
                            settingBinding(\.penBoxStyle).wrappedValue = .realistic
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
                            settingBinding(\.penBoxStyle).wrappedValue = .icon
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
                            settingBinding(\.toolbarCornerStyle).wrappedValue = .capsule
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
                            settingBinding(\.toolbarCornerStyle).wrappedValue = .rounded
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

                    glassToggleRow(
                        "豆包默认使用桌面端排版（完整扫码视图）",
                        subtitle: "切换后将在下次打开或手动刷新豆包网页引擎时生效",
                        isOn: settingBinding(\.doubaoUseDesktopUA),
                        tint: .indigo
                    )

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
                Section("InkNote 5.3.0 万倍体验精雕与全链路无死角升级") {
                    Label("画布拖拽、缩放与笔迹大进化：全卡片/导图/胶带统一切换原生 UIKit 手势且支持双指捏合让权，无限画布低倍缩放直达 0.06x 且拖拽零漂移，新增智能邻居对齐吸附、套索一键拷贝截图、一键高清 PNG 长图导出与竖排停靠快捷色点", systemImage: "sparkles.rectangle.stack.fill")
                    Label("豆包网页后端与矢量数学再突破：引入回合节点印记彻底杜绝虚拟列表回收漏抓回复，代码块与行内代码无损直通，表格竖线智能转义；原生公式引擎支持单字符简写 \\frac12/\\sqrt25、\\big/\\Bigg 定界符、\\dfrac/\\tfrac 尺寸与键盘避让", systemImage: "function")
                    Label("首页、PDF 与 Markdown 编辑器深度升级：首页支持 iPad 外部拖拽导入、多选批量导入、秒出缩略图与非阻塞玻璃轻提示；分页 PDF 旋转同步旋转笔迹并记住上次阅读页码、新增双指轻点撤销与底部连续页码滑轨；Markdown 文稿新增横屏实时分栏预览与原生 ⌘Z 撤销栈", systemImage: "doc.richtext.fill")
                    Label("学习工具箱与底层稳定性全面打磨：科学计算器修复一元负号并新增公式实时预览、公式模板卡片矢量直显、闪卡新增左右滑动练习与 FIFO 掌握度持久化、录音进度条拖拽防卡顿、未选中 Office/PDF 卡片零 WebView 内存占用且支持 Apple Pencil 穿透涂写", systemImage: "bolt.shield.fill")
                }
                .listRowBackground(glassRowFill)

                Section("InkNote 5.2.0 全链路百倍流畅度与体验大升级") {
                    Label("120Hz 旗舰画布与全对象统一时间线撤销：新增画布对象+笔迹统一撤销/重做时间线（支持 ⌘Z / ⌘⇧Z 与 Pencil Pro 轻捏轮盘重做），视口独立持久化零重绘、离屏视口裁剪、卡片无卡顿实时滑块预览与非选中首帧拖拽零回弹", systemImage: "bolt.shield.fill")
                    Label("PDF 编辑器与 Markdown 文稿全面焕新：彻底修复深色模式白底 PDF 黑墨隐形、后台共享文档零卡顿秒开、放大 1.65x+ 动态超分重渲染、每页独立撤销栈与旋转页支持；文稿编辑器升级中文拼音 IME 零打断内核、大纲点击直达、光标处插入与交互式待办勾选", systemImage: "doc.richtext.fill")
                    Label("AI 双引擎与原生矢量数学大跃升：豆包引擎精准修补立方根 \\sqrt[3]{x}、矩阵/分段括号与角标清理，新增原生公式 AST LRU 缓存与 \\cancel/\\underline/\\overbrace/\\mathcal/\\stackrel 支持，流式阅读不再锁死滚动且闪卡掌握度跨会话持久化", systemImage: "function")
                    Label("流式 Office 导入、精准识别与悬浮工具精雕：Word/Office 导入改流式直写磁盘降内存 90% 并解析 WPS styles.xml 标题；涂抹擦除改带符号转向角不再误擦圈重点；完美形状支持斜椭圆 PCA 与箭头倒钩校验；录音支持进度拖拽/快进与重命名；首页新增防抖搜索摘录、批量移分类与 4 秒回收撤销条", systemImage: "sparkles.rectangle.stack.fill")
                }
                .listRowBackground(glassRowFill)

                Section("InkNote 5.1.0 全量深度检修 · 画布/AI/公式/导入导出/液态玻璃全方位加固") {
                    Label("液态玻璃 3.0 光学内核与交互修复：修正 Metal 3 着色器光轴方向与纯白过曝饱和问题，补齐 Reduce Transparency / 高对比度适配、滑块与确认轨竖滑让权、切后台停流光省电与 VoiceOver 无障碍动作", systemImage: "sparkles.rectangle.stack.fill")
                    Label("数据零丢失与防 Watchdog 闪退架构：Keychain 错误码精准区分锁屏暂不可用，元数据滚动双备份 + 模型容错解码防损坏丢稿，切后台全异步刷盘消除 0x8badf00d，设置落盘差量防抖、后台孤儿文件自动回收与深度链接跳转", systemImage: "lock.shield.fill")
                    Label("无限画布、手写笔与全卡片引擎大修：修复收起导航球回弹、替换原生 PencilKit 标尺、禁止涂抹误擦荧光笔、消除低倍率画布失控扩张、补齐旋转后缩放方向映射、按弧长重采样与顶点锚定提升完美图形拟合精度", systemImage: "pencil.and.outline")
                    Label("AI 双引擎与原生矢量排版满血进化：修复豆包新一轮回退抓取旧答案、嵌套真分数与 .pstrut 单下标还原、不定积分防误伤、AI 多图白底压缩防黑底/413、原生数学引擎扩展 \\boxed/\\overset/\\binom/\\ce 与单遍 Markdown+LaTeX 混排", systemImage: "function")
                    Label("PDF/Word/Markdown/导出与浮窗全面打磨：分页 PDF 捏合防漂移 + 后台抽文本 + 退出释放内存、Markdown 全功能预览与矢量公式、PDF 导出 14400pt 合规缩放 + 矢量导图/AI卡片/美化公式、3D 翻牌闪卡与科学计算器全边界修复", systemImage: "doc.richtext.fill")
                }
                .listRowBackground(glassRowFill)

                Section {
                    DisclosureGroup("查看历史版本更新记录 (v3.3 – v5.0)", isExpanded: $showOlderChangelog) {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("v5.0.1：真分数与定积分四层无损提取、行内矢量混排与 AI 彩色学习卡片重构", systemImage: "function")
                            Label("v5.0.0：原生矢量数学排版引擎、AI 彩色学习卡片单卡/整套直贴画布与豆包深度思考开关", systemImage: "rectangle.3.group.fill")
                            Label("v4.10.0：豆包流式秒结防卡死、MathML 公式防碎行与结构化学习卡片引擎", systemImage: "bolt.badge.checkmark.fill")
                            Label("v4.9.0–4.9.1：原生液态玻璃界面驱动豆包网页后端与深度思考精准拆离", systemImage: "brain.head.profile")
                            Label("v4.8.0–4.8.3：液态玻璃 3.0 Metal 光学引擎、3D 拟物笔具、单调防反转缩放与高清套索识图", systemImage: "sparkles.rectangle.stack.fill")
                            Label("v4.5.0–4.7.0：AI SSE 流式输出、右侧分屏避让、妙控键盘快捷键与全链路安全加固", systemImage: "ipad.landscape")
                            Label("v4.0.0–4.4.0：液态玻璃游走透镜控件、视口记忆、第三方笔防误触与 M3 诊断日志中心", systemImage: "gauge.with.dots.needle.67percent")
                            Label("v3.3–3.9：真无限画布、Prodrafts 对象卡片、极简思维导图、PPT 视图与完美形状", systemImage: "infinity")
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                    }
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
            showStatusBanner(summary)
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
