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

    func testLocationCardStacksAtAccessibilitySizesAndShowsTheRunnerHintOnlyToHybridAndEnduranceGoals() throws {
        let source = try Self.onboardingSource()
        let card = try Self.slice(source, from: "private var environmentPickerCard: some View {", to: "private var environmentPickerLabel")
        // Bezeichnung und Menue duerfen bei grossen Schriften nicht nebeneinander gekappt werden (wie `templateRow`).
        XCTAssertTrue(card.contains("dynamicTypeSize.isAccessibilitySize"))
        // Der Hinweis fuer Lauf-Athleten ist nur fuer sie relevant und verschiebt sonst den Titel des Schritts nach unten.
        let hint = try Self.slice(card, from: "onboarding.environment.footnote1", to: "onboarding.environment.footnote2")
        XCTAssertTrue(hint.contains("needsEnduranceModalityStep"))
    }

    func testPlanStepLeadsWithTheRecommendationAndEndsWithTheSkipToggle() throws {
        let source = try Self.onboardingSource()
        let plan = try Self.slice(source, from: "private var preferencesAndPlanStep: some View {", to: "private func generatedPlanSection(")
        let order = [
            "frequencySection(deviation)", "recommendedPlanCard(top)", "generatedPlanSection(generated)",
            "DisclosureGroup(isExpanded:", "onboarding.plan.builderSection", "onboarding.plan.skip.title"
        ]
        var previous = -1
        for marker in order {
            let position = try Self.offset(of: marker, in: plan)
            XCTAssertGreaterThan(position, previous, "\(marker) steht zu frueh")
            previous = position
        }
        // Reminder-Toggles wurden ins Onboarding nicht übernommen (HIG: Minimize required setup steps)
        XCTAssertFalse(plan.contains("onboarding.notif.section"))
    }

    func testBaselineCheckIsAccessibleFromThePlanStep() throws {
        let source = try Self.onboardingSource()
        let plan = try Self.slice(source, from: "private var preferencesAndPlanStep: some View {", to: "private func generatedPlanSection(")
        XCTAssertTrue(plan.contains("baselineCheckEntry = .selfAssessment"), "Plan-Schritt muss einen Weg zum Start-Check bieten")
    }

    func testOtherTemplatesFoldAndTheCollapsedTitleNamesTheChosenOne() throws {
        let source = try Self.onboardingSource()
        let plan = try Self.slice(source, from: "private var preferencesAndPlanStep: some View {", to: "private func generatedPlanSection(")
        // Bauen und Ueberspringen sind die Auswege aus einem Konflikt und tragen eine Auswahl: sie bleiben sichtbar.
        XCTAssertEqual(plan.components(separatedBy: "DisclosureGroup").count - 1, 1)
        // Direkt gebunden: ein bei gewaehlter Vorlage erzwungen offener Zustand liesse den Pfeil ins Leere laufen.
        XCTAssertTrue(plan.contains("DisclosureGroup(isExpanded: $showingOtherPlans)"))
        XCTAssertFalse(source.contains("otherPlansExpanded"))
        // Zugeklappt nennt der Titel die gewaehlte Vorlage, sonst verschwaende ihr Haken hinter dem Eintrag.
        XCTAssertTrue(plan.contains("if !showingOtherPlans"))
        XCTAssertTrue(plan.contains("$0.id == selectedTemplate?.id"))
    }
}
