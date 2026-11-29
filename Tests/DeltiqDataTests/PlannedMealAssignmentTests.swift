#if canImport(SwiftData)
import XCTest
@testable import DeltiqData
import DeltiqCore

@available(iOS 17.0, macOS 14.0, *)
final class PlannedMealAssignmentTests: XCTestCase {

    func testInit_clampsNegativePortionMultiplierToLowerBound() {
        let a = PlannedMealAssignment(recipeID: "r1", mealType: .lunch, portionMultiplier: -1)
        XCTAssertEqual(a.portionMultiplier, 0.5, "Negativer Multiplikator muss auf die dokumentierte Untergrenze geklemmt werden")
    }

    func testInit_clampsOversizedPortionMultiplierToUpperBound() {
        let a = PlannedMealAssignment(recipeID: "r1", mealType: .lunch, portionMultiplier: 50)
        XCTAssertEqual(a.portionMultiplier, 2.5, "Zu grosser Multiplikator muss auf die dokumentierte Obergrenze geklemmt werden")
    }

    func testInit_keepsValueWithinDocumentedRangeUnchanged() {
        let a = PlannedMealAssignment(recipeID: "r1", mealType: .lunch, portionMultiplier: 1.5)
        XCTAssertEqual(a.portionMultiplier, 1.5, "Werte innerhalb 0.5...2.5 duerfen nicht veraendert werden")
    }
}
#endif
