import Foundation
import XCTest

/// Vorlage gewaehlt, Tagesauswahl abgebrochen, "Ohne Plan starten" an- und wieder abgewaehlt, "Fertig": die
/// Top-Empfehlung wurde mit der Auswahl der anderen Vorlage instanziiert (`precondition` in `ProgramInstantiator`,
/// Absturz). Es gibt kein SwiftUI-Render-Harness, daher wird die Verdrahtung am Quelltext geprueft. Ohne UIKit-Sperre,
/// damit `swift test` in Apple CI den Test ausfuehrt.
final class OnboardingSkipPlanSelectionTests: XCTestCase {

    func testStartingWithoutAPlanAlsoDropsTheSelectionOfTheChosenTemplate() throws {
        let source = try UISourceScan.contents(of: "OnboardingView.swift")
        let skip = try XCTUnwrap(UISourceScan.functionBody(startingAt: "planSkipped.toggle()", in: source),
                                 "Schalter 'Ohne Plan starten' nicht gefunden")
        XCTAssertTrue(skip.contains("clearSelectedTemplate()"), "der Schalter muss die Vorlagenwahl verwerfen")
        let clear = try XCTUnwrap(UISourceScan.functionBody(startingAt: "private func clearSelectedTemplate() {", in: source),
                                  "clearSelectedTemplate fehlt")
        XCTAssertTrue(clear.contains("resolvedPlanSelection = nil"), "die Auswahl der verworfenen Vorlage muss verfallen")
    }
}
