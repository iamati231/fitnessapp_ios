import XCTest
import DeltiqCore

/// Regression guard: every noEquipment alternative in ExerciseLibraryData.alternatives
/// must pass isCompatibleWith(.noEquipment). This catches future regressions where a
/// new alternative pointing to an equipment-requiring exercise (pull-up bar, bench, etc.)
/// is accidentally added for the noEquipment environment.
final class NoEquipmentAlternativesCompatibilityTests: XCTestCase {

    func testAllNoEquipmentAlternativesAreCompatible() {
        var failures: [String] = []
        for (source, envMap) in ExerciseLibraryData.alternatives {
            guard let altSlug = envMap[.noEquipment] else { continue }
            let altName = ExerciseLibraryData.bySlug[altSlug]?.name ?? altSlug
            let ok = ExerciseLibraryData.isCompatibleWith(exerciseName: altName, environment: .noEquipment)
            if !ok {
                failures.append("\(source) → \(altName)")
            }
        }
        XCTAssertTrue(failures.isEmpty,
            "noEquipment alternatives require equipment: \(failures.joined(separator: ", "))")
    }

    func testNoEquipmentAlternativesNeverPointToPullUpBarExercises() {
        // Hinweis: "Glute-Ham Raise (Bodyweight)" (Nachfolger von "Nordic Curls") steht bewusst NICHT hier --
        // benoetigt .machineStation statt .pullUpBar (Issue #314, unabhaengiges Review).
        let requiresFixation = ["Australian Pull-Up", "Pull-Up", "Wide-Grip Pull-Up",
                                "Chin-Up", "Nordic Curls",
                                "Towel Row (Doorframe)"]
        for (source, envMap) in ExerciseLibraryData.alternatives {
            if let altSlug = envMap[.noEquipment] {
                let altName = ExerciseLibraryData.bySlug[altSlug]?.name ?? altSlug
                XCTAssertFalse(requiresFixation.contains(altName),
                    "\(source): noEquipment maps to '\(altName)' which needs equipment")
            }
        }
    }

    func testGanzkörperHamstringExercisesHaveValidAlternatives() {
        let hamstringMachineExercises = ["Seated Leg Curl", "Lying Leg Curl",
                                          "Romanian Deadlift", "Dumbbell Romanian Deadlift",
                                          "Good Morning"]
        for name in hamstringMachineExercises {
            let resolution = ExerciseLibraryData.resolveAlternative(
                forExerciseName: name, targetEnvironment: .noEquipment)
            if case .swap(let spec) = resolution {
                XCTAssertTrue(ExerciseLibraryData.isCompatibleWith(
                    exerciseName: spec.name, environment: .noEquipment),
                    "\(name) resolved to '\(spec.name)' which is incompatible with noEquipment")
            } else if case .keep = resolution {
                XCTFail("\(name) has no valid noEquipment alternative (resolves to .keep)")
            }
        }
    }
}
