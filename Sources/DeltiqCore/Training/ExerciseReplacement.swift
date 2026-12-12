import Foundation

/// Austausch einer Uebung im laufenden Workout (`ActiveWorkoutView`, Geraet fehlt oder ist besetzt): wie weit der
/// Austausch reicht. Die drei Faelle entsprechen den drei Optionen im Austausch-Dialog.
public enum ExerciseReplacementScope: Sendable, Equatable {
    /// Nur diese Session: der Plan bleibt unveraendert, die naechste Session zeigt wieder das Original.
    case thisSessionOnly
    /// Dauerhaft im Plan: das Original wird archiviert (nie geloescht - seine Logs/PRs bleiben), der Ersatz tritt an
    /// seine Stelle.
    case permanentInPlan
    /// Wie `permanentInPlan`, zusaetzlich gilt dieses Geraet fuer die persoenliche Planung als nicht vorhanden
    /// (`UserEquipmentProfile` `.unavailable`): kuenftige Plaene und Ersatzvorschlaege verwenden es nicht mehr.
    case permanentAndExcludeEquipment(EquipmentItem)

    /// `true`, wenn der Plan (und nicht nur die laufende Session) geaendert wird.
    public var changesPlan: Bool { self != .thisSessionOnly }

    /// Das Geraet, das im persoenlichen Profil ausgeschlossen werden soll (nur Option 3).
    public var excludedEquipment: EquipmentItem? {
        if case .permanentAndExcludeEquipment(let item) = self { return item }
        return nil
    }
}

/// Reine Entscheidungshilfe fuer den Austausch-Dialog (kein SwiftData): welche Geraete der Nutzer als "nicht mehr
/// einplanen" melden kann und welche Ersatzuebungen dann noch in Frage kommen.
public enum ExerciseReplacementAdvisor {

    /// Geraete, die diese Uebung laut Katalog braucht (UND wie ODER) und die im Profil nicht schon `.unavailable` sind -
    /// nur diese kann der Nutzer sinnvoll als "fehlt/besetzt, nicht mehr einplanen" melden. Leer fuer Koerpergewichts-,
    /// nicht annotierte und unbekannte Uebungen: dort gibt es kein Geraet, das man ausschliessen koennte.
    public static func excludableItems(forExerciseNamed name: String, in profile: UserEquipmentProfile) -> [EquipmentItem] {
        guard let referenced = ExerciseLibraryData.byName[name]?.equipmentRequirement?.referencedItems else { return [] }
        return EquipmentItem.allCases.filter { referenced.contains($0) && profile.availability(for: $0) != .unavailable }
    }

    /// Ersatzkandidaten fuer `original`, gerankt wie im Plan-Builder (`ExerciseAlternativeFinder.alternatives`).
    /// `excluding` rechnet den Ausschluss (Option 3) schon in die Liste ein: der gewaehlte Ersatz braucht das gemeldete
    /// Geraet nie. Die Erfahrungsgrenze ist die Schwierigkeit des Originals - ein Ersatz ist nie schwerer als die
    /// Plan-Vorgabe, ohne dass dafuer ein Erfahrungs-Profil gebraucht wird. `siblings` = die uebrigen Uebungen des Tages
    /// (nie eine Uebung anbieten, die der Tag schon traegt). Leer fuer Cardio und Uebungen ausserhalb des Katalogs.
    public static func candidates(
        replacing original: ExerciseSpec,
        siblings: [ExerciseSpec],
        profile: UserEquipmentProfile,
        excluding excluded: EquipmentItem? = nil,
        baselineBands: BaselineBands? = nil,
        limit: Int = 8
    ) -> [ExerciseTemplateSpec] {
        guard let librarySpec = ExerciseLibraryData.byName[original.name] else { return [] }
        var effective = profile
        if let excluded { effective.availability[excluded] = .unavailable }
        return ExerciseAlternativeFinder.alternatives(
            for: original.name,
            equipmentPool: effective.legacyEquipmentPreferences,
            maxExperience: librarySpec.difficultyLevel,
            profile: effective,
            baselineBands: baselineBands,
            alongside: siblings,
            limit: limit
        )
    }
}

extension TrainingDayContentSnapshot.ExerciseEntry {
    /// Die Plan-Vorgabe dieses (eingefrorenen) Eintrags als `ExerciseSpec` - Grundlage fuer Ersatzkandidaten und die
    /// Dosierung des Ersatzes (`ExerciseAlternativeFinder.adjustedSpec`).
    public var planSpec: ExerciseSpec {
        ExerciseSpec(
            name: nameSnapshot, sets: sets, repsMin: repsMin, repsMax: repsMax, restSeconds: restSeconds,
            targetRir: targetRir, isCardio: isCardio, targetDistanceKm: targetDistanceKm,
            targetDurationMinutes: targetDurationMinutes, role: role, isTimeBased: isTimeBased
        )
    }
}
