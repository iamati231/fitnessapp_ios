import XCTest
@testable import DeltiqCore

final class ChartLineStyleIndexTests: XCTestCase {

    func testFifteenLinesGetFifteenDifferentPairs() {
        let pairs = (0..<15).map { ChartLineStyleIndex.pair(forLine: $0, colors: 3, symbols: 5) }
        XCTAssertEqual(Set(pairs.map { "\($0.color)-\($0.symbol)" }).count, 15)
    }
}
