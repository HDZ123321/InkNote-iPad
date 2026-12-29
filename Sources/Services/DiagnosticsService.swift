import Darwin
import Foundation
import OSLog
import QuartzCore
import SwiftUI
import UIKit

// MARK: - Async-Signal-Safe Crash Persistence Globals

private nonisolated(unsafe) var gCrashSignalPath: UnsafeMutablePointer<CChar>? = nil
private nonisolated(unsafe) var gCrashSignalPrefix: UnsafeMutablePointer<CChar>? = nil
private nonisolated(unsafe) var gCrashSignalPrefixLen: Int = 0
private nonisolated(unsafe) var gCrashExceptionPath: UnsafeMutablePointer<CChar>? = nil
private nonisolated(unsafe) var gPreviousExceptionHandler: (@convention(c) (NSException) -> Void)? = nil

private func inkNoteSignalHandler(_ sig: Int32) {
    if let path = gCrashSignalPath {
        let fd = Darwin.open(path, O_WRONLY | O_CREAT | O_TRUNC, mode_t(0o600))
        if fd >= 0 {
            if let prefix = gCrashSignalPrefix, gCrashSignalPrefixLen > 0 {
                _ = Darwin.write(fd, prefix, gCrashSignalPrefixLen)
            }
            var n = sig < 0 ? -sig : sig
            var digits: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8) = (0, 0, 0, 0, 0, 0, 0, 10)
            var idx = 7
            repeat {
                idx -= 1
                let ch = UInt8(48 + (n % 10))
                switch idx {
                case 6: digits.6 = ch
                case 5: digits.5 = ch
                case 4: digits.4 = ch
                case 3: digits.3 = ch
                case 2: digits.2 = ch
                case 1: digits.1 = ch
                default: digits.0 = ch
                }
                n /= 10
            } while n > 0 && idx > 0

            // Write decimal digits + trailing newline using pure C pointer math (zero Swift closures/exclusivity checks)
            var chOut: UInt8 = 0
            for pos in idx..<8 {
                switch pos {
                case 0: chOut = digits.0
                case 1: chOut = digits.1
                case 2: chOut = digits.2
                case 3: chOut = digits.3
                case 4: chOut = digits.4
                case 5: chOut = digits.5
                case 6: chOut = digits.6
                default: chOut = digits.7
                }
                _ = Darwin.write(fd, &chOut, 1)
            }
            _ = Darwin.close(fd)
        }
    }
    Darwin.signal(sig, SIG_DFL)
    Darwin.raise(sig)
}

private func inkNoteUncaughtExceptionHandler(_ exception: NSException) {
    let stack = exception.callStackSymbols.prefix(24).joined(separator: "\n")
    let payload = """
    Uncaught NSException: \(exception.name.rawValue)
    Reason: \(exception.reason ?? "nil")
    Timestamp: \(ISO8601DateFormatter().string(from: Date()))
    CallStack:
    \(stack)
    """
    if let path = gCrashExceptionPath {
        let pathStr = String(cString: path)
        try? payload.write(toFile: pathStr, atomically: true, encoding: .utf8)
    }
    gPreviousExceptionHandler?(exception)
}

// MARK: - Hardware Profile

struct DeviceHardwareProfile: Equatable, Codable, Sendable {
    let machineIdentifier: String
    let displayName: String
    let ramGB: Double
    let maxFPS: Int
    let screenScale: CGFloat
    let isAirM3: Bool
    let recommendedMediaCacheMB: Int
    let recommendedThumbCacheMB: Int

    @MainActor
    static func detect() -> DeviceHardwareProfile {
        var systemInfo = utsname()
        uname(&systemInfo)
        let machine = Mirror(reflecting: systemInfo.machine).children.reduce(into: "") { acc, element in
            guard let value = element.value as? Int8, value != 0 else { return }
            acc.append(Character(UnicodeScalar(UInt8(value))))
        }

        let displayName: String
        switch machine {
        case "iPad15,3", "iPad15,4":
            displayName = "iPad Air 11\" (M3)"
        case "iPad15,5", "iPad15,6":
            displayName = "iPad Air 13\" (M3)"
        case "iPad14,8", "iPad14,9":
            displayName = "iPad Air 11\" (M2)"
        case "iPad14,10", "iPad14,11":
            displayName = "iPad Air 13\" (M2)"
        default:
            displayName = "\(UIDevice.current.model) (\(machine))"
        }

        let ramGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0
        let activeScreen = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.screen
        let maxFPS = max(60, activeScreen?.maximumFramesPerSecond ?? 60)
        let screenScale = max(1.0, activeScreen?.scale ?? 2.0)
        let isAirM3 = machine.hasPrefix("iPad15,3")
            || machine.hasPrefix("iPad15,4")
            || machine.hasPrefix("iPad15,5")
            || machine.hasPrefix("iPad15,6")

        let mediaCacheMB: Int
        let thumbCacheMB: Int
        if isAirM3 || ramGB <= 8.5 {
            mediaCacheMB = 120
            thumbCacheMB = 36
        } else if ramGB > 10.0 {
            mediaCacheMB = 180
            thumbCacheMB = 48
        } else {
            mediaCacheMB = 140
            thumbCacheMB = 40
        }

        return DeviceHardwareProfile(
            machineIdentifier: machine,
            displayName: displayName,
            ramGB: ramGB,
            maxFPS: maxFPS,
            screenScale: screenScale,
            isAirM3: isAirM3,
            recommendedMediaCacheMB: mediaCacheMB,
            recommendedThumbCacheMB: thumbCacheMB
        )
    }
}

// MARK: - Diagnostic Log Data Models

enum LogCategory: String, CaseIterable, Codable, Identifiable, Sendable {
    case feature
    case crash
    case hitch
    case perf
    case power
    case error

    var id: String { rawValue }

    var title: String {
        switch self {
        case .feature: return "功能"
        case .crash: return "闪退"
        case .hitch: return "卡顿"
        case .perf: return "性能"
        case .power: return "耗电"
        case .error: return "错误"
        }
    }

    var systemImage: String {
        switch self {
        case .feature: return "sparkles"
        case .crash: return "exclamationmark.octagon.fill"
        case .hitch: return "tortoise.fill"
        case .perf: return "gauge.with.dots.needle.67percent"
        case .power: return "battery.75percent"
        case .error: return "xmark.circle.fill"
        }
    }

    var badgeHex: String {
        switch self {
        case .feature: return "#007AFF"
        case .crash: return "#FF3B30"
        case .hitch: return "#FF9500"
        case .perf: return "#34C759"
        case .power: return "#AF52DE"
        case .error: return "#FF2D55"
        }
    }
}

enum LogLevel: String, CaseIterable, Codable, Sendable {
    case debug
    case info
    case warn
    case error
    case fault

    var upperTag: String {
        rawValue.uppercased()
    }
}

