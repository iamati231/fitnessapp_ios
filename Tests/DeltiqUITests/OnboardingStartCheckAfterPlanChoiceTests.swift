import Foundation
import XCTest

/// Der Start-Check-Link liegt unten auf der Plan-Seite: der Check kann NACH der Planwahl ausgefuellt werden. Die vorher
/// berechnete Auswahl darf dann nicht unveraendert gespeichert werden. Es gibt kein SwiftUI-Render-Harness, daher wird
/// die Verdrahtung am Quelltext geprueft. Ohne UIKit-Sperre, damit `swift test` in Apple CI die Tests ausfuehrt.
final class OnboardingStartCheckAfterPlanChoiceTests: XCTestCase {

    private func applyStartCheckBody() throws -> String {
        let source = try UISourceScan.contents(of: "OnboardingView.swift")
        let sheet = try XCTUnwrap(source.range(of: "BaselineCheckFlowView("))
        XCTAssertTrue(source[sheet.upperBound...].prefix(700).contains("applyStartCheck(result)"),
                      "das Check-Ergebnis muss durch applyStartCheck laufen")
        return try XCTUnwrap(UISourceScan.functionBody(startingAt: "private func applyStartCheck(", in: source),
                             "applyStartCheck fehlt")
    }

    /// Vorlage gewaehlt, Tagesauswahl abgebrochen, dann Check: "Fertig" muss die Vorlage mit den neuen Werten neu
    /// aufloesen - `ResolvedPlanSelection.isStale` vergleicht nur das Equipment.
    func testTheChosenTemplateIsResolvedAgainWithTheCheck() throws {
        let apply = try applyStartCheckBody()
        XCTAssertTrue(apply.contains("baselineAssessmentResult = result"))
        XCTAssertTrue(apply.contains("resolvedPlanSelection = nil"), "die alte Auswahl muss verfallen")
        XCTAssertFalse(apply.contains("clearSelectedTemplate()"), "die Vorlagenwahl bleibt")
        XCTAssertFalse(apply.contains("planSkipped"), "'Ohne Plan starten' bleibt")
    }

    /// Der selbst gebaute Plan wird 1:1 gespeichert: er muss hier neu gerechnet werden, und zwar immer vom Stand des
    /// Baukastens aus - auf den schon entschaerften Plan angewandt naehme ein zweiter Check nichts zurueck (OB-16).
    /// Bliebe dabei ein Tag leer, gilt wieder die Empfehlung.
    func testTheBuiltPlanIsRecalculatedFromTheBuildersVersion() throws {
        let apply = try applyStartCheckBody()
        XCTAssertTrue(apply.contains("PlanGenerator.applyingStartCheck(result, to: built.result, input: built.input)"),
                      "der Baukasten-Plan wird nicht neu gerechnet")
        XCTAssertTrue(apply.contains("customPlanInput = checked?.input"))
        XCTAssertTrue(apply.contains("customPlanResult = checked?.result"))
        XCTAssertFalse(apply.contains("clearCustomPlan()"), "sonst fehlt dem naechsten Check der gebaute Plan")
    }

    func testTheBuildersVersionIsKeptUntilThePlanIsDiscarded() throws {
        let source = try UISourceScan.contents(of: "OnboardingView.swift")
        XCTAssertTrue(source.contains("builtCustomPlan = (input, result)"))
        let clear = try XCTUnwrap(UISourceScan.functionBody(startingAt: "private func clearCustomPlan() {", in: source))
        XCTAssertTrue(clear.contains("builtCustomPlan = nil"), "ein verworfener Plan darf nicht wiederkommen")
    }

    /// Review OB-16: auch nach einem Ergebnis bleibt der Check auf der Plan-Seite erreichbar.
    func testTheCheckCanBeRepeatedAfterAResult() throws {
        let source = try UISourceScan.contents(of: "OnboardingView.swift")
        let step = try XCTUnwrap(UISourceScan.functionBody(
            startingAt: "private var preferencesAndPlanStep: some View {", in: source))
        XCTAssertTrue(step.contains("baselineCapturedSummary(baselineAssessmentResult)"))
    }
}
