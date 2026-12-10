import XCTest
@testable import DeltiqCore

/// Issue #318 Punkt 11: Baseline-Dosierung. Hat der Start-Check eine Bewegungsfamilie mit "sehr niedrig" bewertet,
/// werden die Uebungen ihrer Muskelgruppen vorsichtiger dosiert - mit derselben Regel wie fuer Wiedereinsteiger
/// (`ReturnerDosing`: ein Satz weniger, mindestens zwei; eine Wiederholung mehr Reserve, hoechstens 4). Nur diese
/// Uebungen, nur Kraft-Arbeitssaetze gewoehnlicher Tage; niedrig/mittel/hoch/unbekannt und "kein Test" aendern nichts;
/// Plan-Dosierung (Wiedereinsteiger, sanfte Woche) und Baseline-Dosierung addieren sich nie. Generator und Vorlagen
/// teilen die Regel; Vorschau, Speichern, Neu rechnen, Mischen und Alternativen laufen ueber dieselben Stellen.
final class BaselineDosingTests: XCTestCase {

    // MARK: - Fixtures

    private static func uniform(_ band: BaselineBand) -> BaselineBands {
        BaselineBands(push: band, legs: band, pull: band, core: band, cardio: band)
    }

    private static let veryLowAll = uniform(.veryLow)
    /// Nur Druecken sehr niedrig: betroffen sind Brust, Schultern, Trizeps.
    private static let veryLowPush = BaselineBands(push: .veryLow, legs: .high, pull: .high, core: .high, cardio: .high)
    private static let mixed = BaselineBands(push: .veryLow, legs: .high, pull: .low, core: .moderate, cardio: .unknown)
    /// Alles, was NICHT dosiert: kein Test, der Default fuer uebersprungene Tests und jedes andere Band.
    private static let notVeryLow: [(String, BaselineBands?)] = [
        ("kein Test", nil), ("conservative", .conservative), ("low", uniform(.low)), ("moderate", uniform(.moderate)),
        ("high", uniform(.high)), ("unknown", uniform(.unknown))
    ]

    private func exercise(for muscle: MuscleGroup) throws -> String {
        try XCTUnwrap(ExerciseLibraryData.all.first { $0.primaryMuscle == muscle && !$0.isCardio }, "\(muscle)").name
    }

    private func working(_ name: String, sets: Int = 4, rir: Float = 2) -> ExerciseSpec {
        ExerciseSpec(name: name, sets: sets, repsMin: 8, repsMax: 12, restSeconds: 90, targetRir: rir)
    }

    // MARK: - Die Regel

    func testTheRuleIsTheReturnerRuleAndOnlyHitsVeryLowMuscleGroups() throws {
        let chest = working(try exercise(for: .chest)), quads = working(try exercise(for: .quads))
        let bands = Self.veryLowPush

        XCTAssertTrue(ReturnerDosing.baselineApplies(to: chest, bands: bands))
        let dosed = ReturnerDosing.applyingBaseline(to: chest, bands: bands)
        XCTAssertEqual(dosed, ReturnerDosing.apply(to: chest), "dieselbe Regel wie fuer Wiedereinsteiger")
        XCTAssertEqual([dosed.sets, dosed.repsMin, dosed.repsMax, dosed.restSeconds], [3, 8, 12, 90], "nur Saetze und Reserve")
        XCTAssertEqual(dosed.targetRir, 3)

        XCTAssertFalse(ReturnerDosing.baselineApplies(to: quads, bands: bands))
        XCTAssertEqual(ReturnerDosing.applyingBaseline(to: quads, bands: bands), quads, "Beine waren nicht sehr niedrig")
    }

