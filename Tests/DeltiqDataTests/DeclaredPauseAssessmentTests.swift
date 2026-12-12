#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// #318 Punkt 5: die Onboarding-Antwort "wie lange Pause?" steuert die erste Rueckfrage am Trainingsstart, solange es
/// keine Historie gibt (`AbsenceDeload.assessDeclaredPause`). Abnahmekriterium: "> 3 Monate" fuehrt in der ersten
/// Einheit zur passenden Stufe, nicht zu mehr. Die Stufen-Abbildung steht in `DeclaredPauseTests` (Core); hier der
/// reale Zusammenbau mit echtem `ModelContainer`, echten Uebungen und isolierten `UserDefaults`.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class DeclaredPauseAssessmentTests: XCTestCase {

    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(for: Schema(AppSchema.types), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    /// Isolierte `UserDefaults`: parallele Tests sollen sich nicht ueber die Absenz-Schluessel stoeren.
    private func makeDefaults(declared pause: PauseLength? = nil) -> UserDefaults {
        let suiteName = "DeclaredPauseAssessmentTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suiteName) }
        AbsenceDeload.declarePause(pause, defaults: defaults)
        return defaults
    }

    private struct Scene {
        /// Haelt den Container am Leben - der Kontext allein tut das nicht.
        let container: ModelContainer
        let context: ModelContext
        let day: TrainingDay
        let squat: Exercise
        let curl: Exercise
    }

    /// Aktiver Plan mit einer Verbund- und einer Isolations-Uebung - keine Historie.
    private func makeScene(squat: Double? = 100, curl: Double? = 20) throws -> Scene {
        let container = try makeContainer()
        let context = container.mainContext
        let plan = TrainingPlan(name: "Plan", programType: "custom", isActive: true)
        context.insert(plan)
        let day = TrainingDay(name: "Ganzkörper", weekday: 2, type: .fullBody, plan: plan)
        context.insert(day)
        let squatExercise = Exercise(
            name: "Back Squat", exerciseTemplateID: UUID(), suggestedWeight: squat, orderIndex: 0, isCompound: true, day: day
        )
        let curlExercise = Exercise(
            name: "Curl", exerciseTemplateID: UUID(), suggestedWeight: curl, orderIndex: 1, isCompound: false, day: day
        )
        context.insert(squatExercise)
        context.insert(curlExercise)
        try context.save()
        return Scene(container: container, context: context, day: day, squat: squatExercise, curl: curlExercise)
    }

    private func logSession(_ scene: Scene, exercise: Exercise, endedAt end: Date) throws {
        let session = WorkoutSession(startTime: end.addingTimeInterval(-3600), endTime: end, isCompleted: true, day: scene.day)
        scene.context.insert(session)
        scene.context.insert(ExerciseLog(setIndex: 0, weight: 60, reps: 8, rir: 2, exercise: exercise, session: session))
        try scene.context.save()
    }

    // MARK: - Die passende Stufe, nicht mehr

    func testThreeToTwelveMonthsOffersTheNinetyDayStageAndLowersTheWeightsExactlyThatMuch() throws {
        let scene = try makeScene()
        let defaults = makeDefaults(declared: .threeToTwelveMonths)

        let assessment = try XCTUnwrap(AbsenceDeload.assessDeclaredPause(in: scene.context, defaults: defaults))
        XCTAssertEqual(assessment.gapDays, 90, "die Untergrenze der Antwort, nicht die Mitte")
        XCTAssertEqual(assessment.recommendedFactor, 0.75, accuracy: 1e-9)
        XCTAssertFalse(assessment.needsRetest, "'3-12 Monate' ist nicht schon der Wiedertest ab einem halben Jahr")
        XCTAssertTrue(assessment.isDeclaredPause)

        try AbsenceDeload.apply(in: scene.context, factor: assessment.recommendedFactor, defaults: defaults)
        XCTAssertEqual(scene.squat.suggestedWeight, 75, "Verbund: 100 kg x 0,75 - nicht mehr")
        let expectedCurl = ComebackAdvisor.reducedWeight(
            current: 20,
            factor: ComebackAdvisor.factor(forCompoundFactor: 0.75, isCompound: false),
            increment: 2.5
        )
        XCTAssertEqual(scene.curl.suggestedWeight, expectedCurl, "Isolation wird milder reduziert (DEL-241)")
        XCTAssertLessThan(try XCTUnwrap(scene.curl.suggestedWeight), 20)
        XCTAssertGreaterThan(try XCTUnwrap(scene.curl.suggestedWeight), 20 * 0.75 - 2.5, "nicht staerker als die Verbund-Stufe")
    }

    func testSixToTwelveWeeksOffersTheMilderStage() throws {
        let scene = try makeScene()
        let defaults = makeDefaults(declared: .sixToTwelveWeeks)

        let assessment = try XCTUnwrap(AbsenceDeload.assessDeclaredPause(in: scene.context, defaults: defaults))
        XCTAssertEqual(assessment.gapDays, 42)
        XCTAssertEqual(assessment.recommendedFactor, 0.85, accuracy: 1e-9)

        try AbsenceDeload.apply(in: scene.context, factor: assessment.recommendedFactor, defaults: defaults)
        XCTAssertEqual(scene.squat.suggestedWeight, 85)
    }

    /// Ueber einem Jahr ist die alte Last keine Referenz: der Wiedertest-Hinweis ist der Zweck und braucht keine
    /// Gewichte. Bei "3-12 Monate" ohne Gewichte gibt es dagegen nichts zu senken - keine leere Zeremonie.
    func testOverOneYearAsksForARetestWithoutWeightsButTheOtherAnswersNeedSomethingToLower() throws {
        let noWeights = try makeScene(squat: nil, curl: nil)

        let retest = try XCTUnwrap(
            AbsenceDeload.assessDeclaredPause(in: noWeights.context, defaults: makeDefaults(declared: .overOneYear))
        )
        XCTAssertTrue(retest.needsRetest)
        XCTAssertEqual(retest.gapDays, 365)
        XCTAssertEqual(retest.recommendedFactor, 1.0, accuracy: 1e-9)
        XCTAssertTrue(retest.isDeclaredPause)

        XCTAssertNil(AbsenceDeload.assessDeclaredPause(in: noWeights.context, defaults: makeDefaults(declared: .threeToTwelveMonths)))
        XCTAssertNil(AbsenceDeload.assessDeclaredPause(in: noWeights.context, defaults: makeDefaults(declared: .sixToTwelveWeeks)))
    }

    // MARK: - Nur ohne Historie, nur mit Antwort

    func testNothingIsAskedWithoutAnAnswerOrWithAnUnreadableOne() throws {
        let scene = try makeScene()
        XCTAssertNil(AbsenceDeload.assessDeclaredPause(in: scene.context, defaults: makeDefaults()), "keine Antwort")

        let garbled = makeDefaults()
        garbled.set("seitGestern", forKey: AbsenceDeload.declaredPauseKey)
        XCTAssertNil(AbsenceDeload.assessDeclaredPause(in: scene.context, defaults: garbled), "unbekannter Wert")
    }

    func testDeclarePauseWritesTheAnswerAndAnotherAnswerClearsIt() {
        let defaults = makeDefaults()
        AbsenceDeload.declarePause(.overOneYear, defaults: defaults)
        XCTAssertEqual(defaults.string(forKey: AbsenceDeload.declaredPauseKey), PauseLength.overOneYear.rawValue)
        AbsenceDeload.declarePause(nil, defaults: defaults)
        XCTAssertNil(defaults.object(forKey: AbsenceDeload.declaredPauseKey), "keine lange Pause = eine fruehere Antwort verfaellt")
    }

    /// Mit der ersten Kraft-Session uebernimmt die gemessene Luecke: die Antwort wird nicht mehr gelesen, und die
    /// gemessene Pause hat Vorrang (`assess ?? assessDeclaredPause` am Trainingsstart).
    func testTheFirstStrengthSessionHandsOverToTheMeasuredGap() throws {
        let scene = try makeScene()
        let defaults = makeDefaults(declared: .threeToTwelveMonths)
        XCTAssertNotNil(AbsenceDeload.assessDeclaredPause(in: scene.context, defaults: defaults), "vor der ersten Einheit")

        try logSession(scene, exercise: scene.squat, endedAt: Date().addingTimeInterval(-3 * 86_400))
        XCTAssertNil(AbsenceDeload.assessDeclaredPause(in: scene.context, defaults: defaults), "mit Historie: gemessen, nicht angegeben")
    }

    func testAMeasuredPauseWinsAndIsNotMarkedAsDeclared() throws {
        let scene = try makeScene()
        let defaults = makeDefaults(declared: .overOneYear)
        let lastSession = Date().addingTimeInterval(-20 * 86_400)
        for offset in [-2.0, -1.0, 0.0] {
            try logSession(scene, exercise: scene.squat, endedAt: lastSession.addingTimeInterval(offset * 86_400))
        }

        let measured = try XCTUnwrap(AbsenceDeload.assess(in: scene.context, defaults: defaults))
        XCTAssertFalse(measured.isDeclaredPause)
        XCTAssertEqual(measured.gapDays, 20, "die echte Luecke, nicht die angegebene Pause")
        XCTAssertFalse(measured.needsRetest)
        XCTAssertNil(AbsenceDeload.assessDeclaredPause(in: scene.context, defaults: defaults))
    }

    /// Cardio ist kein Krafttraining: wer nur gelaufen ist, hat fuer die Gewichte weiterhin keine Historie.
    func testCardioOnlyHistoryDoesNotCountAsStrengthHistory() throws {
        let scene = try makeScene()
        let run = Exercise(name: "Lauf", isCardio: true, day: scene.day)
        scene.context.insert(run)
        try logSession(scene, exercise: run, endedAt: Date().addingTimeInterval(-5 * 86_400))

        XCTAssertNotNil(AbsenceDeload.assessDeclaredPause(in: scene.context, defaults: makeDefaults(declared: .threeToTwelveMonths)))
    }

    /// Der Rueckblick (`FourWeekReviewAssembler`) ruft `assess` - und meldet damit nur GEMESSENE Pausen als Comeback.
    func testTheMeasuredAssessmentIgnoresTheAnswerSoTheReviewOnlyReportsRealBreaks() throws {
        let scene = try makeScene()
        let defaults = makeDefaults(declared: .overOneYear)
        XCTAssertNil(AbsenceDeload.assess(in: scene.context, defaults: defaults))
    }

    // MARK: - Einmal

    func testDecliningSettlesTheAnswerForGood() throws {
        let scene = try makeScene()
        let defaults = makeDefaults(declared: .threeToTwelveMonths)
        let assessment = try XCTUnwrap(AbsenceDeload.assessDeclaredPause(in: scene.context, defaults: defaults))

        AbsenceDeload.remember(declinedAtGapDays: assessment.gapDays, defaults: defaults)

        XCTAssertNil(AbsenceDeload.assessDeclaredPause(in: scene.context, defaults: defaults))
        XCTAssertNil(AbsenceDeload.assessDeclaredPause(in: scene.context, defaults: defaults), "auch beim naechsten Start")
        XCTAssertEqual(scene.squat.suggestedWeight, 100, "abgelehnt = nichts veraendert")
    }

    func testDecliningTheRetestHintSettlesItToo() throws {
        let scene = try makeScene()
        let defaults = makeDefaults(declared: .overOneYear)
        let assessment = try XCTUnwrap(AbsenceDeload.assessDeclaredPause(in: scene.context, defaults: defaults))

        AbsenceDeload.remember(declinedAtGapDays: assessment.gapDays, defaults: defaults)

        XCTAssertNil(AbsenceDeload.assessDeclaredPause(in: scene.context, defaults: defaults), "der Hinweis kommt einmal")
    }

    /// Ein abgebrochener erster Start darf nach der Reduktion keine zweite ausloesen - auch nicht, wenn die 14 Tage
    /// des normalen Cooldowns laengst um sind (es gibt weiterhin keine Historie, die den Pfad beendet).
    func testAnAppliedReductionIsNeverOfferedAgainEvenAfterTheCooldown() throws {
        let scene = try makeScene()
        let defaults = makeDefaults(declared: .threeToTwelveMonths)
        let assessment = try XCTUnwrap(AbsenceDeload.assessDeclaredPause(in: scene.context, defaults: defaults))
        XCTAssertEqual(try AbsenceDeload.apply(in: scene.context, factor: assessment.recommendedFactor, defaults: defaults), 2)
        XCTAssertNil(AbsenceDeload.assessDeclaredPause(in: scene.context, defaults: defaults), "direkt danach")

        defaults.set(Date().addingTimeInterval(-30 * 86_400).timeIntervalSince1970, forKey: AbsenceDeload.lastAppliedKey)
        XCTAssertNil(AbsenceDeload.assessDeclaredPause(in: scene.context, defaults: defaults), "auch nach dem Cooldown")
        XCTAssertEqual(scene.squat.suggestedWeight, 75, "keine zweite Reduktion")
    }

    /// Ein laufender Overreaching-Deload hat Vorrang: die Gewichte sind schon reduziert.
    func testARunningDeloadComesFirst() throws {
        let scene = try makeScene()
        scene.squat.deloadOriginalWeight = 100
        try scene.context.save()
        XCTAssertNil(AbsenceDeload.assessDeclaredPause(in: scene.context, defaults: makeDefaults(declared: .threeToTwelveMonths)))
    }
}
#endif
