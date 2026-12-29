import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Rock-solid UIKit UIDocumentPickerViewController wrapper (`asCopy: true`).
/// Avoids SwiftUI `.fileImporter` silent-dismiss bugs on iPadOS 18/26 when multiple sheets exist,
/// and automatically copies iCloud / WPS / Files Provider documents into the app sandbox so reading never fails.
struct NativeDocumentPickerSheet: UIViewControllerRepresentable {
    let contentTypes: [UTType]
    let allowsMultipleSelection: Bool
    let onPicked: (URL) -> Void
    let onPickedMultiple: (([URL]) -> Void)?
    let onCancelled: () -> Void

    init(
        contentTypes: [UTType] = NativeDocumentPickerSheet.allSupportedTypes,
        allowsMultipleSelection: Bool = false,
        onPicked: @escaping (URL) -> Void,
        onPickedMultiple: (([URL]) -> Void)? = nil,
        onCancelled: @escaping () -> Void = {}
    ) {
        self.contentTypes = contentTypes
        self.allowsMultipleSelection = allowsMultipleSelection
        self.onPicked = onPicked
        self.onPickedMultiple = onPickedMultiple
        self.onCancelled = onCancelled
    }

    static var allSupportedTypes: [UTType] {
        var types: [UTType] = [.pdf, .image, .plainText, .utf8PlainText, .rtf, .rtfd, .html, .json]
        for ext in ["docx", "doc", "pptx", "ppt", "xlsx", "xls", "md", "markdown", "pages", "html", "htm", "webp", "wps", "et", "dps"] {
            if let ut = UTType(filenameExtension: ext), !types.contains(ut) {
                types.append(ut)
            }
        }
        return types
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onPicked: onPicked, onPickedMultiple: onPickedMultiple, onCancelled: onCancelled)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: true)
        picker.allowsMultipleSelection = allowsMultipleSelection
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        picker.presentationController?.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {
        context.coordinator.onPicked = onPicked
        context.coordinator.onPickedMultiple = onPickedMultiple
        context.coordinator.onCancelled = onCancelled
        if uiViewController.presentationController?.delegate !== context.coordinator {
            uiViewController.presentationController?.delegate = context.coordinator
        }
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
        var onPicked: (URL) -> Void
        var onPickedMultiple: (([URL]) -> Void)?
        var onCancelled: () -> Void
        private var hasDeliveredOutcome = false

        init(onPicked: @escaping (URL) -> Void, onPickedMultiple: (([URL]) -> Void)?, onCancelled: @escaping () -> Void) {
            self.onPicked = onPicked
            self.onPickedMultiple = onPickedMultiple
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
                    // Stream-copy in 128 KB chunks instead of Data(contentsOf:) to avoid Jetsam OOM on large files
                    if copyFileStreaming(from: coordinated, to: destination) {
                        copiedURL = destination
                    } else {
                        DiagnosticsService.log(.error, level: .warn, source: "DocumentPicker", "拷贝选中文件到沙盒失败: \(error.localizedDescription)")
                    }
                }
            }
            return copiedURL ?? sourceURL
        }

        nonisolated private static func copyFileStreaming(from src: URL, to dst: URL) -> Bool {
            guard let input = InputStream(url: src), let output = OutputStream(url: dst, append: false) else {
                return false
            }
            input.open()
            output.open()
            defer {
                input.close()
                output.close()
            }
            let bufSize = 128 * 1024
            var buffer = [UInt8](repeating: 0, count: bufSize)
            while input.hasBytesAvailable {
                let readCount = input.read(&buffer, maxLength: bufSize)
                if readCount < 0 { return false }
                if readCount == 0 { break }
                var written = 0
                while written < readCount {
                    let w = buffer.withUnsafeBytes { raw -> Int in
                        guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return -1 }
                        return output.write(base.advanced(by: written), maxLength: readCount - written)
                    }
                    if w <= 0 { return false }
                    written += w
                }
            }
            return true
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard !hasDeliveredOutcome else { return }
            hasDeliveredOutcome = true
            let deliverPicked = self.onPicked
            let deliverMultiple = self.onPickedMultiple
            let deliverCancelled = self.onCancelled
            guard !urls.isEmpty else {
                DispatchQueue.main.async { deliverCancelled() }
                return
            }
            // Capture callbacks strongly before picker dismissal so Coordinator deallocation never silently drops large iCloud copies!
            let scopedPairs: [(URL, Bool)] = urls.map { ($0, $0.startAccessingSecurityScopedResource()) }
            Task { @MainActor in
                let stableURLs: [URL] = await Task.detached(priority: .userInitiated) {
                    defer {
                        for (url, accessing) in scopedPairs where accessing {
                            url.stopAccessingSecurityScopedResource()
                        }
                    }
                    return scopedPairs.map { Coordinator.copyIntoSandboxOffMain(from: $0.0) }
                }.value
                if let deliverMultiple {
                    deliverMultiple(stableURLs)
                } else if let first = stableURLs.first {
                    deliverPicked(first)
                } else {
                    deliverCancelled()
                }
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
