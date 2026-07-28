import Foundation
import Testing
// `SearchHistory.swift` is compiled into this test target (see project.yml).

struct SearchHistoryTests {

    @Test("Entries saved before timings existed still decode")
    func decodesEntriesWithoutTimings() throws {
        let legacy = """
        [{
          "id": "3F2504E0-4F89-11D3-9A0C-0305E82C3301",
          "date": 774403200,
          "query": "chopin nocturnes",
          "usedIntelligence": true,
          "counts": { "songs": 4 },
          "topResults": ["Nocturne Op. 9 No. 2 — Rubinstein"]
        }]
        """
        let entries = try JSONDecoder().decode(
            [SearchHistoryEntry].self, from: Data(legacy.utf8)
        )
        #expect(entries.count == 1)
        #expect(entries[0].timings == nil)
        #expect(entries[0].resultCount == 4)
    }

    @Test("Timings round-trip through the persisted representation")
    func timingsRoundTrip() throws {
        let entry = SearchHistoryEntry(
            id: UUID(),
            date: Date(timeIntervalSince1970: 774_403_200),
            query: "kbco radio",
            usedIntelligence: false,
            counts: .init(stations: 1),
            results: nil,
            timings: .init(
                model: .milliseconds(420),
                network: .milliseconds(780),
                total: .milliseconds(1250)
            )
        )
        let decoded = try JSONDecoder().decode(
            SearchHistoryEntry.self, from: JSONEncoder().encode(entry)
        )
        let timings = try #require(decoded.timings)
        #expect(abs(timings.model - 0.42) < 0.0001)
        #expect(abs((timings.network ?? 0) - 0.78) < 0.0001)
        #expect(abs(timings.total - 1.25) < 0.0001)
        // Whatever the two measured phases didn't account for is ours.
        #expect(abs((timings.processing ?? 0) - 0.05) < 0.0001)
    }

    @Test("Timings from before the network split decode, without inventing a split")
    func decodesPreSplitTimings() throws {
        let legacy = """
        { "intent": 0.42, "search": 0.83, "total": 1.25 }
        """
        let timings = try JSONDecoder().decode(
            SearchHistoryEntry.Timings.self, from: Data(legacy.utf8)
        )
        // `intent` was the same measurement `model` is now.
        #expect(abs(timings.model - 0.42) < 0.0001)
        // `search` mixed network, re-rank and ranking — it can't be split after
        // the fact, so both derived figures stay unknown rather than guessed.
        #expect(timings.network == nil)
        #expect(timings.processing == nil)
    }

    @Test("Removing an entry leaves the rest of the log intact")
    func removeDropsOnlyThatEntry() {
        let store = SearchHistoryStore()
        store.clear()
        for query in ["chopin", "brahms", "kbco radio"] {
            store.record(query: query, usedIntelligence: false, counts: .init())
        }
        // Newest first, so "brahms" is the middle entry.
        let target = try? #require(store.entries.first { $0.query == "brahms" })
        store.remove(id: target?.id ?? UUID())

        #expect(store.entries.map(\.query) == ["kbco radio", "chopin"])

        // Removing something already gone is a no-op, not a crash.
        store.remove(id: target?.id ?? UUID())
        #expect(store.entries.count == 2)
        store.clear()
    }

    @Test("A Duration converts to seconds without losing sub-millisecond detail")
    func subsecondPrecision() {
        let timings = SearchHistoryEntry.Timings(
            model: .microseconds(1500), network: .zero, total: .microseconds(1500)
        )
        #expect(abs(timings.model - 0.0015) < 0.000001)
    }
}
