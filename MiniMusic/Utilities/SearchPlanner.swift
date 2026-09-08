import Foundation

/// The framework-free facets a query resolves to. Produced by the on-device
/// model (`SearchIntent.facets`) or, in the fallback path, from the deterministic
/// `SearchQueryParser`. Kept plain so the planner is fully unit-testable.
struct SearchFacets: Equatable, Codable {
    var term: String
    var artist: String
    var album: String
    var song: String
    /// Mood/vibe words ("exciting", "relaxing") that lexical search can't honor;
    /// used to re-rank results after fetching, not to route the search.
    var descriptor: String
    var categories: [SearchCategory]

    nonisolated init(term: String, artist: String = "", album: String = "", song: String = "",
                     descriptor: String = "", categories: [SearchCategory] = []) {
        self.term = term
        self.artist = artist
        self.album = album
        self.song = song
        self.descriptor = descriptor
        self.categories = categories
    }
}

/// How a search should actually be executed, chosen from the facets. This is
/// what makes the search "dynamic": the *shape* of the MusicKit work changes with
/// what the user asked for.
enum SearchStrategy: Equatable {
    /// Resolve an album, then list its tracks (e.g. "songs from the Red album").
    case albumTracks(album: String, artist: String)
    /// Resolve an artist, then list their top songs (e.g. "Taylor Swift songs").
    case artistTopSongs(artist: String)
    /// Resolve an artist, then list their albums (e.g. "albums by Taylor Swift").
    case artistAlbums(artist: String)
    /// Plain free-text search across the requested categories (the default).
    case text(term: String, categories: [SearchCategory])
}

extension SearchFacets {
    /// Facets derived purely from the deterministic keyword parser — the fallback
    /// used when the on-device model is unavailable. Only `term` and `categories`
    /// are populated (no artist/album/song facets), so the planner always routes
    /// these to a plain text search.
    init(deterministicallyParsing query: String) {
        let parsed = SearchQueryParser.parse(query)
        self.init(term: parsed.term, categories: parsed.categories)
    }
}

/// Turns facets into a concrete execution strategy. Pure and deterministic, so
/// the routing decisions can be unit-tested without MusicKit or the model.
enum SearchPlanner {
    static func plan(_ facets: SearchFacets) -> SearchStrategy {
        // A named album with no specific piece → list that album's tracks.
        if !facets.album.isEmpty, !facets.namesPiece {
            return .albumTracks(album: facets.album, artist: facets.artist)
        }
        // A named artist with no specific piece, scoped to one type → resolve the
        // artist and list that relationship (top songs or albums) rather than a
        // noisy text match.
        if !facets.artist.isEmpty, !facets.namesPiece {
            if facets.categories == [.song] { return .artistTopSongs(artist: facets.artist) }
            if facets.categories == [.album] { return .artistAlbums(artist: facets.artist) }
        }
        // Everything else is a normal text search.
        return .text(term: facets.term, categories: facets.categories)
    }
}

extension SearchFacets {
    /// True when the query asks for one particular piece, so the artist/album
    /// shortcuts (top songs, discography, track listings) would bury it.
    ///
    /// The `song` facet is the model's own signal, but it drops a catalogue
    /// reference there intermittently while still keeping it in `term` — and
    /// "bach bwv 1041" then routed to the artist's top songs, answering a
    /// question the user didn't ask. So `term` is checked for a reference too,
    /// making the routing independent of where the model puts it.
    var namesPiece: Bool {
        !song.isEmpty || CatalogueReference.extract(from: term) != nil
    }

    /// True when the raw query actually asked for a station — it contains
    /// "radio", "station", or "stations" as its own token.
    ///
    /// The model occasionally tags a plain artist/song query as `.station`
    /// with none of that wording at all (e.g. "time to say goodbye boccelli"
    /// → categories `[.station]`, term "Bocelli"). `matchingStations` then
    /// requires the term to literally appear in a station's name, so a bare
    /// artist name matches nothing — the search comes back completely empty
    /// instead of the artist's music. This is the query-side half of the same
    /// guard `matchingStations` applies to results.
    static func rawQueryNamesStation(_ query: String) -> Bool {
        query
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .contains { SearchCategory.keywords[$0.lowercased()] == .station }
    }

    /// True when `term` still resembles what was actually typed — sharing at
    /// least one word with `query`, either exactly or, for words long enough
    /// that a coincidence is unlikely (4+ letters), within a small spelling
    /// fix's distance. Short words only ever count as a match when identical
    /// — "let it be" must not "resemble" a hallucinated "Taylor Swift" just
    /// because both happen to have a short word nearby.
    static func termResemblesQuery(_ term: String, query: String) -> Bool {
        func words(_ text: String) -> [String] {
            text
                .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
                .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                .map(String.init)
        }
        let queryWords = words(query)
        let termWords = words(term)
        guard !queryWords.isEmpty, !termWords.isEmpty else { return true }

        // A stylised name splits into fragments too short to compare word by
        // word — "AC/DC" becomes ["ac", "dc"], which nothing in "acdc" matches.
        // Comparing the punctuation-free forms recovers those. Equality only:
        // containment here would let any short query ride along on a longer name.
        if termWords.joined() == queryWords.joined() { return true }

        return termWords.contains { termWord in
            queryWords.contains { queryWord in
                if termWord == queryWord { return true }
                guard termWord.count >= 4, queryWord.count >= 4 else { return false }
                // Containment only counts as a spelling fix when the two words
                // are nearly the same length ("queen"/"queens"). A word that
                // merely *starts* with the query is a different word —
                // "radio" must not vouch for a term of "Radiohead".
                if termWord.contains(queryWord) || queryWord.contains(termWord) {
                    return abs(termWord.count - queryWord.count) <= 2
                }
                return levenshteinDistance(termWord, queryWord)
                    <= max(1, min(termWord.count, queryWord.count) / 4)
            }
        }
    }