    /// "Nur betroffene Muskelgruppen": gegen den echten Katalog - Druecken sehr niedrig trifft genau Brust, Schultern,
    /// Trizeps; Ziehen, Beine und Core bleiben ausserhalb.
    func testOnlyTheMuscleGroupsOfTheVeryLowFamilyAreAffected() {
        let affected = Set(MuscleGroup.allCases.filter { muscle in
            ExerciseLibraryData.all.contains {
                $0.primaryMuscle == muscle && !$0.isCardio
                    && ReturnerDosing.baselineApplies(to: working($0.name), bands: Self.veryLowPush)
            }
        })
        XCTAssertEqual(affected, [.chest, .shoulders, .triceps])
    }

    /// Mindestens zwei Saetze, eine Ein-Satz-Uebung bleibt eine, die Reserve steigt hoechstens auf 4 und sinkt nie.
    func testTheRuleKeepsTheFloorsOfTheReturnerRule() throws {
        let chest = try exercise(for: .chest)
        let table: [(sets: Int, rir: Float, expectedSets: Int, expectedRir: Float)] = [
            (1, 2, 1, 3), (2, 2, 2, 3), (3, 3.5, 2, 4), (4, 4, 3, 4), (5, 4.5, 4, 4.5)
        ]
        for row in table {
            let dosed = ReturnerDosing.applyingBaseline(to: working(chest, sets: row.sets, rir: row.rir), bands: Self.veryLowAll)
            XCTAssertEqual([dosed.sets, Int(dosed.targetRir * 2)], [row.expectedSets, Int(row.expectedRir * 2)], "\(row)")
        }
    }

    func testOnlyStrengthWorkingSetsOfKnownExercisesAreDosed() throws {
        let chest = try exercise(for: .chest)
        let untouched = [
            ExerciseSpec(name: chest, sets: 3, repsMin: 10, repsMax: 12, targetRir: 3, role: .warmup),
            ExerciseSpec(name: chest, sets: 3, repsMin: 10, repsMax: 12, targetRir: 3, role: .cooldown),
            ExerciseSpec(name: chest, sets: 3, repsMin: 1, repsMax: 1, isCardio: true),
            working("Eigene Uebung (nicht im Katalog)")
        ]
        for spec in untouched {
            XCTAssertFalse(ReturnerDosing.baselineApplies(to: spec, bands: Self.veryLowAll), "\(spec.name)/\(spec.role)")
            XCTAssertEqual(ReturnerDosing.applyingBaseline(to: spec, bands: Self.veryLowAll), spec)
        }
    }

    /// Wahrheitstabelle: nur "sehr niedrig" dosiert. "unbekannt" zaehlt wie "niedrig" (`BaselineBand.meetsMinimum`) und
    /// dosiert ebenfalls nichts, ebenso "kein Test".
    func testNothingButVeryLowDoses() throws {
        let chest = working(try exercise(for: .chest))
        for (name, bands) in Self.notVeryLow {
            XCTAssertFalse(ReturnerDosing.baselineApplies(to: chest, bands: bands), name)
            XCTAssertEqual(ReturnerDosing.applyingBaseline(to: chest, bands: bands), chest, name)
        }
        XCTAssertTrue(ReturnerDosing.baselineApplies(to: chest, bands: Self.veryLowAll))
    }

    // MARK: - Vorlagen

    private func selection(for template: ProgramTemplate) -> ResolvedPlanSelection {
        ResolvedPlanSelection(
            templateID: template.id, variantProfile: nil, days: template.days,
            equipmentStatus: .available, appliedAdaptation: nil, consideredButUnresolvedAdaptations: [],
            ruleSetVersion: "test", equipmentSnapshot: UserEquipmentProfile()
        )
    }

