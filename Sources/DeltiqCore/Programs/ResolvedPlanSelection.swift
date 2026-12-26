import Foundation

/// Smart-Onboarding-Epic Phase 5.3/5.4 (PLAN_SUBSTITUTION_ENGINE.md): die
/// EINE konkrete, freigegebene Auswahl fuer ein Template — das Ergebnis, das
/// Vorschau UND Instanziierung gleichermassen verwenden (Erweiterung des
/// bestehenden Phase-4-Datenflusses, siehe `ProgramTemplate.
/// bestEquipmentCheckedVariant`, KEIN zweites, unabhaengiges Auswahlsystem).
/// Issue #51 P2: exercise removed by baseline substitution because no accessible
/// alternative was found. Surface these in the UI before the user adopts the plan.
public struct BaselineConflict: Sendable, Equatable {
    public let dayName: String
    public let exerciseName: String
    /// True when this conflict must block plan adoption (empty training day).
    /// False for individual exercise removals (advisory warning only).
    public let isCritical: Bool

    public init(dayName: String, exerciseName: String, isCritical: Bool = false) {
        self.dayName = dayName
        self.exerciseName = exerciseName
        self.isCritical = isCritical
    }
}

public struct ResolvedPlanSelection: Sendable, Equatable {
    public let templateID: String
    /// `nil` = Basis-Variante, sonst eine konkrete `EquipmentVariant`.
    public let variantProfile: EquipmentProfile?
    public let days: [DaySpec]
    public let equipmentStatus: PlanEquipmentStatus
    /// Non-nil AUSSCHLIESSLICH wenn diese Auswahl tatsaechlich eine
    /// erfolgreich geloeste Anpassung verwendet (`isFullyResolved == true`).
    /// Ein gescheiterter Anpassungsversuch landet NIE hier — `days` zeigt in
    /// dem Fall transparent die unveraenderte (nicht passende) Variante.
    public let appliedAdaptation: PlanAdaptationDraft?
    /// Alle versuchten, aber NICHT vollstaendig geloesten Entwuerfe — rein
    /// informativ fuer die UI ("das haben wir versucht, das fehlt noch"),
    /// niemals Grundlage fuer `days`/`equipmentStatus`.
    public let consideredButUnresolvedAdaptations: [PlanAdaptationDraft]
    public let ruleSetVersion: String
    /// Schnappschuss des Profils, gegen das aufgeloest wurde — Grundlage fuer
    /// die Phase-5.4-Veraltungs-Pruefung vor dem Speichern.
    public let equipmentSnapshot: UserEquipmentProfile
    /// Issue #51 P2: exercises that were removed during baseline substitution
    /// because no accessible alternative existed. Empty when no conflicts occurred.
    public let baselineConflicts: [BaselineConflict]
    /// Schwerpunkt-Phase B: gespeichert, ohne Wirkung auf Auswahl/Tage (Phase C wertet ihn aus).
    public let trainingFocus: TrainingFocus
    /// Phase D: protokollierte Tausche nach Fokus-Variante.
    public let focusSwaps: [FocusSwapUsage]
    /// Phase D: Ergebnis des Fokus-Varianten-Schritts.
    public let focusOutcome: FocusOutcome

    public init(
        templateID: String,
        variantProfile: EquipmentProfile?,
        days: [DaySpec],
        equipmentStatus: PlanEquipmentStatus,
        appliedAdaptation: PlanAdaptationDraft?,
        consideredButUnresolvedAdaptations: [PlanAdaptationDraft],
        ruleSetVersion: String,
        equipmentSnapshot: UserEquipmentProfile,
        baselineConflicts: [BaselineConflict] = [],
        trainingFocus: TrainingFocus = .balanced,
        focusSwaps: [FocusSwapUsage] = [],
        focusOutcome: FocusOutcome = .notRequested
    ) {
        self.templateID = templateID
        self.variantProfile = variantProfile
        self.days = days
        self.equipmentStatus = equipmentStatus
        self.appliedAdaptation = appliedAdaptation
        self.consideredButUnresolvedAdaptations = consideredButUnresolvedAdaptations
        self.ruleSetVersion = ruleSetVersion
        self.equipmentSnapshot = equipmentSnapshot
        self.baselineConflicts = baselineConflicts
        self.trainingFocus = trainingFocus
        self.focusSwaps = focusSwaps
        self.focusOutcome = focusOutcome
    }

