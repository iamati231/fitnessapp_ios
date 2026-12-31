#if canImport(SwiftUI)
import Foundation
import DeltiqCore

/// The record notification and the Live Activity line in the app's language (Review TR3-09).
extension PRCelebration.Texts {
    static var localized: PRCelebration.Texts {
        PRCelebration.Texts(
            titles: Dictionary(uniqueKeysWithValues: PersonalRecord.Kind.allCases.map { ($0, title(for: $0)) }),
            previous: String(localized: "pr.previousShort", bundle: .module),
            estimated: String(localized: "pr.celebration.estimated", bundle: .module),
            reps: String(localized: "unit.reps.short", bundle: .module),
            seconds: String(localized: "unit.seconds.short", bundle: .module),
            rounds: String(localized: "unit.rounds.short", bundle: .module),
            volume: String(localized: "pr.volume", bundle: .module),
            oneMore: String(localized: "pr.celebration.moreOne", bundle: .module),
            severalMoreFormat: String(localized: "pr.celebration.moreOther", bundle: .module),
            locale: .current
        )
    }

    private static func title(for kind: PersonalRecord.Kind) -> String {
        switch kind {
        case .estimated1RM:    String(localized: "pr.celebration.title.estimated1RM", bundle: .module)
        case .heaviestWeight:  String(localized: "pr.celebration.title.heaviestWeight", bundle: .module)
        case .bestSet:         String(localized: "pr.celebration.title.bestSet", bundle: .module)
        case .maxReps:         String(localized: "pr.celebration.title.maxReps", bundle: .module)
        case .maxHoldSeconds:  String(localized: "pr.celebration.title.maxHoldSeconds", bundle: .module)
        case .longestDistance: String(localized: "pr.celebration.title.longestDistance", bundle: .module)
        case .fastestPace:     String(localized: "pr.celebration.title.fastestPace", bundle: .module)
        case .mostRounds:      String(localized: "pr.celebration.title.mostRounds", bundle: .module)
        case .fastestTime:     String(localized: "pr.celebration.title.fastestTime", bundle: .module)
        }
    }
}
#endif
