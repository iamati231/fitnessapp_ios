import XCTest
@testable import DeltiqCore

/// Review AN1-13: jede Aenderung der Tageswerte legte einen neuen Eintrag in den Einstellungen an.
final class NutritionInsightCacheTests: XCTestCase {

    func testOneTextPerDay() {
        var cache = NutritionInsightCache.storing("alt", day: 100, signature: "a", in: [:])
        cache = NutritionInsightCache.storing("neu", day: 100, signature: "b", in: cache)

        XCTAssertEqual(cache.count, 1)
        XCTAssertEqual(NutritionInsightCache.text(in: cache, day: 100, signature: "b"), "neu")
        XCTAssertNil(NutritionInsightCache.text(in: cache, day: 100, signature: "a"), "andere Werte, anderer Text")
        XCTAssertNil(NutritionInsightCache.text(in: cache, day: 101, signature: "b"))
    }

    func testOldDaysDropOut_butNeverTheOneJustStored() {
        var cache: [String: [String]] = [:]
        for day in 1...NutritionInsightCache.maximumDays {
            cache = NutritionInsightCache.storing("t", day: day * 86_400, signature: "s", in: cache)
        }
        cache = NutritionInsightCache.storing("frueher", day: 0, signature: "s", in: cache)

        XCTAssertEqual(cache.count, NutritionInsightCache.maximumDays)
        XCTAssertEqual(NutritionInsightCache.text(in: cache, day: 0, signature: "s"), "frueher")
        XCTAssertNil(NutritionInsightCache.text(in: cache, day: 86_400, signature: "s"), "der aelteste andere Tag geht")
    }
}
