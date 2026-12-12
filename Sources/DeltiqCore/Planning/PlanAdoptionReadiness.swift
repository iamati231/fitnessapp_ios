import Foundation

public enum PlanAdoptionReadiness {
    case ready(PlanGenerator.Result)
    case emptyPlan
    case missingLoadLevel(dayID: DraftDayID)

    public static func evaluate(
        draft: PlanDraft?,
        loadLevels: [DraftDayID: PlanLoadLevel],
        explanationKey: String?
    ) -> PlanAdoptionReadiness {
        guard let draft, !draft.days.isEmpty else { return .emptyPlan }
        do {
            guard let result = try PlanDraftResultAdapter.makeResult(
                from: draft, loadLevels: loadLevels, explanationKey: explanationKey
            ) else { return .emptyPlan }
            return .ready(result)
        } catch PlanDraftResultAdapter.AdapterError.missingLoadLevel(let dayID) {
            return .missingLoadLevel(dayID: dayID)
        } catch {
            return .emptyPlan
        }
    }

    public var result: PlanGenerator.Result? {
        if case .ready(let result) = self { return result }
        return nil
    }
}
