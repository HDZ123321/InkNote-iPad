import SwiftUI

/// Liquid Glass confirmation card shown when importing multi-page documents (PDF / Word / Office)
/// so the user can choose Vertical (top-to-bottom) or Horizontal (left-to-right) canvas layout on the spot.
struct ImportLayoutPickerView: View {
    let fileName: String
    let fileExtension: String
    let initialDirection: ScanLayoutDirection
    var showPDFNotebookOption: Bool = false
    var isVerticalInfiniteCanvas: Bool = false
    let onConfirm: (_ direction: ScanLayoutDirection, _ setAsDefault: Bool, _ importPDFAsPagedNotebook: Bool) -> Void
    let onCancel: () -> Void

    @State private var selectedDirection: ScanLayoutDirection
    @State private var setAsDefault: Bool = false
    @State private var pdfAsPagedNotebook: Bool = false
    @State private var hasConfirmed: Bool = false

    init(
        fileName: String,
        fileExtension: String,
        initialDirection: ScanLayoutDirection,
        showPDFNotebookOption: Bool = false,
        isVerticalInfiniteCanvas: Bool = false,
        onConfirm: @escaping (_ direction: ScanLayoutDirection, _ setAsDefault: Bool, _ importPDFAsPagedNotebook: Bool) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.fileName = fileName
        self.fileExtension = fileExtension
        self.initialDirection = initialDirection
        self.showPDFNotebookOption = showPDFNotebookOption
        self.isVerticalInfiniteCanvas = isVerticalInfiniteCanvas
        self.onConfirm = onConfirm
        self.onCancel = onCancel
        self._selectedDirection = State(initialValue: isVerticalInfiniteCanvas ? .vertical : initialDirection)
    }

    private var isPDF: Bool {
        fileExtension.lowercased() == "pdf"
    }

