import ActivityKit
import WidgetKit
import SwiftUI
import AppIntents
import DeltiqActivities
import DeltiqCore

/// Live Activity fuer einen laufenden Zeitformat-Lauf (AMRAP, EMOM, Auf Zeit,
/// Zirkel), solange die App im Hintergrund arbeitet oder der Bildschirm gesperrt
/// ist. Rendert die Attribute aus `DeltiqActivities`.
///
///   1. Sperrbildschirm: Format, Zustand ("LAEUFT", "PAUSE", "Geschafft!") und ein
///      Pause-/Weiter-/Ueberspringen-Knopf (`TimedControlButtons`) in der
///      Kopfzeile, darunter grosse Uhr, Fortschrittsbalken, Zaehler (Runden /
///      Minute / Kaesten), beim EMOM die Uebung der laufenden und der naechsten
///      Minute. Der Knopf sitzt bewusst NICHT neben der Uhr - siehe
///      `TimedLockScreenView`.
///   2. Dynamic Island kompakt: Format-Symbol und Uhr, absichtlich OHNE Knopf -
///      Apples eigene Gestaltungsrichtlinien (Human Interface Guidelines, "Live
///      Activities") sehen interaktive Elemente (Button/Toggle) nur in der
///      expandierten Ansicht und auf dem Sperrbildschirm vor, nicht in
///      kompakt/minimal. Das ist eine Gestaltungsempfehlung; ob die API das auch
///      technisch erzwingt, ist nicht geprueft - hier trotzdem befolgt, mit dem
///      Verweis als Beleg fuer die Empfehlung, nicht als Beweis einer harten
///      Grenze. Expandiert:
///      Format, Zaehler, Uhr, beim EMOM NUR die laufende Uebung (ohne die
///      naechste - siehe `TimedIslandBottom`/`TimedExerciseLines`, Platzgrund),
///      dazu derselbe Knopf wie der Sperrbildschirm.
///
/// Der Knopf selbst (`TimedControlButtons`) gilt nie fuer Ausdauer-Intervalle: Ihr
/// Player (`EnduranceIntervalPlayerView`) beobachtet `WorkoutIntentRelay` nicht
/// (siehe Task-3-Bericht) - ein Tipp liefe ins Leere.
///
/// Die Uhren zaehlt das System (`Text(timerInterval:)`, `Text(_, style: .timer)`,
/// `ProgressView(timerInterval:)`), es braucht kein Update pro Sekunde. Alle Texte
/// kommen fertig uebersetzt aus der App (`TimedWorkoutLiveTexts`). Die drei
/// Knopf-Titel ("Pause", "Resume", "Skip Rest") sind literale
/// `LocalizedStringResource`-Werte auf den Intents selbst
/// (`DeltiqActivities.TimedWorkoutIntents.swift`, Task 2) - dieses Target hat
/// kein SPM-Bundle fuer `DeltiqActivities`, der Lookup laeuft deshalb ueber die
/// Standard-`.main`-Bundle-Aufloesung, die zur Laufzeit auf DIESEN Prozess
/// (die Extension) zeigt: `App/DeltiqWidgets/Localizable.xcstrings` traegt die
/// drei Titel-Strings seit Review-Fix 6 als eigene Keys (gleiches Muster wie
/// `LogWaterIntent.title`, siehe dortigen Catalog-Kommentar).
///
/// **Hoehe:** iOS kuerzt eine Live Activity auf dem Sperrbildschirm ab 160 pt. Das
/// Layout bleibt deshalb flach: Format, Tagesname, Zustand und (ab Task 4) der
/// Pause-/Weiter-/Ueberspringen-Knopf teilen sich EINE Kopfzeile, der Zaehler steht
/// neben der Uhr, der Fortschrittsbalken hat keine eigenen Beschriftungen (die
/// Standardform des Balkens haengt sonst einen zweiten, selbst zaehlenden Text
/// darunter) - rund 110-115 pt (vor Task 4: rund 105 pt - der Knopf macht die
/// Kopfzeile hoeher als reiner Caption-Text; Schaetzwert aus Screenshots, nicht
/// gemessen), beim EMOM mit den Uebungen rund 145-150 pt (vor Task 4: rund 140 pt).
/// Die Schriftgroesse (Dynamic Type) ist nach oben begrenzt: Noch groessere Stufen
/// schoeben den EMOM ueber die Grenze, und abgeschnitten wird dann gerade die Uebung
/// der naechsten Minute. Die neue EMOM-Reserve bis 160 pt ist durch den Knopf etwas
/// knapper geworden - bei groesseren Dynamic-Type-Stufen noch nicht nachgemessen.
///
/// Dieses 160-pt-Budget gilt fuer den SPERRBILDSCHIRM. Nach Apples eigener
/// HIG-Tabelle (von einem Reviewer nachgeschlagen) gilt fuer die Dynamic-Island-
/// Erweiterung auf diesem Geraet derselbe 84-160-pt-Bereich wie fuer den
/// Sperrbildschirm - kein eigenes, engeres Budget. Der Unterschied liegt im
/// Layout, nicht im Budget: Der Sperrbildschirm setzt den Knopf in die ohnehin
/// vorhandene Kopfzeile (siehe oben), die Dynamic-Island-Erweiterung
/// (`TimedIslandBottom`) haengt ihn stattdessen als ZUSAETZLICHE Zeile unten an
/// Uhr + Uebungszeilen an - das kostet mehr von demselben Budget. Mit dem neuen
/// Knopf (Task 4) wurde das beim EMOM (Uhr + zwei Uebungszeilen + Knopf)
/// sichtbar zu knapp, der Knopf wurde am unteren Rand abgeschnitten (per
/// Screenshot-Vergleich mit AMRAP gefunden, zweimal reproduziert). Behoben durch
/// `TimedExerciseLines(..., showNext: false)` (nur die laufende Uebung, nicht
/// auch die naechste) und engeren VStack-Abstand, beides NUR in
/// `TimedIslandBottom` - der Sperrbildschirm zeigt weiterhin beide Uebungen.
/// Gemessen (Screenshot, 3x-Skalierung, Pixel-Spalte abseits der Eckrundung):
/// EMOM-Karte danach rund 154 pt, AMRAP rund 133 pt - beide unter 160 pt, aber
/// beim EMOM mit nur rund 6 pt Reserve.
///
/// **Veraltet:** Bleibt das Update aus (App beendet, Hintergrund-Audio aus),
/// markiert iOS den Inhalt zum `staleDate` als veraltet (`context.isStale`). Dann
/// zeigt das Widget nur noch, was das System allein richtig weiterzaehlt: die
/// Gesamtzeit des Laufs. Eine eingefrorene Minute oder Runde waere gelogen. Auch
/// der Knopf verschwindet dann (`TimedLook.controlsEligible`): schreibt die App
/// schon nicht mehr mit, liefe ein Tipp ohnehin ins Leere.
struct TimedWorkoutLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TimedWorkoutAttributes.self) { context in
            TimedLockScreenView(context: context)
                .widgetURL(DeltiqDeepLink.activeWorkout)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    TimedFormatLabel(context: context, scheme: .dark)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if !TimedLook.isOutdated(context) {
                        Text(context.state.texts.status)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    TimedIslandBottom(context: context)
                }
            } compactLeading: {
                Image(systemName: TimedLook.icon(context.attributes.format))
                    .foregroundStyle(TimedLook.accent(context, .dark))
                    .accessibilityLabel(Text(verbatim: TimedLook.spokenState(context)))
            } compactTrailing: {
                TimedCompactClock(context: context)
            } minimal: {
                Image(systemName: TimedLook.icon(context.attributes.format))
                    .foregroundStyle(TimedLook.accent(context, .dark))
                    .accessibilityLabel(Text(verbatim: TimedLook.spokenState(context)))
            }
            // Tap -> fitnessapp://workout/active (URL-Schema steht in der Info.plist der App).
            .widgetURL(DeltiqDeepLink.activeWorkout)
            .keylineTint(TimedLook.accent(context, .dark))
        }
    }
}

