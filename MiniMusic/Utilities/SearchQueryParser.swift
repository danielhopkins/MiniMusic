import Foundation

/// Deterministic, instant parser that pulls an explicit category filter out of a
/// search query. It recognises a type keyword at the **start or end** of the
/// query and strips it, so "piano playlist", "playlists piano" and "swift artist"
/// scope to a single kind of result.
///
/// This is the always-available baseline; `SearchIntentParser` refines it with
/// the on-device model when Apple Intelligence is present. It is also the
/// fallback the view model falls back *to* whenever the model's reading is
/// rejected, so a wrong strip here surfaces as a wrong search rather than a
/// merely unrefined one.
enum SearchQueryParser {
    /// Returns the cleaned search term and any category the query scoped to. An
    /// empty `categories` array means "search everything".
    static func parse(_ raw: String) -> (term: String, categories: [SearchCategory]) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var tokens = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)

        // Need at least two tokens: a bare type word ("playlist") stays a normal
        // all-category search rather than an empty-term filter.
        guard tokens.count > 1 else { return (trimmed, []) }

        var categories: [SearchCategory] = []
        if let category = SearchCategory.keywords[tokens[tokens.count - 1].lowercased()],
           scopes(category, strippingAt: .trailing, from: tokens) {
            categories = [category]
            tokens.removeLast()
        } else if let category = SearchCategory.keywords[tokens[0].lowercased()],
                  scopes(category, strippingAt: .leading, from: tokens) {
            categories = [category]
            tokens.removeFirst()
        }

        let term = tokens.joined(separator: " ")
        return (term.isEmpty ? trimmed : term, categories)
    }

    private enum Position { case leading, trailing }

    /// Whether a type keyword found at `position` is really scoping the search,
    /// rather than being an ordinary word of the thing being searched for.
    ///
    /// Titles routinely contain these words as plain nouns — "Radio Ga Ga",
    /// "Station to Station", "Band of Horses", "Songs of Innocence" — and
    /// stripping one leaves a fragment that searches for the wrong thing
    /// entirely ("radio ga ga" became a *station* search for "ga ga").
    private static func scopes(
        _ category: SearchCategory, strippingAt position: Position, from tokens: [String]
    ) -> Bool {
        let keyword = (position == .leading ? tokens.first : tokens.last)?.lowercased()
        let remainder = position == .leading ? Array(tokens.dropFirst()) : Array(tokens.dropLast())
        guard let first = remainder.first?.lowercased() else { return false }

        // A scope word modifies a subject that can stand on its own. When what's
        // left *opens* on a function word, the keyword was part of a phrase
        // rather than a filter: "band **of horses**", "songs **of innocence**",
        // "the **band**". Only the opening is checked — a trailing function word
        // is normal in a real scope ("queen best **of** album").
        guard !functionWords.contains(first) else { return false }

        // The keyword occurring again in what's left means it's a word of the
        // title, not a filter on it: "**station** to station".
        guard !remainder.contains(where: { $0.lowercased() == keyword }) else { return false }

        // Station keywords only ever scope from the end. Real usage puts the call
        // sign first ("cpr radio", "wnyc station"); a *leading* "radio"/"station"
        // is almost always the first word of a title instead ("Radio Ga Ga",
        // "Radio Nowhere", "Station to Station").
        if category == .station, position == .leading { return false }

        return true
    }

    /// Articles, prepositions and conjunctions. A remainder that begins or ends
    /// on one of these is a sentence fragment rather than a searchable subject.
    private static let functionWords: Set<String> = [
        "a", "an", "the", "of", "to", "and", "or", "nor", "but", "as", "at",
        "by", "for", "from", "in", "into", "on", "onto", "with", "without",
        "over", "under", "up", "off", "out",
    ]
}
