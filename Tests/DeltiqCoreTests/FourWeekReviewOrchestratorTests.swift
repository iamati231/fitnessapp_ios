import XCTest
@testable import DeltiqCore

/// P7.1 — Review-Orchestrator. Deckt die vom Gesamtmandat verbindlich
/// benannten Eigenschaften ab: "Plan passt – beibehalten" ist ein gültiges
/// Ergebnis, unzureichende Daten werden offen benannt statt verschwiegen,
/// und widersprüchliche Advisor-Signale (Deload + Comeback gleichzeitig)
/// werden definiert aufgelöst (F08) statt beide auszugeben.
final class FourWeekReviewOrchestratorTests: XCTestCase {

    private func evaluatedSummary(
        plannedCount: Int,
        completedCount: Int,
        missedCount: Int,
        dataGaps: [PlanParticipationEvaluator.DataGap] = []
    ) -> PlanParticipationEvaluator.Result {
        .evaluated(PlanParticipationEvaluator.Summary(
            periodStart: Date(timeIntervalSince1970: 0),
            periodEnd: Date(timeIntervalSince1970: 1),
            scheduleKindUsed: .flexibleWeeklyCadence(sessionsPerWeek: 3),
            plannedCount: plannedCount,
            completedCount: completedCount,
            partialCount: 0,
            startedOnlyCount: 0,
            missedCount: missedCount,
            extraOccurrenceCount: 0,
            countingRules: [],
            dataGaps: dataGaps
        ))
    }

    private func fullCheckIn(
        hadComplaints: Bool? = nil,
        goalStillCurrent: Bool? = nil,
        exertionFeedback: ExertionFeedback? = nil
    ) -> FourWeekReviewOrchestrator.CheckInFeedback {
        .init(
            frequencyFeedback: .asPlanned,
            durationFeedback: .justRight,
            hadComplaints: hadComplaints,
            goalStillCurrent: goalStillCurrent,
            exertionFeedback: exertionFeedback
        )
    }

    // MARK: - "Plan passt – beibehalten" ist ein gültiges Ergebnis

    func testAllGoodYieldsKeepAsIsWithNoDataGaps() {
        let review = FourWeekReviewOrchestrator.review(.init(
            participation: evaluatedSummary(plannedCount: 12, completedCount: 12, missedCount: 0),
            latestCheckIn: fullCheckIn(hadComplaints: false, goalStillCurrent: true),
            deloadRecommended: false,
            comebackSignal: nil
        ))
        XCTAssertEqual(review.outcome, .keepAsIs)
        XCTAssertTrue(review.dataGaps.isEmpty)
    }

    // MARK: - Unzureichende Daten werden offen benannt, nie verschwiegen

    func testUnevaluableParticipationIsSurfacedAsDataGapNotHiddenBehindKeepAsIs() {
        let review = FourWeekReviewOrchestrator.review(.init(
            participation: .notReliablyEvaluable(.activationStartUnknown),
            latestCheckIn: fullCheckIn(hadComplaints: false, goalStillCurrent: true),
            deloadRecommended: false,
            comebackSignal: nil
        ))
        // Kein eigener "Befund", aber die Datenlücke muss sichtbar bleiben —
        // ein .keepAsIs-Ergebnis darf nicht als "geprüft und gut" missverstanden werden.
        XCTAssertEqual(review.outcome, .keepAsIs)
        XCTAssertEqual(review.dataGaps, [.participationNotReliablyEvaluable(.activationStartUnknown)])
    }

    /// P9-Fund (Finding B): ein fehlgeschlagener Fetch darf nie wie eine
    /// normale `.evaluated`-Bewertung aussehen — die neue, eigens dafuer
    /// eingefuehrte `.underlyingDataFetchFailed`-Ursache muss denselben Weg
    /// gehen wie jede andere `UnreliableReason` (sichtbare Datenluecke,
    /// niemals `.concernsFound` auf Basis erfundener Zahlen). Pure
    /// Core-Pruefung der Durchreichung — der tatsaechliche SwiftData-
    /// Fetch-Fehler selbst wird in `FourWeekReviewAssemblerTests`
    /// (DeltiqData) simuliert.
    func testFailedUnderlyingFetchIsSurfacedAsItsOwnDistinctDataGap() {
        let review = FourWeekReviewOrchestrator.review(.init(
            participation: .notReliablyEvaluable(.underlyingDataFetchFailed),
            latestCheckIn: fullCheckIn(hadComplaints: false, goalStillCurrent: true),
            deloadRecommended: false,
            comebackSignal: nil
        ))
        XCTAssertEqual(review.outcome, .keepAsIs)
        XCTAssertEqual(review.dataGaps, [.participationNotReliablyEvaluable(.underlyingDataFetchFailed)])
    }

