import XCTest
@testable import DeltiqCore

/// UI-Ticket ("Plan Bauen Schritt 3: Template-Layout und Übungsalternativen").
final class ExerciseAlternativeFinderTests: XCTestCase {

    // MARK: - P0 Evidenzbasierte Planung: Ranking statt Alphabet

    /// Jede Alternative ist mindestens so nah am Original wie die danach folgende (stabil nach Name bei Gleichstand), und
    /// hat ein Kandidat dasselbe Bewegungsmuster wie das Original, steht der erste Treffer nie mit einem anderen Muster.
    func testAlternativesAreRankedByClosenessToTheOriginalNotAlphabetically() {
        let pool: Set<Equipment> = [.barbell, .dumbbell, .machine, .cable, .bodyweight, .kettlebell, .band]
        var checkedOriginals = 0
        var rankedDiffersFromAlphabet = 0
        for original in ExerciseLibraryData.all where !original.isCardio && original.planPattern.isStrengthStimulus {
            let result = ExerciseAlternativeFinder.alternatives(
                for: original.name, equipmentPool: pool, maxExperience: .advanced, limit: 50
            )
            guard result.count >= 3 else { continue }
            checkedOriginals += 1
            let scores = result.map { ExerciseAlternativeFinder.rankScore($0, replacing: original) }
            for index in 1..<result.count {
                XCTAssertGreaterThanOrEqual(scores[index - 1], scores[index], "\(original.name): Ranking nicht absteigend")
                if scores[index - 1] == scores[index] {
                    XCTAssertLessThan(result[index - 1].name, result[index].name, "\(original.name): Gleichstand nicht nach Name")
                }
            }
            if result.contains(where: { $0.movementPattern == original.movementPattern }) {
                XCTAssertEqual(result[0].movementPattern, original.movementPattern, "\(original.name): bestes Muster zuerst")
            }
            if result.map(\.name) != result.map(\.name).sorted() { rankedDiffersFromAlphabet += 1 }
        }
        XCTAssertGreaterThan(checkedOriginals, 20, "genug Uebungen mit Alternativen geprueft")
        XCTAssertGreaterThan(rankedDiffersFromAlphabet, 0, "das Ranking muss sich tatsaechlich von der Alphabet-Reihenfolge unterscheiden")
    }

    /// Ein Spezialgeraet (Landmine/Smith/GHD ...) steht nie VOR einer sonst gleichwertigen Uebung mit gewoehnlichem Geraet.
    func testSpecialtyEquipmentIsNeverRankedAheadOfAnOtherwiseEquivalentOrdinaryExercise() {
        let specialty = UserEquipmentProfile.gymFullExcludedSpecialtyItems
        func isSpecialty(_ spec: ExerciseTemplateSpec) -> Bool {
            spec.equipmentRequirement?.referencedItems.contains(where: specialty.contains) ?? false
        }
        var comparedPairs = 0
        for original in ExerciseLibraryData.all where !original.isCardio && original.planPattern.isStrengthStimulus {
            let result = ExerciseAlternativeFinder.alternatives(
                for: original.name, equipmentPool: [.barbell, .dumbbell, .machine, .cable, .bodyweight, .kettlebell, .band],
                maxExperience: .advanced, limit: 50
            )
            for (index, first) in result.enumerated() where isSpecialty(first) {
                for later in result[(index + 1)...] where !isSpecialty(later) {
                    let sameKind = later.movementPattern == first.movementPattern && later.planPattern == first.planPattern
                        && later.difficultyLevel == first.difficultyLevel
                        && (ExerciseMediaProvider.gifFileName(forExerciseName: later.name) != nil)
                            == (ExerciseMediaProvider.gifFileName(forExerciseName: first.name) != nil)
                    comparedPairs += 1
                    XCTAssertFalse(sameKind, "\(original.name): Spezialgeraet \(first.name) vor gleichwertigem \(later.name)")
                }
            }
        }
        XCTAssertGreaterThan(comparedPairs, 0, "der Vergleich muss tatsaechlich Spezialgeraete sehen")
    }

    // MARK: - alternatives(for:equipmentPool:maxExperience:)

    func testAlternativesExcludesTheOriginalExerciseItself() {
        let result = ExerciseAlternativeFinder.alternatives(
            for: "Bench Press", equipmentPool: [.barbell, .dumbbell, .machine], maxExperience: .advanced
        )
        XCTAssertFalse(result.contains { $0.name == "Bench Press" })
    }

    func testAlternativesOnlyIncludesTheSameMuscleGroup() {
        let result = ExerciseAlternativeFinder.alternatives(
            for: "Bench Press",
            equipmentPool: [.barbell, .dumbbell, .machine, .bodyweight, .cable, .kettlebell],
            maxExperience: .advanced
        )
        XCTAssertFalse(result.isEmpty)
        XCTAssertTrue(result.allSatisfy { $0.primaryMuscle == .chest })
    }

    func testAlternativesOnlyIncludesEquipmentFromTheGivenPool() {
        let result = ExerciseAlternativeFinder.alternatives(
            for: "Bench Press", equipmentPool: [.dumbbell], maxExperience: .advanced
        )
        XCTAssertFalse(result.isEmpty)
        XCTAssertTrue(result.allSatisfy { $0.equipment == .dumbbell })
        XCTAssertTrue(result.contains { $0.name == "Dumbbell Bench Press" })
    }

