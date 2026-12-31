import XCTest
@testable import DeltiqCore

/// Review PR #317 (P1 "Zeitbudget"): `estimatedSessionSeconds` lieferte fuer Zeitformate ohne
/// `timeCapMinutes` (reale Auf-Zeit- und Zirkel-Vorlagen) 0 s - so ein Tag galt bei JEDEM Zeitbudget als
/// passend. `PlanTimeEstimate` ist jetzt die EINE Rechnung fuer Generator, Analyzer und Matchmaker; diese
/// Tests pruefen sie gegen die echten Katalogvorlagen (nicht gegen synthetische Tage allein).
final class PlanTimeEstimateTests: XCTestCase {

    private func day(_ templateId: String, _ name: String, file: StaticString = #filePath, line: UInt = #line) throws -> DaySpec {
        let template = try XCTUnwrap(ProgramTemplates.all.first { $0.id == templateId }, "Vorlage \(templateId) fehlt", file: file, line: line)
        return try XCTUnwrap(template.days.first { $0.name == name }, "\(templateId): Tag \(name) fehlt", file: file, line: line)
    }

    private func seconds(_ templateId: String, _ name: String, file: StaticString = #filePath, line: UInt = #line) throws -> Int {
        try XCTUnwrap(PlanTimeEstimate.seconds(of: try day(templateId, name, file: file, line: line)),
                      "\(templateId)/\(name): keine Schaetzung", file: file, line: line)
    }

    // MARK: - Reale Katalogvorlagen

    func testEveryRealTemplateDayHasAPlausibleEstimateExceptTheDocumentedUnestimableFormats() {
        var problems: [String] = []
        var estimated = 0
        for template in ProgramTemplates.all {
            for day in template.days {
                let label = "\(template.id)/\(day.name)"
                let estimate = PlanTimeEstimate.seconds(of: day)
                // Nicht schaetzbar ist NUR: Zirkel bis zum Versagen, AMRAP/EMOM ohne Deckel.
                let knownUnestimable = day.circuitMode == .toFailure
                    || ((day.timeFormat == .amrap || day.timeFormat == .emom) && (day.timeCapMinutes ?? 0) <= 0)
                guard let estimate else {
                    if !knownUnestimable { problems.append("\(label): nicht schaetzbar, obwohl Format \(day.timeFormat?.rawValue ?? "Kraft") schaetzbar waere") }
                    continue
                }
                estimated += 1
                if knownUnestimable { problems.append("\(label): bekannt nicht schaetzbarer Tag hat trotzdem \(estimate) s") }
                // 2 Min. (kuerzester Finisher) ... 90 Min. (laengster Kraft-/Cardio-Tag).
                if !(120...5_400).contains(estimate) { problems.append("\(label): \(estimate) s (\(estimate / 60) Min.) unplausibel") }
            }
        }
        XCTAssertGreaterThan(estimated, 60, "der Test muss die echten Vorlagentage erfassen")
        XCTAssertTrue(problems.isEmpty, "Zeitschaetzung der Katalogvorlagen:\n" + problems.joined(separator: "\n"))
    }

    func testForTimeDaysWithoutACapAreEstimatedFromRoundsRepsAndStationChanges() throws {
        // Der gemeldete Defekt: vorher 0 s. 5 Runden x (30 Wdh. -> 60 s + 10 s Wechsel) x 2 Stationen = 700 s.
        let sitUps = try day("crossfit_bodyweight_rx", "Auf Zeit: Sit-ups & Squats")
        XCTAssertEqual(sitUps.timeFormat, .forTime)
        XCTAssertNil(sitUps.timeCapMinutes, "dieser Tag hat im Katalog keinen Deckel - genau der gemeldete Fall")
        XCTAssertEqual(PlanTimeEstimate.seconds(of: sitUps), 700)
        // Die Scaled-Fassung hat weniger Runden und Wiederholungen -> kuerzer, aber nicht 0.
        let scaled = try seconds("crossfit_bodyweight_scaled", "Auf Zeit: Sit-ups & Squats (Scaled)")
        XCTAssertGreaterThan(scaled, 0)
        XCTAssertLessThan(scaled, 700)
        // Thruster & Burpees: 3 Runden; die Einheit je Uebung (Sekunden oder Wiederholungen) liefert der Katalog.
        let thruster = try seconds("crossfit_weighted", "Auf Zeit: Thruster & Burpees")
        XCTAssertTrue((150...420).contains(thruster), "Thruster & Burpees: \(thruster) s")
    }