    public var isAdapted: Bool { appliedAdaptation != nil }

    /// `true`, wenn die Baseline-Filterung einen Trainingstag komplett geleert hat. Ein solcher
    /// Plan darf nicht uebernommen werden - weder per Vorschau-Button (gesperrt) noch per
    /// direktem "Fertig" im Onboarding (Audit B3).
    public var hasCriticalConflict: Bool { baselineConflicts.contains(where: \.isCritical) }

    /// Ein einfacher Wertevergleich reicht — `UserEquipmentProfile` ist
    /// `Equatable`, jede Aenderung (auch nur eine neu erfasste Stueckzahl)
    /// macht die Auswahl veraltet und verlangt eine frische Freigabe.
    public func isStale(comparedTo currentProfile: UserEquipmentProfile) -> Bool {
        equipmentSnapshot != currentProfile
    }
}

extension ResolvedPlanSelection {
    /// Issue #51 P0/P2: returns a new selection with baseline-inaccessible exercises
    /// replaced (or removed when no accessible alternative exists).
    /// Conflicts are tracked in `baselineConflicts` on the returned selection — a
    /// non-rest day that loses all exercises is also recorded as a conflict.
    /// Runs are made easy and short when the start check asks for it (`GentleCardio`).
    public func withBaselineSubstitution(bands: BaselineBands) -> ResolvedPlanSelection {
        var pool = Set<Equipment>(days.flatMap { day in
            day.exercises.compactMap { ExerciseLibraryData.byName[$0.name]?.equipment }
        })
        pool.insert(.bodyweight)
        var conflicts = baselineConflicts
        let adjustedDays = days.map { day in
            // Pro Tag mitfuehren, was schon vorkommt (Originale + bereits
            // gewaehlte Ersatzuebungen) - sonst bekommen zwei gesperrte Uebungen
            // derselben Muskelgruppe dieselbe "erste passende" Ersatzuebung.
            // Ausgenommen: Zeitformat-Tage (EMOM, Zirkel) - dort sind gleichnamige Paare gewollt
            // (Kettlebell Snatch zweimal, Windmill links/rechts) und beide Seiten brauchen denselben Ersatz.
            var taken = Set(day.exercises.map(\.name))
            let dedupes = day.timeFormat == nil
            let adjusted = day.exercises.compactMap { spec -> ExerciseSpec? in
                let result = ExerciseAlternativeFinder.baselineSubstitute(
                    spec, bands: bands, equipmentPool: pool, profile: equipmentSnapshot,
                    avoiding: dedupes ? taken : [])
                if let result {
                    taken.insert(result.name)
                } else {
                    conflicts.append(BaselineConflict(dayName: day.name, exerciseName: spec.name))
                }
                return result
            }
            if day.type != .rest && !day.exercises.isEmpty && adjusted.isEmpty {
                conflicts.append(BaselineConflict(
                    dayName: day.name,
                    exerciseName: "⚠️ Trainingstag leer nach Baseline-Filterung",
                    isCritical: true))
            }
            let substituted = day.withExercises(adjusted)
            return GentleCardio.applies(bands) ? GentleCardio.gentled(substituted) : substituted
        }
        return ResolvedPlanSelection(
            templateID: templateID, variantProfile: variantProfile,
            days: adjustedDays, equipmentStatus: equipmentStatus,
            appliedAdaptation: appliedAdaptation,
            consideredButUnresolvedAdaptations: consideredButUnresolvedAdaptations,
            ruleSetVersion: ruleSetVersion, equipmentSnapshot: equipmentSnapshot,
            baselineConflicts: conflicts, trainingFocus: trainingFocus,
            focusSwaps: focusSwaps, focusOutcome: focusOutcome
        )
    }
}