// MARK: - Aussehen

private enum TimedLook {

    static func icon(_ format: WorkoutTimeFormat) -> String {
        switch format {
        case .amrap:   return "flame.fill"
        case .emom:    return "timer"
        case .forTime: return "stopwatch.fill"
        case .circuit: return "arrow.triangle.2.circlepath"
        case .enduranceIntervals: return "figure.run"
        }
    }

    /// Veraltet = iOS hat den Inhalt als veraltet markiert UND er ist nicht schon der
    /// Endstand (der bleibt gueltig, die Uhr steht ohnehin).
    static func isOutdated(_ context: ActivityViewContext<TimedWorkoutAttributes>) -> Bool {
        context.isStale && context.state.content.phase != .finished
    }

    /// `scheme`: die der Fläche. Auf heller Karte die dunklen Töne; die Insel ist immer dunkel.
    static func accent(_ context: ActivityViewContext<TimedWorkoutAttributes>, _ scheme: ColorScheme) -> Color {
        let orange: Color = scheme == .dark ? .orange : deltiqOrangeInk(scheme)
        if isOutdated(context) { return orange }
        switch context.state.content.phase {
        // .paused teilt sich die Farbe mit .running: ein eigener Pausen-Akzent waere
        // rein kosmetisch - der Pause-/Weiter-Knopf selbst (TimedControlButtons)
        // zeigt den Zustand schon eindeutig (Bild wechselt zwischen Pause/Play).
        case .running, .paused: return orange
        case .rest:             return WidgetInk.cyan(scheme)
        case .finished:         return WidgetInk.green(scheme)
        }
    }

