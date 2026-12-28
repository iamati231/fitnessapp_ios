import XCTest
@testable import DeltiqCore

/// Der Start-Check entschaerft Ausdauereinheiten: bei gemeldeten Beschwerden oder wenn nur zuegiges Gehen geht, wird aus
/// jedem Lauf ein lockerer Lauf von hoechstens 20 Minuten, Radfahren wird genauso gekuerzt.
final class GentleCardioTests: XCTestCase {

    private let rationale = "key:planBuilder.rationale.cardio.gentle"

    private func evaluate(
        safety: SafetyStatus? = .clear, cardio: CardioBaselineAnswer? = nil
    ) -> BaselineBands {
        BaselineAssessmentEvaluator.evaluate(BaselineAssessment(
            date: Date(timeIntervalSince1970: 0), source: .selfAssessment, safetyStatus: safety,
            cardio: cardio.map { CardioBaseline(answer: $0) }))
    }

    /// Wie `.conservative`, nur das Ausdauer-Band ist ein anderes: so faellt jeder Unterschied auf den Lauf-Teil.
    private func bands(cardio: BaselineBand) -> BaselineBands {
        BaselineBands(push: .low, legs: .low, pull: .low, core: .low, cardio: cardio)
    }

    private func input(
        _ kinds: [TrainingTypeKind], days: Int = 3, minutes: Int = 45, format: WorkoutTimeFormat? = nil,
        bands: BaselineBands?
    ) -> PlanGeneratorInput {
        PlanGeneratorInput(
            selections: kinds.map {
                PlanGeneratorTypeSelection(
                    kind: $0, daysPerWeek: days, sessionDurationMinutes: minutes, experience: .advanced,
                    timeFormat: $0.isCardio ? format : nil)
            },
            equipmentPreferences: [.barbell], usesFixedWeekdays: false, trainingGoal: .endurance,
            baselineBands: bands, equipmentProfile: .gymFull)
    }

    private func days(_ input: PlanGeneratorInput) -> [DaySpec] {
        PlanGenerator.generate(from: input).days.map(\.spec)
    }

    private func exercises(_ input: PlanGeneratorInput) -> [ExerciseSpec] {
        days(input).flatMap(\.exercises)
    }

    // MARK: - Erzeugte Plaene

    /// Der Fall aus der Aufgabe: "Laufen & Ausdauer", Starter, 3 Tage, Sicherheitsfrage "Ja oder unsicher".
    func testComplaintsMakeTheOnboardingRunningPlanGentle() throws {
        let request = OnboardingPlanRequest(
            goal: .endurance, track: .starter, days: 3, environment: .gym,
            equipmentContext: EquipmentPlanningResolver.resolve(
                environment: .gym, individualProfile: UserEquipmentProfile(), confirmedComplete: false),
            confirmedLegacyEquipment: [], enduranceModality: .running,
            baselineBands: evaluate(safety: .flagged))
        guard case .generated(let plan) = OnboardingPlanRecommender.recommend(request) else {
            return XCTFail("Der Fall muss ueber den Generator laufen")
        }
        let training = plan.result.days.map(\.spec).filter { !ActiveRecoveryDay.isRecoveryDay($0) }

        XCTAssertEqual(training.count, 3)
        XCTAssertEqual(Set(training.map(\.name)), ["Ruhiger Lauf A", "Ruhiger Lauf B", "Ruhiger Lauf C"])
        for run in training.flatMap(\.exercises) {
            XCTAssertEqual(run.name, "Easy Run")
            XCTAssertEqual(run.sets, 1)
            XCTAssertNil(run.targetDistanceKm)
            XCTAssertEqual(run.targetDurationMinutes, 20)
            XCTAssertEqual(run.coachingRationale, rationale)
        }
    }

    /// Ein alter Check ohne Sicherheitsantwort zaehlt fuer die Ausdauer mit seiner Cardio-Antwort.
    func testWalkingOnlyCountsTooAlsoInAnOldCheckWithoutSafetyAnswer() {
        for gentle in [evaluate(cardio: .canWalkBriskly10Min), evaluate(safety: nil, cardio: .canWalkBriskly10Min)] {
            XCTAssertEqual(exercises(input([.running], bands: gentle)).map(\.name), ["Easy Run", "Easy Run", "Easy Run"])
        }
    }

