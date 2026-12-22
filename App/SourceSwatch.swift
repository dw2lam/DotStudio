//  SourceSwatch.swift — the shared source as a tiny picture, and its name in words.

import SwiftUI

/// Tiny visual of the shared source for buttons and headers.
struct SourceSwatch: View {
    @EnvironmentObject var model: AppModel
    let source: SourceSpec
    /// Fixed id so the thumbnail cache reuses one slot for the raw-source image.
    static let sourceOnly = Preset(id: UUID(uuidString: "00000000-0000-0000-0000-00000000D07E")!, name: "Source")

    var body: some View {
        let _ = Perf.body("SourceSwatch")
        switch source.kind {
        case .gradient:
            LinearGradient(colors: [Color(source.colorA), Color(source.colorB)],
                           startPoint: .leading, endPoint: .trailing)
        case .image, .video, .collection:
            if let img = model.thumbnailer.image(for: SourceSwatch.sourceOnly, source: source) {
                Image(nsImage: img).resizable().scaledToFill()
            } else {
                Color.secondary.opacity(0.3)
            }
        }
    }
}

extension SourceSpec {
    var displayName: String {
        switch kind {
        case .collection: return (mediaFilenames ?? []).isEmpty ? "Built-in Photos" : "Your Photos"
        case .gradient: return "Gradient"
        case .image: return mediaFilename == nil ? "Photo (none)" : "Photo"
        case .video: return mediaFilename == nil ? "Video (none)" : "Video"
        }
    }
}
