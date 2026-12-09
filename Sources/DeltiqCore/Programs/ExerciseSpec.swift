import Foundation

/// Pure-data spec for one planned exercise inside a `ProgramTemplate`. Used to seed
/// `Exercise` rows when a user picks a template from the library.
///
/// Lives in Core (no SwiftData dependency) so the templates are testable on every
/// platform — only `ProgramInstantiator` (in `DeltiqData`) materializes them
/// into actual `Exercise` @Model rows.
public struct ExerciseSpec: Sendable, Hashable {
    public let name: String
    public let sets: Int
    public let repsMin: Int
    public let repsMax: Int
    public let restSeconds: Int
    public let targetRir: Float
    /// True for cardio finishers — UI shows duration/level fields instead of kg/reps.
    public let isCardio: Bool

    /// DEL-058: Ziel-Distanz fuer Cardio-Lifts (z.B. 5.0 km Easy Run). Nil
    /// fuer Strength + Time-Based. UI nutzt das als Placeholder im
    /// CardioSetRow-Distanz-Feld.
    public let targetDistanceKm: Double?

    /// DEL-058: Ziel-Dauer in Minuten. Bei Cardio-Lifts ohne fixe Distanz
    /// (z.B. "30 Min Easy Run") setzt der Plan diesen Wert; UI nutzt ihn
    /// als Placeholder im Dauer-Feld.
    public let targetDurationMinutes: Int?

    /// Laufcoaching-Plan-Integration (Task 3): einmalig zum Erzeugungszeitpunkt
    /// aus `PlanGeneratorTypeSelection.cardioRunProfile` berechnete Ziel-Pace
    /// fuer `.easy`/`.tempo`-Lauf-Zonen (siehe `PlanGenerator.cardioCandidates`).
    /// Nil wenn keine Baseline bekannt war, oder fuer jeden anderen Lift
    /// (`.interval` bleibt distanzbasiert, Kraft/Rad unveraendert). Keine
    /// gespeicherte "Wahrheit" - Anzeige-Code leitet die Pace bei Bedarf live
    /// neu her, wenn eine frischere Baseline existiert (siehe Task 9).
    public let targetPaceMinutesPerKm: Double?

    /// DEL-087: Rolle des Lifts im Workout. Default `.workingSet`. Warmup
    /// und Cooldown werden vom Progressions-Algorithmus geskippt.
    public let role: ExerciseRole

    /// Paket 2 (Sportart-Unterscheidung): nur fuer `isCardio == true`
    /// relevant, nur `.running`/`.cycling` gueltig. `nil` = nicht festgelegt
    /// - siehe `TrainingDay.enduranceSportKind`-Doku (niemals aus `name`
    /// zurueckgeraten).
    public let enduranceSportKind: TrainingTypeKind?

    /// Laufcoaching-Begründung — warum dieser Trainingsreiz, dieses Volumen,
    /// diese Intensität. Vom Plan-Generator für Lauf-Einheiten gesetzt;
    /// nil für Kraft, Rad, und manuell angelegte Einheiten.
    public let coachingRationale: String?

    /// Einheit von `repsMin`/`repsMax` fuer DIESE Vorgabe, wenn sie vom Katalog-Standard der
    /// Uebung abweicht: `true` = Sekunden, `false` = Wiederholungen, `nil` = Katalog-Standard.
    /// Dieselbe Uebung wird je nach Vorgabe verschieden dosiert (Burpees: 12 Wdh. in einem
    /// Auf-Zeit-Tag, 30 Sek. als Intervall) - die Einheit haengt an der Vorgabe, nicht allein am
    /// Namen. Anzeigen, Qualitaetspruefung und `ProgramInstantiator` lesen `isTimeBased`, nie den
    /// Katalog direkt.
    public let explicitIsTimeBased: Bool?

