import Foundation

/// P0 Onboarding-Planempfehlung: "5-7 verfuegbare Tage" heisst nicht "5-7 harte Einheiten". Ein Anfaenger oder
/// Wiedereinsteiger mit 7 freien Tagen bekam bisher sieben volle Krafttage (der Generator teilt `daysPerWeek` 1:1
/// in Trainingstage), und selbst Erfahrene hatten keinen einzigen erholsamen Tag. Diese Regel deckelt die HARTEN
/// Tage je Erfahrungsstufe und fuellt die uebrigen Tage mit "Aktive Erholung" - derselben Konvention, die der
/// 7-Tage-Katalogplan (`push_pull_legs_7x`, Tag 7) schon verwendet.
///
/// Die Regel lebt in Core und ist EINE Funktion fuer Onboarding-Empfehlung UND Plan-Builder (`WeeklyLoadPolicy.shape`),
/// damit "Anpassen" im Onboarding exakt denselben Plan zeigt wie die Empfehlung.
public enum ActiveRecoveryDay {
    /// Derselbe Schluessel wie Tag 7 von `push_pull_legs_7x` - eine Bezeichnung, eine Uebersetzung.
    public static let localizationKey = "plan.day.activeRecovery7x"
    public static let name = "Aktive Erholung"
    /// Erklaert dem Nutzer im Builder-Ergebnis, warum die Woche erholsame Tage enthaelt (Generator-`explanationKey`).
    public static let explanationKey = "planBuilder.result.explanation.recovery"

    public static func isRecoveryDay(_ spec: DaySpec) -> Bool {
        spec.type == .custom && spec.localizationKey == localizationKey
    }

    /// Leichte Koerpergewichts-Einheit: dieselben drei Uebungen wie Tag 7 von `push_pull_legs_7x`. Alle drei sind
    /// `.beginner` ohne eigenes Baseline-Band und ohne Equipment-Anforderung - sie sind fuer JEDE Baseline und jedes
    /// Equipment ausfuehrbar, ein "sehr niedrig"-Start-Check leert den Tag also nie. Zwei Saetze mit grosser
    /// Reserve (RIR 4): keine zweite Belastungsspitze, nur Durchblutung und Bewegung.
    public static func spec(sequenceIndex: Int) -> DaySpec {
        DaySpec(
            name: name, localizationKey: localizationKey, type: .custom, sequenceIndex: sequenceIndex,
            exercises: [
                ExerciseSpec(name: "Kniebeuge (BW)", sets: 2, repsMin: 15, repsMax: 20, restSeconds: 60, targetRir: 4),
                ExerciseSpec(name: "Ausfallschritte (BW)", sets: 2, repsMin: 10, repsMax: 12, restSeconds: 60, targetRir: 4),
                ExerciseSpec(name: "Glute Bridge (BW)", sets: 2, repsMin: 15, repsMax: 20, restSeconds: 60, targetRir: 4)
            ]
        )
    }

    /// Ein Platz in der Woche: der n-te harte Tag (0-basiert, in der vom Generator gewaehlten Reihenfolge) oder ein
    /// Erholungstag.
    public enum Slot: Equatable, Sendable {
        case training(Int)
        case recovery
    }

    /// Verteilt `recoveryDays` Erholungstage gleichmaessig ZWISCHEN die harten Tage (kleinste und groesste Gruppe
    /// harter Tage unterscheiden sich um hoechstens einen; Erholung nie am Wochenanfang). Ohne Erholungstage bleibt die
    /// Reihenfolge exakt die bisherige.
    public static func layout(trainingDays: Int, recoveryDays: Int) -> [Slot] {
        guard trainingDays > 0 else { return [] }
        guard recoveryDays > 0 else { return (0..<trainingDays).map(Slot.training) }
        let separators = min(recoveryDays, trainingDays - 1)
        let blocks = separators + 1
        let base = trainingDays / blocks
        let larger = trainingDays % blocks
        var slots: [Slot] = []
        var next = 0
        for block in 0..<blocks {
            for _ in 0..<(base + (block < larger ? 1 : 0)) {
                slots.append(.training(next))
                next += 1
            }
            if block < separators { slots.append(.recovery) }
        }
        // Mehr Erholungstage als Trennstellen (nur bei weniger harten Tagen als Bloecken moeglich): ans Ende.
        slots.append(contentsOf: Array(repeating: .recovery, count: recoveryDays - separators))
        return slots
    }
}

public enum WeeklyLoadPolicy {

    /// Hoechstzahl HARTER Tage je Woche. Anfaenger und Wiedereinsteiger vertragen vier Einheiten gut, mehr ist fuer sie
    /// nicht mehr Fortschritt, sondern Ueberlastung (der Wiedereinsteiger-Dosierung `ReturnerDosing` ginge sonst die
    /// Erholungszeit verloren); Erfahrene bis sechs - wie `push_pull_legs`, der 7-Tage-Plan fuellt den siebten Tag mit
    /// Erholung. `nil` (Track unbekannt) gilt wie bisher als erfahren.
    public static func maxTrainingDays(track: ExperienceTrack?) -> Int {
        switch track {
        case .starter, .returner: return 4
        case .experienced, nil: return 6
        }
    }

    public struct Shape: Equatable, Sendable {
        public let selections: [PlanGeneratorTypeSelection]
        /// `nil`, wenn alle verfuegbaren Tage harte Tage sind.
        public let activeRecoveryDays: Int?
    }

    /// Dieselben Eingaben wie `GoalDrivenPlanSelectionBuilder.makeSelections` plus der Track: die harten Tage werden
    /// gedeckelt, der Rest der verfuegbaren Tage wird zu Erholungstagen.
    public static func shape(
        goal: TrainingGoal,
        enduranceModality: EnduranceModality?,
        totalDaysPerWeek: Int,
        sessionDurationMinutes: Int,
        experience: DifficultyLevel,
        equipmentPreferences: Set<Equipment>,
        track: ExperienceTrack?
    ) -> Shape {
        let training = min(totalDaysPerWeek, maxTrainingDays(track: track))
        let recovery = max(totalDaysPerWeek - training, 0)
        let selections = GoalDrivenPlanSelectionBuilder.makeSelections(
            goal: goal, enduranceModality: enduranceModality, totalDaysPerWeek: training,
            sessionDurationMinutes: sessionDurationMinutes, experience: experience,
            equipmentPreferences: equipmentPreferences
        )
        return Shape(selections: selections, activeRecoveryDays: recovery > 0 ? recovery : nil)
    }
}
