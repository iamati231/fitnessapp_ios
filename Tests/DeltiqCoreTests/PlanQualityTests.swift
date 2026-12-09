import XCTest
@testable import DeltiqCore

/// Phase 3 Teil 2 (Issue #310, "Fachliche Trainingsqualitaet"): prueft, WIE GUT
/// generierte Plaene sind - nicht nur, ob die richtige Tagesanzahl herauskam.
///
/// Befunde, die diese Tests als Regressionsschutz festhalten (alle vor Phase 3
/// Teil 2 reproduzierbar):
/// - D1 Dehnungen ("Oberschenkel-Dehnung") waren als Arbeitssatz waehlbar und
///   galten als "Beinbeuger-Abdeckung" fuer Koerpergewicht-Nutzer.
/// - D2 Konditionierungsdrills (Burpees, Hampelmann ...) wurden als "Core" gewaehlt.
/// - D3 zeitbasierte Uebungen (Plank ...) bekamen einen Wiederholungsbereich
///   ("10-12" = 10-12 SEKUNDEN halten).
/// - D4 kein Gleichgewicht aus horizontalem/vertikalem Druecken und Ziehen,
///   knie-/huefdominanten Mustern.
/// - D6 die Satzpause war nicht zielabhaengig.
/// - D7 irrefuehrende Tages-Titel ("Push & Pull" fuer einen Tag mit Beinen).
/// - D8 Wiedereinsteiger bekamen dasselbe Volumen wie Anfaenger.
final class PlanQualityTests: XCTestCase {

    // MARK: - Helpers

    private func selection(
        _ kind: TrainingTypeKind, days: Int, minutes: Int = 45, experience: DifficultyLevel = .intermediate
    ) -> PlanGeneratorTypeSelection {
        PlanGeneratorTypeSelection(kind: kind, daysPerWeek: days, sessionDurationMinutes: minutes, experience: experience)
    }

    private func input(
        _ selections: [PlanGeneratorTypeSelection], goal: TrainingGoal? = nil, track: ExperienceTrack? = nil
    ) -> PlanGeneratorInput {
        PlanGeneratorInput(
            selections: selections, equipmentPreferences: [], usesFixedWeekdays: false,
            trainingGoal: goal, experienceTrack: track
        )
    }

    private static let strengthKinds: [TrainingTypeKind] = TrainingTypeKind.allCases.filter { !$0.isCardio }

    private func describe(_ result: PlanGenerator.Result) -> String {
        result.days.map { day in
            let lines = day.spec.exercises.map {
                "    \($0.name): \($0.sets)x\($0.repsMin)-\($0.repsMax) RIR\($0.targetRir) Pause\($0.restSeconds)s"
            }
            return "  Tag \(day.spec.sequenceIndex) \(day.spec.name)\n" + lines.joined(separator: "\n")
        }.joined(separator: "\n")
    }

    // MARK: - Klassifikation (PlanMovementPattern)

    func testClassifierMapsRepresentativeCatalogExercisesToTheirPattern() throws {
        let expected: [(String, PlanMovementPattern)] = [
            ("Bankdrücken", .horizontalPush), ("Schulterdrücken (stehend)", .verticalPush),
            ("Rudern vorgebeugt", .horizontalPull), ("Klimmzüge", .verticalPull),
            ("Kniebeuge", .kneeDominant), ("Rumänisches Kreuzheben", .hipDominant),
            ("Kreuzheben (KH)", .hipDominant), ("Kettlebell Swing", .hipDominant),
            ("Plank", .core), ("Bizeps-Curl (KH)", .isolation), ("Beincurl sitzend", .isolation),
            ("Pullover (KH)", .isolation), ("Power Clean", .power), ("Farmer's Walk", .carry),
            ("Burpees", .conditioning), ("Oberschenkel-Dehnung", .stretch)
        ]
        for (name, pattern) in expected {
            let spec = try XCTUnwrap(ExerciseLibraryData.byName[name], "\(name) fehlt im Katalog")
            XCTAssertEqual(spec.planPattern, pattern, name)
        }
    }

