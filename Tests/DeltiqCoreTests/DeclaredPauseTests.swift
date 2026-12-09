import XCTest
@testable import DeltiqCore

/// #318 Punkt 5: die Onboarding-Antwort "wie lange Pause?" (`PauseLength`) wirkte nirgends. Sie waehlt jetzt die Stufe
/// der ersten Rueckfrage am Trainingsstart, solange es keine Historie gibt - ueber die vorhandene Stufentabelle
/// (`ComebackAdvisor.prescription(forGapDays:)`), ohne neue Prozentwerte. Abnahmekriterium: die Antwort fuehrt zur
/// passenden Stufe, "nicht zu mehr". Die Anwendung auf Gewichte steht in `DeclaredPauseAssessmentTests` (Data).
final class DeclaredPauseTests: XCTestCase {

    func testTheAnswersMapToTheLowerBoundOfTheirRange() {
        XCTAssertEqual(PauseLength.sixToTwelveWeeks.lowerBoundGapDays, 42, "6 Wochen")
        XCTAssertEqual(PauseLength.threeToTwelveMonths.lowerBoundGapDays, 90, "3 Monate")
        XCTAssertEqual(PauseLength.overOneYear.lowerBoundGapDays, 365, "1 Jahr")
        XCTAssertEqual(PauseLength.allCases.count, 3, "eine neue Antwort braucht eine eigene Untergrenze")
    }

    func testEachAnswerLandsOnTheMatchingStageOfTheComebackTable() {
        let sixWeeks = ComebackAdvisor.prescription(forGapDays: PauseLength.sixToTwelveWeeks.lowerBoundGapDays)
        XCTAssertEqual(sixWeeks.compoundFactor, 0.85, accuracy: 1e-9)
        XCTAssertEqual(sixWeeks.isolationFactor, 0.90, accuracy: 1e-9)
        XCTAssertFalse(sixWeeks.needsRetest)

        let threeMonths = ComebackAdvisor.prescription(forGapDays: PauseLength.threeToTwelveMonths.lowerBoundGapDays)
        XCTAssertEqual(threeMonths.compoundFactor, 0.75, accuracy: 1e-9, "'> 3 Monate': die Stufe ab 90 Tagen")
        XCTAssertEqual(threeMonths.isolationFactor, 0.80, accuracy: 1e-9)
        XCTAssertFalse(threeMonths.needsRetest)

        let overYear = ComebackAdvisor.prescription(forGapDays: PauseLength.overOneYear.lowerBoundGapDays)
        XCTAssertTrue(overYear.needsRetest, "ueber einem Jahr ist die alte Last keine Referenz mehr")
        XCTAssertEqual(overYear.compoundFactor, 1.0, accuracy: 1e-9)
    }

    /// "Nicht zu mehr": innerhalb des Bereichs, den eine Antwort beschreibt, ergibt keine gemessene Luecke eine
    /// SCHWAECHERE Reduktion als die Untergrenze - die Antwort ist nie strenger als die Stufe, die sie belegt.
    func testTheLowerBoundNeverPrescribesMoreThanAnyGapInsideTheAnswersRange() {
        let ranges: [(PauseLength, ClosedRange<Int>)] = [
            (.sixToTwelveWeeks, 42...84),
            (.threeToTwelveMonths, 90...365),
            (.overOneYear, 365...1_500)
        ]
        for (pause, range) in ranges {
            let atLowerBound = ComebackAdvisor.prescription(forGapDays: pause.lowerBoundGapDays)
            XCTAssertEqual(range.lowerBound, pause.lowerBoundGapDays, "\(pause): die Untergrenze ist der Bereichsanfang")
            for gap in range {
                let measured = ComebackAdvisor.prescription(forGapDays: gap)
                guard !measured.needsRetest, !atLowerBound.needsRetest else { continue }
                XCTAssertGreaterThanOrEqual(atLowerBound.compoundFactor, measured.compoundFactor,
                                            "\(pause) bei \(gap) Tagen: die Untergrenze reduziert nicht mehr als die gemessene Luecke")
                XCTAssertGreaterThanOrEqual(atLowerBound.isolationFactor, measured.isolationFactor, "\(pause) bei \(gap) Tagen")
            }
        }
    }

    /// Die Antwort verschiebt sich nie nach oben, wenn die Pause laenger ist: je laenger die Antwort, desto groesser
    /// die Untergrenze und desto staerker (oder gleich stark) die Stufe.
    func testALongerAnswerNeverMeansAMilderStage() {
        let ordered: [PauseLength] = [.sixToTwelveWeeks, .threeToTwelveMonths, .overOneYear]
        var previousBound = 0
        var previousFactor = 1.0
        for pause in ordered {
            XCTAssertGreaterThan(pause.lowerBoundGapDays, previousBound, "\(pause)")
            previousBound = pause.lowerBoundGapDays
            let prescription = ComebackAdvisor.prescription(forGapDays: pause.lowerBoundGapDays)
            if !prescription.needsRetest {
                XCTAssertLessThanOrEqual(prescription.compoundFactor, previousFactor, "\(pause)")
                previousFactor = prescription.compoundFactor
            }
        }
    }