    /// Character-edit distance between two strings, for catching a spelling
    /// correction that's still recognizably the same word.
    private static func levenshteinDistance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        for i in 1...a.count {
            var current = [i] + [Int](repeating: 0, count: b.count)
            for j in 1...b.count {
                current[j] = a[i - 1] == b[j - 1]
                    ? previous[j - 1]
                    : 1 + min(previous[j - 1], previous[j], current[j - 1])
            }
            previous = current
        }
        return previous[b.count]
    }

    /// The categories to actually search with: the model's own reading,
    /// unless it silently dropped a type keyword the user explicitly typed
    /// ("queen best of **album**") and bought nothing with it — the only way
    /// that surfaces afterward is the wrong kind of result coming back (songs
    /// instead of the album search that was asked for).
    ///
    /// The override is earned when the model's facets route the planner
    /// somewhere more specific than a plain keyword-scoped text search — an
    /// album's track listing or an artist's top songs (e.g. "…songs from the
    /// red album"). That structured route is the whole reason to trade away a
    /// scope the user typed. Naming an artist or a song is not enough on its
    /// own: "brahms op 118 album" came back with artist "Brahms", song
    /// "Op. 118" and categories [song], and the song facet then blocks the
    /// artist shortcuts, so the search was a plain text one after all — with
    /// the typed "album" gone and every Brahms song in its place.
    static func resolvedCategories(
        modelFacets: SearchFacets, deterministicCategories: [SearchCategory]
    ) -> [SearchCategory] {
        guard !deterministicCategories.isEmpty,
              modelFacets.categories != deterministicCategories
        else { return modelFacets.categories }

        // Dropping the scope entirely is never the more specific reading — it
        // can only widen the search back to everything. "queen album" came
        // back with an artist and *no* categories, which lost the album scope
        // without routing anywhere better.
        if modelFacets.categories.isEmpty { return deterministicCategories }

        if case .text = SearchPlanner.plan(modelFacets) { return deterministicCategories }
        return modelFacets.categories
    }

    /// The facets a search actually runs with, given the raw query and the
    /// on-device model's reading of it (`nil` when the model was unavailable,
    /// failed, or returned nothing usable).
    ///
    /// This is the whole guard chain in one pure function. The steps interact —
    /// rejecting a fabricated reading changes what the category resolution then
    /// sees — so they're kept together and in order here rather than spread
    /// through the view model, where the sequence couldn't be tested.
    /// Returns the facets plus whether the model's reading actually survived,
    /// which is what the Apple Intelligence indicator reflects.
    static func resolve(
        query: String, modelFacets: SearchFacets?
    ) -> (facets: SearchFacets, usedIntelligence: Bool) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let deterministic = SearchFacets(deterministicallyParsing: trimmed)

        // A reading with a blank term is no reading at all. Beyond that, the
        // model can swap in an entity that's real and well cataloged but shares
        // nothing with what was typed — "time to say goodbye" reliably comes
        // back as "Taylor Swift". Falling back to the literal query beats
        // confidently searching the wrong artist.
        var facets = deterministic
        var usedIntelligence = false
        if let modelFacets,
           !modelFacets.term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           termResemblesQuery(modelFacets.term, query: trimmed) {
            facets = modelFacets
            usedIntelligence = true
        }

        // The model is told to keep a catalogue reference in `term` as well as
        // in `song`, and it drops the reference from `term` anyway: "brahms op
        // 118 album" came back with term "Brahms". The text search then runs on
        // the composer's name alone and returns his whole catalogue, so put the
        // reference back. Its absence from `term` is the test, not which facet
        // holds it, so a reading that kept it is left untouched.
        if CatalogueReference.extract(from: facets.term) == nil,
           let reference = CatalogueReference.extract(from: facets.song)
               ?? CatalogueReference.extract(from: trimmed) {
            facets.term = facets.term.isEmpty ? reference : "\(facets.term) \(reference)"
        }

        // Keep a type keyword the user explicitly typed when the model dropped
        // it without earning the override.
        facets.categories = resolvedCategories(
            modelFacets: facets, deterministicCategories: deterministic.categories)

        // A station match requires the term to appear literally in a station's
        // name, so a station category the query never asked for returns nothing
        // at all rather than the artist's music.
        if facets.categories.contains(.station), !rawQueryNamesStation(trimmed) {
            facets.categories.removeAll { $0 == .station }
        }
        // A call sign is an opaque identifier, and the model's spelling
        // correction treats it as a word — "kbco radio" comes back as "CPR",
        // which would quietly play a station the user didn't ask for.
        if facets.categories.contains(.station) {
            facets.term = deterministic.term
        }
        return (facets, usedIntelligence)
    }
}
