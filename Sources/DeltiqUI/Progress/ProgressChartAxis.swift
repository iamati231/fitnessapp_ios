#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI

/// Gemeinsame Achsen-Hilfsfunktionen fuer die Progress-Tab-Charts (Cardio,
/// Staerke, Muskelgruppe, Muskelvolumen) - vorher in jeder View-Datei einzeln
/// dupliziert; ein kuenftiger Fix hier muss jetzt nur an einer Stelle landen.

/// Label-Fix: `.automatic(desiredCount:)` liess auf einer kurzen Domain
/// mehrere identische Monat/Jahr-Labels rendern. Feste, aus den bereits
/// berechneten Punkten abgeleitete Tick-Daten statt dynamischer
/// `.automatic()`-Berechnung beheben das. Gleichmaessig ueber die
/// tatsaechliche Zeitspanne verteilt statt per Array-Index (Bug-Report:
/// bei Cluster+Luecke in echten Trainingslogs landeten sonst fast alle
/// Ticks im dichten Cluster, kaum einer in der Luecke).
func axisTickDates(from allDates: [Date], desiredCount: Int = 4) -> [Date] {
    guard allDates.count > desiredCount, desiredCount > 1,
          let first = allDates.first, let last = allDates.last
    else { return allDates }
    let span = last.timeIntervalSince(first)
    return (0..<desiredCount).map { first.addingTimeInterval(span * Double($0) / Double(desiredCount - 1)) }
}

/// "Dez. '26" statt "Dez. 26" - ohne Apostroph liest sich die Jahreszahl
/// wie ein Tag (deutsche Konvention ist "26. Dez."), besonders bei den
/// Perioden 1J/Gesamt, die echt mehrjaehrige Daten zeigen koennen.
@available(iOS 17.0, macOS 14.0, *)
func monthYearAxisLabel(_ date: Date) -> Text {
    Text(date, format: .dateTime.month(.abbreviated)) + Text(" '") + Text(date, format: .dateTime.year(.twoDigits))
}
#endif
