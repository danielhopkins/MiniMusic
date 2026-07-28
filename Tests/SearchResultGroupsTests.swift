import Foundation
import Testing
// `SearchResultGroups.swift` is compiled into this test target (see project.yml).

struct SearchResultGroupsTests {

    private func item(_ title: String, _ id: String) -> SearchResultGroups.Item {
        .init(id: id, title: title, subtitle: "Johannes Brahms")
    }

    @Test("Groups missing from stored JSON decode as empty, not as a failure")
    func partialGroupsDecode() throws {
        // A group added later (or simply absent because nothing matched) must
        // not throw — a throw drops the whole history log, not just this entry.
        let json = """
        { "songs": [ { "id": "123", "title": "Lullaby", "subtitle": "Brahms" } ] }
        """
        let groups = try JSONDecoder().decode(
            SearchResultGroups.self, from: Data(json.utf8)
        )
        #expect(groups.songs.count == 1)
        #expect(groups.songs[0].id == "123")
        #expect(groups.albums.isEmpty)
        #expect(groups.stations.isEmpty)
        #expect(groups.total == 1)
    }

    @Test("Total counts every group")
    func totalSpansGroups() {
        let groups = SearchResultGroups(
            librarySongs: [item("Lullaby", "1")],
            songs: [item("Hungarian Dance", "2"), item("Intermezzo", "3")],
            stations: [item("Brahms Station", "4")]
        )
        #expect(groups.total == 4)
        #expect(!groups.isEmpty)
    }

    @Test("Labels list library results first, capped")
    func labelsPreferLibrary() {
        let groups = SearchResultGroups(
            librarySongs: [item("Lullaby", "1")],
            songs: [item("Hungarian Dance", "2"), item("Intermezzo", "3")]
        )
        #expect(groups.labels(limit: 2) == [
            "Lullaby — Johannes Brahms",
            "Hungarian Dance — Johannes Brahms",
        ])
    }

    @Test("An entry with stored results prefers them over the legacy labels")
    func topLabelsPrefersStoredResults() {
        let entry = SearchHistoryEntry(
            id: UUID(),
            date: Date(timeIntervalSince1970: 774_403_200),
            query: "brahms",
            usedIntelligence: false,
            counts: .init(songs: 1),
            results: SearchResultGroups(songs: [item("Intermezzo", "3")]),
            topResults: ["stale label"]
        )
        #expect(entry.topLabels() == ["Intermezzo — Johannes Brahms"])
    }

    @Test("An entry recorded before results were stored falls back to its labels")
    func topLabelsFallsBackToLegacy() {
        let entry = SearchHistoryEntry(
            id: UUID(),
            date: Date(timeIntervalSince1970: 774_403_200),
            query: "brahms",
            usedIntelligence: false,
            counts: .init(songs: 1),
            results: nil,
            topResults: ["Lullaby — Brahms"]
        )
        #expect(entry.topLabels() == ["Lullaby — Brahms"])
    }
}
