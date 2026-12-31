import XCTest
@testable import DeltiqCore

/// Review UI1-09: "Aktueller Messstand" zeigt gespeicherte Werte statt neu berechneter.
final class CurrentBodyFatTests: XCTestCase {
    private let newer = Date(timeIntervalSince1970: 2_000)
    private let older = Date(timeIntervalSince1970: 1_000)

    func testAChosenValueWinsOverTheFormulas() {
        let reading = BodyCalculations.currentBodyFat(newestFirst: [
            (date: newer, selected: 17, navy: 20, deurenberg: 24),
        ])
        XCTAssertEqual(reading, BodyFatReading(percent: 17, source: .selected, date: newer))
    }

    func testAWeightOnlyEntryFallsBackToTheLastMeasuredValue() {
        let reading = BodyCalculations.currentBodyFat(newestFirst: [
            (date: newer, selected: nil, navy: nil, deurenberg: nil),
            (date: older, selected: nil, navy: 19, deurenberg: 23),
        ])
        XCTAssertEqual(reading, BodyFatReading(percent: 19, source: .navy, date: older))
    }

    func testAnEstimateIsOnlyUsedWhenNothingWasMeasured() {
        let reading = BodyCalculations.currentBodyFat(newestFirst: [
            (date: newer, selected: nil, navy: nil, deurenberg: 24),
            (date: older, selected: nil, navy: nil, deurenberg: 25),
        ])
        XCTAssertEqual(reading, BodyFatReading(percent: 24, source: .deurenberg, date: newer))
    }

    func testAnOlderEstimateIsNotPresentedAsCurrent() {
        XCTAssertNil(BodyCalculations.currentBodyFat(newestFirst: [
            (date: newer, selected: nil, navy: nil, deurenberg: nil),
            (date: older, selected: nil, navy: nil, deurenberg: 25),
        ]))
        XCTAssertNil(BodyCalculations.currentBodyFat(newestFirst: []))
    }
}
