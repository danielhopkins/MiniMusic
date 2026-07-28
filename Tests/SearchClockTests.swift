import Foundation
import Testing
// `SearchClock.swift` is compiled into this test target (see project.yml).

struct SearchClockTests {

    /// Drives a `SearchClock` from a hand-advanced instant, so the union logic
    /// is tested exactly rather than approximately.
    private final class FakeTime {
        private let base = ContinuousClock.now
        var offset: Duration = .zero
        var now: ContinuousClock.Instant { base.advanced(by: offset) }
        func advance(_ by: Duration) { offset += by }
    }

    @Test("Sequential spans of a phase add up")
    func sequentialSpansSum() {
        let time = FakeTime()
        let clock = SearchClock(now: { time.now })

        clock.begin(.network)
        time.advance(.milliseconds(300))
        clock.end(.network)

        time.advance(.milliseconds(50))   // our own work, between requests

        clock.begin(.network)
        time.advance(.milliseconds(200))
        clock.end(.network)

        #expect(clock.duration(.network) == .milliseconds(500))
        #expect(clock.total == .milliseconds(550))
    }

    @Test("Concurrent spans of a phase are unioned, not summed")
    func concurrentSpansUnion() {
        let time = FakeTime()
        let clock = SearchClock(now: { time.now })

        // The library and catalog requests overlap: the user waits 400ms, not
        // the 700ms the two requests spend in flight between them.
        clock.begin(.network)             // library starts
        time.advance(.milliseconds(100))
        clock.begin(.network)             // catalog starts, library still open
        time.advance(.milliseconds(200))
        clock.end(.network)               // library finishes
        time.advance(.milliseconds(100))
        clock.end(.network)               // catalog finishes

        #expect(clock.duration(.network) == .milliseconds(400))
    }

    @Test("Phases are accounted separately")
    func phasesAreIndependent() {
        let time = FakeTime()
        let clock = SearchClock(now: { time.now })

        clock.begin(.model)
        time.advance(.milliseconds(420))
        clock.end(.model)

        clock.begin(.network)
        time.advance(.milliseconds(780))
        clock.end(.network)

        #expect(clock.duration(.model) == .milliseconds(420))
        #expect(clock.duration(.network) == .milliseconds(780))
    }

    @Test("An unfinished span still counts toward its phase")
    func openSpanCounts() {
        let time = FakeTime()
        let clock = SearchClock(now: { time.now })

        clock.begin(.network)
        time.advance(.milliseconds(250))

        #expect(clock.duration(.network) == .milliseconds(250))
    }

    @Test("Time outside any measured phase is left for processing")
    func unmeasuredTimeIsProcessing() {
        let time = FakeTime()
        let clock = SearchClock(now: { time.now })

        clock.begin(.model)
        time.advance(.milliseconds(400))
        clock.end(.model)
        time.advance(.milliseconds(30))    // planning
        clock.begin(.network)
        time.advance(.milliseconds(500))
        clock.end(.network)
        time.advance(.milliseconds(70))    // ranking, de-duplication

        let timings = SearchHistoryEntry.Timings(
            model: clock.duration(.model),
            network: clock.duration(.network),
            total: clock.total
        )
        #expect(timings.processing != nil)
        #expect(abs((timings.processing ?? 0) - 0.1) < 0.0001)
    }
}