    /// Die angegebene Pause ueberschreitet immer die Schwelle des Advisors (14 Tage) - sie bleibt also eine echte
    /// Pause im Sinn der Tabelle, auch ohne persoenlichen Median.
    func testEveryAnswerIsAnActualBreakInTheAdvisorsSense() {
        for pause in PauseLength.allCases {
            XCTAssertGreaterThanOrEqual(pause.lowerBoundGapDays, ComebackAdvisor.gapThresholdDays(medianGapOfLastSessions: nil), "\(pause)")
        }
    }

    // MARK: - Verdrahtung (die UI-Tests laufen im GitHub-CI nicht - dieser Quelltext-Scan schon)

    private static func source(_ relativePath: String) throws -> String {
        try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent(relativePath),
            encoding: .utf8
        )
    }

    /// Onboarding schreibt die Antwort, der Trainingsstart fragt mit ihr (nur dort), das Zuruecksetzen loescht sie, und
    /// der Rueckblick bleibt bei GEMESSENEN Pausen.
    func testTheAnswerIsWrittenByTheOnboardingAndOnlyReadByTheTrainingStart() throws {
        func count(_ needle: String, in text: String) -> Int { text.components(separatedBy: needle).count - 1 }

        let onboarding = try Self.source("Sources/DeltiqUI/OnboardingView.swift")
        XCTAssertEqual(count("AbsenceDeload.declarePause(trainingHistoryAnswer == .longBreakAfterTraining ? pauseLength : nil)", in: onboarding), 1,
                       "eine Stelle schreibt - und eine andere Antwort laesst eine fruehere verfallen")

        for path in ["Sources/DeltiqUI/DashboardView.swift", "Sources/DeltiqUI/Workout/DayEditorView.swift"] {
            let text = try Self.source(path)
            XCTAssertEqual(count("AbsenceDeload.assessDeclaredPause(in: modelContext)", in: text), 1, "\(path): der Trainingsstart fragt mit der Antwort")
            XCTAssertTrue(text.contains("?? AbsenceDeload.assessDeclaredPause(in: modelContext)"),
                          "\(path): erst die gemessene Pause, die Antwort nur als Rueckfall")
        }

        for path in ["Sources/DeltiqData/FourWeekReviewAssembler.swift", "Sources/DeltiqUI/FourWeekReviewView.swift"] {
            XCTAssertFalse(try Self.source(path).contains("assessDeclaredPause"), "\(path): der Rueckblick meldet nur gemessene Pausen")
        }

        let settings = try Self.source("Sources/DeltiqUI/Settings/SettingsView.swift")
        XCTAssertTrue(settings.contains("AbsenceDeload.declaredPauseKey"), "Zuruecksetzen loescht die Antwort wie die anderen Absenz-Schluessel")

        let sheet = try Self.source("Sources/DeltiqUI/Workout/ComebackPromptSheet.swift")
        XCTAssertTrue(sheet.contains("assessment.isDeclaredPause"))
        XCTAssertTrue(sheet.contains("\"comeback.prompt.subtitle.declared\""))
    }

    /// Der Text der angegebenen Pause ("mindestens N Tage") ist in DE/EN/TR vorhanden, unterscheidet sich und traegt
    /// genau den einen Zahlen-Platzhalter wie `comeback.prompt.subtitle`.
    func testTheDeclaredPauseSubtitleIsTranslated() throws {
        let catalog = try Self.source("Sources/DeltiqUI/Resources/Localizable.xcstrings")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(catalog.utf8)) as? [String: Any])
        let strings = try XCTUnwrap(json["strings"] as? [String: Any])

        var texts: [String] = []
        for language in ["de", "en", "tr"] {
            let localizations = try XCTUnwrap((strings["comeback.prompt.subtitle.declared"] as? [String: Any])?["localizations"] as? [String: Any])
            let unit = try XCTUnwrap((localizations[language] as? [String: Any])?["stringUnit"] as? [String: Any], language)
            XCTAssertEqual(unit["state"] as? String, "translated", language)
            let value = try XCTUnwrap(unit["value"] as? String, language)
            XCTAssertEqual(value.components(separatedBy: "%lld").count - 1, 1, "\(language): genau ein Tage-Platzhalter")
            texts.append(value)
        }
        XCTAssertEqual(Set(texts).count, 3, "drei verschiedene Texte")
    }
}
