//  BounceLogoSection.swift — the inspector's logo section for Bounce (and Penguin's Character).

import SwiftUI
import UniformTypeIdentifiers
import ImageIO

/// Bounce's logo: the built-in DotStudio mark, a word the user types (their name), or an image
/// of theirs — copied into the shared media folder, where the sandboxed screensaver can read it.
/// The choice lives on the effect (EffectInstance.logoKind / logoText / logoFile); the word and
/// the image are both kept while another kind is picked, so switching back restores them.
/// Penguin's Character is the same section without the word: its penguin, or an image of the
/// user's that becomes the dot-matrix character (WaddleRig.prepare).
struct BounceLogoSection: View {
    @Binding var effect: EffectInstance
    @ObservedObject var model: AppModel
    @Environment(\.layout) private var layout
    @ScaledLength(relativeTo: .callout) private var thumbHeight: CGFloat = 64
    @Environment(\.console) private var console
    @State private var choosing = false
    @State private var thumb: NSImage?

    /// Between rows (Console: rows carry their own rules and padding).
    private var rowGap: CGFloat { console ? 0 : layout.inspectorRowGap }

    private var kind: BounceLogoKind {
        let k = effect.logoKind ?? .builtIn
        return character && k == .text ? .builtIn : k
    }
    /// Penguin's Character rather than Bounce's Logo.
    private var character: Bool { effect.kind == .waddle }

    var body: some View {
        VStack(alignment: .leading, spacing: rowGap) {
            InspectorRow(label: character ? "Character" : "Logo", consoleStacked: true) {
                SegmentedChoice(title: character ? "Character" : "Logo",
                                selection: Binding(get: { kind }, set: { effect.logoKind = $0 == .builtIn ? nil : $0 }),
                                options: character ? [("Penguin", .builtIn), ("Image", .image)]
                                                   : [("Built-in", .builtIn), ("Text", .text), ("Image", .image)])
            }
            switch kind {
            case .builtIn:
                note(character ? "The little penguin." : "The DotStudio mark.")
            case .text:
                InspectorRow(label: "Text") {
                    TextField("Your name", text: Binding(get: { effect.logoText ?? "" },
                                                         set: { effect.logoText = $0.isEmpty ? nil : String($0.prefix(48)) }))
                        .modifier(InspectorTextFieldStyle())
                        .accessibilityLabel("Logo text")
                }
                if (effect.logoText ?? "").trimmingCharacters(in: .whitespaces).isEmpty {
                    note("Type a word — until then the DotStudio mark bounces.")
                }
            case .image:
                imageControls
            }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.png, .jpeg, .heic, .svg, .pdf, .image]) { result in
            guard case .success(let url) = result else { return }
            if let name = model.importLogo(url) {
                effect.logoFile = name
                effect.logoKind = .image
            }
        }
        .task(id: effect.logoFile) { await loadThumb() }
    }

    private var imageControls: some View {
        let has = effect.logoFile != nil
        return VStack(alignment: .leading, spacing: rowGap) {
            InspectorRow(label: "Image") {
                // The thumbnail beside its buttons; at large text sizes the buttons go under
                // it instead. Chosen by the text size, not by measuring (no ViewThatFits): the
                // buttons are AppKit controls inside the inspector's list — see ColorWellsRow.
                if layout.prefersStacking || layout.typeSize >= .xxLarge {
                    VStack(alignment: .leading, spacing: layout.labelGap) {
                        thumbnail(has)
                        HStack(spacing: layout.controlGap) { imageButtons(has) }
                    }
                } else {
                    HStack(spacing: layout.controlGap) {
                        thumbnail(has)
                        VStack(alignment: .leading, spacing: layout.labelGap) { imageButtons(has) }
                    }
                }
            }
            note(character
                 ? (has ? "Drawn in dots; a PNG with transparency works best — it waddles, hops and dozes like the penguin."
                        : "Choose an image — until then the penguin plays.")
                 : (has ? "Transparent images bounce off their visible edges; opaque ones show as a card."
                        : "Choose an image — until then the DotStudio mark bounces."))
        }
    }

    private func thumbnail(_ has: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.s, style: .continuous)
        return ZStack {
            if console { Color.clear.consoleWell(cornerRadius: 4) } else { shape.fill(Color.primary.opacity(0.06)) }
            if let thumb {
                Image(nsImage: thumb)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .padding(Space.xs)
            } else {
                Image(systemName: "photo")
                    .textRole(.body)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: thumbHeight * 1.4, height: thumbHeight)
        .overlay(shape.strokeBorder(console ? Color.clear : Color.primary.opacity(0.1)))
        .accessibilityLabel(has ? (character ? "Character image" : "Logo image")
                                : (character ? "No character image" : "No logo image"))
    }

    @ViewBuilder private func imageButtons(_ has: Bool) -> some View {
        InspectorSmallButton(title: has ? "Replace…" : "Choose Image…") { choosing = true }
            .help(character ? "Choose a character image (PNG with transparency works best, or JPEG, HEIC, SVG, PDF)"
                            : "Choose a logo image (PNG with transparency works best, or JPEG, HEIC, SVG, PDF)")
        if has {
            InspectorSmallButton(title: "Remove") { effect.logoFile = nil }
                .help(character ? "Remove the image (the penguin plays until you choose another)"
                                : "Remove the image (the DotStudio mark bounces until you choose another)")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .modifier(InspectorNote())
            .wrapping()
            .padding(.vertical, console ? Space.xxs + 1 : 0)
    }

    /// The chosen image, small, off the main thread.
    private func loadThumb() async {
        guard let name = effect.logoFile,
              let url = BounceLogo.fileURL(name, mediaDir: model.store.mediaDir) else { thumb = nil; return }
        let img = await Task.detached(priority: .userInitiated) { () -> NSImage? in
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 256] as CFDictionary)
            else { return NSImage(contentsOf: url) }
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }.value
        if effect.logoFile == name { thumb = img }
    }
}
