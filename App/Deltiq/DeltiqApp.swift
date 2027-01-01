import SwiftUI
import SwiftData
import DeltiqCore
import DeltiqUI
import DeltiqData
import DeltiqActivities

/// App entry point. Three responsibilities only:
///   1. Hand SwiftData a list of @Model types via `AppSchema.types` (single source
///      of truth in DeltiqData — adding new models doesn't require changes here).
///   2. Render `RootView` from DeltiqUI, which handles the Onboarding/MainTabView
///      switch internally and provides AppNavigation/HealthKit/RestTimer-Activity
///      controllers via the environment.
///   3. Forward incoming deep-links (e.g., taps on the Live Activity) to the app.
@main
struct DeltiqApp: App {

    /// Adapter haengt den AppDelegate in den SwiftUI-App-Lifecycle. Wichtig
    /// fuer den UNUserNotificationCenterDelegate-Setup, der COLD-START-safe
    /// sein muss (siehe Kommentare in AppDelegate.swift).
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    /// DEL-216: App-Group-geteilter Store statt `.modelContainer(for:)` —
    /// das interaktive Wasser-Widget liest + schreibt denselben Bestand.
    /// `makeAppContainer()` migriert den alten Default-Store einmalig
    /// (verlustfreie Kopie) und faellt ohne App-Group-Entitlement aufs
    /// alte Verhalten zurueck. Static let = genau eine Instanz pro Prozess.
    private static let sharedContainer: ModelContainer = SharedStore.makeAppContainer()

    /// DEL-228: Treiber fuer das automatische Backup beim Wechsel in den
    /// Hintergrund.
    @Environment(\.scenePhase) private var scenePhase

    /// Steuert das `LaunchIntroView`-Overlay beim Kaltstart. `RootView`
    /// darunter rendert unveraendert sofort - das Overlay verdeckt nur optisch,
    /// bis es sich selbst beendet (Animation fertig oder per Tap uebersprungen).
    /// Ihr Seeding-`.task` laeuft dabei auf dem Haupt-Thread: beim ersten Start
    /// kann die Animation so lange stehen.
    @State private var showLaunchIntro = true

    /// P1-Review (Issue #314): echte Bundle-Verfuegbarkeitspruefung fuer
    /// `ExerciseEligibilityGate` verdrahten -- DeltiqCore kann
    /// `ExerciseGifBundleResource` (DeltiqUI) nicht importieren, daher setzt
    /// die App diesen Hook einmal beim Start (siehe Gate-Doku). Ohne diese
    /// Verdrahtung bliebe Bedingung 3 strukturell wirkungslos, auch wenn
    /// `isStrictGateActive` irgendwann aktiviert wird.
    init() {
        ExerciseEligibilityGate.gifFileIsBundledProvider = { ExerciseGifBundleResource.url(forGifFileName: $0) != nil }
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                RootView(isLaunchIntroShowing: showLaunchIntro)
                    // DEL-045-Update Punkt 2: App-weite Akzentfarbe. Alle nativen
                    // SwiftUI-Komponenten (Buttons, Toggles, Slider, NavigationLink-
                    // Chevrons, TabView-Selection, Progress-Indikatoren) erben den
                    // Tint automatisch — kein Per-View-Tinting mehr noetig.
                    .tint(Color.deltiqOrangeText)
                    .onOpenURL { url in
                        handleDeepLink(url)
                    }
                    // DEL-228: Automatisches Backup, wenn die App in den
                    // Hintergrund geht und die letzte Sicherung mehr als einen Tag
                    // her ist. Dieser Moment ist bewusst gewaehlt: der Datenstand
                    // ist gerade konsistent (kein halb geloggter Satz), und ein
                    // kurzer synchroner Schreibvorgang stoert keine laufende
                    // Interaktion. Fehler werden im Service geschluckt — ein
                    // fehlgeschlagenes Backup darf den Lifecycle nie stoeren, der
                    // Zeitstempel bleibt dann ungesetzt und der naechste Wechsel
                    // versucht es erneut.
                    .onChange(of: scenePhase) { _, newPhase in
                        guard newPhase == .background else { return }
                        BackupService.runAutomaticBackupIfDue(
                            context: Self.sharedContainer.mainContext
                        )
                    }

                if showLaunchIntro {
                    LaunchIntroView {
                        withAnimation(.easeOut(duration: 0.3)) {
                            showLaunchIntro = false
                        }
                    }
                    .transition(.opacity)
                    .zIndex(1)
                }
            }
        }
        .modelContainer(Self.sharedContainer)
    }

    /// DEL-076: Custom-scheme-Handler routet jetzt via NotificationCenter-
    /// Bridge in den RootView (der `AppNavigation` haelt) — wir vermeiden
    /// den invasiveren Refactor "AppNavigation ins App-Layer hochziehen".
    ///
    /// Vier Routes:
    ///   * `fitnessapp://workout/active` → `.deltiqOpenActiveWorkout`
    ///     RootView swappt zum Plan-Tab UND pusht die noch laufende
    ///     (`isCompleted == false`) Session auf den workoutPath.
    ///   * `fitnessapp://dashboard` → `.deltiqOpenDashboard`
    ///     RootView swappt zum Dashboard-Tab.
    ///   * `fitnessapp://nutrition` → `.deltiqOpenNutrition`
    ///     RootView swappt zum Ernaehrung-Tab (Macro-Progress-Widget-Tap).
    ///   * `fitnessapp://water` → `NotificationRouter`, derselbe Weg wie beim
    ///     Tipp auf die Wasser-Erinnerung (Wasser-Widget-Tap).
    private func handleDeepLink(_ url: URL) {
        guard url.scheme == DeltiqDeepLink.scheme else { return }
        #if DEBUG
        print("Deltiq deep-link received: \(url.absoluteString)")
        #endif

        // Pfad-Komponenten extrahieren. `host` traegt "workout"/"dashboard",
        // `path` ggf. "/active".
        let host = url.host ?? ""
        let path = url.path
        switch (host, path) {
        case ("workout", "/active"):
            NotificationCenter.default.post(name: .deltiqOpenActiveWorkout, object: nil)
        case ("dashboard", _):
            NotificationCenter.default.post(name: .deltiqOpenDashboard, object: nil)
        case ("nutrition", _):
            NotificationCenter.default.post(name: .deltiqOpenNutrition, object: nil)
        case ("water", _):
            NotificationRouter.shared.route(.waterTracker)
        default:
            break
        }
    }
}