    func testCircuitDaysAreEstimatedFromRoundsWorkAndRoundRests() throws {
        // Fixed-Reps-Zirkel: Runden x Stationen + (Runden - 1) x Rundenpause - nie 0.
        for (templateId, name) in [("kettlebell_complexes", "Ganzkörper-Komplex"), ("kettlebell_complexes", "Explosivität"),
                                   ("kettlebell_complexes", "Kraftausdauer")] {
            let circuit = try day(templateId, name)
            XCTAssertEqual(circuit.timeFormat, .circuit)
            let rounds = circuit.circuitRounds ?? 5
            let rest = circuit.circuitRestSeconds ?? 90
            let estimate = try seconds(templateId, name)
            XCTAssertGreaterThanOrEqual(estimate, (rounds - 1) * rest, "\(name): die Rundenpausen allein kosten \((rounds - 1) * rest) s")
            XCTAssertLessThanOrEqual(estimate, 3_600, "\(name): \(estimate) s")
        }
        // "Bis zum Versagen" hat keine feste Wiederholungszahl -> nicht schaetzbar, nie "passt".
        let toFailure = try day("kettlebell_complexes", "Schulter & Core")
        XCTAssertEqual(toFailure.circuitMode, .toFailure)
        XCTAssertNil(PlanTimeEstimate.seconds(of: toFailure))
    }

    func testCappedAmrapAndEmomDaysAreEstimatedByTheirCap() throws {
        XCTAssertEqual(try seconds("crossfit_bodyweight_rx", "Cindy"), 20 * 60)
        XCTAssertEqual(try seconds("crossfit_bodyweight_rx", "EMOM Intensität"), 12 * 60)
        XCTAssertEqual(try seconds("kettlebell_advanced", "Heavy Pull: EMOM Snatch"), 10 * 60)
    }

    func testAmrapAndEmomWithoutACapAreNotEstimable() {
        for format in [WorkoutTimeFormat.amrap, .emom] {
            let uncapped = DaySpec(name: "Ohne Deckel", type: .fullBody, sequenceIndex: 1, exercises: [
                ExerciseSpec(name: "Kettlebell Swing", sets: 1, repsMin: 10, repsMax: 10)
            ], timeFormat: format)
            XCTAssertNil(PlanTimeEstimate.seconds(of: uncapped), "\(format.rawValue) ohne Zeitdeckel ist nicht schaetzbar")
        }
    }

    func testCardioFinishersOfTheFatLossTemplateCarryADuration() throws {
        // Vorher ohne Dauer: der Tag war nicht schaetzbar und fiel bei JEDEM Zeitbudget aus der Empfehlung.
        let template = try XCTUnwrap(ProgramTemplates.all.first { $0.id == "fat_loss_fullbody" })
        let finishers = template.days.flatMap(\.exercises).filter(\.isCardio)
        XCTAssertFalse(finishers.isEmpty, "die Vorlage soll Cardio-Finisher haben")
        for finisher in finishers {
            XCTAssertEqual(finisher.targetDurationMinutes, 15, "\(finisher.name): ohne Dauer ist der Tag nicht schaetzbar")
        }
        for day in template.days {
            XCTAssertNotNil(PlanTimeEstimate.seconds(of: day), "fat_loss_fullbody/\(day.name)")
        }
    }

    // MARK: - Einheit je Vorgabe