    func testMissingCheckInIsSurfacedAsDataGapAndNeverTreatedAsNoComplaints() {
        let review = FourWeekReviewOrchestrator.review(.init(
            participation: evaluatedSummary(plannedCount: 12, completedCount: 12, missedCount: 0),
            latestCheckIn: nil,
            deloadRecommended: false,
            comebackSignal: nil
        ))
        XCTAssertEqual(review.outcome, .keepAsIs)
        XCTAssertEqual(review.dataGaps, [.noCheckInYet])
    }

    /// Spiegelt `PlanParticipationEvaluator.Summary.dataGaps` auf eine
    /// Orchestrator-`DataGap` — anders als die übrigen `Summary`-Datenlücken
    /// (z.B. `singleActivationAnchorOnly`), die bewusst intern bleiben, muss
    /// dieser Fund sichtbar werden: er betrifft nicht die Methode, sondern
    /// konkret fehlende/ausgeschlossene Sessions DIESER Auswertung.
    func testUnattributableHistoryGapIsLiftedToOrchestratorLevel() {
        let review = FourWeekReviewOrchestrator.review(.init(
            participation: evaluatedSummary(
                plannedCount: 12, completedCount: 12, missedCount: 0,
                dataGaps: [.unattributableHistoryExcludedDueToMultipleActivePlans]
            ),
            latestCheckIn: fullCheckIn(hadComplaints: false, goalStillCurrent: true),
            deloadRecommended: false,
            comebackSignal: nil
        ))
        XCTAssertEqual(review.outcome, .keepAsIs, "ausgeschlossene Historie allein ist kein Befund")
        XCTAssertEqual(review.dataGaps, [.participationHistoryPartiallyUnattributed])
    }

    // MARK: - Teilnahme-Lücke nur ab spürbarem Anteil, nicht bei jedem Ausrutscher

    func testSingleMissedSessionBelowThresholdIsNotAConcern() {
        // 1 von 8 verpasst = 12.5%, klar unter der 30%-Schwelle.
        let review = FourWeekReviewOrchestrator.review(.init(
            participation: evaluatedSummary(plannedCount: 8, completedCount: 7, missedCount: 1),
            latestCheckIn: fullCheckIn(hadComplaints: false, goalStillCurrent: true),
            deloadRecommended: false,
            comebackSignal: nil
        ))
        XCTAssertEqual(review.outcome, .keepAsIs)
    }

    func testSignificantlyMissedParticipationIsAConcern() {
        // 4 von 8 verpasst = 50%, deutlich ueber der Schwelle.
        let review = FourWeekReviewOrchestrator.review(.init(
            participation: evaluatedSummary(plannedCount: 8, completedCount: 4, missedCount: 4),
            latestCheckIn: fullCheckIn(hadComplaints: false, goalStillCurrent: true),
            deloadRecommended: false,
            comebackSignal: nil
        ))
        guard case .concernsFound(let concerns) = review.outcome else {
            return XCTFail("expected concernsFound, got \(review.outcome)")
        }
        XCTAssertEqual(concerns, [.participationBelowPlan(missedCount: 4, plannedCount: 8)])
    }

    // MARK: - Feedback-Befunde

    func testComplaintsReportedIsAConcern() {
        let review = FourWeekReviewOrchestrator.review(.init(
            participation: evaluatedSummary(plannedCount: 12, completedCount: 12, missedCount: 0),
            latestCheckIn: fullCheckIn(hadComplaints: true, goalStillCurrent: true),
            deloadRecommended: false,
            comebackSignal: nil
        ))
        guard case .concernsFound(let concerns) = review.outcome else {
            return XCTFail("expected concernsFound, got \(review.outcome)")
        }
        XCTAssertEqual(concerns, [.complaintsReported])
    }

