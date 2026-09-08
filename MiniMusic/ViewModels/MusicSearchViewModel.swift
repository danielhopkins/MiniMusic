import MusicKit
import SwiftUI
import Observation

@Observable final class MusicSearchViewModel {

    // MARK: - State

    var searchQuery = "" {
        didSet { debounceSearch() }
    }
    private(set) var songs: MusicItemCollection<Song> = []
    private(set) var albums: MusicItemCollection<Album> = []
    private(set) var artists: MusicItemCollection<Artist> = []
    private(set) var playlists: MusicItemCollection<Playlist> = []
    private(set) var stations: MusicItemCollection<Station> = []
    private(set) var librarySongs: MusicItemCollection<Song> = []
    private(set) var libraryAlbums: MusicItemCollection<Album> = []
    private(set) var libraryArtists: MusicItemCollection<Artist> = []
    private(set) var libraryPlaylists: MusicItemCollection<Playlist> = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?

    /// Categories the current search is scoped to; empty means "everything",
    /// which triggers per-category result capping in `allResults`.
    private(set) var activeCategories: [SearchCategory] = []

    /// True when the on-device model shaped the current results, so the UI can
    /// show a subtle Apple Intelligence indicator.
    private(set) var usedIntelligence = false

    /// Mood/vibe the current search asked for; drives result over-fetching and
    /// the model re-rank pass. Empty for ordinary searches.
    private var activeDescriptor = ""

    /// Catalogue/opus reference parsed from the query ("Op. 28 No. 24"), used
    /// to float exact catalogue matches above Apple's fuzzy lexical ranking.
    /// Empty when the query names no catalogue reference.
    private var activeSongReference = ""

    /// Artist facet of the current search, kept for catalogue work resolution.
    private var activeArtist = ""

    /// How the current query was read and routed. The deterministic reading is
    /// held alongside the final one so a report shows what the model changed,
    /// which is usually where a bad result starts.
    private var activeInterpretation: SearchInterpretation?

    /// Phase timings of the most recent completed search.
    private(set) var lastTimings: SearchHistoryEntry.Timings?

    /// Log of executed searches and what they returned. Owned here (and exposed
    /// so it can be injected into the environment) since every search flows
    /// through this view model.
    let history = SearchHistoryStore()

    /// Composer names for song results, keyed by song ID `rawValue`. Catalog and
    /// library searches don't hydrate `composerName`, so classical rows would
    /// show only the performer without this. Populated by `refreshComposers()`.
    private(set) var composers: [String: String] = [:]

    /// The resolved composer for a search result, or `nil` when it isn't a song
    /// or its composer hasn't been fetched (e.g. a non-classical track).
    func composer(for item: SearchResultItem) -> String? {
        switch item {
        case .catalogSong(let s), .librarySong(let s): return composers[s.id.rawValue]
        default: return nil
        }
    }

    var isEmpty: Bool {
        songs.isEmpty && albums.isEmpty && artists.isEmpty && playlists.isEmpty
            && stations.isEmpty
            && librarySongs.isEmpty && libraryAlbums.isEmpty && libraryArtists.isEmpty
            && libraryPlaylists.isEmpty
    }

