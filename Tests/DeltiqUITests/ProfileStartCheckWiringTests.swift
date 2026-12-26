import Foundation
import XCTest

/// Der Start-Check laesst sich im Profil nachholen und korrigieren. Im Repo gibt es kein SwiftUI-Render-Harness,
/// deshalb ein Quelltext-Scan. Ohne UIKit-Sperre, damit `swift test` in der CI ihn ausfuehrt.
final class ProfileStartCheckWiringTests: XCTestCase {

    private func profile() throws -> String { try UISourceScan.code(of: "Settings/ProfileEditorView.swift") }
    private func flow() throws -> String { try UISourceScan.code(of: "Baseline/BaselineCheckFlowView.swift") }

    private func body(_ marker: String, in source: String) throws -> String {
        try XCTUnwrap(UISourceScan.functionBody(startingAt: marker, in: source), marker)
    }

    func testTheProfileShowsTheStartCheckBelowTheTrainingLocation() throws {
        let cards = try body("VStack(alignment: .leading, spacing: 18)", in: try profile())
        let location = try XCTUnwrap(cards.range(of: "trainingLocationCard"))
        let startCheck = try XCTUnwrap(cards.range(of: "startCheckCard"))
        let weeklyGoal = try XCTUnwrap(cards.range(of: "weeklyGoalCard"))
        XCTAssertLessThan(location.lowerBound, startCheck.lowerBound)
        XCTAssertLessThan(startCheck.lowerBound, weeklyGoal.lowerBound)
    }

    func testTheProfileOpensTheFlowAsARecheckAndSavesItsResult() throws {
        let card = try body("private var startCheckCard", in: try profile())
        XCTAssertTrue(card.contains("BaselineCheckFlowView("))
        XCTAssertTrue(card.contains("isRecheck: true"))
        XCTAssertTrue(card.contains("saveStartCheck(result)"))
    }

    func testExperiencedUsersGoStraightToTheSelfAssessment() throws {
        let open = try body("private func openStartCheck", in: try profile())
        XCTAssertTrue(open.contains("BaselineRecheck.offersGuidedTest(for: profile.experienceTrack)"))
        XCTAssertTrue(open.contains("startCheckEntry = .selfAssessment"))
    }

    func testSavingKeepsTheFirstWeekWishAndRestoresTheOldCheckOnFailure() throws {
        let save = try body("private func saveStartCheck", in: try profile())
        XCTAssertTrue(save.contains("BaselineRecheck.keepingFirstWeekWish(of: previous, in: result)"))
        XCTAssertTrue(save.contains("try modelContext.save()"))
        XCTAssertTrue(try body("} catch {", in: save).contains("profile.baselineAssessment = previous"))
    }

    func testTheRecheckSkipsTheFirstWeekQuestionAndHasItsOwnResultPage() throws {
        let source = try flow()
        XCTAssertTrue(try body("private var overviewScreen", in: source)
            .contains("path.append(isRecheck ? .result : .intensity)"))
        XCTAssertTrue(try body("private func destination", in: source)
            .contains("if isRecheck { recheckResultScreen } else { resultDetailScreen }"))
        let result = try body("private var recheckResultScreen", in: source)
        XCTAssertTrue(result.contains("bottomActionBar(\"common.save\")"))
        for onboardingOnly in ["baseline.result.planButton", "baseline.result.phaseNote", "baseline.result.recheckNote"] {
            XCTAssertFalse(result.contains(onboardingOnly), onboardingOnly)
        }
    }

    /// Sonst fiele eine gespeicherte Cardio-Antwort bei reinem Kraftziel beim Nachholen still weg.
    func testTheRecheckAlwaysShowsTheCardioCard() throws {
        XCTAssertTrue(try body("private var showsCardioStep", in: try flow()).contains("isRecheck ||"))
    }

    func testTheNewTextsExistInAllThreeLanguages() throws {
        let data = Data(try UISourceScan.contents(of: "Resources/Localizable.xcstrings").utf8)
        let catalog = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try XCTUnwrap(catalog["strings"] as? [String: Any])
        for key in ["profile.baseline.footer", "profile.baseline.status.missing",
                    "profile.baseline.status.recorded", "profile.baseline.status.redo"] {
            let entry = try XCTUnwrap(strings[key] as? [String: Any], key)
            let localizations = try XCTUnwrap(entry["localizations"] as? [String: Any], key)
            for language in ["de", "en", "tr"] {
                let unit = (localizations[language] as? [String: Any])?["stringUnit"] as? [String: Any]
                let value = unit?["value"] as? String ?? ""
                XCTAssertFalse(value.isEmpty, "\(key) [\(language)]")
                XCTAssertEqual(value.contains("%@"), key.hasSuffix(".recorded"), "\(key) [\(language)]")
            }
        }
    }
}