    func testTemplatesAreDosedPerExerciseAndOnlyWhereTheStartCheckSaidVeryLow() {
        var affected = 0, untouched = 0, changedTemplates = 0
        for template in ProgramTemplates.all {
            let original = selection(for: template)
            let dosed = original.withReturnerDosing(for: .experienced, bands: Self.mixed)
            XCTAssertEqual(dosed.days.count, original.days.count, template.id)
            var changed = false
            for (before, after) in zip(original.days, dosed.days) {
                XCTAssertEqual(after.exercises.map(\.name), before.exercises.map(\.name), "\(template.id)/\(before.name): Uebungen bleiben")
                XCTAssertEqual(after.timeFormat, before.timeFormat)
                for (old, new) in zip(before.exercises, after.exercises) {
                    let label = "\(template.id)/\(before.name)/\(old.name)"
                    if before.hasPlainSets && ReturnerDosing.baselineApplies(to: old, bands: Self.mixed) {
                        affected += 1
                        XCTAssertEqual(new, ReturnerDosing.apply(to: old), "\(label): betroffen -> Regel")
                        changed = changed || new != old
                    } else {
                        untouched += 1
                        XCTAssertEqual(new, old, "\(label): nicht betroffen, Zeitformat-Tag, Cardio und Aufwaermen bleiben exakt")
                    }
                }
            }
            if changed { changedTemplates += 1 }
        }
        XCTAssertGreaterThan(affected, 20, "der Katalog hat viele Druecken-Uebungen")
        XCTAssertGreaterThan(untouched, 100)
        XCTAssertGreaterThan(changedTemplates, 5)
        print("[BaselineDosing] Vorlagen: \(changedTemplates)/\(ProgramTemplates.all.count) veraendert, \(affected) Uebungen dosiert, \(untouched) unveraendert")
    }

    func testTemplatesStayExactlyAsTheyAreForEveryBandOtherThanVeryLow() {
        for template in ProgramTemplates.all {
            let original = selection(for: template)
            for (name, bands) in Self.notVeryLow {
                XCTAssertEqual(original.withReturnerDosing(for: .experienced, bands: bands), original, "\(template.id)/\(name)")
            }
        }
    }

    /// Wiedereinsteiger, sanfte erste Woche und "sehr niedrig" addieren sich nie: es gilt die Plan-Dosierung - genau einmal.
    func testWholePlanDosingAndBaselineDosingNeverStackOnTemplates() {
        for template in ProgramTemplates.all {
            let original = selection(for: template)
            let once = original.withReturnerDosing(for: .returner)
            XCTAssertEqual(original.withReturnerDosing(for: .returner, bands: Self.veryLowAll), once, "\(template.id): Wiedereinsteiger")
            XCTAssertEqual(original.withReturnerDosing(for: .experienced, firstWeekIntensity: .veryEasy, bands: Self.veryLowAll), once,
                           "\(template.id): sanfte Woche")
            XCTAssertEqual(original.withReturnerDosing(for: .returner, firstWeekIntensity: .veryEasy, bands: Self.veryLowAll), once,
                           "\(template.id): beides")
        }
    }

    // MARK: - Generator

    private func input(
        bands: BaselineBands?, goal: TrainingGoal = .hypertrophy, experience: DifficultyLevel = .intermediate, days: Int = 3,
        minutes: Int = 45, track: ExperienceTrack? = nil, intensity: FirstWeekIntensity? = nil
    ) -> PlanGeneratorInput {
        PlanGeneratorInput(
            selections: [PlanGeneratorTypeSelection(
                kind: .barbell, daysPerWeek: days, sessionDurationMinutes: minutes, experience: experience,
                equipmentPool: [.barbell, .dumbbell, .machine, .cable, .bodyweight]
            )],
            equipmentPreferences: [], usesFixedWeekdays: false, trainingGoal: goal, baselineBands: bands,
            experienceTrack: track, firstWeekIntensity: intensity
        )
    }

    private func generatedDays(_ planInput: PlanGeneratorInput, shuffle: Bool = false) -> [DaySpec] {
        PlanGenerator.generate(from: planInput, shuffle: shuffle).days.map(\.spec)
    }

