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
        XCTAssertEqual(a.portionMultiplier, 5.0, "Zu grosser Multiplikator muss auf die dokumentierte Obergrenze geklemmt werden")
    }

    func testInit_keepsValueWithinDocumentedRangeUnchanged() {
        let a = PlannedMealAssignment(recipeID: "r1", mealType: .lunch, portionMultiplier: 1.5)
        XCTAssertEqual(a.portionMultiplier, 1.5, "Werte innerhalb 0.5...5.0 duerfen nicht veraendert werden")
    }

    func testInit_keepsEstablishedUpperBoundUnchanged() {
        // MealPlannerView.adjustPortion deckelt bei 5.0 - testPortionMaximum
        // konstruiert genau diesen Zustand direkt, ohne ueber den Stepper zu gehen.
        let a = PlannedMealAssignment(recipeID: "r1", mealType: .lunch, portionMultiplier: 5.0)
        XCTAssertEqual(a.portionMultiplier, 5.0, "Die reale, getestete Obergrenze 5.0 darf nicht weiter geklemmt werden")
    }
}
#endif