    /// Eine Uebung, die nach Dehnung/Mobility aussieht, darf nie als Arbeitssatz
    /// durchrutschen - auch nicht, wenn der Katalog kuenftig neue Namen bekommt.
    func testEveryStretchLikeCatalogEntryIsClassifiedAsStretch() {
        for spec in ExerciseLibraryData.all where !spec.isCardio {
            let name = spec.name.lowercased()
            let looksLikeStretch = ["dehnung", "dehnen", "stretch", "mobilit"].contains { name.contains($0) }
            XCTAssertEqual(spec.planPattern == .stretch, looksLikeStretch, spec.name)
        }
    }

    func testEveryFundamentalPatternExistsInTheCatalog() {
        for pattern in PlanMovementPattern.fundamentals {
            XCTAssertTrue(
                ExerciseLibraryData.all.contains { $0.planPattern == pattern && !$0.isDeactivated },
                "kein aktiver Katalogeintrag fuer \(pattern)"
            )
        }
    }

    // MARK: - Uebungspool (D1/D2)

    func testStrengthPoolNeverContainsStretches() {
        for kind in Self.strengthKinds {
            for experience in DifficultyLevel.allCases {
                let pool = PlanGenerator.strengthPool(
                    for: selection(kind, days: 1, experience: experience), baselineBands: nil, equipmentProfile: nil
                )
                XCTAssertFalse(pool.contains { $0.planPattern == .stretch }, "\(kind)/\(experience): Dehnung im Pool")
            }
        }
    }

    /// Konditionierungsdrills bleiben nur, wo ein Muskel sonst GAR keine
    /// Krafttrainings-Uebung haette (z.B. Kurzhantel-Core) - sonst waere die
    /// Abdeckung dieser Muskelgruppe fuer das Equipment unerreichbar.
    func testConditioningDrillsRemainOnlyForMusclesWithoutAnyStrengthExercise() {
        for kind in Self.strengthKinds {
            for experience in DifficultyLevel.allCases {
                let pool = PlanGenerator.strengthPool(
                    for: selection(kind, days: 1, experience: experience), baselineBands: nil, equipmentProfile: nil
                )
                let strengthMuscles = Set(pool.filter { $0.planPattern != .conditioning }.map(\.primaryMuscle))
                for drill in pool where drill.planPattern == .conditioning {
                    XCTAssertFalse(
                        strengthMuscles.contains(drill.primaryMuscle),
                        "\(kind)/\(experience): \(drill.name) im Pool, obwohl \(drill.primaryMuscle) echte Kraftuebungen hat"
                    )
                }
            }
        }
    }

    func testDumbbellPoolKeepsCoreReachableWithoutStrengthCoreExercise() {
        let pool = PlanGenerator.strengthPool(
            for: selection(.dumbbell, days: 1), baselineBands: nil, equipmentProfile: nil
        )
        XCTAssertTrue(pool.contains { $0.primaryMuscle == .core }, "Kurzhantel-Core waere unerreichbar")
    }

    // MARK: - Verordnung (D3 Haltezeiten)

    func testPrescriptionUsesHoldSecondsForTimeBasedExercisesAndTheRepRangeOtherwise() throws {
        let plank = try XCTUnwrap(ExerciseLibraryData.byName["Plank"])
        XCTAssertTrue(plank.isTimeBased)
        let expectedHold: [(DifficultyLevel, Int, Int)] = [(.beginner, 20, 30), (.intermediate, 30, 45), (.advanced, 40, 60)]
        for (experience, low, high) in expectedHold {
            let spec = PlanGenerator.prescription(
                plank, sets: 3, experience: experience, repsMin: 10, repsMax: 12, restSeconds: 90, targetRir: 2
            )
            XCTAssertEqual(spec.repsMin, low, "\(experience)")
            XCTAssertEqual(spec.repsMax, high, "\(experience)")
        }
        let squat = try XCTUnwrap(ExerciseLibraryData.byName["Kniebeuge (BW)"])
        XCTAssertFalse(squat.isTimeBased)
        let reps = PlanGenerator.prescription(
            squat, sets: 3, experience: .beginner, repsMin: 10, repsMax: 12, restSeconds: 90, targetRir: 2
        )
        XCTAssertEqual(reps.repsMin, 10)
        XCTAssertEqual(reps.repsMax, 12)
    }

