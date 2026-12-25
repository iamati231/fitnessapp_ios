import Foundation
import XCTest

/// Audit S10-01, S12-03, S12-05 und S4-04. Im Repo gibt es kein SwiftUI-Render-Harness, deshalb
/// prüfen diese Tests den Quelltext und den String-Katalog. Ohne UIKit-Sperre, damit `swift test`
/// in der CI sie ausführt.
final class HealthAuditFixesTests: XCTestCase {

    private func flowSource() throws -> String {
        try UISourceScan.contents(of: "Baseline/BaselineCheckFlowView.swift")
    }

    /// Ohne Antwort wertet der Evaluator alles als "sehr niedrig", also muss auch der Einstieg
    /// "Selbst einschätzen" fragen.
    func testSafetyQuestionIsAskedOnBothEntryPaths() throws {
        let root = try XCTUnwrap(UISourceScan.functionBody(startingAt: "private var rootContent", in: try flowSource()))
        XCTAssertTrue(root.contains("if safetyStatus == nil"))
        XCTAssertFalse(root.contains("entryMode"))
    }

    func testCoreTestIsOfferedOnlyWhenExertionTestsAreAllowed() throws {
        let source = try flowSource()
        for (view, row) in [("private var overviewScreen", "familyOverviewRow(.core)"),
                            ("private var resultDetailScreen", "resultDetailRow(.core)")] {
            let body = try XCTUnwrap(UISourceScan.functionBody(startingAt: view, in: source))
            let gated = try XCTUnwrap(UISourceScan.functionBody(startingAt: "if isGuidedTestAllowed {", in: body), view)
            XCTAssertTrue(gated.contains(row), view)
            XCTAssertEqual(body.components(separatedBy: row).count, 2, "\(row) steht genau einmal in \(view)")
        }
        XCTAssertTrue(source.contains("let plank = isGuidedTestAllowed"))
    }

    /// Unter "Hast du ... Schmerzen ...?" muss "Ja" auch "ja, habe ich" bedeuten.
    func testSafetyAnswersMatchThePolarityOfTheQuestion() throws {
        let data = Data(try UISourceScan.contents(of: "Resources/Localizable.xcstrings").utf8)
        let catalog = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try XCTUnwrap(catalog["strings"] as? [String: Any])
        func value(_ key: String, _ language: String) throws -> String {
            let entry = try XCTUnwrap(strings[key] as? [String: Any], key)
            let localizations = try XCTUnwrap(entry["localizations"] as? [String: Any], key)
            let localization = try XCTUnwrap(localizations[language] as? [String: Any], "\(key)/\(language)")
            let unit = try XCTUnwrap(localization["stringUnit"] as? [String: Any], "\(key)/\(language)")
            return try XCTUnwrap(unit["value"] as? String, "\(key)/\(language)")
        }
        for (language, no, yes) in [("de", "Nein", "Ja"), ("en", "No", "Yes"), ("tr", "Hayır", "Evet")] {
            XCTAssertTrue(try value("baseline.safety.option.clear", language).hasPrefix(no), language)
            XCTAssertTrue(try value("baseline.safety.option.flagged", language).hasPrefix(yes), language)
            // Die Überschrift stellt keine zweite Frage mit umgekehrter Polarität.
            XCTAssertFalse(try value("baseline.safety.title", language).hasSuffix("?"), language)
        }
    }

    func testVeryLowCalorieGoalIsOnlyStoredAfterConfirmation() throws {
        let source = try UISourceScan.contents(of: "Nutrition/NutritionGoalsView.swift")
        let adopt = try XCTUnwrap(UISourceScan.functionBody(startingAt: "private func adoptFromTDEE(", in: source))
        XCTAssertTrue(adopt.contains("BodyCalculations.isVeryLowCalorieGoal("))
        XCTAssertTrue(adopt.contains("pendingLowGoal = "))
        for field in ["dailyCalorieGoalKcal", "dailyProteinGoalG", "dailyFatGoalG", "dailyCarbGoalG"] {
            XCTAssertFalse(adopt.contains("profile.\(field) ="), "\(field) wird vor der Rückfrage geschrieben")
        }
        // Genau ein Schreibweg aus der Funktion, und der liegt im else-Zweig der Schwellenprüfung.
        XCTAssertEqual(adopt.components(separatedBy: "apply(").count, 2, "apply( steht genau einmal")
        let otherwise = try XCTUnwrap(UISourceScan.functionBody(startingAt: "} else {", in: adopt))
        XCTAssertTrue(otherwise.contains("apply(goals"))
        XCTAssertTrue(source.contains("nutrition.goals.lowCalorie.confirm"))
    }

    func testCalculatorWarnsAboutAVeryLowCut() throws {
        let source = try UISourceScan.contents(of: "Calculators/TDEEView.swift")
        let results = try XCTUnwrap(UISourceScan.functionBody(startingAt: "private func resultsCard(", in: source))
        XCTAssertTrue(results.contains("BodyCalculations.isVeryLowCalorieGoal("))
    }
}
