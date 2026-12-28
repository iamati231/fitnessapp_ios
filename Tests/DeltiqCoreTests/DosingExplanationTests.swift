import XCTest
@testable import DeltiqCore

/// Issue #318 Punkt 6: lokalisierte Saetze zu Wiederholungen/Pausen/Reserve beim Planerstellen - fuer
/// Generator-Plaene (Wizard-Ergebnis) und Vorlagen (Vorschau). Die Saetze nennen nur eine Richtung je Ziel; dieser
/// Test haelt sie an `PlanGenerator.strengthVolume` fest, damit Text und Generator nicht auseinanderlaufen.
final class DosingExplanationTests: XCTestCase {

    private func input(
        goal: TrainingGoal?, track: ExperienceTrack? = nil, kinds: [TrainingTypeKind] = [.barbell],
        experience: DifficultyLevel = .intermediate, intensity: FirstWeekIntensity? = nil
    ) -> PlanGeneratorInput {
        PlanGeneratorInput(
            selections: kinds.map {
                PlanGeneratorTypeSelection(kind: $0, daysPerWeek: 3, sessionDurationMinutes: 60, experience: experience)
            },
            equipmentPreferences: [], usesFixedWeekdays: false, trainingGoal: goal, experienceTrack: track,
            firstWeekIntensity: intensity
        )
    }

    // MARK: - Schluessel

    func testEveryGoalGetsItsSentenceAndTheProgressionSentence() {
        for goal in TrainingGoal.allCases {
            XCTAssertEqual(
                DosingExplanation.keys(goal: goal, experienceTrack: nil),
                [DosingExplanation.goalKey(for: goal), DosingExplanation.reserveKey], "\(goal)"
            )
        }
        XCTAssertEqual(DosingExplanation.goalKey(for: .functional), DosingExplanation.goalKey(for: .hybrid),
                       "functional und hybrid teilen sich das Basis-Volumen des Generators")
        XCTAssertEqual(Set(TrainingGoal.allCases.map { DosingExplanation.goalKey(for: $0) }).count, 5)
        XCTAssertEqual(DosingExplanation.allKeys.count, 12, "5 Ziel-Saetze + Reserve + Wiedereinstieg + sanfter Start + Baseline + 3 Fokus-Schlussel")
    }

    func testOnlyReturnersGetTheComebackNote() {
        let others: [ExperienceTrack?] = [nil, .starter, .experienced]
        for track in others {
            XCTAssertFalse(DosingExplanation.keys(goal: .strength, experienceTrack: track).contains(DosingExplanation.returnerKey))
            // auch mit dem Wunsch "sanft": der Wiedereinstiegs-Satz gehoert allein dem Track
            XCTAssertFalse(DosingExplanation.keys(goal: .strength, experienceTrack: track, firstWeekIntensity: .veryEasy)
                .contains(DosingExplanation.returnerKey))
        }
        XCTAssertEqual(DosingExplanation.keys(goal: .strength, experienceTrack: .returner).last, DosingExplanation.returnerKey)
    }

