import XCTest
import DeltiqCore

/// Der eigenstaendige Plan-Builder ("+" in der Planliste) bekommt vom Aufrufer nur das Ausstattungs-Profil, keine
/// Baender. Er muss daher - wie Vorlagen-Picker und "Neu rechnen" - den GESPEICHERTEN Start-Check nehmen und erst ohne ihn
/// auf die konservativen Baender zurueckfallen. Vorher galt immer `.conservative`: ein "sehr niedrig"-Nutzer bekam andere
/// Uebungen und keine Baseline-Dosierung, und der erste "Neu rechnen" (mit den echten Baendern) verschob den Plan.
///
/// Die UI-Tests laufen im GitHub-CI nicht - dieser Quelltext-Scan schon (gleiches Muster wie `ReturnerDosingTests`).
final class PlanBuilderStartCheckWiringTests: XCTestCase {

    private static func source(_ relativePath: String) throws -> String {
        try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent(relativePath),
            encoding: .utf8
        )
    }

    private func count(_ needle: String, in text: String) -> Int { text.components(separatedBy: needle).count - 1 }

    func testTheStandalonePlanBuilderPrefersTheStoredStartCheckOverTheConservativeBands() throws {
        let builder = try Self.source("Sources/DeltiqUI/Workout/PlanBuilderView.swift")
        XCTAssertEqual(
            count("let storedBands = profiles.first?.baselineAssessment.map { BaselineAssessmentEvaluator.evaluate($0) }", in: builder), 1,
            "der gespeicherte Start-Check wird wie im Vorlagen-Picker ausgewertet"
        )
        XCTAssertEqual(
            count("baselineBands: preseededBaselineBands ?? storedBands ?? .conservative,", in: builder), 1,
            "Reihenfolge: ausdruecklich uebergeben (Onboarding) > gespeichert > konservativ"
        )
        XCTAssertEqual(count("?? .conservative", in: builder), 1, "kein zweiter Rueckfall, der den gespeicherten Start-Check ueberspringt")
    }

    /// Die Planliste uebergibt dem Builder keine Baender - allein die Rueckfallkette im Builder entscheidet. Wer der Liste
    /// Baender mitgibt, muss diesen Test bewusst anfassen.
    func testThePlanListOpensTheBuilderWithoutBandsSoTheFallbackDecides() throws {
        let list = try Self.source("Sources/DeltiqUI/Workout/PlansListView.swift")
        XCTAssertEqual(count("preseededEquipmentProfile: equipmentPlanningContext.effectiveProfile)", in: list), 1)
        XCTAssertFalse(list.contains("preseededBaselineBands"))
    }

    /// Der "+"-Builder startete immer mit "Mittel", auch fuer Einsteiger und Wiedereinsteiger. Die Planliste uebergibt
    /// jetzt die gespeicherte Erfahrung als Vorbelegung; der Picker bleibt aenderbar, ohne gespeicherten Track gilt wie
    /// bisher "Mittel". Den Track selbst liest der Builder weiter aus dem Profil (`currentInput`).
    func testThePlanListSeedsTheBuilderExperienceFromTheStoredTrack() throws {
        let list = try Self.source("Sources/DeltiqUI/Workout/PlansListView.swift")
        XCTAssertEqual(
            count(
                "PlanBuilderView(preseededExperience: profiles.first?.experienceTrack?.asExperienceLevel.asDifficultyLevel, "
                    + "preseededEquipmentProfile: equipmentPlanningContext.effectiveProfile)",
                in: list
            ),
            1
        )
    }

    func testEachTrackMapsToTheDifficultyTheBuilderIsSeededWith() {
        XCTAssertEqual(ExperienceTrack.starter.asExperienceLevel.asDifficultyLevel, .beginner)
        XCTAssertEqual(ExperienceTrack.returner.asExperienceLevel.asDifficultyLevel, .beginner)
        XCTAssertEqual(ExperienceTrack.experienced.asExperienceLevel.asDifficultyLevel, .intermediate)
    }
}
