import Foundation

/// Hybrid-Interference-Detection. Wenn der User in den letzten
/// 24 Stunden eine sehr harte Cardio-Einheit absolviert hat, ist sein
/// zentrales Nervensystem vorermuedet — schwere Lower-Body-Compounds am
/// nachsten Tag erhoehen das Verletzungsrisiko. Die App warnt dann.
///
/// Pure-Logik in Core, damit der Algorithmus 1:1 auf Windows-CI testbar
/// bleibt und View-Layer (ActiveWorkoutView) nur den Banner rendert.
public enum InterferenceDetector {

    /// Schwellen-Konfiguration. Kann spaeter via User-Override aus den
    /// Settings ueberschrieben werden; aktuell hardcoded.
    public static let lookbackHours: Double = 24
    public static let veryLongDurationMinutes: Int = 60
    public static let veryLongDistanceKm: Double = 10

    /// Lower-Body-Compound-Lifts, die der App in der heutigen Session ein
    /// Verletzungs-Risiko-Signal triggern. Match per `localizedCaseInsensitive
    /// Contains` auf den Uebungs-Namen — auch Varianten ("Front Squat",
    /// "Sumo Deadlift", "Romanian Deadlift") schlagen so an.
    public static let heavyLowerBodyKeywords: [String] = [
        "Squat",
        "Deadlift",
        "Hip Thrust",
        "Lunge",
        "Leg Press"
    ]

    /// Cardio-Anteil einer abgeschlossenen Einheit als Eingabe fuer `shouldWarn`
    /// (Review AN2-10). Bei einem Krafttraining mit ein paar Minuten Einlaufen
    /// zaehlen nur diese Minuten, nicht die ganze Einheit, und die Note gilt
    /// dann dem Training statt dem Cardio - sie zaehlt nur, wenn Cardio
    /// mindestens die halbe Einheit ausmacht. Ohne eingetragene Cardio-Zeit und
    /// ohne Saetze ist die Dauer der Einheit die Cardio-Dauer.
    public static func cardioLoad(
        feeling: Int?, sessionMinutes: Int, cardioSeconds: Int, hasStrengthSets: Bool, distanceKm: Double
    ) -> (feeling: Int?, durationMin: Int, distanceKm: Double) {
        let seconds = cardioSeconds > 0 ? cardioSeconds : (hasStrengthSets ? 0 : sessionMinutes * 60)
        let mostlyCardio = !hasStrengthSets || seconds * 2 >= sessionMinutes * 60
        return (feeling: mostlyCardio ? feeling : nil, durationMin: seconds / 60, distanceKm: distanceKm)
    }

    /// Pure-Funktion: Decide-or-not. Input-Tuples werden vom View-Layer aus
    /// SwiftData-Objekten projiziert (siehe ActiveWorkoutView).
    ///
    /// - Parameter recentCardioSessions: Cardio-Sessions, deren `endTime`
    ///   innerhalb der letzten 24h liegt. Pro Session: (feeling, durationMin,
    ///   distanceKm), siehe `cardioLoad`.
    /// - Parameter plannedExerciseNames: Namen der Uebungen, die in der
    ///   GERADE GESTARTETEN Session geplant sind (`day.activeExercises`).
    /// - Parameter plannedMuscles: Hauptmuskel je Name. Zaehlt nur fuer
    ///   Uebungen ohne Katalogeintrag (selbst angelegte).
    /// - Returns: True wenn beide Bedingungen zutreffen — harte Cardio
    ///   gestern UND heavy Lower-Body heute. Caller rendert dann das Banner.
    public static func shouldWarn(
        recentCardioSessions: [(feeling: Int?, durationMin: Int, distanceKm: Double)],
        plannedExerciseNames: [String],
        plannedMuscles: [String: MuscleGroup] = [:]
    ) -> Bool {
        let hadHardCardio = recentCardioSessions.contains { session in
            let isHardByFeeling = (session.feeling ?? 0) >= 4
            let isHardByDuration = session.durationMin >= veryLongDurationMinutes
            let isHardByDistance = session.distanceKm >= veryLongDistanceKm
            return isHardByFeeling || isHardByDuration || isHardByDistance
        }
        guard hadHardCardio else { return false }

        return plannedExerciseNames.contains { name in
            // Ein Altname ("Kniebeuge") zaehlt wie die Katalogübung von heute (Review AN2-10).
            let canonical = ExerciseLegacyNames.canonicalName(for: name)
            // Wadenheben an der Beinpresse ("Leg Press Calf Raise") ist kein schwerer Compound-Lift.
            if canonical.localizedCaseInsensitiveContains("Calf") { return false }
            if heavyLowerBodyKeywords.contains(where: { canonical.localizedCaseInsensitiveContains($0) }) {
                return true
            }
            // Eine eigene Uebung hat keinen Katalognamen: dann entscheidet ihr Hauptmuskel.
            guard ExerciseLibraryData.byName[canonical] == nil, let muscle = plannedMuscles[name] else { return false }
            return muscle == .quads || muscle == .hamstrings || muscle == .glutes
        }
    }
}
