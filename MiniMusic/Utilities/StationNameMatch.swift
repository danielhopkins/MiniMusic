import Foundation

/// Decides which station names actually answer a query.
///
/// Apple's catalog never returns an empty station list: searching "z100" comes
/// back with twenty unrelated stations by fuzzy fallback. So the name is checked
/// here, and a station whose name doesn't answer the query is dropped.
///
/// Kept free of MusicKit so the rules are unit-testable.
enum StationNameMatch {

    /// The indices of `names` worth keeping for `term`.
    ///
    /// A name is a full match when every query word appears in it. When nothing
    /// matches fully, `scopedToStations` decides what happens next:
    ///
    /// - The user typed "station" or "radio", so they want a station. The best
    ///   partial matches are kept. "jazz piano station" then offers "Smooth Jazz
    ///   Station" instead of nothing, because Apple carries no jazz piano station.
    /// - The user asked for something else and stations rode along on a broad
    ///   search. Nothing is kept, so a near-miss station can't crowd the music.
    static func keptIndices(
        names: [String], term: String, scopedToStations: Bool
    ) -> [Int] {
        let tokens = words(term).filter { $0.count > 1 }
        guard !tokens.isEmpty else { return [] }

        let scores = names.map { score(name: $0, tokens: tokens) }
        let full = scores.indices.filter { scores[$0] == tokens.count }
        if !full.isEmpty { return full }

        // One word that matched nothing is a miss, not a partial match.
        guard scopedToStations, tokens.count > 1 else { return [] }
        guard let best = scores.max(), best > 0 else { return [] }
        return scores.indices.filter { scores[$0] == best }
    }

    /// How many query words the name carries.
    private static func score(name: String, tokens: [String]) -> Int {
        let nameWords = words(name)
        return tokens.count { token in
            // A word only matches from its start. "Amapiano" is not a piano
            // station, but "Classical Station" does answer "classic".
            nameWords.contains { $0.hasPrefix(token) }
        }
    }

    private static func words(_ text: String) -> [String] {
        text
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
    }
}
