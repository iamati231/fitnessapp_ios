import XCTest
@testable import DeltiqCore

final class TimedLiveContentPausedTests: XCTestCase {

    func testPausedPhaseEncodesAndDecodes() throws {
        let content = TimedLiveContent(
            phase: .paused, clock: .frozen(seconds: 90),
            runStart: Date(), counter: 2
        )
        let data = try JSONEncoder().encode(content)
        let decoded = try JSONDecoder().decode(TimedLiveContent.self, from: data)
        XCTAssertEqual(decoded.phase, .paused)
        XCTAssertEqual(decoded.clock, .frozen(seconds: 90))
    }

    /// Global Constraint: der Rohwert muss stabil "paused" bleiben (Codable
    /// ueber App-Updates hinweg) - direkt geprueft statt nur ueber den
    /// Encode/Decode-Roundtrip oben impliziert.
    func testPausedRawValueIsStable() {
        XCTAssertEqual(TimedLiveContent.Phase.paused.rawValue, "paused")
    }
}