    // MARK: - Zielabhaengige Belastungssteuerung (D6)

    func testRestSecondsFollowTheGoalStrengthLongestEnduranceShortest() throws {
        func firstRest(_ goal: TrainingGoal) throws -> Int {
            let result = PlanGenerator.generate(from: input([selection(.dumbbell, days: 3, minutes: 60)], goal: goal))
            return try XCTUnwrap(result.days.first?.spec.exercises.first?.restSeconds, "\(goal): keine Uebung")
        }
        let strength = try firstRest(.strength)
        let hypertrophy = try firstRest(.hypertrophy)
        let weightLoss = try firstRest(.weightLoss)
        let endurance = try firstRest(.endurance)
        XCTAssertGreaterThan(strength, hypertrophy)
        XCTAssertGreaterThan(hypertrophy, weightLoss)
        XCTAssertGreaterThan(weightLoss, endurance)
        XCTAssertEqual(try firstRest(.functional), hypertrophy, "functional/hybrid bleiben beim Basiswert")
        XCTAssertEqual(try firstRest(.hybrid), hypertrophy)
    }

    // MARK: - Erfahrung und Wiedereinstieg (D8)

    func testReturnerTrackGetsFewerSetsAndMoreRirBufferThanStarter() throws {
        func plan(_ track: ExperienceTrack?) -> [ExerciseSpec] {
            PlanGenerator.generate(from: input(
                [selection(.dumbbell, days: 2, minutes: 60, experience: .beginner)], goal: .hypertrophy, track: track
            )).days.flatMap(\.spec.exercises)
        }
        let starter = plan(.starter)
        let returner = plan(.returner)
        XCTAssertFalse(starter.isEmpty)
        XCTAssertFalse(returner.isEmpty)
        XCTAssertLessThan(returner.map(\.sets).max() ?? 0, starter.map(\.sets).max() ?? 0)
        XCTAssertTrue(returner.allSatisfy { $0.targetRir > (starter.first?.targetRir ?? 0) })
        // Bestandsplaene (kein Track) und Erfahrene bleiben exakt beim bisherigen Volumen.
        XCTAssertEqual(plan(nil).map(\.sets), starter.map(\.sets))
        XCTAssertEqual(plan(.experienced).map(\.sets), starter.map(\.sets))
        XCTAssertEqual(plan(nil).map(\.targetRir), starter.map(\.targetRir))
    }

    func testExperienceTrackSurvivesCodableAndTheCopyHelpers() throws {
        let original = input([selection(.dumbbell, days: 2)], goal: .hypertrophy, track: .returner)
        let decoded = try JSONDecoder().decode(PlanGeneratorInput.self, from: try JSONEncoder().encode(original))
        XCTAssertEqual(decoded.experienceTrack, .returner)
        XCTAssertEqual(original.withBaselineBands(.conservative).experienceTrack, .returner)
        XCTAssertEqual(original.withEquipmentProfile(UserEquipmentProfile()).experienceTrack, .returner)

        // Bestandsplan ohne Key (nil wird nicht kodiert) laedt unveraendert.
        let legacy = input([selection(.dumbbell, days: 2)])
        let legacyData = try JSONEncoder().encode(legacy)
        XCTAssertFalse(String(decoding: legacyData, as: UTF8.self).contains("experienceTrack"))
        XCTAssertNil(try JSONDecoder().decode(PlanGeneratorInput.self, from: legacyData).experienceTrack)
    }

    // MARK: - Tages-Titel (D7)

