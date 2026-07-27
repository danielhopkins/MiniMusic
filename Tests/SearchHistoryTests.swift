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
            topResults: [],
            timings: .init(
                intent: .milliseconds(420),
                search: .milliseconds(780),
                total: .milliseconds(1250)
            )
        )
        let decoded = try JSONDecoder().decode(
            SearchHistoryEntry.self, from: JSONEncoder().encode(entry)
        )
        let timings = try #require(decoded.timings)
        #expect(abs(timings.intent - 0.42) < 0.0001)
        #expect(abs(timings.search - 0.78) < 0.0001)
        #expect(abs(timings.total - 1.25) < 0.0001)
    }

    @Test("A Duration converts to seconds without losing sub-millisecond detail")
    func subsecondPrecision() {
        let timings = SearchHistoryEntry.Timings(
            intent: .microseconds(1500), search: .zero, total: .microseconds(1500)
        )
        #expect(abs(timings.intent - 0.0015) < 0.000001)
    }
}