    func testEveryOtherCheckKeepsTheThreeZones() {
        let others: [BaselineBands?] = [
            nil, .conservative, evaluate(cardio: .canJogEasy10Min), evaluate(cardio: .runsRegularly),
            evaluate(cardio: .unsure), evaluate(safety: nil), evaluate(safety: nil, cardio: .canJogEasy10Min),
            evaluate(safety: nil, cardio: .runsRegularly), evaluate(safety: nil, cardio: .unsure),
        ]
        for other in others {
            let runs = exercises(input([.running], bands: other))
            XCTAssertEqual(Set(runs.map(\.name)), ["Easy Run", "Intervals", "Tempo Run"])
            XCTAssertEqual(runs.first { $0.name == "Easy Run" }?.targetDurationMinutes, 45)
        }
    }

    func testAShorterSessionStaysShorter() {
        let runs = exercises(input([.running], minutes: 15, bands: bands(cardio: .veryLow)))
        XCTAssertEqual(runs.map(\.targetDurationMinutes), [15, 15, 15])
    }

    func testCyclingIsCutToTheSameDuration() {
        let gentle = exercises(input([.cycling], bands: bands(cardio: .veryLow)))
        XCTAssertEqual(gentle.map(\.targetDurationMinutes), [20, 20, 20])
        // Nur die Dauer: der Lauf-Hinweis spricht vom Gehen, und eine ohnehin kurze Fahrt bleibt unveraendert.
        XCTAssertEqual(gentle.map(\.coachingRationale), [nil, nil, nil])

        let normal = exercises(input([.cycling], bands: .conservative))
        XCTAssertEqual(normal.map(\.targetDurationMinutes), [45, 45, 45])
        XCTAssertEqual(
            days(input([.cycling], minutes: 20, bands: bands(cardio: .veryLow))),
            days(input([.cycling], minutes: 20, bands: .conservative)))
    }

    func testSelfChosenTimeFormatsStay() {
        for format in [WorkoutTimeFormat.amrap, .emom, .forTime] {
            let gentle = PlanGenerator.generate(from: input([.running], format: format, bands: bands(cardio: .veryLow))).days
            let normal = PlanGenerator.generate(from: input([.running], format: format, bands: .conservative)).days
            XCTAssertEqual(gentle.map(\.spec), normal.map(\.spec), "\(format)")
            XCTAssertEqual(gentle.map(\.loadLevel), normal.map(\.loadLevel), "\(format)")
        }
    }

    /// Die Badges rechnen relativ zur Woche: entschaerfte Laeufe duerfen einen unveraenderten Krafttag nicht aufruecken
    /// lassen. Sichtbar wird das, wenn der Krafttag leichter ist als die geplanten Intervalle.
    func testGentleRunsDoNotRaiseTheBadgeOfAStrengthDay() {
        let strengthDays = { (experience: DifficultyLevel, cardio: BaselineBand) -> [PlanGenerator.Result.GeneratedDay] in
            let selections = [(TrainingTypeKind.bodyweight, 1), (.running, 2)].map {
                PlanGeneratorTypeSelection(
                    kind: $0.0, daysPerWeek: $0.1, sessionDurationMinutes: 60, experience: experience)
            }
            let bands = BaselineBands(push: .veryLow, legs: .veryLow, pull: .veryLow, core: .veryLow, cardio: cardio)
            return PlanGenerator.generate(from: PlanGeneratorInput(
                selections: selections, equipmentPreferences: [.barbell], usesFixedWeekdays: false,
                trainingGoal: .endurance, baselineBands: bands, equipmentProfile: .gymFull
            )).days.filter { $0.spec.type != .cardio }
        }
        for experience in DifficultyLevel.allCases {
            let gentle = strengthDays(experience, .veryLow)
            XCTAssertEqual(gentle.count, 1, "\(experience)")
            XCTAssertEqual(gentle.map(\.loadLevel), strengthDays(experience, .high).map(\.loadLevel), "\(experience)")
        }
    }

