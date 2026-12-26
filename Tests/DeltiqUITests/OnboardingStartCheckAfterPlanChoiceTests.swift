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

    /// Der selbst gebaute Plan wird 1:1 gespeichert: er muss hier neu gerechnet werden. Bliebe dabei ein Tag leer,
    /// gilt wieder die Empfehlung.
    func testTheBuiltPlanIsRecalculatedWithTheCheck() throws {
        let apply = try applyStartCheckBody()
        XCTAssertTrue(apply.contains("PlanGenerator.applyingStartCheck(result, to: plan, input: input)"),
                      "der Baukasten-Plan wird nicht neu gerechnet")
        XCTAssertTrue(apply.contains("customPlanInput = checked.input"))
        XCTAssertTrue(apply.contains("customPlanResult = checked.result"))
        XCTAssertTrue(apply.contains("clearCustomPlan()"))
    }
}
