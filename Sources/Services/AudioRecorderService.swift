import Foundation
import AVFoundation

@MainActor
final class AudioRecorderService: NSObject, ObservableObject {
    @Published var isRecording = false
    @Published var recordingElapsed: TimeInterval = 0
    @Published var playingRecordingId: UUID? = nil
    @Published var playbackProgress: TimeInterval = 0
    @Published var playbackDuration: TimeInterval = 0
    @Published var playbackRate: Float = 1.0
    @Published var lastError: String? = nil

    private var recorder: AVAudioRecorder?
    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var activeFileName: String?
    private var pendingRecordRequestId: UUID?
    private var observerTokens: [NSObjectProtocol] = []

    override init() {
        super.init()
        installSessionObservers()
    }

    deinit {
        timer?.invalidate()
        timer = nil
        recorder?.stop()
        player?.stop()
        for token in observerTokens {
            NotificationCenter.default.removeObserver(token)
        }
    }

    private func installSessionObservers() {
        let nc = NotificationCenter.default
        let t1 = nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let typeRaw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            Task { @MainActor in
                guard let self, let typeRaw, let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
                if type == .began {
                    if self.isRecording {
                        self.lastError = "系统音频中断，已自动暂停录音"
                        _ = self.stopRecording()
                    } else if self.playingRecordingId != nil {
                        self.stopPlayback()
                    }
                }
            }
        }
        let t2 = nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reasonRaw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            Task { @MainActor in
                guard let self, let reasonRaw,
                      let reason = AVAudioSession.RouteChangeReason(rawValue: reasonRaw),
                      reason == .oldDeviceUnavailable,
                      self.playingRecordingId != nil else { return }
                self.stopPlayback()
            }
        }
        observerTokens = [t1, t2]
    }

    func startRecording(targetURL: URL, fileName: String) {
        guard !isRecording else { return }
        stopPlayback(deactivateSession: false)
        lastError = nil
        let requestId = UUID()
        pendingRecordRequestId = requestId

        let onPermissionResult: @Sendable (Bool) -> Void = { [weak self] granted in
            Task { @MainActor in
                guard let self, self.pendingRecordRequestId == requestId else { return }
                self.pendingRecordRequestId = nil
                self.beginRecordingAfterPermission(
                    granted: granted,
                    targetURL: targetURL,
                    fileName: fileName
                )
            }
        }

        if #available(iOS 17.0, *) {
            AVAudioApplication.requestRecordPermission(completionHandler: onPermissionResult)
        } else {
            AVAudioSession.sharedInstance().requestRecordPermission(onPermissionResult)
        }
    }

    private func beginRecordingAfterPermission(granted: Bool, targetURL: URL, fileName: String) {
        guard granted else {
            self.lastError = "未获得麦克风权限，请在 iPad「设置 → 隐私与安全性 → 麦克风」中允许 InkNote 访问。"
            DiagnosticsService.log(.feature, level: .warn, source: "AudioRecorder", "开始录音失败：未获得麦克风权限")
            self.deactivateAudioSessionIfIdle()
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            #if compiler(>=6.2)
            let categoryOptions: AVAudioSession.CategoryOptions = [.defaultToSpeaker, .allowBluetoothHFP]
            #else
            let categoryOptions: AVAudioSession.CategoryOptions = [.defaultToSpeaker, .allowBluetooth]
            #endif
            try session.setCategory(.playAndRecord, mode: .default, options: categoryOptions)
            try session.setActive(true)

            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 44100,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ]

            let rec = try AVAudioRecorder(url: targetURL, settings: settings)
            guard rec.prepareToRecord(), rec.record() else {
                self.lastError = "音频引擎未能启动录音，请稍后重试。"
                DiagnosticsService.log(.error, level: .error, source: "AudioRecorder", "AVAudioRecorder.record() 返回 false")
                self.deactivateAudioSessionIfIdle()
                return
            }

            self.recorder = rec
            self.activeFileName = fileName
            self.recordingElapsed = 0
            self.isRecording = true
            self.startTickTimer()
            DiagnosticsService.log(.feature, level: .info, source: "AudioRecorder", "开始录音: \(fileName)")
        } catch {
            self.lastError = "无法开始录音：\(error.localizedDescription)"
            DiagnosticsService.log(.error, level: .error, source: "AudioRecorder", "无法开始录音: \(error.localizedDescription)")
            self.deactivateAudioSessionIfIdle()
        }
    }

    func stopRecording() -> AudioRecordingItem? {
        pendingRecordRequestId = nil
        guard isRecording, let rec = recorder, let fileName = activeFileName else { return nil }
        let duration = max(rec.currentTime, recordingElapsed)
        rec.stop()
        recorder = nil
        activeFileName = nil
        isRecording = false
        stopTickTimer()
        deactivateAudioSessionIfIdle()

        DiagnosticsService.log(.feature, level: .info, source: "AudioRecorder", "停止录音: \(fileName) | 时长 \(Self.formatDuration(duration))")

        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return AudioRecordingItem(
            title: "课堂录音 \(df.string(from: Date()))",
            fileName: fileName,
            duration: duration
        )
    }

    func togglePlayback(recording: AudioRecordingItem, fileURL: URL) {
        if isRecording {
            lastError = "正在录音中，请先停止录音后再播放回放。"
            return
        }
        if playingRecordingId == recording.id {
            stopPlayback()
            return
        }

        stopPlayback(deactivateSession: false)
        lastError = nil

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)

            let p = try AVAudioPlayer(contentsOf: fileURL)
            p.enableRate = true
            p.rate = playbackRate
            guard p.prepareToPlay(), p.play() else {
                self.lastError = "音频文件无法播放或已损坏。"
                DiagnosticsService.log(.error, level: .error, source: "AudioRecorder", "AVAudioPlayer.play() 返回 false")
                deactivateAudioSessionIfIdle()
                return
            }

            self.player = p
            self.playingRecordingId = recording.id
            self.playbackDuration = p.duration
            self.playbackProgress = 0
            self.startTickTimer()
            DiagnosticsService.log(.feature, level: .info, source: "AudioRecorder", "开始回放录音: \(recording.fileName) (\(String(format: "%g", playbackRate))x)")
        } catch {
            self.lastError = "无法播放录音：\(error.localizedDescription)"
            DiagnosticsService.log(.error, level: .error, source: "AudioRecorder", "无法播放录音: \(error.localizedDescription)")
            deactivateAudioSessionIfIdle()
        }
    }

    func setRate(_ rate: Float) {
        playbackRate = rate
        if let p = player {
            p.enableRate = true
            p.rate = rate
        }
    }

    func stopPlayback(deactivateSession: Bool = true) {
        player?.stop()
        player = nil
        playingRecordingId = nil
        playbackProgress = 0
        playbackDuration = 0
        if !isRecording {
            stopTickTimer()
            if deactivateSession {
                deactivateAudioSessionIfIdle()
            }
        }
    }

    private func deactivateAudioSessionIfIdle() {
        guard !isRecording && playingRecordingId == nil else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func startTickTimer() {
        stopTickTimer()
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] activeTimer in
            guard let self else {
                activeTimer.invalidate()
                return
            }
            Task { @MainActor in
                if self.isRecording, let rec = self.recorder {
                    self.recordingElapsed = rec.currentTime
                } else if let p = self.player {
                    if p.isPlaying {
                        self.playbackProgress = p.currentTime
                    } else {
                        self.stopPlayback()
                    }
                }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTickTimer() {
        timer?.invalidate()
        timer = nil
    }

    static func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hours = total / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, mins, secs)
        }
        return String(format: "%02d:%02d", mins, secs)
    }
}