    func testGoalNoLongerCurrentIsAConcern() {
        let review = FourWeekReviewOrchestrator.review(.init(
            participation: evaluatedSummary(plannedCount: 12, completedCount: 12, missedCount: 0),
            latestCheckIn: fullCheckIn(hadComplaints: false, goalStillCurrent: false),
            deloadRecommended: false,
            comebackSignal: nil
        ))
        guard case .concernsFound(let concerns) = review.outcome else {
            return XCTFail("expected concernsFound, got \(review.outcome)")
        }
        XCTAssertEqual(concerns, [.goalNoLongerCurrent])
    }

    func testSkippedComplaintsAndGoalQuestionsRaiseNoConcern() {
        // nil = "übersprungen" - darf NIE wie ein Negativbefund behandelt werden.
        let review = FourWeekReviewOrchestrator.review(.init(
            participation: evaluatedSummary(plannedCount: 12, completedCount: 12, missedCount: 0),
            latestCheckIn: fullCheckIn(hadComplaints: nil, goalStillCurrent: nil),
            deloadRecommended: false,
            comebackSignal: nil
        ))
        XCTAssertEqual(review.outcome, .keepAsIs)
    }

    // MARK: - Deload/Comeback-Signale

    func testDeloadRecommendedAloneIsAConcern() {
        let review = FourWeekReviewOrchestrator.review(.init(
            participation: evaluatedSummary(plannedCount: 12, completedCount: 12, missedCount: 0),
            latestCheckIn: fullCheckIn(hadComplaints: false, goalStillCurrent: true),
            deloadRecommended: true,
            comebackSignal: nil
        ))
        guard case .concernsFound(let concerns) = review.outcome else {
            return XCTFail("expected concernsFound, got \(review.outcome)")
        }
        XCTAssertEqual(concerns, [.deloadRecommended])
    }

    func testComebackSuggestedAloneIsAConcern() {
        let prescription = ComebackAdvisor.prescription(forGapDays: 21)
        let review = FourWeekReviewOrchestrator.review(.init(
            participation: evaluatedSummary(plannedCount: 12, completedCount: 12, missedCount: 0),
            latestCheckIn: fullCheckIn(hadComplaints: false, goalStillCurrent: true),
            deloadRecommended: false,
            comebackSignal: .init(gapDays: 21, prescription: prescription)
        ))
        guard case .concernsFound(let concerns) = review.outcome else {
            return XCTFail("expected concernsFound, got \(review.outcome)")
        }
        XCTAssertEqual(concerns, [.comebackSuggested(prescription)])
    }

    /// F08: beide Signale gleichzeitig (bei korrekten Eingaben eigentlich
    /// ausgeschlossen) duerfen NIE beide ausgegeben werden — das waere ein
    /// widerspruechlicher Doppel-Vorschlag. Comeback gewinnt (siehe
    /// Begruendung im Orchestrator).
    func testConflictingDeloadAndComebackSignalsResolveToComebackOnly() {
        let prescription = ComebackAdvisor.prescription(forGapDays: 30)
        let review = FourWeekReviewOrchestrator.review(.init(
            participation: evaluatedSummary(plannedCount: 12, completedCount: 12, missedCount: 0),
            latestCheckIn: fullCheckIn(hadComplaints: false, goalStillCurrent: true),
            deloadRecommended: true,
            comebackSignal: .init(gapDays: 30, prescription: prescription)
        ))
        guard case .concernsFound(let concerns) = review.outcome else {
            return XCTFail("expected concernsFound, got \(review.outcome)")
        }
        XCTAssertEqual(concerns, [.comebackSuggested(prescription)])
    }

    // MARK: - Belastungs-Feedback (#318 Punkt 8)

