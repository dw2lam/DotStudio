//  SourceEditor.swift — the one source every Look restyles: slideshow, photo, video or gradient.

import SwiftUI
import UniformTypeIdentifiers

/// The one source every Look restyles. Used in the editor's Source tab, the library's
/// Source popover and onboarding.
///
/// `isLayoutRoot`: a popover or canvas column is narrow whatever the window's width class
/// is, so by default the editor measures its own width (`.adaptiveLayout()`) and lays out
/// for that — its rows stack and its gaps tighten like any narrow column's. The editor's
/// Source tab passes false to share the inspector's metrics with the Effects tab.
struct SourceEditor: View {
    @Binding var source: SourceSpec
    @ObservedObject var model: AppModel
    var isLayoutRoot = true

    var body: some View {
        if isLayoutRoot {
            SourceEditorContent(source: $source, model: model).adaptiveLayout()
        } else {
            SourceEditorContent(source: $source, model: model)
        }
    }
}

private struct SourceEditorContent: View {
    @Binding var source: SourceSpec
    @ObservedObject var model: AppModel
    @Environment(\.layout) private var layout
    @ScaledLength(relativeTo: .callout) private var dropMinHeight: CGFloat = 112
    @State private var importing = false
    @State private var dropTargeted = false
    @Environment(\.console) private var console
    /// The drop highlight: the accent (Classic) or the signal orange (Console).
    private var accent: Color { console ? ConsoleInk.signal : Color.accentColor }
    /// Between parameter rows (Console: rows carry their own rules and padding).
    private var rowGap: CGFloat { console ? 0 : layout.inspectorRowGap }
    /// A picture's corners: Classic's small radius; Console's well corners.
    private var pictureRadius: CGFloat { console ? HubMetrics.wellRadius : Radius.s }
    /// The drop zone's corners.
    private var zoneRadius: CGFloat { console ? HubMetrics.wellRadius : Radius.m }

    var body: some View {
        VStack(alignment: .leading, spacing: layout.itemGap) {
            Text("Every Look restyles this. Scenes don't use it.")
                .modifier(InspectorNote())
                .wrapping()

            SegmentedChoice(title: "Kind", selection: $source.kind,
                            options: [("Slideshow", .collection), ("Photo", .image),
                                      ("Video", .video), ("Gradient", .gradient)])

            switch source.kind {
            case .collection: slideshowControls
            case .gradient: gradientControls
            case .image, .video: mediaControls
            }
        }
        .fileImporter(isPresented: $importing,
                      allowedContentTypes: source.kind == .video ? [.movie, .mpeg4Movie, .quickTimeMovie] : [.image],
                      allowsMultipleSelection: source.kind == .collection) { result in
            guard case .success(let urls) = result, !urls.isEmpty else { return }
            if source.kind == .collection { model.importSlideshowPhotos(urls) }
            else if let url = urls.first { importFile(url, kind: source.kind) }
        }
    }