    private var displayFileTitle: String {
        let ext = fileExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        return ext.isEmpty ? fileName : "\(fileName).\(ext)"
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
        VStack(alignment: .leading, spacing: 18) {
            // Header
            HStack(spacing: 12) {
                Image(systemName: isPDF ? "doc.richtext.fill" : "doc.text.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background((isPDF ? Color.red : Color.blue).gradient, in: RoundedRectangle(cornerRadius: 13, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text("选择多页文档排布方向")
                        .font(.headline)
                    Text(displayFileTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button(action: onCancel) {
                    Image(systemName: "xmark")
                        .font(.caption.bold())
                        .foregroundStyle(.primary)
                        .frame(width: 30, height: 30)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.liquidGlassPress)
            }

            // Visual Layout Direction Cards
            HStack(spacing: 12) {
                layoutOptionCard(
                    direction: .vertical,
                    title: isVerticalInfiniteCanvas ? "竖向排布（推荐）" : "竖向排布",
                    subtitle: "从上到下依次排列，适合长文批注与阅读",
                    isSelected: !pdfAsPagedNotebook && selectedDirection == .vertical
                ) {
                    withAnimation(InkMotion.glassPress) {
                        pdfAsPagedNotebook = false
                        selectedDirection = .vertical
                    }
                }

                layoutOptionCard(
                    direction: .horizontal,
                    title: "横向排布",
                    subtitle: isVerticalInfiniteCanvas
                        ? "自动升级为无限画布，横向平铺防裁切"
                        : "从左到右平铺展开，适合 PPT 与横向导图",
                    isSelected: !pdfAsPagedNotebook && selectedDirection == .horizontal
                ) {
                    withAnimation(InkMotion.glassPress) {
                        pdfAsPagedNotebook = false
                        selectedDirection = .horizontal
                    }
                }
            }

            if isVerticalInfiniteCanvas && !pdfAsPagedNotebook && selectedDirection == .horizontal {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                    Text("当前为「竖向长画布」（固定宽度居中）。选择横向排布时，将自动把本画布升级为「无限画布」，避免破坏定宽纸张比例或裁切页面。")
                        .font(.caption)
                        .foregroundStyle(.primary.opacity(0.86))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.orange.opacity(0.11), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.28), lineWidth: 0.9)
                )
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }

            // Optional Paged PDF Notebook mode when importing from Home Gallery
            if showPDFNotebookOption && isPDF {
                Button {
                    withAnimation(InkMotion.glassPress) {
                        pdfAsPagedNotebook.toggle()
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: pdfAsPagedNotebook ? "checkmark.circle.fill" : "book.pages")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(pdfAsPagedNotebook ? Color.accentColor : .secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("改为导入为「分页 PDF 笔记本」")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                            Text("使用传统单页翻页模式，而非铺开在无限画布上")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(pdfAsPagedNotebook ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.05))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(pdfAsPagedNotebook ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }

            // Remember Preference Toggle (supports remembering both layout direction and default PDF mode)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("设为默认，以后不再询问")
                        .font(.subheadline.weight(.medium))
                    Text("随时可在「设置 → 编辑与媒体」中重新开启询问")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                LiquidGlassSwitch(isOn: $setAsDefault, tint: .accentColor, compact: true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            // Bottom Buttons
            HStack(spacing: 10) {
                Button(action: onCancel) {
                    Text("取消")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.7))
                }
                .buttonStyle(.liquidGlassPress)

                Button {
                    guard !hasConfirmed else { return }
                    hasConfirmed = true
                    onConfirm(selectedDirection, setAsDefault, pdfAsPagedNotebook)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.doc.fill")
                            .font(.subheadline.weight(.semibold))
                        Text(pdfAsPagedNotebook
                             ? "以分页模式导入"
                             : (isVerticalInfiniteCanvas && selectedDirection == .horizontal ? "升级为无限画布并导入" : "开始导入"))
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Color.accentColor.gradient, in: Capsule())
                }
                .buttonStyle(.liquidGlassPress(material: .tinted))
                .disabled(hasConfirmed)
            }
        }
        .padding(22)
        }
        .frame(maxWidth: 440, maxHeight: 620)
        .fixedSize(horizontal: false, vertical: true)
        .liquidGlassCard(cornerRadius: 30, interactive: false)
        .padding(.horizontal, 16)
    }

    private func layoutOptionCard(
        direction: ScanLayoutDirection,
        title: String,
        subtitle: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 10) {
                // Visual Diagram
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.05))
                        .frame(height: 76)

                    if direction == .vertical {
                        HStack(spacing: 10) {
                            VStack(spacing: 4) {
                                pageThumbRect(w: 36, h: 18, active: isSelected)
                                pageThumbRect(w: 36, h: 18, active: isSelected)
                                pageThumbRect(w: 36, h: 18, active: isSelected)
                            }
                            Image(systemName: "arrow.down")
                                .font(.caption.bold())
                                .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                        }
                    } else {
                        VStack(spacing: 6) {
                            HStack(spacing: 5) {
                                pageThumbRect(w: 24, h: 32, active: isSelected)
                                pageThumbRect(w: 24, h: 32, active: isSelected)
                                pageThumbRect(w: 24, h: 32, active: isSelected)
                            }
                            Image(systemName: "arrow.right")
                                .font(.caption.bold())
                                .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                        }
                    }
                }

                VStack(spacing: 3) {
                    HStack(spacing: 5) {
                        if isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption.bold())
                                .foregroundStyle(Color.accentColor)
                        }
                        Text(title)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(isSelected ? Color.accentColor : .primary)
                    }
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.08) : Color.primary.opacity(0.035))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.10), lineWidth: isSelected ? 2 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.liquidGlassPress(cornerRadius: 18))
    }

    private func pageThumbRect(w: CGFloat, h: CGFloat, active: Bool) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(active ? Color.white : Color.white.opacity(0.85))
            .frame(width: w, height: h)
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(active ? Color.accentColor.opacity(0.65) : Color.primary.opacity(0.18), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
    }
}
