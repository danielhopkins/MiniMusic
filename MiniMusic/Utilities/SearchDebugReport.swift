import Foundation

/// A copy-to-clipboard snapshot of one search: what was typed, how it was
/// interpreted, how long each phase took, and everything it returned.
///
/// A bad result is rarely bad at the last step. The model put the artist in the
/// album facet, the planner routed to the wrong strategy, or Apple's lexical
/// search simply returned junk for a good query — and none of that is visible
/// from the result list itself. This is that missing context in a form that can
/// be pasted straight into an issue.
struct SearchDebugReport: Codable {
    var capturedAt: Date
    var app: AppInfo
    var query: Query
    var timings: Timings?
    var counts: SearchHistoryEntry.ResultCounts
    /// The row the report was taken from, when it was taken from one.
    var selected: Result?
    /// Everything the search returned, grouped by kind and uncapped.
    var results: SearchResultGroups
    /// What was actually on screen, in display order. Diverges from `results`
    /// by design: a broad search caps each category at three rows, so a result
    /// that came back but never appeared is only visible in `results`.
    var displayed: [Result]

    struct AppInfo: Codable {
        var version: String
        /// Carries the "-dev" suffix on locally built apps, so a pasted report
        /// says whether it came from a shipped build.
        var build: String

        init() {
            let info = Bundle.main.infoDictionary
            version = info?["CFBundleShortVersionString"] as? String ?? "?"
            build = info?["CFBundleVersion"] as? String ?? "?"
        }
    }

    struct Query: Codable {
        var raw: String
        /// True when the on-device model shaped the interpretation below.
        var usedIntelligence: Bool
        var interpretation: SearchInterpretation?
    }

    /// Phase timings, with the derived processing figure spelled out rather
    /// than left for the reader to subtract.
    struct Timings: Codable {
        var totalSeconds: TimeInterval
        var modelSeconds: TimeInterval
        var networkSeconds: TimeInterval?
        var processingSeconds: TimeInterval?

        init(_ timings: SearchHistoryEntry.Timings) {
            totalSeconds = timings.total
            modelSeconds = timings.model
            networkSeconds = timings.network
            processingSeconds = timings.processing
        }
    }

    struct Result: Codable {
        var index: Int
        var section: String
        var title: String
        var subtitle: String
        var composer: String?
        var id: String
        var isLibrary: Bool
    }

    /// Pretty-printed JSON, ready for the pasteboard.
    var json: String { DebugJSON.encode(self) }
}
