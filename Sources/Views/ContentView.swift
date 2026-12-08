import SwiftUI

struct ShareableFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct ActivityShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct ContentView: View {
    @EnvironmentObject private var store: DraftStore
    @State private var activeDraftId: UUID? = nil

    var body: some View {
        ZStack {
            if let draftId = activeDraftId {
                CanvasWorkspaceView(draftId: draftId) {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        activeDraftId = nil
                    }
                }
                .transition(.opacity)
            } else {
                HomeGalleryView { draftId in
                    withAnimation(.easeInOut(duration: 0.22)) {
                        activeDraftId = draftId
                    }
                }
                .transition(.opacity)
            }
        }
    }
}