    func testAlternativesRespectsTheMaximumExperienceLevel() {
        let result = ExerciseAlternativeFinder.alternatives(
            for: "Plank", equipmentPool: [.bodyweight], maxExperience: .beginner
        )
        XCTAssertTrue(result.contains { $0.name == "Crunches" })
        XCTAssertFalse(
            result.contains { $0.name == "Dragon Flag" },
            "Dragon Flag ist .advanced, darf bei maxExperience .beginner nicht erscheinen"
        )
    }

    func testAlternativesReturnsEmptyForACardioExercise() {
        let result = ExerciseAlternativeFinder.alternatives(
            for: "Easy Run", equipmentPool: [.bodyweight], maxExperience: .advanced
        )
        XCTAssertTrue(result.isEmpty, "Cardio-Uebungen duerfen keine Kraft-Alternativen vorschlagen (Trainingsart bleibt gewahrt)")
    }

    func testAlternativesReturnsEmptyForAnUnknownExerciseName() {
        let result = ExerciseAlternativeFinder.alternatives(
            for: "Ganz Erfundene Testuebung", equipmentPool: [.barbell, .dumbbell], maxExperience: .advanced
        )
        XCTAssertTrue(result.isEmpty)
    }

    func testAlternativesRespectsTheLimit() {
        let result = ExerciseAlternativeFinder.alternatives(
            for: "Bench Press",
            equipmentPool: [.barbell, .dumbbell, .machine, .bodyweight, .cable, .kettlebell],
            maxExperience: .advanced,
            limit: 2
        )
        XCTAssertLessThanOrEqual(result.count, 2)
    }

    // MARK: - adjustedSpec(replacing:with:)

    func testAdjustedSpecKeepsOriginalVolumeWhenTimeBasedMatches() {
        let original = ExerciseSpec(name: "Bench Press", sets: 4, repsMin: 6, repsMax: 8, restSeconds: 120)
        let target = ExerciseLibraryData.byName["Dumbbell Bench Press"]!

        let adjusted = ExerciseAlternativeFinder.adjustedSpec(replacing: original, with: target)

        XCTAssertEqual(adjusted.name, "Dumbbell Bench Press")
        XCTAssertEqual(adjusted.sets, 4)
        XCTAssertEqual(adjusted.repsMin, 6)
        XCTAssertEqual(adjusted.repsMax, 8)
        XCTAssertEqual(adjusted.restSeconds, 120)
    }

    /// UI-Ticket Punkt 3: Wiederholungen der Original-Uebung duerfen nicht
    /// blind als Sekunden fuer eine neu zeitbasierte Ersatz-Uebung
    /// uebernommen werden.
    func testAdjustedSpecResetsRepsRangeWhenSwitchingFromRepsToTimeBased() {
        let original = ExerciseSpec(name: "Crunches", sets: 3, repsMin: 15, repsMax: 20, restSeconds: 60)
        let target = ExerciseLibraryData.byName["Plank"]!

        let adjusted = ExerciseAlternativeFinder.adjustedSpec(replacing: original, with: target)

        XCTAssertEqual(adjusted.name, "Plank")
        XCTAssertNotEqual(adjusted.repsMin, 15, "15-20 Wiederholungen duerfen nicht als 15-20 Sekunden Haltezeit uebernommen werden")
        XCTAssertEqual(adjusted.sets, 3, "Saetze bleiben unabhaengig vom Uebungstyp gueltig")
        XCTAssertEqual(adjusted.restSeconds, 60, "Pause bleibt unabhaengig vom Uebungstyp gueltig")
    }

    func testAdjustedSpecResetsSecondsRangeWhenSwitchingFromTimeBasedToReps() {
        let original = ExerciseSpec(name: "Plank", sets: 3, repsMin: 45, repsMax: 45, restSeconds: 60)
        let target = ExerciseLibraryData.byName["Crunches"]!

        let adjusted = ExerciseAlternativeFinder.adjustedSpec(replacing: original, with: target)

        XCTAssertEqual(adjusted.name, "Crunches")
        XCTAssertNotEqual(adjusted.repsMax, 45, "45 Sekunden Haltezeit duerfen nicht als 45 Wiederholungen uebernommen werden")
    }

    func testAdjustedSpecPreservesSetsAndRestEvenAcrossATypeChange() {
        let original = ExerciseSpec(name: "Crunches", sets: 4, repsMin: 12, repsMax: 15, restSeconds: 75)
        let target = ExerciseLibraryData.byName["Plank"]!

        let adjusted = ExerciseAlternativeFinder.adjustedSpec(replacing: original, with: target)

        XCTAssertEqual(adjusted.sets, 4)
        XCTAssertEqual(adjusted.restSeconds, 75)
    }

    // MARK: - Issue #51 Punkt 2: baselineSubstitute — Ersatz-Schwierigkeit am tatsaechlichen Niveau