    /// Für VoiceOver an den Symbolen der Insel, sonst liest es den Namen des Symbols.
    static func spokenState(_ context: ActivityViewContext<TimedWorkoutAttributes>) -> String {
        let format = context.attributes.formatName
        return isOutdated(context) ? format : "\(format), \(context.state.texts.phase)"
    }

    /// Ob ueberhaupt ein Pause-/Weiter-/Ueberspringen-Knopf infrage kommt - UND ob
    /// einer fuer die aktuelle Phase existiert: nie bei Ausdauer-Intervallen (eigener
    /// Player, `EnduranceIntervalPlayerView`, beobachtet `WorkoutIntentRelay` nicht -
    /// ein Tipp liefe ins Leere, siehe Task-3-Bericht), nie wenn der Inhalt veraltet
    /// ist (dann schreibt die App schon nicht mehr mit - derselbe Grund, aus dem
    /// `isOutdated` auch Fortschrittsbalken und Uebungszeilen abschaltet), nie bei
    /// `.finished` und bei `.rest` nur fuer Zirkel (die einzige Formate mit einer
    /// Rest-Phase). Der Aufrufer prueft das VOR dem Einbinden von
    /// `TimedControlButtons` (`if controlsEligible(...) { TimedControlButtons(...) }`),
    /// nicht nur innerhalb davon: Ein immer eingebundenes, aber manchmal leeres Kind
    /// reserviert in einem HStack trotzdem seinen Spacing-Abstand (sonst eine Luecke
    /// neben dem rechtsbuendigen Zustandstext), ein ganz weggelassenes Kind nicht.
    static func controlsEligible(_ context: ActivityViewContext<TimedWorkoutAttributes>) -> Bool {
        guard !isOutdated(context), context.attributes.format != .enduranceIntervals else {
            return false
        }
        switch context.state.content.phase {
        case .running, .paused: return true
        case .rest:             return context.attributes.format == .circuit
        case .finished:         return false
        }
    }
}

// MARK: - Uhr

