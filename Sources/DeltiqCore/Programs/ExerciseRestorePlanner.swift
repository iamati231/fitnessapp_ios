/// Which hidden row of a plan comes back when the training location changes back.
public enum ExerciseRestorePlanner {
    /// One exercise row of a plan.
    public struct Row<ID: Hashable> {
        public let id: ID
        /// The row this one replaced.
        public let originalID: ID?
        public let isArchived: Bool
        /// A location or equipment change hid the row without a substitute.
        public let isHiddenByChange: Bool

        public init(id: ID, originalID: ID?, isArchived: Bool, isHiddenByChange: Bool) {
            self.id = id
            self.originalID = originalID
            self.isArchived = isArchived
            self.isHiddenByChange = isHiddenByChange
        }
    }

    public struct Restore<ID: Hashable>: Equatable {
        /// The row that stands for the slot now: active, or hidden by a change.
        public let current: ID
        /// The row that comes back. Same as `current` when the hidden row itself fits again.
        public let restore: ID
        /// Replacements the returning row makes redundant, `current` first.
        public let obsolete: [ID]

        public init(current: ID, restore: ID, obsolete: [ID]) {
            self.current = current
            self.restore = restore
            self.obsolete = obsolete
        }
    }

    /// Heads are active replacements and rows hidden by a change. From each head the chain of replaced,
    /// archived rows is followed, and the oldest row that fits comes back. Rows archived any other way
    /// (workout swaps, regenerated days) are never a head.
    public static func plan<ID>(rows: [Row<ID>], fits: (ID) -> Bool) -> [Restore<ID>] {
        let byID = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        // The head and the rows it replaced, newest first. Ends at an active row, a missing link or a loop.
        func chain(from head: Row<ID>, stoppingAt claimed: Set<ID>) -> [ID] {
            var ids = [head.id]
            var next = head.originalID
            while let id = next, !ids.contains(id), !claimed.contains(id),
                  let original = byID[id], original.isArchived {
                ids.append(id)
                next = original.originalID
            }
            return ids
        }

        let heads = rows.filter { !$0.isArchived && $0.originalID != nil }
            + rows.filter { $0.isArchived && $0.isHiddenByChange }
        // A hidden row that a newer head replaced belongs to that head's chain.
        let replaced = Set(heads.flatMap { chain(from: $0, stoppingAt: []).dropFirst() })

        var claimed: Set<ID> = []
        var restores: [Restore<ID>] = []
        for head in heads where !replaced.contains(head.id) && !claimed.contains(head.id) {
            let ids = chain(from: head, stoppingAt: claimed)
            // An active head does not restore itself.
            guard let index = ids.lastIndex(where: { (head.isArchived || $0 != head.id) && fits($0) }) else { continue }
            claimed.formUnion(ids[...index])
            restores.append(Restore(current: head.id, restore: ids[index], obsolete: Array(ids[..<index])))
        }
        return restores
    }
}