struct DiagnosticLogEntry: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let timestamp: Date
    let level: LogLevel
    let category: LogCategory
    let source: String
    let message: String
    let memoryMB: Int
    let thermalState: String
    let batteryPercent: Int

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        level: LogLevel,
        category: LogCategory,
        source: String,
        message: String,
        memoryMB: Int,
        thermalState: String,
        batteryPercent: Int
    ) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.category = category
        self.source = source
        self.message = message
        self.memoryMB = memoryMB
        self.thermalState = thermalState
        self.batteryPercent = batteryPercent
    }
}

// MARK: - Session Sentinel Snapshot

private struct ActiveSessionSnapshot: Codable, Sendable {
    let sessionId: String
    let startedAt: Date
    let updatedAt: Date
    let appVersion: String
    let activeContext: String
    let memoryFootprintMB: Int
    let availableMemoryMB: Int
    let thermalState: String
    let batteryPercent: Int
    let isPowerSavingActive: Bool
}

// MARK: - Thread-Safe Shared Log State & Rolling File Writer

private final class DiagnosticsSharedCore: @unchecked Sendable {
    static let shared = DiagnosticsSharedCore()

    let ioQueue = DispatchQueue(label: "com.inknote.diagnostics.io", qos: .utility)
    let osLogger = Logger(subsystem: "com.inknote.ipad", category: "Diagnostics")

    private let lock = NSLock()
    private var _verboseLogging: Bool = false
    private var _cachedBatteryPercent: Int = -1
    private var _isPowerSavingActive: Bool = false
    private let maxFileBytes: UInt64 = 2_000_000
    private let maxArchiveCount: Int = 4

    let logsDir: URL
    let currentLogURL: URL
    let signalCrashURL: URL
    let exceptionCrashURL: URL
    let sessionActiveURL: URL

    private let lineTimestampFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return df
    }()

    private let archiveTimestampFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyyMMdd_HHmmss_SSS"
        return df
    }()

    private init() {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let baseDir = docs.appendingPathComponent("InkNoteProData", isDirectory: true)
        self.logsDir = baseDir.appendingPathComponent("Logs", isDirectory: true)
        self.currentLogURL = logsDir.appendingPathComponent("inknote_current.log")
        self.signalCrashURL = logsDir.appendingPathComponent("crash_signal.log")
        self.exceptionCrashURL = logsDir.appendingPathComponent("crash_exception.log")
        self.sessionActiveURL = logsDir.appendingPathComponent("session_active.json")
        try? fm.createDirectory(at: logsDir, withIntermediateDirectories: true)
    }

    var verboseLogging: Bool {
        get { lock.withLock { _verboseLogging } }
        set { lock.withLock { _verboseLogging = newValue } }
    }

    var cachedBatteryPercent: Int {
        get { lock.withLock { _cachedBatteryPercent } }
        set { lock.withLock { _cachedBatteryPercent = newValue } }
    }

    var isPowerSavingActive: Bool {
        get { lock.withLock { _isPowerSavingActive } }
        set { lock.withLock { _isPowerSavingActive = newValue } }
    }

    func formatLine(_ entry: DiagnosticLogEntry, alreadyRedacted: Bool = false) -> String {
        let ts = lock.withLock { lineTimestampFormatter.string(from: entry.timestamp) }
        let flattened = entry.message
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " | ")
        let singleLineMsg = alreadyRedacted ? flattened : DiagnosticsService.redactSensitiveData(flattened)
        let batStr = entry.batteryPercent >= 0 ? "\(entry.batteryPercent)%" : "--%"
        return "[\(ts)] [\(entry.level.upperTag)] [\(entry.category.rawValue.uppercased())] [\(entry.source)] [MEM:\(entry.memoryMB)MB|THM:\(entry.thermalState)|BAT:\(batStr)] \(singleLineMsg)"
    }

    func appendLineToDisk(_ line: String) {
        ioQueue.async { [self] in
            let fm = FileManager.default
            try? fm.createDirectory(at: logsDir, withIntermediateDirectories: true)
            rotateIfNeeded(fm: fm)
            guard let data = (line + "\n").data(using: .utf8) else { return }
            if fm.fileExists(atPath: currentLogURL.path) {
                if let handle = try? FileHandle(forWritingTo: currentLogURL) {
                    defer { try? handle.close() }
                    _ = try? handle.seekToEnd()
                    try? handle.write(contentsOf: data)
                }
            } else {
                try? data.write(to: currentLogURL, options: .atomic)
            }
        }
    }

    private func rotateIfNeeded(fm: FileManager) {
        guard let attrs = try? fm.attributesOfItem(atPath: currentLogURL.path),
              let fileSize = (attrs[.size] as? NSNumber)?.uint64Value,
              fileSize >= maxFileBytes else {
            return
        }
        let stamp = lock.withLock { archiveTimestampFormatter.string(from: Date()) }
        let suffix = String(UUID().uuidString.prefix(4))
        let archiveURL = logsDir.appendingPathComponent("inknote_\(stamp)_\(suffix).log")
        try? fm.moveItem(at: currentLogURL, to: archiveURL)
        pruneArchives(fm: fm)
    }

    private func pruneArchives(fm: FileManager) {
        guard let files = try? fm.contentsOfDirectory(
            at: logsDir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        let archives = files.filter { url in
            let name = url.lastPathComponent
            let isRotated = name.hasPrefix("inknote_") && name.hasSuffix(".log") && name != "inknote_current.log"
            let isArchivedCrash = name.hasPrefix("archived_") && name.hasSuffix(".log")
            return isRotated || isArchivedCrash
        }.sorted { lhs, rhs in
            let d1 = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let d2 = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return d1 > d2
        }
        if archives.count > maxArchiveCount {
            for oldURL in archives.dropFirst(maxArchiveCount) {
                try? fm.removeItem(at: oldURL)
            }
        }
    }

    func loadRecentEntries(limit: Int, maxTailBytes: Int = 65_536) -> [DiagnosticLogEntry] {
        guard let handle = try? FileHandle(forReadingFrom: currentLogURL) else {
            return []
        }
        defer { try? handle.close() }
        let endOffset = (try? handle.seekToEnd()) ?? 0
        guard endOffset > 0 else { return [] }
        let startOffset = endOffset > UInt64(maxTailBytes) ? (endOffset - UInt64(maxTailBytes)) : 0
        _ = try? handle.seek(toOffset: startOffset)
        guard let data = try? handle.readToEnd(), !data.isEmpty else { return [] }
        let text = String(decoding: data, as: UTF8.self)
        var rawLines = text.split(whereSeparator: \.isNewline)
        if startOffset > 0 && !rawLines.isEmpty {
            rawLines.removeFirst() // Drop partial first line when seeking mid-file
        }
        let lines = rawLines.suffix(limit)
        var parsed: [DiagnosticLogEntry] = []
        parsed.reserveCapacity(lines.count)
        for rawLine in lines {
            if let entry = parseLine(String(rawLine)) {
                parsed.append(entry)
            }
        }
        return parsed
    }

    private func parseLine(_ line: String) -> DiagnosticLogEntry? {
        // Expected: [yyyy-MM-dd HH:mm:ss.SSS] [LEVEL] [CAT] [SRC] [MEM:xxMB|THM:xxx|BAT:xx%] message
        guard line.hasPrefix("[") else { return nil }
        var remainder = line[...]
        var brackets: [String] = []
        for _ in 0..<5 {
            guard remainder.first == "[",
                  let closeIdx = remainder.firstIndex(of: "]") else { break }
            let token = String(remainder[remainder.index(after: remainder.startIndex)..<closeIdx])
            brackets.append(token)
            remainder = remainder[remainder.index(after: closeIdx)...].drop(while: { $0 == " " })
        }
        guard brackets.count == 5 else { return nil }

        let date = lock.withLock { lineTimestampFormatter.date(from: brackets[0]) } ?? Date()
        let level = LogLevel(rawValue: brackets[1].lowercased()) ?? .info
        let category = LogCategory(rawValue: brackets[2].lowercased()) ?? .feature
        let source = brackets[3]
        let telemetryParts = brackets[4].split(separator: "|")
        var mem = 0
        var thm = "nominal"
        var bat = -1
        for part in telemetryParts {
            if part.hasPrefix("MEM:") {
                let num = part.dropFirst(4).replacingOccurrences(of: "MB", with: "")
                mem = Int(num) ?? 0
            } else if part.hasPrefix("THM:") {
                thm = String(part.dropFirst(4))
            } else if part.hasPrefix("BAT:") {
                let num = part.dropFirst(4).replacingOccurrences(of: "%", with: "")
                bat = Int(num) ?? -1
            }
        }
        return DiagnosticLogEntry(
            timestamp: date,
            level: level,
            category: category,
            source: source,
            message: String(remainder),
            memoryMB: mem,
            thermalState: thm,
            batteryPercent: bat
        )
    }

    func clearAllLogFiles() {
        ioQueue.async { [self] in
            let fm = FileManager.default
            guard let files = try? fm.contentsOfDirectory(at: logsDir, includingPropertiesForKeys: nil) else { return }
            for file in files {
                let name = file.lastPathComponent
                if (name.hasPrefix("inknote_") || name.hasPrefix("archived_")) && name.hasSuffix(".log") {
                    try? fm.removeItem(at: file)
                }
            }
        }
    }

    func readCurrentLogTail(maxBytes: Int = 180_000) -> String {
        ioQueue.sync { [self] in
            guard let data = try? Data(contentsOf: currentLogURL), !data.isEmpty else { return "" }
            if data.count <= maxBytes {
                return String(data: data, encoding: .utf8) ?? ""
            }
            let slice = data.suffix(maxBytes)
            return "... (truncated earlier lines)\n" + (String(decoding: slice, as: UTF8.self))
        }
    }
}

