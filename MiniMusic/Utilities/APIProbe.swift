#if DEBUG
import Foundation
import MediaPlayer
import MusicKit

/// Debug-only harness that asks the Apple Music API what it will actually give
/// this app, for features MusicKit doesn't wrap with a typed API: lyrics and
/// classical listening notes.
///
/// The answer depends on the *credentials*, not the URL — a developer token
/// minted for a third-party app is scoped differently from Apple's own — so
/// speculation is worthless here and only a real request with `MusicDataRequest`
/// (which attaches this app's developer + user tokens) settles it.
///
///   ~/…/Debug/MiniMusic.app/Contents/MacOS/MiniMusic --api-probe
enum APIProbe {

    static var requested: Bool {
        ProcessInfo.processInfo.arguments.contains("--api-probe")
    }

    private static let reportPath = NSTemporaryDirectory() + "minimusic-api-probe.txt"

    static func run() async {
        var report = ""
        func emit(_ line: String) {
            print(line)
            report += line + "\n"
        }

        let status = await MusicAuthorization.request()
        emit("authorization: \(status)")

        let storefront = (try? await MusicDataRequest.currentCountryCode) ?? "us"
        emit("storefront: \(storefront)\n")

        // Two subjects: a mainstream song (lyrics are most likely to exist) and a
        // classical recording (the listening-notes question).
        let pop = await firstSong(matching: "Taylor Swift Anti-Hero")
        let classical = await firstSong(matching: "Beethoven Symphony No. 5 Karajan")

        for (label, song) in [("POP", pop), ("CLASSICAL", classical)] {
            guard let song else { emit("── \(label): no song found\n"); continue }
            emit("── \(label): \(song.title) — \(song.artistName)  id=\(song.id.rawValue)")
            emit("   composer: \(song.composerName ?? "—")")
            emit("   work: \(song.workName ?? "—")  movement: \(song.movementName ?? "—")")
            emit("   genres: \(song.genreNames.joined(separator: ", "))")

            await get(emit, "lyrics", "/v1/catalog/\(storefront)/songs/\(song.id.rawValue)/lyrics")
            await get(emit, "syllable-lyrics", "/v1/catalog/\(storefront)/songs/\(song.id.rawValue)/syllable-lyrics")
            await get(emit, "song+extend", "/v1/catalog/\(storefront)/songs/\(song.id.rawValue)?extend=editorialNotes,editorialVideo")
            await get(emit, "song relationships", "/v1/catalog/\(storefront)/songs/\(song.id.rawValue)?include=albums,composers,library")
            emit("")
        }

        // Editorial notes are the only prose Apple exposes. Whether classical
        // albums actually carry them — and how long they are — decides whether
        // "listening notes" can be built from the public catalog at all.
        emit("── EDITORIAL NOTES: classical album coverage")
        let classicalTerms = [
            "Beethoven Symphony No. 5 Karajan", "Bach Goldberg Variations Gould",
            "Mahler Symphony 2 Rattle", "Brahms Violin Concerto Oistrakh",
            "Debussy Preludes Zimerman", "Sibelius Symphony 5 Vanska",
            "Shostakovich Symphony 10 Nelsons", "Mozart Requiem Gardiner",
            "Chopin Nocturnes Rubinstein", "Stravinsky Rite of Spring Boulez",
            "Schubert Winterreise Goerne", "Ravel Bolero Dutoit",
        ]
        var withNotes = 0
        for term in classicalTerms {
            guard let album = await firstAlbum(matching: term) else { emit("   ∅ \(term)"); continue }
            let notes = album.editorialNotes
            let body = notes?.standard ?? notes?.short
            if body != nil { withNotes += 1 }
            emit("   \(body != nil ? "✓" : "✗") \(album.title) — \(album.artistName)")
            if let body { emit("      \(body.prefix(220))") }
        }
        emit("   classical albums with notes: \(withNotes)/\(classicalTerms.count)")

        emit("── EDITORIAL NOTES: composer/artist pages")
        for name in ["Ludwig van Beethoven", "Gustav Mahler", "Herbert von Karajan"] {
            guard let artist = await firstArtist(matching: name) else { emit("   ∅ \(name)"); continue }
            // Search results arrive sparse; artist prose needs an explicit extend.
            await get(emit, "artist \(artist.name)",
                      "/v1/catalog/\(storefront)/artists/\(artist.id.rawValue)?extend=artistBio,bornOrFormed,editorialNotes,origin")
        }

        // Classical-specific surfaces. Apple Music Classical's listening notes
        // may live on a resource type the public catalog doesn't expose.
        if let classical {
            await get(emit, "works endpoint",
                      "/v1/catalog/\(storefront)/works?filter[name]=Symphony No. 5")
            await get(emit, "song works rel",
                      "/v1/catalog/\(storefront)/songs/\(classical.id.rawValue)/works")
        }

        // Who owns the media keys. If MusicKit already publishes Now Playing on
        // this app's behalf, media keys are a wiring problem; if it stays empty
        // during real playback, MiniMusic has to publish it itself.
        let center = MPRemoteCommandCenter.shared()
        let info = MPNowPlayingInfoCenter.default()
        emit("\n── NOW PLAYING (before playback)")
        emit("   play command enabled: \(center.playCommand.isEnabled)")
        emit("   nowPlayingInfo: \(info.nowPlayingInfo?.count.description ?? "nil") keys")
        emit("   playbackState: \(info.playbackState.rawValue)")

        if let pop {
            let player = ApplicationMusicPlayer.shared
            player.queue = [pop]
            try? await player.play()
            try? await Task.sleep(for: .seconds(4))
            emit("── NOW PLAYING (during ApplicationMusicPlayer playback)")
            emit("   player status: \(player.state.playbackStatus)")
            emit("   nowPlayingInfo: \(info.nowPlayingInfo?.count.description ?? "nil") keys")
            emit("   title key: \(info.nowPlayingInfo?[MPMediaItemPropertyTitle] ?? "—")")
            emit("   playbackState: \(info.playbackState.rawValue)")
            player.pause()
        }

        try? report.write(toFile: reportPath, atomically: true, encoding: .utf8)
        exit(0)
    }

    /// Issues a GET through `MusicDataRequest` so this app's real tokens are
    /// attached, and reports the status plus a readable slice of the body.
    private static func get(_ emit: (String) -> Void, _ label: String, _ path: String) async {
        guard let url = URL(string: "https://api.music.apple.com" + path.replacingOccurrences(of: " ", with: "%20")) else {
            emit("   [\(label)] bad URL")
            return
        }
        do {
            let response = try await MusicDataRequest(urlRequest: URLRequest(url: url)).response()
            let body = String(data: response.data, encoding: .utf8) ?? "<binary>"
            emit("   [\(label)] \(response.urlResponse.statusCode) — \(body.count) bytes")
            emit("      \(body.prefix(600))")
        } catch {
            emit("   [\(label)] ERROR: \(error)")
        }
    }

    private static func firstArtist(matching term: String) async -> Artist? {
        var request = MusicCatalogSearchRequest(term: term, types: [Artist.self])
        request.limit = 1
        return try? await request.response().artists.first
    }

    private static func firstAlbum(matching term: String) async -> Album? {
        var request = MusicCatalogSearchRequest(term: term, types: [Album.self])
        request.limit = 1
        return try? await request.response().albums.first
    }

    private static func firstSong(matching term: String) async -> Song? {
        var request = MusicCatalogSearchRequest(term: term, types: [Song.self])
        request.limit = 1
        return try? await request.response().songs.first
    }
}
#endif
