import Foundation

/// Wall-clock accounting for one search, split by phase.
///
/// Overlapping spans of the same phase are unioned, not summed. The library and
/// catalog requests are in flight at the same time, and the user waits out the
/// overlap once — summing would report more network time than the whole search
/// took, which is worse than not measuring it.
///
/// The search pipeline is `MainActor`-isolated end to end (including the
/// `TaskGroup` children, which are isolated methods on the view model), so the
/// counters need no locking.
final class SearchClock {
    enum Phase: Hashable {
        /// On-device intent model: the initial parse plus any vibe re-rank.
        case model
        /// MusicKit requests — the network round-trip and Apple's service time.
        case network
    }

    private let now: () -> ContinuousClock.Instant
    private let started: ContinuousClock.Instant

    /// Open spans per phase. Only the outermost one bounds the union, so a
    /// nested or concurrent span inside it adds nothing.
    private var depth: [Phase: Int] = [:]
    private var spanStart: [Phase: ContinuousClock.Instant] = [:]
    private var accumulated: [Phase: Duration] = [:]

    /// `now` is injectable so the union logic can be tested without sleeping.
    init(now: @escaping () -> ContinuousClock.Instant = { ContinuousClock.now }) {
        self.now = now
        started = now()
    }

    func begin(_ phase: Phase) {
        let open = (depth[phase] ?? 0) + 1
        depth[phase] = open
        if open == 1 { spanStart[phase] = now() }
    }

    func end(_ phase: Phase) {
        guard let open = depth[phase], open > 0 else { return }
        depth[phase] = open - 1
        guard open == 1, let start = spanStart[phase] else { return }
        accumulated[phase, default: .zero] += now() - start
        spanStart[phase] = nil
    }

    /// Unioned time attributed to `phase`, including a span still open — a
    /// reading taken mid-flight shouldn't come back short.
    func duration(_ phase: Phase) -> Duration {
        var total = accumulated[phase] ?? .zero
        if let start = spanStart[phase] { total += now() - start }
        return total
    }

    /// Time since this clock was created.
    var total: Duration { now() - started }
}
