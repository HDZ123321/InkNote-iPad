import SwiftUI
import PencilKit

struct HybridNoteEditorView: View {
    @EnvironmentObject private var store: NoteStore
    let noteId: UUID

    @State private var title: String = ""
    @State private var bodyText: String = ""
    @State private var paperStyle: PaperStyle = .lined
    @State private var canvasHeight: Double = 1400
    @State private var isPinned: Bool = false
    @State private var updatedAt: Date = Date()

    @State private var drawing: PKDrawing = PKDrawing()
    @State private var editorMode: EditorMode = .drawing
    @State private var pencilOnly: Bool = true
    @State private var measuredWidth: CGFloat = 820
    @State private var isLoadingNote: Bool = false

    @StateObject private var canvasController = PencilCanvasController()
    @State private var shareFile: ShareableFile?
    @State private var isConfirmingClearDrawing = false
    @State private var exportErrorMessage: String?

    var body: some View {
        GeometryReader { geo in
            let pageHeight = max(CGFloat(canvasHeight), geo.size.height + 120)

            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    ZStack(alignment: .topLeading) {
                        // Layer 1: Vector paper template
                        PaperBackgroundView(style: paperStyle)

                        // Layer 2: Typed title & body text
                        VStack(alignment: .leading, spacing: 10) {
                            TextField("输入笔记标题...", text: $title)
                                .font(.system(size: 28, weight: .bold))
                                .textFieldStyle(.plain)
                                .onChange(of: title) { _, _ in
                                    saveMetadata()
                                }

                            HStack(spacing: 12) {
                                Text(updatedAt.formatted(date: .abbreviated, time: .shortened))
                                Text("·")
                                Label(paperStyle.displayName, systemImage: paperStyle.systemImage)
                                if editorMode == .drawing {
                                    Text("·")
                                    Text(pencilOnly ? "仅 Pencil 手写（单指可滚动）" : "手指与 Pencil 均可手写")
                                        .foregroundStyle(.tint)
                                }
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)

                            Divider()
                                .padding(.vertical, 4)

                            ZStack(alignment: .topLeading) {
                                if bodyText.isEmpty && editorMode == .typing {
                                    Text("在此输入文字，或切换到「手写」模式使用 Apple Pencil 自由书写与批注...")
                                        .foregroundStyle(.tertiary)
                                        .font(.system(size: 17))
                                        .padding(.top, 8)
                                        .padding(.leading, 5)
                                        .allowsHitTesting(false)
                                }

                                TextEditor(text: $bodyText)
                                    .font(.system(size: 17))
                                    .lineSpacing(8)
                                    .scrollContentBackground(.hidden)
                                    .scrollDisabled(true)
                                    .frame(minHeight: pageHeight - 160, alignment: .topLeading)
                                    .onChange(of: bodyText) { _, _ in
                                        saveMetadata()
                                    }
                            }
                        }
                        .padding(.horizontal, 40)
                        .padding(.top, 28)
                        .allowsHitTesting(editorMode == .typing)

                        // Layer 3: Native Apple PencilKit overlay
                        PencilCanvasView(
                            noteId: noteId,
                            drawing: $drawing,
                            isDrawingEnabled: editorMode == .drawing,
                            pencilOnly: pencilOnly,
                            controller: canvasController,
                            onDrawingChanged: { newDrawing in
                                store.saveDrawing(newDrawing, for: noteId)
                                updatedAt = Date()
                            }
                        )
                    }
                    .frame(maxWidth: .infinity, minHeight: pageHeight, alignment: .topLeading)

                    // Bottom bar to extend page height on demand
                    HStack {
                        Spacer()
                        Button {
                            canvasHeight += 600
                            saveMetadata()
                        } label: {
                            Label("延长页面空间 (+600pt)", systemImage: "arrow.down.to.line")
                                .font(.footnote)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                        Spacer()
                    }
                    .padding(.vertical, 24)
                }
            }
            .onAppear {
                measuredWidth = geo.size.width
                loadCurrentNote()
            }
            .onChange(of: geo.size.width) { _, newWidth in
                if newWidth > 0 { measuredWidth = newWidth }
            }
            .onChange(of: noteId) { _, _ in
                loadCurrentNote()
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("模式", selection: $editorMode) {
                    ForEach(EditorMode.allCases) { mode in
                        Label(mode.displayName, systemImage: mode.systemImage)
                            .tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 190)
            }

            ToolbarItemGroup(placement: .topBarTrailing) {
                if editorMode == .drawing {
                    Button {
                        pencilOnly.toggle()
                    } label: {
                        Image(systemName: pencilOnly ? "applepencil.gen2" : "hand.draw")
                            .foregroundStyle(pencilOnly ? Color.accentColor : Color.secondary)
                    }
                    .help(pencilOnly ? "当前：仅 Apple Pencil 书写" : "当前：手指与 Pencil 均可书写")

                    Button {
                        canvasController.undo()
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .disabled(!canvasController.canUndo)

                    Button {
                        canvasController.redo()
                    } label: {
                        Image(systemName: "arrow.uturn.forward")
                    }
                    .disabled(!canvasController.canRedo)
                }

                Menu {
                    ForEach(PaperStyle.allCases) { style in
                        Button {
                            paperStyle = style
                            saveMetadata()
                        } label: {
                            Label(style.displayName, systemImage: style.systemImage)
                        }
                    }
                } label: {
                    Image(systemName: paperStyle.systemImage)
                        .help("切换纸张模板")
                }

                Menu {
                    Button {
                        exportAsPDF()
                    } label: {
                        Label("导出 PDF（含文字与手写）", systemImage: "doc.richtext")
                    }

                    Button {
                        exportAsMarkdown()
                    } label: {
                        Label("导出 Markdown (.md)", systemImage: "doc.plaintext")
                    }

                    Divider()

                    Button {
                        canvasHeight += 600
                        saveMetadata()
                    } label: {
                        Label("延长画布高度", systemImage: "arrow.down.to.line")
                    }

                    Button {
                        store.togglePin(noteId: noteId)
                        isPinned.toggle()
                    } label: {
                        Label(isPinned ? "取消置顶" : "置顶笔记", systemImage: isPinned ? "pin.slash" : "pin")
                    }

                    Divider()

                    Button(role: .destructive) {
                        isConfirmingClearDrawing = true
                    } label: {
                        Label("清空本页手写笔迹", systemImage: "eraser.line.dashed")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .sheet(item: $shareFile) { file in
            ActivityShareSheet(url: file.url)
        }
        .confirmationDialog(
            "确定要清空当前页面的所有手写笔迹吗？",
            isPresented: $isConfirmingClearDrawing,
            titleVisibility: .visible
        ) {
            Button("清空手写", role: .destructive) {
                canvasController.clear { empty in
                    drawing = empty
                    store.saveDrawing(empty, for: noteId)
                }
            }
            Button("取消", role: .cancel) {}
        }
        .alert("导出失败", isPresented: Binding(
            get: { exportErrorMessage != nil },
            set: { if !$0 { exportErrorMessage = nil } }
        )) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(exportErrorMessage ?? "")
        }
    }

    private func loadCurrentNote() {
        guard let note = store.note(for: noteId) else { return }
        isLoadingNote = true
        title = note.title
        bodyText = note.bodyText
        paperStyle = note.paperStyle
        canvasHeight = note.canvasHeight
        isPinned = note.isPinned
        updatedAt = note.updatedAt
        drawing = store.loadDrawing(for: noteId)
        DispatchQueue.main.async {
            isLoadingNote = false
        }
    }

    private func saveMetadata() {
        guard !isLoadingNote, var note = store.note(for: noteId) else { return }
        note.title = title
        note.bodyText = bodyText
        note.paperStyle = paperStyle
        note.canvasHeight = canvasHeight
        store.updateNote(note)
        updatedAt = Date()
    }

    private func exportAsPDF() {
        guard let note = store.note(for: noteId) else { return }
        do {
            let url = try ExportService.exportPDF(note: note, drawing: drawing, canvasWidth: measuredWidth)
            shareFile = ShareableFile(url: url)
        } catch {
            exportErrorMessage = error.localizedDescription
        }
    }

    private func exportAsMarkdown() {
        guard let note = store.note(for: noteId) else { return }
        do {
            let url = try ExportService.exportMarkdown(note: note)
            shareFile = ShareableFile(url: url)
        } catch {
            exportErrorMessage = error.localizedDescription
        }
    }
}
