import XCTest
@testable import DeltiqCore

/// PR-#316-Review Punkt 3 (Issue #314): Coverage fuer das gemeinsame
/// GIF-Eligibility-Gate, Voraussetzung laut Vorgabe fuer die Aktivierung von
/// `ExerciseEligibilityGate.isStrictGateActive`.
final class ExerciseEligibilityGateTests: XCTestCase {
    private func spec(
        name: String = "Testuebung",
        difficultyLevel: DifficultyLevel = .intermediate,
        equipmentRequirement: ExerciseRequirement? = nil,
        isDeactivated: Bool = false
    ) -> ExerciseTemplateSpec {
        ExerciseTemplateSpec(name: name, equipment: .bodyweight, primaryMuscle: .core,
                              difficultyLevel: difficultyLevel,
                              equipmentRequirement: equipmentRequirement,
                              isDeactivated: isDeactivated)
    }

    func testDeactivatedIsAlwaysIneligibleRegardlessOfOtherConditions() {
        let result = ExerciseEligibilityGate.evaluate(
            spec(isDeactivated: true),
            equipmentProfile: nil, allowedDifficulties: nil,
            gifFileName: { _ in "x.gif" }, gifFileIsBundled: { _ in true }
        )
        XCTAssertEqual(result, .ineligible(.deactivated))
    }

    func testNoGifMappingIsIneligibleInEvaluateButStillEligibleWhileGateIsNotStrict() {
        let result = ExerciseEligibilityGate.evaluate(
            spec(), equipmentProfile: nil, allowedDifficulties: nil,
            gifFileName: { _ in nil }
        )
        XCTAssertEqual(result, .ineligible(.noGifMapping))

        XCTAssertFalse(ExerciseEligibilityGate.isStrictGateActive,
                        "Vorgabe: Gate erst strikt aktivieren, wenn Coverage-Tests gruen sind")
        XCTAssertTrue(ExerciseEligibilityGate.isEligible(
            spec(), equipmentProfile: nil, allowedDifficulties: nil,
            gifFileName: { _ in nil }
        ), "Solange das Gate nicht strikt ist, darf fehlendes GIF-Mapping keine Uebung ausschliessen")
    }

    func testGifFileNotBundledIsIneligibleInEvaluateButStillEligibleWhileGateIsNotStrict() {
        let result = ExerciseEligibilityGate.evaluate(
            spec(), equipmentProfile: nil, allowedDifficulties: nil,
            gifFileName: { _ in "0001.gif" }, gifFileIsBundled: { _ in false }
        )
        XCTAssertEqual(result, .ineligible(.gifFileNotBundled))
        XCTAssertTrue(ExerciseEligibilityGate.isEligible(
            spec(), equipmentProfile: nil, allowedDifficulties: nil,
            gifFileName: { _ in "0001.gif" }, gifFileIsBundled: { _ in false }
        ))
    }

    func testEquipmentUnmetIsIneligibleEvenWhileGateIsNotStrict() {
        var profile = UserEquipmentProfile()
        profile.availability[.barbell] = .unavailable
        let result = ExerciseEligibilityGate.evaluate(
            spec(equipmentRequirement: .item(.barbell)),
            equipmentProfile: profile, allowedDifficulties: nil,
            gifFileName: { _ in "0001.gif" }, gifFileIsBundled: { _ in true }
        )
        XCTAssertEqual(result, .ineligible(.equipmentUnmet))
        XCTAssertFalse(ExerciseEligibilityGate.isEligible(
            spec(equipmentRequirement: .item(.barbell)),
            equipmentProfile: profile, allowedDifficulties: nil,
            gifFileName: { _ in "0001.gif" }, gifFileIsBundled: { _ in true }
        ), "Equipment-Bedingung ist von Anfang an aktiv (Bedingung 4), nicht erst mit isStrictGateActive")
    }

    func testNilEquipmentRequirementIsTriviallySatisfiedEvenWithAProfile() {
        var profile = UserEquipmentProfile()
        profile.availability[.barbell] = .unavailable
        let result = ExerciseEligibilityGate.evaluate(
            spec(equipmentRequirement: nil),
            equipmentProfile: profile, allowedDifficulties: nil,
            gifFileName: { _ in "0001.gif" }, gifFileIsBundled: { _ in true }
        )
        XCTAssertEqual(result, .eligible)
    }

    func testDifficultyOutOfRangeIsIneligibleEvenWhileGateIsNotStrict() {
        let result = ExerciseEligibilityGate.evaluate(
            spec(difficultyLevel: .advanced),
            equipmentProfile: nil, allowedDifficulties: [.beginner, .intermediate],
            gifFileName: { _ in "0001.gif" }, gifFileIsBundled: { _ in true }
        )
        XCTAssertEqual(result, .ineligible(.difficultyOutOfRange))
        XCTAssertFalse(ExerciseEligibilityGate.isEligible(
            spec(difficultyLevel: .advanced),
            equipmentProfile: nil, allowedDifficulties: [.beginner, .intermediate],
            gifFileName: { _ in "0001.gif" }, gifFileIsBundled: { _ in true }
        ))
    }

    func testDifficultyOutOfRangeIsIneligibleEvenWithNoGifMapping() {
        // Regression: Bedingungen 2/3 (GIF) sind inert, duerfen Bedingung 5
        // (Schwierigkeit) aber nicht verdecken, indem sie zuerst greifen und
        // `evaluate` vorzeitig per `.noGifMapping` zurueckkehren lassen --
        // genau das liess in der echten Bibliothek zu schwere Uebungen ohne
        // GIF-Mapping durch (CI-Fund PlanGeneratorTests/ExerciseAlternativeFinderTests).
        let result = ExerciseEligibilityGate.evaluate(
            spec(difficultyLevel: .advanced),
            equipmentProfile: nil, allowedDifficulties: [.beginner, .intermediate],
            gifFileName: { _ in nil }
        )
        XCTAssertEqual(result, .ineligible(.difficultyOutOfRange))
        XCTAssertFalse(ExerciseEligibilityGate.isEligible(
            spec(difficultyLevel: .advanced),
            equipmentProfile: nil, allowedDifficulties: [.beginner, .intermediate],
            gifFileName: { _ in nil }
        ), "Fehlendes GIF-Mapping darf eine zu schwere Uebung nicht trotzdem eligible machen")
    }

    func testEquipmentUnmetIsIneligibleEvenWithNoGifMapping() {
        var profile = UserEquipmentProfile()
        profile.availability[.barbell] = .unavailable
        XCTAssertFalse(ExerciseEligibilityGate.isEligible(
            spec(equipmentRequirement: .item(.barbell)),
            equipmentProfile: profile, allowedDifficulties: nil,
            gifFileName: { _ in nil }
        ), "Fehlendes GIF-Mapping darf eine Equipment-Luecke nicht verdecken")
    }

    func testAllConditionsSatisfiedIsEligible() {
        var profile = UserEquipmentProfile()
        profile.availability[.barbell] = .available
        let result = ExerciseEligibilityGate.evaluate(
            spec(difficultyLevel: .beginner, equipmentRequirement: .item(.barbell)),
            equipmentProfile: profile, allowedDifficulties: [.beginner],
            gifFileName: { _ in "0001.gif" }, gifFileIsBundled: { _ in true }
        )
        XCTAssertEqual(result, .eligible)
    }
}
