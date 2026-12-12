import Foundation

/// Phase D: wendet Schwerpunkt-Tauschregeln auf eine ResolvedPlanSelection an.
public enum FocusVariantApplier {

    /// Wendet Fokus-Varianten auf `selection` an.
    /// `swapsOverride`: fuer Tests; `nil` = Katalog-Lookup.
    public static func apply(
        to selection: ResolvedPlanSelection,
        template: ProgramTemplate,
        focus: TrainingFocus,
        goal: TrainingGoal,
        swapsOverride: [FocusSwap]? = nil
    ) -> ResolvedPlanSelection {
        guard focus != .balanced else { return selection }

        if template.isSportSpecific {
            return selection.withFocusOutcome(.exempt(reasonKey: "template.focus.exempt.sportSpecific"))
        }
        if let reasonKey = TemplateFocusVariants.exempt[template.id] {
            return selection.withFocusOutcome(.exempt(reasonKey: reasonKey))
        }

        let swapList = swapsOverride ?? (TemplateFocusVariants.swaps[template.id]?[focus] ?? [])
        guard !swapList.isEmpty else {
            return selection.withFocusOutcome(.nothingCompatible)
        }

        var currentDays = selection.days
        var usages: [FocusSwapUsage] = []

        for swap in swapList {
            guard swap.dayIndex < currentDays.count else { continue }
            let day = currentDays[swap.dayIndex]
            guard day.hasPlainSets else { continue }
            let exercises = day.exercises

            guard let targetIdx = exercises.indices.first(where: { idx in
                idx >= 2 && swap.replaceAnyOf.contains(exercises[idx].name)
            }) else { continue }

            let original = exercises[targetIdx]
            let existingNames = Set(exercises.map(\.name))

            guard let candidateName = swap.candidates.first(where: { name in
                guard !existingNames.contains(name) else { return false }
                guard let candSpec = ExerciseLibraryData.byName[name] else { return false }
                let origSpec = ExerciseLibraryData.byName[original.name]
                guard equipmentOK(original: origSpec, candidate: candSpec,
                                  profile: selection.equipmentSnapshot) else { return false }
                var testExercises = exercises
                testExercises[targetIdx] = ExerciseSpec(
                    name: name, sets: original.sets,
                    repsMin: original.repsMin, repsMax: original.repsMax,
                    restSeconds: original.restSeconds, targetRir: original.targetRir
                )
                var testDays = currentDays
                testDays[swap.dayIndex] = day.withExercises(testExercises)
                return safetyPasses(before: currentDays, after: testDays, goal: goal)
            }) else { continue }

            var updated = exercises
            updated[targetIdx] = ExerciseSpec(
                name: candidateName, sets: original.sets,
                repsMin: original.repsMin, repsMax: original.repsMax,
                restSeconds: original.restSeconds, targetRir: original.targetRir
            )
            currentDays[swap.dayIndex] = day.withExercises(updated)
            usages.append(FocusSwapUsage(
                dayIndex: swap.dayIndex, originalName: original.name, usedName: candidateName
            ))
        }

        let outcome: FocusOutcome = usages.isEmpty ? .nothingCompatible : .applied(count: usages.count)
        return selection.withFocusDays(currentDays, swaps: usages, outcome: outcome)
    }

    // MARK: - Private helpers

    private static func equipmentOK(
        original: ExerciseTemplateSpec?, candidate: ExerciseTemplateSpec,
        profile: UserEquipmentProfile
    ) -> Bool {
        let origRank  = rank(original?.equipmentRequirement?.evaluate(against: profile) ?? .satisfied)
        let candRank  = rank(candidate.equipmentRequirement?.evaluate(against: profile) ?? .satisfied)
        return candRank >= origRank
    }

    private static func rank(_ s: RequirementStatus) -> Int {
        switch s {
        case .satisfied:    return 2
        case .unknown:      return 1
        case .unmet:        return 0
        }
    }

    private static func safetyPasses(before: [DaySpec], after: [DaySpec], goal: TrainingGoal) -> Bool {
        let beforeDirect = PlanMuscleCoverage(templates: templateSpecs(from: before)).direct
        let afterDirect  = PlanMuscleCoverage(templates: templateSpecs(from: after)).direct
        return goal.directlyRequiredMuscles.allSatisfy { muscle in
            !beforeDirect.contains(muscle) || afterDirect.contains(muscle)
        }
    }

    private static func templateSpecs(from days: [DaySpec]) -> [ExerciseTemplateSpec] {
        days.flatMap { $0.exercises.compactMap { ExerciseLibraryData.byName[$0.name] } }
    }
}
