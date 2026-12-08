import SwiftUI

/// PPT Presentation View Controller (PPT 视图) stepping smoothly across saved Canvas Pins/Bookmarks.
struct PPTPresentationOverlayView: View {
    let slides: [DraftBookmark]
    @Binding var currentSlideIndex: Int
    let isLaserActive: Bool
    let onGoToSlide: (Int) -> Void
    let onCaptureSlide: () -> Void
    let onToggleLaser: () -> Void
    let onExit: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Label("PPT 演示", systemImage: "play.rectangle.fill")
                .font(.caption.bold())
                .foregroundStyle(Color.accentColor)

            Divider().frame(height: 18)

            if slides.isEmpty {
                Text("暂无视图")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("+ 将当前画面存为第 1 页") {
                    onCaptureSlide()
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
            } else {
                Button {
                    let prev = max(0, currentSlideIndex - 1)
                    currentSlideIndex = prev
                    onGoToSlide(prev)
                } label: {
                    Image(systemName: "chevron.left.circle.fill")
                        .font(.title3)
                }
                .buttonStyle(.plain)
                .disabled(currentSlideIndex <= 0)

                VStack(spacing: 1) {
                    Text(slides[min(currentSlideIndex, slides.count - 1)].name)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Text("第 \(min(currentSlideIndex + 1, slides.count)) / \(slides.count) 帧")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .frame(minWidth: 88)

                Button {
                    let next = min(slides.count - 1, currentSlideIndex + 1)
                    currentSlideIndex = next
                    onGoToSlide(next)
                } label: {
                    Image(systemName: "chevron.right.circle.fill")
                        .font(.title3)
                }
                .buttonStyle(.plain)
                .disabled(currentSlideIndex >= slides.count - 1)

                Button(action: onCaptureSlide) {
                    Image(systemName: "plus.rectangle.on.rectangle")
                        .font(.subheadline)
                }
                .buttonStyle(.plain)
                .help("将当前视口追加为新幻灯片帧")
            }

            Divider().frame(height: 18)

            Button(action: onToggleLaser) {
                Image(systemName: "wand.and.rays")
                    .font(.subheadline)
                    .foregroundStyle(isLaserActive ? .red : .primary)
            }
            .buttonStyle(.plain)
            .help("激光笔开关")

            Button(action: onExit) {
                Image(systemName: "xmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.8))
        .shadow(color: .black.opacity(0.14), radius: 14, y: 5)
    }
}