// MARK: - DisplayLink Weak Target Proxy

@MainActor
private final class DisplayLinkProxy: NSObject {
    weak var owner: DiagnosticsService?

    init(owner: DiagnosticsService) {
        self.owner = owner
    }

    @objc func handleTick(_ link: CADisplayLink) {
        owner?.processDisplayLinkTick(link)
    }
}

// MARK: - Lightweight Power Saving State (Isolates Root & Canvas Views from High-Frequency Telemetry Re-Renders)

@MainActor
final class PowerSavingState: ObservableObject {
    static let shared = PowerSavingState()

    @Published private(set) var isActive: Bool = false

    private init() {}

    func update(_ active: Bool) {
        if isActive != active {
            isActive = active
        }
    }
}

// MARK: - Main Diagnostics & Telemetry Service

@MainActor
final class DiagnosticsService: ObservableObject {
    static let shared = DiagnosticsService()

    let hardware: DeviceHardwareProfile

    @Published private(set) var entries: [DiagnosticLogEntry] = []
    @Published var lastCrashSummary: String? = nil

    // Hitch / Jank Telemetry
    @Published var hitchCount: Int = 0
    @Published var severeHitchCount: Int = 0
    @Published var lastHitchMs: Int = 0
    @Published var estimatedFPS: Int = 60

    // Memory, Thermal & Battery Telemetry
    @Published var memoryFootprintMB: Int = 0
    @Published var availableMemoryMB: Int = 0
    @Published var thermalState: ProcessInfo.ThermalState = .nominal
    @Published var isLowPowerMode: Bool = false
    @Published var batteryPercent: Int = -1
    @Published var batteryStateLabel: String = "未知"
    @Published var sessionBatteryDropPercent: Int = 0
    @Published var estimatedDrainPerHour: Double? = nil
    @Published var isPowerSavingActive: Bool = false
    @Published var activeContext: String = "首页"

    private let maxInMemoryEntries = 500
    private let sessionId = UUID().uuidString
    private let sessionStartDate = Date()

    private var hasStarted = false
    private var isForegroundActive = true
    private var performanceProfile: PerformanceProfileMode = .balanced
    private var autoThermalThrottle: Bool = true
    private var hitchMonitorEnabled: Bool = true

    // Battery session tracking
    private var sessionStartBatteryPercent: Int? = nil
    private var lastObservedBatteryState: UIDevice.BatteryState = .unknown
    private var activeAccumulatedSeconds: TimeInterval = 0
    private var activeResumedAt: Date? = Date()

    // Low-overhead DisplayLink hitch detector state (20Hz polling preserves ProMotion idle power)
    private var displayLink: CADisplayLink? = nil
    private var displayLinkProxy: DisplayLinkProxy? = nil
    private var lastFrameTimestamp: CFTimeInterval = 0
    private var fpsWindowStart: CFTimeInterval = 0
    private var worstDeltaInWindow: CFTimeInterval = 0
    private var lastHitchLogUptime: CFTimeInterval = 0

    // Periodic telemetry timer
    private var telemetryTimer: Timer? = nil
    private var lastHeartbeatDate: Date = .distantPast
    private var observerTokens: [NSObjectProtocol] = []

    private var lastSnapshotSignature: String = ""
    private var lastSessionSnapshotWriteTime: TimeInterval = 0
    private var dashboardVisibleCount: Int = 0
    private var pendingInMemoryEntries: [DiagnosticLogEntry] = []
    private var inMemoryFlushScheduled: Bool = false

    func retainDashboardObserver() {
        dashboardVisibleCount += 1
        updateHitchMonitorState()
    }

    func releaseDashboardObserver() {
        dashboardVisibleCount = max(0, dashboardVisibleCount - 1)
        updateHitchMonitorState()
    }

    private init() {
        self.hardware = DeviceHardwareProfile.detect()
        self.estimatedFPS = hardware.maxFPS
        // Load only the recent tail asynchronously off the main thread to avoid cold-start stalls
        let limit = maxInMemoryEntries
        Task.detached(priority: .utility) {
            let loaded = DiagnosticsSharedCore.shared.loadRecentEntries(limit: limit)
            guard !loaded.isEmpty else { return }
            await MainActor.run {
                let svc = DiagnosticsService.shared
                if svc.entries.isEmpty {
                    svc.entries = loaded
                } else {
                    let combined = (loaded + svc.entries).suffix(limit)
                    svc.entries = Array(combined)
                }
            }
        }
    }

