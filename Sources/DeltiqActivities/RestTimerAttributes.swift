#if os(iOS)
import Foundation
import ActivityKit

/// Live Activity attributes for the rest timer AND, seit der Session-weiten
/// Activity (siehe `RestTimerActivityController.beginSession`), fuer die
/// gesamte Kraft-Trainingseinheit: `phase` unterscheidet, ob gerade Saetze
/// geloggt werden oder eine Pause laeuft.
///
/// `exerciseName` ist jetzt Teil von `ContentState` (nicht mehr statisch) -
/// die Activity ueberlebt jetzt Uebungswechsel (sie laeuft die ganze Session
/// ueber), der Name muss also mitwandern koennen.
///
/// Das Widget-Extension-Target importiert diesen Typ aus
/// `DeltiqActivities` und rendert ihn via `ActivityConfiguration(for:)`.
public struct RestTimerAttributes: ActivityAttributes {

    public enum Phase: String, Codable, Hashable {
        /// Saetze werden geloggt, kein Pausen-Countdown aktiv. `endDate`/
        /// `originalSeconds` sind in dieser Phase irrelevant (Platzhalter) -
        /// das Widget zeigt stattdessen eine Count-up-Anzeige ab
        /// `RestTimerAttributes.workoutStartDate`.
        case logging
        /// Bestehendes Verhalten: Countdown bis `endDate`.
        case resting
    }

    /// Dynamic part — wird via `activity.update(content:)` aktualisiert,
    /// ohne dass die Activity selber gestoppt + neu requestet werden muss.
    /// `endDate` laesst das Widget den Timer per `Text(timerInterval:)`
    /// selbststaendig herunterzaehlen — die App muss nicht jede Sekunde
    /// pushen.
    ///
    /// **`prMessage`** ist die Post-Finish-Celebration: wenn der User ein
    /// Workout mit mindestens einem PR beendet, pushen wir einen finalen
    /// State mit diesem Feld gesetzt — die Trophy-Headline ersetzt die
    /// Timer-Surface in Lock-Screen + Dynamic Island. Die Activity dismisst
    /// sich ~8s spaeter via `.after(...)`-Policy.
    public struct ContentState: Codable, Hashable {
        public let phase: Phase
        public let exerciseName: String
        public let endDate: Date
        public let originalSeconds: Int
        public let setNumber: Int
        public let totalSets: Int
        public let isFinished: Bool
        public let prMessage: String?
        /// Fertig uebersetzte Anzeige-Texte — das Widget-
        /// Target hat keinen String-Katalog (siehe `RestTimerLiveTexts`).
        public let texts: RestTimerLiveTexts

        public init(
            phase: Phase = .resting,
            exerciseName: String,
            endDate: Date,
            originalSeconds: Int,
            setNumber: Int = 1,
            totalSets: Int = 1,
            isFinished: Bool = false,
            prMessage: String? = nil,
            texts: RestTimerLiveTexts
        ) {
            self.phase = phase
            self.exerciseName = exerciseName
            self.endDate = endDate
            self.originalSeconds = originalSeconds
            self.setNumber = setNumber
            self.totalSets = totalSets
            self.isFinished = isFinished
            self.prMessage = prMessage
            self.texts = texts
        }
    }

    /// Wiedererkennung derselben laufenden Session ueber einen View-Rebuild
    /// hinweg ("Fortsetzen" baut `ActiveWorkoutView` neu auf und ruft
    /// `.onAppear` erneut) - analog `TimedWorkoutAttributes.sessionKey`.
    /// Erwartet `WorkoutSession.backgroundSessionKey` (stabil ab Session-
    /// Start, anders als `persistentModelID`).
    public let sessionKey: String
    /// Anker fuer die Count-up-Anzeige in der Logging-Phase - derselbe Wert
    /// wie `ActiveWorkoutView.formattedDuration(at:)` nutzt (`session.startTime`).
    public let workoutStartDate: Date

    public init(sessionKey: String, workoutStartDate: Date) {
        self.sessionKey = sessionKey
        self.workoutStartDate = workoutStartDate
    }
}
#endif
