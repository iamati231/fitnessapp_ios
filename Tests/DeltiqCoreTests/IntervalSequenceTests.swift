import Foundation
import XCTest
@testable import DeltiqCore

/// Review TR1-04/10: Abfolge der Intervall-Abschnitte und die vorab geplanten Signale.
final class IntervalSequenceTests: XCTestCase {

    private typealias Step = IntervalSequence.Step

    private func signals(
        _ phase: EnduranceIntervalPhase, round: Int = 1, remaining: Int, rounds: Int = 2,
        work: Int? = 60, rest: Int = 30, cooldown: Int = 120
    ) -> [IntervalSequence.Signal] {
        IntervalSequence.signals(
            from: Step(phase: phase, round: round), remainingSeconds: remaining, totalRounds: rounds,
            workSeconds: work, restSeconds: rest, cooldownSeconds: cooldown
        )
    }

    func testTheRunIsWarmupRoundsOfWorkAndRestThenCooldown() {
        var steps = [Step(phase: .warmup, round: 1)]
        while let next = IntervalSequence.step(after: steps[steps.count - 1], totalRounds: 2) {
            steps.append(next)
        }
        XCTAssertEqual(steps, [
            Step(phase: .warmup, round: 1),
            Step(phase: .work, round: 1), Step(phase: .rest, round: 1),
            Step(phase: .work, round: 2), Step(phase: .rest, round: 2),
            Step(phase: .cooldown, round: 2),
        ])
    }

    func testEveryUpcomingPhaseEndIsPlanned() {
        let planned = signals(.warmup, remaining: 100)

        XCTAssertEqual(planned.map(\.delaySeconds), [100, 160, 190, 250, 280, 400])
        XCTAssertEqual(planned.map { $0.next?.phase }, [.work, .rest, .work, .rest, .cooldown, nil])
        XCTAssertEqual(planned.map { $0.next?.round }, [1, 1, 2, 2, 2, nil])
    }

    func testAnUntimedWorkPhaseEndsThePlan() {
        let planned = signals(.warmup, remaining: 100, work: nil)

        XCTAssertEqual(planned.map(\.delaySeconds), [100], "die Belastung wartet auf Fertig")
        XCTAssertEqual(planned.first?.next, Step(phase: .work, round: 1))
    }

    func testFromARunningRestThePlanContinuesUntilTheNextUntimedWork() {
        let planned = signals(.rest, remaining: 12, work: nil)

        XCTAssertEqual(planned.map(\.delaySeconds), [12])
        XCTAssertEqual(planned.first?.next, Step(phase: .work, round: 2))
    }

    func testALongPlanKeepsTheNextSignalsAndTheFinish() {
        let planned = signals(.warmup, remaining: 100, rounds: 40)

        XCTAssertEqual(planned.count, IntervalSequence.maxSignals)
        XCTAssertEqual(planned.first?.delaySeconds, 100)
        XCTAssertNil(planned.last?.next, "das Ende bleibt angekuendigt")
    }

    func testWithoutCooldownOnlyTheFinishIsPlanned() {
        let planned = signals(.rest, round: 2, remaining: 30, cooldown: 0)

        XCTAssertEqual(planned.map(\.delaySeconds), [30])
        XCTAssertNil(planned.first?.next, "Ende statt Auslaufen ohne Dauer")
    }
}
