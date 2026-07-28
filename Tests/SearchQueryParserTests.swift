import Testing
// `SearchQueryParser.swift` and `SearchCategory.swift` are compiled into this
// test target (see project.yml).

struct SearchQueryParserTests {

    @Test("Strips a trailing type keyword and scopes the search", arguments: [
        ("piano playlist", "piano", SearchCategory.playlist),
        ("swift artist", "swift", .artist),
        ("mozart album", "mozart", .album),
        ("jazz song", "jazz", .song),
        ("beethoven track", "beethoven", .song),
        ("cpr radio", "cpr", .station),
        ("wnyc station", "wnyc", .station),
    ])
    func trailingKeyword(input: String, term: String, category: SearchCategory) {
        let result = SearchQueryParser.parse(input)
        #expect(result.term == term)
        #expect(result.categories == [category])
    }

    @Test("Strips a leading type keyword and scopes the search", arguments: [
        ("playlists piano", "piano", SearchCategory.playlist),
        ("songs beethoven", "beethoven", .song),
        ("artist swift", "swift", .artist),
    ])
    func leadingKeyword(input: String, term: String, category: SearchCategory) {
        let result = SearchQueryParser.parse(input)
        #expect(result.term == term)
        #expect(result.categories == [category])
    }

    @Test("Leaves a bare type word as a normal all-category search", arguments: [
        "playlist", "artist", "songs", "album", "radio", "station",
    ])
    func bareKeyword(input: String) {
        let result = SearchQueryParser.parse(input)
        #expect(result.term == input)
        #expect(result.categories.isEmpty)
    }

    @Test("Treats queries with no type keyword as all-category", arguments: [
        "mozart", "the beatles", "relaxing music",
    ])
    func noKeyword(input: String) {
        let result = SearchQueryParser.parse(input)
        #expect(result.term == input)
        #expect(result.categories.isEmpty)
    }

    @Test("A type word used as an ordinary word of a title isn't stripped", arguments: [
        // Stripping any of these leaves a fragment that searches for the wrong
        // thing — "radio ga ga" became a *station* search for "ga ga".
        "radio ga ga",          // Queen
        "radio nowhere",        // Springsteen
        "station to station",   // Bowie
        "band of horses",
        "the band",
        "songs of innocence",   // U2
        "songs in the key of life", // Stevie Wonder
    ])
    func titleWordIsNotAScope(input: String) {
        let result = SearchQueryParser.parse(input)
        #expect(result.term == input)
        #expect(result.categories.isEmpty)
    }

    @Test("A trailing function word inside the subject doesn't block a real scope", arguments: [
        // A scope keyword is normal after a phrase that ends on a function
        // word — only a phrase that *opens* on one is a fragment.
        ("queen best of album", "queen best of", SearchCategory.album),
        ("dark side of the moon album", "dark side of the moon", .album),
        ("tailor swift songs from the red album", "tailor swift songs from the red", .album),
    ])
    func trailingFunctionWordStillScopes(input: String, term: String, category: SearchCategory) {
        let result = SearchQueryParser.parse(input)
        #expect(result.term == term)
        #expect(result.categories == [category])
    }

    @Test("A mid-sentence type word is left alone (only the ends are scopes)")
    func midSentenceKeyword() {
        let result = SearchQueryParser.parse("video killed the radio star")
        #expect(result.term == "video killed the radio star")
        #expect(result.categories.isEmpty)
    }

    @Test("Matches keywords case-insensitively, preserving the term's case")
    func caseInsensitive() {
        let result = SearchQueryParser.parse("Piano PLAYLIST")
        #expect(result.term == "Piano")
        #expect(result.categories == [.playlist])
    }

    @Test("Trims surrounding whitespace")
    func whitespace() {
        let result = SearchQueryParser.parse("  swift artist  ")
        #expect(result.term == "swift")
        #expect(result.categories == [.artist])
    }
}
