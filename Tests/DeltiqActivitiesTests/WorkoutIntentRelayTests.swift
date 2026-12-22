import XCTest
@testable import DeltiqActivities

@MainActor
final class WorkoutIntentRelayTests: XCTestCase {

    /// Einmaliges Fertig-Signal zwischen Test und laufendem Consumer-Task -
    /// ersetzt ein `Task.yield()`-basiertes "warte kurz, bis der Consumer
    /// den Wert verarbeitet hat", das auf langsamen/ueberlasteten CI-Runnern
    /// flaky war (Task-Scheduling liefert keine Reihenfolgegarantie).
    /// Gleiches Muster wie `SerialTaskQueueTests`/`ReminderSchedulerCallQueueTests`.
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

    /// Proves deterministically (no yield/timing assumption) that a command
    /// sent via `send(_:)` is delivered to a subscriber that was already
    /// listening via `subscribe()`.
    func testSendDeliversToPendingSubscriber() async {
        let relay = WorkoutIntentRelay()
        var received: [WorkoutIntentRelay.Command] = []
        let stream = relay.subscribe()
        let delivered = Signal()

        let consumer = Task {
            for await cmd in stream {
                received.append(cmd)
                await delivered.fire()
                break
            }
        }

        relay.send(.pause)
        await delivered.wait()
        await consumer.value

        XCTAssertEqual(received, [.pause])
    }

    func testSendWithNoSubscriberDoesNotCrash() {
        let relay = WorkoutIntentRelay()
        relay.send(.resume)  // must not crash
    }
}
