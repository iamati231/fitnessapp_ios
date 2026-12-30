import XCTest

/// Review PL1-02: "Plan bauen" ueber "+" bekommt kein `initialInput`; die erfassten Geraete kommen allein aus dem
/// mitgegebenen Profil (`Equipment.defaultWizardSelection`, dort getestet). Diese Tests pinnen die Verdrahtung.
final class PlanBuilderHomeGymPreselectionTests: XCTestCase {

    func testTheDefaultSelectionSeesTheStatedEquipment() throws {
        let source = try UISourceScan.contents(of: "Workout/PlanBuilderView.swift")
        let body = try XCTUnwrap(UISourceScan.functionBody(
            startingAt: "private func applyEquipmentDefaultIfNeeded()", in: source))
        XCTAssertTrue(body.contains("stated: preseededEquipmentProfile?.legacyEquipmentPreferences ?? []"))
    }

    func testThePlanListHandsOverTheProfile() throws {
        let source = try UISourceScan.contents(of: "Workout/PlansListView.swift")
        XCTAssertTrue(source.contains(
            "PlanBuilderView(preseededEquipmentProfile: equipmentPlanningContext.effectiveProfile)"))
    }
}
