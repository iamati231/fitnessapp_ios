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

    /// P1-Review (Issue #314): ein bekanntes Profil + fehlendes
    /// `equipmentRequirement` ist jetzt der Fail-safe-Fall (NICHT erfuellt) --
    /// vorher faelschlich als "nichts zu pruefen, also erfuellt" behandelt
    /// (ersetzt `testNilEquipmentRequirementIsTriviallySatisfiedEvenWithAProfile`,
    /// die genau das noch als korrekt annahm).
    func testNilEquipmentRequirementIsIneligibleWhenAProfileIsKnown() {
        var profile = UserEquipmentProfile()
        profile.availability[.barbell] = .unavailable
        let result = ExerciseEligibilityGate.evaluate(
            spec(equipmentRequirement: nil),
            equipmentProfile: profile, allowedDifficulties: nil,
            gifFileName: { _ in "0001.gif" }, gifFileIsBundled: { _ in true }
        )
        XCTAssertEqual(result, .ineligible(.equipmentUnmet),
                        "Fehlende equipmentRequirement bei bekanntem Profil darf nicht als erfuellt gelten (P1-Review)")
    }

    /// Gegenstueck zum Test oben: OHNE bekanntes Profil (equipmentProfile:
    /// nil) bleibt die Equipment-Dimension komplett ungeprueft -- das ist ein
    /// anderer Fall als "Profil bekannt, aber equipmentRequirement fehlt".
    func testNilEquipmentRequirementIsEligibleWhenNoProfileIsKnown() {
        let result = ExerciseEligibilityGate.evaluate(
            spec(equipmentRequirement: nil),
            equipmentProfile: nil, allowedDifficulties: nil,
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

    // MARK: - P1-Review (Issue #314): isStrictGateActive als injizierbarer Parameter

    /// `isStrictGateActive` ist jetzt ein Parameter auf `isEligible` (Default =
    /// die globale Konstante) -- strikter und nicht-strikter Modus sind damit
    /// unabhaengig voneinander testbar, ohne globalen Zustand umzuschalten.
    func testNoGifMappingIsIneligibleWhenGateIsExplicitlyStrict() {
        XCTAssertFalse(ExerciseEligibilityGate.isEligible(
            spec(), equipmentProfile: nil, allowedDifficulties: nil,
            isStrictGateActive: true,
            gifFileName: { _ in nil }
        ), "Im strikten Modus darf fehlendes GIF-Mapping eine Uebung nicht mehr durchlassen")
    }

    func testGifFileNotBundledIsIneligibleWhenGateIsExplicitlyStrict() {
        XCTAssertFalse(ExerciseEligibilityGate.isEligible(
            spec(), equipmentProfile: nil, allowedDifficulties: nil,
            isStrictGateActive: true,
            gifFileName: { _ in "0001.gif" }, gifFileIsBundled: { _ in false }
        ), "Im strikten Modus darf eine nicht gebundelte GIF-Datei eine Uebung nicht mehr durchlassen")
    }

    func testAllConditionsSatisfiedIsEligibleEvenWhenGateIsExplicitlyStrict() {
        var profile = UserEquipmentProfile()
        profile.availability[.barbell] = .available
        XCTAssertTrue(ExerciseEligibilityGate.isEligible(
            spec(difficultyLevel: .beginner, equipmentRequirement: .item(.barbell)),
            equipmentProfile: profile, allowedDifficulties: [.beginner],
            isStrictGateActive: true,
            gifFileName: { _ in "0001.gif" }, gifFileIsBundled: { _ in true }
        ), "Der strikte Modus darf eine vollstaendig erfuellte Uebung nicht trotzdem ausschliessen")
    }

    func testIsStrictGateActiveParameterDefaultsToTheGlobalConstant() {
        // Ohne explizite Angabe verhaelt sich isEligible wie vorher -- der
        // neue Parameter aendert nichts am produktiven (nicht-strikten) Pfad.
        XCTAssertTrue(ExerciseEligibilityGate.isEligible(
            spec(), equipmentProfile: nil, allowedDifficulties: nil,
            gifFileName: { _ in nil }
        ))
    }

    // MARK: - P1-Review (Issue #314): Coverage-Test mit echtem Katalog

    /// Misst den ECHTEN heutigen Stand: wie viele aktive, nicht-Cardio-
    /// Katalogeintraege haetten im strikten Modus kein GIF-Mapping und
    /// wuerden verschwinden? `XCTExpectFailure` ist in der hier verfuegbaren
    /// XCTest-Variante nicht vorhanden (lokal verifiziert) -- deshalb statt
    /// einer "muss leer sein"-Erwartung ein REGRESSIONS-Ceiling: die Zahl
    /// darf nur SINKEN (bessere GIF-Abdeckung), nie steigen (das waere ein
    /// stiller Coverage-Rueckschritt). Sobald `missing.isEmpty` tatsaechlich
    /// zutrifft, hier auf `XCTAssertTrue(missing.isEmpty, ...)` umstellen und
    /// `isStrictGateActive` auf `true` setzen (Vorgabe woertlich: "erst
    /// aktivieren, wenn die Coverage-Tests erfolgreich sind").
    func testStrictModeCoverage_GifMappingGapDoesNotGrow() {
        let missing = ExerciseLibraryData.all
            .filter { !$0.isDeactivated && !$0.isCardio }
            .filter { ExerciseMediaProvider.gifFileName(forExerciseName: $0.name) == nil }
        // Realer Stand verifiziert am 2026-12-09 (lokales Script gegen
        // ExerciseLibraryData.swift + ExerciseGifOverrides.swift): 113 aktive
        // Nicht-Cardio-Uebungen ohne GIF -- Lizenzklaerung laut Vorgabe noch
        // nicht abgeschlossen, Ceiling spiegelt das bewusst wider.
        let knownGapCeiling = 113
        XCTAssertLessThanOrEqual(missing.count, knownGapCeiling,
                                  "GIF-Abdeckungsluecke ist auf \(missing.count) gewachsen (Ceiling \(knownGapCeiling)): \(missing.map(\.name).sorted())")
    }
}
