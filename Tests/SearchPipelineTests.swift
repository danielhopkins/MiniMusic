import Testing
// End-to-end tests of the fallback (no-Apple-Intelligence) search pipeline:
// raw query → deterministic facets → strategy. `SearchPlanner.swift`,
// `SearchQueryParser.swift` and `SearchCategory.swift` are compiled into this
// test target (see project.yml).
//
// The model-driven path (artist/album/song facet extraction) requires a device
// with Apple Intelligence and can't run here; its routing is covered by
// SearchPlannerTests using representative facet inputs, and verified manually.

struct SearchPipelineTests {

    /// Mirrors what `MusicSearchViewModel` does when the model is unavailable.
    private func strategy(for query: String) -> SearchStrategy {
        SearchPlanner.plan(SearchFacets(deterministicallyParsing: query))
    }

    @Test("A type keyword scopes a text search", arguments: [
        ("piano playlist", "piano", SearchCategory.playlist),
        ("playlists piano", "piano", .playlist),
        ("swift artist", "swift", .artist),
        ("songs beethoven", "beethoven", .song),
    ])
    func keywordScopesText(query: String, term: String, category: SearchCategory) {
        #expect(strategy(for: query) == .text(term: term, categories: [category]))
    }

    @Test("A bare query is an all-category text search", arguments: [
        "mozart", "the beatles", "relaxing music",
    ])
    func bareQueryIsText(query: String) {
        #expect(strategy(for: query) == .text(term: query, categories: []))
    }

    @Test("The fallback parser misses a type word buried mid-sentence")
    func midSentenceKeywordMissed() {
        // "playlists" is neither the first nor last token, so without the model
        // this stays an all-category search — the case that motivates the model.
        let result = strategy(for: "classical playlists that are exciting")
        #expect(result == .text(term: "classical playlists that are exciting", categories: []))
    }

    // MARK: - The full guard chain
    //
    // `SearchFacets.resolve` is where the raw query and the model's reading of
    // it are reconciled. Its steps interact — rejecting a fabricated reading
    // changes what the category resolution then sees — so these exercise the
    // chain end to end rather than each guard alone.

    /// The strategy a query resolves to given the model's reading of it.
    private func strategy(for query: String, model: SearchFacets?) -> SearchStrategy {
        SearchPlanner.plan(SearchFacets.resolve(query: query, modelFacets: model).facets)
    }

    private func resolve(_ query: String, _ model: SearchFacets?) -> SearchFacets {
        SearchFacets.resolve(query: query, modelFacets: model).facets
    }

