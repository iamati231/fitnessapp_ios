import Foundation

/// P8 Stufe 3: ein einzelner, bereits abgeschlossener Block-Rückblick,
/// dauerhaft erhalten. Ein späterer Blick auf einen alten Abschluss darf
/// NICHT anhand heutiger Daten zu einem anderen Ergebnis werden — deshalb
/// wird hier der zum Abschluss tatsächlich GEZEIGTE Befund eingefroren,
/// nicht nur ein Zeitstempel.
///
/// **Migrations-Grenze, bewusst nicht aufgelöst:** für einen Plan, dessen
/// einziger Abschluss noch aus der Zeit VOR diesem Feature stammt (reine
/// `TrainingPlan.reviewCompletedAt`/`.reviewDecisionRaw`-Felder, P7), ist
/// der gezeigte Befund selbst nie gespeichert worden. `shownOutcome`/
/// `shownDataGaps` bleiben für einen so migrierten Eintrag `nil` — NIE
/// rückwirkend erfunden (siehe `FourWeekReviewDueStatus.history(for:)`,
/// wo ein solcher Eintrag aus den Alt-Feldern nachgebildet wird).
public struct BlockReviewRecord: Sendable, Equatable, Codable {
    /// Beginn dieses Blocks. `nil` nur, wenn selbst dieser nicht bekannt
    /// war (z. B. ein migrierter Alt-Abschluss ohne `activatedAt` UND ohne
    /// `reviewObservationStartedAt`) — nie nachträglich erfunden.
    public let blockStart: Date?
    /// Zeitpunkt der tatsächlichen, ausdrücklichen Nutzeraktion, mit der
    /// dieser Block abgeschlossen wurde. Markiert zugleich den Beginn des
    /// NÄCHSTEN Blocks (siehe `FourWeekReviewDueStatus.currentBlockStart`).
    public let completedAt: Date
    public let decision: FourWeekReviewDueCalculator.Decision?
    public let shownOutcome: FourWeekReviewOrchestrator.Outcome?
    public let shownDataGaps: [FourWeekReviewOrchestrator.DataGap]?

    public init(
        blockStart: Date?,
        completedAt: Date,
        decision: FourWeekReviewDueCalculator.Decision?,
        shownOutcome: FourWeekReviewOrchestrator.Outcome?,
        shownDataGaps: [FourWeekReviewOrchestrator.DataGap]?
    ) {
        self.blockStart = blockStart
        self.completedAt = completedAt
        self.decision = decision
        self.shownOutcome = shownOutcome
        self.shownDataGaps = shownDataGaps
    }

    private enum CodingKeys: String, CodingKey {
        case blockStart, completedAt, decision, shownOutcome, shownDataGaps
    }

    /// Review GE2-10: ein Wert, den diese App-Version nicht lesen kann (etwa ein umbenannter Fall), kostet nur diesen
    /// Wert und nicht die Historie.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        blockStart = try values.decodeIfPresent(Date.self, forKey: .blockStart)
        completedAt = try values.decode(Date.self, forKey: .completedAt)
        decision = try? values.decodeIfPresent(FourWeekReviewDueCalculator.Decision.self, forKey: .decision)
        shownOutcome = try? values.decodeIfPresent(FourWeekReviewOrchestrator.Outcome.self, forKey: .shownOutcome)
        shownDataGaps = try? values.decodeIfPresent([FourWeekReviewOrchestrator.DataGap].self, forKey: .shownDataGaps)
    }

    /// Haengt `record` an die gespeicherte Liste an, ohne die vorhandenen Eintraege neu zu kodieren - so bleibt auch
    /// erhalten, was diese Version nicht lesen kann. `nil`, wenn `json` keine Liste ist.
    public static func historyJSON(appending record: BlockReviewRecord, to json: String) -> String? {
        guard var entries = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [Any],
              let encoded = try? JSONEncoder().encode(record),
              let entry = try? JSONSerialization.jsonObject(with: encoded)
        else { return nil }
        entries.append(entry)
        guard let data = try? JSONSerialization.data(withJSONObject: entries) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