    /// Jede Kraft-Uebung eines gewoehnlichen Tags traegt genau die Dosis ihrer Muskelgruppe: betroffene (Saetze und
    /// Reserve gemaess Regel) und alle anderen (volles Volumen des Plans). Zusaetze der Muskel-Abdeckung haben 2 Saetze.
    /// P0 Evidenzbasierte Planung: dazu kommt der Deckel fuer das Wochenvolumen je Muskel
    /// (`WeeklyLoadPolicy.weeklyEffectiveSetCeiling`): bei ueber der Obergrenze liegenden Plaenen (ab etwa fuenf Tagen)
    /// nimmt der Generator einzelnen Uebungen Saetze weg, nie unter zwei und nie mehr als das Volumen des Plans - die
    /// Satzzahl der nicht betroffenen Uebungen liegt also in `2...Volumen`. Dass der Deckel nur dort greift, wo er soll, und
    /// dass danach kein Muskel mehr darueber liegt, prueft
    /// `OnboardingPlanRecommendationTests.testGeneratedWeeklyVolumeStaysUnderTheCeilingWhereItCanBeReduced`; hier schuetzt
    /// `full` davor, dass die Dosierung heimlich ueberall Saetze abzieht.
    @discardableResult
    private func assertDosedPerMuscleGroup(
        _ days: [DaySpec], input planInput: PlanGeneratorInput, label: String
    ) -> (affected: Int, unaffected: Int, full: Int) {
        let volume = PlanGenerator.strengthVolume(
            for: planInput.selections[0].experience, goal: planInput.trainingGoal ?? .functional,
            track: planInput.experienceTrack, firstWeekIntensity: planInput.firstWeekIntensity
        )
        let wholePlan = ReturnerDosing.applies(track: planInput.experienceTrack, firstWeekIntensity: planInput.firstWeekIntensity)
        var counts = (affected: 0, unaffected: 0, full: 0)
        for day in days where day.timeFormat == nil {
            for exercise in day.exercises where !exercise.isCardio && exercise.role == .workingSet {
                let name = "\(label)/\(day.name)/\(exercise.name)"
                if !wholePlan && ReturnerDosing.baselineApplies(to: exercise, bands: planInput.baselineBands) {
                    counts.affected += 1
                    XCTAssertTrue([ReturnerDosing.sets(volume.sets), 2].contains(exercise.sets), "\(name): \(exercise.sets) Saetze")
                    XCTAssertEqual(exercise.targetRir, ReturnerDosing.reserve(volume.targetRir), "\(name): Reserve")
                } else {
                    counts.unaffected += 1
                    if exercise.sets == volume.sets { counts.full += 1 }
                    XCTAssertTrue((2...max(2, volume.sets)).contains(exercise.sets), "\(name): \(exercise.sets) Saetze")
                    XCTAssertEqual(exercise.targetRir, volume.targetRir, "\(name): Reserve")
                }
            }
        }
        return counts
    }

    func testGeneratedPlansAreDosedPerMuscleGroup() {
        var affected = 0, unaffected = 0, full = 0, plans = 0
        for bands in [Self.veryLowPush, Self.mixed, Self.veryLowAll] {
            for goal in TrainingGoal.allCases {
                for experience in DifficultyLevel.allCases {
                    for days in [1, 3, 5] {
                        let planInput = input(bands: bands, goal: goal, experience: experience, days: days)
                        let counts = assertDosedPerMuscleGroup(
                            generatedDays(planInput), input: planInput, label: "\(goal)/\(experience)/\(days)T"
                        )
                        affected += counts.affected
                        unaffected += counts.unaffected
                        full += counts.full
                        plans += 1
                    }
                }
            }
        }
        XCTAssertGreaterThan(affected, 100)
        XCTAssertGreaterThan(unaffected, 50, "veryLowPush und mixed lassen die uebrigen Gruppen unangetastet")
        XCTAssertGreaterThan(full * 2, unaffected, "mindestens die Haelfte der nicht betroffenen Uebungen traegt das volle Volumen")
        print("[BaselineDosing] Generator: \(plans) Plaene, \(affected) Uebungen dosiert, \(unaffected) im vollen Volumen")
    }