    @Test("A reading that survives the guards routes on the model's facets")
    func modelReadingSurvives() {
        #expect(strategy(for: "tailor swift songs",
                         model: SearchFacets(term: "Taylor Swift", artist: "Taylor Swift",
                                             categories: [.song]))
            == .artistTopSongs(artist: "Taylor Swift"))
        #expect(strategy(for: "tailor swift songs from the red album",
                         model: SearchFacets(term: "Taylor Swift Red", artist: "Taylor Swift",
                                             album: "Red", categories: [.song]))
            == .albumTracks(album: "Red", artist: "Taylor Swift"))
    }

    @Test("A fabricated term is rejected and the literal query searched instead", arguments: [
        "time to say goodbye", "let it be", "fix you",
    ])
    func fabricatedTermFallsBack(query: String) {
        let model = SearchFacets(term: "Taylor Swift", artist: "Taylor Swift", categories: [.song])
        let result = SearchFacets.resolve(query: query, modelFacets: model)
        #expect(result.facets == SearchFacets(deterministicallyParsing: query))
        // The Apple Intelligence indicator must not claim credit for a reading
        // that was thrown away.
        #expect(!result.usedIntelligence)
    }

    @Test("Rejecting a reading also discards the categories it came with")
    func rejectedReadingLosesItsCategories() {
        // The station category rode in on the fabricated reading. If the
        // rejection didn't take it along, this would search stations for a
        // term no station is named after — and return nothing at all.
        let model = SearchFacets(term: "Taylor Swift", artist: "Taylor Swift",
                                 categories: [.station])
        #expect(strategy(for: "let it be", model: model)
            == .text(term: "let it be", categories: []))
    }

    @Test("An explicit type keyword survives a reading that drops or empties it")
    func explicitKeywordSurvives() {
        // Dropped for a different category, with nothing to justify it.
        #expect(strategy(for: "queen best of album",
                         model: SearchFacets(term: "Queen", categories: [.song]))
            == .text(term: "Queen", categories: [.album]))
        // Emptied while naming an artist — the artist is real, but widening
        // the search back to everything still isn't what was asked for.
        #expect(strategy(for: "queen album",
                         model: SearchFacets(term: "Queen", artist: "Queen", categories: []))
            == .artistAlbums(artist: "Queen"))
        #expect(strategy(for: "beatles songs",
                         model: SearchFacets(term: "Beatles", artist: "The Beatles",
                                             categories: []))
            == .artistTopSongs(artist: "The Beatles"))
    }

    @Test("A station category is only honoured when the query asked for one")
    func stationRequiresStationWording() {
        // No "radio"/"station" anywhere in the query — the category is dropped
        // rather than searching stations for an artist's name.
        let spurious = SearchFacets(term: "Bocelli", artist: "Bocelli", categories: [.station])
        #expect(!resolve("time to say goodbye boccelli", spurious).categories.contains(.station))

        // A real station query keeps the scope, and reverts the term to what
        // was literally typed so a "corrected" call sign can't play the wrong
        // station.
        let corrected = SearchFacets(term: "CPR", categories: [.station])
        #expect(resolve("kbco radio", corrected) == SearchFacets(term: "kbco", categories: [.station]))
    }

    @Test("A blank or missing model reading leaves the deterministic parse alone", arguments: [
        nil, SearchFacets(term: "   ", categories: [.song]),
    ] as [SearchFacets?])
    func unusableModelReadingIgnored(model: SearchFacets?) {
        let result = SearchFacets.resolve(query: "mozart", modelFacets: model)
        #expect(result.facets == SearchFacets(term: "mozart"))
        #expect(!result.usedIntelligence)
    }

    @Test("A query of only whitespace or punctuation resolves without crashing")
    func degenerateQueries() {
        #expect(resolve("   ", nil) == SearchFacets(term: ""))
        // Nothing in "???" can corroborate a term, so the reading stands —
        // there's no evidence either way, and rejecting on no evidence would
        // throw away good readings of unusual queries.
        #expect(resolve("???", SearchFacets(term: "Queen", categories: [.song]))
            == SearchFacets(term: "Queen", categories: [.song]))
    }

    @Test("A catalogue reference the model dropped from the term is restored")
    func catalogueReferenceRestoredToTerm() {
        // The model is told to keep the reference in `term`, and drops it:
        // "brahms op 118 album" came back with term "Brahms" alone, so the
        // search returned the composer's whole catalogue.
        let model = SearchFacets(term: "Brahms", artist: "Brahms", song: "Op. 118",
                                 categories: [.song])
        #expect(resolve("brahms op 118 album", model).term == "Brahms op 118")

        // A reading that kept the reference is left exactly as it is.
        let kept = SearchFacets(term: "Chopin Op. 28 No. 24", artist: "Chopin",
                                song: "Op. 28 No. 24", categories: [.song])
        #expect(resolve("chopin op 28 no 24", kept).term == "Chopin Op. 28 No. 24")
    }

    @Test("An album keyword survives a reading that routes to a text search anyway")
    func explicitKeywordSurvivesUnusedFacets() {
        // The whole failing query. The model named an artist and a song, but
        // the song facet blocks the artist shortcuts, so the search is a plain
        // text one — the typed "album" bought nothing and must stand.
        let model = SearchFacets(term: "Brahms", artist: "Brahms", song: "Op. 118",
                                 categories: [.song])
        #expect(strategy(for: "brahms op 118 album", model: model)
            == .text(term: "Brahms op 118", categories: [.album]))
    }

    @Test("Without the model, a natural-language query never resolves an album or artist")
    func fallbackNeverResolvesFacets() {
        // The deterministic parser has no artist/album facets, so even a rich
        // query like this stays a text search (here the trailing "album" keyword
        // scopes it to albums) rather than listing a resolved album's tracks.
        let result = strategy(for: "tailor swift songs from the red album")
        #expect(result == .text(term: "tailor swift songs from the red", categories: [.album]))

        // It is specifically NOT an album-track or artist-top-songs strategy.
        if case .text = result {} else {
            Issue.record("Fallback pipeline must only ever produce text strategies")
        }
    }
}
