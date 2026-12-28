import XCTest
@testable import DeltiqCore

/// Meldet jemand im Start-Check Beschwerden (`SafetyStatus.flagged`), kommen die Grunduebungen mit Langhantel und
/// Kettlebell nicht als Lueckenfueller in den Plan (Nutzerentscheidung). Die Baender allein sagen das nicht: "sehr
/// niedrig" entsteht auch aus schwachen Testwerten und aus alten Checks ohne die Sicherheitsfrage - dort bleibt alles
/// wie bisher.
final class PlanGeneratorComplaintsTests: XCTestCase {

    /// Ein Check, der in jeder Familie "sehr niedrig" ergibt, gleich wie die Sicherheitsfrage beantwortet ist.
    private func check(_ safety: SafetyStatus?) -> BaselineAssessment {
        BaselineAssessment(
            date: Date(timeIntervalSince1970: 0), source: .selfAssessment, safetyStatus: safety,
            pushSelfAssessment: .unsureNoCleanRep, legsSelfAssessment: .unsureNoCleanRep,
            pullSelfAssessment: .unsureNoCleanRep)
    }

    /// Wie der Builder ohne Start-Check, mit nur einem Geraet.
    private func builderInput(
        _ experience: DifficultyLevel = .beginner, days: Int = 3, kind: TrainingTypeKind = .barbell
    ) -> PlanGeneratorInput {
        PlanGeneratorInput(
            selections: [PlanGeneratorTypeSelection(
                kind: kind, daysPerWeek: days, sessionDurationMinutes: 45, experience: experience)],
            equipmentPreferences: [kind == .kettlebell ? .kettlebell : .barbell], usesFixedWeekdays: false,
            trainingGoal: .strength, baselineBands: .conservative)
    }

    private func basics(_ result: PlanGenerator.Result) -> Set<String> {
        PlanGenerator.barbellBasicNames.union(PlanGenerator.kettlebellBasicNames)
            .intersection(result.days.flatMap(\.spec.exercises).map(\.name))
    }

    func testReportedComplaintsTakeTheBarbellBasicsOutOfABuiltPlan() throws {
        let cases: [(DifficultyLevel, Int)] = [
            (.beginner, 1), (.beginner, 3), (.beginner, 4), (.intermediate, 3), (.advanced, 4),
        ]
        for (experience, days) in cases {
            let input = builderInput(experience, days: days)
            let built = PlanGenerator.generate(from: input)
            XCTAssertFalse(basics(built).isEmpty, "\(experience), \(days) Tage")

            let checked = try XCTUnwrap(PlanGenerator.applyingStartCheck(check(.flagged), to: built, input: input))

            XCTAssertEqual(basics(checked.result), [], "\(experience), \(days) Tage")
            // "Neu rechnen" aus dem gespeicherten Input ergibt dasselbe.
            XCTAssertEqual(basics(PlanGenerator.generate(from: checked.input)), [], "\(experience), \(days) Tage")
        }
    }

    func testVeryLowWithoutAReportKeepsTheBarbellBasics() throws {
        for safety in [nil, .clear] as [SafetyStatus?] {
            let input = builderInput()

            let checked = try XCTUnwrap(PlanGenerator.applyingStartCheck(
                check(safety), to: PlanGenerator.generate(from: input), input: input))

            XCTAssertEqual(checked.input.baselineBands?.legs, .veryLow)
            XCTAssertEqual(basics(checked.result), PlanGenerator.barbellBasicNames, "\(String(describing: safety))")
        }
    }

    /// "Neu rechnen" frischt Baender und Antwort zusammen auf (`refreshing`).
    func testRecalculatingFollowsTheNewestAnswer() {
        let veryLow = BaselineAssessmentEvaluator.evaluate(check(.clear))
        func recalculated(_ stored: PlanGeneratorInput, _ safety: SafetyStatus?) -> PlanGeneratorInput {
            stored.refreshing(baselineBands: veryLow, baselineSafetyStatus: safety, experienceTrack: nil)
        }
        let healthy = recalculated(builderInput(), .clear)
        let reported = recalculated(healthy, .flagged)

        XCTAssertEqual(basics(PlanGenerator.generate(from: healthy)), PlanGenerator.barbellBasicNames)
        XCTAssertEqual(basics(PlanGenerator.generate(from: reported)), [])
        for _ in 0..<20 {
            XCTAssertEqual(basics(PlanGenerator.generate(from: reported, shuffle: true)), [])
        }
        // Spaeter beschwerdefrei, oder ein alter Check ohne die Frage: die Uebungen kommen zurueck.
        for safety in [.clear, nil] as [SafetyStatus?] {
            XCTAssertEqual(
                basics(PlanGenerator.generate(from: recalculated(reported, safety))), PlanGenerator.barbellBasicNames,
                "\(String(describing: safety))")
        }
        // Ohne Start-Check im Profil bleibt die gespeicherte Antwort.
        XCTAssertEqual(reported.refreshing(baselineBands: nil, experienceTrack: nil).baselineSafetyStatus, .flagged)
    }

