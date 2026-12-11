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

    func startRecording(targetURL: URL, fileName: String) {
        stopPlayback(deactivateSession: false)
        lastError = nil

        #if compiler(>=5.9)
        if #available(iOS 17.0, *) {
            AVAudioApplication.requestRecordPermission { [weak self] granted in
                Task { @MainActor in
                    self?.beginRecordingAfterPermission(
                        granted: granted,
                        targetURL: targetURL,
                        fileName: fileName
                    )
                }
            }
        }
        #else
        AVAudioSession.sharedInstance().requestRecordPermission { [weak self] granted in
            Task { @MainActor in
                self?.beginRecordingAfterPermission(
                    granted: granted,
                    targetURL: targetURL,
                    fileName: fileName
                )
            }
        }
        #endif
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
            rec.prepareToRecord()
            rec.record()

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
            p.prepareToPlay()
            p.play()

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
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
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
    }

    private func stopTickTimer() {
        timer?.invalidate()
        timer = nil
    }

    static func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}
