import SwiftUI

struct AudioRecorderPopoverView: View {
    @ObservedObject var audioService: AudioRecorderService
    let recordings: [AudioRecordingItem]
    let onStartRecording: () -> Void
    let onStopRecording: () -> Void
    let onTogglePlay: (AudioRecordingItem) -> Void
    let onDelete: (AudioRecordingItem) -> Void
    let onClose: () -> Void

    private let rates: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("课堂录音与回放", systemImage: "waveform")
                    .font(.headline)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.caption.bold())
                        .foregroundStyle(.primary)
                        .frame(width: 30, height: 30)
                        .background(Color.primary.opacity(0.08), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.liquidGlassPress)
            }

            if let err = audioService.lastError {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            // Record button bar
            HStack(spacing: 12) {
                Button {
                    if audioService.isRecording {
                        onStopRecording()
                    } else {
                        onStartRecording()
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: audioService.isRecording ? "stop.circle.fill" : "record.circle")
                            .font(.title3)
                        Text(audioService.isRecording ? "停止录音" : "开始录音")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(audioService.isRecording ? Color.red : Color.accentColor, in: Capsule())
                }
                .buttonStyle(.liquidGlassPress(material: .tinted))

                if audioService.isRecording {
                    Text(AudioRecorderService.formatDuration(audioService.recordingElapsed))
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(.red)
                }

                Spacer()
            }

            // Playback rate selector
            HStack(spacing: 6) {
                Text("倍速:")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(rates, id: \.self) { r in
                    Button {
                        audioService.setRate(r)
                    } label: {
                        Text("\(String(format: "%g", r))x")
                            .font(.caption2.bold())
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(
                                Capsule().fill(audioService.playbackRate == r ? Color.accentColor : Color(uiColor: .secondarySystemBackground))
                            )
                            .foregroundStyle(audioService.playbackRate == r ? .white : .primary)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.liquidGlassPress)
                }
            }

            Divider()

            if recordings.isEmpty {
                Text("暂无录音。可以一边在画布上记笔记，一边录制课堂讲解。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(recordings) { item in
                            let isCurrentTrack = (audioService.playingRecordingId == item.id)
                            let isActivelyPlaying = isCurrentTrack && !audioService.isPlaybackPaused
                            HStack(spacing: 10) {
                                Button {
                                    onTogglePlay(item)
                                } label: {
                                    Image(systemName: isActivelyPlaying ? "pause.circle.fill" : "play.circle.fill")
                                        .font(.title2)
                                        .foregroundStyle(Color.accentColor)
                                }
                                .buttonStyle(.plain)
                                .disabled(audioService.isRecording)
                                .opacity(audioService.isRecording ? 0.35 : 1.0)
                                .help(audioService.isRecording ? "请先停止当前录音后再回放" : (isActivelyPlaying ? "暂停播放" : (isCurrentTrack ? "继续播放" : "播放录音")))

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.subheadline.weight(.medium))
                                        .lineLimit(1)
                                    Text(
                                        isCurrentTrack
                                        ? "\(AudioRecorderService.formatDuration(audioService.playbackProgress)) / \(AudioRecorderService.formatDuration(item.duration))\(audioService.isPlaybackPaused ? " · 已暂停" : "")"
                                        : AudioRecorderService.formatDuration(item.duration)
                                    )
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                }

                                Spacer()

                                if isCurrentTrack {
                                    Button {
                                        audioService.stopPlayback()
                                    } label: {
                                        Image(systemName: "stop.circle")
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                            .frame(width: 28, height: 28)
                                            .contentShape(Circle())
                                    }
                                    .buttonStyle(.plain)
                                    .help("停止并回到开头")
                                }

                                Button(role: .destructive) {
                                    onDelete(item)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .frame(width: 28, height: 28)
                                        .contentShape(Circle())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(10)
                            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }
                .frame(maxHeight: 200)
            }
        }
        .padding(18)
        .frame(width: 344)
        .liquidGlassCard(cornerRadius: 26)
    }
}
