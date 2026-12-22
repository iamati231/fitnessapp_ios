#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if canImport(UserNotifications)
import UserNotifications
#endif

/// Sticky rest-timer bar that lives in the safe-area-inset of `ActiveWorkoutView`.
/// Counts down from the most recent set's `restSeconds`, fires a success haptic at
/// 0, and auto-dismisses 3 seconds later. The user can finish the rest early via
/// the chevron-skip button only — semantically "I'm already ready" rather than
/// "abort the timer".
@available(iOS 17.0, macOS 14.0, *)
struct RestTimerBar: View {

    /// Reason the bar disappeared — relayed up so the parent can choose the matching
    /// dismissal policy for the Live Activity (immediate-dismiss vs. linger).
    enum DismissReason: Sendable {
        case skipped    // user tapped skip while the timer was still running
        case completed  // timer hit 0 naturally, auto-dismiss after 3s ticked
    }

    let endDate: Date
    let originalSeconds: Int
    let onDismiss: (DismissReason) -> Void
    /// +15s/-15s buttons flanking the countdown. Caller owns `endDate`/
    /// `originalSeconds` (plain `let`s here, see Audit-Fund Modul 19 above)
    /// and re-flows the adjusted values back down, same as `onDismiss`.
    let onAdjust: (TimeInterval) -> Void

    /// Dient nur noch dem einmaligen Null-Uebergang-Check
    /// (Feedback + Auto-Dismiss) - der Redraw der sichtbaren Uhr haengt
    /// jetzt an `TimelineView` (siehe `body`), nicht mehr an einem
    /// erzwungenen `@State`-Schreiben pro Tick.
    @State private var hasFiredCompletionFeedback = false
    /// Ungenutzt gelassen floge der Auto-Dismiss-Block unten 3s
    /// nach ablauf, auch wenn der User diese Leiste laengst per Skip
    /// verlassen und schon eine NEUE Pause gestartet hat — der veraltete
    /// Aufruf raeumt dann die neue Pause samt Live Activity weg. Jede
    /// `RestTimerBar`-Instanz ist pro Pause frisch (fresh `@State`), ein
    /// reines `cancel()` in `.onDisappear` genuegt also ohne Token/ID.
    @State private var pendingAutoDismiss: DispatchWorkItem?
    /// Audit-Fund Modul 19: war `let` statt `@State` - ein reiner
    /// Stored-`let` mit Default-Ausdruck wird von SwiftUI NICHT ueber
    /// Rekonstruktionen hinweg festgehalten. `RestTimerBar` haengt ohne
    /// `.id()` konditional in `ActiveWorkoutView.safeAreaInset`; jedes
    /// Re-Render des Eltern-Views erzeugte so einen neuen Timer und zwang
    /// `.onReceive` zu einer neuen Combine-Anmeldung, an die
    /// `.autoconnect()` die Timer-Lebensdauer bindet - exakt die in
    /// `TimedWorkoutPlayerView.swift` dokumentierte Freeze-Bug-Klasse.
    @State private var tick = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    /// User-Praeferenzen fuer Timer-Feedback. Werden in SettingsView
    /// als Toggle gepflegt — Default beide ON.
    @AppStorage("pref_timer_sound") private var timerSoundEnabled: Bool = true
    @AppStorage("pref_timer_haptics") private var timerHapticsEnabled: Bool = true

    private func remaining(at now: Date) -> Int {
        max(0, Int(endDate.timeIntervalSince(now).rounded(.up)))
    }

    private func progress(remaining: Int) -> Double {
        guard originalSeconds > 0 else { return 0 }
        let frac = Double(remaining) / Double(originalSeconds)
        return min(max(frac, 0), 1)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let liveRemaining = remaining(at: context.date)
            let liveProgress = progress(remaining: liveRemaining)
            let liveIsFinished = liveRemaining == 0

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Image(systemName: liveIsFinished ? "checkmark.circle.fill" : "timer")
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(liveIsFinished ? .green : Color.deltiqOrange)
                        .font(.title3)

                    // PAUSE/PAUSE VORBEI via xcstrings — eigene Keys
                    // (kein .uppercased()-Workaround), weil die EN/TR-Varianten
                    // nicht nur Case-Konvertierung sondern ganze Worte sind
                    // ("REST"/"REST OVER" bzw. "MOLA"/"MOLA BİTTİ").
                    Text(liveIsFinished
                         ? "rest.timer.label.finished"
                         : "rest.timer.label.active",
                         bundle: .module)
                        .deltiqLabel()

                    Spacer()

                    if !liveIsFinished {
                        adjustButton(delta: -15, icon: "gobackward.15", accessibilityKey: "rest.adjust.minus15")
                    }

                    Text(formatTime(liveRemaining))
                        .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(liveIsFinished ? .green : .primary)
                        .contentTransition(.numericText())

                    if !liveIsFinished {
                        adjustButton(delta: 15, icon: "goforward.15", accessibilityKey: "rest.adjust.plus15")
                    }

                    Spacer()

                    Button {
                        onDismiss(liveIsFinished ? .completed : .skipped)
                    } label: {
                        Image(systemName: "forward.end.fill")
                            .font(.title3)
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(Color.deltiqOrange)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color.deltiqOrange.opacity(0.14), in: Capsule())
                            .overlay(
                                Capsule()
                                    .stroke(Color.white.opacity(0.10), lineWidth: 1)
                                    .blendMode(.screen)
                                    .allowsHitTesting(false)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("rest.skip", bundle: .module))
                }
                .padding(.horizontal)
                .padding(.vertical, 10)

