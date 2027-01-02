import XCTest
@testable import DeltiqCore

/// Review GE1-03: diese Übungen galten als gerätefrei, obwohl sie ein Zusatzgewicht, eine Stange oder eine Bank
/// brauchen. Wer "kein Gerät" bestätigt hatte, bekam sie vom Generator.
/// Bewusst frei bleiben "Glute Bridge (on Bench)" (Sofa oder Stuhl reichen, wie bei erhöhten Liegestützen) und
/// "Hyperextension" (steht in der gerätefreien Vorlage).
final class BodyweightEquipmentRequirementTests: XCTestCase {

    private func profile(_ availability: EquipmentAvailability) -> UserEquipmentProfile {
        var profile = UserEquipmentProfile()
        for item in EquipmentItem.allCases {
            profile.availability[item] = availability
            if availability == .available, item.supportsCount { profile.counts[item] = 2 }
        }
        return profile
    }

    private let needGear = [
        "Weighted Front Raise", "Weighted Crunch", "Weighted Cossack Squat", "Weighted Plank", "Weighted Russian Twist",
        "Hanging Straight Leg Raise", "Hanging Pike", "Captain's Chair Straight Leg Raise", "Suspended Split Squat",
        "Suspended Abdominal Fallout", "Roller Body Saw", "Standing Wheel Rollout", "Decline Sit-Up", "Decline Crunch"
    ]

    func testTheseExercisesNeedGear() throws {
        for name in needGear {
            let requirement = try XCTUnwrap(ExerciseLibraryData.byName[name]?.equipmentRequirement, name)
            XCTAssertFalse(requirement.evaluate(against: profile(.unavailable)).isSatisfied, name)
            XCTAssertTrue(requirement.evaluate(against: profile(.available)).isSatisfied, name)
        }
    }

    /// Box Squat braucht eine Bank oder Box, der Split Squat legt den hinteren Fuß auf eine Bank.
    func testBarbellBoxSquatAndSplitSquatNeedABench() throws {
        var noBench = profile(.available)
        noBench.availability[.flatBench] = .unavailable
        noBench.availability[.adjustableBench] = .unavailable
        for name in ["Barbell Box Squat", "Barbell Single-Leg Split Squat"] {
            let requirement = try XCTUnwrap(ExerciseLibraryData.byName[name]?.equipmentRequirement, name)
            XCTAssertFalse(requirement.evaluate(against: noBench).isSatisfied, name)
            XCTAssertTrue(requirement.evaluate(against: profile(.available)).isSatisfied, name)
        }
    }

    /// Damit neue Einträge nicht wieder als gerätefrei durchrutschen.
    func testNothingNamedAfterGearIsFree() {
        let nothing = profile(.unavailable)
        let free = ExerciseLibraryData.byName.values.filter { spec in
            ["Weighted", "Hanging", "Suspended", "Decline Sit", "Decline Crunch"].contains { spec.name.contains($0) }
                && spec.equipmentRequirement?.evaluate(against: nothing).isSatisfied == true
        }
        XCTAssertEqual(free.map(\.name).sorted(), [])
    }
}