    /// Auch Rad neben Laufen und eine reine Ausdauerwoche: ein entschaerfter Tag steht nie ueber "Locker", und Laeufe und
    /// Fahrten bleiben auf ihren Plaetzen.
    func testAGentleEnduranceDayIsNeverShownAboveEasy() {
        let mixes: [[TrainingTypeKind]] = [[.running], [.cycling], [.running, .cycling], [.barbell, .running, .cycling]]
        for kinds in mixes {
            for count in 1...3 {
                let gentle = PlanGenerator.generate(from: input(kinds, days: count, bands: bands(cardio: .veryLow))).days
                let normal = PlanGenerator.generate(from: input(kinds, days: count, bands: .conservative)).days
                let levels = gentle.filter { $0.spec.type == .cardio }.map(\.loadLevel)
                XCTAssertEqual(levels, Array(repeating: .easy, count: levels.count), "\(kinds) \(count)")
                XCTAssertEqual(
                    gentle.map(\.spec.enduranceSportKind), normal.map(\.spec.enduranceSportKind), "\(kinds) \(count)")
            }
        }
    }

    func testTheStrengthDaysOfAMixedPlanDoNotChange() {
        let strength = { (all: [DaySpec]) in all.filter { $0.type != .cardio } }
        let gentle = days(input([.barbell, .running], days: 2, bands: bands(cardio: .veryLow)))
        let normal = days(input([.barbell, .running], days: 2, bands: .conservative))
        XCTAssertEqual(strength(gentle).count, 2)
        XCTAssertEqual(Set(strength(gentle).map(\.exercises)), Set(strength(normal).map(\.exercises)))
    }

