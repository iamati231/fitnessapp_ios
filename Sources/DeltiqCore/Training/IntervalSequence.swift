import Foundation

/// Abfolge der Ausdauer-Intervalle und was sich davon als Mitteilung vorab planen laesst (Review TR1-04).
/// Die Reihenfolge ist die von `EnduranceIntervalPlayerView.advancePhase`.
public enum IntervalSequence {
    /// iOS verwirft Mitteilungen ab 64 offenen stillschweigend; Platz fuer die uebrigen Erinnerungen.
    public static let maxSignals = 60

    public struct Step: Equatable, Sendable {
        public let phase: EnduranceIntervalPhase
        public let round: Int

        public init(phase: EnduranceIntervalPhase, round: Int) {
            self.phase = phase
            self.round = round
        }
    }

    public struct Signal: Equatable, Sendable {
        /// Sekunden ab jetzt.
        public let delaySeconds: Int
        /// Abschnitt, der dann beginnt; `nil` = das Training ist fertig.
        public let next: Step?
    }

    /// `nil` = nach diesem Abschnitt ist das Training fertig.
    public static func step(after step: Step, totalRounds: Int) -> Step? {
        switch step.phase {
        case .warmup:
            return Step(phase: .work, round: step.round)
        case .work:
            return Step(phase: .rest, round: step.round)
        case .rest:
            return step.round >= totalRounds
                ? Step(phase: .cooldown, round: step.round)
                : Step(phase: .work, round: step.round + 1)
        case .cooldown:
            return nil
        }
    }

    /// Alle kommenden Abschnittsenden, bis eine Belastung ohne feste Dauer (`workSeconds == nil`) auf den
    /// Nutzer wartet. Zu viele: die naechsten und das Ende.
    public static func signals(
        from current: Step, remainingSeconds: Int, totalRounds: Int,
        workSeconds: Int?, restSeconds: Int, cooldownSeconds: Int
    ) -> [Signal] {
        var signals: [Signal] = []
        var step = current
        var delay = max(0, remainingSeconds)
        while true {
            var next = Self.step(after: step, totalRounds: totalRounds)
            // Ein Auslaufen ohne Dauer endet sofort.
            if next?.phase == .cooldown, cooldownSeconds <= 0 { next = nil }
            if delay > 0 { signals.append(Signal(delaySeconds: delay, next: next)) }
            guard let upcoming = next else { break }
            let duration: Int?
            switch upcoming.phase {
            case .work: duration = workSeconds
            case .rest: duration = max(1, restSeconds)
            case .cooldown: duration = cooldownSeconds
            case .warmup: duration = nil
            }
            guard let duration else { break }
            delay += max(0, duration)
            step = upcoming
        }
        guard signals.count > maxSignals, let last = signals.last else { return signals }
        return signals.prefix(maxSignals - 1) + [last]
    }
}
