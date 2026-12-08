import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Rock-solid UIKit UIDocumentPickerViewController wrapper (`asCopy: true`).
/// Avoids SwiftUI `.fileImporter` silent-dismiss bugs on iPadOS 18/26 when multiple sheets exist,
/// and automatically copies iCloud / WPS / Files Provider documents into the app sandbox so reading never fails.
struct NativeDocumentPickerSheet: UIViewControllerRepresentable {
    let contentTypes: [UTType]
    let onPicked: (URL) -> Void
    let onCancelled: () -> Void

    init(
        contentTypes: [UTType] = NativeDocumentPickerSheet.allSupportedTypes,
        onPicked: @escaping (URL) -> Void,
        onCancelled: @escaping () -> Void = {}
    ) {
        self.contentTypes = contentTypes
        self.onPicked = onPicked
        self.onCancelled = onCancelled
    }

    static var allSupportedTypes: [UTType] {
        var types: [UTType] = [.pdf, .image, .plainText, .rtf, .json, .content, .data]
        for ext in ["docx", "doc", "pptx", "ppt", "xlsx", "xls", "md"] {
            if let ut = UTType(filenameExtension: ext), !types.contains(ut) {
                types.append(ut)
            }
        }
        return types
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onPicked: onPicked, onCancelled: onCancelled)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: true)
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPicked: (URL) -> Void
        let onCancelled: () -> Void

        init(onPicked: @escaping (URL) -> Void, onCancelled: @escaping () -> Void) {
            self.onPicked = onPicked
            self.onCancelled = onCancelled
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let first = urls.first else {
                onCancelled()
                return
            }
            DispatchQueue.main.async {
                self.onPicked(first)
            }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            DispatchQueue.main.async {
                self.onCancelled()
            }
        }
    }
}
