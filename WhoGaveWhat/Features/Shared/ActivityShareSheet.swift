import SwiftUI

/// The system share sheet for an exported file: AirDrop, Mail, Save to Files and so on.
struct ActivityShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// An export ready to share.
struct ExportedFile: Identifiable {
    let url: URL
    var id: URL { url }
}