    /// "Wide Push-Up": explizites `baselineMinBand: .low`, Default-
    /// Schwierigkeit `.intermediate`. Fuer einen push:.veryLow-Nutzer (ein
    /// echter TEST-Befund, kein uebersprungener Test) durfte der Ersatz
    /// VORHER bis zur ORIGINAL-Schwierigkeit (.intermediate) reichen — das
    /// sagt nichts ueber das tatsaechliche Leistungsniveau dieses Nutzers
    /// aus. Jetzt muss er auf das Band-abgeleitete Maximum (.beginner)
    /// begrenzt sein.
    func testBaselineSubstituteCapsReplacementDifficultyByActualBandNotOriginalDifficulty() {
        let veryLowPush = BaselineBands(push: .veryLow, legs: .moderate, pull: .moderate,
                                        core: .moderate, cardio: .unknown)
        let blocked = ExerciseSpec(name: "Wide Push-Up", sets: 3, repsMin: 8, repsMax: 12, restSeconds: 60)
        let result = ExerciseAlternativeFinder.baselineSubstitute(blocked, bands: veryLowPush, equipmentPool: [.bodyweight])
        guard let substitute = result, let spec = ExerciseLibraryData.byName[substitute.name] else {
            return XCTFail("Expected an accessible .beginner chest substitute for a veryLow push band")
        }
        XCTAssertEqual(spec.difficultyLevel, .beginner,
            "Substitute for a veryLow-banded user must be capped at .beginner, not merely at the original's .intermediate difficultyLevel")
    }

    /// Gegenprobe: fuer einen high-gebandeten Nutzer darf derselbe Mechanismus
    /// nicht unnoetig einschraenken — "Wide Push-Up" selbst ist ja schon
    /// zugaenglich (high erfuellt .low), die Funktion gibt sie unveraendert zurueck.
    func testBaselineSubstituteDifficultyCapDoesNotAffectAlreadyAccessibleExercises() {
        let highPush = BaselineBands(push: .high, legs: .high, pull: .high, core: .high, cardio: .high)
        let spec = ExerciseSpec(name: "Wide Push-Up", sets: 3, repsMin: 8, repsMax: 12, restSeconds: 60)
        let result = ExerciseAlternativeFinder.baselineSubstitute(spec, bands: highPush, equipmentPool: [.bodyweight])
        XCTAssertEqual(result?.name, "Wide Push-Up", "Already-accessible exercises must pass through unchanged")
    }