    // MARK: - Lifecycle & Configuration

    func start(settings: AppSettings) {
        applySettings(settings)
        guard !hasStarted else { return }
        hasStarted = true

        UIDevice.current.isBatteryMonitoringEnabled = true
        refreshBatterySnapshot(captureBaselineIfNeeded: true)
        refreshLiveTelemetry(writeSessionSnapshot: false)

        // 1. Inspect previous session crash / OOM / Watchdog artifacts BEFORE overwriting
        inspectPreviousSessionArtifacts()

        // 2. Install uncaught NSException & POSIX signal handlers
        installCrashHandlers()

        // 3. Observe system thermal, power, memory & battery notifications
        installSystemObservers()

        // 4. Mark active session & start foreground telemetry + hitch monitor
        isForegroundActive = true
        activeResumedAt = Date()
        recomputePowerSavingState(logTransition: false)
        writeActiveSessionSnapshot()
        startTelemetryTimer()
        updateHitchMonitorState()

        Self.log(
            .feature,
            level: .info,
            source: "Launch",
            "应用启动 | \(hardware.displayName) (\(hardware.machineIdentifier)) | RAM \(String(format: "%.1f", hardware.ramGB))GB | \(hardware.maxFPS)Hz @\(Int(hardware.screenScale))x | 性能档位: \(performanceProfile.rawValue)"
        )
    }

    func applySettings(_ settings: AppSettings) {
        let prevProfile = performanceProfile
        let prevAutoThrottle = autoThermalThrottle
        let prevHitch = hitchMonitorEnabled

        performanceProfile = settings.performanceProfile
        autoThermalThrottle = settings.autoThermalThrottle
        hitchMonitorEnabled = settings.diagnosticsHitchMonitor
        DiagnosticsSharedCore.shared.verboseLogging = settings.diagnosticsVerboseLogging

        recomputePowerSavingState(logTransition: hasStarted)

        if hasStarted && prevHitch != hitchMonitorEnabled {
            updateHitchMonitorState()
            Self.log(.perf, level: .info, source: "Diagnostics", "主线程卡顿监测已\(hitchMonitorEnabled ? "开启" : "关闭")")
        }
        if hasStarted && (prevProfile != performanceProfile || prevAutoThrottle != autoThermalThrottle) {
            Self.log(.power, level: .info, source: "PowerGovernor", "性能配置更新: 档位=\(performanceProfile.rawValue), 自动温控降效=\(autoThermalThrottle ? "开" : "关"), 当前省电降效=\(isPowerSavingActive ? "激活" : "关闭")")
        }
    }

    func markScenePhase(_ phase: ScenePhase) {
        guard hasStarted else { return }
        switch phase {
        case .active:
            if !isForegroundActive {
                isForegroundActive = true
                activeResumedAt = Date()
            }
            refreshLiveTelemetry(writeSessionSnapshot: true)
            startTelemetryTimer()
            updateHitchMonitorState()
            Self.log(.feature, level: .debug, source: "ScenePhase", "进入前台活跃状态 (Context: \(activeContext))")

        case .inactive:
            stopHitchMonitor()
            writeActiveSessionSnapshot()

        case .background:
            if isForegroundActive {
                if let resumed = activeResumedAt {
                    activeAccumulatedSeconds += max(0, Date().timeIntervalSince(resumed))
                }
                activeResumedAt = nil
                isForegroundActive = false
            }
            stopHitchMonitor()
            stopTelemetryTimer()
            clearActiveSessionSnapshot()
            Self.log(.power, level: .info, source: "ScenePhase", "进入后台，已停止前台遥测与卡顿监听（零后台耗电）")

        @unknown default:
            break
        }
    }

    func setActiveContext(_ context: String) {
        guard activeContext != context else { return }
        activeContext = context
        if hasStarted && isForegroundActive {
            writeActiveSessionSnapshot()
        }
    }

    func dismissCrashBanner() {
        lastCrashSummary = nil
    }

    // MARK: - Privacy Redaction

    nonisolated private static let redactionRules: [(NSRegularExpression, String)] = {
        let patterns: [(String, String)] = [
            (#"\bsk-(?:proj-|ant-)?[A-Za-z0-9_-]{12,}\b"#, "sk-***REDACTED***"),
            (#"\bAIza[0-9A-Za-z_-]{20,}\b"#, "AIza***REDACTED***"),
            (#"(?i)(Bearer\s+)[A-Za-z0-9._~+/=-]{8,}"#, "$1***REDACTED***"),
            (#"(?i)((?:api[_-]?key|access[_-]?token|refresh[_-]?token|token|secret|password|authorization)\s*[:=]\s*\"?)[^\s&\",;}]{4,}"#, "$1***REDACTED***"),
            (#"(?i)([?&](?:api[_-]?key|token|key|secret|auth|password)=)[^&\s]+"#, "$1***REDACTED***")
        ]
        return patterns.compactMap { pattern, template in
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return nil }
            return (regex, template)
        }
    }()

    /// Masks API keys, bearer tokens, passwords, and sensitive URL query credentials before writing or exporting logs.
    nonisolated static func redactSensitiveData(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var output = text
        for (regex, template) in redactionRules {
            let range = NSRange(output.startIndex..<output.endIndex, in: output)
            output = regex.stringByReplacingMatches(in: output, options: [], range: range, withTemplate: template)
        }
        return output
    }

    // MARK: - Nonisolated Public Logging & Measurement API

    nonisolated static func log(
        _ category: LogCategory,
        level: LogLevel = .info,
        source: String,
        _ message: String
    ) {
        let core = DiagnosticsSharedCore.shared
        if level == .debug && !core.verboseLogging {
            return
        }

        let safeMessage = redactSensitiveData(message)
        let memMB = currentMemoryFootprintMB()
        let thm = thermalLabel(ProcessInfo.processInfo.thermalState)
        let bat = core.cachedBatteryPercent
        let entry = DiagnosticLogEntry(
            level: level,
            category: category,
            source: source,
            message: safeMessage,
            memoryMB: memMB,
            thermalState: thm,
            batteryPercent: bat
        )

        let line = core.formatLine(entry, alreadyRedacted: true)
        core.appendLineToDisk(line)

        switch level {
        case .debug:
            core.osLogger.debug("\(line, privacy: .private)")
        case .info:
            core.osLogger.info("\(line, privacy: .private)")
        case .warn:
            core.osLogger.warning("\(line, privacy: .private)")
        case .error:
            core.osLogger.error("\(line, privacy: .private)")
        case .fault:
            core.osLogger.fault("\(line, privacy: .private)")
        }

        Task { @MainActor in
            DiagnosticsService.shared.appendInMemory(entry)
        }
    }

    nonisolated static func measure<T>(
        _ category: LogCategory,
        source: String,
        label: String,
        operation: () async throws -> T
    ) async rethrows -> T {
        let start = CFAbsoluteTimeGetCurrent()
        do {
            let result = try await operation()
            let elapsedMs = Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded())
            let level: LogLevel = elapsedMs > 800 ? .warn : .info
            log(category, level: level, source: source, "\(label) 耗时 \(elapsedMs)ms")
            return result
        } catch {
            let elapsedMs = Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded())
            log(.error, level: .error, source: source, "\(label) 失败 (\(elapsedMs)ms): \(error.localizedDescription)")
            throw error
        }
    }

    nonisolated static var isPowerSavingActiveSnapshot: Bool {
        DiagnosticsSharedCore.shared.isPowerSavingActive
    }

    // MARK: - Static Memory & Thermal Helpers

    nonisolated static func currentMemoryFootprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kerr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard kerr == KERN_SUCCESS else { return 0 }
        return Int(info.phys_footprint / 1_048_576)
    }

    nonisolated static func availableMemoryMB() -> Int {
        Int(os_proc_available_memory()) / 1_048_576
    }

    nonisolated static func thermalLabel(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }

    var thermalDisplayChinese: String {
        switch thermalState {
        case .nominal: return "正常冷静"
        case .fair: return "微温"
        case .serious: return "明显发热"
        case .critical: return "严重过热"
        @unknown default: return "未知"
        }
    }

    // MARK: - Crash, Signal & OOM/Watchdog Sentinel

    private func inspectPreviousSessionArtifacts() {
        let fm = FileManager.default
        let core = DiagnosticsSharedCore.shared
        var crashDetails: [String] = []

        if fm.fileExists(atPath: core.exceptionCrashURL.path),
           let content = try? String(contentsOf: core.exceptionCrashURL, encoding: .utf8),
           !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            crashDetails.append("[NSException]\n\(content.trimmingCharacters(in: .whitespacesAndNewlines))")
            archiveCrashFile(core.exceptionCrashURL, prefix: "archived_exception")
        }

        if fm.fileExists(atPath: core.signalCrashURL.path),
           let content = try? String(contentsOf: core.signalCrashURL, encoding: .utf8),
           !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
            let decodedSig = describeSignalPayload(trimmed)
            crashDetails.append("[POSIX Signal]\n\(decodedSig)")
            archiveCrashFile(core.signalCrashURL, prefix: "archived_signal")
        }

