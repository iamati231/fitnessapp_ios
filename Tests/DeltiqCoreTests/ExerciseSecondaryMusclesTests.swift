import XCTest
@testable import DeltiqCore

final class ExerciseSecondaryMusclesTests: XCTestCase {

    func testPrimaryRemovedFromSecondary() {
        // "barbell rear lunge" → [.glutes, .quads, .hamstrings, .calves]; primary = .quads
        let result = ExerciseSecondaryMuscles.filtered(for: "barbell rear lunge", excluding: .quads)
        XCTAssertEqual(result, [.glutes, .hamstrings, .calves])
        XCTAssertFalse(result.contains(.quads))
    }

    /// Review PR #317: Kniebeuge/Ausfallschritt/Kreuzheben belasten das Gesaess - das Ziel-Muskel-Feld des
    /// Datensatzes fehlte vorher in der Sekundaer-Liste, ein Plan mit Kniebeuge + RDL + Beinpresse galt als
    /// "Gesaess nicht trainiert".
    func testSquatLungeAndDeadliftFamilyLoadTheGlutes() {
        let keys = [
            "back squat", "front squat", "goblet squat", "hack squat", "barbell lunges", "dumbbell lunges",
            "bodyweight lunges", "barbell rear lunge", "dumbbell rear lunge", "leg press",
            "conventional deadlift", "bodyweight squat", "counterbalanced cable squat"
        ]
        for key in keys {
            let secondary = ExerciseSecondaryMuscles.byNormalizedName[key]
            XCTAssertNotNil(secondary, "\(key): kein Eintrag in der Sekundaermuskel-Tabelle")
            XCTAssertTrue(secondary?.contains(.glutes) ?? false, "\(key): Gesaess fehlt als Sekundaermuskel")
        }
    }

    /// Unabhaengige Pruefung PR #317: die 13 handgepflegten Schluessel oben liessen sieben Zeilen durch (Beinpresse 45°,
    /// Walking Ausfallschritt, Kreuzheben-KH-Varianten, tiefe/Front-Kniebeuge ...) - ein Builder-Plan, dessen einzige
    /// Beinpresse "45° Leg Press" ist, galt dann als "Gesaess nicht trainiert". Die Regel gilt deshalb fuer den GANZEN
    /// aktiven Katalog: jede Kniebeuge-/Ausfallschritt-/Beinpressen-/Kreuzheben-Variante belastet das Gesaess.
    func testEverySquatLungeLegPressAndDeadliftVariantInTheCatalogLoadsTheGlutes() {
        let family = ["squat", "lunge", "leg press", "deadlift", "good morning"]
        // Keine Gesaess-Last im Sinn der Regel: Quadrizeps-Isolation, Wadenheben an der Beinpresse, Rumpf-/Mobilitaetsuebung.
        let exempt: Set<String> = [
            "Sissy Squat", "Leg Press Calf Raise", "Sled Leg Press Calf Raise", "Kettlebell Turkish Get-Up (Squat Style)"
        ]
        let missing = ExerciseLibraryData.all.filter { spec in
            guard !spec.isDeactivated, !spec.isCardio, spec.primaryMuscle != .glutes, !exempt.contains(spec.name) else {
                return false
            }
            let key = ExerciseMediaProvider.normalizedKey(for: spec.name)
            guard family.contains(where: { key.contains($0) }) else { return false }
            return !(ExerciseSecondaryMuscles.byNormalizedName[key]?.contains(.glutes) ?? false)
        }.map(\.name)
        XCTAssertEqual(missing, [], "Kniebeuge-/Ausfallschritt-/Beinpressen-/Kreuzheben-Varianten ohne Gesaess als Sekundaermuskel")
    }

    /// Review PL2-17: Varianten ohne eigenen Eintrag verloren gegenueber ihrer Grunduebung das Volumen der
    /// Nebenmuskeln (Weighted Pull-Up statt Pull-Up: kein Bizeps).
    func testVariantsCarryTheSecondaryMusclesOfTheirBaseExercise() {
        let variants: [(variant: String, base: String)] = [
            ("Pull-Up (Neutral Grip)", "pull up"), ("Weighted Pull-Up", "pull up"),
            ("Band Assisted Pull-Up", "assisted pull up"),
            ("Lever Seated Row", "cable seated row"), ("Lever High Row", "cable seated row"),
            ("Smith Machine Bent-Over Row", "barbell bent over row"),
            ("Barbell Reverse-Grip Bent-Over Row", "barbell bent over row"),
            ("Cable One-Arm Pulldown", "cable pulldown"), ("Barbell Rack Pull", "conventional deadlift"),
            ("Lever Back Extension", "hyperextension"), ("Floor Back Extension", "hyperextension"),
            ("Nordic Curls", "lying leg curl"), ("Glute-Ham Raise (Bodyweight)", "lying leg curl"),
            ("Lever Kneeling Leg Curl", "lying leg curl"), ("Lying Band Leg Curl", "lying leg curl"),
            ("Standing Cable Leg Curl", "standing leg curl"),
            ("Cable Upright Row", "barbell upright row"), ("Dumbbell Upright Row", "barbell upright row"),
            ("Cable Shrug", "barbell shrug"), ("Lever Shrug", "barbell shrug"), ("Smith Machine Shrug", "barbell shrug"),
            ("Cable Rear Delt Row (Rope)", "reverse cable fly"), ("Band Reverse Fly", "dumbbell reverse fly"),
            ("Cable Incline Fly", "dumbbell incline fly"), ("Dumbbell Decline Fly", "dumbbell flat fly"),
            ("Band One-Arm Chest Press", "bench press"),
            ("Band Calf Raise", "barbell standing calf raise"),
            ("Dumbbell Single-Leg Calf Raise", "barbell standing calf raise"),
            ("Dumbbell Standing Calf Raise", "barbell standing calf raise"),
            ("Lever Standing Calf Raise", "barbell standing calf raise"),
            ("Single-Leg Band Calf Raise", "barbell standing calf raise"),
            ("Single-Leg Cable Calf Raise", "barbell standing calf raise"),
            ("Standing Cable Calf Raise", "barbell standing calf raise"),
            ("Lever Seated Calf Raise", "seated calf press")
        ]
        for (variant, base) in variants {
            XCTAssertNotNil(ExerciseLibraryData.byName[variant], "\(variant): nicht im Katalog")
            let expected = ExerciseSecondaryMuscles.byNormalizedName[base]
            XCTAssertNotNil(expected, "\(base): Grunduebung ohne Eintrag")
            XCTAssertEqual(
                ExerciseSecondaryMuscles.byNormalizedName[ExerciseMediaProvider.normalizedKey(for: variant)],
                expected, variant
            )
        }
    }

    /// Jede aktive Mehrgelenks-Kraftuebung traegt einen Eintrag - sonst waere ihre indirekte Last unsichtbar.
    /// Ausnahme: Sissy Squats sind eine Quadrizeps-Isolation im Mehrgelenks-Muster.
    func testEveryActiveMultiJointStrengthExerciseHasASecondaryEntry() {
        let allowed: Set<String> = ["Sissy Squat"]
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
