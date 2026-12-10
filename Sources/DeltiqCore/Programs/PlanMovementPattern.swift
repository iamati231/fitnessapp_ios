import Foundation

/// Phase 3 (Issue #310, "Fachliche Trainingsqualitaet"): grobe Bewegungsmuster-
/// Einordnung jeder Katalog-Uebung fuer `PlanGenerator` und `PlanQualityAnalyzer`.
///
/// Der Katalog (`ExerciseTemplateSpec`) kennt nur die primaere Muskelgruppe und
/// fuer 37 Rueckenuebungen ein `MovementPattern`. Fuer die Plan-Qualitaet
/// ("horizontales/vertikales Druecken und Ziehen", "knie-/huefdominant",
/// "mehrgelenkig") reicht das nicht - und es fehlte jede Unterscheidung
/// zwischen echten Arbeitssaetzen und Dehnungen bzw. Konditionierungsdrills,
/// die der Generator vorher als "Beinbeuger"/"Core" waehlen konnte.
///
/// shortcut: Klassifikation ueber primaere Muskelgruppe + Namensstichworte (der
/// Katalog ist ausschliesslich deutsch/englisch benannt und ohne Pattern-Feld),
/// upgrade auf ein explizites Katalogfeld, sobald weitere Annotationen anfallen.
/// `PlanQualityTests` pinnt die Einordnung repraesentativer Katalognamen, stellt
/// sicher, dass jedes Grundmuster im Katalog vorkommt und dass nur Namen mit
/// "Dehnung" als `.stretch` gelten (also nie ein Arbeitssatz in einem Kraftplan).
public enum PlanMovementPattern: String, Sendable, CaseIterable, Hashable {
    case horizontalPush
    case verticalPush
    case horizontalPull
    case verticalPull
    /// Kniebeugen, Ausfallschritte, Beinpresse, Step-Ups ... (Quadrizeps-dominant).
    case kneeDominant
    /// Kreuzheben-/Hueftstreck-Varianten, Hip Thrust, Swing (Gesaess/Beinbeuger-dominant).
    case hipDominant
    case core
    case carry
    /// Olympische/ballistische Formen (Clean, Snatch, Jerk) - mehrgelenkig, aber
    /// kein Grundmuster, das der Generator erzwingt.
    case power
    /// Einzelgelenk-/Zubehoeruebung (Curls, Seitheben, Wadenheben, Beinstrecker ...).
    case isolation
    /// Ganzkoerper-Konditionierung (Burpees, Seilspringen, Hampelmann ...) - kein
    /// Krafttraining, nur als Notnagel fuer Pools ohne echte Alternative.
    case conditioning
    /// Dehnung/Mobility - nie ein Arbeitssatz in einem Kraftplan.
    case stretch

    /// Die sechs Grundmuster, die eine Trainingswoche abdecken soll, sofern der
    /// Equipment-Pool sie hergibt. Reihenfolge = Prioritaet bei knapper Zeit.
    public static let fundamentals: [PlanMovementPattern] = [
        .horizontalPull, .verticalPull, .verticalPush, .horizontalPush, .hipDominant, .kneeDominant
    ]

    public var isFundamental: Bool { Self.fundamentals.contains(self) }

    /// "Mehrgelenkig" im Sinne von Issue #310: alle Grundmuster plus Power/Carry.
    public var isMultiJoint: Bool { isFundamental || self == .power || self == .carry }

    /// `false` fuer Dehnungen und Konditionierungsdrills.
    public var isStrengthStimulus: Bool { self != .stretch && self != .conditioning }

    /// Exakte Katalognamen, die Ganzkoerper-Konditionierung sind, aber im Katalog
    /// unter einer Muskelgruppe (meist `.core`) stehen.
    private static let conditioningNames: Set<String> = [
        "Burpees", "Dumbbell Burpee", "Jump Rope", "Cross Trainer (Cycling)", "Stationary Bike (Easy)",
        "Bear Crawl", "Skater Hops", "Star Jump", "High Knee Against Wall", "Mountain Climbers",
        "Medicine Ball Slam", "Battle Ropes"
    ]

    public static func classify(_ spec: ExerciseTemplateSpec) -> PlanMovementPattern {
        let name = spec.name.lowercased()
        func has(_ keywords: [String]) -> Bool { keywords.contains { name.contains($0) } }

        // "Cable Lat Stretch" ist ein Kabel-Zug mit geraden Armen, keine Dehnung.
        if name.contains("stretch") && name != "cable lat stretch" { return .stretch }
        if conditioningNames.contains(spec.name) { return .conditioning }
        if let annotated = spec.movementPattern {
            switch annotated {
            case .verticalPull:    return .verticalPull
            case .horizontalPull:  return .horizontalPull
            case .hipHinge:        return .hipDominant
            case .spinalExtension: return .isolation
            case .carry:           return .carry
            }
        }
        switch spec.primaryMuscle {
        case .chest:
            return has(["fly", "pec deck", "crossover", "cross-over"]) ? .isolation : .horizontalPush
        case .shoulders:
            if has(["clean", "snatch", "jerk"]) { return .power }
            if has(["overhead carry"]) { return .carry }
            if has(["lateral raise", "front raise", "reverse", "rear delt", "shrug", "upright"]) { return .isolation }
            return .verticalPush
        case .biceps, .calves:
            return .isolation
        case .triceps:
            return has(["bench press", "floor press", "diamond", "dip"]) ? .horizontalPush : .isolation
        case .quads:
            return has(["extension"]) ? .isolation : .kneeDominant
        case .hamstrings:
            return has(["curl"]) ? .isolation : .hipDominant
        case .glutes:
            return .hipDominant
        case .core:
            return .core
        case .back:
            // Rueckenuebungen sind im Katalog vollstaendig per `movementPattern`
            // annotiert (siehe oben); was unannotiert bleibt (Pullover, gerader-Arm-
            // Latzug) hat bewusst kein Zugmuster und zaehlt nicht als solches.
            return .isolation
        }
    }
}

extension ExerciseTemplateSpec {
    /// Siehe `PlanMovementPattern.classify`.
    public var planPattern: PlanMovementPattern { PlanMovementPattern.classify(self) }
}