    var allResults: [SearchResultItem] {
        // A broad, unscoped search shows every category, so cap each one to keep
        // the list scannable. A scoped search ("piano playlist") shows all of the
        // one kind it fetched.
        let cap = activeCategories.isEmpty ? 3 : Int.max

        let libSongs = Array(librarySongs.prefix(cap))
        let libAlbums = Array(libraryAlbums.prefix(cap))
        let libArtists = Array(libraryArtists.prefix(cap))
        let libPlaylists = Array(libraryPlaylists.prefix(cap))

        let librarySongKeys = Set(libSongs.map { "\($0.title)\n\($0.artistName)" })
        let libraryAlbumKeys = Set(libAlbums.map { "\($0.title)\n\($0.artistName)" })
        let libraryArtistKeys = Set(libArtists.map { $0.name })
        let libraryPlaylistKeys = Set(libPlaylists.map { $0.name })

        let catSongs = songs.filter { !librarySongKeys.contains("\($0.title)\n\($0.artistName)") }
            .prefix(cap)
        let catAlbums = albums.filter { !libraryAlbumKeys.contains("\($0.title)\n\($0.artistName)") }
            .prefix(cap)
        let catArtists = artists.filter { !libraryArtistKeys.contains($0.name) }.prefix(cap)
        let catPlaylists = playlists.filter { !libraryPlaylistKeys.contains($0.name) }.prefix(cap)

        // Stations lead only when they're what was asked for. Now that genre
        // stations count, a plain "brahms" also matches "Brahms Station" — a
        // reasonable thing to offer, but not ahead of the actual music.
        let stationItems = stations.prefix(cap).map { SearchResultItem.catalogStation($0) }

        var items: [SearchResultItem] = []
        if activeCategories == [.station] { items += stationItems }
        items += libSongs.map { .librarySong($0) }
        items += libAlbums.map { .libraryAlbum($0) }
        items += libArtists.map { .libraryArtist($0) }
        items += libPlaylists.map { .libraryPlaylist($0) }
        items += catSongs.map { .catalogSong($0) }
        items += catAlbums.map { .catalogAlbum($0) }
        items += catArtists.map { .catalogArtist($0) }
        items += catPlaylists.map { .catalogPlaylist($0) }
        if activeCategories != [.station] { items += stationItems }
        return items
    }

    // MARK: - Private

    private var searchTask: Task<Void, Never>?
    private var debounceTask: Task<Void, Never>?
    private var composerTask: Task<Void, Never>?
    /// Song IDs already looked up for a composer (found or not), so results
    /// without one aren't re-fetched every time the song list changes.
    private var composerAttempted: Set<String> = []
    private let intentParser = SearchIntentParser()
    /// Phase accounting for the search currently running; replaced per search.
    private var searchClock = SearchClock()

    /// Runs `body`, attributing its wall time to `phase`. The clock is captured
    /// before awaiting, so a request that outlives its search records against
    /// the search that started it rather than the one that replaced it.
    /// `body` is explicitly `@MainActor`: the default isolation applies to
    /// declarations, not to function types, so an unannotated closure would be
    /// nonisolated and the request it captures would cross isolation to reach it.
    private func timed<T>(
        _ phase: SearchClock.Phase,
        _ body: @MainActor () async throws -> T
    ) async rethrows -> T {
        let clock = searchClock
        clock.begin(phase)
        defer { clock.end(phase) }
        return try await body()
    }

    // MARK: - Prewarm

    /// Warms the on-device intent model so the first smart search isn't cold.
    func prewarm() {
        intentParser.prewarm()
    }

    // MARK: - Debounce

