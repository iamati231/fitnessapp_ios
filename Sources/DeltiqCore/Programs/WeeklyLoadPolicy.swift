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

    /// Leichte Koerpergewichts-Einheit, Beine oder Oberkoerper und Rumpf im Wechsel (Review GE1-10: vier gleiche Tage mit
    /// Kniebeugen und Ausfallschritten). `variant` zaehlt die Erholungstage der Woche (0 = Beine, wie Tag 7 von
    /// `push_pull_legs_7x`). `complaints` (im Start-Check gemeldet) laesst die Ausfallschritte weg. Alle Uebungen sind
    /// `.beginner` ohne eigenes Baseline-Band und ohne Equipment-Anforderung - sie sind fuer JEDE Baseline und jedes
    /// Equipment ausfuehrbar, ein "sehr niedrig"-Start-Check leert den Tag also nie. Zwei Saetze mit grosser Reserve
    /// (RIR 4): keine zweite Belastungsspitze, nur Durchblutung und Bewegung.
    public static func spec(sequenceIndex: Int, variant: Int = 0, complaints: Bool = false) -> DaySpec {
        func gentle(_ name: String, _ repsMin: Int, _ repsMax: Int) -> ExerciseSpec {
            ExerciseSpec(name: name, sets: 2, repsMin: repsMin, repsMax: repsMax, restSeconds: 60, targetRir: 4)
        }
        let legs = [gentle("Bodyweight Squat", 15, 20)]
            + (complaints ? [] : [gentle("Bodyweight Lunges", 10, 12)])
            + [gentle("Glute Bridge", 15, 20)]
        let upper = [gentle("Wall Push-Up", 12, 15), gentle("Scapula Push-Up", 10, 12), gentle("Reverse Crunch", 10, 12)]
        return DaySpec(
            name: name, localizationKey: localizationKey, type: .custom, sequenceIndex: sequenceIndex,
            exercises: variant % 2 == 0 ? legs : upper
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

    /// Empfohlene Zahl HARTER Tage (Kraft- bzw. Ausdauer-Einheiten) je Woche. KONSERVATIVE PRODUKTREGEL, keine universelle
    /// wissenschaftliche Obergrenze (Begruendung und Grenzen der Quellen: `docs/TRAININGSPLANUNG_EVIDENZ.md`): Fortschritt
    /// ist ab etwa zwei Krafteinheiten je Woche belegt (ACSM 2026, Currier et al. 2026; WHO: Muskelkraeftigung an mindestens
    /// zwei Tagen) - Einsteiger und Wiedereinsteiger starten bewusst mit drei, damit Gewoehnung, Technik und die
    /// Wiedereinstiegs-Dosierung (`ReturnerDosing`) Erholungszeit behalten. Erfahrene: keine Regel unter sechs; ihre Last
    /// begrenzt das Wochenvolumen je Muskel, nicht die Tageszahl. `nil` (Track unbekannt) gilt wie bisher als erfahren.
    public static func recommendedTrainingDays(track: ExperienceTrack?) -> Int {
        switch track {
        case .starter, .returner: return 3
        case .experienced, nil: return 6
        }
    }

    /// Weiche Obergrenze der EFFEKTIVEN Wochensaetze je Muskelgruppe (direkte Saetze + halbe indirekte, siehe
    /// `PlanMuscleVolume.effectiveSets`) fuer ERZEUGTE Plaene. KONSERVATIVE PRODUKTREGEL, keine gemessene Grenze: die
    /// Dosis-Wirkungs-Literatur (Pelland et al. 2026; ACSM 2026) beschreibt abnehmenden Zusatznutzen bei steigendem
    /// Wochenvolumen, keine feste Schwelle - Zahlen und Grenzen: `docs/TRAININGSPLANUNG_EVIDENZ.md`. Zweck: mehr freie
    /// Tage duerfen nicht automatisch mehr Saetze je Muskel heissen (der Generator wiederholte dieselbe Tagesdosis je Tag und
    /// kam bei sechs Tagen auf bis zu 28,5 effektive Saetze; kuratierte 5-/6-Tage-Vorlagen fuer Erfahrene liegen mit bis zu 34
    /// noch darueber und werden nur gemessen). Einsteiger und Wiedereinsteiger liegen bewusst darunter;
    /// wer eine sanfte erste Woche wuenscht, bekommt wie ein Wiedereinsteiger die niedrigere Obergrenze
    /// (`ReturnerDosing.applies` - der Generator ruft diese Funktion mit `.returner`).
    public static func weeklyEffectiveSetCeiling(track: ExperienceTrack?) -> Double {
        switch track {
        case .starter: return 16
        case .returner: return 12
        case .experienced, nil: return 20
        }
    }

    /// Hoechstzahl harter Tage, die der Nutzer nach ausdruecklicher Bestaetigung waehlen darf (vier Einheiten sind bei
    /// passender Dosierung sinnvoll; sieben harte Einheiten sind nie Standard - der siebte Tag ist Erholung, wie bei
    /// `push_pull_legs_7x`).
    public static func maxTrainingDays(track: ExperienceTrack?) -> Int {
        switch track {
        case .starter, .returner: return 4
        case .experienced, nil: return 6
        }
    }

    /// Die harten Tage, die der Plan bekommt: `available` freie Tage heissen nicht `available` harte Einheiten.
    public static func trainingDays(available: Int, track: ExperienceTrack?, useMaximum: Bool = false) -> Int {
        min(available, useMaximum ? maxTrainingDays(track: track) : recommendedTrainingDays(track: track))
    }

    /// Weniger harte Tage als freie Tage: die UI erklaert das und laesst es bestaetigen (Nutzer waehlt Empfehlung oder -
    /// falls erlaubt - die Hoechstzahl). Gleiche Zahlen = keine Abweichung = nichts zu bestaetigen.
    public struct Deviation: Equatable, Sendable {
        public let availableDays: Int
        public let recommendedTrainingDays: Int
        public let maximumTrainingDays: Int
        /// Erholungs-/Leichttage bei der Empfehlung.
        public var lightDays: Int { availableDays - recommendedTrainingDays }
        /// Hoechstzahl harter Tage MIT Bestaetigung (kleiner oder gleich den freien Tagen).
        public var maximumChoice: Int { min(availableDays, maximumTrainingDays) }
        /// Gibt es neben der Empfehlung eine bewusst waehlbare Alternative?
        public var canRaise: Bool { maximumChoice > recommendedTrainingDays }
    }

    public static func deviation(available: Int, track: ExperienceTrack?) -> Deviation? {
        let recommended = recommendedTrainingDays(track: track)
        guard available > recommended else { return nil }
        return Deviation(
            availableDays: available, recommendedTrainingDays: recommended, maximumTrainingDays: maxTrainingDays(track: track)
        )
    }

    public struct Shape: Equatable, Sendable {
        public let selections: [PlanGeneratorTypeSelection]
        /// `nil`, wenn alle verfuegbaren Tage harte Tage sind.
        public let activeRecoveryDays: Int?
    }

    /// Dieselben Eingaben wie `GoalDrivenPlanSelectionBuilder.makeSelections` plus der Track: die harten Tage richten sich
    /// nach der Empfehlung (oder - bestaetigt - der Hoechstzahl), der Rest der verfuegbaren Tage wird zu Erholungstagen.
    public static func shape(
        goal: TrainingGoal,
        enduranceModality: EnduranceModality?,
        totalDaysPerWeek: Int,
        sessionDurationMinutes: Int,
        experience: DifficultyLevel,
        equipmentPreferences: Set<Equipment>,
        track: ExperienceTrack?,
        useMaximumTrainingDays: Bool = false
    ) -> Shape {
        let training = trainingDays(available: totalDaysPerWeek, track: track, useMaximum: useMaximumTrainingDays)
        let recovery = max(totalDaysPerWeek - training, 0)
        let selections = GoalDrivenPlanSelectionBuilder.makeSelections(
            goal: goal, enduranceModality: enduranceModality, totalDaysPerWeek: training,
            sessionDurationMinutes: sessionDurationMinutes, experience: experience,
            equipmentPreferences: equipmentPreferences
        )
        return Shape(selections: selections, activeRecoveryDays: recovery > 0 ? recovery : nil)
    }
}