/// Die grosse Uhr: je nach Format ein Countdown, eine hochzaehlende Uhr oder (am
/// Ende) eine stehende Zeit. Veraltet: die Gesamtzeit des Laufs.
private struct TimedClockText: View {
    let context: ActivityViewContext<TimedWorkoutAttributes>

    var body: some View {
        let content = context.state.content
        if TimedLook.isOutdated(context) {
            overallClock(content)
        } else {
            primaryClock(content)
        }
    }

    @ViewBuilder
    private func primaryClock(_ content: TimedLiveContent) -> some View {
        switch content.clock {
        case .countdown:
            if let range = content.clock.countdownRange {
                Text(timerInterval: range, countsDown: true)
            }
        case .countUp(let since):
            Text(since, style: .timer)
        case .frozen(let seconds):
            Text(TimedLiveContent.clockText(seconds: seconds))
        }
    }

    @ViewBuilder
    private func overallClock(_ content: TimedLiveContent) -> some View {
        if let range = content.overallRange {
            Text(timerInterval: range, countsDown: true)
        } else {
            Text(content.runStart, style: .timer)
        }
    }
}

/// Fortschrittsbalken der laufenden Zeitspanne (Gesamtzeit, Minute oder Pause) -
/// nur dort, wo das System ihn selbst fuehren kann.
private struct TimedProgressBar: View {
    let context: ActivityViewContext<TimedWorkoutAttributes>
    let scheme: ColorScheme

    var body: some View {
        if !TimedLook.isOutdated(context),
           context.state.content.phase != .finished,
           let range = context.state.content.clock.countdownRange {
            ProgressView(timerInterval: range, countsDown: true) {
                EmptyView()
            } currentValueLabel: {
                EmptyView()
            }
            .tint(TimedLook.accent(context, scheme))
        }
    }
}

// MARK: - Sperrbildschirm

private struct TimedLockScreenView: View {
    let context: ActivityViewContext<TimedWorkoutAttributes>

    var body: some View {
        ActivityCard { scheme in card(scheme) }
    }