                // Progress bar fills FROM EMPTY (right) to FULL (left) as time elapses,
                // so the visual cue is "track shrinking" — analogous to a fuse burning down.
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Rectangle()
                            .fill(Color.gray.opacity(0.18))
                        Rectangle()
                            .fill((liveIsFinished ? Color.green : Color.deltiqOrange).gradient)
                            .frame(width: geo.size.width * liveProgress)
                            .animation(.linear(duration: 0.4), value: liveProgress)
                    }
                }
                .frame(height: 3)
            }
            .background(.regularMaterial)
        }
        .onReceive(tick) { now in
            guard !hasFiredCompletionFeedback, remaining(at: now) == 0 else { return }
            hasFiredCompletionFeedback = true
            triggerEndOfRestFeedback()
            let workItem = DispatchWorkItem { onDismiss(.completed) }
            pendingAutoDismiss = workItem
            DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: workItem)
        }
        .onAppear {
            scheduleRestEndNotification()
        }
        // +/-15s buttons move `endDate` without remounting this view (same
        // instance, updated `let` — see Audit-Fund Modul 19 above), so the
        // notification scheduled in `.onAppear` would otherwise keep firing
        // at the OLD time. Re-schedule (same identifier, so this replaces
        // the pending request rather than stacking a second one) whenever
        // the caller re-flows a new `endDate` down.
        .onChange(of: endDate) {
            scheduleRestEndNotification()
        }
        .onDisappear {
            cancelRestEndNotification()
            pendingAutoDismiss?.cancel()
        }
    }

    private func adjustButton(delta: TimeInterval, icon: String, accessibilityKey: String.LocalizationValue) -> some View {
        Button {
            onAdjust(delta)
        } label: {
            Image(systemName: icon)
                .font(.subheadline)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Color.deltiqOrange)
                // Visually compact glyph, but still a real (HIG-minimum)
                // tap target — the padding is hit-testable, not just the icon.
                .padding(8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: accessibilityKey, bundle: .module))
    }

    private func formatTime(_ seconds: Int) -> String {
        let mins = seconds / 60
        let secs = seconds % 60
        return String(format: "%d:%02d", mins, secs)
    }

    /// Lokale Notification fuer den Bildschirm-gesperrt-Fall: `kSystemSoundID_Vibrate`
    /// und `UINotificationFeedbackGenerator` funktionieren nicht zuverlaessig wenn
    /// der Bildschirm ausgeschaltet ist. Die Notification feuert Vibration + Sound
    /// auch im Hintergrund. Wird in `triggerEndOfRestFeedback()` sofort storniert,
    /// sodass sie nur bei gesperrtem/Hintergrund-Bildschirm ankommt.
    private func scheduleRestEndNotification() {
        guard timerHapticsEnabled else { return }
        #if canImport(UserNotifications) && canImport(UIKit) && !os(watchOS)
        let content = UNMutableNotificationContent()
        content.body = String(localized: "rest.timer.notification.body", bundle: .module)
        content.sound = timerSoundEnabled ? .default : .none
        let fireIn = max(0.5, endDate.timeIntervalSinceNow)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: fireIn, repeats: false)
        let request = UNNotificationRequest(
            identifier: "deltiq.rest_timer_end",
            content: content,
            trigger: trigger
        )
        UNUserNotificationCenter.current().add(request)
        #endif
    }

    private func cancelRestEndNotification() {
        #if canImport(UserNotifications) && !os(watchOS)
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: ["deltiq.rest_timer_end"])
        #endif
    }

    /// Sound + Haptic-Burst beim Pausen-Ende. Beides an die User-
    /// Praeferenzen aus DEL-018 gekoppelt — wer Sound/Haptics in Settings
    /// abgestellt hat, bekommt nur das jeweils andere (oder gar nichts).
    private func triggerEndOfRestFeedback() {
        cancelRestEndNotification()
        #if canImport(UIKit) && !os(watchOS)
        if timerHapticsEnabled {
            // prepare() notwendig — ohne es feuert der Taptic Engine im Vordergrund
            // nicht zuverlaessig (kein Warmup = Feedback faellt aus oder ist zu schwach).
            let gen = UINotificationFeedbackGenerator()
            gen.prepare()
            gen.notificationOccurred(.warning)
        }
        #endif
        if timerSoundEnabled {
            // TimerSoundPlayer nutzt AVAudioSession.playback — ueberbrueckt Silent-Switch.
            TimerSoundPlayer.shared.playLong()
        }
    }
}
#endif