    /// Der Check aendert nie, welche Art Tag wo liegt: "Neu rechnen" ordnet nach der Position zu und laesst trainierte
    /// Tage stehen - bei verschobener Reihenfolge stuende ein Krafttag doppelt da und ein anderer fehlte.
    func testTheCheckNeverMovesADayOfAMixedPlan() {
        var moved: [String] = []
        var badRuns: [String] = []
        for strength in [TrainingTypeKind.barbell, .bodyweight] {
            for cardio in [TrainingTypeKind.running, .cycling] {
                for (strengthDays, cardioDays) in [(2, 1), (2, 2), (2, 3), (3, 1), (3, 2), (3, 3), (4, 1), (4, 2), (4, 3)] {
                    for minutes in [30, 45, 60] {
                        for track in [nil, ExperienceTrack.returner] {
                            let plan = { (cardioBand: BaselineBand) in
                                PlanGenerator.generate(from: PlanGeneratorInput(
                                    selections: [(strength, strengthDays), (cardio, cardioDays)].map {
                                        PlanGeneratorTypeSelection(
                                            kind: $0.0, daysPerWeek: $0.1, sessionDurationMinutes: minutes,
                                            experience: .intermediate)
                                    },
                                    equipmentPreferences: [.barbell], usesFixedWeekdays: false,
                                    trainingGoal: .hybrid, baselineBands: self.bands(cardio: cardioBand),
                                    equipmentProfile: .gymFull, experienceTrack: track)).days
                            }
                            let gentle = plan(.veryLow)
                            let normal = plan(.moderate)
                            let label = "\(strength) \(strengthDays) + \(cardio) \(cardioDays), \(minutes) Min., \(String(describing: track))"
                            let strengthByPosition = { (all: [PlanGenerator.Result.GeneratedDay]) in
                                all.map { $0.spec.type == .cardio ? [] : $0.spec.exercises }
                            }
                            if gentle.map(\.spec.type) != normal.map(\.spec.type)
                                || strengthByPosition(gentle) != strengthByPosition(normal) {
                                moved.append(label)
                            }
                            // Ein lockerer 20-Minuten-Teil gilt nicht als harte Einheit.
                            let runs = gentle.filter { $0.spec.type == .cardio }
                            if runs.count != cardioDays || runs.contains(where: {
                                $0.loadLevel != .easy || $0.spec.exercises.map(\.targetDurationMinutes) != [20]
                            }) {
                                badRuns.append(label)
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(moved.count, 0, moved.prefix(5).joined(separator: " | "))
        XCTAssertEqual(badRuns.count, 0, badRuns.prefix(5).joined(separator: " | "))
    }

    func testTheWeeklyTotalCountsTheShortenedSessions() {
        let gentle = bands(cardio: .veryLow)
        XCTAssertEqual(input([.running], bands: gentle).weeklyTrainingMinutes, 60)
        XCTAssertEqual(input([.barbell, .cycling], days: 2, bands: gentle).weeklyTrainingMinutes, 130)
        XCTAssertEqual(input([.running], minutes: 15, bands: gentle).weeklyTrainingMinutes, 45)
        XCTAssertEqual(input([.running], format: .amrap, bands: gentle).weeklyTrainingMinutes, 135)
        XCTAssertEqual(input([.running], bands: .conservative).weeklyTrainingMinutes, 135)
    }

    /// So frischt "Neu rechnen" die Baender eines vorhandenen Plans auf.
    func testRefreshedBandsApplyTheCheck() {
        let refreshed = input([.running], bands: .conservative)
            .refreshing(baselineBands: bands(cardio: .veryLow), experienceTrack: nil)
        XCTAssertEqual(exercises(refreshed).map(\.name), ["Easy Run", "Easy Run", "Easy Run"])
    }

    // MARK: - Vorlagen

    private func resolved(_ template: ProgramTemplate, bands: BaselineBands) -> ResolvedPlanSelection {
        PlanSelectionResolver.resolve(
            template: template, profile: .gymFull,
            context: SubstitutionContext(goal: .endurance, experienceTrack: nil), focus: .balanced
        ).withBaselineSubstitution(bands: bands)
    }

    private var hybridTemplates: [ProgramTemplate] {
        ProgramTemplates.all.filter { !Set($0.targetGoals).isDisjoint(with: [.hybrid, .endurance]) }
    }

    func testHybridTemplatesBecomeGentle() {
        XCTAssertEqual(hybridTemplates.count, 3)
        for template in hybridTemplates {
            let gentle = resolved(template, bands: bands(cardio: .veryLow)).days
            let normal = resolved(template, bands: .conservative).days
            XCTAssertEqual(gentle.count, normal.count, template.id)
            XCTAssertEqual(gentle.filter { $0.type != .cardio }, normal.filter { $0.type != .cardio }, template.id)

            let cardioDays = gentle.filter { $0.type == .cardio }
            XCTAssertFalse(cardioDays.isEmpty, template.id)
            for day in cardioDays {
                XCTAssertEqual(day.name, "Easy Run", template.id)
                XCTAssertEqual(day.localizationKey, "plan.day.easyRun", template.id)
                XCTAssertEqual(day.exercises.filter { $0.role == .workingSet }.count, 1, template.id)
                for run in day.exercises where run.role == .workingSet {
                    XCTAssertEqual(run.name, "Easy Run", template.id)
                    XCTAssertNil(run.targetDistanceKm, template.id)
                    XCTAssertEqual(run.targetDurationMinutes, 20, template.id)
                    XCTAssertEqual(run.coachingRationale, rationale, template.id)
                    XCTAssertEqual(run.enduranceSportKind, .running, template.id)
                }
            }
            // Das Ein- und Auslaufen im Gehen bleibt, wie es ist.
            let walks = { (all: [DaySpec]) in all.flatMap(\.exercises).filter { $0.role != .workingSet } }
            XCTAssertEqual(walks(gentle), walks(normal), template.id)
        }
    }

    func testHybridTemplatesStayForARunner() {
        for template in hybridTemplates {
            XCTAssertEqual(
                resolved(template, bands: bands(cardio: .high)).days,
                resolved(template, bands: .conservative).days, template.id)
        }
    }

    /// Die Wochen-Vorschau im Onboarding nennt dieselben Tage wie der uebernommene Plan.
    func testTheWeekPreviewNamesTheDaysOfTheAdoptedPlan() {
        for template in ProgramTemplates.all {
            for check in [nil, bands(cardio: .veryLow), bands(cardio: .high)] {
                let preview = template.previewDays(for: check)
                let adopted = resolved(template, bands: check ?? .conservative).days
                XCTAssertEqual(preview.map(\.name), adopted.map(\.name), template.id)
                XCTAssertEqual(preview.map(\.localizationKey), adopted.map(\.localizationKey), template.id)
                XCTAssertEqual(preview.map(\.sequenceIndex), adopted.map(\.sequenceIndex), template.id)
            }
        }
    }

    /// Die kurzen Rad-, Laufband- und Stepper-Teile am Ende von Kraft-Tagen sind keine Lauf-Einheiten.
    func testStrengthTemplatesDoNotChange() {
        for template in ProgramTemplates.all where !hybridTemplates.contains(where: { $0.id == template.id }) {
            XCTAssertEqual(
                resolved(template, bands: bands(cardio: .veryLow)).days,
                resolved(template, bands: .conservative).days, template.id)
        }
    }
}
