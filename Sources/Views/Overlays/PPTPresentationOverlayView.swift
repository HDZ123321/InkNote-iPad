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
        let safeIndex = max(0, min(currentSlideIndex, max(0, slides.count - 1)))

        HStack(spacing: 10) {
            Label("PPT 演示", systemImage: "play.rectangle.fill")
                .font(.caption.bold())
                .foregroundStyle(Color.accentColor)
                .lineLimit(1)

            Divider().frame(height: 18)

            if slides.isEmpty {
                Text("暂无视图")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Button("+ 存为第 1 页") {
                    onCaptureSlide()
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
            } else {
                Button {
                    let prev = max(0, safeIndex - 1)
                    currentSlideIndex = prev
                    onGoToSlide(prev)
                } label: {
                    Image(systemName: "chevron.left.circle.fill")
                        .font(.title3)
                        .frame(width: 30, height: 30)
                        .contentShape(Circle())
                }
                .buttonStyle(.liquidGlassPress)
                .keyboardShortcut(.leftArrow, modifiers: [])
                .disabled(safeIndex <= 0)
                .opacity(safeIndex <= 0 ? 0.35 : 1.0)

                VStack(spacing: 1) {
                    Text(slides[safeIndex].name)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Text("第 \(safeIndex + 1) / \(slides.count) 帧")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .frame(minWidth: 72, maxWidth: 160)

                Button {
                    let next = min(slides.count - 1, safeIndex + 1)
                    currentSlideIndex = next
                    onGoToSlide(next)
                } label: {
                    Image(systemName: "chevron.right.circle.fill")
                        .font(.title3)
                        .frame(width: 30, height: 30)
                        .contentShape(Circle())
                }
                .buttonStyle(.liquidGlassPress)
                .keyboardShortcut(.rightArrow, modifiers: [])
                .disabled(safeIndex >= slides.count - 1)
                .opacity(safeIndex >= slides.count - 1 ? 0.35 : 1.0)

                Button(action: onCaptureSlide) {
                    Image(systemName: "plus.rectangle.on.rectangle")
                        .font(.subheadline)
                        .frame(width: 30, height: 30)
                        .contentShape(Circle())
                }
                .buttonStyle(.liquidGlassPress)
                .help("将当前视口追加为新幻灯片帧")
            }

            Divider().frame(height: 18)

            Button(action: onToggleLaser) {
                Image(systemName: "wand.and.rays")
                    .font(.subheadline)
                    .foregroundStyle(isLaserActive ? .red : .primary)
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
            }
            .buttonStyle(.liquidGlassPress)
            .help("激光笔开关")

            Button(action: onExit) {
                Image(systemName: "xmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
            }
            .buttonStyle(.liquidGlassPress)
            .keyboardShortcut(.escape, modifiers: [])
            .help("退出 PPT 演示模式")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .liquidGlassPill(interactive: false)
    }
}
