import SwiftUI

/// Translucent Liquid Glass "新建文稿 / 选择画布规格" Sheet.
/// Lets users choose Infinite Canvas, Vertical Canvas, or standard paper sizes (A4, A5, B5, Letter, 16:9, 4:3, 1:1),
/// plus Paged Notebook or Markdown Document, along with Theme & Paper Pattern.
struct NewDraftSheetView: View {
    @EnvironmentObject private var store: DraftStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    let onCreated: (UUID) -> Void

    enum CreationCategory: String, CaseIterable, Identifiable {
        case canvas = "画布规格"
        case paged = "分页笔记本"
        case document = "文本文稿"
        var id: String { rawValue }
    }

    @State private var category: CreationCategory = .canvas
    @State private var titleInput: String = ""
    @State private var selectedPreset: CanvasSizePreset = .infinite
    @State private var selectedTheme: CanvasTheme = .eyeCareGreen
    @State private var selectedPaper: PaperStyle = .blank
    @State private var hasSubmitted: Bool = false

    private let presetColumns = [
        GridItem(.adaptive(minimum: 122, maximum: 150), spacing: 12)
    ]

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                LiquidGlassIconBadge(
                    systemName: "plus.rectangle.on.rectangle",
                    tint: .blue,
                    secondaryTint: .cyan,
                    size: 38,
                    iconScale: 0.46,
                    cornerRadius: 11
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text("新建文稿")
                        .font(.title2.bold())
                        .tracking(-0.4)
                    Text("选择无限画布、常见纸张规格或文档类型")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.subheadline.bold())
                        .foregroundStyle(.primary)
                        .frame(width: 34, height: 34)
                        .liquidGlassCircle(interactive: true)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 24)
            .padding(.top, 22)
            .padding(.bottom, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Category Liquid Glass Switcher
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            Spacer(minLength: 0)
                            LiquidGlassSegmentedControl(
                                items: CreationCategory.allCases,
                                selection: $category,
                                title: \.rawValue,
                                embeddedInGlass: true
                            )
                            .fixedSize(horizontal: true, vertical: false)
                            Spacer(minLength: 0)
                        }
                        .frame(minWidth: 280)
                    }

                    // Title Field
                    HStack(spacing: 10) {
                        Image(systemName: "text.cursor")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        TextField("输入文稿名称（留空默认「未命名」）", text: $titleInput)
                            .font(.subheadline)
                            .submitLabel(.done)
                            .onSubmit {
                                createAndOpen()
                            }
                        if !titleInput.isEmpty {
                            Button { titleInput = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(glassSectionFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(glassBorderColor, lineWidth: 0.8)
                    )

                    if category == .canvas {
                        // Canvas Size Presets Grid
                        VStack(alignment: .leading, spacing: 10) {
                            Text("画布规格")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.leading, 4)

                            LazyVGrid(columns: presetColumns, spacing: 12) {
                                ForEach(CanvasSizePreset.allCases) { preset in
                                    presetCard(preset)
                                }
                            }
                        }
                    }

                    if category != .document {
                        // Canvas Background Theme Picker
                        VStack(alignment: .leading, spacing: 10) {
                            Text("纸张底色")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.leading, 4)

                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: 10)], spacing: 10) {
                                ForEach(CanvasTheme.allCases) { theme in
                                    let active = (selectedTheme == theme)
                                    Button {
                                        withAnimation(.snappy) { selectedTheme = theme }
                                    } label: {
                                        VStack(spacing: 6) {
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .fill(theme.color)
                                                .frame(height: 36)
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                        .strokeBorder(active ? Color.accentColor : Color.primary.opacity(0.14), lineWidth: active ? 2.5 : 1)
                                                )
                                                .overlay {
                                                    if active {
                                                        Image(systemName: "checkmark")
                                                            .font(.caption.bold())
                                                            .foregroundStyle(theme.isDark ? .white : Color.accentColor)
                                                    }
                                                }
                                            Text(theme.displayName)
                                                .font(.caption2.weight(active ? .semibold : .regular))
                                                .foregroundStyle(active ? .primary : .secondary)
                                                .lineLimit(1)
                                        }
                                        .frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(14)
                            .background(glassSectionFill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(glassBorderColor, lineWidth: 0.8)
                            )
                        }

                        // Paper Style Pattern Picker (Live miniature paper sheet previews!)
                        VStack(alignment: .leading, spacing: 10) {
                            Text("纸张模板")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.leading, 4)

                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 94), spacing: 10)], spacing: 10) {
                                ForEach(PaperStyle.allCases) { style in
                                    let active = (selectedPaper == style)
                                    Button {
                                        withAnimation(.snappy) { selectedPaper = style }
                                    } label: {
                                        VStack(spacing: 6) {
                                            PaperStyleMiniPreview(theme: selectedTheme, style: style)
                                                .frame(height: 50)
                                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                        .strokeBorder(active ? Color.accentColor : Color.primary.opacity(0.14), lineWidth: active ? 2.2 : 0.8)
                                                )
                                                .shadow(color: active ? Color.accentColor.opacity(0.22) : Color.black.opacity(0.06), radius: active ? 5 : 2, y: 1.5)

                                            Text(style.displayName)
                                                .font(.caption2.weight(active ? .bold : .medium))
                                                .foregroundStyle(active ? Color.accentColor : .primary)
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(6)
                                        .background(
                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                .fill(active ? Color.accentColor.opacity(0.12) : glassSectionFill)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                .strokeBorder(active ? Color.accentColor.opacity(0.55) : glassBorderColor, lineWidth: active ? 1.4 : 0.8)
                                        )
                                    }
                                    .buttonStyle(.liquidGlassPress(cornerRadius: 14))
                                }
                            }
                        }
                    } else {
                        // Document info card
                        HStack(spacing: 14) {
                            LiquidGlassIconBadge(
                                systemName: "doc.richtext.fill",
                                tint: .indigo,
                                secondaryTint: .purple,
                                size: 48,
                                iconScale: 0.48,
                                cornerRadius: 14
                            )
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Markdown 富文本文稿")
                                    .font(.headline)
                                Text("自动生成大纲目录、支持标题/待办/代码块/表格、字数统计、AI 辅助写作及高清 PDF/MD 导出。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(glassSectionFill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(glassBorderColor, lineWidth: 0.8)
                        )
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 22)
            }

            Divider().opacity(0.35)

            // Bottom Action Bar
            HStack(spacing: 12) {
                if category == .canvas {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(selectedPreset.displayName)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text("\(selectedPreset.subtitle) · \(selectedTheme.displayName) · \(selectedPaper.displayName)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                } else {
                    Text(category == .paged ? "标准分页笔记本（支持多页增删与 PDF 导出）" : "Markdown 结构化文稿")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 8)

                Button {
                    createAndOpen()
                } label: {
                    Label("创建并进入", systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 12)
                        .background(Color.accentColor.gradient, in: Capsule())
                        .shadow(color: Color.accentColor.opacity(0.28), radius: 10, y: 4)
                }
                .fixedSize(horizontal: true, vertical: false)
                .buttonStyle(.tactile(0.96))
                .disabled(hasSubmitted)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .background(
            ZStack {
                LiquidGlassAmbientMeshBackdrop(intensity: 0.42)
                Rectangle().fill(.ultraThinMaterial)
                LinearGradient(
                    colors: colorScheme == .dark
                        ? [Color.white.opacity(0.06), Color.clear]
                        : [Color.white.opacity(0.45), Color.white.opacity(0.18)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
            .ignoresSafeArea()
        )
        .onAppear {
            selectedTheme = store.settings.defaultCanvasTheme
            selectedPaper = store.settings.defaultPaperStyle
            if !store.settings.lastSelectedCanvasPresetRaw.isEmpty,
               let savedPreset = CanvasSizePreset(rawValue: store.settings.lastSelectedCanvasPresetRaw) {
                selectedPreset = savedPreset
            }
        }
    }

    private func presetCard(_ preset: CanvasSizePreset) -> some View {
        let active = (selectedPreset == preset)
        let ratio = preset.previewAspectRatio
        let maxW: CGFloat = 56
        let maxH: CGFloat = 46
        let previewW: CGFloat = ratio >= 1 ? maxW : max(24, maxH * ratio)
        let previewH: CGFloat = ratio >= 1 ? max(24, maxW / ratio) : maxH

        return Button {
            withAnimation(InkMotion.popover) {
                selectedPreset = preset
            }
        } label: {
            VStack(spacing: 8) {
                ZStack {
                    if preset == .infinite {
                        PaperStyleMiniPreview(theme: selectedTheme, style: selectedPaper)
                            .frame(width: previewW, height: previewH)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                                    .foregroundStyle(active ? Color.accentColor : Color.primary.opacity(0.32))
                            )
                            .overlay {
                                Image(systemName: "infinity")
                                    .font(.headline.weight(.bold))
                                    .foregroundStyle(selectedTheme.isDark ? .white : Color.accentColor)
                                    .padding(5)
                                    .background(.ultraThinMaterial, in: Circle())
                            }
                            .shadow(color: .black.opacity(0.10), radius: 4, y: 2)
                    } else if preset == .verticalInfinite {
                        PaperStyleMiniPreview(theme: selectedTheme, style: selectedPaper)
                            .frame(width: 34, height: 50)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(active ? Color.accentColor : Color.primary.opacity(0.24), lineWidth: active ? 1.8 : 1)
                            )
                            .overlay {
                                Image(systemName: "arrow.up.and.down")
                                    .font(.caption2.bold())
                                    .foregroundStyle(selectedTheme.isDark ? .white : Color.accentColor)
                                    .padding(4)
                                    .background(.ultraThinMaterial, in: Circle())
                            }
                            .shadow(color: .black.opacity(0.10), radius: 4, y: 2)
                    } else {
                        PaperStyleMiniPreview(theme: selectedTheme, style: selectedPaper)
                            .frame(width: previewW, height: previewH)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .shadow(color: .black.opacity(0.14), radius: 4, y: 2)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(active ? Color.accentColor : Color.primary.opacity(0.20), lineWidth: active ? 2 : 0.9)
                            )
                    }
                }
                .frame(height: 52)

                VStack(spacing: 2) {
                    Text(preset.displayName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(active ? Color.accentColor : .primary)
                        .lineLimit(1)
                    Text(preset.subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(active ? Color.accentColor.opacity(0.14) : glassSectionFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(active ? Color.accentColor.opacity(0.7) : glassBorderColor, lineWidth: active ? 1.8 : 0.8)
            )
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.tactile(0.96))
    }

    private var glassSectionFill: Color {
        colorScheme == .dark ? Color.white.opacity(0.08) : Color.white.opacity(0.55)
    }

    private var glassBorderColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.16) : Color.white.opacity(0.85)
    }

    private func createAndOpen() {
        guard !hasSubmitted else { return }
        hasSubmitted = true
        let trimmed = titleInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmed.isEmpty ? "未命名" : trimmed
        let created: Draft
        switch category {
        case .canvas:
            store.settings.lastSelectedCanvasPresetRaw = selectedPreset.rawValue
            store.saveSettings()
            created = store.createDraft(
                kind: selectedPreset.draftKind,
                title: title,
                theme: selectedTheme,
                paperStyle: selectedPaper,
                sizePreset: selectedPreset
            )
        case .paged:
            created = store.createDraft(
                kind: .pagedPDF,
                title: title,
                theme: selectedTheme,
                paperStyle: selectedPaper
            )
        case .document:
            created = store.createDraft(
                kind: .document,
                title: title
            )
        }
        dismiss()
        onCreated(created.id)
    }
}