    func testTimeBasedSpecsAreEvaluatedByTheirActualSeconds() {
        // Plank 3 x 40 s Halten + 60 s Pause + 20 s Wechsel; die Zahl "40" sind SEKUNDEN, nie Wiederholungen.
        let plank = ExerciseSpec(name: "Plank", sets: 3, repsMin: 40, repsMax: 40, restSeconds: 60)
        XCTAssertTrue(plank.isTimeBased)
        XCTAssertEqual(PlanTimeEstimate.seconds(of: plank), 3 * (40 + 60) + 20)
        // Eine rep-basierte Uebung hat mindestens 30 s Arbeitszeit je Satz.
        let squat = ExerciseSpec(name: "Back Squat", sets: 3, repsMin: 8, repsMax: 10, restSeconds: 90)
        XCTAssertFalse(squat.isTimeBased)
        XCTAssertEqual(PlanTimeEstimate.seconds(of: squat), 3 * (30 + 90) + 20)
        // Lange Haltezeit: 60 s Halten kosten mehr als der Pauschalsatz - die tatsaechliche Vorgabe zaehlt.
        let longHold = ExerciseSpec(name: "Plank", sets: 3, repsMin: 60, repsMax: 60, restSeconds: 60)
        XCTAssertGreaterThan(PlanTimeEstimate.seconds(of: longHold) ?? 0, PlanTimeEstimate.seconds(of: plank) ?? .max)
    }

    func testExplicitUnitDecidesBetweenSecondsAndRepsForTheSameExercise() {
        // Burpees: je nach Vorgabe Wiederholungen ODER Sekunden - die Schaetzung folgt der Vorgabe, nicht dem Katalognamen.
        let reps = ExerciseSpec(name: "Burpees", sets: 3, repsMin: 20, repsMax: 20, restSeconds: 60, isTimeBased: false)
        let seconds = ExerciseSpec(name: "Burpees", sets: 3, repsMin: 20, repsMax: 20, restSeconds: 60, isTimeBased: true)
        XCTAssertEqual(PlanTimeEstimate.seconds(of: reps), 3 * (40 + 60) + 20, "20 Wdh. = 40 s Arbeit")
        XCTAssertEqual(PlanTimeEstimate.seconds(of: seconds), 3 * (20 + 60) + 20, "20 s Arbeit")
    }

    func testCardioWithoutADurationIsNotEstimableAndBlocksTheDay() {
        let noTarget = ExerciseSpec(name: "Treadmill", sets: 1, repsMin: 1, repsMax: 1, restSeconds: 0, isCardio: true)
        XCTAssertNil(PlanTimeEstimate.seconds(of: noTarget))
        let day = DaySpec(name: "Kraft + Cardio", type: .fullBody, sequenceIndex: 1, exercises: [
            ExerciseSpec(name: "Back Squat", sets: 3, repsMin: 8, repsMax: 10, restSeconds: 90), noTarget
        ])
        XCTAssertNil(PlanTimeEstimate.seconds(of: day), "ein Tag mit nicht schaetzbarer Uebung ist nicht schaetzbar")
        let paced = ExerciseSpec(name: "Treadmill", sets: 1, repsMin: 1, repsMax: 1, restSeconds: 0, isCardio: true,
                                 targetDistanceKm: 5, targetPaceMinutesPerKm: 6)
        XCTAssertEqual(PlanTimeEstimate.seconds(of: paced), 5 * 6 * 60, "Strecke x Pace ersetzt die fehlende Dauer")
    }

    // MARK: - Generator, Analyzer und Matchmaker rechnen gleich

