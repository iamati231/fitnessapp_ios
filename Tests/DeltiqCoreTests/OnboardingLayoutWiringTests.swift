import XCTest

/// Onboarding-Aufbau: der Trainingsort wird dort gefragt, wo er den Inhalt bestimmt (Ausstattungsschritt), und die
/// Plan-Seite beginnt mit der Empfehlung. Quelltext-Scan wie `PlanConflictVisibilityTests` (die UI-Tests laufen im
/// GitHub-CI nicht); er belegt die Verdrahtung, nicht die Darstellung auf dem Geraet.
final class OnboardingLayoutWiringTests: XCTestCase {

    private static func onboardingSource() throws -> String {
        try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/DeltiqUI/OnboardingView.swift"),
            encoding: .utf8
        )
    }

    private static func slice(_ source: String, from start: String, to end: String) throws -> String {
        let lower = try XCTUnwrap(source.range(of: start), "\(start) nicht gefunden").lowerBound
        let upper = try XCTUnwrap(source.range(of: end, range: lower..<source.endIndex), "\(end) nicht gefunden").lowerBound
        return String(source[lower..<upper])
    }

    private static func offset(of marker: String, in text: String) throws -> Int {
        let range = try XCTUnwrap(text.range(of: marker), "\(marker) nicht gefunden")
        return text.distance(from: text.startIndex, to: range.lowerBound)
    }

    func testTrainingLocationIsAskedInTheEquipmentStepNotWithThePersonalData() throws {
        let source = try Self.onboardingSource()
        let personalData = try Self.slice(source, from: "private var personalInfoStep: some View {", to: "// MARK: - Step 3")
        XCTAssertFalse(personalData.contains("$environment"), "die Ortsfrage gehoert zum Ausstattungsschritt")

        let equipment = try Self.slice(
            source, from: "private var equipmentPreferencesStep: some View {", to: "private func confirmEquipmentStepIfNeeded()"
        )
        XCTAssertTrue(equipment.contains("Picker(selection: $environment)"))
        // Definition plus je ein Aufruf in Gym-, Home-Gym- und Ohne-Equipment-Variante.
        XCTAssertEqual(equipment.components(separatedBy: "environmentPickerCard").count - 1, 4)
    }

    func testPlanStepLeadsWithTheRecommendationAndEndsWithTheReminders() throws {
        let source = try Self.onboardingSource()
        let plan = try Self.slice(source, from: "private var preferencesAndPlanStep: some View {", to: "private func generatedPlanSection(")
        let order = [
            "frequencySection(deviation)", "recommendedPlanCard(top)", "generatedPlanSection(generated)",
            "DisclosureGroup(isExpanded:", "onboarding.plan.builderSection", "onboarding.plan.skip.title", "onboarding.notif.section"
        ]
        var previous = -1
        for marker in order {
            let position = try Self.offset(of: marker, in: plan)
            XCTAssertGreaterThan(position, previous, "\(marker) steht zu frueh")
            previous = position
        }
        XCTAssertEqual(plan.components(separatedBy: "onboarding.notif.section").count - 1, 1)
    }

    func testOtherTemplatesAreFoldedAndTheSelectedOneKeepsTheListOpen() throws {
        let source = try Self.onboardingSource()
        let plan = try Self.slice(source, from: "private var preferencesAndPlanStep: some View {", to: "private func generatedPlanSection(")
        // Bauen und Ueberspringen sind die Auswege aus einem Konflikt und tragen eine Auswahl: sie bleiben sichtbar.
        XCTAssertEqual(plan.components(separatedBy: "DisclosureGroup").count - 1, 1)

        let expanded = try Self.slice(source, from: "private func otherPlansExpanded(", to: "// MARK: - Navigation buttons")
        XCTAssertTrue(expanded.contains("selectedTemplate?.id"), "die gewaehlte Vorlage darf nicht hinter dem Eintrag verschwinden")
    }
}
