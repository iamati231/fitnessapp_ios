#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import SwiftUI
import SwiftData
import DeltiqCore
import DeltiqData
import DeltiqHealth

/// Liegt unsichtbar hinter einem Screen: liest Schritte aus Apple Health und
/// die geloggten Trainings und meldet den Vorschlag fürs Aktivitätslevel.
/// Fragt nie nach Zugriff; ohne Freigabe zählen nur die Trainings.
struct ActivitySuggestionLoader: View {
    @Binding var suggestion: ActivitySuggestion?

    @Environment(HealthKitController.self) private var healthKit: HealthKitController?

    @Query(filter: #Predicate<WorkoutSession> { $0.isCompleted == true && $0.isRestDay == false })
    private var sessions: [WorkoutSession]

    @State private var dailySteps: [Double] = []

    private var current: ActivitySuggestion? {
        ActivitySuggestion.from(
            dailySteps: dailySteps,
            trainingDates: sessions.map(\.startTime),
            now: Date(),
            calendar: .current
        )
    }

    var body: some View {
        Color.clear
            .task {
                dailySteps = await healthKit?.dailyStepCounts(lastDays: ActivitySuggestion.windowDays) ?? []
            }
            .onChange(of: current, initial: true) { _, new in
                suggestion = new
            }
    }
}

extension ActivitySuggestion {
    /// Worauf der Vorschlag beruht und welches Level er nennt.
    var localizedHint: String {
        let name = String(localized: level.localizedName)
        let steps = averageSteps.map { String(Int($0)) }
        let days = trainingDaysPerWeek.map { $0.truncated(to: 2).formattedTwoDecimals }
        if let steps, let days {
            return String(format: String(localized: "calc.tdee.activity.suggestion.both", bundle: .module), steps, days, name)
        }
        if let steps {
            return String(format: String(localized: "calc.tdee.activity.suggestion.steps", bundle: .module), steps, name)
        }
        return String(format: String(localized: "calc.tdee.activity.suggestion.trainings", bundle: .module), days ?? "", name)
    }
}
#endif