    /// #318 Punkt 9: wer eine sanfte erste Woche wuenscht, bekommt die Dosis - und ihren Satz. Wer ohnehin Wiedereinsteiger
    /// ist, bekommt die Dosis nur einmal und deshalb nur den Wiedereinstiegs-Satz; die anderen Antworten sagen nichts.
    func testAGentleFirstWeekGetsItsOwnSentenceUnlessTheComebackSentenceAlreadyCoversIt() {
        let gentleKey = DosingExplanation.gentleStartKey
        let tracks: [ExperienceTrack?] = [nil, .starter, .experienced]
        for track in tracks {
            XCTAssertEqual(DosingExplanation.keys(goal: .strength, experienceTrack: track, firstWeekIntensity: .veryEasy).last, gentleKey)
        }
        let both = DosingExplanation.keys(goal: .strength, experienceTrack: .returner, firstWeekIntensity: .veryEasy)
        XCTAssertEqual(both.last, DosingExplanation.returnerKey)
        XCTAssertFalse(both.contains(gentleKey), "dieselbe Dosis wird nur einmal angewendet und nur einmal erklaert")

        let silent: [FirstWeekIntensity?] = [nil, .comfortablyChallenging, .knowMyBody]
        for intensity in silent {
            XCTAssertFalse(DosingExplanation.keys(goal: .strength, experienceTrack: .experienced, firstWeekIntensity: intensity).contains(gentleKey))
        }

        XCTAssertEqual(DosingExplanation.keys(for: input(goal: .hypertrophy, intensity: .veryEasy)).last, gentleKey, "Generator-Plan")
        XCTAssertFalse(DosingExplanation.keys(for: input(goal: .hypertrophy)).contains(gentleKey))
        XCTAssertEqual(
            DosingExplanation.keys(for: input(goal: .endurance, kinds: [.running], intensity: .veryEasy)), [],
            "ein reiner Laufplan hat auch bei sanftem Start keine Saetze zu erklaeren"
        )
        let strengthTemplate = ProgramTemplates.all.first { template in template.days.contains(where: \.hasPlainSets) }
        if let template = strengthTemplate {
            XCTAssertEqual(DosingExplanation.keys(for: template, experienceTrack: .experienced, firstWeekIntensity: .veryEasy).last, gentleKey, "Vorlage")
        } else {
            XCTFail("der Katalog hat Kraft-Vorlagen")
        }
    }

    func testGeneratorInputsFollowTheGeneratorsGoalFallbackAndCardioOnlyPlansGetNothing() {
        XCTAssertEqual(DosingExplanation.keys(for: input(goal: nil)),
                       DosingExplanation.keys(goal: .functional, experienceTrack: nil), "wie `trainingGoal ?? .functional`")
        XCTAssertEqual(
            DosingExplanation.keys(for: input(goal: .weightLoss, track: .returner)),
            [DosingExplanation.goalKey(for: .weightLoss), DosingExplanation.reserveKey, DosingExplanation.returnerKey]
        )
        XCTAssertEqual(DosingExplanation.keys(for: input(goal: .endurance, kinds: [.running])), [],
                       "ein reiner Laufplan hat keine Saetze/Wiederholungen zu erklaeren")
        XCTAssertFalse(DosingExplanation.keys(for: input(goal: .endurance, kinds: [.running, .barbell])).isEmpty)
    }

    func testTemplatesShowThePrimaryGoalSentenceUnlessTheyHaveNoSetsAndReps() {
        var shown = 0, skipped = 0
        for template in ProgramTemplates.all {
            let keys = DosingExplanation.keys(for: template, experienceTrack: nil)
            let hasStrengthDay = template.days.contains { day in
                day.timeFormat == nil && day.exercises.contains { !$0.isCardio && $0.role == .workingSet }
            }
            if hasStrengthDay {
                shown += 1
                XCTAssertEqual(keys, [DosingExplanation.goalKey(for: template.targetGoals.first ?? .hypertrophy),
                                      DosingExplanation.reserveKey], template.id)
            } else {
                skipped += 1
                XCTAssertTrue(keys.isEmpty, "\(template.id): Zeitformat-/Cardio-Vorlage ohne Saetze x Wiederholungen")
            }
        }
        XCTAssertGreaterThan(shown, 10, "die meisten Vorlagen sind Krafttraining")
        print("[DosingExplanation] Vorlagen mit Satz: \(shown), ohne (Zeitformat/Cardio): \(skipped)")
    }

    // MARK: - Text und Generator laufen nicht auseinander

    private struct Dose: Hashable { let repsMax: Int; let rest: Int; let rir: Float }