extension ResolvedPlanSelection {
    /// #318 Punkt 4: Wiedereinsteiger (`ExperienceTrack.returner`) bekommen bei Vorlagen dieselbe Dosierung wie bei
    /// Generator-Plaenen (`ReturnerDosing`: ein Satz weniger, ein RIR mehr). Wie `withBaselineSubstitution` wirkt
    /// das auf `days` - die EINE Auswahl, die Vorschau UND Instanziierung verwenden; zuletzt aufrufen, damit sie
    /// auf den endgueltigen Uebungen steht. Tage mit Zeitformat (AMRAP/EMOM/Zirkel/...) bleiben unveraendert.
    /// Nicht fuer Generator-Plaene aufrufen: `PlanGenerator` dosiert sie schon selbst.
    ///
    /// #318 Punkt 9: dieselbe Dosis bekommt, wer im Start-Check eine sanfte erste Woche wuenscht
    /// (`firstWeekIntensity == .veryEasy`) - EINE Anwendung fuer beides (`ReturnerDosing.applies`), nie doppelt.
    /// Nur das Onboarding uebergibt den Wunsch; ohne ihn (`nil`) gilt allein der Track.
    ///
    /// #318 Punkt 11: gilt die Plan-Dosierung nicht, dosiert `bands` EINZELNE Uebungen - die, deren Muskelgruppe der
    /// Start-Check mit "sehr niedrig" bewertet hat (`ReturnerDosing.applyingBaseline`). Dieselbe Regel, dieselbe Stelle:
    /// Vorschau und Speichern sehen genau diese Auswahl. Wiedereinsteiger, sanfte Woche und "sehr niedrig" addieren sich
    /// nie - es gilt die Plan-Dosierung oder die Baseline-Dosierung. `nil` (kein Test) dosiert nichts.
    public func withReturnerDosing(
        for track: ExperienceTrack?, firstWeekIntensity: FirstWeekIntensity? = nil, bands: BaselineBands? = nil
    ) -> ResolvedPlanSelection {
        let wholePlan = ReturnerDosing.applies(track: track, firstWeekIntensity: firstWeekIntensity)
        guard wholePlan || bands != nil else { return self }
        let dose: (ExerciseSpec) -> ExerciseSpec = {
            wholePlan ? ReturnerDosing.apply(to: $0) : ReturnerDosing.applyingBaseline(to: $0, bands: bands)
        }
        return ResolvedPlanSelection(
            templateID: templateID, variantProfile: variantProfile,
            days: days.map { $0.hasPlainSets ? $0.withExercises($0.exercises.map(dose)) : $0 },
            equipmentStatus: equipmentStatus, appliedAdaptation: appliedAdaptation,
            consideredButUnresolvedAdaptations: consideredButUnresolvedAdaptations,
            ruleSetVersion: ruleSetVersion, equipmentSnapshot: equipmentSnapshot,
            baselineConflicts: baselineConflicts, trainingFocus: trainingFocus,
            focusSwaps: focusSwaps, focusOutcome: focusOutcome
        )
    }
}

extension ResolvedPlanSelection {
    func withFocusOutcome(_ outcome: FocusOutcome) -> ResolvedPlanSelection {
        ResolvedPlanSelection(
            templateID: templateID, variantProfile: variantProfile, days: days,
            equipmentStatus: equipmentStatus, appliedAdaptation: appliedAdaptation,
            consideredButUnresolvedAdaptations: consideredButUnresolvedAdaptations,
            ruleSetVersion: ruleSetVersion, equipmentSnapshot: equipmentSnapshot,
            baselineConflicts: baselineConflicts, trainingFocus: trainingFocus,
            focusSwaps: focusSwaps, focusOutcome: outcome
        )
    }

    func withFocusDays(_ newDays: [DaySpec], swaps: [FocusSwapUsage], outcome: FocusOutcome) -> ResolvedPlanSelection {
        ResolvedPlanSelection(
            templateID: templateID, variantProfile: variantProfile, days: newDays,
            equipmentStatus: equipmentStatus, appliedAdaptation: appliedAdaptation,
            consideredButUnresolvedAdaptations: consideredButUnresolvedAdaptations,
            ruleSetVersion: ruleSetVersion, equipmentSnapshot: equipmentSnapshot,
            baselineConflicts: baselineConflicts, trainingFocus: trainingFocus,
            focusSwaps: swaps, focusOutcome: outcome
        )
    }
}