    /// Built-in photos (or the user's own), slowly panning and cross-fading.
    private var slideshowControls: some View {
        let own = !(source.mediaFilenames ?? []).isEmpty
        let choose = own ? "Choose Other Photos…" : "Use Your Own Photos…"
        return VStack(alignment: .leading, spacing: layout.itemGap) {
            VStack(alignment: .leading, spacing: layout.labelGap) {
                // Always the column's full width at 16:10 (fixed vertically, so a host that
                // runs short of height never shrinks it into a narrower thumbnail).
                Color.clear
                    .frame(maxWidth: .infinity)
                    .aspectRatio(16.0 / 10.0, contentMode: .fit)
                    .fixedSize(horizontal: false, vertical: true)
                    .overlay(SourceSwatch(source: source))
                    .clipShape(RoundedRectangle(cornerRadius: pictureRadius, style: .continuous))
                    // Console: a hairline edge, as every picture on the panel
                    .overlay(RoundedRectangle(cornerRadius: pictureRadius, style: .continuous)
                        .strokeBorder(console ? ConsoleInk.hairline : .clear, lineWidth: 1))
                    .overlay(RoundedRectangle(cornerRadius: pictureRadius, style: .continuous)
                        .strokeBorder(dropTargeted ? accent : .clear, lineWidth: 2))
                    .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
                        loadDroppedImages(providers) { urls in model.importSlideshowPhotos(urls) }
                        return true
                    }
                Text(own ? "Your photos · \(source.mediaFilenames?.count ?? 0)"
                         : "Built-in photos · curated, public domain")
                    .modifier(InspectorNote())
                    .wrapping()
            }
            VStack(alignment: .leading, spacing: rowGap) {
                ParamGroup(specs: [ParamSpec("hold", "Seconds Each", 6, 120, def: SourceSpec.defaultSlideSeconds),
                                   ParamSpec("motion", "Pan & Zoom", 0, 1, def: SourceSpec.defaultMotion)]) { spec in
                    spec.key == "hold" ? Binding(get: { source.slideInterval }, set: { source.slideSeconds = $0 })
                                       : Binding(get: { source.motionAmount }, set: { source.motion = $0 })
                }
            }
            FlowLayout(spacing: layout.controlGap, lineSpacing: layout.controlGap) {
                InspectorSmallButton(title: choose, fixed: false) { importing = true }
                    .help(choose)
                if own {
                    InspectorSmallButton(title: "Use Built-in Photos", fixed: false) { model.useBuiltInPhotos() }
                        .help("Use Built-in Photos")
                }
            }
        }
    }

    /// Image files among dropped items, delivered together on the main queue.
    private func loadDroppedImages(_ providers: [NSItemProvider], _ done: @escaping ([URL]) -> Void) {
        let group = DispatchGroup()
        var urls: [URL] = []
        let lock = NSLock()
        for p in providers {
            group.enter()
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                defer { group.leave() }
                guard let url, let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image) else { return }
                lock.lock(); urls.append(url); lock.unlock()
            }
        }
        group.notify(queue: .main) { if !urls.isEmpty { done(urls) } }
    }

    private var gradientControls: some View {
        VStack(alignment: .leading, spacing: rowGap) {
            ColorWellsRow(wells: [.init(title: "From", color: colorBinding(\.colorA)),
                                  .init(title: "To", color: colorBinding(\.colorB))]) {
                Button {
                    let a = source.colorA; source.colorA = source.colorB; source.colorB = a
                } label: {
                    Image(systemName: "arrow.left.arrow.right").textRole(.callout)
                        .modifier(ConsoleLegendInk())
                }
                .buttonStyle(.borderless)
                .help("Swap colors")
                .accessibilityLabel("Swap colors")
            }
            ParamGroup(specs: [ParamSpec("angle", "Angle", 0, 6.28, def: 1.1),
                               ParamSpec("drift", "Drift", 0, 3, def: 1.0)]) { spec in
                spec.key == "angle" ? $source.gradientAngle : $source.gradientDrift
            }
        }
    }

    private var mediaControls: some View {
        let zone = RoundedRectangle(cornerRadius: zoneRadius, style: .continuous)
        return VStack(alignment: .leading, spacing: layout.itemGap) {
            Button { importing = true } label: {
                VStack(spacing: layout.controlGap) {
                    if let filename = source.mediaFilename {
                        SourceSwatch(source: source)
                            .aspectRatio(16.0 / 10.0, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: console ? 2 : Radius.concentric(Radius.m, inset: Space.s),
                                                        style: .continuous))
                        Text(filename)
                            .modifier(InspectorNote())
                            .multilineTextAlignment(.center)
                            .truncating(filename, lines: 2, mode: .middle)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Image(systemName: source.kind == .video ? "film" : "photo")
                            .scaledFont { .scaled(.title, $0) }
                            .foregroundStyle(.secondary)
                        Text("Drop a \(source.kind == .video ? "video" : "photo") here, or click to choose")
                            .modifier(InspectorNote())
                            .wrapping(.center)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: dropMinHeight)
                .padding(Space.s)
                .background(zone.fill(console ? ConsoleInk.well : Color.primary.opacity(dropTargeted ? 0.08 : 0.03)))
                .overlay(zone
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .foregroundStyle(dropTargeted ? accent : (console ? ConsoleInk.outline : Color.secondary.opacity(0.5))))
                .contentShape(zone)
            }
            .buttonStyle(.plain)
            .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
                guard let p = providers.first else { return false }
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, let type = UTType(filenameExtension: url.pathExtension) else { return }
                    let kind: SourceKind? = type.conforms(to: .movie) ? .video : type.conforms(to: .image) ? .image : nil
                    if let kind { DispatchQueue.main.async { importFile(url, kind: kind) } }
                }
                return true
            }

            InspectorRow(label: "Scaling", consoleStacked: true) {
                SegmentedChoice(title: "Scaling", selection: $source.fillMode,
                                options: [("Fill", 1), ("Fit", 0), ("Stretch", 2)])
            }
        }
    }

    private func importFile(_ url: URL, kind: SourceKind) {
        let ok = url.startAccessingSecurityScopedResource()
        model.importMedia(url, kind: kind)
        if ok { url.stopAccessingSecurityScopedResource() }
    }

    private func colorBinding(_ kp: WritableKeyPath<SourceSpec, RGBA>) -> Binding<Color> {
        Binding(get: { Color(source[keyPath: kp]) }, set: { source[keyPath: kp] = RGBA($0) })
    }
}
