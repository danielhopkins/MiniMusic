import Testing

// The station name gate. Apple's catalog answers every station query with
// something, so these rules decide what the user actually sees.

struct StationNameMatchTests {

    private func kept(_ names: [String], _ term: String, scoped: Bool = true) -> [String] {
        StationNameMatch.keptIndices(names: names, term: term, scopedToStations: scoped)
            .map { names[$0] }
    }

    @Test("Every query word must appear in the name")
    func fullMatchWins() {
        let names = ["Smooth Jazz Station", "Jazz Station", "Spa Station"]
        #expect(kept(names, "jazz station") == ["Smooth Jazz Station", "Jazz Station"])
    }

    @Test("A station query with no full match keeps the best partial matches")
    func partialMatchForStationQuery() {
        // Apple carries no jazz piano station, and answers "jazz piano" with
        // these three. Returning nothing was the old behaviour and read as a
        // broken search.
        let names = ["Spa Station", "Smooth Jazz Station", "Amapiano Station"]
        #expect(kept(names, "jazz piano") == ["Smooth Jazz Station"])
    }

    @Test("A broad search keeps only full matches")
    func noPartialMatchWhenUnscoped() {
        let names = ["Spa Station", "Smooth Jazz Station"]
        #expect(kept(names, "jazz piano", scoped: false).isEmpty)
    }

    @Test("A one word query never falls back to a partial match")
    func singleWordStaysStrict() {
        // "z100" comes back with twenty unrelated stations. None of them is a
        // partial match, and an empty result is the honest answer.
        #expect(kept(["Spa Station", "Jazz Station"], "z100").isEmpty)
    }

    @Test("A word only matches from its start")
    func prefixMatchOnly() {
        // "Amapiano" is an African genre, not a piano station.
        #expect(kept(["Amapiano Station"], "piano").isEmpty)
        // A trailing few letters is still the same word.
        #expect(kept(["Classical Station"], "classic") == ["Classical Station"])
    }

    @Test("Punctuation in a name does not hide a word")
    func punctuationSplits() {
        #expect(kept(["NPR Music-KWGS Jazz"], "kwgs") == ["NPR Music-KWGS Jazz"])
    }

    @Test("A term with no usable word keeps nothing")
    func emptyTerm() {
        #expect(kept(["Jazz Station"], "  ").isEmpty)
        #expect(kept(["Jazz Station"], "a").isEmpty)
    }
}
