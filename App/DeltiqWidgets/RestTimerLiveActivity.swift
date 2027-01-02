import ActivityKit
import WidgetKit
import SwiftUI
import DeltiqActivities

private let deltiqOrange = Color(red: 1.0, green: 159 / 255, blue: 10 / 255)

/// Review TR1-05: Nach Ablauf steht "Pause vorbei" da, auch wenn die App nichts mehr meldet (iOS zeichnet
/// zum `staleDate` = Pausenende neu).
private func isRestOver(_ context: ActivityViewContext<RestTimerAttributes>) -> Bool {
    context.state.isFinished
        || (context.state.phase == .resting && (context.isStale || context.state.endDate <= Date()))
}

/// Was das Symbol in der Insel zeigt; VoiceOver läse sonst den Namen des Symbols.
private func islandStateName(_ context: ActivityViewContext<RestTimerAttributes>) -> String {
    let state = context.state
    if state.prMessage != nil { return state.texts.personalRecordTitle }
    if isRestOver(context) { return state.texts.pauseOver }
    return state.phase == .logging && !state.isFinished ? state.texts.sessionRunning : state.texts.pauseRunning
}

/// Live Activity for the active workout session — the rest timer, AND
/// (since the session-wide activity) the "logging" phase in between rests.
///
/// Renders three surfaces driven by the same `RestTimerAttributes` declared in
/// `DeltiqActivities`:
///   1. Lock Screen / Banner: full-width card. **Resting**: exercise name, set
///      number, countdown, auto-updating `ProgressView`. **Logging**: exercise
///      name, set label, elapsed session duration (count-up). **PR-celebration
///      mode** replaces either surface with a trophy headline.
///   2. Dynamic Island (compact): resting shows a timer icon + remaining time;
///      logging shows a dumbbell icon + elapsed time. Celebration mode shows
///      the trophy + short PR string.
///   3. Dynamic Island (expanded): exercise name, set X/Y, prominent countdown
///      (resting) or elapsed time (logging). Celebration mode takes over the
///      bottom region.
///
/// Self-updating timers (`Text(timerInterval:countsDown:)` for resting,
/// `Text(_:style: .timer)` for logging's count-up) run on the OS side — no
/// per-second push from the app needed.
///
/// Crash-safety: `Date()...context.state.endDate` traps if `endDate` is in
/// the past (`lower > upper`). `endDate` is a dummy value while
/// `phase == .logging` — every branch below checks `phase`/`isFinished`
/// BEFORE building such a range.
struct RestTimerLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RestTimerAttributes.self) { context in
            // Lock Screen / Banner
            LockScreenTimerView(context: context)
        } dynamicIsland: { context in
            let isLogging = context.state.phase == .logging && !context.state.isFinished
                && context.state.prMessage == nil
            let isOver = isRestOver(context)

            return DynamicIsland {
                // Expanded UI (long-press / press-and-hold on the Island).
                DynamicIslandExpandedRegion(.leading) {
                    Text(context.state.exerciseName)
                        .font(.headline)
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    // DEL-112: setNumber/totalSets aus dem ContentState
                    // lesen — wandern via .update() ohne Activity-Respawn.
                    Text(context.state.texts.setLabel)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                DynamicIslandExpandedRegion(.center) {
                    if context.state.prMessage != nil {
                        Text(context.state.texts.personalRecordTitle)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.yellow)
                    } else if isLogging {
                        EmptyView()
                    } else {
                        Text(isOver ? context.state.texts.pauseOver : context.state.texts.pauseRunning)
                            .font(.caption)
                            .foregroundStyle(isOver ? .green : deltiqOrange)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if let prMessage = context.state.prMessage {
                        Text(prMessage)
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(.yellow)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                    } else if isLogging {
                        Text(context.attributes.workoutStartDate, style: .timer)
                            .font(.system(size: 36, weight: .bold, design: .monospaced))
                            .foregroundStyle(deltiqOrange)
                            .multilineTextAlignment(.center)
                    } else if isOver {
                        Text("0:00")
                            .font(.system(size: 36, weight: .bold, design: .monospaced))
                            .foregroundStyle(Color.green)
                            .multilineTextAlignment(.center)
                    } else {
                        let now = Date()
                        Text(timerInterval: now...max(now, context.state.endDate), countsDown: true)
                            .font(.system(size: 36, weight: .bold, design: .monospaced))
                            .foregroundStyle(deltiqOrange)
                            .multilineTextAlignment(.center)
                    }
                }
            } compactLeading: {
                let isPR = context.state.prMessage != nil
                Image(systemName: isPR ? "trophy.fill" : (isLogging ? "figure.strengthtraining.traditional" : (isOver ? "checkmark.circle.fill" : "timer")))
                    .foregroundStyle(isPR ? .yellow : (isOver ? Color.green : deltiqOrange))
                    .accessibilityLabel(Text(verbatim: islandStateName(context)))
            } compactTrailing: {
                if let prMessage = context.state.prMessage {
                    Text(prMessage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.yellow)
                        .lineLimit(1)
                        .frame(maxWidth: 120)
                } else if isLogging {
                    Text(context.attributes.workoutStartDate, style: .timer)
                        .monospacedDigit()
                        .frame(width: 44)
                } else if isOver {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.green)
                        .frame(width: 44)
                        .accessibilityLabel(Text(verbatim: context.state.texts.pauseOver))
                } else {
                    let now = Date()
                    Text(timerInterval: now...max(now, context.state.endDate), countsDown: true)
                        .monospacedDigit()
                        .frame(width: 44)            // verhindert Wackeln beim Sekundenwechsel
                }
            } minimal: {
                let isPR = context.state.prMessage != nil
                Image(systemName: isPR ? "trophy.fill" : (isLogging ? "figure.strengthtraining.traditional" : (isOver ? "checkmark.circle.fill" : "timer")))
                    .foregroundStyle(isPR ? .yellow : (isOver ? Color.green : deltiqOrange))
                    .accessibilityLabel(Text(verbatim: islandStateName(context)))
            }
            // Tap → opens the app at fitnessapp://workout/active.
            // Custom URL scheme is registered in App/Deltiq/Info.plist.
            .widgetURL(DeltiqDeepLink.activeWorkout)
            .keylineTint(context.state.prMessage != nil ? .yellow : deltiqOrange)
        }
    }
}

