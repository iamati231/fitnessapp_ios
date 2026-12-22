import Foundation

/// Ordnet jede MuscleGroup einer anatomischen Region zu.
/// KEIN default: ein neuer MuscleGroup-Fall muss hier bewusst zugeordnet werden.
public enum MuscleRegion: String, Sendable, CaseIterable {
    case lower    // quads, hamstrings, glutes, calves
    case upper    // chest, back, shoulders, biceps, triceps
    case neutral  // core

    public init(_ muscle: MuscleGroup) {
        switch muscle {
        case .quads, .hamstrings, .glutes, .calves,
             .adductors, .abductors:
            self = .lower
        case .chest, .back, .shoulders, .biceps, .triceps:
            self = .upper
        case .core:
            self = .neutral
        }
    }
}

/// Anteil direkter Kraftsaetze je Region an einer Woche (Vorlage oder erzeugter Plan).
/// Cardio, Aufwaermen und Erholungstage werden wie in PlanMuscleVolume herausgefiltert.
public struct PlanRegionShare: Sendable, Equatable {
    public let directSets: [MuscleRegion: Int]

    public init(days: [DaySpec]) {
        let volume = PlanMuscleVolume(days: days)
        var sets: [MuscleRegion: Int] = [:]
        for muscle in MuscleGroup.allCases {
            let count = volume.direct(muscle)
            if count > 0 {
                sets[MuscleRegion(muscle), default: 0] += count
            }
        }
        self.directSets = sets
    }

    public var totalDirectSets: Int {
        directSets.values.reduce(0, +)
    }

    /// Anteil der Region an allen direkten Saetzen. 0.0, wenn keine Saetze vorhanden.
    public func share(of region: MuscleRegion) -> Double {
        let total = totalDirectSets
        guard total > 0 else { return 0.0 }
        return Double(directSets[region] ?? 0) / Double(total)
    }
}
