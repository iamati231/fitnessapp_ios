import WidgetKit
import SwiftUI

/// Widget extension entry-point. Lists every Widget / LiveActivity that this
/// extension target ships. Adding a new Home-Screen widget = adding a line here.
@main
struct DeltiqWidgetsBundle: WidgetBundle {
    var body: some Widget {
        RestTimerLiveActivity()
        // Zeitformate (AMRAP/EMOM/Auf Zeit/Zirkel) im Hintergrund.
        TimedWorkoutLiveActivity()
        // DEL-216: Interaktives Wasser-Widget (Home Screen, systemSmall/Medium).
        WaterTrackerWidget()
        // P1: Makro-Fortschritts-Widget (Home Screen, systemSmall/Medium).
        MacroProgressWidget()
        // Future Home-Screen widgets ("Naechstes Training", "Letzte Messung")
        // slot in here.
    }
}