    func testGeneratedPlansForEveryBandOtherThanVeryLowCarryTheFullVolume() {
        for (name, bands) in Self.notVeryLow {
            for goal in TrainingGoal.allCases {
                let planInput = input(bands: bands, goal: goal)
                let counts = assertDosedPerMuscleGroup(generatedDays(planInput), input: planInput, label: "\(name)/\(goal)")
                XCTAssertEqual(counts.affected, 0, "\(name)/\(goal)")
                XCTAssertGreaterThan(counts.unaffected, 0, "\(name)/\(goal)")
            }
        }
    }

    /// Mischen ("Neu rechnen" im Wizard) und gezielte Alternativen fuer einen Tag laufen ueber denselben Einstiegspunkt
    /// wie die erste Erzeugung - dieselbe Dosierung, nie ein ungedosierter Zufallsplan.
    func testShuffleAndTargetedAlternativesFollowTheSameRule() {
        var checkedAlternatives = 0
        for bands in [Self.veryLowPush, Self.mixed] {
            let planInput = input(bands: bands, days: 3)
            for round in 0..<5 {
                assertDosedPerMuscleGroup(generatedDays(planInput, shuffle: true), input: planInput, label: "Mischen \(round)")
            }
            for day in generatedDays(planInput) {
                guard case .alternatives(let alternatives) = PlanGenerator.targetedAlternatives(for: day, input: planInput, count: 3) else { continue }
                assertDosedPerMuscleGroup(alternatives, input: planInput, label: "Alternative zu \(day.name)")
                checkedAlternatives += alternatives.count
            }
        }
        XCTAssertGreaterThan(checkedAlternatives, 0, "es muss Alternativen gegeben haben, sonst prueft der Test nichts")
    }

    /// Im Generator gilt die Plan-Dosierung (Wiedereinsteiger/sanfte Woche) oder die Baseline-Dosierung - nie beide:
    /// gleiche Plaene fuer alle drei Wege, und kein Satz/keine Reserve jenseits der einfachen Dosis.
    func testWholePlanDosingAndBaselineDosingNeverStackInGeneratedPlans() {
        for goal in TrainingGoal.allCases {
            for experience in DifficultyLevel.allCases {
                let label = "\(goal)/\(experience)"
                let returner = input(bands: Self.veryLowAll, goal: goal, experience: experience, track: .returner)
                let gentle = input(bands: Self.veryLowAll, goal: goal, experience: experience, track: .experienced, intensity: .veryEasy)
                let both = input(bands: Self.veryLowAll, goal: goal, experience: experience, track: .returner, intensity: .veryEasy)
                let plan = generatedDays(returner)
                assertDosedPerMuscleGroup(plan, input: returner, label: label)
                XCTAssertEqual(generatedDays(gentle), plan, "\(label): sanfte Woche = Wiedereinsteiger-Dosis")
                XCTAssertEqual(generatedDays(both), plan, "\(label): beides wird nur einmal angewendet")
            }
        }
    }

    /// Die Dosierung kommt NACH der Abdeckung - und der Analyzer rechnet beim Pruefen der Reparierbarkeit mit der Zeit
    /// davor. Sonst saehe er die eingesparte Zeit als freies Budget und meldete Luecken, die der Generator bewusst nicht
    /// mit ihr fuellt (derselbe Plan, nur vorsichtiger). Kurze Einheiten und wenige Tage sind der Fall, in dem das Budget
    /// knapp ist (und die Matrix mit "sehr niedrig" nur bei 45 Minuten laeuft).
    func testTheDosingNeverMakesTheAnalyzerSeeARepairableGap() {
        var checked = 0
        for bands in [Self.veryLowAll, Self.mixed] {
            for goal in TrainingGoal.allCases {
                for experience in DifficultyLevel.allCases {
                    for minutes in [20, 30, 45] {
                        for days in 1...4 {
                            let planInput = input(bands: bands, goal: goal, experience: experience, days: days, minutes: minutes)
                            let report = PlanQualityAnalyzer.analyze(PlanGenerator.generate(from: planInput), input: planInput)
                            let gaps = report.issues.filter { $0.code == "missingMuscle" || $0.code == "missingPattern" }
                            XCTAssertTrue(gaps.isEmpty, "\(goal)/\(experience)/\(days)T/\(minutes)Min.: \(gaps.map(\.detail))")
                            checked += 1
                        }
                    }
                }
            }
        }
        XCTAssertEqual(checked, 2 * TrainingGoal.allCases.count * DifficultyLevel.allCases.count * 3 * 4)
    }

