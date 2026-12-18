//  LyricsSample.swift — the song Settings › Music shows the lyrics styles with: a real one, its
//  first lines and its cover, looked up like any song that's playing (LRCLIB, Apple's catalog) the
//  first time the styles are on screen, then read from the same caches. Nothing of it ships in the
//  app. Until it's here, and offline, the styles show our own verse (LyricsDemo).
//
//    DOTSTUDIO_LYRICS_SAMPLE=1    look it up in an offscreen run too (renders show the verse)

import SwiftUI

@MainActor
final class LyricsSample: ObservableObject {
    static let shared = LyricsSample()

    static let title = "No One Noticed", artist = "The Marías", album = "Submarine"
    private static let duration = 236.9, storeTrackID = "1733731157", storeAlbumID = "1733730985"
    /// How much of it plays before it starts over: about this long, and lines enough for the
    /// styles that pile them up.
    private static let seconds = 34.0, lines = 8

    @Published private(set) var song = LyricsSong.verse
    private var task: Task<Void, Never>?

    /// Both or neither: our verse under someone's cover would be nobody's song.
    func load() {
        guard task == nil, song == .verse else { return }
        guard !Appearance.isHeadlessRun || ProcessInfo.processInfo.environment["DOTSTUDIO_LYRICS_SAMPLE"] == "1" else { return }
        task = Task {
            defer { task = nil }          // (not found: asked again the next time the styles show)
            let store = SharedStore(role: .app)
            let words = MusicLyricsResolver(cacheDir: MusicMonitor.defaultLyricsDir(store: store))
            let covers = MusicArtworkResolver(cacheDir: MusicMonitor.defaultCacheDir(store: store)) { _ in nil }
            async let found = words.resolve(MusicLyricsRequest(title: Self.title, artist: Self.artist, album: Self.album, duration: Self.duration))
            async let cover = covers.resolve(MusicArtRequest(
                source: .music, trackKey: "lyrics-sample", title: Self.title, artist: Self.artist, album: Self.album,
                storeTrackID: Self.storeTrackID, storeAlbumID: Self.storeAlbumID))
            let (w, c) = await (found, cover)
            await words.invalidate()
            await covers.invalidate()
            guard case .found(let lyrics) = w, let art = c.result, let image = art.image,
                  let s = Self.excerpt(lyrics.track, artwork: image, palette: art.palette) else { return }
            song = s
        }
    }

    /// The song's opening, on its own clock from its first word.
    static func excerpt(_ track: LyricsTrack, artwork: CGImage, palette: [RGBA]) -> LyricsSong? {
        guard let first = track.lines.first else { return nil }
        let lead = 0.6, shift = lead - first.start
        let kept = track.lines.enumerated().prefix { $0.offset < lines || $0.element.start - first.start < seconds }
            .map { $0.element }
        var t = track
        t.lines = kept.map { l in
            var l = l
            l.start += shift; l.end += shift
            l.words = l.words.map { w in var w = w; w.start += shift; w.end += shift; return w }
            return l
        }
        guard let end = t.lines.last?.end else { return nil }
        return LyricsSong(track: t,
                          state: MusicState(title: title, artist: artist, position: 0, positionAt: 0, isPlaying: true, palette: palette),
                          artwork: artwork, isVerse: true, length: end + 1)
    }
}
