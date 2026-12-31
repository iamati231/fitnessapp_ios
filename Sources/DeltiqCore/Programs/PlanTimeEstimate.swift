import Foundation

/// Review PR #317 (P1 "Zeitbudget"): EINE Zeitrechnung fuer `PlanGenerator` (Uebungszahl und
/// Top-ups je Budget), `PlanQualityAnalyzer` (overBudget, Sitzungsdauer) und `PlanMatchmaker`
/// (angebotene Vorlagen). Vorher stand die Formel an vier Stellen - und Zeitformat-Tage ohne
/// Deckel (Auf Zeit, Zirkel) kamen auf 0 s, galten also bei JEDEM Zeitbudget als passend.
///
/// `nil` = nicht verlaesslich schaetzbar (Zirkel bis zum Versagen, AMRAP/EMOM ohne Deckel,
/// Cardio ohne Dauer): so eine Einheit darf bei vorgegebenem Zeitbudget nie automatisch als
/// passend gelten (`PlanMatchmaker.fitsSessionBudget`, Analyzer-Befund `unestimableDuration`).
public enum PlanTimeEstimate {
    /// Arbeitszeit eines Wiederholungssatzes (kalibriert: die Generator-Budgettests pinnen
    /// 380 s je 3x(90 s)-Uebung).
    static let minimumRepSetSeconds = 30
    /// Ab 16 Wdh. waechst die Arbeitszeit mit der Wiederholungszahl (Auf-Zeit-Runden haben bis 30 Wdh.).
    static let secondsPerRep = 2
    /// Aufbau/Wechsel einer Kraftuebung - einmal je Uebung, zusaetzlich zu den Satzpausen.
    static let strengthChangeoverSeconds = 20
    /// Wechsel zur naechsten Station innerhalb einer Runde (Auf Zeit, Zirkel).
    static let roundChangeoverSeconds = 10

    /// Arbeitszeit EINES Satzes. Zeitbasierte Uebungen (Plank, Wall Sit ...) zaehlen mit ihrer
    /// tatsaechlichen Sekundenvorgabe (Mittel aus `repsMin`/`repsMax`) statt mit dem Pauschalsatz.
    static func setWorkSeconds(repsMin: Int, repsMax: Int, isTimeBased: Bool) -> Int {
        if isTimeBased { return max(1, (repsMin + repsMax) / 2) }
        return max(minimumRepSetSeconds, repsMax * secondsPerRep)
    }

    /// Eine Kraft-Arbeitsuebung: `sets * (Arbeitszeit + Pause) + Wechsel`.
    static func strengthSeconds(sets: Int, restSeconds: Int, repsMin: Int, repsMax: Int, isTimeBased: Bool) -> Int {
        sets * (setWorkSeconds(repsMin: repsMin, repsMax: repsMax, isTimeBased: isTimeBased) + restSeconds)
            + strengthChangeoverSeconds
    }

    /// Dieselbe Rechnung fuer eine fertige Vorgabe (kein Cardio) - die Rechnung des Generators.
    static func strengthSeconds(of exercise: ExerciseSpec) -> Int {
        strengthSeconds(
            sets: exercise.sets, restSeconds: exercise.restSeconds, repsMin: exercise.repsMin,
            repsMax: exercise.repsMax, isTimeBased: exercise.isTimeBased
        )
    }

    /// Dauer einer Uebung in Sekunden. Cardio: die Dauervorgabe (oder Strecke x Pace); ohne beides
    /// `nil`. Alles andere: `strengthSeconds`.
    public static func seconds(of exercise: ExerciseSpec) -> Int? {
        guard exercise.isCardio else { return strengthSeconds(of: exercise) }
        if let minutes = exercise.targetDurationMinutes, minutes > 0 { return minutes * 60 }
        if let km = exercise.targetDistanceKm, km > 0, let pace = exercise.targetPaceMinutesPerKm, pace > 0 {
            return Int((km * pace * 60).rounded())
        }
        return nil
    }

    /// Geschaetzte Dauer EINES Trainingstags in Sekunden; `nil` = nicht verlaesslich schaetzbar.
    /// - Kraft-Tag: Summe aller Eintraege inkl. Aufwaerm-/Ausklangsaetzen (sie kosten echte Zeit).
    /// - AMRAP/EMOM: der Zeitdeckel. Auf Zeit mit Deckel: der Deckel (Abbruchgrenze); ohne Deckel:
    ///   Runden (`sets`) x (Wiederholungen + Stationswechsel) je Uebung.
    /// - Zirkel: Runden x (Wiederholungen + Stationswechsel aller Uebungen) + Rundenpausen; "bis zum
    ///   Versagen" hat keine feste Wiederholungszahl und ist deshalb nicht schaetzbar.
    /// - Ausdauer-Intervalle: Einlaufen + Auslaufen + Runden x (Belastung + Erholung); Belastung nur
    ///   ueber eine Strecke ohne Zeit ist nicht schaetzbar.
    public static func seconds(of day: DaySpec) -> Int? {
        switch day.timeFormat {
        case nil:
            var total = 0
            for exercise in day.exercises {
                guard let seconds = seconds(of: exercise) else { return nil }
                total += seconds
            }
            return total
        case .amrap?, .emom?:
            guard let cap = day.timeCapMinutes, cap > 0 else { return nil }
            return cap * 60
        case .forTime?:
            if let cap = day.timeCapMinutes, cap > 0 { return cap * 60 }
            var total = 0
            for exercise in day.exercises {
                if exercise.isCardio {
                    guard let seconds = seconds(of: exercise) else { return nil }
                    total += seconds
                } else {
                    total += max(exercise.sets, 1) * (stationSeconds(of: exercise) + roundChangeoverSeconds)
                }
            }
            return total
        case .circuit?:
            if day.circuitMode == .toFailure { return nil }
            let rounds = max(day.circuitRounds ?? defaultCircuitRounds(), 1)
            let rest = max(day.circuitRestSeconds ?? defaultCircuitRestSeconds(), 0)
            var perRound = 0
            for exercise in day.exercises {
                if exercise.isCardio {
                    guard let seconds = seconds(of: exercise) else { return nil }
                    perRound += seconds
                } else {
                    perRound += stationSeconds(of: exercise) + roundChangeoverSeconds
                }
            }
            return rounds * perRound + (rounds - 1) * rest
        case .enduranceIntervals?:
            guard let rounds = day.enduranceIntervalRounds, rounds > 0,
                  let work = day.enduranceWorkDurationSeconds, work > 0 else { return nil }
            return (day.enduranceWarmupDurationSeconds ?? 0) + (day.enduranceCooldownDurationSeconds ?? 0)
                + rounds * (work + (day.enduranceRestDurationSeconds ?? 0))
        }
    }

    /// Geschaetzte Trainingszeit einer Woche in Minuten; `nil`, sobald ein Tag nicht schaetzbar ist.
    public static func weeklyMinutes(of days: [DaySpec]) -> Int? {
        var total = 0
        for day in days {
            guard let daySeconds = seconds(of: day) else { return nil }
            total += daySeconds
        }
        return Int((Double(total) / 60).rounded())
    }

    /// Arbeitszeit einer Station in einer Auf-Zeit-/Zirkel-Runde (die Vorgabe dieser Runde, ohne Pause).
    private static func stationSeconds(of exercise: ExerciseSpec) -> Int {
        setWorkSeconds(repsMin: exercise.repsMin, repsMax: exercise.repsMax, isTimeBased: exercise.isTimeBased)
    }
}