    /// Die tatsaechliche Einheit dieser Vorgabe: Sekunden (`true`) oder Wiederholungen (`false`).
    public var isTimeBased: Bool {
        explicitIsTimeBased ?? ExerciseLibraryData.byName[name]?.isTimeBased ?? false
    }

    public init(
        name: String,
        sets: Int,
        repsMin: Int,
        repsMax: Int,
        restSeconds: Int = 90,
        targetRir: Float = 2.0,
        isCardio: Bool = false,
        targetDistanceKm: Double? = nil,
        targetDurationMinutes: Int? = nil,
        targetPaceMinutesPerKm: Double? = nil,
        role: ExerciseRole = .workingSet,
        enduranceSportKind: TrainingTypeKind? = nil,
        coachingRationale: String? = nil,
        isTimeBased: Bool? = nil
    ) {
        self.name = name
        self.sets = sets
        self.repsMin = repsMin
        self.repsMax = repsMax
        self.restSeconds = restSeconds
        self.targetRir = targetRir
        self.isCardio = isCardio
        self.targetDistanceKm = targetDistanceKm
        self.targetDurationMinutes = targetDurationMinutes
        self.targetPaceMinutesPerKm = targetPaceMinutesPerKm
        self.role = role
        self.enduranceSportKind = enduranceSportKind
        self.coachingRationale = coachingRationale
        self.explicitIsTimeBased = isTimeBased
    }

    /// Equipment-Vielfalt Phase 1 Task i1 fix: returns a copy with only
    /// `targetRir` replaced — used by `ProgramTemplate.resolvedSlots` to
    /// restore the template's authored value where slot resolution would
    /// otherwise silently fall back to the `targetRir` default above.
    func withTargetRir(_ targetRir: Float) -> ExerciseSpec {
        ExerciseSpec(name: name, sets: sets, repsMin: repsMin, repsMax: repsMax,
                     restSeconds: restSeconds, targetRir: targetRir, isCardio: isCardio,
                     targetDistanceKm: targetDistanceKm, targetDurationMinutes: targetDurationMinutes,
                     targetPaceMinutesPerKm: targetPaceMinutesPerKm, role: role,
                     enduranceSportKind: enduranceSportKind, coachingRationale: coachingRationale,
                     isTimeBased: explicitIsTimeBased)
    }

    /// Kopie mit ersetzter expliziter Einheit - `ProgramTemplate.resolvedSlots` holt damit die Einheit
    /// der im Template geschriebenen Vorgabe zurueck (ein Slot kennt nur Name und Zahlen).
    func withExplicitUnit(_ isTimeBased: Bool?) -> ExerciseSpec {
        ExerciseSpec(name: name, sets: sets, repsMin: repsMin, repsMax: repsMax,
                     restSeconds: restSeconds, targetRir: targetRir, isCardio: isCardio,
                     targetDistanceKm: targetDistanceKm, targetDurationMinutes: targetDurationMinutes,
                     targetPaceMinutesPerKm: targetPaceMinutesPerKm, role: role,
                     enduranceSportKind: enduranceSportKind, coachingRationale: coachingRationale,
                     isTimeBased: isTimeBased)
    }

    /// #318 Punkt 4: Kopie nur mit anderer Satzanzahl - fuer `ReturnerDosing`; alles uebrige (auch die Einheit
    /// der Vorgabe) bleibt unveraendert.
    func withSets(_ sets: Int) -> ExerciseSpec {
        ExerciseSpec(name: name, sets: sets, repsMin: repsMin, repsMax: repsMax,
                     restSeconds: restSeconds, targetRir: targetRir, isCardio: isCardio,
                     targetDistanceKm: targetDistanceKm, targetDurationMinutes: targetDurationMinutes,
                     targetPaceMinutesPerKm: targetPaceMinutesPerKm, role: role,
                     enduranceSportKind: enduranceSportKind, coachingRationale: coachingRationale,
                     isTimeBased: explicitIsTimeBased)
    }
}