// MARK: - Lock Screen layout

private struct LockScreenTimerView: View {
    let context: ActivityViewContext<RestTimerAttributes>

    var body: some View {
        ActivityCard { scheme in
            if let prMessage = context.state.prMessage {
                celebrationLayout(prMessage: prMessage, scheme: scheme)
            } else if context.state.phase == .logging && !context.state.isFinished {
                loggingLayout(scheme)
            } else {
                timerLayout(scheme)
            }
        }
        // Sonst wird die Karte bei großer Schrift höher als 160 pt und abgeschnitten.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        // Tap → opens the app at fitnessapp://workout/active, same as the Dynamic Island.
        .widgetURL(DeltiqDeepLink.activeWorkout)
    }

    // MARK: PR-celebration variant — replaces the timer ring with a trophy card.

    private func celebrationLayout(prMessage: String, scheme: ColorScheme) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "trophy.fill")
                    .font(.title2)
                    .foregroundStyle(WidgetInk.yellow(scheme))
                    .accessibilityHidden(true)
                Text(context.state.texts.personalRecordTitle)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(WidgetInk.yellow(scheme))
                Spacer()
            }

            HStack {
                Text(prMessage)
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                Spacer()
            }

            HStack {
                Text(context.state.texts.viewInTrophyRoom)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Image(systemName: "arrow.up.forward.app")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .padding()
    }

    // MARK: Logging variant — session running, no rest in progress.

    private func loggingLayout(_ scheme: ColorScheme) -> some View {
        VStack(spacing: 8) {
            HStack {
                Text(context.state.exerciseName)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Text(context.state.texts.setLabelShort)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Text(context.state.texts.sessionRunning)
                    .font(.subheadline)
                Spacer()
                Text(context.attributes.workoutStartDate, style: .timer)
                    .font(.system(.title, design: .monospaced, weight: .bold))
                    .foregroundStyle(deltiqOrangeInk(scheme))
            }
        }
        .padding()
    }

    // MARK: Default rest-timer variant.

    private var isOver: Bool { isRestOver(context) }

    private func timerLayout(_ scheme: ColorScheme) -> some View {
        VStack(spacing: 8) {
            HStack {
                Text(context.state.exerciseName)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                // DEL-112: setNumber sitzt jetzt im ContentState.
                Text(context.state.texts.setLabelShort)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Text(isOver ? context.state.texts.pauseOver : context.state.texts.pauseRunning)
                    .font(.subheadline)
                Spacer()
                if isOver {
                    Text("0:00")
                        .font(.system(.title, design: .monospaced, weight: .bold))
                        .foregroundStyle(WidgetInk.green(scheme))
                } else {
                    let now = Date()
                    Text(timerInterval: now...max(now, context.state.endDate), countsDown: true)
                        .font(.system(.title, design: .monospaced, weight: .bold))
                        .foregroundStyle(deltiqOrangeInk(scheme))
                }
            }

            if isOver {
                ProgressView(value: 1.0)
                    .tint(WidgetInk.green(scheme))
            } else {
                // Review TR1-13: ab dem Pausenbeginn, sonst stand der Balken nach jedem Update wieder voll.
                let original = context.state.originalSeconds
                let start = original > 0 ? context.state.endDate.addingTimeInterval(-TimeInterval(original)) : Date()
                ProgressView(
                    timerInterval: start...max(start, context.state.endDate),
                    countsDown: true
                )
                .tint(deltiqOrangeInk(scheme))
            }
        }
        .padding()
    }
}
