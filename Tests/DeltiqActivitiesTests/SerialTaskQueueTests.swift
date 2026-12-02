import XCTest
@testable import DeltiqActivities

/// `SerialTaskQueue.chain` is the one shared implementation behind
/// `RestTimerActivityController.enqueue`, `TimedWorkoutActivityController.enqueue`
/// and `ReminderScheduler.CallQueue.run` (previously three hand-rolled copies
/// of the same tail-chaining recipe). `ReminderSchedulerCallQueueTests` still
/// covers the original Audit-Fund #250 regression at the `CallQueue` level;
/// this file ports the same convention to test the extracted helper directly,
/// so the two previously-untested callers (the Rest-Timer/TimedWorkout Live
/// Activities) get real coverage of the logic they now share too.
final class SerialTaskQueueTests: XCTestCase {

    private actor Recorder {
        private(set) var order: [Int] = []
        func record(_ value: Int) { order.append(value) }
    }

    /// Einmaliges Start/Fertig-Signal zwischen Test und laufender Operation -
    /// ersetzt ein Sleep-basiertes "warte kurz, bis Operation 1 laeuft", das
    /// auf langsamen/ueberlasteten CI-Runnern flaky waere.
    private actor Signal {
        private var isSignaled = false
        private var continuation: CheckedContinuation<Void, Never>?

        func wait() async {
            if isSignaled { return }
            await withCheckedContinuation { continuation = $0 }
        }

        func fire() {
            isSignaled = true
            continuation?.resume()
            continuation = nil
        }
    }

    /// Proves deterministically (no sleep/timing assumption) that two
    /// `chain(...)` calls issued back to back on the SAME `tail` — exactly
    /// how `RestTimerActivityController.enqueue`/`TimedWorkoutActivityController
    /// .enqueue` fire them synchronously from `@MainActor`, without awaiting
    /// the first — still run operation 2 only after operation 1 has actually
    /// finished, not merely after it was enqueued.
    func testChainRunsOverlappingCallsInEnqueueOrder() async {
        var tail: Task<Void, Never>?
        let recorder = Recorder()
        let started = Signal()
        let release = Signal()

        let first = SerialTaskQueue.chain(&tail) {
            await started.fire()
            await release.wait()
            await recorder.record(1)
        }

        // Wartet, bis Operation 1 tatsaechlich laeuft - das beweist, dass
        // `tail` bereits auf Operation 1s Task zeigt, BEVOR Operation 2 unten
        // ueberhaupt angemeldet wird.
        await started.wait()

        let second = SerialTaskQueue.chain(&tail) {
            await recorder.record(2)
        }

        await release.fire()

        await first.value
        await second.value

        let order = await recorder.order
        XCTAssertEqual(
            order, [1, 2],
            "chain(...) muss ueberlappende Aufrufe in Enqueue-Reihenfolge serialisieren, nicht in Fertigstellungs-Reihenfolge"
        )
    }

    func testChainsReturnedTaskCompletesOnlyAfterItsOwnOperationRan() async {
        var tail: Task<Void, Never>?
        let recorder = Recorder()
        let task = SerialTaskQueue.chain(&tail) { await recorder.record(1) }
        await task.value
        let order = await recorder.order
        XCTAssertEqual(order, [1], "chain(...)'s returned task must complete only after its own operation has run")
    }
}
