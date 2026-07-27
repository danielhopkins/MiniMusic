import Foundation
import Observation

/// One recorded search: the query the user ran, when it ran, and a summary of
/// what came back. Persisted so history survives relaunches. Result items
/// themselves aren't serializable, so we store per-category counts plus a short
/// list of the top result labels rather than the `Song`/`Album` objects.
struct SearchHistoryEntry: Codable, Identifiable {
    let id: UUID
    var date: Date
    var query: String
    /// Whether the on-device model shaped these results.
    var usedIntelligence: Bool
    var counts: ResultCounts
    /// "Title — Subtitle" for the first few displayed results, for a readable
    /// at-a-glance sense of what the search returned.
    var topResults: [String]
    /// How long the search took. Optional so entries saved before timings were
    /// recorded still decode.
    var timings: Timings?

    var resultCount: Int { counts.total }

    /// How long a search took, split into the two phases that behave very
    /// differently: the on-device intent parse (variable, occasionally slow,
    /// zero when the model is unavailable) and the MusicKit round-trip.
    /// `total` spans the whole search including the planning between them, so
    /// it's always ≥ `intent + search`.
    struct Timings: Codable {
        var intent: TimeInterval
        var search: TimeInterval
        var total: TimeInterval

        init(intent: Duration, search: Duration, total: Duration) {
            self.intent = intent.seconds
            self.search = search.seconds
            self.total = total.seconds
        }
    }

    struct ResultCounts: Codable {
        var librarySongs = 0
        var libraryAlbums = 0
        var libraryArtists = 0
        var libraryPlaylists = 0
        var songs = 0
        var albums = 0
        var artists = 0
        var playlists = 0
        var stations = 0

        var total: Int {
            librarySongs + libraryAlbums + libraryArtists + libraryPlaylists
                + songs + albums + artists + playlists + stations
        }

        init(
            librarySongs: Int = 0, libraryAlbums: Int = 0, libraryArtists: Int = 0,
            libraryPlaylists: Int = 0, songs: Int = 0, albums: Int = 0,
            artists: Int = 0, playlists: Int = 0, stations: Int = 0
        ) {
            self.librarySongs = librarySongs
            self.libraryAlbums = libraryAlbums
            self.libraryArtists = libraryArtists
            self.libraryPlaylists = libraryPlaylists
            self.songs = songs
            self.albums = albums
            self.artists = artists
            self.playlists = playlists
            self.stations = stations
        }

        /// Every count is optional on the way in, defaulting to zero. A property
        /// default alone doesn't do this — synthesized decoding still demands the
        /// key — so adding a category (as `stations` once was) would throw, and
        /// `load()` treats a throw as "no history" and drops the whole log.
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            func count(_ key: CodingKeys) throws -> Int {
                try container.decodeIfPresent(Int.self, forKey: key) ?? 0
            }
            librarySongs = try count(.librarySongs)
            libraryAlbums = try count(.libraryAlbums)
            libraryArtists = try count(.libraryArtists)
            libraryPlaylists = try count(.libraryPlaylists)
            songs = try count(.songs)
            albums = try count(.albums)
            artists = try count(.artists)
            playlists = try count(.playlists)
            stations = try count(.stations)
        }
    }
}

/// Observable, UserDefaults-backed log of executed searches, newest first.
///
/// Searches run on a debounce as the user types, so a single intent produces a
/// burst of incremental queries ("b" → "be" → "bea" → "beat"). To keep the log
/// meaningful, a new entry that's a typing continuation of the most recent one
/// (a prefix in either direction, within a short window) replaces it rather than
/// appending — collapsing the burst down to the query the user settled on.
@Observable final class SearchHistoryStore {
    private(set) var entries: [SearchHistoryEntry]

    private static let key = "MiniMusic.searchHistory"
    private static let maxEntries = 200
    private static let coalesceWindow: TimeInterval = 12

    init() {
        entries = Self.load()
    }

    func record(
        query: String,
        usedIntelligence: Bool,
        counts: SearchHistoryEntry.ResultCounts,
        topResults: [String],
        timings: SearchHistoryEntry.Timings? = nil
    ) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let entry = SearchHistoryEntry(
            id: UUID(),
            date: Date(),
            query: trimmed,
            usedIntelligence: usedIntelligence,
            counts: counts,
            topResults: topResults,
            timings: timings
        )

        if let last = entries.first,
           entry.date.timeIntervalSince(last.date) < Self.coalesceWindow,
           Self.isTypingContinuation(from: last.query, to: trimmed) {
            entries[0] = entry
        } else {
            entries.insert(entry, at: 0)
        }

        if entries.count > Self.maxEntries {
            entries.removeLast(entries.count - Self.maxEntries)
        }
        save()
    }

    func clear() {
        entries = []
        UserDefaults.standard.removeObject(forKey: Self.key)
    }

    // MARK: - Private

    /// True when `new` looks like continued typing of `old`: one is a
    /// case-insensitive prefix of the other and they aren't identical.
    private static func isTypingContinuation(from old: String, to new: String) -> Bool {
        guard old != new else { return true }
        let a = old.lowercased()
        let b = new.lowercased()
        return a.hasPrefix(b) || b.hasPrefix(a)
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        UserDefaults.standard.set(data, forKey: Self.key)
    }

    private static func load() -> [SearchHistoryEntry] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([SearchHistoryEntry].self, from: data)
        else { return [] }
        return decoded
    }
}

private extension Duration {
    /// Seconds as a `TimeInterval`, for storage and display.
    var seconds: TimeInterval {
        let parts = components
        return TimeInterval(parts.seconds) + TimeInterval(parts.attoseconds) * 1e-18
    }
}