    private func category(_ muscle: MuscleGroup) -> String {
        switch muscle {
        case .chest, .shoulders, .triceps: return "push"
        case .back, .biceps: return "pull"
        case .quads, .hamstrings, .glutes, .calves: return "legs"
        case .core: return "core"
        }
    }

    func testDaysSpanningThreeMuscleCategoriesAreNamedFullBodyAtOneToThreeDays() {
        var fullBodyDays = 0
        for kind in [TrainingTypeKind.dumbbell, .bodyweight, .barbell, .machine] {
            for days in 1...3 {
                for minutes in [30, 60] {
                    let result = PlanGenerator.generate(from: input([selection(kind, days: days, minutes: minutes)]))
                    for day in result.days where day.spec.timeFormat == nil {
                        let categories = Set(day.spec.exercises.compactMap {
                            ExerciseLibraryData.byName[$0.name].map { category($0.primaryMuscle) }
                        })
                        guard categories.count >= 3 else { continue }
                        fullBodyDays += 1
                        XCTAssertTrue(day.spec.name.contains("Ganzkörper"), "\(kind)/\(days)d/\(minutes)min: \"\(day.spec.name)\"")
                        XCTAssertTrue(
                            (day.spec.localizationKey ?? "").contains("day_type.full_body#"),
                            "\(kind)/\(days)d/\(minutes)min: \(day.spec.localizationKey ?? "nil")"
                        )
                    }
                }
            }
        }
        XCTAssertGreaterThan(fullBodyDays, 0, "Test waere vakuos - kein breiter Ganzkoerper-Tag erzeugt")
    }

    /// Das bestehende Segment-Test in `PlanGeneratorTests` deckt nur 4-Tage-Plaene ab;
    /// die Umbenennung zu "Ganzkoerper N" gilt bei 1-3 Tagen und muss Name und Key
    /// ebenfalls synchron halten (sonst loest die UI den Titel nicht auf).
    func testNameAndLocalizationKeySegmentCountsStayInSyncAtOneToThreeDays() {
        for days in 1...3 {
            for minutes in [30, 60] {
                let result = PlanGenerator.generate(from: input(Self.strengthKinds.map {
                    selection($0, days: days, minutes: minutes)
                }))
                XCTAssertFalse(result.days.isEmpty)
                for day in result.days {
                    guard let key = day.spec.localizationKey else {
                        XCTFail("Tag \"\(day.spec.name)\" hat keinen localizationKey")
                        continue
                    }
                    let nameSegments = day.spec.name
                        .components(separatedBy: " · ")
                        .flatMap { $0.components(separatedBy: " & ") }
                        .count
                    let keySegments = key.split(separator: "#").first.map(String.init).map { part -> Int in
                        part.split(separator: "·").flatMap { $0.split(separator: "&") }.count
                    } ?? 0
                    XCTAssertEqual(nameSegments, keySegments, "\(days)d/\(minutes)min: name=\"\(day.spec.name)\" key=\"\(key)\"")
                }
            }
        }
    }

    // MARK: - PlanQualityAnalyzer (das Orakel selbst)