    func testTheAnswerIsStoredWithThePlanAndSurvivesEveryCopy() throws {
        let reported = builderInput().withStartCheck(
            bands: BaselineAssessmentEvaluator.evaluate(check(.flagged)), safetyStatus: .flagged,
            firstWeekIntensity: .comfortablyChallenging)
        let data = try JSONEncoder().encode(reported)
        XCTAssertEqual(try JSONDecoder().decode(PlanGeneratorInput.self, from: data), reported)

        // Bestandsplaene: eine gespeicherte Eingabe ohne den Schluessel bleibt lesbar.
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNotNil(json.removeValue(forKey: "baselineSafetyStatus"))
        let old = try JSONDecoder().decode(PlanGeneratorInput.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(old.baselineSafetyStatus)
        XCTAssertEqual(old.baselineBands, reported.baselineBands)

        XCTAssertEqual(reported.withBaselineBands(.conservative).baselineSafetyStatus, .flagged)
        XCTAssertEqual(reported.withEquipmentProfile(UserEquipmentProfile()).baselineSafetyStatus, .flagged)
        XCTAssertEqual(reported.stampingEquipmentProfile(UserEquipmentProfile()).baselineSafetyStatus, .flagged)
    }

    /// Auch der im Onboarding empfohlene Plan wird mit der Antwort gespeichert.
    func testTheRecommendedOnboardingPlanRemembersTheAnswer() {
        let context = EquipmentPlanningResolver.resolve(
            environment: .gym, individualProfile: UserEquipmentProfile(), confirmedComplete: false)
        let request = OnboardingPlanRequest(
            goal: .strength, track: .starter, days: 3, environment: .gym, equipmentContext: context,
            confirmedLegacyEquipment: [], enduranceModality: nil,
            baselineBands: BaselineAssessmentEvaluator.evaluate(check(.flagged)), baselineSafetyStatus: .flagged)

        guard case .generated(let plan) = OnboardingPlanRecommender.generate(request) else { return XCTFail("Kein Plan") }

        XCTAssertEqual(plan.input.baselineSafetyStatus, .flagged)
    }

    /// Ohne die Grunduebungen bleibt ein gueltiger Plan, der seine Luecken nennt.
    func testTheReducedPlanIsStillValidAndNamesItsGaps() {
        let input = builderInput().withStartCheck(
            bands: BaselineAssessmentEvaluator.evaluate(check(.flagged)), safetyStatus: .flagged,
            firstWeekIntensity: .comfortablyChallenging)
        let result = PlanGenerator.generate(from: input)

        XCTAssertEqual(result.days.count, 3)
        XCTAssertEqual(PlanQualityAnalyzer.analyze(result, input: input).issues.map(\.code), [])
        let missing = PlanCoverageNotice.notices(for: result, input: input).filter { $0.cause == .catalogFlagged }
        XCTAssertTrue(
            [.chest, .back, .quads].allSatisfy { muscle in missing.contains { $0.subject == .muscle(muscle) } },
            "\(missing.map(\.id))")
    }

    /// Der Lueckenhinweis schiebt eine Luecke bei gemeldeten Beschwerden nicht allein auf die Ausstattung
    /// (eigene Ursache, eigener Text). Ohne Meldung bleibt der bisherige Hinweis.
    func testGapNoticesNameReportedComplaints() throws {
        for kind in [TrainingTypeKind.barbell, .kettlebell] {
            for safety in [nil, .clear, .flagged] as [SafetyStatus?] {
                let input = builderInput(kind: kind)
                let checked = try XCTUnwrap(PlanGenerator.applyingStartCheck(
                    check(safety), to: PlanGenerator.generate(from: input), input: input))

                let notices = PlanCoverageNotice.notices(for: checked.result, input: checked.input)

                XCTAssertEqual(
                    Set(notices.map(\.cause)), safety == .flagged ? [.catalogFlagged] : [.catalog],
                    "\(kind), \(String(describing: safety))")
            }
        }
    }

    /// Die Karte nennt alle Luecken dieses Plans in einer Zeile statt den langen Satz je Luecke zu wiederholen.
    func testTheReducedPlanNamesAllGapsInOneLine() {
        let input = builderInput().withStartCheck(
            bands: BaselineAssessmentEvaluator.evaluate(check(.flagged)), safetyStatus: .flagged,
            firstWeekIntensity: .comfortablyChallenging)
        let notices = PlanCoverageNotice.notices(for: PlanGenerator.generate(from: input), input: input)

        let lines = PlanCoverageNotice.lines(notices)

        XCTAssertGreaterThan(notices.count, 1)
        XCTAssertEqual(lines.map(\.cause), [.catalogFlagged])
        XCTAssertEqual(lines.first?.subjects, notices.map(\.subject))
    }

    /// Dieselbe Ausnahme gilt fuer Kettlebell-Rudern und -Bodendruecken (Nutzerentscheidung).
    func testReportedComplaintsTakeTheKettlebellBasicsOutToo() throws {
        let cases: [(DifficultyLevel, Int)] = [
            (.beginner, 1), (.beginner, 3), (.beginner, 4), (.intermediate, 3), (.advanced, 4),
        ]
        for (experience, days) in cases {
            let input = builderInput(experience, days: days, kind: .kettlebell)
            let built = PlanGenerator.generate(from: input)
            XCTAssertFalse(basics(built).isEmpty, "\(experience), \(days) Tage")

            let checked = try XCTUnwrap(PlanGenerator.applyingStartCheck(check(.flagged), to: built, input: input))

            XCTAssertEqual(basics(checked.result), [], "\(experience), \(days) Tage")
            for _ in 0..<10 {
                XCTAssertEqual(basics(PlanGenerator.generate(from: checked.input, shuffle: true)), [])
            }
        }
    }

    func testVeryLowWithoutAReportKeepsTheKettlebellBasics() throws {
        for safety in [nil, .clear] as [SafetyStatus?] {
            let input = builderInput(kind: .kettlebell)

            let checked = try XCTUnwrap(PlanGenerator.applyingStartCheck(
                check(safety), to: PlanGenerator.generate(from: input), input: input))

            XCTAssertEqual(basics(checked.result), PlanGenerator.kettlebellBasicNames, "\(String(describing: safety))")
        }
    }
}
