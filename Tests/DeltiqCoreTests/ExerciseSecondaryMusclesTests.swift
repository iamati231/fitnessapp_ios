import XCTest
@testable import DeltiqCore

final class ExerciseSecondaryMusclesTests: XCTestCase {

    func testPrimaryRemovedFromSecondary() {
        // "ausfallschritt ruckwarts lh" → [.glutes, .quads, .hamstrings, .calves]; primary = .quads
        let result = ExerciseSecondaryMuscles.filtered(for: "ausfallschritt ruckwarts lh", excluding: .quads)
        XCTAssertEqual(result, [.glutes, .hamstrings, .calves])
        XCTAssertFalse(result.contains(.quads))
    }

    /// Review PR #317: Kniebeuge/Ausfallschritt/Kreuzheben belasten das Gesaess - das Ziel-Muskel-Feld des
    /// Datensatzes fehlte vorher in der Sekundaer-Liste, ein Plan mit Kniebeuge + RDL + Beinpresse galt als
    /// "Gesaess nicht trainiert".
    func testSquatLungeAndDeadliftFamilyLoadTheGlutes() {
        let keys = [
            "kniebeuge", "front squat", "goblet squat", "hack squat", "ausfallschritte lh", "ausfallschritte kh",
            "ausfallschritte bw", "ausfallschritt ruckwarts lh", "ausfallschritt ruckwarts kh", "beinpresse",
            "kreuzheben konventionell", "kniebeuge bw", "kabel kniebeuge gegengewicht"
        ]
        for key in keys {
            let secondary = ExerciseSecondaryMuscles.byNormalizedName[key]
            XCTAssertNotNil(secondary, "\(key): kein Eintrag in der Sekundaermuskel-Tabelle")
            XCTAssertTrue(secondary?.contains(.glutes) ?? false, "\(key): Gesaess fehlt als Sekundaermuskel")
        }
    }

    /// Jede aktive Mehrgelenks-Kraftuebung traegt einen Eintrag - sonst waere ihre indirekte Last unsichtbar.
    /// Ausnahme: Sissy Squats sind eine Quadrizeps-Isolation im Mehrgelenks-Muster.
    func testEveryActiveMultiJointStrengthExerciseHasASecondaryEntry() {
        let allowed: Set<String> = ["Sissy Squats (BW)"]
        let missing = ExerciseLibraryData.all.filter {
            !$0.isDeactivated && !$0.isCardio && $0.planPattern.isMultiJoint
                && ExerciseSecondaryMuscles.byNormalizedName[ExerciseMediaProvider.normalizedKey(for: $0.name)] == nil
        }.map(\.name).filter { !allowed.contains($0) }
        XCTAssertEqual(missing, [], "Mehrgelenksuebungen ohne Sekundaermuskel-Eintrag")
    }

    func testOrderPreserved() {
        // Raw: [.quads, .hamstrings, .calves, .shoulders, .chest]
        // Excluding .core (not in list) → same order
        let raw = ExerciseSecondaryMuscles.byNormalizedName["burpees"]!
        let result = ExerciseSecondaryMuscles.filtered(for: "burpees", excluding: .core)
        XCTAssertEqual(result, raw.filter { $0 != .core })
    }

    func testNoDuplicatesInResult() {
        // All entries in the result must be unique.
        let allKeys = ExerciseSecondaryMuscles.byNormalizedName.keys
        for key in allKeys {
            let raw = ExerciseSecondaryMuscles.byNormalizedName[key]!
            if let primary = raw.first {
                let result = ExerciseSecondaryMuscles.filtered(for: key, excluding: primary)
                XCTAssertEqual(result.count, Set(result).count,
                               "duplicates in filtered result for '\(key)'")
            }
        }
    }

    func testMissingKeyReturnsEmpty() {
        let result = ExerciseSecondaryMuscles.filtered(for: "nonexistent exercise xyz", excluding: .chest)
        XCTAssertTrue(result.isEmpty)
    }

    func testPrimaryOnlyListReturnsEmpty() {
        // "beinstrecker liegend" → [.hamstrings]; excluding .hamstrings → []
        let result = ExerciseSecondaryMuscles.filtered(for: "beinstrecker liegend", excluding: .hamstrings)
        XCTAssertTrue(result.isEmpty)
    }
}