    // MARK: - Erklaerung

    func testTheExplanationAppearsOnlyWhenTheDosingTouchesAnExerciseAndNoPlanSentenceCoversIt() {
        let planInput = input(bands: Self.veryLowPush)
        XCTAssertEqual(
            DosingExplanation.keys(for: planInput, days: generatedDays(planInput)),
            [DosingExplanation.goalKey(for: .hypertrophy), DosingExplanation.reserveKey, DosingExplanation.baselineKey]
        )
        XCTAssertFalse(DosingExplanation.keys(for: planInput).contains(DosingExplanation.baselineKey), "ohne gezeigten Plan ist nichts bekannt")

        for (name, bands) in Self.notVeryLow {
            let other = input(bands: bands)
            XCTAssertFalse(DosingExplanation.keys(for: other, days: generatedDays(other)).contains(DosingExplanation.baselineKey), name)
        }

        // Der Plan-Satz geht vor: die Dosis wird nur einmal angewendet und deshalb nur einmal erklaert.
        let returner = input(bands: Self.veryLowAll, track: .returner)
        let returnerKeys = DosingExplanation.keys(for: returner, days: generatedDays(returner))
        XCTAssertEqual(returnerKeys.last, DosingExplanation.returnerKey)
        XCTAssertFalse(returnerKeys.contains(DosingExplanation.baselineKey))
        let gentle = input(bands: Self.veryLowAll, track: .experienced, intensity: .veryEasy)
        let gentleKeys = DosingExplanation.keys(for: gentle, days: generatedDays(gentle))
        XCTAssertEqual(gentleKeys.last, DosingExplanation.gentleStartKey)
        XCTAssertFalse(gentleKeys.contains(DosingExplanation.baselineKey))
    }

    func testTemplatesExplainTheDosingFromTheShownSelection() throws {
        let template = try XCTUnwrap(ProgramTemplates.all.first { $0.days.contains(where: \.hasPlainSets) })
        let dosed = selection(for: template).withReturnerDosing(for: .experienced, bands: Self.veryLowAll)
        XCTAssertEqual(
            DosingExplanation.keys(for: template, experienceTrack: .experienced, selection: dosed, bands: Self.veryLowAll).last,
            DosingExplanation.baselineKey
        )
        for (name, bands) in Self.notVeryLow {
            XCTAssertFalse(
                DosingExplanation.keys(for: template, experienceTrack: .experienced, selection: dosed, bands: bands)
                    .contains(DosingExplanation.baselineKey), name
            )
        }
        XCTAssertFalse(DosingExplanation.keys(for: template, experienceTrack: .experienced).contains(DosingExplanation.baselineKey),
                       "ohne gezeigte Auswahl ist nichts bekannt")
        let returnerKeys = DosingExplanation.keys(for: template, experienceTrack: .returner, selection: dosed, bands: Self.veryLowAll)
        XCTAssertEqual(returnerKeys.last, DosingExplanation.returnerKey)
        XCTAssertFalse(returnerKeys.contains(DosingExplanation.baselineKey))
    }

