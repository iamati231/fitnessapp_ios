import XCTest
@testable import DeltiqCore

/// Phase D Task 11: Strukturpruefung des Swap-Katalogs.
/// Kein inhaltlicher Auditanspruch — prueft Vollstaendigkeit und Konsistenz.
final class TemplateFocusVariantsCatalogTests: XCTestCase {

    // MARK: - Kandidaten muessen im Library-Katalog existieren

    func testAllCandidatesExistInLibrary() {
        var missing: [String] = []
        for (templateID, focusMap) in TemplateFocusVariants.swaps {
            for (focus, swapList) in focusMap {
                for swap in swapList {
                    for candidate in swap.candidates where ExerciseLibraryData.byName[candidate] == nil {
                        missing.append("\(templateID)/\(focus)/day\(swap.dayIndex): \(candidate)")
                    }
                }
            }
        }
        XCTAssertTrue(missing.isEmpty,
                      "Kandidaten nicht im Library-Katalog:\n" + missing.joined(separator: "\n"))
    }

    // MARK: - replaceAnyOf-Uebungen muessen im Template-Tag existieren

    func testAllReplaceTargetsExistInTemplate() {
        var mismatches: [String] = []
        for template in ProgramTemplates.all {
            guard let focusMap = TemplateFocusVariants.swaps[template.id] else { continue }
            let dayExercises = template.days.map { day in Set(day.exercises.map(\.name)) }
            for (focus, swapList) in focusMap {
                for swap in swapList {
                    guard swap.dayIndex < dayExercises.count else {
                        mismatches.append("\(template.id)/\(focus): dayIndex \(swap.dayIndex) >= \(dayExercises.count) Tage")
                        continue
                    }
                    for target in swap.replaceAnyOf where !dayExercises[swap.dayIndex].contains(target) {
                        mismatches.append("\(template.id)/\(focus)/day\(swap.dayIndex): '\(target)' nicht im Tag")
                    }
                }
            }
        }
        XCTAssertTrue(mismatches.isEmpty,
                      "Ziel-Uebungen nicht im Template-Tag:\n" + mismatches.joined(separator: "\n"))
    }

    // MARK: - Geschuetzte Positionen (0 und 1) werden nicht als Ziel aufgefuehrt

    func testNoSwapTargetsProtectedPositions() {
        var violations: [String] = []
        for template in ProgramTemplates.all {
            guard let focusMap = TemplateFocusVariants.swaps[template.id] else { continue }
            for (focus, swapList) in focusMap {
                for swap in swapList {
                    guard swap.dayIndex < template.days.count else { continue }
                    let exercises = template.days[swap.dayIndex].exercises
                    for target in swap.replaceAnyOf {
                        if let idx = exercises.firstIndex(where: { $0.name == target }), idx < 2 {
                            violations.append("\(template.id)/\(focus)/day\(swap.dayIndex): '\(target)' an Schutzposition \(idx)")
                        }
                    }
                }
            }
        }
        XCTAssertTrue(violations.isEmpty,
                      "Tauschziele an Schutzpositionen 0/1:\n" + violations.joined(separator: "\n"))
    }

    // MARK: - Stichprobe: full_body hat Eintraege fuer beide Fokus-Varianten

    func testFullBodyHasBothFocusVariants() {
        let map = TemplateFocusVariants.swaps["full_body"]
        XCTAssertNotNil(map?[.lowerBody], "full_body braucht .lowerBody-Eintraege")
        XCTAssertNotNil(map?[.upperBody], "full_body braucht .upperBody-Eintraege")
        XCTAssertFalse(map?[.lowerBody]?.isEmpty ?? true)
    }

    // MARK: - Exempt-Dict deckt bekannte Template-IDs ab

    func testKnownExemptTemplatesAreCovered() {
        let exempt = TemplateFocusVariants.exempt
        XCTAssertNotNil(exempt["powerlifting_5x5"])
        XCTAssertNotNil(exempt["powerlifting_3x5"])
        XCTAssertNotNil(exempt["bodyweight_mastery"])
        XCTAssertNotNil(exempt["hybrid_beginner"])
        XCTAssertNotNil(exempt["crossfit_weighted"])
        XCTAssertNotNil(exempt["kettlebell_beginner"])
    }
}