    /// Die (eine) Dosis, die der Generator allen Kraft-Uebungen mit Wiederholungen eines Plans gibt.
    private func dose(_ goal: TrainingGoal?, track: ExperienceTrack? = nil, experience: DifficultyLevel = .intermediate) -> Dose? {
        let working = PlanGenerator.generate(from: input(goal: goal, track: track, experience: experience)).days
            .flatMap(\.spec.exercises)
            .filter { !$0.isCardio && $0.role == .workingSet && ExerciseLibraryData.byName[$0.name]?.isTimeBased != true }
        let doses = Set(working.map { Dose(repsMax: $0.repsMax, rest: $0.restSeconds, rir: $0.targetRir) })
        XCTAssertEqual(doses.count, 1, "\(String(describing: goal)): alle Kraft-Uebungen teilen eine Dosis, gefunden: \(doses)")
        return doses.first
    }

    func testTheGoalSentencesDescribeWhatTheGeneratorPrescribes() throws {
        let strength = try XCTUnwrap(dose(.strength)), muscle = try XCTUnwrap(dose(.hypertrophy))
        let loss = try XCTUnwrap(dose(.weightLoss)), endurance = try XCTUnwrap(dose(.endurance))

        // "wenige" < "mittlere" < "hoehere" < "viele" Wiederholungen
        XCTAssertLessThan(strength.repsMax, muscle.repsMax)
        XCTAssertLessThan(muscle.repsMax, loss.repsMax)
        XCTAssertLessThan(loss.repsMax, endurance.repsMax)
        // "laengere" > "moderate" > "kuerzere" > "kurze" Pausen
        XCTAssertGreaterThan(strength.rest, muscle.rest)
        XCTAssertGreaterThan(muscle.rest, loss.rest)
        XCTAssertGreaterThan(loss.rest, endurance.rest)
        // Reserve waechst mit dem Ausdauer-Charakter des Ziels
        XCTAssertEqual([strength.rir, muscle.rir, loss.rir, endurance.rir], [1, 2, 3, 3.5])

        // `functional`, `hybrid` und "kein Ziel" teilen sich das Basis-Volumen und damit ihren Satz.
        let sharing: [TrainingGoal?] = [.functional, .hybrid, nil]
        for goal in sharing {
            XCTAssertEqual(dose(goal), muscle, "\(String(describing: goal))")
        }
    }

    /// An welcher Uebung sich die Dosis eines ungedrosselten Plans ablesen laesst: nicht Cardio und, bei
    /// Langhantel-Anfaengern, keine Grunduebung - die kommt als Lueckenfueller mit einer Wiederholung mehr Reserve.
    private func showsPlanDose(_ spec: ExerciseSpec, _ experience: DifficultyLevel) -> Bool {
        !spec.isCardio && !(experience == .beginner && PlanGenerator.barbellBasicNames.contains(spec.name))
    }

    /// Der Wiedereinstiegs-Satz ("ein Satz weniger, mindestens zwei, und eine Wiederholung mehr Reserve") gilt fuer
    /// jede Erfahrung und jedes Ziel des Generators.
    func testTheComebackSentenceDescribesTheGeneratorsReturnerDosing() {
        for experience in DifficultyLevel.allCases {
            for goal in TrainingGoal.allCases {
                let normal = PlanGenerator.generate(from: input(goal: goal, experience: experience)).days.flatMap(\.spec.exercises)
                let returner = PlanGenerator.generate(from: input(goal: goal, track: .returner, experience: experience)).days.flatMap(\.spec.exercises)
                let label = "\(experience)/\(goal)"
                guard let normalFirst = normal.first(where: { showsPlanDose($0, experience) }),
                      let returnerFirst = returner.first(where: { !$0.isCardio }) else {
                    return XCTFail("\(label): kein Kraft-Plan")
                }
                XCTAssertEqual(returnerFirst.sets, max(2, normalFirst.sets - 1), "\(label): Saetze")
                XCTAssertEqual(returnerFirst.targetRir, min(4.0, normalFirst.targetRir + 1.0), "\(label): RIR")
                XCTAssertEqual(Set(returner.filter { !$0.isCardio }.map(\.targetRir)), [returnerFirst.targetRir],
                               "\(label): eine Reserve, nie doppelt")
            }
        }
    }

