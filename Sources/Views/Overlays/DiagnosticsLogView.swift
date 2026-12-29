import SwiftUI
import UIKit

struct DiagnosticsLogView: View {
    @EnvironmentObject private var store: DraftStore
    @ObservedObject private var diagnostics = DiagnosticsService.shared
    @Environment(\.colorScheme) private var colorScheme

    @State private var selectedCategory: LogCategory? = nil
    @State private var searchText: String = ""
    @State private var debouncedQuery: String = ""
    @State private var expandedEntryIds: Set<UUID> = []
    @State private var shareFile: ShareableFile? = nil
    @State private var isExportingReport: Bool = false
    @State private var exportReportTask: Task<Void, Never>? = nil
    @State private var toastMessage: String? = nil
    @State private var toastTask: Task<Void, Never>? = nil
    @State private var isConfirmingClear: Bool = false
    @State private var didRetainDashboard: Bool = false

    private static let rowTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "HH:mm:ss.SSS"
        return df
    }()

    private var filteredEntries: [DiagnosticLogEntry] {
        let query = debouncedQuery
        return diagnostics.entries.reversed().filter { entry in
            if let cat = selectedCategory, entry.category != cat {
                return false
            }
            if !query.isEmpty {
                return entry.message.localizedCaseInsensitiveContains(query)
                    || entry.source.localizedCaseInsensitiveContains(query)
                    || entry.category.title.localizedCaseInsensitiveContains(query)
                    || entry.level.upperTag.localizedCaseInsensitiveContains(query)
            }
            return true
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // 1. Last Crash / Abnormal Exit Alert Card (if present)
                    if let crashSummary = diagnostics.lastCrashSummary {
                        crashAlertCard(crashSummary)
                    }

                    // 2. Live Hardware & Telemetry Dashboard
                    telemetryDashboardCard

                    // 3. iPad Air M3 Performance & Battery Settings
                    performanceControlsCard

                    // 4. Action Bar (Export / Copy / Clear)
                    logActionsRow

                    // 5. Interactive Log Browser
                    logBrowserCard
                }
                .padding(18)
                .padding(.bottom, 24)
            }

            if let toast = toastMessage {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text(toast)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .liquidGlassPill(interactive: false)
                .padding(.bottom, 16)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .navigationTitle("性能与诊断日志")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if !didRetainDashboard {
                didRetainDashboard = true
                diagnostics.retainDashboardObserver()
            }
            diagnostics.refreshLiveTelemetry(writeSessionSnapshot: false)
        }
        .onDisappear {
            if didRetainDashboard {
                didRetainDashboard = false
                diagnostics.releaseDashboardObserver()
            }
        }
        .task(id: searchText) {
            let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                debouncedQuery = ""
                return
            }
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }
            debouncedQuery = trimmed
        }
        .onChange(of: diagnostics.entries.count) { _, _ in
            if !expandedEntryIds.isEmpty {
                let valid = Set(diagnostics.entries.map(\.id))
                expandedEntryIds.formIntersection(valid)
            }
        }
        .onDisappear {
            toastTask?.cancel()
            toastTask = nil
            exportReportTask?.cancel()
            exportReportTask = nil
            isExportingReport = false
        }
        .sheet(item: $shareFile) { file in
            ActivityShareSheet(url: file.url)
        }
        .confirmationDialog("清空所有历史诊断日志？", isPresented: $isConfirmingClear, titleVisibility: .visible) {
            Button("清空日志", role: .destructive) {
                diagnostics.clearLogs()
                expandedEntryIds.removeAll()
                showToast("已清空诊断日志与计数")
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将清除内存日志与本地日志文件，不影响任何笔记内容。")
        }
    }

    // MARK: - 1. Crash / OOM Sentinel Card

    private func crashAlertCard(_ summary: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.headline)
                    .foregroundStyle(.red)
                Text("检测到上次异常退出 / 崩溃记录")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.red)
                Spacer()
                Button {
                    UIPasteboard.general.string = DiagnosticsService.redactSensitiveData(summary)
                    showToast("已复制脱敏崩溃摘要")
                } label: {
                    Label("复制", systemImage: "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.red.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.red)

                Button {
                    withAnimation(InkMotion.popover) {
                        diagnostics.dismissCrashBanner()
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
            }

            Text(summary)
                .font(.system(size: 11, weight: .regular, design: .monospaced))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(colorScheme == .dark ? 0.14 : 0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .padding(16)
        .plainSurfacePanel(cornerRadius: 22)
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.red.opacity(0.45), lineWidth: 1.2)
        )
    }

    // MARK: - 2. Live Hardware & Telemetry Dashboard

    private var telemetryDashboardCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "ipad.landscape")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.mint)
                    .frame(width: 34, height: 34)
                    .background(Color.mint.opacity(0.16), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(diagnostics.hardware.displayName)
                            .font(.subheadline.weight(.bold))
                        if diagnostics.hardware.isAirM3 {
                            Text("M3 专属优化")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.mint.gradient, in: Capsule())
                        }
                    }
                    Text("\(String(format: "%.1f", diagnostics.hardware.ramGB)) GB 统一内存 · \(diagnostics.hardware.maxFPS)Hz @\(Int(diagnostics.hardware.screenScale))x · 场景: \(diagnostics.activeContext)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Button {
                    diagnostics.refreshLiveTelemetry(writeSessionSnapshot: false)
                    showToast("已刷新实时遥测数据")
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.primary)
                        .frame(width: 30, height: 30)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.liquidGlassPress(material: .tinted))
            }

            // 2x2 Telemetry Grid
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                telemetryTile(
                    title: "内存占用 (phys_footprint)",
                    value: "\(diagnostics.memoryFootprintMB) MB",
                    detail: "剩余可用 \(diagnostics.availableMemoryMB) MB · 缓存上限 \(diagnostics.hardware.recommendedMediaCacheMB)MB",
                    icon: "memorychip",
                    tint: diagnostics.memoryFootprintMB > 900 ? .red : (diagnostics.memoryFootprintMB > 550 ? .orange : .blue)
                )

                telemetryTile(
                    title: "温控与自适应降效",
                    value: diagnostics.thermalDisplayChinese,
                    detail: diagnostics.isPowerSavingActive ? "已激活冷静省电降效" : "标准全效运行中",
                    icon: "thermometer.medium",
                    tint: thermalBadgeColor
                )

                telemetryTile(
                    title: "电池与续航估算",
                    value: diagnostics.batteryPercent >= 0 ? "\(diagnostics.batteryPercent)% · \(diagnostics.batteryStateLabel)" : "电量不可用",
                    detail: batteryDetailText,
                    icon: diagnostics.isLowPowerMode ? "battery.25percent" : "battery.75percent",
                    tint: diagnostics.isLowPowerMode ? .orange : .purple
                )

                telemetryTile(
                    title: "主线程流畅度 / 卡顿",
                    value: "\(diagnostics.estimatedFPS) FPS · \(diagnostics.hitchCount) 次卡顿",
                    detail: diagnostics.hitchCount > 0
                        ? "重度(≥500ms) \(diagnostics.severeHitchCount) 次 · 最近 \(diagnostics.lastHitchMs)ms"
                        : "当前会话零主线程掉帧卡顿",
                    icon: "waveform.path.ecg",
                    tint: diagnostics.severeHitchCount > 0 ? .red : (diagnostics.hitchCount > 0 ? .orange : .green)
                )
            }
        }
        .padding(16)
        .plainSurfacePanel(cornerRadius: 22)
    }

    private var thermalBadgeColor: Color {
        switch diagnostics.thermalState {
        case .nominal: return .green
        case .fair: return .yellow
        case .serious: return .orange
        case .critical: return .red
        @unknown default: return .gray
        }
    }

    private var batteryDetailText: String {
        let drop = diagnostics.sessionBatteryDropPercent
        if let drain = diagnostics.estimatedDrainPerHour {
            return "本轮掉电 \(drop)% · 估算 \(String(format: "%.1f", drain))%/小时"
        }
        return "本轮掉电 \(drop)% · 估算需连续亮屏 ≥15 分钟"
    }

    private func telemetryTile(title: String, value: String, detail: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(value)
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(tint.opacity(colorScheme == .dark ? 0.14 : 0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(tint.opacity(0.24), lineWidth: 0.8)
        )
    }

    // MARK: - 3. M3 Air Performance & Battery Controls

    private var performanceControlsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("iPad Air M3 性能与续航策略", systemImage: "cpu.fill")
                    .font(.subheadline.weight(.bold))
                Spacer()
                if diagnostics.isPowerSavingActive {
                    Text("省电降效中")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.orange.opacity(0.16), in: Capsule())
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                LiquidGlassTravellingTabs(
                    items: PerformanceProfileMode.allCases,
                    selection: settingBinding(\.performanceProfile),
                    title: \.rawValue,
                    compact: false
                )
                Text(store.settings.performanceProfile.subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Divider().opacity(0.35)

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("温控 / 低电量自动降效")
                        .font(.subheadline.weight(.medium))
                    Text("机身明显发热、开启低电量模式或电量 ≤15% 时自动降低玻璃光效与画布缩放渲染倍率")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                LiquidGlassSwitch(isOn: settingBinding(\.autoThermalThrottle), tint: .mint, compact: true)
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("主线程卡顿监测（仅前台）")
                        .font(.subheadline.weight(.medium))
                    Text("自动记录 ≥180ms 的界面掉帧卡顿；切入后台立即释放监听器，零后台耗电")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                LiquidGlassSwitch(isOn: settingBinding(\.diagnosticsHitchMonitor), tint: .orange, compact: true)
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("详细调试日志 (Debug)")
                        .font(.subheadline.weight(.medium))
                    Text("记录更多内部生命周期细节，排查疑难问题时可临时开启")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                LiquidGlassSwitch(isOn: settingBinding(\.diagnosticsVerboseLogging), tint: .blue, compact: true)
            }

            Divider().opacity(0.35)

            HStack(spacing: 12) {
                LiquidGlassActionButton(
                    title: "立即释放内存缓存（图片 & 缩略图）",
                    pendingTitle: "正在释放缓存...",
                    successTitle: "缓存已释放",
                    icon: "sparkles.rectangle.stack",
                    size: .md,
                    tint: .mint,
                    material: .tinted
                ) {
                    let before = DiagnosticsService.currentMemoryFootprintMB()
                    store.purgeMemoryCaches(reason: "用户手动清理")
                    try? await Task.sleep(nanoseconds: 160_000_000)
                    diagnostics.refreshLiveTelemetry(writeSessionSnapshot: false)
                    let after = DiagnosticsService.currentMemoryFootprintMB()
                    showToast("已释放内存缓存：\(before)MB → \(after)MB")
                    return true
                }

                Spacer(minLength: 4)

                Text("\(diagnostics.memoryFootprintMB) MB")
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .plainSurfacePanel(cornerRadius: 22)
    }

    // MARK: - 4. Export / Copy / Clear Actions

    private var logActionsRow: some View {
        HStack(spacing: 10) {
            Button {
                guard !isExportingReport else { return }
                isExportingReport = true
                let settingsSnapshot = store.settings
                let draftCount = store.drafts.count
                exportReportTask?.cancel()
                exportReportTask = Task {
                    let url = await diagnostics.exportDiagnosticReportAsync(settings: settingsSnapshot, draftCount: draftCount)
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        isExportingReport = false
                        if let url {
                            shareFile = ShareableFile(url: url)
                        } else {
                            showToast("导出诊断报告失败")
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    if isExportingReport {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(0.75)
                    } else {
                        Image(systemName: "square.and.arrow.up")
                    }
                    Text(isExportingReport ? "正在生成报告..." : "导出完整报告 (.txt)")
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(Color.accentColor.gradient, in: Capsule())
            }
            .disabled(isExportingReport)
            .buttonStyle(.liquidGlassPress(material: .tinted))

            Button {
                UIPasteboard.general.string = diagnostics.copyRecentSummary(limit: 80)
                showToast("已复制最近 80 条脱敏诊断日志")
            } label: {
                Label("复制摘要", systemImage: "doc.on.doc")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color.primary.opacity(0.08), in: Capsule())
            }
            .buttonStyle(.liquidGlassPress(material: .tinted))

            Button {
                isConfirmingClear = true
            } label: {
                Label("清空", systemImage: "trash")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color.red.opacity(0.12), in: Capsule())
            }
            .buttonStyle(.liquidGlassPress(material: .tinted))
        }
    }

    // MARK: - 5. Interactive Log Browser

    private var logBrowserCard: some View {
        let allEntries = diagnostics.entries
        let entries = filteredEntries
        var categoryCounts: [LogCategory: Int] = [:]
        for item in allEntries {
            categoryCounts[item.category, default: 0] += 1
        }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("运行日志浏览器", systemImage: "terminal.fill")
                    .font(.subheadline.weight(.bold))
                Spacer()
                Text("显示 \(entries.count) / \(allEntries.count) 条")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            // Category Filter Pills
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    categoryFilterPill(title: "全部", count: allEntries.count, tint: .accentColor, isSelected: selectedCategory == nil) {
                        selectedCategory = nil
                    }
                    ForEach(LogCategory.allCases) { cat in
                        let count = categoryCounts[cat] ?? 0
                        categoryFilterPill(
                            title: cat.title,
                            icon: cat.systemImage,
                            count: count,
                            tint: Color(hex: cat.badgeHex),
                            isSelected: selectedCategory == cat
                        ) {
                            selectedCategory = (selectedCategory == cat) ? nil : cat
                        }
                    }
                }
            }

            // Search Field
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("筛选日志关键词、来源模块或级别...", text: $searchText)
                    .font(.caption)
                    .textFieldStyle(.plain)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            // Monospaced Log Rows
            if entries.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                    Text("当前筛选条件下暂无日志")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
            } else {
                LazyVStack(spacing: 6) {
                    ForEach(entries) { entry in
                        logEntryRow(entry)
                    }
                }
            }
        }
        .padding(16)
        .plainSurfacePanel(cornerRadius: 22)
    }

    private func categoryFilterPill(
        title: String,
        icon: String? = nil,
        count: Int,
        tint: Color,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 10, weight: .bold))
                }
                Text(title)
                    .font(.caption.weight(.semibold))
                Text("\(count)")
                    .font(.caption2.monospacedDigit().weight(.bold))
                    .opacity(0.85)
            }
            .foregroundStyle(isSelected ? .white : tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(isSelected ? tint : tint.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func logEntryRow(_ entry: DiagnosticLogEntry) -> some View {
        let isExpanded = expandedEntryIds.contains(entry.id)
        let catColor = Color(hex: entry.category.badgeHex)
        let lvlColor = levelColor(entry.level)

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(Self.rowTimeFormatter.string(from: entry.timestamp))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)

                Text(entry.category.title)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(catColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(catColor.opacity(0.14), in: Capsule())

                if entry.level != .info {
                    Text(entry.level.upperTag)
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(lvlColor)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(lvlColor.opacity(0.15), in: Capsule())
                }

                Text(entry.source)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text("\(entry.memoryMB)MB · \(entry.thermalState)")
                    .font(.system(size: 9.5, weight: .regular, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Text(entry.message)
                .font(.system(size: 11, weight: .regular, design: .monospaced))
                .foregroundStyle(.primary)
                .lineLimit(isExpanded ? nil : 2)
                .frame(maxWidth: .infinity, alignment: .leading)

            if isExpanded {
                HStack {
                    Text("BAT: \(entry.batteryPercent >= 0 ? "\(entry.batteryPercent)%" : "--")")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        let rawLine = "[\(Self.rowTimeFormatter.string(from: entry.timestamp))] [\(entry.level.upperTag)] [\(entry.category.title)] [\(entry.source)] \(entry.message)"
                        UIPasteboard.general.string = DiagnosticsService.redactSensitiveData(rawLine)
                        showToast("已复制该条脱敏日志")
                    } label: {
                        Label("复制此条", systemImage: "doc.on.doc")
                            .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(
                    (entry.level == .error || entry.level == .fault)
                        ? Color.red.opacity(colorScheme == .dark ? 0.14 : 0.07)
                        : Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.04)
                )
        )
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeInOut(duration: 0.16)) {
                if isExpanded {
                    expandedEntryIds.remove(entry.id)
                } else {
                    expandedEntryIds.insert(entry.id)
                }
            }
        }
    }

    private func levelColor(_ level: LogLevel) -> Color {
        switch level {
        case .debug: return .gray
        case .info: return .blue
        case .warn: return .orange
        case .error: return .red
        case .fault: return .purple
        }
    }

    // MARK: - Helpers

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

    private func showToast(_ text: String) {
        toastTask?.cancel()
        withAnimation(InkMotion.toast) {
            toastMessage = text
        }
        toastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            if toastMessage == text {
                withAnimation(InkMotion.toast) {
                    toastMessage = nil
                }
            }
        }
    }
}
