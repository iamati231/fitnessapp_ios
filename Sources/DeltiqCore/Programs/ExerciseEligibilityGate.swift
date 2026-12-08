import Foundation

/// PR-#316-Review Punkt 3 (Issue #314): Grund, warum eine Standardbibliotheks-
/// Uebung fuer NEUE Auswahl/Plan-Generierung (noch) nicht angeboten werden darf.
public enum ExerciseEligibilityReason: Sendable, Equatable {
    case deactivated
    case noGifMapping
    case gifFileNotBundled
    case equipmentUnmet
    case difficultyOutOfRange
}

public enum ExerciseEligibility: Sendable, Equatable {
    case eligible
    case ineligible(ExerciseEligibilityReason)

    public var isEligible: Bool {
        if case .eligible = self { return true }
        return false
    }
}

/// PR-#316-Review Punkt 3 (Issue #314): EINE gemeinsame Zulaessigkeitspruefung
/// fuer "darf diese Standardbibliotheks-Uebung fuer eine NEUE Trainingsplan-
/// Generierung/Uebungsauswahl angeboten werden" — ersetzt die bislang ueber
/// mehrere Call-Sites verstreute, teils unvollstaendige Filterlogik (z.B.
/// `ExerciseAlternativeFinder.findSubstitutes`/`findAccessibleAlternative`
/// pruefen heute schon Deaktivierung/Schwierigkeit/Equipment inline, aber nie
/// GIF-Verfuegbarkeit).
///
/// Bewusst NUR fuer den Standardbibliotheks-Pool bei NEUER Auswahl gedacht —
/// Custom-Uebungen und historische Trainingsdaten/bestehende Plaene bleiben
/// unberuehrt (Vorgabe woertlich).
///
/// Jede der 5 Bedingungen ist einzeln abschaltbar (Parameter `nil`), weil
/// nicht jeder Call-Site jede Dimension kennt (z.B. kennt eine reine Katalog-
/// Auflistung ohne Nutzerprofil kein Equipment) — `nil` heisst "diese
/// Dimension hier nicht einschraenken", NICHT "automatisch erfuellt".
public enum ExerciseEligibilityGate {
    /// - Parameters:
    ///   - equipmentProfile: `nil` prueft Equipment nicht. Ein `spec` ganz
    ///     ohne `equipmentRequirement` gilt als erfuellt (nichts zu pruefen) —
    ///     unabhaengig vom Profil.
    ///   - allowedDifficulties: vom Aufrufer bereits aus Ziel/Erfahrung/
    ///     Baseline-Band hergeleitete Menge (siehe
    ///     `ExerciseAlternativeFinder.baselineSubstitute`, `difficultiesAtOrBelow`)
    ///     — das Gate kennt `TrainingGoal`/`ExperienceTrack` bewusst nicht
    ///     selbst, um nicht zwei Herleitungswege zu haben. `nil` prueft nicht.
    ///   - gifFileName: Default = echtes `ExerciseMediaProvider`-Mapping.
    ///   - gifFileIsBundled: injizierter Check statt direktem Bundle-Zugriff —
    ///     DeltiqCore bleibt bundlefrei/Windows-testbar (siehe
    ///     `ExerciseTemplateSpec`-Doku), die physische Datei liegt im
    ///     DeltiqUI-Bundle (`ExerciseGifBundleResource`, das DeltiqCore nicht
    ///     importieren kann). shortcut: Default `{ _ in true }` heisst
    ///     "hier nicht geprueft" — Produktions-Call-Sites MUESSEN
    ///     `{ ExerciseGifBundleResource.url(forGifFileName: $0) != nil }`
    ///     injizieren, sonst bleibt Bedingung 3 unwirksam; bis dahin bleibt das
    ///     strikte Gate nicht produktiv (siehe `isStrictGateActive`).
    public static func evaluate(
        _ spec: ExerciseTemplateSpec,
        equipmentProfile: UserEquipmentProfile?,
        allowedDifficulties: Set<DifficultyLevel>?,
        gifFileName: (String) -> String? = { ExerciseMediaProvider.gifFileName(forExerciseName: $0) },
        gifFileIsBundled: (String) -> Bool = { _ in true }
    ) -> ExerciseEligibility {
        guard !spec.isDeactivated else { return .ineligible(.deactivated) }

        // Bedingungen 1/4/5 sind immer scharf (siehe isStrictGateActive), 2/3
        // vorerst inert -- sie muessen daher VOR dem GIF-Check stehen: sonst
        // liefert eine Uebung ohne GIF-Mapping fruehzeitig `.noGifMapping`
        // (von isEligible als "nicht strikt, also eligible" behandelt) und die
        // Schwierigkeits-/Equipment-Pruefung wird nie erreicht.
        if let profile = equipmentProfile, let requirement = spec.equipmentRequirement,
           !requirement.evaluate(against: profile).isSatisfied {
            return .ineligible(.equipmentUnmet)
        }

        if let allowed = allowedDifficulties, !allowed.contains(spec.difficultyLevel) {
            return .ineligible(.difficultyOutOfRange)
        }

        guard let file = gifFileName(spec.name) else { return .ineligible(.noGifMapping) }
        guard gifFileIsBundled(file) else { return .ineligible(.gifFileNotBundled) }

        return .eligible
    }

    /// PR-#316-Review Punkt 3 / Vorgabe woertlich ("Das strikte Gate erst
    /// produktiv aktivieren, wenn die Coverage-Tests erfolgreich sind"):
    /// zentraler Schalter fuer die GIF-Bedingungen (2+3) in Call-Sites, die
    /// schon vor den anderen 3 Bedingungen existierten und bislang nie auf GIF
    /// geprueft haben. `false` heisst: `evaluate` wird zwar schon ueberall
    /// aufgerufen (keine doppelte Filterlogik mehr), aber `.noGifMapping`/
    /// `.gifFileNotBundled` werden NICHT als Ausschlussgrund behandelt — bis
    /// `ExerciseEligibilityGateCoverageTests` fuer alle Call-Sites gruen sind
    /// und diese Konstante bewusst auf `true` gesetzt wird. Verhindert genau
    /// das vom Auftrag verbotene Szenario: ein Nutzer, dessen gesamte
    /// Trainingsdisziplin (z.B. Cardio) durch die neue GIF-Bedingung still
    /// leer wird, weil deren Katalogeintraege noch kein Mapping haben.
    public static let isStrictGateActive = false

    /// Wendet `evaluate` an, aber begrenzt auf die Bedingungen, die laut
    /// `isStrictGateActive` schon produktiv sind (1/4/5 immer; 2/3 nur wenn
    /// `isStrictGateActive`). Das ist die Funktion, die Call-Sites tatsaechlich
    /// aufrufen sollen, nicht `evaluate` direkt.
    public static func isEligible(
        _ spec: ExerciseTemplateSpec,
        equipmentProfile: UserEquipmentProfile?,
        allowedDifficulties: Set<DifficultyLevel>?,
        gifFileName: (String) -> String? = { ExerciseMediaProvider.gifFileName(forExerciseName: $0) },
        gifFileIsBundled: (String) -> Bool = { _ in true }
    ) -> Bool {
        switch evaluate(spec, equipmentProfile: equipmentProfile, allowedDifficulties: allowedDifficulties,
                         gifFileName: gifFileName, gifFileIsBundled: gifFileIsBundled) {
        case .eligible:
            return true
        case .ineligible(.noGifMapping), .ineligible(.gifFileNotBundled):
            return !isStrictGateActive
        case .ineligible:
            return false
        }
    }
}