    @ViewBuilder
    private func card(_ scheme: ColorScheme) -> some View {
        let texts = context.state.texts
        let accent = TimedLook.accent(context, scheme)
        let outdated = TimedLook.isOutdated(context)
        VStack(alignment: .leading, spacing: 4) {
            // Kopfzeile: Format, Tagesname, Zustand, Knopf - in einer Zeile spart es
            // Hoehe. Bei knappem Platz kuerzt sich der Tagesname zuerst (Format, Zustand
            // und Knopf haben Vorrang): `lineLimit(1)` faengt das mit einer Ellipse ab,
            // nicht mit einem falschen Render wie bei einem lebenden Timer. Der Knopf
            // sitzt deshalb hier und NICHT in der Uhr-Zeile direkt darunter - dort gibt
            // es keine Reserve-Darstellung, die genauso harmlos waere.
            //
            // Hinweis, kein Beleg fuer diesen Platzierungsgrund: `TimedClockText` zeigt
            // auf dem gesperrten Sperrbildschirm waehrend `.running` "M:--" statt voller
            // Sekunden (macbox-Screenshots, Task 4) - sowohl MIT Knopf in dieser Zeile
            // als auch NACHDEM er hierher verschoben wurde, also unabhaengig von dieser
            // Platzierung. Vermutlich ein Systemverhalten von `Text(timerInterval:)` auf
            // dem (simulierten) Sperrbildschirm, nicht Teil dieser Aufgabe - siehe
            // Task-4-Bericht, Abschnitt "Offene Beobachtung".
            HStack(spacing: 8) {
                TimedFormatLabel(context: context, scheme: scheme)
                    .layoutPriority(1)
                Text(context.attributes.dayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                if !outdated {
                    Text(texts.phase)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(accent)
                        .layoutPriority(1)
                }
                if TimedLook.controlsEligible(context) {
                    TimedControlButtons(context: context, scheme: scheme)
                }
            }

            // Uhr links, Zaehler (Runden / Minute / Kaesten) rechts daneben - der Knopf
            // ist bewusst NICHT hier (siehe Kommentar oben).
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                TimedClockText(context: context)
                    .font(.system(size: 36, weight: .bold, design: .monospaced))
                    .foregroundStyle(accent)
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !outdated {
                    Text(texts.status)
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }

            TimedProgressBar(context: context, scheme: scheme)

            if !outdated {
                TimedExerciseLines(context: context)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

/// Symbol + Name des Formats ("AMRAP", "Auf Zeit", ...).
private struct TimedFormatLabel: View {
    let context: ActivityViewContext<TimedWorkoutAttributes>
    let scheme: ColorScheme

    var body: some View {
        Label(context.attributes.formatName, systemImage: TimedLook.icon(context.attributes.format))
            .font(.headline)
            .foregroundStyle(TimedLook.accent(context, scheme))
            .lineLimit(1)
    }
}

/// EMOM: Uebung der laufenden Minute, darunter die naechste. Bei allen anderen
/// Formaten (und im Endstand) leer.
///
/// `showNext` ist `false` nur fuer die Dynamic-Island-Erweiterung
/// (`TimedIslandBottom`): Deren untere Region ist knapper als der
/// Sperrbildschirm (eigenes Hoehenbudget, siehe Apples HIG-Tabelle fuer
/// Live Activities), und zusammen mit der Uhr und dem Knopf (ab Task 4) reichte
/// der Platz beim EMOM nicht mehr fuer alle drei - der Knopf wurde dort sichtbar
/// abgeschnitten (gefunden per Screenshot-Vergleich AMRAP/EMOM, nicht nur
/// vermutet). Die naechste Uebung faellt dort weg, die laufende bleibt: Auf dem
/// Sperrbildschirm ist weiterhin Platz fuer beide (`showNext` dort beim Standard
/// `true`).
private struct TimedExerciseLines: View {
    let context: ActivityViewContext<TimedWorkoutAttributes>
    var showNext: Bool = true

    var body: some View {
        let content = context.state.content
        if content.phase == .running || content.phase == .paused, let current = content.currentExercise {
            VStack(alignment: .leading, spacing: 2) {
                Text(current)
                    .font(.headline)
                    .lineLimit(1)
                if showNext, let next = content.nextExercise {
                    Text(verbatim: "\(context.state.texts.nextLabel): \(next)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }
}

// MARK: - Knopf (Sperrbildschirm + Dynamic Island expandiert, geteilt)

/// Pause/Weiter/Ueberspringen - hoechstens einer gleichzeitig sichtbar:
/// `.running`, `.paused` und `.rest` schliessen sich in `TimedLiveContent.Phase`
/// gegenseitig aus. Das HStack dient nur dem Layout, nicht dem gleichzeitigen
/// Anzeigen mehrerer Knoepfe.
///
/// Der Aufrufer entscheidet VOR dem Einbinden dieser View, ob ueberhaupt ein Knopf
/// infrage kommt (`if TimedLook.controlsEligible(context) { TimedControlButtons(...) }`,
/// siehe dort) - nicht diese View selbst. Dadurch faellt `TimedControlButtons`
/// fuer `.finished`, ein veraltetes Ergebnis, Ausdauer-Intervalle oder Rest ausserhalb
/// Zirkel ganz aus dem umgebenden HStack/VStack heraus, statt nur unsichtbar, aber
/// trotzdem als Kind mit eigenem Spacing-Abstand drin zu bleiben. Der `default`-Zweig
/// unten ist deshalb im Normalfall unerreichbar - reine Erschoepfungs-/Absicherung.
///
/// Modul-qualifizierte Intent-Namen (`DeltiqActivities.PauseWorkoutIntent` usw.),
/// nicht die blossen Typnamen: Apples eigenes `AppIntents`-Framework deklariert
/// fuer die Action-Taste der Apple Watch bereits eigene, unabhaengige Typen
/// `PauseWorkoutIntent`/`ResumeWorkoutIntent` (`SystemIntent`, nichts mit Live
/// Activities zu tun). Dieses Dateitarget importiert `AppIntents` selbst (fuer
/// `Button(intent:)`), also waeren beide gleichnamigen Typen ohne Qualifizierung
/// sichtbar - Swift loest das zwar durch Modul-lokalen Vorrang eindeutig auf,
/// aber nicht "durch Glueck" verlassen, siehe Task-2-Bericht.
private struct TimedControlButtons: View {
    let context: ActivityViewContext<TimedWorkoutAttributes>
    let scheme: ColorScheme

    var body: some View {
        if #available(iOS 17.0, *) {
            HStack(spacing: 12) {
                switch context.state.content.phase {
                case .running:
                    Button(intent: DeltiqActivities.PauseWorkoutIntent()) {
                        Label {
                            Text(DeltiqActivities.PauseWorkoutIntent.title)
                        } icon: {
                            Image(systemName: "pause.fill")
                        }
                        .labelStyle(.iconOnly)
                    }
                    .accessibilityIdentifier("timedWorkout.pauseButton")
                case .paused:
                    Button(intent: DeltiqActivities.ResumeWorkoutIntent()) {
                        Label {
                            Text(DeltiqActivities.ResumeWorkoutIntent.title)
                        } icon: {
                            Image(systemName: "play.fill")
                        }
                        .labelStyle(.iconOnly)
                    }
                    .accessibilityIdentifier("timedWorkout.resumeButton")
                case .rest where context.attributes.format == .circuit:
                    Button(intent: DeltiqActivities.SkipPhaseIntent()) {
                        Label {
                            Text(DeltiqActivities.SkipPhaseIntent.title)
                        } icon: {
                            Image(systemName: "forward.fill")
                        }
                        .labelStyle(.iconOnly)
                    }
                    .accessibilityIdentifier("timedWorkout.skipButton")
                default:
                    EmptyView()
                }
            }
            .buttonStyle(.bordered)
            .tint(TimedLook.accent(context, scheme))
            // Sonst koennte die Schriftfarbe der Karte die Symbole faerben.
            .foregroundStyle(TimedLook.accent(context, scheme))
        }
    }
}

// MARK: - Dynamic Island

private struct TimedIslandBottom: View {
    let context: ActivityViewContext<TimedWorkoutAttributes>

    var body: some View {
        // spacing: 2 statt 4 (vor Task 4 genuegte 4, siehe oben): etwas mehr
        // Reserve fuer den neuen Knopf, zusaetzlich zum gekuerzten `showNext:
        // false` bei den Uebungszeilen.
        VStack(spacing: 2) {
            TimedClockText(context: context)
                .font(.system(size: 36, weight: .bold, design: .monospaced))
                .foregroundStyle(TimedLook.accent(context, .dark))
                .monospacedDigit()
                .multilineTextAlignment(.center)
            if !TimedLook.isOutdated(context) {
                TimedExerciseLines(context: context, showNext: false)
            }
            if TimedLook.controlsEligible(context) {
                TimedControlButtons(context: context, scheme: .dark)
            }
        }
        // Review-Fix 5: derselbe Deckel wie `TimedLockScreenView` oben (Zeile
        // ~298) - ohne ihn klippt diese Ansicht bei groesseren
        // Bedienungshilfen-Textgroessen wieder, gleicher Grund wie dort.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

/// Kompakt rechts: die Uhr - im Endstand statt dessen ein Haken (eine stehende Uhr
/// auf null in der Insel liest sich wie ein Fehler).
private struct TimedCompactClock: View {
    let context: ActivityViewContext<TimedWorkoutAttributes>

    var body: some View {
        if context.state.content.phase == .finished {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .accessibilityLabel(Text(verbatim: context.state.texts.phase))
        } else {
            TimedClockText(context: context)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: 52)    // verhindert Wackeln beim Sekundenwechsel
        }
    }
}