    /// Der Satz zum sanften Start ("ein Satz weniger, mindestens zwei, und eine Wiederholung mehr Reserve") beschreibt
    /// dieselbe Dosis, die der Generator fuer `.veryEasy` verordnet - bei jeder Erfahrung und jedem Ziel.
    func testTheGentleSentenceDescribesTheGeneratorsDose() throws {
        for experience in DifficultyLevel.allCases {
            for goal in TrainingGoal.allCases {
                let label = "\(experience)/\(goal)"
                let normal = PlanGenerator.generate(from: input(goal: goal, experience: experience)).days.flatMap(\.spec.exercises)
                let gentle = PlanGenerator.generate(from: input(goal: goal, experience: experience, intensity: .veryEasy)).days.flatMap(\.spec.exercises)
                let normalFirst = try XCTUnwrap(normal.first { showsPlanDose($0, experience) }, "\(label): kein Kraft-Plan")
                let gentleFirst = try XCTUnwrap(gentle.first { !$0.isCardio }, "\(label): kein Kraft-Plan")
                XCTAssertEqual(gentleFirst.sets, max(2, normalFirst.sets - 1), "\(label): Saetze")
                XCTAssertEqual(gentleFirst.targetRir, min(4.0, normalFirst.targetRir + 1.0), "\(label): RIR")
                XCTAssertEqual(Set(gentle.filter { !$0.isCardio }.map(\.targetRir)), [gentleFirst.targetRir],
                               "\(label): eine Reserve, nie doppelt")
            }
        }
    }

    // MARK: - Katalog und Verdrahtung (die UI-Tests laufen im GitHub-CI nicht - dieser Quelltext-Scan schon)

    private static func source(_ relativePath: String) throws -> String {
        try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent(relativePath),
            encoding: .utf8
        )
    }

    func testEveryKeyIsTranslatedIntoGermanEnglishAndTurkish() throws {
        let catalog = try Self.source("Sources/DeltiqUI/Resources/Localizable.xcstrings")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(catalog.utf8)) as? [String: Any])
        let strings = try XCTUnwrap(json["strings"] as? [String: Any])
        for key in DosingExplanation.allKeys {
            let localizations = try XCTUnwrap((strings[key] as? [String: Any])?["localizations"] as? [String: Any], "\(key) fehlt im Katalog")
            var texts: [String: String] = [:]
            for language in ["de", "en", "tr"] {
                let unit = (localizations[language] as? [String: Any])?["stringUnit"] as? [String: Any]
                let value = try XCTUnwrap(unit?["value"] as? String, "\(key)/\(language) fehlt")
                XCTAssertFalse(value.trimmingCharacters(in: .whitespaces).isEmpty, "\(key)/\(language) ist leer")
                XCTAssertEqual(unit?["state"] as? String, "translated", "\(key)/\(language)")
                texts[language] = value
            }
            XCTAssertEqual(Set(texts.values).count, 3, "\(key): jede Sprache hat ihren eigenen Text")
        }
    }

    func testBothPlanScreensShowTheSentences() throws {
        let wizard = try Self.source("Sources/DeltiqUI/Workout/PlanBuilderView.swift")
        XCTAssertTrue(wizard.contains("DosingExplanation.keys(for: $0, days: draft?.resolvedDaySpecs ?? [])"),
                      "Wizard-Ergebnis zeigt die Saetze aus der Generator-Eingabe und - bei Baseline-Dosierung - aus den gezeigten Tagen")
        XCTAssertTrue(wizard.contains("dosingExplanationKeys"))
        let preview = try Self.source("Sources/DeltiqUI/Workout/ProgramTemplatePickerView.swift")
        XCTAssertTrue(
            preview.contains("for: template, experienceTrack: experienceTrack, firstWeekIntensity: firstWeekIntensity,")
                && preview.contains("selection: resolvedSelection, bands: baselineBands"),
            "Vorlagen-Vorschau zeigt die Saetze aus `targetGoals` (und den sanften Start, wenn er gewuenscht wurde) sowie - bei Baseline-Dosierung - aus der gezeigten Auswahl"
        )
    }
}