        if !crashDetails.isEmpty {
            let merged = crashDetails.joined(separator: "\n\n")
            lastCrashSummary = merged
            Self.log(.crash, level: .fault, source: "CrashSentinel", "检测到上次会话崩溃记录：\(merged.prefix(320))")
            try? fm.removeItem(at: core.sessionActiveURL)
            return
        }

        // No explicit signal/exception file, check whether previous session exited cleanly
        if fm.fileExists(atPath: core.sessionActiveURL.path),
           let data = try? Data(contentsOf: core.sessionActiveURL) {
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .iso8601
            if let snap = try? dec.decode(ActiveSessionSnapshot.self, from: data) {
                let df = DateFormatter()
                df.dateFormat = "yyyy-MM-dd HH:mm:ss"
                let summary = """
                检测到上次异常退出（疑似系统 Jetsam 内存回收/OOM 或 Watchdog 强杀）
                上次最后活跃时间：\(df.string(from: snap.updatedAt))
                停留界面：\(snap.activeContext)
                退出前内存占用：\(snap.memoryFootprintMB) MB（剩余可用 \(snap.availableMemoryMB) MB）
                温控状态：\(snap.thermalState) | 电量：\(snap.batteryPercent >= 0 ? "\(snap.batteryPercent)%" : "未知") | 省电降效：\(snap.isPowerSavingActive ? "开启" : "关闭")
                """
                lastCrashSummary = summary
                Self.log(.crash, level: .fault, source: "OOMSentinel", "检测到上次异常退出（疑似系统 Jetsam 内存回收/OOM 或 Watchdog 强杀）| 界面:\(snap.activeContext) | MEM:\(snap.memoryFootprintMB)MB (余\(snap.availableMemoryMB)MB) | THM:\(snap.thermalState)")
            } else {
                let summary = "检测到上次异常退出（疑似系统 Jetsam 内存回收/OOM 或 Watchdog 强杀）"
                lastCrashSummary = summary
                Self.log(.crash, level: .fault, source: "OOMSentinel", summary)
            }
            try? fm.removeItem(at: core.sessionActiveURL)
        }
    }

    private func describeSignalPayload(_ raw: String) -> String {
        guard let eqIdx = raw.firstIndex(of: "="),
              let sigNum = Int32(raw[raw.index(after: eqIdx)...].trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return raw
        }
        let name: String
        switch sigNum {
        case SIGABRT: name = "SIGABRT (Abort / 断言或未捕获异常)"
        case SIGSEGV: name = "SIGSEGV (非法内存访问 / 空指针)"
        case SIGBUS: name = "SIGBUS (总线错误 / 内存对齐异常)"
        case SIGILL: name = "SIGILL (非法 CPU 指令)"
        case SIGFPE: name = "SIGFPE (算术异常)"
        case SIGTRAP: name = "SIGTRAP (Swift 运行时 Trap / 越界或强制解包失败)"
        default: name = "Signal(\(sigNum))"
        }
        return "\(raw) — \(name)"
    }

    private func archiveCrashFile(_ url: URL, prefix: String) {
        let fm = FileManager.default
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd_HHmmss"
        let dest = DiagnosticsSharedCore.shared.logsDir.appendingPathComponent("\(prefix)_\(df.string(from: Date())).log")
        try? fm.moveItem(at: url, to: dest)
        try? fm.removeItem(at: url)
    }

    private func installCrashHandlers() {
        let core = DiagnosticsSharedCore.shared
        if gCrashSignalPath == nil {
            gCrashSignalPath = Darwin.strdup(core.signalCrashURL.path)
        }
        if gCrashSignalPrefix == nil {
            let prefix = "FATAL_SIGNAL="
            gCrashSignalPrefix = Darwin.strdup(prefix)
            gCrashSignalPrefixLen = prefix.utf8.count
        }
        if gCrashExceptionPath == nil {
            gCrashExceptionPath = Darwin.strdup(core.exceptionCrashURL.path)
        }

        gPreviousExceptionHandler = NSGetUncaughtExceptionHandler()
        NSSetUncaughtExceptionHandler(inkNoteUncaughtExceptionHandler)

        #if DEBUG
        let signalsToCatch: [Int32] = [SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGFPE]
        #else
        let signalsToCatch: [Int32] = [SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGTRAP]
        #endif
        for sig in signalsToCatch {
            var action = sigaction()
            action.__sigaction_u.__sa_handler = inkNoteSignalHandler
            sigemptyset(&action.sa_mask)
            action.sa_flags = SA_ONSTACK | SA_RESETHAND
            _ = sigaction(sig, &action, nil)
        }
    }

    private func writeActiveSessionSnapshot() {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "4.6.0"
        let snap = ActiveSessionSnapshot(
            sessionId: sessionId,
            startedAt: sessionStartDate,
            updatedAt: Date(),
            appVersion: version,
            activeContext: activeContext,
            memoryFootprintMB: memoryFootprintMB,
            availableMemoryMB: availableMemoryMB,
            thermalState: Self.thermalLabel(thermalState),
            batteryPercent: batteryPercent,
            isPowerSavingActive: isPowerSavingActive
        )
        let url = DiagnosticsSharedCore.shared.sessionActiveURL
        DiagnosticsSharedCore.shared.ioQueue.async {
            let enc = JSONEncoder()
            enc.dateEncodingStrategy = .iso8601
            if let data = try? enc.encode(snap) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private func clearActiveSessionSnapshot() {
        let url = DiagnosticsSharedCore.shared.sessionActiveURL
        DiagnosticsSharedCore.shared.ioQueue.async {
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: - Main-Thread Hitch / Jank Monitor

    private func updateHitchMonitorState() {
        let shouldRun = isForegroundActive && hitchMonitorEnabled && (!isPowerSavingActive || dashboardVisibleCount > 0)
        if shouldRun {
            startHitchMonitor()
        } else {
            stopHitchMonitor()
        }
    }

    private func startHitchMonitor() {
        guard displayLink == nil else { return }
        lastFrameTimestamp = 0
        fpsWindowStart = 0
        worstDeltaInWindow = 0
        let proxy = DisplayLinkProxy(owner: self)
        let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.handleTick(_:)))
        // 20Hz low-overhead cadence avoids forcing 120Hz ProMotion awake while still catching every >=180ms main-thread hitch
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 20, preferred: 20)
        link.add(to: .main, forMode: .common)
        self.displayLinkProxy = proxy
        self.displayLink = link
    }

    private func stopHitchMonitor() {
        displayLink?.invalidate()
        displayLink = nil
        displayLinkProxy = nil
        lastFrameTimestamp = 0
        fpsWindowStart = 0
        worstDeltaInWindow = 0
    }

    fileprivate func processDisplayLinkTick(_ link: CADisplayLink) {
        let now = link.timestamp
        if lastFrameTimestamp == 0 {
            lastFrameTimestamp = now
            fpsWindowStart = now
            worstDeltaInWindow = 0
            return
        }

        let delta = now - lastFrameTimestamp
        lastFrameTimestamp = now
        if delta > worstDeltaInWindow {
            worstDeltaInWindow = delta
        }

        // Update estimatedFPS ONLY while diagnostics dashboard is open so idle views never wake SwiftUI every 2s
        let windowElapsed = now - fpsWindowStart
        if windowElapsed >= 2.0 {
            if dashboardVisibleCount > 0 {
                let nominalTick: CFTimeInterval = 0.085
                let effectiveFPS: Int
                if worstDeltaInWindow <= nominalTick {
                    effectiveFPS = hardware.maxFPS
                } else {
                    effectiveFPS = max(1, min(hardware.maxFPS, Int((1.0 / worstDeltaInWindow).rounded())))
                }
                if abs(effectiveFPS - estimatedFPS) >= 2 {
                    estimatedFPS = effectiveFPS
                }
            }
            fpsWindowStart = now
            worstDeltaInWindow = 0
        }

        guard delta >= 0.18 else { return }

        let hitchMs = Int((delta * 1000.0).rounded())
        hitchCount += 1
        lastHitchMs = hitchMs
        let isSevere = delta >= 0.50
        if isSevere {
            severeHitchCount += 1
        }

        // Rate-limit hitch log emission to >= 2.5s between logs
        let uptime = ProcessInfo.processInfo.systemUptime
        if uptime - lastHitchLogUptime >= 2.5 {
            lastHitchLogUptime = uptime
            let mem = Self.currentMemoryFootprintMB()
            let thm = Self.thermalLabel(ProcessInfo.processInfo.thermalState)
            Self.log(
                .hitch,
                level: isSevere ? .error : .warn,
                source: "MainThread",
                "主线程掉帧卡顿 \(hitchMs)ms | 场景: \(activeContext) | 内存: \(mem)MB | 温控: \(thm)"
            )
        }
    }

    // MARK: - System Observers & Periodic Telemetry Timer

    private func installSystemObservers() {
        let nc = NotificationCenter.default

        let t1 = nc.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let old = self.thermalState
                self.thermalState = ProcessInfo.processInfo.thermalState
                if old != self.thermalState {
                    Self.log(.power, level: (self.thermalState == .serious || self.thermalState == .critical) ? .warn : .info, source: "Thermal", "设备温控状态变化: \(Self.thermalLabel(old)) → \(Self.thermalLabel(self.thermalState))")
                }
                self.recomputePowerSavingState(logTransition: true)
            }
        }

        let t2 = nc.addObserver(forName: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
                Self.log(.power, level: .info, source: "PowerState", "系统低电量模式: \(self.isLowPowerMode ? "已开启" : "已关闭")")
                self.recomputePowerSavingState(logTransition: true)
            }
        }

        let t3 = nc.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.refreshLiveTelemetry(writeSessionSnapshot: true)
                Self.log(.perf, level: .warn, source: "MemoryWarning", "收到系统内存警告 | 当前占用 \(self.memoryFootprintMB)MB | 剩余可用 \(self.availableMemoryMB)MB | 场景: \(self.activeContext)")
            }
        }

        let t4 = nc.addObserver(forName: UIDevice.batteryLevelDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.refreshBatterySnapshot(captureBaselineIfNeeded: true)
                self.recomputePowerSavingState(logTransition: true)
            }
        }

        let t5 = nc.addObserver(forName: UIDevice.batteryStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.refreshBatterySnapshot(captureBaselineIfNeeded: false)
            }
        }

        observerTokens = [t1, t2, t3, t4, t5]
    }

    private func startTelemetryTimer() {
        guard telemetryTimer == nil else { return }
        let timer = Timer(timeInterval: 15.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.onTelemetryTimerTick()
            }
        }
        timer.tolerance = 3.0
        RunLoop.main.add(timer, forMode: .common)
        telemetryTimer = timer
    }

    private func stopTelemetryTimer() {
        telemetryTimer?.invalidate()
        telemetryTimer = nil
    }

    private func onTelemetryTimerTick() {
        guard isForegroundActive else { return }
        refreshLiveTelemetry(writeSessionSnapshot: true)

        // Emit a lightweight heartbeat every 5 minutes
        if Date().timeIntervalSince(lastHeartbeatDate) >= 300 {
            lastHeartbeatDate = Date()
            let drainText = estimatedDrainPerHour.map { String(format: "%.1f%%/h", $0) } ?? "--"
            Self.log(
                .power,
                level: .info,
                source: "Heartbeat",
                "5分钟遥测 | 内存 \(memoryFootprintMB)MB (余 \(availableMemoryMB)MB) | 温控 \(Self.thermalLabel(thermalState)) | 电量 \(batteryPercent >= 0 ? "\(batteryPercent)%" : "--") (本轮-\(sessionBatteryDropPercent)%, 估算 \(drainText)) | 卡顿 \(hitchCount)次 | 场景 \(activeContext)"
            )
        }
    }

    func refreshLiveTelemetry(writeSessionSnapshot: Bool = false) {
        let newMem = Self.currentMemoryFootprintMB()
        let newAvail = Self.availableMemoryMB()
        let newThermal = ProcessInfo.processInfo.thermalState
        let newLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        if memoryFootprintMB != newMem { memoryFootprintMB = newMem }
        if availableMemoryMB != newAvail { availableMemoryMB = newAvail }
        if thermalState != newThermal { thermalState = newThermal }
        if isLowPowerMode != newLowPower { isLowPowerMode = newLowPower }
        refreshBatterySnapshot(captureBaselineIfNeeded: true)
        recomputePowerSavingState(logTransition: hasStarted)
        if writeSessionSnapshot && isForegroundActive {
            let nowRef = Date.timeIntervalSinceReferenceDate
            let criticalSig = "\(activeContext)|\(newThermal.rawValue)|\(isPowerSavingActive)"
            let fullSig = "\(criticalSig)|\(newMem / 16)|\(batteryPercent)"
            let criticalChanged = !lastSnapshotSignature.hasPrefix(criticalSig)
            if criticalChanged || (fullSig != lastSnapshotSignature && (nowRef - lastSessionSnapshotWriteTime) >= 60.0) {
                lastSnapshotSignature = fullSig
                lastSessionSnapshotWriteTime = nowRef
                writeActiveSessionSnapshot()
            }
        }
    }

    private func refreshBatterySnapshot(captureBaselineIfNeeded: Bool) {
        let device = UIDevice.current
        let rawLevel = device.batteryLevel
        let pct = rawLevel >= 0 ? Int((rawLevel * 100.0).rounded()) : -1
        if batteryPercent != pct { batteryPercent = pct }
        DiagnosticsSharedCore.shared.cachedBatteryPercent = pct

        let newState = device.batteryState
        let nextLabel: String
        switch newState {
        case .unplugged: nextLabel = "使用电池"
        case .charging: nextLabel = "充电中"
        case .full: nextLabel = "已充满"
        case .unknown: nextLabel = "未知"
        @unknown default: nextLabel = "未知"
        }
        if batteryStateLabel != nextLabel { batteryStateLabel = nextLabel }

        // Reset drain baseline cleanly when transitioning from plugged-in to battery discharge
        if (lastObservedBatteryState == .charging || lastObservedBatteryState == .full),
           newState == .unplugged, pct >= 0 {
            sessionStartBatteryPercent = pct
            activeAccumulatedSeconds = 0
            activeResumedAt = isForegroundActive ? Date() : nil
            if sessionBatteryDropPercent != 0 { sessionBatteryDropPercent = 0 }
            if estimatedDrainPerHour != nil { estimatedDrainPerHour = nil }
        }
        lastObservedBatteryState = newState

        if captureBaselineIfNeeded, sessionStartBatteryPercent == nil, pct >= 0 {
            sessionStartBatteryPercent = pct
        }

        if let startPct = sessionStartBatteryPercent, pct >= 0 {
            let drop = max(0, startPct - pct)
            if sessionBatteryDropPercent != drop { sessionBatteryDropPercent = drop }

            var totalActive = activeAccumulatedSeconds
            if let resumed = activeResumedAt {
                totalActive += max(0, Date().timeIntervalSince(resumed))
            }
            // iPadOS quantizes UIDevice.batteryLevel in coarse steps; require >= 15 min active foreground usage AND >= 2% drop while discharging
            let nextDrain: Double? = (newState == .unplugged && totalActive >= 900 && drop >= 2)
                ? (Double(drop) / (totalActive / 3600.0))
                : nil
            if estimatedDrainPerHour != nextDrain { estimatedDrainPerHour = nextDrain }
        }
    }

    private func recomputePowerSavingState(logTransition: Bool) {
        let shouldSave: Bool
        if performanceProfile == .eco {
            shouldSave = true
        } else if autoThermalThrottle {
            let thermalHot = (thermalState == .serious || thermalState == .critical)
            let lowBat = (batteryPercent >= 0 && batteryPercent <= 15)
            shouldSave = thermalHot || isLowPowerMode || lowBat
        } else {
            shouldSave = false
        }

        DiagnosticsSharedCore.shared.isPowerSavingActive = shouldSave
        PowerSavingState.shared.update(shouldSave)
        if isPowerSavingActive != shouldSave {
            isPowerSavingActive = shouldSave
            updateHitchMonitorState()
            if logTransition {
                Self.log(
                    .power,
                    level: shouldSave ? .warn : .info,
                    source: "PowerGovernor",
                    shouldSave
                        ? "自适应省电降效已激活（档位:\(performanceProfile.rawValue), 温控:\(Self.thermalLabel(thermalState)), 低电量模式:\(isLowPowerMode), 电量:\(batteryPercent)%）"
                        : "自适应省电降效已解除，恢复标准画质与光学特效"
                )
            }
        }
    }

    private func appendInMemory(_ entry: DiagnosticLogEntry) {
        pendingInMemoryEntries.append(entry)
        guard !inMemoryFlushScheduled else { return }
        inMemoryFlushScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self else { return }
            self.inMemoryFlushScheduled = false
            guard !self.pendingInMemoryEntries.isEmpty else { return }
            self.entries.append(contentsOf: self.pendingInMemoryEntries)
            self.pendingInMemoryEntries.removeAll(keepingCapacity: true)
            if self.entries.count > self.maxInMemoryEntries {
                self.entries.removeFirst(self.entries.count - self.maxInMemoryEntries)
            }
        }
    }

    // MARK: - Export & Log Management

    func copyRecentSummary(limit: Int = 80) -> String {
        let slice = entries.suffix(limit)
        let lines = slice.map { DiagnosticsSharedCore.shared.formatLine($0) }
        var header = "=== InkNote Diagnostics Summary (\(hardware.displayName)) ===\n"
        header += "MEM: \(memoryFootprintMB)MB (avail \(availableMemoryMB)MB) | THM: \(Self.thermalLabel(thermalState)) | BAT: \(batteryPercent >= 0 ? "\(batteryPercent)%" : "--") | Hitches: \(hitchCount) (severe: \(severeHitchCount)) | PowerSaving: \(isPowerSavingActive)\n"
        if let crash = lastCrashSummary {
            header += "\n[Last Crash / Abnormal Exit]\n\(Self.redactSensitiveData(crash))\n"
        }
        header += "\n[Recent \(lines.count) Logs]\n"
        return Self.redactSensitiveData(header + lines.joined(separator: "\n"))
    }

    private struct ReportExportSnapshot: Sendable {
        let version: String
        let build: String
        let draftCount: Int
        let activeContext: String
        let hardware: DeviceHardwareProfile
        let performanceProfileRaw: String
        let autoThermalThrottle: Bool
        let hitchMonitorEnabled: Bool
        let verboseLogging: Bool
        let liquidGlassStyleRaw: String
        let glassChromaticRim: Bool
        let glassInteractivePhysics: Bool
        let isPowerSavingActive: Bool
        let memoryFootprintMB: Int
        let availableMemoryMB: Int
        let thermalStateLabel: String
        let thermalDisplayChinese: String
        let isLowPowerMode: Bool
        let batteryPercent: Int
        let batteryStateLabel: String
        let sessionBatteryDropPercent: Int
        let estimatedDrainPerHour: Double?
        let estimatedFPS: Int
        let hitchCount: Int
        let severeHitchCount: Int
        let lastHitchMs: Int
        let lastCrashSummary: String?
        let entries: [DiagnosticLogEntry]
    }

    private func makeReportSnapshot(settings: AppSettings, draftCount: Int) -> ReportExportSnapshot {
        refreshLiveTelemetry(writeSessionSnapshot: false)
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "5.3.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "43"
        return ReportExportSnapshot(
            version: version,
            build: build,
            draftCount: draftCount,
            activeContext: activeContext,
            hardware: hardware,
            performanceProfileRaw: settings.performanceProfile.rawValue,
            autoThermalThrottle: settings.autoThermalThrottle,
            hitchMonitorEnabled: settings.diagnosticsHitchMonitor,
            verboseLogging: settings.diagnosticsVerboseLogging,
            liquidGlassStyleRaw: settings.liquidGlassStyle.rawValue,
            glassChromaticRim: settings.glassChromaticRim,
            glassInteractivePhysics: settings.glassInteractivePhysics,
            isPowerSavingActive: isPowerSavingActive,
            memoryFootprintMB: memoryFootprintMB,
            availableMemoryMB: availableMemoryMB,
            thermalStateLabel: Self.thermalLabel(thermalState),
            thermalDisplayChinese: thermalDisplayChinese,
            isLowPowerMode: isLowPowerMode,
            batteryPercent: batteryPercent,
            batteryStateLabel: batteryStateLabel,
            sessionBatteryDropPercent: sessionBatteryDropPercent,
            estimatedDrainPerHour: estimatedDrainPerHour,
            estimatedFPS: estimatedFPS,
            hitchCount: hitchCount,
            severeHitchCount: severeHitchCount,
            lastHitchMs: lastHitchMs,
            lastCrashSummary: lastCrashSummary,
            entries: entries
        )
    }

    nonisolated private static func assembleAndWriteReport(_ snap: ReportExportSnapshot) -> URL? {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyyMMdd-HHmmss"
        let now = Date()
        let nowStr = df.string(from: now)
        let drainDesc = snap.estimatedDrainPerHour.map { String(format: "%.2f%%/h", $0) } ?? "N/A"

        var report = """
        ============================================================
        InkNote 诊断日志报告 (Diagnostics & Telemetry Report)
        ============================================================
        Generated At: \(ISO8601DateFormatter().string(from: now))
        App Version: \(snap.version) (Build \(snap.build))
        Draft Count: \(snap.draftCount)
        Active Context: \(snap.activeContext)

        --- Hardware Profile ---
        Model: \(snap.hardware.displayName)
        Machine ID: \(snap.hardware.machineIdentifier)
        Physical RAM: \(String(format: "%.2f", snap.hardware.ramGB)) GB
        Display: \(snap.hardware.maxFPS)Hz @\(Int(snap.hardware.screenScale))x
        Is iPad Air M3: \(snap.hardware.isAirM3)
        Cache Targets: Media \(snap.hardware.recommendedMediaCacheMB)MB / Thumb \(snap.hardware.recommendedThumbCacheMB)MB

        --- Performance & Power Settings ---
        Performance Profile: \(snap.performanceProfileRaw)
        Auto Thermal Throttle: \(snap.autoThermalThrottle)
        Hitch Monitor Enabled: \(snap.hitchMonitorEnabled)
        Verbose Logging: \(snap.verboseLogging)
        Liquid Glass Style: \(snap.liquidGlassStyleRaw) (ChromaticRim: \(snap.glassChromaticRim), InteractivePhysics: \(snap.glassInteractivePhysics))
        Power Saving Active Now: \(snap.isPowerSavingActive)

        --- Live Telemetry ---
        Memory Footprint (phys_footprint): \(snap.memoryFootprintMB) MB
        Available Memory: \(snap.availableMemoryMB) MB
        Thermal State: \(snap.thermalStateLabel) (\(snap.thermalDisplayChinese))
        Low Power Mode: \(snap.isLowPowerMode)
        Battery: \(snap.batteryPercent >= 0 ? "\(snap.batteryPercent)%" : "Unknown") (\(snap.batteryStateLabel))
        Session Battery Drop: \(snap.sessionBatteryDropPercent)% (Estimated Drain: \(drainDesc))
        Estimated FPS: \(snap.estimatedFPS)
        Main-Thread Hitches: \(snap.hitchCount) (Severe >=500ms: \(snap.severeHitchCount), Last: \(snap.lastHitchMs)ms)

        """

        if let crash = snap.lastCrashSummary {
            report += """
            --- Last Crash / Abnormal Exit Sentinel ---
            \(crash)

            """
        } else {
            report += "--- Last Crash / Abnormal Exit Sentinel ---\nNone recorded.\n\n"
        }

        let core = DiagnosticsSharedCore.shared
        let inMemLines = snap.entries.map { core.formatLine($0) }.joined(separator: "\n")
        report += """
        --- In-Memory Log Buffer (\(snap.entries.count) entries) ---
        \(inMemLines)

        --- Persistent Current Log Tail (inknote_current.log) ---
        \(Self.redactSensitiveData(core.readCurrentLogTail()))
        """
        let sanitizedReport = Self.redactSensitiveData(report)

        let exportDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("InkNoteExports", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)
        let fileURL = exportDir.appendingPathComponent("InkNote-Diagnostics-\(nowStr).txt")
        do {
            try sanitizedReport.write(to: fileURL, atomically: true, encoding: .utf8)
            Self.log(.feature, level: .info, source: "Diagnostics", "已导出完整诊断报告: \(fileURL.lastPathComponent)")
            return fileURL
        } catch {
            Self.log(.error, level: .error, source: "Diagnostics", "导出诊断报告失败: \(error.localizedDescription)")
            return nil
        }
    }

    func exportDiagnosticReportAsync(settings: AppSettings, draftCount: Int) async -> URL? {
        let snapshot = makeReportSnapshot(settings: settings, draftCount: draftCount)
        return await Task.detached(priority: .userInitiated) {
            DiagnosticsService.assembleAndWriteReport(snapshot)
        }.value
    }

    func exportDiagnosticReportURL(settings: AppSettings, draftCount: Int) -> URL? {
        let snapshot = makeReportSnapshot(settings: settings, draftCount: draftCount)
        return Self.assembleAndWriteReport(snapshot)
    }

    func clearLogs() {
        entries.removeAll()
        hitchCount = 0
        severeHitchCount = 0
        lastHitchMs = 0
        DiagnosticsSharedCore.shared.clearAllLogFiles()
        Self.log(.feature, level: .info, source: "Diagnostics", "已清空历史诊断日志")
    }
}
