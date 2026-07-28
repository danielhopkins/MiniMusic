import Foundation

/// How a query was read and routed — the part of a search that explains a bad
/// result. Shared by the live debug report and the persisted history entry, so
/// a search copied from history has the same shape as one copied from results.
struct SearchInterpretation: Codable {
    /// What the keyword parser alone made of the query: both the fallback path
    /// and the baseline the model's reading can be compared against.
    var deterministicFacets: SearchFacets?
    /// The facets actually used, after the on-device model refined them.
    var facets: SearchFacets?
    /// The execution shape the planner chose from `facets`.
    var strategy: Strategy?
    /// Catalogue/opus reference extracted for ranking, empty when none.
    var catalogueReference: String

    /// The planner's choice, flattened into fields rather than dumped as a Swift
    /// description — `String(describing:)` spells categories as
    /// `[MiniMusic.SearchCategory.song]`, which reads badly and diffs worse.
    struct Strategy: Codable {
        var kind: String
        var term: String?
        var album: String?
        var artist: String?
        var categories: [SearchCategory]?

        init(_ strategy: SearchStrategy) {
            switch strategy {
            case .albumTracks(let album, let artist):
                kind = "albumTracks"
                self.album = album
                self.artist = artist
            case .artistTopSongs(let artist):
                kind = "artistTopSongs"
                self.artist = artist
            case .artistAlbums(let artist):
                kind = "artistAlbums"
                self.artist = artist
            case .text(let term, let categories):
                kind = "text"
                self.term = term
                self.categories = categories
            }
        }
    }
}

/// One encoder for everything copied to the pasteboard, so a report from the
/// results screen and one from history are directly comparable. Keys are sorted
/// so two captures of the same query diff cleanly.
enum DebugJSON {
    static func encode(_ value: some Encodable) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(value),
              let text = String(data: data, encoding: .utf8)
        else { return "{\"error\": \"could not encode debug JSON\"}" }
        return text
    }
}
