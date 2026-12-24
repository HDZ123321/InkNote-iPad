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
        picker.presentationController?.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {
        context.coordinator.onPicked = onPicked
        context.coordinator.onCancelled = onCancelled
        if uiViewController.presentationController?.delegate !== context.coordinator {
            uiViewController.presentationController?.delegate = context.coordinator
        }
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
        var onPicked: (URL) -> Void
        var onCancelled: () -> Void
        private var hasDeliveredOutcome = false

        init(onPicked: @escaping (URL) -> Void, onCancelled: @escaping () -> Void) {
            self.onPicked = onPicked
            self.onCancelled = onCancelled
        }

        nonisolated private static func cleanupStalePickedFiles() {
            let fm = FileManager.default
            let root = fm.temporaryDirectory.appendingPathComponent("InkNotePicked", isDirectory: true)
            guard let dirs = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else { return }
            let cutoff = Date().addingTimeInterval(-3600 * 12)
            for item in dirs {
                let mdate = (try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                if mdate < cutoff {
                    try? fm.removeItem(at: item)
                }
            }
        }

        nonisolated private static func copyIntoSandboxOffMain(from sourceURL: URL) -> URL {
            cleanupStalePickedFiles()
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
            guard !hasDeliveredOutcome else { return }
            hasDeliveredOutcome = true
            guard let first = urls.first else {
                DispatchQueue.main.async { self.onCancelled() }
                return
            }
            // Start security-scoped access synchronously before picker tears down, then copy off-main to avoid blocking UI on iCloud downloads
            let accessing = first.startAccessingSecurityScopedResource()
            Task { @MainActor [weak self] in
                let stableURL = await Task.detached(priority: .userInitiated) {
                    defer {
                        if accessing {
                            first.stopAccessingSecurityScopedResource()
                        }
                    }
                    return Coordinator.copyIntoSandboxOffMain(from: first)
                }.value
                self?.onPicked(stableURL)
            }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            guard !hasDeliveredOutcome else { return }
            hasDeliveredOutcome = true
            DispatchQueue.main.async {
                self.onCancelled()
            }
        }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            guard !hasDeliveredOutcome else { return }
            hasDeliveredOutcome = true
            DispatchQueue.main.async {
                self.onCancelled()
            }
        }
    }
}