    /// Ohne diesen Test koennte die Matrix unten "gruen" sein, weil der Analyzer
    /// nichts findet - hier wird jede Fehlerart an einem absichtlich kaputten Plan
    /// nachgewiesen.
    func testAnalyzerReportsEveryDefectKindOnADeliberatelyBrokenPlan() {
        let broken = DaySpec(
            name: "Kaputt", type: .fullBody, sequenceIndex: 1,
            exercises: [
                ExerciseSpec(name: "Oberschenkel-Dehnung", sets: 3, repsMin: 10, repsMax: 12, restSeconds: 90, targetRir: 2),
                ExerciseSpec(name: "Plank", sets: 3, repsMin: 5, repsMax: 8, restSeconds: 90, targetRir: 2),
                ExerciseSpec(name: "Plank", sets: 3, repsMin: 20, repsMax: 30, restSeconds: 90, targetRir: 2),
                ExerciseSpec(name: "Liegestütze", sets: 9, repsMin: 10, repsMax: 12, restSeconds: 400, targetRir: 6),
                ExerciseSpec(name: "Inverted Row", sets: 3, repsMin: 10, repsMax: 12, restSeconds: 90, targetRir: 2),
                ExerciseSpec(name: "Kniebeuge (BW)", sets: 3, repsMin: 10, repsMax: 12, restSeconds: 90, targetRir: 2),
                ExerciseSpec(name: "Crunches (BW)", sets: 3, repsMin: 10, repsMax: 12, restSeconds: 90, targetRir: 2),
            ]
        )
        let result = PlanGenerator.Result(days: [.init(spec: broken, loadLevel: .medium)])
        let report = PlanQualityAnalyzer.analyze(result, input: input([selection(.bodyweight, days: 1, minutes: 45)]))
        let codes = Set(report.issues.map(\.code))
        for expected in [
            "stretchAsWorkingSet", "holdOutOfRange", "duplicateInDay", "restOutOfRange", "rirOutOfRange",
            "setsOutOfRange", "overBudget"
        ] {
            XCTAssertTrue(codes.contains(expected), "\(expected) nicht erkannt, erhalten: \(codes.sorted())")
        }
        XCTAssertEqual(report.verdict, .fail)
    }

    func testAnalyzerFlagsMissingMuscleCoverageWhenTheBudgetWouldHaveAllowedIt() {
        let day = DaySpec(
            name: "Zu wenig", type: .fullBody, sequenceIndex: 1,
            exercises: [ExerciseSpec(name: "Liegestütze", sets: 3, repsMin: 10, repsMax: 12, restSeconds: 90, targetRir: 2)]
        )
        let result = PlanGenerator.Result(days: [.init(spec: day, loadLevel: .medium)])
        let report = PlanQualityAnalyzer.analyze(result, input: input([selection(.bodyweight, days: 1, minutes: 90)]))
        XCTAssertTrue(report.issues.contains { $0.code == "missingMuscle" })
        XCTAssertEqual(report.verdict, .fail)
    }

    func testAnalyzerReportsAConflictNotAFailureWhenTheSessionIsSimplyTooShort() {
        let day = DaySpec(
            name: "Kurz", type: .fullBody, sequenceIndex: 1,
            exercises: [
                ExerciseSpec(name: "Liegestütze", sets: 3, repsMin: 10, repsMax: 12, restSeconds: 90, targetRir: 2),
                ExerciseSpec(name: "Inverted Row", sets: 3, repsMin: 10, repsMax: 12, restSeconds: 90, targetRir: 2),
            ]
        )
        let result = PlanGenerator.Result(days: [.init(spec: day, loadLevel: .medium)])
        let report = PlanQualityAnalyzer.analyze(result, input: input([selection(.bodyweight, days: 1, minutes: 15)]))
        XCTAssertTrue(report.issues.isEmpty, "\(report.issues)")
        XCTAssertTrue(report.limitations.contains { $0.code == "timeTooShortForMuscle" }, "\(report.limitations)")
        XCTAssertEqual(report.verdict, .conflict)
    }

    func testAnalyzerReportsTheBodyweightHamstringGapAsACatalogLimitationNotAStretch() {
        let result = PlanGenerator.generate(from: input([selection(.bodyweight, days: 3, minutes: 60)]))
        let report = PlanQualityAnalyzer.analyze(result, input: input([selection(.bodyweight, days: 3, minutes: 60)]))
        XCTAssertTrue(report.issues.isEmpty, "\(report.issues)")
        XCTAssertTrue(
            report.limitations.contains { $0.code == "poolLacksMuscle" && $0.detail.hasPrefix("hamstrings") },
            "Katalog-Luecke Koerpergewicht-Beinbeuger nicht gemeldet: \(report.limitations)"
        )
        XCTAssertFalse(result.days.flatMap(\.spec.exercises).contains { $0.name.contains("Dehnung") })
    }

