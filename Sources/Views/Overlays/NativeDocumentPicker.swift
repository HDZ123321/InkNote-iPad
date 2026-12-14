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
        var types: [UTType] = [.pdf, .image, .plainText, .rtf, .rtfd, .json, .content, .data]
        for ext in ["docx", "doc", "pptx", "ppt", "xlsx", "xls", "md", "pages", "html", "htm"] {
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

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {
        context.coordinator.onPicked = onPicked
        context.coordinator.onCancelled = onCancelled
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        var onPicked: (URL) -> Void
        var onCancelled: () -> Void

        init(onPicked: @escaping (URL) -> Void, onCancelled: @escaping () -> Void) {
            self.onPicked = onPicked
            self.onCancelled = onCancelled
        }

        private func copySynchronouslyIntoSandbox(from sourceURL: URL) -> URL {
            let accessing = sourceURL.startAccessingSecurityScopedResource()
            defer { if accessing { sourceURL.stopAccessingSecurityScopedResource() } }

            let fm = FileManager.default
            let stagingDir = fm.temporaryDirectory
                .appendingPathComponent("InkNotePicked", isDirectory: true)
                .appendingPathComponent(UUID().uuidString, isDirectory: true)
            let fileName = sourceURL.lastPathComponent.isEmpty ? "imported_file" : sourceURL.lastPathComponent
            let destination = stagingDir.appendingPathComponent(fileName)

            var copiedURL: URL? = nil
            var coordError: NSError?
            NSFileCoordinator().coordinate(readingItemAt: sourceURL, options: .withoutChanges, error: &coordError) { coordinated in
                do {
                    try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
                    if fm.fileExists(atPath: destination.path) {
                        try fm.removeItem(at: destination)
                    }
                    try fm.copyItem(at: coordinated, to: destination)
                    copiedURL = destination
                } catch {
                    if let data = try? Data(contentsOf: coordinated) {
                        try? fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
                        if (try? data.write(to: destination, options: .atomic)) != nil {
                            copiedURL = destination
                        }
                    }
                }
            }
            return copiedURL ?? sourceURL
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let first = urls.first else {
                DispatchQueue.main.async { self.onCancelled() }
                return
            }
            // Copy synchronously before the document picker dismisses & reclaims its transient URL
            let stableURL = copySynchronouslyIntoSandbox(from: first)
            DispatchQueue.main.async {
                self.onPicked(stableURL)
            }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            DispatchQueue.main.async {
                self.onCancelled()
            }
        }
    }
}