/// Smart-Onboarding-Epic Phase 5.3: loest EIN Template gegen ein echtes
/// `UserEquipmentProfile` auf — zuerst die unveraenderte Phase-4-Logik
/// (vollstaendig passende Variante gewinnt IMMER, ohne jeden
/// Anpassungsversuch), erst danach, wenn nichts passt, eine Substitutions-
/// Bewertung JEDER konkreten Quell-Variante (PLAN_SUBSTITUTION_ENGINE.md
/// Abschnitt 3).
public enum PlanSelectionResolver {
    public static func resolve(
        template: ProgramTemplate,
        profile: UserEquipmentProfile,
        context: SubstitutionContext,
        focus: TrainingFocus = .balanced,
        rules: [ReviewedSubstitutionRule] = ReviewedSubstitutionCatalog.all
    ) -> ResolvedPlanSelection {
        let withFocus: (ResolvedPlanSelection) -> ResolvedPlanSelection = { sel in
            FocusVariantApplier.apply(
                to: sel, template: template, focus: focus,
                goal: template.targetGoals.first ?? .hypertrophy
            )
        }

        // Equipment-Vielfalt Phase 1 Task 4: slot-bearing templates (Task 3's
        // `slots`/`resolvedSlots(against:)`) resolve HERE FIRST, before the
        // `equipmentVariants`/`ExerciseSubstitutionEngine` path below ever
        // runs. `resolvedSlots` returns `nil` for every template without
        // `slots` (all 17 untouched ones) — those fall through unchanged to
        // the existing logic.
        if let slotResult = template.resolvedSlots(against: profile) {
            let equipmentStatus: PlanEquipmentStatus
            if slotResult.gaps.isEmpty {
                equipmentStatus = .available
            } else if slotResult.gaps.contains(where: {
                if case .missing = $0.reason { return true }
                return false
            }) {
                // Ein definitives Nein gewinnt immer — identische Regel wie
                // `PlanEquipmentChecker.check`.
                equipmentStatus = .unavailable(gaps: slotResult.gaps)
            } else {
                equipmentStatus = .unknown(gaps: slotResult.gaps)
            }

            let appliedAdaptation: PlanAdaptationDraft?
            if slotResult.usedAlternatives.isEmpty || !slotResult.gaps.isEmpty {
                // A mixed outcome (some slots adapted, others still gapped)
                // must NOT surface as "Adapted" — the real gap has to render
                // via `equipmentStatus` instead (doc comment above: non-nil
                // ONLY for a fully resolved adaptation).
                appliedAdaptation = nil
            } else {
                appliedAdaptation = PlanAdaptationDraft(
                    sourceVariant: CheckedPlanVariant(profile: nil, days: template.days, equipmentStatus: equipmentStatus),
                    adaptedDays: slotResult.days,
                    replacements: slotResult.usedAlternatives.map { usage in
                        ExerciseReplacement(
                            slot: ExerciseSlot(dayIndex: usage.dayIndex, exerciseIndex: usage.exerciseIndex),
                            originalName: usage.originalName,
                            replacementName: usage.usedName,
                            ruleID: "slot:\(usage.originalName)->\(usage.usedName)",
                            reasonKey: "picker.plan.equipment.slotAlternative"
                        )
                    },
                    // Unresolved slots are reported via `equipmentStatus`'s
                    // gaps instead — never duplicated here (brief Interfaces).
                    unresolved: [],
                    finalEquipmentStatus: equipmentStatus,
                    validatorBlockers: []
                )
            }

            return withFocus(ResolvedPlanSelection(
                templateID: template.id,
                // Slots resolution isn't tied to a single named `EquipmentProfile`.
                variantProfile: nil, days: slotResult.days,
                equipmentStatus: equipmentStatus, appliedAdaptation: appliedAdaptation,
                // The slots path has exactly one outcome per profile, not
                // multiple competing variant attempts — nothing else was
                // "considered".
                consideredButUnresolvedAdaptations: [],
                ruleSetVersion: ReviewedSubstitutionCatalog.version,
                equipmentSnapshot: profile, trainingFocus: focus
            ))
        }

        // Punkt 2: eine bereits vollstaendig passende Variante gewinnt immer
        // unveraendert — identisch zur Phase-4-Auswahl, kein Adaptionsversuch
        // noetig oder zulaessig.
        let defaultBest = template.bestEquipmentCheckedVariant(against: profile)
        if defaultBest.equipmentStatus.isAvailable {
            return withFocus(ResolvedPlanSelection(
                templateID: template.id, variantProfile: defaultBest.profile, days: defaultBest.days,
                equipmentStatus: defaultBest.equipmentStatus, appliedAdaptation: nil,
                consideredButUnresolvedAdaptations: [], ruleSetVersion: ReviewedSubstitutionCatalog.version,
                equipmentSnapshot: profile, trainingFocus: focus
            ))
        }

        // Punkt 3: JEDE konkrete Quell-Variante einzeln bewerten — nicht nur
        // die von Phase 4 bevorzugte Basis.
        let costByRuleID = Dictionary(uniqueKeysWithValues: rules.map { ($0.id, $0.deviationCost) })
        let attempts: [(variant: CheckedPlanVariant, draft: PlanAdaptationDraft)] = template
            .equipmentCheckedVariants(against: profile)
            .map { variant in (variant, ExerciseSubstitutionEngine.adapt(variant: variant, rules: rules, context: context, profile: profile)) }

        func priority(_ profile: EquipmentProfile?) -> Int { profile?.priority ?? EquipmentProfile.barbellGym.priority }
        func deviationCost(_ draft: PlanAdaptationDraft) -> Int {
            draft.replacements.reduce(0) { $0 + (costByRuleID[$1.ruleID] ?? 1) }
        }

        // Punkt 5: unter den vollstaendig geloesten Entwuerfen zuerst wenige
        // Substitutionen, dann niedrige Abweichungskosten, dann stabile
        // Prioritaet/Reihenfolge — NIE technisch schwerere Ersetzungen
        // bevorzugen (die Regeln selbst lehnen diese bereits ab, siehe
        // Kontext-Gates).
        let resolved = attempts.filter { $0.draft.isFullyResolved }
        if let winner = resolved.min(by: { lhs, rhs in
            if lhs.draft.replacements.count != rhs.draft.replacements.count {
                return lhs.draft.replacements.count < rhs.draft.replacements.count
            }
            let lhsCost = deviationCost(lhs.draft), rhsCost = deviationCost(rhs.draft)
            if lhsCost != rhsCost { return lhsCost < rhsCost }
            return priority(lhs.variant.profile) > priority(rhs.variant.profile)
        }) {
            return withFocus(ResolvedPlanSelection(
                templateID: template.id, variantProfile: winner.variant.profile, days: winner.draft.adaptedDays,
                equipmentStatus: winner.draft.finalEquipmentStatus, appliedAdaptation: winner.draft,
                consideredButUnresolvedAdaptations: attempts.filter { !$0.draft.isFullyResolved }.map(\.draft),
                ruleSetVersion: ReviewedSubstitutionCatalog.version, equipmentSnapshot: profile,
                trainingFocus: focus
            ))
        }

        // Punkt 6/7: nichts vollstaendig geloest -> transparente, UNVERAENDERTE
        // Basis-Variante (identisch zu Phase 4) — NIE eine unvollstaendig
        // adaptierte Variante als "die Auswahl" ausgeben. Versuchte Entwuerfe
        // bleiben als Information erhalten (fuer "das fehlt noch").
        return withFocus(ResolvedPlanSelection(
            templateID: template.id, variantProfile: defaultBest.profile, days: defaultBest.days,
            equipmentStatus: defaultBest.equipmentStatus, appliedAdaptation: nil,
            consideredButUnresolvedAdaptations: attempts.map(\.draft),
            ruleSetVersion: ReviewedSubstitutionCatalog.version, equipmentSnapshot: profile,
            trainingFocus: focus
        ))
    }
}