    private func debounceSearch() {
        debounceTask?.cancel()
        searchTask?.cancel()
        let query = searchQuery
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.isEmpty {
            clearResults()
            return
        }

        debounceTask = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            performSearch(query: query)
        }
    }

    // MARK: - Search

    private func performSearch(query: String) {
        searchTask?.cancel()

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            clearResults()
            return
        }

        searchTask = Task {
            isLoading = true
            errorMessage = nil

            // Phase timings are recorded into history. The model, the network
            // and our own work fail slow in different ways, and only the split
            // says which one is at fault. One clock per search: a superseded
            // search keeps its own, so a late request can't bill the search
            // that replaced it.
            let clock = SearchClock()
            searchClock = clock

            // Resolve facets: an instant deterministic parse, refined into
            // structured facets by the on-device model when it's available and
            // its reading survives the guards in `SearchFacets.resolve`.
            let deterministic = SearchFacets(deterministicallyParsing: trimmed)
            let intent = await timed(.model) { await intentParser.parse(trimmed) }
            let (facets, refinedByModel) = SearchFacets.resolve(
                query: trimmed, modelFacets: intent?.facets)

            guard !Task.isCancelled else { return }

            // Let the planner choose *how* to search from the facets.
            let strategy = SearchPlanner.plan(facets)
            usedIntelligence = refinedByModel
            activeDescriptor = facets.descriptor
            // A catalogue reference ("Op. 28 No. 24") can be ranked
            // deterministically once results arrive. Extract it from the song
            // facet, falling back to the raw query so ranking doesn't depend on
            // where the model chose to put (or drop) the reference.
            activeSongReference = CatalogueReference.extract(from: facets.song)
                ?? CatalogueReference.extract(from: trimmed) ?? ""
            activeArtist = facets.artist
            // Assembled after the reference is extracted, or it would carry the
            // previous search's.
            activeInterpretation = SearchInterpretation(
                deterministicFacets: deterministic,
                facets: facets,
                strategy: .init(strategy),
                catalogueReference: activeSongReference
            )
            // Resolved-item strategies (album tracks, artist top songs) return a
            // single full list of songs, so disable the per-category cap.
            switch strategy {
            case .albumTracks, .artistTopSongs: activeCategories = [.song]
            case .artistAlbums: activeCategories = [.album]
            case .text(_, let categories): activeCategories = categories
            }

            await execute(strategy)

            if !Task.isCancelled {
                isLoading = false
                recordHistory(
                    query: trimmed,
                    timings: SearchHistoryEntry.Timings(
                        model: clock.duration(.model),
                        network: clock.duration(.network),
                        total: clock.total
                    )
                )
                refreshComposers()
            }
        }
    }

    /// Resolves composers for the current song results in one batched pass,
    /// mirroring the queue. Songs that already carry a composer are used
    /// directly; the rest are fetched by ID via `ComposerResolver`. Each ID is
    /// looked up only once, so non-classical results aren't re-fetched as the
    /// list changes.
    private func refreshComposers() {
        var resolved = composers
        var missing: [String] = []
        for song in Array(songs) + Array(librarySongs) {
            let key = song.id.rawValue
            if resolved[key] != nil || composerAttempted.contains(key) { continue }
            if let name = song.composerName, !name.isEmpty {
                resolved[key] = name
                composerAttempted.insert(key)
            } else {
                missing.append(key)
            }
        }
        if resolved.count != composers.count { composers = resolved }
        guard !missing.isEmpty else { return }

        composerTask?.cancel()
        composerTask = Task { [weak self] in
            let fetched = await ComposerResolver.fetchSongs(for: missing)
            guard !Task.isCancelled, let self else { return }
            var found: [String: String] = [:]
            for song in fetched {
                // Mark every fetched ID attempted so tracks with no composer
                // aren't looked up again; IDs the request couldn't resolve stay
                // eligible for a later retry.
                self.composerAttempted.insert(song.id.rawValue)
                if let name = song.composerName, !name.isEmpty {
                    found[song.id.rawValue] = name
                }
            }
            guard !found.isEmpty else { return }
            self.composers.merge(found) { _, new in new }
        }
    }

    /// Logs the just-completed search and its result summary. Counts come from
    /// the raw collections (not the capped `allResults`) so history reflects
    /// everything the search actually returned.
    private func recordHistory(query: String, timings: SearchHistoryEntry.Timings) {
        lastTimings = timings
        history.record(
            query: query,
            usedIntelligence: usedIntelligence,
            counts: currentCounts,
            results: resultGroups(limit: Self.historyResultsPerGroup),
            timings: timings,
            interpretation: activeInterpretation
        )
    }

    /// How many results per group history keeps. A sample, not the whole set:
    /// the log holds 200 searches in UserDefaults and is rewritten after every
    /// one, so an uncapped list would grow the blob by an order of magnitude.
    /// A live report (the `{ }` button) keeps everything.
    private static let historyResultsPerGroup = 10

    /// Per-category result counts, taken from the raw collections rather than
    /// the capped `allResults` so they reflect everything the search returned.
    private var currentCounts: SearchHistoryEntry.ResultCounts {
        SearchHistoryEntry.ResultCounts(
            librarySongs: librarySongs.count,
            libraryAlbums: libraryAlbums.count,
            libraryArtists: libraryArtists.count,
            libraryPlaylists: libraryPlaylists.count,
            songs: songs.count,
            albums: albums.count,
            artists: artists.count,
            playlists: playlists.count,
            stations: stations.count
        )
    }

    // MARK: - Debugging

    /// The raw results grouped by kind, mirroring `currentCounts`. Built from
    /// the collections themselves rather than `allResults`, which is capped for
    /// display and would hide most of what a search returned. `limit` caps each
    /// group; nil keeps everything.
    private func resultGroups(limit: Int? = nil) -> SearchResultGroups {
        func capped<Item>(_ items: MusicItemCollection<Item>) -> [Item] {
            guard let limit else { return Array(items) }
            return Array(items.prefix(limit))
        }
        func songItem(_ song: Song) -> SearchResultGroups.Item {
            .init(
                id: song.id.rawValue,
                title: song.title,
                subtitle: song.artistName,
                composer: song.composerName ?? composers[song.id.rawValue],
                url: song.url?.absoluteString
            )
        }
        func albumItem(_ album: Album) -> SearchResultGroups.Item {
            .init(id: album.id.rawValue, title: album.title, subtitle: album.artistName,
                  url: album.url?.absoluteString)
        }
        func artistItem(_ artist: Artist) -> SearchResultGroups.Item {
            .init(id: artist.id.rawValue, title: artist.name, subtitle: "",
                  url: artist.url?.absoluteString)
        }
        func playlistItem(_ playlist: Playlist) -> SearchResultGroups.Item {
            .init(id: playlist.id.rawValue, title: playlist.name,
                  subtitle: playlist.curatorName ?? "", url: playlist.url?.absoluteString)
        }
        func stationItem(_ station: Station) -> SearchResultGroups.Item {
            .init(id: station.id.rawValue, title: station.name,
                  subtitle: station.stationProviderName ?? "", url: station.url?.absoluteString)
        }

        return SearchResultGroups(
            librarySongs: capped(librarySongs).map(songItem),
            libraryAlbums: capped(libraryAlbums).map(albumItem),
            libraryArtists: capped(libraryArtists).map(artistItem),
            libraryPlaylists: capped(libraryPlaylists).map(playlistItem),
            songs: capped(songs).map(songItem),
            albums: capped(albums).map(albumItem),
            artists: capped(artists).map(artistItem),
            playlists: capped(playlists).map(playlistItem),
            stations: capped(stations).map(stationItem)
        )
    }

    /// Everything known about the search behind the current results: the query,
    /// both readings of it, the strategy it routed to, the phase timings, and
    /// every result in display order. `selected` marks the row the report was
    /// taken from — the one that looked wrong.
    func debugReport(selected: SearchResultItem? = nil) -> SearchDebugReport {
        let onScreen = allResults
        let displayed = onScreen.enumerated().map { index, item in
            SearchDebugReport.Result(
                index: index,
                section: item.sectionName,
                title: item.title,
                subtitle: item.subtitle,
                composer: composer(for: item),
                id: item.id,
                isLibrary: item.isLibrary
            )
        }
        let selectedResult = selected.flatMap { item in
            displayed.first { $0.id == item.id }
        }
        return SearchDebugReport(
            capturedAt: Date(),
            app: .init(),
            query: .init(
                raw: searchQuery,
                usedIntelligence: usedIntelligence,
                interpretation: activeInterpretation
            ),
            timings: lastTimings.map(SearchDebugReport.Timings.init),
            counts: currentCounts,
            selected: selectedResult,
            results: resultGroups(),
            displayed: displayed
        )
    }

    // MARK: - Strategy execution

    private func execute(_ strategy: SearchStrategy) async {
        switch strategy {
        case .albumTracks(let album, let artist):
            await performAlbumTrackSearch(album: album, artist: artist)
        case .artistTopSongs(let artist):
            await performArtistTopSongsSearch(artist: artist)
        case .artistAlbums(let artist):
            await performArtistAlbumsSearch(artist: artist)
        case .text(let term, let categories):
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await self.performLibrarySearch(term: term, categories: categories) }
                group.addTask { await self.performCatalogSearch(term: term, categories: categories) }
            }
            // Apple's lexical search is fuzzy about catalogue numbers — a term
            // like "Chopin Op. 28 No. 24" often doesn't return the piece at
            // all. Resolve the work's album (titled at the work level, e.g.
            // "24 Préludes, Op. 28") to fetch the exact tracks, then float
            // titles containing the reference to the top.
            if !activeSongReference.isEmpty {
                await surfaceCatalogueWork(
                    activeSongReference, artist: activeArtist, term: term,
                    categories: categories)
                boostCatalogueMatches(activeSongReference)
            }
            // The lexical search ignores mood words, so re-rank by the vibe.
            if !activeDescriptor.isEmpty {
                await rerankByVibe(activeDescriptor, query: term)
            }
        }
    }

    /// Surfaces the work a catalogue reference names by resolving its album —
    /// Apple catalogues works as albums titled with the work-level number.
    /// The album itself is prepended to the album results, and the tracks whose
    /// titles carry the full reference to the song results, each only when that
    /// kind is in scope. Best-effort: any miss leaves the results untouched.
    private func surfaceCatalogueWork(
        _ reference: String, artist: String, term: String, categories: [SearchCategory]
    ) async {
        let work = CatalogueReference.workLevel(reference)
        let searchTerm = artist.isEmpty ? term : "\(artist) \(work)"
        do {
            let response = try await timed(.network) {
                var request = MusicCatalogSearchRequest(term: searchTerm, types: [Album.self])
                request.limit = 10
                return try await request.response()
            }
            guard !Task.isCancelled else { return }

            let candidates = CatalogueReference.ranked(
                Array(response.albums), reference: work, title: \.title)
            guard let album = candidates.first,
                  CatalogueReference.matchTier(title: album.title, reference: work) > 0
            else { return }

            // An album search for the work is asking for exactly this record,
            // and Apple's lexical search does not reliably return it: "brahms
            // op 118 album" came back with no albums at all.
            if categories.isEmpty || categories.contains(.album) {
                albums = MusicItemCollection([album] + albums.filter { $0.id != album.id })
            }
            guard categories.isEmpty || categories.contains(.song) else { return }

            let detailed = try await timed(.network) { try await album.with([.tracks]) }
            guard !Task.isCancelled else { return }

            // The album is the work, so its tracks only have to supply the
            // movement — they routinely don't repeat the opus, and Apple writes
            // the number as a bare ordinal as often as "No. 24".
            let exact = (detailed.tracks ?? []).compactMap { track -> Song? in
                guard case .song(let song) = track,
                      CatalogueReference.isMovement(title: song.title, of: reference)
                else { return nil }
                return song
            }
            guard !exact.isEmpty else { return }

            let ids = Set(exact.map(\.id))
            songs = MusicItemCollection(exact + songs.filter { !ids.contains($0.id) })
        } catch {
            // Best-effort enrichment; the primary results stand on any failure.
        }
    }

    /// Reorders song and album results so titles containing the catalogue
    /// reference come first (library and catalog alike), keeping Apple's order
    /// within each match tier.
    private func boostCatalogueMatches(_ reference: String) {
        songs = MusicItemCollection(
            CatalogueReference.ranked(Array(songs), reference: reference, title: \.title))
        librarySongs = MusicItemCollection(
            CatalogueReference.ranked(Array(librarySongs), reference: reference, title: \.title))
        albums = MusicItemCollection(
            CatalogueReference.ranked(Array(albums), reference: reference, title: \.title))
        libraryAlbums = MusicItemCollection(
            CatalogueReference.ranked(Array(libraryAlbums), reference: reference, title: \.title))
    }

    /// Reorders catalog playlists and songs to match a requested vibe the text
    /// search couldn't honor, dropping clear mismatches. Leaves results untouched
    /// if the model declines or fails.
    private func rerankByVibe(_ vibe: String, query: String) async {
        let playlistArray = Array(playlists)
        let keptPlaylists = await timed(.model) {
            await intentParser.rerank(
                candidates: playlistArray.map { "\($0.name) — \($0.curatorName ?? "Apple Music")" },
                vibe: vibe, query: query
            )
        }
        if let keptPlaylists {
            guard !Task.isCancelled else { return }
            playlists = MusicItemCollection(keptPlaylists.map { playlistArray[$0] })
        }

        let songArray = Array(songs)
        let keptSongs = await timed(.model) {
            await intentParser.rerank(
                candidates: songArray.map { "\($0.title) — \($0.artistName)" },
                vibe: vibe, query: query
            )
        }
        if let keptSongs {
            guard !Task.isCancelled else { return }
            songs = MusicItemCollection(keptSongs.map { songArray[$0] })
        }
    }

    /// Resolves an album and lists its songs. Falls back to showing the matched
    /// albums themselves if tracks can't be loaded.
    private func performAlbumTrackSearch(album: String, artist: String) async {
        resetCollections()
        do {
            let term = artist.isEmpty ? album : "\(album) \(artist)"
            let response = try await timed(.network) {
                var request = MusicCatalogSearchRequest(term: term, types: [Album.self])
                request.limit = 10
                return try await request.response()
            }
            guard !Task.isCancelled else { return }

            guard let matched = bestAlbum(in: response.albums, artist: artist) else {
                albums = response.albums
                return
            }

            let detailed = try await timed(.network) { try await matched.with([.tracks]) }
            guard !Task.isCancelled else { return }

            let albumSongs = (detailed.tracks ?? []).compactMap { track -> Song? in
                if case .song(let song) = track { return song }
                return nil
            }
            songs = MusicItemCollection(albumSongs)
        } catch is CancellationError {
            // Ignored — superseded by a newer query.
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    /// Resolves an artist and lists their top songs. Falls back to showing the
    /// matched artists themselves if top songs can't be loaded.
    private func performArtistTopSongsSearch(artist: String) async {
        resetCollections()
        do {
            let response = try await timed(.network) {
                var request = MusicCatalogSearchRequest(term: artist, types: [Artist.self])
                request.limit = 5
                return try await request.response()
            }
            guard !Task.isCancelled else { return }

            guard let matched = response.artists.first else {
                artists = response.artists
                return
            }

            let detailed = try await timed(.network) { try await matched.with([.topSongs]) }
            guard !Task.isCancelled else { return }
            songs = detailed.topSongs ?? []
        } catch is CancellationError {
            // Ignored — superseded by a newer query.
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    /// Resolves an artist and lists their albums (discography). Falls back to
    /// showing the matched artists themselves if albums can't be loaded.
    private func performArtistAlbumsSearch(artist: String) async {
        resetCollections()
        do {
            let response = try await timed(.network) {
                var request = MusicCatalogSearchRequest(term: artist, types: [Artist.self])
                request.limit = 5
                return try await request.response()
            }
            guard !Task.isCancelled else { return }

            guard let matched = response.artists.first else {
                artists = response.artists
                return
            }

            let detailed = try await timed(.network) { try await matched.with([.albums]) }
            guard !Task.isCancelled else { return }
            albums = detailed.albums ?? []
        } catch is CancellationError {
            // Ignored — superseded by a newer query.
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    /// Picks the album best matching the requested artist, falling back to the
    /// first result when no artist was named or none matches.
    private func bestAlbum(in albums: MusicItemCollection<Album>, artist: String) -> Album? {
        guard !artist.isEmpty else { return albums.first }
        let match = albums.first { $0.artistName.localizedCaseInsensitiveContains(artist) }
        return match ?? albums.first
    }

    private func performLibrarySearch(term: String, categories: [SearchCategory]) async {
        let wanted = categories.isEmpty ? Set(SearchCategory.allCases) : Set(categories)
        // A scoped search shows only one kind, so it can afford a deeper list.
        let limit = categories.isEmpty ? 5 : 15
        do {
            if wanted.contains(.song) {
                var request = MusicLibrarySearchRequest(term: term, types: [Song.self])
                request.limit = limit
                let response = try await timed(.network) { try await request.response() }
                guard !Task.isCancelled else { return }
                librarySongs = response.songs
            } else {
                librarySongs = []
            }

            if wanted.contains(.album) {
                var request = MusicLibrarySearchRequest(term: term, types: [Album.self])
                request.limit = limit
                let response = try await timed(.network) { try await request.response() }
                guard !Task.isCancelled else { return }
                libraryAlbums = response.albums
            } else {
                libraryAlbums = []
            }

            if wanted.contains(.artist) {
                var request = MusicLibrarySearchRequest(term: term, types: [Artist.self])
                request.limit = limit
                let response = try await timed(.network) { try await request.response() }
                guard !Task.isCancelled else { return }
                libraryArtists = response.artists
            } else {
                libraryArtists = []
            }

            if wanted.contains(.playlist) {
                var request = MusicLibrarySearchRequest(term: term, types: [Playlist.self])
                request.limit = limit
                let response = try await timed(.network) { try await request.response() }
                guard !Task.isCancelled else { return }
                libraryPlaylists = response.playlists
            } else {
                libraryPlaylists = []
            }
        } catch is CancellationError {
            // Ignored
        } catch {
            guard !Task.isCancelled else { return }
            // Library search errors are non-fatal; catalog results still show
        }
    }

    private func performCatalogSearch(term: String, categories: [SearchCategory]) async {
        let wanted = categories.isEmpty ? Set(SearchCategory.allCases) : Set(categories)
        // Over-fetch when re-ranking by a vibe, so the model has candidates to
        // pick the best matches from even on a broad search.
        let limit = categories.isEmpty ? (activeDescriptor.isEmpty ? 6 : 25) : 25

        var types: [any MusicCatalogSearchable.Type] = []
        if wanted.contains(.song) { types.append(Song.self) }
        if wanted.contains(.album) { types.append(Album.self) }
        if wanted.contains(.artist) { types.append(Artist.self) }
        if wanted.contains(.playlist) { types.append(Playlist.self) }
        if wanted.contains(.station) { types.append(Station.self) }

        do {
            let response = try await timed(.network) {
                var request = MusicCatalogSearchRequest(term: term, types: types)
                request.limit = limit
                return try await request.response()
            }

            guard !Task.isCancelled else { return }

            // Types not requested simply come back empty in the response.
            songs = response.songs
            albums = response.albums
            artists = response.artists
            playlists = response.playlists
            stations = Self.matchingStations(response.stations, matching: term,
                                             scopedToStations: wanted == [.station])
        } catch is CancellationError {
            // Ignored — search was superseded by a newer query.
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    /// Narrows station results to those whose name actually answers the query.
    ///
    /// This gate is the only thing standing between a query and a wrong station,
    /// because an unmatched name doesn't come back empty: searching "z100"
    /// returns twenty unrelated stations by fuzzy fallback. `StationNameMatch`
    /// holds the rules, including the partial match a station-scoped query falls
    /// back to.
    ///
    /// Deliberately *not* filtered on `isLive`. Apple's catalog holds both live
    /// broadcasts (its own stations and NPR members) and algorithmic genre
    /// stations like "Classical Station" or "Bach Station", and both are things
    /// worth finding. The name check alone is what keeps the junk out.
    private static func matchingStations(
        _ stations: MusicItemCollection<Station>, matching term: String,
        scopedToStations: Bool
    ) -> MusicItemCollection<Station> {
        let stations = Array(stations)
        let kept = StationNameMatch.keptIndices(
            names: stations.map(\.name), term: term, scopedToStations: scopedToStations
        )
        return MusicItemCollection(kept.map { stations[$0] })
    }

    /// Zeroes every result collection without touching loading/error/intent
    /// state — used between strategies within a single search.
    private func resetCollections() {
        songs = []
        albums = []
        artists = []
        playlists = []
        stations = []
        librarySongs = []
        libraryAlbums = []
        libraryArtists = []
        libraryPlaylists = []
    }

    func clearResults() {
        resetCollections()
        activeCategories = []
        activeDescriptor = ""
        usedIntelligence = false
        isLoading = false
        errorMessage = nil
    }
}