    // MARK: - Matrix: Aequipment x Stufe x Ziel x Tage x Dauer

    /// Kein generierter Plan darf einen Qualitaetsmangel haben (Analyzer-Issue =
    /// vermeidbarer Generator-Fehler). Unvermeidbare Einschraenkungen (zu kurze
    /// Einheit, Katalog-Luecke) sind KEIN Fehler, werden aber im CI-Log gezaehlt
    /// und aufgelistet, damit sie sichtbar bleiben.
    func testMatrixNoGeneratedPlanHasAvoidableQualityDefects() {
        var checked = 0
        var verdicts: [PlanQualityReport.Verdict: Int] = [:]
        var limitationCounts: [String: Int] = [:]
        var failuresByCode: [String: [String]] = [:]

        for kind in Self.strengthKinds {
            for experience in DifficultyLevel.allCases {
                for goal in TrainingGoal.allCases {
                    for days in [1, 2, 4, 7] {
                        for minutes in [15, 30, 45, 75] {
                            let planInput = input([selection(kind, days: days, minutes: minutes, experience: experience)], goal: goal)
                            let result = PlanGenerator.generate(from: planInput)
                            let report = PlanQualityAnalyzer.analyze(result, input: planInput)
                            checked += 1
                            verdicts[report.verdict, default: 0] += 1
                            for limitation in report.limitations { limitationCounts[limitation.code, default: 0] += 1 }
                            for issue in report.issues {
                                failuresByCode[issue.code, default: []].append(
                                    "\(kind)/\(experience)/\(goal)/\(days)d/\(minutes)min -> \(issue.detail)"
                                )
                            }
                        }
                    }
                }
            }
        }

        print("PlanQualityMatrix: \(checked) Konfigurationen, PASS=\(verdicts[.pass] ?? 0) CONFLICT=\(verdicts[.conflict] ?? 0) FAIL=\(verdicts[.fail] ?? 0)")
        print("PlanQualityMatrix Einschraenkungen: \(limitationCounts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ", "))")
        let report = failuresByCode.sorted { $0.key < $1.key }.map { code, examples in
            "\(code): \(examples.count)x, z.B.\n    " + examples.prefix(4).joined(separator: "\n    ")
        }.joined(separator: "\n")
        XCTAssertTrue(failuresByCode.isEmpty, "Vermeidbare Qualitaetsmaengel:\n\(report)")
    }

    /// Beispielplaene fuer den Abschlussbericht (CI-Log) - kein Assert.
    func testPrintExamplePlansForTheReport() {
        let cases: [(String, PlanGeneratorInput)] = [
            ("Kurzhantel, 3 Tage, 60 Min, Muskelaufbau, Mittelstufe", input([selection(.dumbbell, days: 3, minutes: 60)], goal: .hypertrophy)),
            ("Koerpergewicht, 2 Tage, 45 Min, Fettabbau, Anfaenger", input([selection(.bodyweight, days: 2, minutes: 45, experience: .beginner)], goal: .weightLoss)),
            ("Langhantel, 1 Tag, 45 Min, Kraft, Mittelstufe", input([selection(.barbell, days: 1)], goal: .strength)),
            ("Maschine, 4 Tage, 60 Min, Muskelaufbau, Wiedereinsteiger", input([selection(.machine, days: 4, minutes: 60, experience: .beginner)], goal: .hypertrophy, track: .returner)),
        ]
        for (label, planInput) in cases {
            let result = PlanGenerator.generate(from: planInput)
            let report = PlanQualityAnalyzer.analyze(result, input: planInput)
            print("BEISPIELPLAN \(label) -> \(report.summary), Muskeln=\(report.coveredMajorMuscles.map(\.rawValue).sorted()), Muster=\(report.coveredPatterns.map(\.rawValue).sorted()), Minuten/Tag=\(report.estimatedSessionMinutes)\n\(describe(result))")
        }
    }
}