    // MARK: - Audit-Fund: nil equipmentRequirement darf im strict-bodyweight-
    // und im profile-Pfad von findAccessibleAlternative nicht automatisch
    // als "keine Anforderung" durchgehen (ExerciseTemplateSpec.swift: "nil =
    // noch nicht erfasst — KEIN Hinweis auf 'keine Voraussetzung'").
    // `findAccessibleAlternative` ist `private` und ueber den oeffentlichen
    // `baselineSubstitute`-Pfad nicht zuverlaessig isoliert testbar (mehrere
    // unannotierte Bodyweight-Uebungen derselben Muskelgruppe konkurrieren
    // mit den hier zitierten Beispielen) - deshalb Source-Inspection, analog
    // zum etablierten Muster fuer private Implementierungsdetails in dieser
    // Codebase.
    private var alternativeFinderSource: String {
        get throws {
            try String(
                contentsOf: URL(fileURLWithPath: #filePath)
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                    .appendingPathComponent("Sources/DeltiqCore/Programs/ExerciseAlternativeFinder.swift"),
                encoding: .utf8
            )
        }
    }

    func testFindAccessibleAlternativeDoesNotTreatNilEquipmentRequirementAsNoRequirement() throws {
        let source = try alternativeFinderSource
        guard let start = source.range(of: "private static func findAccessibleAlternative("),
              let end = source.range(of: "\n    }", range: start.upperBound..<source.endIndex)
        else {
            return XCTFail("findAccessibleAlternative not found")
        }
        let body = source[start.upperBound..<end.lowerBound]

        XCTAssertFalse(body.contains(".requiresNoPhysicalItem) ?? true"),
            "strict-bodyweight check must not default an unannotated (nil) equipmentRequirement to 'needs no equipment'")
        XCTAssertFalse(body.contains("equipmentRequirement == nil\n                    || $0.equipmentRequirement!.evaluate"),
            "profile check must not let an unannotated (nil) equipmentRequirement bypass the actual evaluation")
    }

    /// "Long Run" ist `isCardio: true`, `primaryMuscle: .core` (Notbehelf-
    /// Platzhalter), ohne explizites `difficultyLevel` also `.intermediate`
    /// -> `effectiveBaselineMinBand == .low`. Ein `core: .veryLow`-Band
    /// erfuellt `.low` nicht - vor dem Fix wurde dadurch eine unpassende
    /// Core-Kraftuebung als Ersatz fuer einen Lauf vorgeschlagen.
    func testBaselineSubstituteNeverReplacesACardioExerciseEvenWhenItsCoreBandIsGated() {
        let veryLowCore = BaselineBands(push: .high, legs: .high, pull: .high, core: .veryLow, cardio: .high)
        let longRun = ExerciseSpec(name: "Long Run", sets: 1, repsMin: 1, repsMax: 1, restSeconds: 0, isCardio: true)
        let result = ExerciseAlternativeFinder.baselineSubstitute(longRun, bands: veryLowCore, equipmentPool: [.bodyweight])
        XCTAssertEqual(result?.name, "Long Run", "Cardio exercises must never be routed through the muscle-based baseline substitution")
    }

    // MARK: - Phase-2-Spezifikation (Issue #308): alternatives(...) profile-aware

    /// Vorher pruefte `alternatives` ausschliesslich die grobe `Equipment`-
    /// Kategorie - der manuelle "Übung ersetzen"-Dialog haette "Trap-Bar-
    /// Kreuzheben" (braucht eine Trap-Bar) auch ohne bestaetigte Trap-Bar
    /// vorgeschlagen, obwohl der automatische Generator sie bereits korrekt
    /// ausschliesst (`PlanGeneratorTests.testEquipmentProfileExcludesExercisesRequiringConfirmedUnavailableSpecialtyItems`).
    /// Nutzt bewusst NICHT mehr "T-Bar Row" als Beispiel: Issue #314 hat
    /// diese Uebung deaktiviert (keine fachlich korrekte GIF-Animation im
    /// Datensatz verfuegbar), seitdem faellt sie ueber den `!$0.isDeactivated`-
    /// Filter in `ExerciseAlternativeFinder` immer heraus, unabhaengig vom
    /// Equipment-Profil - sie kann die Confirmed-Equipment-Gating-Pruefung
    /// hier also nicht mehr sinnvoll demonstrieren.
    func testAlternativesExcludesSpecialtyItemExerciseWithoutConfirmedEquipment() {
        var profile = UserEquipmentProfile()
        profile.availability[.barbell] = .available
        profile.confirmRemainingAsUnavailable()
        let withoutTrapBar = ExerciseAlternativeFinder.alternatives(
            for: "Barbell One-Arm Bent-Over Row", equipmentPool: [.barbell], maxExperience: .advanced, profile: profile
        )
        XCTAssertFalse(withoutTrapBar.contains { $0.name == "Trap Bar Deadlift" },
                       "'Trap-Bar-Kreuzheben' braucht eine Trap-Bar, die hier bestaetigt nicht verfuegbar ist")
        profile.availability[.trapBar] = .available
        let withTrapBar = ExerciseAlternativeFinder.alternatives(
            for: "Barbell One-Arm Bent-Over Row", equipmentPool: [.barbell], maxExperience: .advanced, profile: profile
        )
        XCTAssertTrue(withTrapBar.contains { $0.name == "Trap Bar Deadlift" },
                      "'Trap-Bar-Kreuzheben' muss mit bestaetigter Trap-Bar als Alternative erscheinen")
    }

    /// `profile: nil` (Default) muss das bisherige, rein kategoriebasierte
    /// Verhalten unveraendert lassen - z.B. fuer Aufrufer, die (noch) kein
    /// Profil kennen.
    func testAlternativesWithNilProfileIgnoresEquipmentRequirement() {
        let result = ExerciseAlternativeFinder.alternatives(
            for: "Barbell One-Arm Bent-Over Row", equipmentPool: [.barbell], maxExperience: .advanced
        )
        XCTAssertTrue(result.contains { $0.name == "Trap Bar Deadlift" },
                      "ohne Profil (nil) darf die Trap-Bar-Anforderung nicht greifen")
    }

    /// Getrennt von den beiden Tests oben: beweist den `!$0.isDeactivated`-
    /// Filter isoliert, unabhaengig vom Equipment-Profil. "T-Bar Row" ist
    /// seit Issue #314 deaktiviert (keine fachlich korrekte GIF verfuegbar)
    /// und braucht ebenfalls Barbell+Landmine - mit BEIDEN bestaetigt
    /// verfuegbar wuerde die reine Equipment-Pruefung sie durchlassen; sie
    /// darf trotzdem nie als Alternative erscheinen.
    func testAlternativesNeverIncludesADeactivatedExerciseEvenWithFullyConfirmedEquipment() {
        var profile = UserEquipmentProfile()
        profile.availability[.barbell] = .available
        profile.availability[.landmine] = .available
        profile.confirmRemainingAsUnavailable()
        let result = ExerciseAlternativeFinder.alternatives(
            for: "Barbell One-Arm Bent-Over Row", equipmentPool: [.barbell], maxExperience: .advanced, profile: profile
        )
        XCTAssertFalse(result.contains { $0.name == "T-Bar Row" },
                       "'T-Bar Rudern' ist deaktiviert und darf trotz bestaetigter Landmine nie als Alternative erscheinen")
    }

    // MARK: - Issue #311: Baseline-Substitution darf keine Dubletten im Tag erzeugen

    /// Die Onboarding-Matrix (CI-Lauf 48316809382) fand 58 Template-Kombinationen
    /// (upper_lower, veryLow), in denen zwei gesperrte Uebungen derselben Muskelgruppe
    /// dieselbe "erste passende" Ersatzuebung bekamen: "Unterkoerper A (Kraft): Uebung doppelt".
    func testBaselineSubstituteSkipsNamesTheDayAlreadyCarries() throws {
        let everything = Set(Equipment.allCases)
        let veryLow = BaselineBands(push: .veryLow, legs: .veryLow, pull: .veryLow, core: .veryLow, cardio: .veryLow)
        let blocked = ExerciseLibraryData.all.filter { candidate in
            guard !candidate.isCardio, !candidate.isDeactivated,
                  let minBand = candidate.effectiveBaselineMinBand else { return false }
            return !veryLow.band(for: candidate.primaryMuscle).meetsMinimum(minBand)
        }
        let original = try XCTUnwrap(blocked.first)
        let spec = ExerciseSpec(name: original.name, sets: 3, repsMin: 8, repsMax: 12)

        let first = try XCTUnwrap(ExerciseAlternativeFinder.baselineSubstitute(spec, bands: veryLow, equipmentPool: everything))
        let second = try XCTUnwrap(ExerciseAlternativeFinder.baselineSubstitute(
            spec, bands: veryLow, equipmentPool: everything, avoiding: [first.name]
        ), "es gibt mehr als einen zugaenglichen Ersatz - ohne ihn waere die Matrix-Kombination ein Konflikt")
        XCTAssertNotEqual(first.name, second.name)
        XCTAssertNotEqual(second.name, original.name)
    }

    /// Ende-zu-Ende ueber den echten Template-Pfad: nach der Baseline-Substitution traegt kein
    /// Katalog-Tag dieselbe Uebung zweimal als Arbeitssatz, in keiner Einstufung. Gewollte
    /// Wiederholungen bleiben ausgenommen (wie im `PlanQualityAnalyzer`): Aufwaerm-/Ausklang-
    /// Eintraege gleichen Namens ("Warm-Up Walk") und Links-/Rechts-Paare in Zeitformat-Tagen.
    func testBaselineSubstitutionNeverIntroducesADuplicateExerciseIntoATemplateDay() {
        let profile = UserEquipmentProfile.gymFull
        for template in ProgramTemplates.all {
            for band in [BaselineBand.veryLow, .low, .moderate] {
                let bands = BaselineBands(push: band, legs: band, pull: band, core: band, cardio: band)
                let resolved = PlanSelectionResolver.resolve(
                    template: template, profile: profile,
                    context: SubstitutionContext(goal: template.targetGoals.first ?? .functional, experienceTrack: .experienced)
                ).withBaselineSubstitution(bands: bands)
                for day in resolved.days where day.timeFormat == nil {
                    let names = day.exercises.filter { $0.role == .workingSet }.map(\.name)
                    XCTAssertEqual(Set(names).count, names.count,
                                   "\(template.id)/\(day.name)/\(band): Uebung doppelt in \(names)")
                }
            }
        }
    }

    /// Review PR #317: in Zeitformat-Tagen sind gleichnamige Paare gewollt (EMOM-Snatch zweimal,
    /// Windmill links/rechts). Die Dubletten-Vermeidung darf sie bei einer Baseline-Sperre nicht in zwei
    /// verschiedene Uebungen aufspalten oder eine Seite streichen: beide Seiten bekommen denselben Ersatz.
    func testBaselineSubstitutionKeepsSameNamePairsOfTimedDaysTogether() {
        let veryLow = BaselineBands(push: .veryLow, legs: .veryLow, pull: .veryLow, core: .veryLow, cardio: .veryLow)
        var pairsChecked = 0
        for template in ProgramTemplates.all {
            let resolved = PlanSelectionResolver.resolve(
                template: template, profile: .gymFull,
                context: SubstitutionContext(goal: template.targetGoals.first ?? .functional, experienceTrack: .experienced)
            )
            let substituted = resolved.withBaselineSubstitution(bands: veryLow)
            var pool = Set<Equipment>(resolved.days.flatMap { day in
                day.exercises.compactMap { ExerciseLibraryData.byName[$0.name]?.equipment }
            })
            pool.insert(.bodyweight)
            for (before, after) in zip(resolved.days, substituted.days) where before.timeFormat != nil {
                for (name, occurrences) in Dictionary(grouping: before.exercises, by: \.name) where occurrences.count > 1 {
                    pairsChecked += 1
                    let expected = ExerciseAlternativeFinder.baselineSubstitute(
                        occurrences[0], bands: veryLow, equipmentPool: pool,
                        profile: resolved.equipmentSnapshot, avoiding: []
                    )
                    let label = "\(template.id)/\(before.name)/\(name)"
                    if let expected {
                        XCTAssertGreaterThanOrEqual(
                            after.exercises.filter { $0.name == expected.name }.count, occurrences.count,
                            "\(label): beide Seiten des Paares brauchen denselben Ersatz '\(expected.name)'")
                    } else {
                        XCTAssertFalse(after.exercises.contains { $0.name == name },
                                       "\(label): ohne Ersatz darf keine Seite stehen bleiben")
                    }
                }
            }
        }
        XCTAssertGreaterThanOrEqual(pairsChecked, 2, "kettlebell_advanced (Snatch) und kettlebell_complexes (Windmill) muessen erfasst sein")
    }

    // MARK: - Phase 5 (Issue #312): dieselben Pool-Regeln wie der Generator

    /// Phase 3 hat Dehnungen und Konditionierungsdrills aus Kraftplaenen entfernt
    /// (`PlanGenerator.strengthPool`) - der manuelle "Übung ersetzen"-Dialog bot sie
    /// trotzdem als Alternative an (z.B. eine Dehnung fuer eine Kniebeuge).
    func testAlternativesNeverOfferStretchesOrConditioningDrillsForAStrengthExercise() {
        let everything = Set(Equipment.allCases)
        XCTAssertTrue(ExerciseLibraryData.all.contains { $0.planPattern == .stretch },
                      "ohne Dehnungen im Katalog waere dieser Test leer")
        for original in ExerciseLibraryData.all where !original.isCardio && original.planPattern.isStrengthStimulus {
            let result = ExerciseAlternativeFinder.alternatives(
                for: original.name, equipmentPool: everything, maxExperience: .advanced, limit: 10_000
            )
            XCTAssertTrue(result.allSatisfy { $0.planPattern.isStrengthStimulus },
                          "\(original.name): Dehnung/Konditionierung darf keine Alternative sein")
        }
    }

    /// Ein Notnagel-Pool ohne echte Krafttraining-Uebung (Original ist selbst
    /// Konditionierung) behaelt seine Geschwister - sonst gaebe es dort nie eine Alternative.
    func testAConditioningExerciseKeepsItsConditioningSiblings() throws {
        let everything = Set(Equipment.allCases)
        let conditioning = ExerciseLibraryData.all.filter {
            !$0.isCardio && !$0.isDeactivated && $0.planPattern == .conditioning
        }
        let original = try XCTUnwrap(conditioning.first { candidate in
            conditioning.contains { $0.name != candidate.name && $0.primaryMuscle == candidate.primaryMuscle }
        })
        let result = ExerciseAlternativeFinder.alternatives(
            for: original.name, equipmentPool: everything, maxExperience: .advanced, limit: 10_000
        )
        XCTAssertTrue(result.contains { $0.planPattern == .conditioning })
    }

    /// `baselineBands` filtert wie `PlanGenerator.strengthPool`: niemand bekommt manuell eine
    /// Uebung angeboten, deren Mindest-Einstufung er nicht erfuellt; ohne Bands (nil) bleibt
    /// das bisherige Verhalten unveraendert.
    func testAlternativesRespectTheBaselineBands() {
        let everything = Set(Equipment.allCases)
        let veryLow = BaselineBands(push: .veryLow, legs: .veryLow, pull: .veryLow, core: .veryLow, cardio: .veryLow)
        var shrankForSomeExercise = false
        for original in ExerciseLibraryData.all where !original.isCardio {
            let unrestricted = ExerciseAlternativeFinder.alternatives(
                for: original.name, equipmentPool: everything, maxExperience: .advanced, limit: 10_000
            )
            let restricted = ExerciseAlternativeFinder.alternatives(
                for: original.name, equipmentPool: everything, maxExperience: .advanced,
                baselineBands: veryLow, limit: 10_000
            )
            for spec in restricted {
                if let minBand = spec.effectiveBaselineMinBand {
                    XCTAssertTrue(veryLow.band(for: spec.primaryMuscle).meetsMinimum(minBand),
                                  "\(spec.name) verlangt \(minBand), der Nutzer erfuellt das nicht")
                }
            }
            if restricted.count < unrestricted.count { shrankForSomeExercise = true }
        }
        XCTAssertTrue(shrankForSomeExercise, "kein Katalogeintrag mit Mindest-Einstufung - Test waere leer")
    }

    // MARK: - Phase 5 (Audit C6a/C7): der Tag und das Ziel bestimmen Angebot und Vorgabe

    func testAlternativesNeverOfferAnExerciseTheDayAlreadyCarries() throws {
        let pool: Set<Equipment> = [.barbell, .dumbbell, .machine, .cable, .bodyweight]
        let all = ExerciseAlternativeFinder.alternatives(for: "Bench Press", equipmentPool: pool, maxExperience: .advanced, limit: 500)
        let carried = try XCTUnwrap(all.first { $0.name == "Dumbbell Bench Press" }, "Testvoraussetzung: Bankdruecken (KH) ist normalerweise eine Alternative")

        let withSibling = ExerciseAlternativeFinder.alternatives(
            for: "Bench Press", equipmentPool: pool, maxExperience: .advanced,
            alongside: [ExerciseSpec(name: "Bench Press", sets: 3, repsMin: 8, repsMax: 12), ExerciseSpec(name: carried.name, sets: 3, repsMin: 8, repsMax: 12)], limit: 500
        )

        XCTAssertFalse(withSibling.contains { $0.name == carried.name }, "eine Uebung, die der Tag schon traegt, darf nicht erneut angeboten werden")
        XCTAssertEqual(withSibling.count, all.count - 1, "alle uebrigen Kandidaten bleiben erhalten")
    }

    func testAlternativesAreUnchangedWithoutSiblings() {
        let pool: Set<Equipment> = [.barbell, .dumbbell, .machine]
        XCTAssertEqual(
            ExerciseAlternativeFinder.alternatives(for: "Bench Press", equipmentPool: pool, maxExperience: .advanced),
            ExerciseAlternativeFinder.alternatives(for: "Bench Press", equipmentPool: pool, maxExperience: .advanced, alongside: [])
        )
    }

    func testUnitSwitchToRepsUsesTheRepRangeOfTheDaysOtherStrengthExercises() {
        // Ausdauer-Tag: 12-18 Wdh. (PlanGenerator.strengthVolume) - ein getauschtes Crunches bekam fest 8-12.
        let original = ExerciseSpec(name: "Plank", sets: 3, repsMin: 40, repsMax: 60, restSeconds: 45)
        let siblings = [
            original,
            ExerciseSpec(name: "Back Squat", sets: 3, repsMin: 12, repsMax: 18, restSeconds: 45)
        ]
        let adjusted = ExerciseAlternativeFinder.adjustedSpec(
            replacing: original, with: ExerciseLibraryData.byName["Crunches"]!, alongside: siblings
        )
        XCTAssertEqual(adjusted.repsMin, 12)
        XCTAssertEqual(adjusted.repsMax, 18)
        XCTAssertFalse(adjusted.isTimeBased)
    }

    func testUnitSwitchToHoldUsesTheGeneratorsExperienceHoldSeconds() {
        let original = ExerciseSpec(name: "Crunches", sets: 3, repsMin: 12, repsMax: 18, restSeconds: 45)
        for level in [DifficultyLevel.beginner, .intermediate, .advanced] {
            let adjusted = ExerciseAlternativeFinder.adjustedSpec(
                replacing: original, with: ExerciseLibraryData.byName["Plank"]!, experience: level
            )
            let expected = PlanGenerator.holdSeconds(for: level)
            XCTAssertEqual(adjusted.repsMin, expected.min, "\(level)")
            XCTAssertEqual(adjusted.repsMax, expected.max, "\(level)")
            XCTAssertTrue(adjusted.isTimeBased)
        }
    }

    func testUnitSwitchKeepsTheNeutralDefaultsWithoutAnyHint() {
        let toHold = ExerciseAlternativeFinder.adjustedSpec(
            replacing: ExerciseSpec(name: "Crunches", sets: 3, repsMin: 15, repsMax: 20),
            with: ExerciseLibraryData.byName["Plank"]!
        )
        XCTAssertEqual([toHold.repsMin, toHold.repsMax], [30, 30])
        let toReps = ExerciseAlternativeFinder.adjustedSpec(
            replacing: ExerciseSpec(name: "Plank", sets: 3, repsMin: 45, repsMax: 45),
            with: ExerciseLibraryData.byName["Crunches"]!
        )
        XCTAssertEqual([toReps.repsMin, toReps.repsMax], [8, 12])
    }

    func testUnitSwitchIgnoresTimeBasedAndCardioSiblingsAsRepHints() {
        let original = ExerciseSpec(name: "Plank", sets: 3, repsMin: 40, repsMax: 60)
        let siblings = [
            original,
            ExerciseSpec(name: "Side Plank", sets: 3, repsMin: 30, repsMax: 45),
            ExerciseSpec(name: "Easy Run", sets: 1, repsMin: 1, repsMax: 1, isCardio: true)
        ]
        let adjusted = ExerciseAlternativeFinder.adjustedSpec(
            replacing: original, with: ExerciseLibraryData.byName["Crunches"]!, alongside: siblings
        )
        XCTAssertEqual([adjusted.repsMin, adjusted.repsMax], [8, 12], "Sekunden-Vorgaben duerfen nicht als Wiederholungen uebernommen werden")
    }

    // MARK: - Audit S10-02: der leichtere Ersatz bleibt dieselbe Bewegung

    private var veryLowBands: BaselineBands {
        BaselineBands(push: .veryLow, legs: .veryLow, pull: .veryLow, core: .veryLow, cardio: .unknown)
    }

    private func substituteAtVeryLow(_ name: String) -> ExerciseTemplateSpec? {
        let spec = ExerciseSpec(name: name, sets: 3, repsMin: 8, repsMax: 12, restSeconds: 60)
        return ExerciseAlternativeFinder.baselineSubstitute(
            spec, bands: veryLowBands, equipmentPool: Set(Equipment.allCases))
            .flatMap { ExerciseLibraryData.byName[$0.name] }
    }

    /// Vorher gewann die erste leichte Uebung desselben Muskels im Katalog:
    /// Shrugs statt Schulterdruecken, Flys statt Bankdruecken.
    func testBaselineSubstituteKeepsTheMovementWhenOneExists() {
        var checked = 0
        // Der High Pull ist ein Zug, und unannotierte Rueckenuebungen haben gar
        // kein Muster: dort bleibt es bei der bisherigen Wahl.
        for original in ExerciseLibraryData.all
        where !original.isCardio && !original.isDeactivated && original.name != "Kettlebell Sumo High Pull"
            && !(original.primaryMuscle == .back && original.movementPattern == nil) {
            guard let substitute = substituteAtVeryLow(original.name), substitute.name != original.name
            else { continue }
            checked += 1
            guard substitute.planPattern != original.planPattern else { continue }
            let sameMovement = ExerciseLibraryData.all.filter {
                $0.name != original.name && !$0.isCardio && !$0.name.contains("Rotation")
                    && !($0.planPattern == .verticalPush && $0.equipment == .bodyweight)
                    && $0.primaryMuscle == original.primaryMuscle && $0.planPattern == original.planPattern
                    && (original.movementPattern == nil || $0.movementPattern == original.movementPattern)
                    && ($0.effectiveBaselineMinBand.map { veryLowBands.band(for: original.primaryMuscle).meetsMinimum($0) } ?? true)
                    && ExerciseEligibilityGate.isEligible($0, equipmentProfile: nil, allowedDifficulties: [.beginner])
            }
            XCTAssertEqual(sameMovement.map(\.name), [], "\(original.name) wird zu \(substitute.name)")
        }
        XCTAssertGreaterThan(checked, 0, "der Test muss echte Ersetzungen pruefen")
    }

    /// Gibt es die Bewegung nicht in leicht, bleibt es beim selben Muskel, statt
    /// die Uebung zu streichen (Hueftbeuge ohne Last, Kettlebell-Snatch).
    func testBaselineSubstituteFallsBackToTheSameMuscle() {
        for name in ["Romanian Deadlift", "Kettlebell Snatch"] {
            let original = ExerciseLibraryData.byName[name]
            let substitute = substituteAtVeryLow(name)
            XCTAssertNotNil(substitute, "\(name) faellt ersatzlos weg")
            XCTAssertEqual(substitute?.primaryMuscle, original?.primaryMuscle, name)
        }
    }

    /// Aussenrotation zaehlt im Katalog als Schulterdruecken, ersetzt aber
    /// keins, und ein Pike Push-up ist nicht leichter als eine Presse: dann
    /// bleibt die bisherige Wahl.
    func testBaselineSubstituteForAPressWithoutALoadablePressKeepsThePreviousChoice() {
        // Mit Kabelzug stand der Pike Push-up schon immer vorne im Katalog.
        for (pool, previous) in [(Set<Equipment>([.dumbbell, .bodyweight]), "Lateral Raise"),
                                 ([.cable, .bodyweight], "Pike Push-up")] {
            for name in ["Dumbbell Shoulder Press", "Standing Overhead Press"] {
                let press = ExerciseSpec(name: name, sets: 3, repsMin: 8, repsMax: 12, restSeconds: 60)
                XCTAssertEqual(ExerciseAlternativeFinder.baselineSubstitute(
                    press, bands: veryLowBands, equipmentPool: pool)?.name, previous, name)
            }
        }
    }

    /// Hinter `.isolation` steckt bei Rueckenuebungen ohne Zugmuster keine
    /// gemeinsame Bewegung: aus dem Pullover wurde eine Schulterblatt-Uebung.
    func testBaselineSubstituteForAPulloverIsNotAScapulaDrill() {
        let pullover = ExerciseSpec(name: "Dumbbell Pullover", sets: 3, repsMin: 8, repsMax: 12, restSeconds: 60)
        XCTAssertEqual(ExerciseAlternativeFinder.baselineSubstitute(
            pullover, bands: veryLowBands, equipmentPool: [.dumbbell, .bodyweight])?.name, "Dumbbell Deadlift")
    }

    func testBaselineSubstituteForAHighPullIsNotAPress() {
        XCTAssertEqual(substituteAtVeryLow("Kettlebell Sumo High Pull")?.planPattern, .isolation)
    }

    /// Gleich nah am Original: wer mit Gewicht drueckt, bekommt eine Presse mit
    /// Gewicht und nicht die Liegestuetze, die im Katalog weiter oben steht.
    func testBaselineSubstituteForAGymPressKeepsExternalLoad() {
        func substitute(_ name: String) -> String? {
            let press = ExerciseSpec(name: name, sets: 3, repsMin: 8, repsMax: 12, restSeconds: 60)
            return ExerciseAlternativeFinder.baselineSubstitute(
                press, bands: veryLowBands, equipmentPool: Set(Equipment.allCases), profile: .gymFull)?.name
        }
        for name in ["Bench Press", "Dumbbell Bench Press", "Incline Bench Press"] {
            XCTAssertEqual(substitute(name), "Machine Chest Press", name)
        }
        XCTAssertEqual(substitute("Push-Up"), "Knee Push-Up")
    }

    /// Die Smith Machine gehoert nicht zur Standard-Annahme fuer ein Studio.
    func testBaselineSubstituteForAPressNeverAssumesASmithMachine() {
        for name in ["Dumbbell Shoulder Press", "Standing Overhead Press"] {
            let press = ExerciseSpec(name: name, sets: 3, repsMin: 8, repsMax: 12, restSeconds: 60)
            XCTAssertEqual(ExerciseAlternativeFinder.baselineSubstitute(
                press, bands: veryLowBands, equipmentPool: [.barbell, .bodyweight, .cable, .dumbbell, .machine],
                profile: .gymAssumption)?.name, "Machine Shoulder Press", name)
        }
        for spec in ExerciseLibraryData.all where spec.name.contains("Smith") {
            XCTAssertEqual(spec.equipmentRequirement?.referencedItems.contains(.smithMachine), true, spec.name)
        }
    }

    /// Wechselt die erste Wahl die Bewegung, gewinnt die passendste Drueck-Variante
    /// und nicht die naechste im Katalog: ein Pike Push-up laesst sich nicht
    /// leichter machen als die Kurzhantelpresse, die er ersetzen soll.
    func testBaselineSubstituteForAPressCanBeLoadedLighter() {
        let substitute = substituteAtVeryLow("Dumbbell Shoulder Press")
        XCTAssertEqual(substitute?.planPattern, .verticalPush)
        XCTAssertNotEqual(substitute?.equipment, .bodyweight, substitute?.name ?? "-")
    }

    /// Eine Wahl, die schon dieselbe Bewegung war, bleibt wie bisher.
    func testBaselineSubstituteKeepsAChoiceThatAlreadyFits() {
        let squat = ExerciseSpec(name: "Back Squat", sets: 3, repsMin: 8, repsMax: 12, restSeconds: 60)
        XCTAssertEqual(ExerciseAlternativeFinder.baselineSubstitute(
            squat, bands: veryLowBands, equipmentPool: [.dumbbell, .bodyweight])?.name, "Goblet Squat")
    }

    /// Ein leerer Trainingstag blockiert die Uebernahme der Vorlage.
    func testBaselineSubstitutionEmptiesNoTemplateDay() {
        for template in ProgramTemplates.all {
            let selection = PlanSelectionResolver.resolve(
                template: template, profile: UserEquipmentProfile.gymFull,
                context: SubstitutionContext(goal: .hypertrophy, experienceTrack: .starter)
            ).withBaselineSubstitution(bands: veryLowBands)
            XCTAssertFalse(selection.hasCriticalConflict, template.id)
        }
    }
}
