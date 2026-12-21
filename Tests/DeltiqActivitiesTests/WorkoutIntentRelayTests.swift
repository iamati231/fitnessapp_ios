import XCTest
@testable import DeltiqActivities

@MainActor
final class WorkoutIntentRelayTests: XCTestCase {

    func testSendDeliversToPendingSubscriber() async {
        let relay = WorkoutIntentRelay()
        var received: [WorkoutIntentRelay.Command] = []
        let stream = relay.subscribe()
        Task {
            for await cmd in stream { received.append(cmd); break }
        }
        await Task.yield()
        relay.send(.pause)
        await Task.yield()
        XCTAssertEqual(received, [.pause])
    }

    func testSendWithNoSubscriberDoesNotCrash() {
        let relay = WorkoutIntentRelay()
        relay.send(.resume)  // must not crash
    }
}