    private func source(_ relativePath: String) throws -> String {
        try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent(relativePath),
            encoding: .utf8
        )
    }

    /// Alles in Ordnung ausser der Belastungs-Antwort (Teilnahme 12/12, keine Beschwerden, Ziel aktuell).
    private func reviewWith(
        exertion: ExertionFeedback?,
        deloadRecommended: Bool = false,
        comebackSignal: FourWeekReviewOrchestrator.ComebackSignal? = nil,
        deloadAlreadyActive: Bool = false,
        hadComplaints: Bool = false,
        deloadSuggestionsEnabled: Bool = true
    ) -> FourWeekReviewOrchestrator.Review {
        FourWeekReviewOrchestrator.review(.init(
            participation: evaluatedSummary(plannedCount: 12, completedCount: 12, missedCount: 0),
            latestCheckIn: fullCheckIn(hadComplaints: hadComplaints, goalStillCurrent: true, exertionFeedback: exertion),
            deloadRecommended: deloadRecommended,
            comebackSignal: comebackSignal,
            deloadAlreadyActive: deloadAlreadyActive,
            deloadSuggestionsEnabled: deloadSuggestionsEnabled
        ))
    }

    /// Akzeptanzkriterium: "Belastung zu hoch" erzeugt einen Hinweis (die UI haengt die Deload-Aktion daran).
    func testExertionTooHardRaisesAConcern() {
        XCTAssertEqual(reviewWith(exertion: .tooHard).outcome, .concernsFound([.exertionTooHigh]))
    }

    /// Akzeptanzkriterium: "Plan passt" aendert nichts - ebenso "zu leicht" und eine uebersprungene Frage.
    func testAppropriateTooEasyAndSkippedExertionChangeNothing() {
        let answers: [ExertionFeedback?] = [.appropriate, .tooEasy, nil]
        for answer in answers {
            XCTAssertEqual(reviewWith(exertion: answer).outcome, .keepAsIs, "Antwort: \(String(describing: answer))")
        }
    }

    /// Dieselbe Aussage aus zwei Quellen ergibt EINE Karte: ist ein Deload ohnehin empfohlen, kommt keine zweite dazu.
    func testExertionTooHardAddsNoSecondCardWhenADeloadIsAlreadyRecommended() {
        XCTAssertEqual(reviewWith(exertion: .tooHard, deloadRecommended: true).outcome, .concernsFound([.deloadRecommended]))
    }

    /// F08: nach einer Pause hat das Comeback-Signal Vorrang - "zu hoch" widerspricht ihm nicht, sondern ist darin enthalten.
    func testExertionTooHardYieldsToTheComebackSuggestion() {
        let prescription = ComebackAdvisor.prescription(forGapDays: 30)
        let review = reviewWith(exertion: .tooHard, comebackSignal: .init(gapDays: 30, prescription: prescription))
        XCTAssertEqual(review.outcome, .concernsFound([.comebackSuggested(prescription)]))
    }

    /// Laeuft schon eine Deload-Woche, bietet der Rueckblick keine zweite an.
    func testExertionTooHardOffersNoSecondDeloadWhileOneIsRunning() {
        XCTAssertEqual(reviewWith(exertion: .tooHard, deloadAlreadyActive: true).outcome, .keepAsIs)
    }

    func testExertionTooHardStandsNextToOtherConcerns() {
        XCTAssertEqual(
            reviewWith(exertion: .tooHard, hadComplaints: true).outcome,
            .concernsFound([.complaintsReported, .exertionTooHigh])
        )
    }

    // MARK: - "Deload-Vorschlaege" aus

    /// Die Einstellung heisst "Aus: keine Vorschlaege mehr" - Dashboard und Trainingsstart halten sich daran, der
    /// Rueckblick bot Deload, Comeback und "Belastung zu hoch" (jeweils mit Reduktions-Knopf) trotzdem an.
    func testTurningDeloadSuggestionsOffSuppressesAllThreeWeightReductionCards() {
        let prescription = ComebackAdvisor.prescription(forGapDays: 30)
        let reviews = [
            reviewWith(exertion: nil, deloadRecommended: true, deloadSuggestionsEnabled: false),
            reviewWith(exertion: nil, comebackSignal: .init(gapDays: 30, prescription: prescription), deloadSuggestionsEnabled: false),
            reviewWith(exertion: .tooHard, deloadSuggestionsEnabled: false),
        ]
        for review in reviews {
            XCTAssertEqual(review.outcome, .keepAsIs)
        }
    }

    /// Nur die Reduktions-Vorschlaege fallen weg - andere Befunde bleiben.
    func testTurningDeloadSuggestionsOffKeepsTheOtherConcerns() {
        XCTAssertEqual(
            reviewWith(exertion: .tooHard, deloadRecommended: true, hadComplaints: true, deloadSuggestionsEnabled: false).outcome,
            .concernsFound([.complaintsReported])
        )
    }

    /// Der Standard ist "an": wer die Einstellung nie angefasst hat, sieht die Vorschlaege wie bisher.
    func testDeloadSuggestionsAreOnByDefault() {
        let input = FourWeekReviewOrchestrator.Input(
            participation: evaluatedSummary(plannedCount: 12, completedCount: 12, missedCount: 0),
            latestCheckIn: nil, deloadRecommended: true, comebackSignal: nil
        )
        XCTAssertTrue(input.deloadSuggestionsEnabled)
        XCTAssertEqual(FourWeekReviewOrchestrator.review(input).outcome, .concernsFound([.deloadRecommended]))
    }

    /// Der Befund wird mit dem Rueckblick gespeichert (`Outcome` ist `Codable`) - er muss die Runde ueberstehen.
    func testExertionTooHighSurvivesACodableRoundTrip() throws {
        let outcome = FourWeekReviewOrchestrator.Outcome.concernsFound([.exertionTooHigh, .complaintsReported])
        let decoded = try JSONDecoder().decode(FourWeekReviewOrchestrator.Outcome.self, from: JSONEncoder().encode(outcome))
        XCTAssertEqual(decoded, outcome)
    }

    /// Quelltext-Scan (laeuft auf jeder Plattform, die UI-Tests nicht): die Karte bietet dieselbe Deload-Aktion mit
    /// demselben Bestaetigungsdialog an, und ihre beiden Texte existieren in DE/EN/TR.
    func testTheReviewViewOffersTheDeloadActionForExertionTooHighInAllLanguages() throws {
        let view = try source("Sources/DeltiqUI/FourWeekReviewView.swift")
        let start = try XCTUnwrap(view.range(of: "case .exertionTooHigh:"), "die UI behandelt den neuen Befund")
        let rest = view[start.upperBound...]
        let card = rest[..<(rest.range(of: "case .comebackSuggested")?.lowerBound ?? rest.endIndex)]
        XCTAssertTrue(card.contains("showingDeloadConfirm = true"), "dieselbe Aktion und derselbe Dialog wie beim Lastanstieg")
        XCTAssertTrue(card.contains("fourWeekReview.concern.deload.action"))

        let catalog = try source("Sources/DeltiqUI/Resources/Localizable.xcstrings")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(catalog.utf8)) as? [String: Any])
        let strings = try XCTUnwrap(json["strings"] as? [String: Any])
        for key in ["fourWeekReview.concern.exertion.title", "fourWeekReview.concern.exertion.subtitle"] {
            XCTAssertTrue(card.contains("\"\(key)\""), "\(key) wird in der Karte benutzt")
            let localizations = try XCTUnwrap((strings[key] as? [String: Any])?["localizations"] as? [String: Any], "\(key) fehlt im Katalog")
            for language in ["de", "en", "tr"] {
                let unit = (localizations[language] as? [String: Any])?["stringUnit"] as? [String: Any]
                let value = try XCTUnwrap(unit?["value"] as? String, "\(key)/\(language) fehlt")
                XCTAssertFalse(value.isEmpty, "\(key)/\(language) ist leer")
            }
        }
    }

    /// Der Assembler meldet eine laufende Deload-Woche an den Orchestrator (dieselbe Pruefung wie sein Deload-Signal).
    func testTheAssemblerReportsARunningDeloadToTheOrchestrator() throws {
        let assembler = try source("Sources/DeltiqData/FourWeekReviewAssembler.swift")
        XCTAssertTrue(assembler.contains("deloadAlreadyActive: DeloadManager.isActive(in: context)"))
    }

    // MARK: - participation wird unveraendert durchgereicht

    func testParticipationResultIsPassedThroughUnchanged() {
        let summary = evaluatedSummary(plannedCount: 12, completedCount: 12, missedCount: 0)
        let review = FourWeekReviewOrchestrator.review(.init(
            participation: summary,
            latestCheckIn: nil,
            deloadRecommended: false,
            comebackSignal: nil
        ))
        XCTAssertEqual(review.participation, summary)
    }
}
