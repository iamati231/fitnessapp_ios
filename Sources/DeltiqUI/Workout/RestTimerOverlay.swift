#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI

/// Reason `RestTimerOverlay` disappeared — relayed up so `ActiveWorkoutView`
/// can decide whether the rest timer underneath (and its Live Activity)
/// keeps running or ends immediately.
enum RestTimerDismissReason: Sendable {
    /// Auto-timeout (3s) or a tap on the scrim. The rest timer itself (and
    /// the persistent `RestTimerBar`) keeps running untouched.
    case userDismissed
    /// User tapped "Skip". Caller is expected to also end the rest timer
    /// itself (clear `restTimerEnd`, cancel the notification, end the Live
    /// Activity) — this view only reports the intent, it owns no timer state.
    case skipped
}

/// Fullscreen, semi-transparent overlay shown the instant a rest period
/// starts (P4b). Gives the countdown a few seconds of maximum prominence —
/// large ring, large digits — before auto-dismissing; `RestTimerBar` (the
/// sticky bottom bar, entirely unaffected by this view's lifecycle) is what
/// actually survives for the remainder of the rest period. This view is
/// purely the attention-grabbing entrance.
///
/// Builds its own ring via `Circle().trim` rather than
/// `ProgressView(timerInterval:countsDown:).progressViewStyle(.circular)`:
/// Apple's own docs on `init(timerInterval:countsDown:)` state plainly that
/// a date-relative `ProgressView` "doesn't support custom styles". This
/// overlay needs to control the ring's own size and stroke directly (large,
/// per the design), so it draws the shape itself rather than relying on a
/// style whose effect isn't documented here. Same remaining/original
/// fraction math as `RestTimerBar.progress(remaining:)`.
@available(iOS 17.0, macOS 14.0, *)
struct RestTimerOverlay: View {
    let endDate: Date
    let originalSeconds: Int
    let onDismiss: (RestTimerDismissReason) -> Void

    private func progress(at now: Date) -> Double {
        guard originalSeconds > 0 else { return 0 }
        let remaining = max(0, endDate.timeIntervalSince(now))
        return min(max(remaining / Double(originalSeconds), 0), 1)
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.6)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { onDismiss(.userDismissed) }

            VStack(spacing: 28) {
                Text("rest.timer.overlay.title", bundle: .module)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
                    .accessibilityIdentifier("rest.timer.overlay.title")

                TimelineView(.periodic(from: .now, by: 0.5)) { context in
                    let liveProgress = progress(at: context.date)
                    ZStack {
                        Circle()
                            .stroke(Color.white.opacity(0.25), lineWidth: 14)
                        Circle()
                            .trim(from: 0, to: liveProgress)
                            .stroke(Color.deltiqOrange, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.linear(duration: 0.4), value: liveProgress)
                        Text(endDate, style: .timer)
                            .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .padding(.horizontal, 12)
                    }
                }
                .frame(width: 220, height: 220)
                .accessibilityIdentifier("rest.timer.overlay.ring")

                Button {
                    onDismiss(.skipped)
                } label: {
                    Text("rest.skip", bundle: .module)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(Color.deltiqOnOrange)
                        .padding(.horizontal, 28)
                        .padding(.vertical, 14)
                        .background(Color.Deltiq.primaryGradient, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("rest.timer.overlay.skip")
            }
        }
        .accessibilityIdentifier("rest.timer.overlay")
        // Tied to `endDate` (not a bare `.task { }`): if a new rest period
        // replaces this one while the overlay is still up (same mounted
        // instance — see ActiveWorkoutView's `.overlay` condition), the old
        // sleep is cancelled and a fresh 3s window starts for the new
        // countdown, instead of a stale task dismissing the new overlay
        // early (the same bug class `RestTimerBar`'s `pendingAutoDismiss`
        // comment documents for its own auto-dismiss).
        .task(id: endDate) {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            onDismiss(.userDismissed)
        }
    }
}
#endif
