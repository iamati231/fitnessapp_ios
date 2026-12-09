import Foundation

/// Review PR #317 (P1 "Muskelabdeckung"): wie stark ein Plan einen Muskel belastet.
public enum PlanMuscleLoad: String, Sendable, Hashable {
    /// Der Muskel ist Primaermuskel einer Kraftuebung des Plans.
    case direct
    /// Nur Sekundaermuskel einer MEHRGELENKIGEN Kraftuebung (Kniebeuge -> Beinbeuger, Kreuzheben ->
    /// Gesaess): echte, aber nicht gezielte Last - nie vollwertiges direktes Volumen.
    case indirect
    /// Weder noch.
    case missing
}

/// EINE Abdeckungslogik fuer `PlanGenerator.ensureWeeklyMuscleCoverage` und `PlanQualityAnalyzer`
/// (Builder- wie Vorlagen-Pfad). Die indirekte Last kommt aus dem bestehenden
/// `ExerciseSecondaryMuscles` (ohne den Primaermuskel der Uebung, siehe `filtered`).
///
/// Als Kraftreiz zaehlt nur eine Arbeitsuebung: Cardio, Dehnung und reine Konditionierung (Burpees,
/// Seilspringen ...) belasten zwar, sind aber keine Krafttrainings-Abdeckung; Aufwaerm-/Ausklang-
/// Eintraege filtert der Aufrufer (Rolle) bereits vorher heraus.
public struct PlanMuscleCoverage: Sendable, Equatable {
    /// Die sieben Hauptgruppen, die eine Trainingswoche abdecken soll (Arme/Waden laufen als
    /// Beilaufarbeit mit, siehe `PlanGenerator.ensureWeeklyMuscleCoverage`).
    public static let majorMuscles: [MuscleGroup] = [.chest, .back, .shoulders, .quads, .hamstrings, .glutes, .core]

    public let direct: Set<MuscleGroup>
    /// Nur Muskeln OHNE direkte Last.
    public let indirect: Set<MuscleGroup>

    /// `templates`: die Arbeitsuebungen des Plans (Katalogeintraege); Nicht-Kraftreize werden hier ignoriert.
    public init(templates: [ExerciseTemplateSpec]) {
        var direct = Set<MuscleGroup>()
        var indirect = Set<MuscleGroup>()
        for template in templates where Self.isStrengthStimulus(template) {
            direct.insert(template.primaryMuscle)
            guard template.planPattern.isMultiJoint else { continue }
            indirect.formUnion(ExerciseSecondaryMuscles.filtered(
                for: ExerciseMediaProvider.normalizedKey(for: template.name), excluding: template.primaryMuscle
            ))
        }
        self.direct = direct
        self.indirect = indirect.subtracting(direct)
    }

    /// Kraftreiz = keine Cardio-Uebung, keine Dehnung, keine Konditionierung.
    public static func isStrengthStimulus(_ template: ExerciseTemplateSpec) -> Bool {
        !template.isCardio && template.planPattern.isStrengthStimulus
    }

    public func load(of muscle: MuscleGroup) -> PlanMuscleLoad {
        if direct.contains(muscle) { return .direct }
        return indirect.contains(muscle) ? .indirect : .missing
    }

    /// Reicht die Last fuer dieses Ziel? Direkte immer; indirekte nur fuer Muskeln, die das Ziel nicht
    /// ausdruecklich direkt verlangt (`TrainingGoal.directlyRequiredMuscles`).
    public func isSatisfied(_ muscle: MuscleGroup, goal: TrainingGoal) -> Bool {
        switch load(of: muscle) {
        case .direct: return true
        case .indirect: return !goal.directlyRequiredMuscles.contains(muscle)
        case .missing: return false
        }
    }
}

public extension TrainingGoal {
    /// Hauptmuskelgruppen, die dieses Ziel DIREKT trainiert sehen will; die uebrigen der sieben duerfen
    /// ueber relevante indirekte Last gedeckt sein. Der Generator strebt fuer JEDES Ziel direkte Last
    /// aller sieben an - diese Tabelle sagt dem Analyzer, was ein Plan mindestens leisten muss, wenn
    /// Zeit, Pool oder eine kuratierte Vorlage nicht mehr hergeben:
    /// - Muskelaufbau: alles ausser Core (Core wird von jeder schweren Grundubung mittrainiert).
    /// - Kraft: die Grundlift-Muskeln; Beinbeuger/Gesaess/Core kommen ueber Kniebeuge und Kreuzheben.
    /// - Abnehmen: grosse Muskelketten fuer den Muskelerhalt im Defizit.
    /// - Funktional/Hybrid: die fuenf grossen Gruppen; Gesaess/Core laufen mit.
    /// - Ausdauer: Beine, Gesaess, Ruecken und Core (Laufoekonomie, Rumpfstabilitaet); Druckmuskeln
    ///   duerfen indirekt bleiben.
    var directlyRequiredMuscles: Set<MuscleGroup> {
        switch self {
        case .hypertrophy: return [.chest, .back, .shoulders, .quads, .hamstrings, .glutes]
        case .strength: return [.chest, .back, .shoulders, .quads]
        case .weightLoss: return [.chest, .back, .quads, .hamstrings]
        case .functional, .hybrid: return [.chest, .back, .shoulders, .quads, .hamstrings]
        case .endurance: return [.quads, .hamstrings, .glutes, .back, .core]
        }
    }

    /// Grundmuster, die ein Plan fuer dieses Ziel abdecken soll. Ausdauerplaene brauchen kein
    /// vertikales Ziehen/Druecken und kein horizontales Druecken; der Generator deckt trotzdem alle sechs ab.
    var requiredPatterns: [PlanMovementPattern] {
        switch self {
        case .endurance: return [.horizontalPull, .hipDominant, .kneeDominant]
        default: return PlanMovementPattern.fundamentals
        }
    }

    /// Verordnungs-Korridor GENERIERTER Wiederholungs-Arbeitssaetze je Ziel (Kraft: schwer und lang
    /// pausiert; Ausdauer: leicht, viele Wiederholungen, kurze Pausen ...). Ein Korridor statt der
    /// Einzelwerte aus `PlanGenerator.strengthVolume`, weil das Volumen mit Erfahrungsstufe und
    /// Wiedereinstieg (-1 Satz, +1 RIR) variiert; er faengt ein falsch verdrahtetes Ziel ab, etwa einen
    /// Kraftplan mit 15er-Saetzen. `nil` = im Korridor, sonst der Grund.
    func prescriptionProblem(repsMax: Int, restSeconds: Int, targetRir: Float) -> String? {
        let corridor: (reps: ClosedRange<Int>, rest: ClosedRange<Int>, rir: ClosedRange<Float>)
        switch self {
        case .strength: corridor = (5...8, 105...180, 0...2)
        case .hypertrophy, .functional, .hybrid: corridor = (8...12, 60...120, 1...3)
        case .weightLoss: corridor = (12...16, 30...90, 2...4)
        case .endurance: corridor = (16...22, 30...75, 3...4)
        }
        if !corridor.reps.contains(repsMax) {
            return "Wdh. bis \(repsMax) ausserhalb \(corridor.reps.lowerBound)-\(corridor.reps.upperBound)"
        }
        if !corridor.rest.contains(restSeconds) {
            return "Pause \(restSeconds)s ausserhalb \(corridor.rest.lowerBound)-\(corridor.rest.upperBound)s"
        }
        if !corridor.rir.contains(targetRir) {
            return "RIR \(targetRir) ausserhalb \(corridor.rir.lowerBound)-\(corridor.rir.upperBound)"
        }
        return nil
    }
}