    /// #318 Punkt 9/11: die Dosis steht dauerhaft im Plan - es gibt (noch) keinen Mechanismus, der sie nach einer Woche oder
    /// beim Wiedereinstieg von selbst beendet. Alle drei Dosierungs-Saetze sagen deshalb, dass sie fuer den ganzen Plan
    /// gilt, und versprechen kein Ende ("bis du ...", "danach", "automatisch"). Das spaetere, kontrollierte Anpassen ueber
    /// Coaching/Rueckblick ist eine Folgeaufgabe.
    func testTheDosingSentencesPromiseNoAutomaticEndAndNameTheirScope() throws {
        let catalog = try Self.source("Sources/DeltiqUI/Resources/Localizable.xcstrings")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(catalog.utf8)) as? [String: Any])
        let strings = try XCTUnwrap(json["strings"] as? [String: Any])
        let promisesAnEnd: [String: [String]] = [
            "de": ["bis du", "danach", "automatisch", "wieder normal", "nach einer Woche", "nach der ersten Woche"],
            "en": ["until you", "afterwards", "automatically", "back to normal", "after a week", "after the first week"],
            "tr": ["kadar", "sonra", "otomatik", "normale", "bir hafta", "ilk haftadan"]
        ]
        let namesTheScope: [String: String] = ["de": "ganzen Plan", "en": "whole plan", "tr": "planın tamamı"]
        for key in [DosingExplanation.baselineKey, DosingExplanation.gentleStartKey, DosingExplanation.returnerKey] {
            let localizations = try XCTUnwrap((strings[key] as? [String: Any])?["localizations"] as? [String: Any], key)
            for language in ["de", "en", "tr"] {
                let value = try XCTUnwrap(
                    ((localizations[language] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String, "\(key)/\(language)"
                )
                for phrase in promisesAnEnd[language] ?? [] {
                    XCTAssertFalse(value.localizedCaseInsensitiveContains(phrase), "\(key)/\(language): \"\(phrase)\" klaengt nach einem automatischen Ende")
                }
                XCTAssertTrue(value.contains(namesTheScope[language] ?? "?"), "\(key)/\(language): der Satz nennt, dass die Dosis fuer den ganzen Plan gilt")
            }
        }
    }

    // MARK: - Verdrahtung (die UI-Tests laufen im GitHub-CI nicht - dieser Quelltext-Scan schon)

    private static func source(_ relativePath: String) throws -> String {
        try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent(relativePath),
            encoding: .utf8
        )
    }

    /// Eine Regel, ein Einstieg je Weg: der Generator dosiert am Ende von `strengthCandidates` (dahinter haengen
    /// `generate`, Mischen, `targetedAlternatives` und damit Neu rechnen), der Analyzer rechnet mit derselben Zeit wie der
    /// Generator, und Neu rechnen reicht den frischen Start-Check ohnehin an den Generator durch.
    func testTheGeneratorAndTheAnalyzerShareTheRule() throws {
        func count(_ needle: String, in text: String) -> Int { text.components(separatedBy: needle).count - 1 }
        let generator = try Self.source("Sources/DeltiqCore/Programs/PlanGenerator.swift")
        XCTAssertEqual(count("ReturnerDosing.applyingBaseline(to: $0, bands: baselineBands)", in: generator), 1, "ein Einstieg")
        XCTAssertEqual(count("ReturnerDosing.applies(track: experienceTrack, firstWeekIntensity: firstWeekIntensity)", in: generator), 1,
                       "nie zusaetzlich zur Plan-Dosierung")
        let analyzer = try Self.source("Sources/DeltiqCore/Programs/PlanQualityAnalyzer.swift")
        XCTAssertTrue(analyzer.contains("firstWeekIntensity: input.firstWeekIntensity, baselineBands: input.baselineBands"))
        let recalc = try Self.source("Sources/DeltiqData/PlanGeneratorInstantiator.swift")
        XCTAssertFalse(recalc.contains("applyingBaseline"), "Generator-Plaene sind schon dosiert - eine zweite Anwendung waere eine Doppelreduktion")
    }
}
