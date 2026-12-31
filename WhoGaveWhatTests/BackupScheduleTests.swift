import Foundation
import Testing

@testable import WhoGaveWhat

@MainActor
struct BackupScheduleTests {
    /// Counts what a schedule does; `duringWrite` runs inside each pass.
    private final class Log {
        var writes = 0
        var finishes = 0
        var duringWrite: (Int) async -> Void = { _ in }
    }

    private func makeSchedule(_ log: Log, debounce: Duration = .seconds(3_600)) -> BackupSchedule {
        BackupSchedule(
            debounce: debounce,
            write: {
                log.writes += 1
                await log.duringWrite(log.writes)
            },
            onFinish: { log.finishes += 1 })
    }

    @Test func aPausedChangeIsWrittenByItself() async throws {
        let log = Log()
        let schedule = makeSchedule(log, debounce: .milliseconds(5))
        schedule.writeAfterPause()
        #expect(log.writes == 0)
        for _ in 0..<500 where log.finishes == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(log.writes == 1)
        #expect(log.finishes == 1)
        // Going to the background right after still counts it as scheduled, once.
        #expect(schedule.cancelPending())
        #expect(!schedule.cancelPending())
    }

    @Test func changesCloseTogetherAreWrittenOnce() async throws {
        let log = Log()
        let schedule = makeSchedule(log, debounce: .seconds(1))
        // Far enough apart that calls which did not replace each other would write separately.
        for _ in 0..<3 {
            schedule.writeAfterPause()
            try await Task.sleep(for: .milliseconds(50))
        }
        for _ in 0..<500 where log.finishes == 0 { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(300))
        #expect(log.writes == 1)
    }

    @Test func goingToTheBackgroundLetsARunningWriteEndWithoutAnother() async {
        let log = Log()
        let schedule = makeSchedule(log)
        log.duringWrite = { pass in
            guard pass == 1 else { return }
            schedule.flushInBackground(taskName: "Test")
            for _ in 0..<10 { await Task.yield() }
        }
        await schedule.writeNow()
        #expect(log.writes == 1 && log.finishes == 1)
    }

    @Test func aCancelledWriteNeverRuns() async throws {
        let log = Log()
        let schedule = makeSchedule(log, debounce: .milliseconds(20))
        #expect(!schedule.cancelPending())

        schedule.writeAfterPause()
        #expect(schedule.cancelPending())
        #expect(!schedule.cancelPending())
        try await Task.sleep(for: .milliseconds(100))
        #expect(log.writes == 0)
        #expect(log.finishes == 0)
    }

    @Test func callsDuringAWriteShareOneMorePass() async {
        let log = Log()
        let schedule = makeSchedule(log)
        var entered = 0
        var joined: [Task<Void, Never>] = []
        var writesWhenJoinedReturned: [Int] = []
        log.duringWrite = { pass in
            guard pass == 1 else { return }
            for _ in 0..<2 {
                joined.append(
                    Task {
                        entered += 1
                        await schedule.writeNow()
                        writesWhenJoinedReturned.append(log.writes)
                    })
            }
            while entered < 2 { await Task.yield() }
        }

        await schedule.writeNow()
        for task in joined { await task.value }
        log.duringWrite = { _ in }
        #expect(log.writes == 2)
        #expect(log.finishes == 1)
        // Neither returned before the pass that holds its change.
        #expect(writesWhenJoinedReturned == [2, 2])
    }

    @Test func aCallJustAfterTheLastPassStillGetsItsOwn() async {
        let log = Log()
        let schedule = makeSchedule(log)
        var late: Task<Void, Never>?
        // The pass ends without suspending, so the call runs once the passes have stopped but before
        // the first `writeNow` resumes.
        log.duringWrite = { pass in
            if pass == 1 { late = Task { await schedule.writeNow() } }
        }

        await schedule.writeNow()
        await late?.value
        log.duringWrite = { _ in }
        #expect(log.writes == 2)
        #expect(log.finishes == 1)
    }

    @Test func eachSeparateWriteFinishesOnItsOwn() async {
        let log = Log()
        let schedule = makeSchedule(log)
        await schedule.writeNow()
        await schedule.writeNow()
        #expect(log.writes == 2)
        #expect(log.finishes == 2)
    }
}
