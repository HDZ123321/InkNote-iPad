import SwiftUI
import PencilKit

@MainActor
final class PencilCanvasController: ObservableObject {
    weak var canvasView: PKCanvasView?
    @Published var canUndo: Bool = false
    @Published var canRedo: Bool = false

    func refreshUndoState() {
        canUndo = canvasView?.undoManager?.canUndo ?? false
        canRedo = canvasView?.undoManager?.canRedo ?? false
    }

    func undo() {
        canvasView?.undoManager?.undo()
        refreshUndoState()
    }

    func redo() {
        canvasView?.undoManager?.redo()
        refreshUndoState()
    }

    func clear(onCleared: (PKDrawing) -> Void) {
        let empty = PKDrawing()
        canvasView?.drawing = empty
        onCleared(empty)
        refreshUndoState()
    }
}

struct PencilCanvasView: UIViewRepresentable {
    let noteId: UUID
    @Binding var drawing: PKDrawing
    let isDrawingEnabled: Bool
    let pencilOnly: Bool
    let controller: PencilCanvasController
    let onDrawingChanged: (PKDrawing) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = PKCanvasView()
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isScrollEnabled = false
        canvas.drawingPolicy = pencilOnly ? .pencilOnly : .anyInput
        canvas.isUserInteractionEnabled = isDrawingEnabled
        canvas.delegate = context.coordinator

        context.coordinator.loadedNoteId = noteId
        context.coordinator.isUpdatingFromModel = true
        canvas.drawing = drawing
        context.coordinator.isUpdatingFromModel = false

        context.coordinator.toolPicker.addObserver(canvas)
        controller.canvasView = canvas

        if isDrawingEnabled {
            context.coordinator.showToolPicker(for: canvas)
        }

        return canvas
    }

    func updateUIView(_ canvasView: PKCanvasView, context: Context) {
        context.coordinator.parent = self
        controller.canvasView = canvasView

        // Update input policy
        let desiredPolicy: PKCanvasViewDrawingPolicy = pencilOnly ? .pencilOnly : .anyInput
        if canvasView.drawingPolicy != desiredPolicy {
            canvasView.drawingPolicy = desiredPolicy
        }

        // Load drawing when switching to a different note
        if context.coordinator.loadedNoteId != noteId {
            context.coordinator.loadedNoteId = noteId
            context.coordinator.isUpdatingFromModel = true
            canvasView.drawing = drawing
            canvasView.undoManager?.removeAllActions()
            context.coordinator.isUpdatingFromModel = false
            DispatchQueue.main.async {
                controller.refreshUndoState()
            }
        }

        // Toggle drawing interactivity & native PKToolPicker
        if canvasView.isUserInteractionEnabled != isDrawingEnabled {
            canvasView.isUserInteractionEnabled = isDrawingEnabled
            if isDrawingEnabled {
                context.coordinator.showToolPicker(for: canvasView)
            } else {
                context.coordinator.hideToolPicker(for: canvasView)
            }
        }
    }

    static func dismantleUIView(_ uiView: PKCanvasView, coordinator: Coordinator) {
        coordinator.hideToolPicker(for: uiView)
        coordinator.toolPicker.removeObserver(uiView)
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var parent: PencilCanvasView
        let toolPicker = PKToolPicker()
        var loadedNoteId: UUID?
        var isUpdatingFromModel = false

        init(parent: PencilCanvasView) {
            self.parent = parent
        }

        func showToolPicker(for canvasView: PKCanvasView) {
            toolPicker.setVisible(true, forFirstResponder: canvasView)
            DispatchQueue.main.async {
                if !canvasView.isFirstResponder {
                    canvasView.becomeFirstResponder()
                }
            }
        }

        func hideToolPicker(for canvasView: PKCanvasView) {
            toolPicker.setVisible(false, forFirstResponder: canvasView)
            if canvasView.isFirstResponder {
                canvasView.resignFirstResponder()
            }
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !isUpdatingFromModel else { return }
            let updatedDrawing = canvasView.drawing
            DispatchQueue.main.async {
                self.parent.drawing = updatedDrawing
                self.parent.onDrawingChanged(updatedDrawing)
                self.parent.controller.refreshUndoState()
            }
        }
    }
}