    func testGeneratorAnalyzerAndMatchmakerUseTheSameEstimate() throws {
        let spec = ExerciseSpec(name: "Back Squat", sets: 4, repsMin: 6, repsMax: 10, restSeconds: 120)
        // 4 x (30 s Arbeit + 120 s Pause) + 20 s Wechsel.
        XCTAssertEqual(PlanTimeEstimate.seconds(of: spec), 620)
        // Generator: dieselbe Rechnung, die er beim Auffuellen eines Tages als Uebungskosten ansetzt.
        XCTAssertEqual(
            PlanGenerator.additionSeconds(
                of: try XCTUnwrap(ExerciseLibraryData.byName["Back Squat"]), sets: 4, experience: .intermediate,
                repsMin: 6, repsMax: 10, restSeconds: 120
            ),
            620
        )
        // Analyzer: Tagesdauer und Budget-Befund folgen derselben Zahl (620 s = 10 Min.).
        let day = DaySpec(name: "Kraft", type: .fullBody, sequenceIndex: 1, exercises: [spec])
        let selection = ResolvedPlanSelection(
            templateID: "synthetic", variantProfile: nil, days: [day], equipmentStatus: .available,
            appliedAdaptation: nil, consideredButUnresolvedAdaptations: [], ruleSetVersion: "test", equipmentSnapshot: .gymFull
        )
        func report(_ budget: Int?) -> PlanQualityReport {
            PlanQualityAnalyzer.analyze(
                resolved: selection, requestedDays: 1, profile: .gymFull, bands: .conservative, sessionBudgetMinutes: budget
            )
        }
        XCTAssertEqual(report(nil).estimatedSessionMinutes, [10])
        XCTAssertFalse(report(11).issues.map(\.code).contains("overBudget"), "620 s passen in 11 Min.")
        XCTAssertTrue(report(10).issues.map(\.code).contains("overBudget"), "620 s sind laenger als 10 Min. - der Befund folgt der Sekundenzahl, nicht den ganzen Minuten")
        // Matchmaker: dieselbe Zahl entscheidet, ob die Vorlage angeboten wird (`fitsSessionBudget` -> `PlanTimeEstimate`).
        XCTAssertEqual(PlanTimeEstimate.seconds(of: day), 620)
    }

    func testMatchmakerNeverOffersATemplateWithAnUnestimableDayWhenTheDurationIsStated() {
        let unestimable = ProgramTemplates.all.filter { template in
            template.days.contains { PlanTimeEstimate.seconds(of: $0) == nil }
        }.map(\.id)
        XCTAssertTrue(unestimable.contains("kettlebell_complexes"), "Kontrolle: die Zirkel-bis-Versagen-Vorlage ist nicht schaetzbar")
        var offeredWithoutBudget = false
        for environment in EnvironmentType.allCases {
            for goal in TrainingGoal.allCases {
                for days in 1...7 {
                    let open = QuizAnswers(goal: goal, experience: .advanced, preferredDays: days, environment: environment)
                    if PlanMatchmaker.rankPlans(for: open, templates: ProgramTemplates.all).contains(where: { unestimable.contains($0.id) }) {
                        offeredWithoutBudget = true
                    }
                    for minutes in [30, 60, 90, 120, 180] {
                        let stated = QuizAnswers(goal: goal, experience: .advanced, preferredDays: days, environment: environment, sessionMinutes: minutes)
                        let offered = PlanMatchmaker.rankPlans(for: stated, templates: ProgramTemplates.all).map(\.id)
                        XCTAssertTrue(Set(offered).isDisjoint(with: unestimable),
                                      "\(environment)/\(goal)/\(days)T/\(minutes)Min.: nicht schaetzbare Vorlage angeboten: \(Set(offered).intersection(unestimable).sorted())")
                    }
                }
            }
        }
        XCTAssertTrue(offeredWithoutBudget, "Kontrolle: ohne Dauer-Vorgabe wird mindestens eine dieser Vorlagen angeboten - die Regel greift nur MIT Vorgabe")
    }

    /// Review GE1-06: das Planbau-Ergebnis nennt die geschaetzte Zeit der Woche, nicht die gewuenschte.
    func testWeeklyMinutesAddUpTheEstimatedDaysAndReportUnestimableWeeks() {
        let selection = PlanGeneratorTypeSelection(
            kind: .barbell, daysPerWeek: 3, sessionDurationMinutes: 120, experience: .intermediate)
        let input = PlanGeneratorInput(selections: [selection], equipmentPreferences: [.barbell], usesFixedWeekdays: false)
        let days = PlanGenerator.generate(from: input).days.map(\.spec)
        let total = days.reduce(0) { $0 + (PlanTimeEstimate.seconds(of: $1) ?? 0) }
        XCTAssertEqual(PlanTimeEstimate.weeklyMinutes(of: days), Int((Double(total) / 60).rounded()))
        XCTAssertLessThan(PlanTimeEstimate.weeklyMinutes(of: days) ?? .max, input.weeklyTrainingMinutes)
        let open = DaySpec(name: "Offen", type: .custom, sequenceIndex: 1, exercises: [], timeFormat: .amrap)
        XCTAssertNil(PlanTimeEstimate.weeklyMinutes(of: days + [open]))
    }
}
