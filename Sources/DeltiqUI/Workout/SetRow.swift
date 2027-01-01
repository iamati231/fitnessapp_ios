#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import SwiftUI
import SwiftData
import DeltiqCore
import DeltiqData
#if canImport(UIKit)
import UIKit
#endif

/// Single row inside an `ExerciseCard` — represents one planned set of an exercise.
///
///   - Strength + Cardio: kompaktes Single-Line-Layout
///     `[Satz #] [kg-Input] [Wdh-Input] [Spacer] [RIR-Kapsel] [Checkmark-Icon]`
///     plus optional ausklappbarem RIR-Regler darunter (nur bei Bedarf, kein
///     fester Platzverbrauch mehr fuer ruhende Saetze).
///   - Tap auf einen completed-Set → ExerciseLog wird geloescht, Row wechselt
///     zurueck in den editierbaren Status (Tippfehler-Korrektur).
///   - Time-based (Plank, Wall Sit, etc.): eigener Flow mit Countdown-Overlay
///     + Live-Hold-Timer. Per-Sekunde-Beeps bei 3/2/1, GO-Sound
///     bei Erreichung der Ziel-Zeit.
@available(iOS 17.0, macOS 14.0, *)
struct SetRow: View {
    let setIndex: Int
    let exercise: Exercise
    /// P8 Stufe-2 (Session-Inhaltsvertrag, Wiederaufnahme-Isolation): der
    /// zum Session-Start (bzw. durch In-Session-Edits) eingefrorene Stand
    /// dieser Übung. Steuert ALLE "Satzvorgaben" (Cardio-/Time-Based-
    /// Klassifikation, Ziel-Reps/-RIR/-Distanz/-Dauer, Hold-Sekunden) —
    /// NIE die jeweils aktuellen Live-Felder von `exercise`, die durch eine
    /// externe Bearbeitung während die Session offen ist abweichen könnten.
    /// `exercise` bleibt ausschließlich für Logging-Identität, Lock-Keys
    /// und Felder außerhalb des Snapshot-Vertrags (Equipment/Barbell-
    /// Erkennung, `suggestedWeight`) maßgeblich.
    let content: TrainingDayContentSnapshot.ExerciseEntry
    let session: WorkoutSession
    let existingLog: ExerciseLog?
    let previousLog: ExerciseLog?
    let current5kReferenceSeconds: Int?
    /// Fix I-2 (Final-Review, Round 2), korrigiert in Fix-Runde 2: `true`
    /// fuer `session.day?.plan?.generationSource != .manual` (ODER
    /// `.planBuilder` ODER `.cardioCoach`), `false` fuer `.manual`
    /// (Template-instanziiert) ODER unbekannte Quelle (`nil`). Reine
    /// `== .cardioCoach`-Gate (erste Fassung) war zu eng: die beiden echten
    /// Coach-Pfade (Onboarding, `PlanBuilderView`-Assistent) stempeln
    /// `generationSource == .planBuilder`, nicht `.cardioCoach` (das steht
    /// nur auf den "separaten neuen Plan erzeugen"-Fallback-Pfaden in
    /// `CardioFeasibilityCardModel`) - mit der zu engen Gate haette die
    /// Ziel-Pace fuer fast alle echten Nutzer nie angezeigt. `.manual`
    /// (Template-Plaene, `ProgramTemplates.swift`) bleibt ausgeschlossen,
    /// weil dort Uebungen namens "Long Run" eine komplett andere,
    /// nicht-Tempo-Bedeutung tragen.
    let isGeneratorPlan: Bool
    /// Log des Satzes DIREKT DARUEBER in DIESER Session. Dient als
    /// Seed-Quelle fuer dynamisch hinzugefuegte Saetze ("+ Satz") — der neue
    /// Satz erbt Gewicht/Reps/RIR vom darueberliegenden. `nil` fuer den
    /// ersten Satz oder wenn der Satz darueber noch nicht geloggt ist.
    var seedLog: ExerciseLog? = nil
    /// Optionaler Delete-Hook. Non-nil → Long-Press-ContextMenu mit
    /// "Satz entfernen". Der Parent (ExerciseCard) loescht den Log, reindext
    /// die verbleibenden Saetze und dekrementiert `exercise.sets`.
    var onRequestDelete: (() -> Void)? = nil
    /// Session-Lock fuer time-based Halte-Timer auf
    /// **Set-Ebene** (Exercise × setIndex). Nil = Slot frei. Die SetRow
    /// setzt diesen Slot in `startCountdown()`, raeumt ihn in
    /// `stopHoldAndLog()` wieder ab. Andere Rows (same exercise different
    /// set, ODER cross-exercise) lesen den Slot fuer ihren Disabled-Hint.
    @Binding var activeTimedSet: ActiveTimedSetID?
    /// UX-203: Markiert die "naechste anstehende" Set-Row in der Card.
    /// Genau ein Set in jeder ExerciseCard ist aktiv (der erste mit
    /// `existingLog == nil`). Wenn alle Sets completed sind oder dieser
    /// Set später kommt, bleibt das false — die Row rendert dann im
    /// neutralen "upcoming"-Style.
    let isActiveSet: Bool
    /// Called when the user taps the checkmark on an editable row.
    let onLogged: (LoggedSetValues) -> Void
    /// Called when the user taps a completed row to revert it back to editable.
    /// Parent (ExerciseCard) is responsible for deleting the corresponding
    /// `ExerciseLog` from the model context.
    let onUnlog: () -> Void

    @State private var weight: Double?
    @State private var reps: Int = 0
    @State private var rir: Float = 2.0
    @State private var didInit = false
    @State private var rirExpanded = false

    /// DEL-058 Cardio-State. Wird nur initialisiert + befuellt wenn die
    /// Uebung `.isCardio == true` ist; ansonsten bleiben die Felder leer.
    @State private var cardioDistanceText: String = ""
    @State private var cardioDurationText: String = ""

    /// Was `initializeOnce` ohne Entwurf gezeigt haette: nur was davon abweicht, ist getippt.
    @State private var prefilled: SetDrafts<PersistentIdentifier>.Values?

    @State private var holdState: HoldState = .idle
    @State private var holdTimer: Timer?
    /// Audit S5-04: die Haltedauer kommt aus der Uhrzeit, nicht aus gezaehlten Takten - im
    /// Hintergrund und bei gesperrtem Bildschirm steht der Takt.
    @State private var holdClock = PausableTimerState()

    @AppStorage("pref_timer_sound") private var timerSoundEnabled: Bool = true
    @AppStorage("pref_timer_haptics") private var timerHapticsEnabled: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ScaledMetric(relativeTo: .title2) private var checkmarkIconSize: CGFloat = 28

    @State private var showingPlatePopover = false
    @AppStorage("weight_unit") private var weightUnitRaw: String = "kg"
    @AppStorage("pref_bar_weight_kg") private var barWeightKgRaw: Double = 20
    @AppStorage("showRirTooltips") private var showRirTooltips: Bool = true

    enum HoldState: Equatable {
        case idle
        case countingDown(secondsLeft: Int)
        case holding(elapsedSeconds: Int)
    }

    /// Korrektur post-Review (RIR strukturell statt komprimiert): EINE
    /// gemeinsame Quelle fuer die Spaltenbreiten der Satz-Zeile UND der
    /// Header-Zeile in `ExerciseCard` — verhindert, dass beide unabhaengig
    /// gepflegte Zahlenpaare auseinanderdriften.
    ///
    /// Korrektur post-Review (Nachbesserung): `weightWidth`/`repsWidth`
    /// bezeichnen jetzt explizit die TATSAECHLICHE AEUSSERE Breite der
    /// sichtbaren Box (Feld-Innenbreite + beidseitiges Padding), nicht nur
    /// die Feld-Innenbreite. `weightInput`/`repsInput` wenden NACH ihrem
    /// `.frame(width:)` noch `.padding(.horizontal: fieldHorizontalPadding)`
    /// an — die vorherige Fassung reservierte im Header nur die
    /// Feld-Innenbreite (56/48pt) fuer eine tatsaechlich 72/64pt breite Box,
    /// wodurch Header- und Satzzeilen-Spalten nicht deckungsgleich waren.
    /// `weightFieldWidth`/`repsFieldWidth` bleiben als interne Werte fuer
    /// `weightInput`/`repsInput` selbst erhalten; fuer JEDE
    /// Spalten-Ausrichtung (Header, `ViewThatFits`-Breitenvergleich) gilt
    /// ausschliesslich `weightWidth`/`repsWidth`.
    internal enum SetRowColumns {
        static let setNumberWidth: CGFloat = 24
        static let weightFieldWidth: CGFloat = 56
        static let repsFieldWidth: CGFloat = 48
        /// Zusaetzliches horizontales Padding, das `weightInput`/
        /// `repsInput` NACH ihrem `.frame(width:)` noch anwenden.
        static let fieldHorizontalPadding: CGFloat = 8
        static let weightWidth: CGFloat = weightFieldWidth + 2 * fieldHorizontalPadding
        static let repsWidth: CGFloat = repsFieldWidth + 2 * fieldHorizontalPadding
        static let plateWidth: CGFloat = 22
        /// Mindestbreite des RIR-Werts (Text + Padding) — ueber
        /// `RIRValueTextStyle` von Kapsel UND Header-Label GEMEINSAM
        /// genutzt (gleicher Code statt zwei unabhaengig gepflegter
        /// Stylings), damit beide bei JEDER Dynamic-Type-Stufe exakt
        /// gleich breit bleiben. Anhand der `.caption`-monospacedDigit-
        /// Schriftmetrik fuer den laengsten gueltigen Wert ("4,5", 3
        /// Zeichen) plus 14pt Padding GERECHNET, nicht an einem echten
        /// Geraet GEMESSEN (Geraetepruefung bleibt offen).
        static let rirWidth: CGFloat = 44
        /// Bewusst KEIN statischer Wert fuer die Checkmark-Spalte hier —
        /// das echte Icon skaliert via `@ScaledMetric` mit Dynamic Type,
        /// ein `enum` kann keine Environment-abhaengigen Werte halten.
        /// `ExerciseCard` deklariert stattdessen dieselbe `@ScaledMetric`
        /// (gleiche Basis, gleiches `relativeTo`) wie `SetRow.
        /// checkmarkIconSize`, siehe dort.
        static let spacing: CGFloat = 6
        /// Einzug fuer RIR-Regler/„letztes Mal"-Zeile unter der Eingabezeile
        /// — Satznummer-Spalte + ein Spacing, damit sie unter dem
        /// Dateninhalt (nicht der Satznummer) beginnen.
        static let secondaryLineIndent: CGFloat = setNumberWidth + spacing
        /// Runde 10 (Spaltenuebersicht-Layout): moderater Einzug zwischen
        /// Satznummer- und Gewicht-Spalte, damit Gewicht+Wdh als Gruppe
        /// erkennbar von der Satznummer abgesetzt sind. Wirkt als fixer
        /// `Color.clear`-Spacer VOR `weightInput`/dem Gewicht-Spaltenkopf —
        /// RIR-Spalte (`rirWidth`) bleibt davon unberuehrt, der zusaetzliche
        /// Platz wird vom `Spacer` vor der RIR-Kapsel aufgefangen.
        static let weightGroupLeadingInset: CGFloat = 10
    }

    /// Geteilte Schrift-/Breitenvorgabe fuer den reinen RIR-Wert-Text. Von
    /// `rirCapsule` UND `ExerciseCard.fullSetRowColumnHeader`s "RIR"-Label
    /// genutzt — EIN Code-Pfad statt zwei unabhaengig gepflegter Stylings,
    /// die bei Dynamic-Type-Aenderungen sonst hätten auseinanderlaufen
    /// können. Enthaelt bewusst KEINE Farbe/kein Background (unterscheiden
    /// sich je Call-Site).
    internal struct RIRValueTextStyle: ViewModifier {
        func body(content: Content) -> some View {
            content
                .font(.caption.weight(.semibold).monospacedDigit())
                .fixedSize()
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .frame(minWidth: SetRowColumns.rirWidth)
        }
    }

    private var isCompleted: Bool { existingLog != nil }

    /// Explizite Drei-Wege-Verzweigung der UI nach Uebungs-
    /// Kategorie. Cardio gewinnt VOR TimeBased — falls jemals jemand
    /// versehentlich beide Flags setzt, soll lieber Cardio-Eingabe
    /// erscheinen (sonst sucht der User vergeblich nach Distanz-Feld).
    ///
    /// Vier konzeptionelle Modi nach Ticket:
    ///   1. Cardio (Run/Bike) → CardioSetRow (Distanz/Dauer/Pace)
    ///   2. TimeBased (Plank/Wall-Sit) → Hold-Timer-Card mit Countdown
    ///   3. Bodyweight → Strength-UI mit BW-Placeholder (DEL-045-Update,
    ///      kein eigener Branch — der "kg"-Input ist optional und nimmt
    ///      `nil` als "Bodyweight" entgegen)
    ///   4. Strength (Standard) → compactSetRow mit kg + Wdh
    var body: some View {
        if let onRequestDelete {
            rowBody.contextMenu {
                Button(role: .destructive, action: onRequestDelete) {
                    Label {
                        Text("active.set.remove", bundle: .module)
                    } icon: {
                        Image(systemName: "trash")
                    }
                }
            }
        } else {
            rowBody
        }
    }

    @ViewBuilder
    private var rowBody: some View {
        if content.isCardio {
            cardioSetRow
                .onAppear { initializeOnce() }
                .onChange(of: typedValues) { _, values in rememberDraft(values) }
        } else if content.isTimeBased {
            timeBasedSetView
                .onAppear { initializeOnce() }
                .onDisappear {
                    // Audit S5-04: die Uhr anhalten, sonst zaehlt die Abwesenheit als Haltezeit.
                    holdClock.pause()
                    if case .holding = holdState {
                        holdState = .holding(elapsedSeconds: heldSeconds())
                    }
                    invalidateHoldTimer()
                    // Ohne dies bleibt `activeTimedSet` fuer
                    // den Rest der Session auf dieser Zeile stehen, wenn sie
                    // waehrend eines laufenden Holds verschwindet (z.B. die
                    // Uebung wird im Ad-Hoc-Workout geloescht) - danach kann
                    // KEINE zeitbasierte Uebung mehr starten
                    // (`isBlockedByOtherTimedExercise` bleibt dauerhaft
                    // `true`). Identity-checked, daher gefahrlos auch beim
                    // gewoehnlichen Wegblaettern aufzurufen.
                    releaseTimedExerciseLockIfHeld()
                }
        } else {
            compactSetRow
                .onAppear { initializeOnce() }
                .onChange(of: typedValues) { _, values in rememberDraft(values) }
        }
    }

    // MARK: - DEL-045 Compact Set Row (Strength + Cardio)

    /// P4a Round 3 (Swipe-Fix, UIKit escape hatch): gemeinsamer Wrapper fuer
    /// Strength- UND Cardio-Eingabezeile. Zwei reine-SwiftUI-Versuche sind
    /// gescheitert: `.simultaneousGesture` (Runde 1 — laut Report des
    /// Vorgaengers: 3 Rechts-Wische auf Set-Zeilen loggten nichts, die
    /// `TabView(.page)` blaetterte stattdessen um) und `.highPriorityGesture`
    /// mit `.global`-Koordinatenraum plus explizitem `contentShape` (Runde 2
    /// — selbst instrumentiert und per `macbox ui swipe` verifiziert: das
    /// `DragGesture`s `onChanged` blieb in jedem Testfall komplett stumm).
    /// SwiftUIs Gesten-Prioritaet verhandelt nur zwischen Gesten, die SwiftUI
    /// selbst kennt — sie hat keinen Hebel auf das opake `UIScrollView`
    /// hinter `TabView(.page)` bzw. der Card-`ScrollView`.
    ///
    /// `swipeToLogRow` haengt deshalb jetzt `SwipeToLogAnchor` (siehe dort)
    /// per `.background(...)` an — eine unsichtbare, interaktionslose UIKit-
    /// Bruecke. Sie dient nur als Koordinatenreferenz (ihre `bounds` sagen
    /// "das ist meine Zeile gerade") und als Ausgangspunkt, um beide Ancestor-
    /// `UIScrollView`s zu finden; die eigentliche `RightSwipeGestureRecognizer`-
    /// Instanz wird NICHT an ihr selbst angehaengt (ein `.background`-Sibling
    /// ist kein Ancestor der davorliegenden `TextField`s/Buttons — ein darauf
    /// startender Wisch wuerde sie nie erreichen, empirisch bestaetigt),
    /// sondern direkt am naechsten Ancestor-`UIScrollView`, gefiltert per
    /// `shouldReceive touch:` auf die aktuellen Bounds dieser einen Zeile
    /// (siehe `SwipeAnchorView`/`RightSwipeGestureRecognizer`-Doku). Jede
    /// Ancestor-Scrollview bekommt zusaetzlich per
    /// `panGestureRecognizer.require(toFail:)` die Weisung, auf unsere Geste
    /// zu warten.
    ///
    /// Der `.background(...)`-Anchor selbst ist IMMER angehaengt (Fix nach
    /// Review: ein bedingtes `if isCompleted {...} else {...}` hier aenderte
    /// SwiftUIs `_ConditionalContent`-Typ der GESAMTEN Zeile bei jedem
    /// `isCompleted`-Wechsel — Teardown+Neuaufbau aller TextFields/Buttons/
    /// des Checkmark-Buttons selbst, genau in dem Moment, in dem
    /// `performCheckmarkLog` dessen Spring-Animation per `withAnimation`
    /// startet). Ob die Geste aktuell aktiv ist, steuert stattdessen
    /// `SwipeToLogAnchor.isEnabled` -> `UIGestureRecognizer.isEnabled`
    /// (siehe dort): `true` nur wenn `!isCompleted`. Eine abgeschlossene
    /// Zeile hat dadurch effektiv GAR KEINE konkurrierende Geste mehr (ein
    /// deaktivierter Recognizer empfaengt keine Touches), ohne dass sich die
    /// View-Hierarchie selbst veraendert.
    @ViewBuilder
    private func swipeToLogRow<RowContent: View>(_ content: RowContent) -> some View {
        content
            .background(
                SwipeToLogAnchor(isEnabled: !isCompleted) {
                    guard canLog else { return }
                    performCheckmarkLog()
                }
            )
    }

    /// Korrektur post-Review (RIR strukturell statt komprimiert): Spalten-
    /// Layout statt Text-Kompression. `ViewThatFits` waehlt `singleLineInput
    /// Row`, wenn sie in die verfuegbare Breite passt, sonst automatisch den
    /// zweizeiligen Fallback `twoLineInputRow` (schmale Displays/grosse
    /// Schrift) — ohne manuelle Size-Class-/GeometryReader-Verdrahtung.
    /// Die Spaltenbreiten (`SetRowColumns`) sind dieselben, die `ExerciseCard`
    /// fuer die einmalige Header-Zeile nutzt.
    private var compactSetRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            swipeToLogRow(inputRow)

            if rirExpanded, !isCompleted {
                rirSliderRow
                    .padding(.leading, SetRowColumns.secondaryLineIndent)
                    .transition(.opacity)
            }

            if isActiveSet, let prev = previousLog {
                previousHintLine(prev)
                    .padding(.leading, SetRowColumns.secondaryLineIndent)
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
        .background(
            RoundedRectangle(cornerRadius: isActiveSet ? 12 : 10)
                .fill(rowStateBackground)
        )
        .overlay(alignment: .leading) {
            // UX-203, angepasst: 2pt statt 3pt Brand-Akzent links bei der
            // aktiven Row. Wirkt wie ein "du-bist-hier"-Marker und ist im
            // Dark-Mode auch ohne Background-Tint sichtbar.
            if isActiveSet {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.deltiqOrange)
                    .frame(width: 2)
                    .padding(.vertical, 6)
            }
        }
        .opacity(isCompleted ? 0.55 : 1.0)
        .animation(.easeInOut(duration: 0.2), value: isCompleted)
        .animation(.easeInOut(duration: 0.2), value: isActiveSet)
        .contentShape(Rectangle())
        .onTapGesture {
            if isCompleted {
                withAnimation(.easeInOut(duration: 0.2)) {
                    // Verifikation (Review): `rirExpanded` ueberlebt sonst
                    // einen Log→Unlog-Zyklus (die View-Identitaet bleibt
                    // ueber `structureToken` stabil) - ohne Reset klappt der
                    // Regler nach dem Un-Loggen ungefragt wieder auf, obwohl
                    // der User die Kapsel gar nicht erneut angetippt hat.
                    rirExpanded = false
                    onUnlog()
                }
            }
        }
    }

    private var rowStateBackground: Color {
        if isCompleted { return .clear }
        if isActiveSet { return Color.deltiqOrange.opacity(0.08) }
        return .clear
    }

    private var setNumberColor: Color {
        if isCompleted { return .secondary }
        if isActiveSet { return Color.deltiqOrangeText }
        return .primary
    }

    private var setNumberLabel: some View {
        // DEL-059 + UX-203: Rounded-Design + monospacedDigit fuer
        // konsistente Zahlen-Ausrichtung (sonst springt der Slot zwischen
        // 1-stellig und 2-stellig). Active-Set bekommt Brand-Color,
        // completed bleibt secondary, upcoming primary.
        Text("\(setIndex + 1)")
            .font(.system(size: 16, weight: .bold, design: .rounded).monospacedDigit())
            .foregroundStyle(setNumberColor)
            .frame(width: SetRowColumns.setNumberWidth, alignment: .leading)
    }

    /// Runde 10 (Settings → Training, "bisherige Darstellung" vs.
    /// "Spaltenuebersicht"): waehlt zwischen dem Spalten-Layout (Header-Zeile
    /// lebt in `ExerciseCard.setRowColumnHeader`, siehe dort) und der
    /// klassischen, selbst-beschrifteten Darstellung (`classicInputRow`),
    /// in der jedes Feld seine Beschriftung direkt ueber sich traegt statt
    /// sich auf einen gemeinsamen Spaltenkopf zu verlassen. BEIDE Varianten
    /// nutzen exakt dieselben `@State`-Werte (`weight`/`reps`/`rir`) und
    /// Callbacks (`onLogged`/`onUnlog`) — reines Umschalten der Darstellung,
    /// kein zweites Logging-Modell, kein Datenwechsel.
    @ViewBuilder
    private var inputRow: some View {
        ViewThatFits(in: .horizontal) {
            classicSingleLineRow
            classicTwoLineRow
        }
    }

    /// Geteilte zweite Zeile der schmalen Fallbacks (`twoLineInputRow` UND
    /// `classicTwoLineRow`) — Plate-Button/RIR-Kapsel/Haekchen sind in BEIDEN
    /// Darstellungen identisch, nur Zeile 1 (Gewicht/Wdh) unterscheidet sich.
    private var inputRowSecondaryLine: some View {
        HStack(spacing: SetRowColumns.spacing) {
            Color.clear.frame(width: SetRowColumns.setNumberWidth, height: 1)
                .accessibilityHidden(true)
            plateColumn
            Spacer(minLength: 6)
            // Korrektur post-Review: in diesem Fallback zeigt der Header
            // darueber NUR noch Satz/kg/Wdh (siehe ExerciseCard.
            // reducedSetRowColumnHeader) - "RIR" steht hier deshalb als
            // eigenes, unmittelbar angrenzendes Inline-Label, damit die
            // Kapsel-Bedeutung ohne den (jetzt nicht mehr passenden)
            // Header-Platz eindeutig bleibt.
            Text("set.column.rirLabel", bundle: .module)
                .deltiqLabel()
            rirCapsule
            checkmarkButton
        }
    }

    /// Bevorzugtes Layout: alle Eingaben in einer Zeile. `ViewThatFits`
    /// (siehe `compactSetRow`) faellt automatisch auf `twoLineInputRow`
    /// zurueck, wenn das bei der aktuellen Breite/Schriftgroesse nicht
    /// passt — Kapsel und Plate-Button bleiben in BEIDEN Layouts an
    /// derselben relativen Spalten-Position, keine Springerei beim
    /// Umschalten.
    private var singleLineInputRow: some View {
        HStack(spacing: SetRowColumns.spacing) {
            setNumberLabel
            Color.clear.frame(width: SetRowColumns.weightGroupLeadingInset, height: 1)
                .accessibilityHidden(true)
            weightInput
            repsInput
            plateColumn
            Spacer(minLength: 6)
            rirCapsule
            checkmarkButton
        }
        .frame(minHeight: 44)
    }

    /// Fallback fuer schmale Displays/grosse Dynamic-Type-Stufen: Zahlen-
    /// Eingaben auf Zeile 1, Aufladung/RIR/Haekchen auf Zeile 2 — dieselbe
    /// Spaltenreihenfolge wie `singleLineInputRow`, nur umgebrochen, damit
    /// kein Element abgeschnitten wird oder Auslassungspunkte zeigt.
    private var twoLineInputRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: SetRowColumns.spacing) {
                setNumberLabel
                Color.clear.frame(width: SetRowColumns.weightGroupLeadingInset, height: 1)
                    .accessibilityHidden(true)
                weightInput
                repsInput
                Spacer(minLength: 0)
            }
            inputRowSecondaryLine
        }
    }

    // MARK: - Runde 10 Klassische Darstellung (Settings → Training)

    /// Selbst-beschriftete Variante von `singleLineInputRow`: jedes Feld
    /// traegt seine Einheit/Bezeichnung direkt ueber sich (siehe
    /// `labeledField`), statt sich auf `ExerciseCard.setRowColumnHeader`
    /// zu verlassen — die "bisherige Darstellung" zeigt deshalb bewusst
    /// KEINEN gemeinsamen Spaltenkopf (`ExerciseCard` blendet ihn in diesem
    /// Modus aus). Identischer `weightInput`/`repsInput`/`plateColumn`/
    /// `rirCapsule`/`checkmarkButton` wie im Spalten-Layout — keine zweite
    /// Eingabe-Implementierung.
    private var classicSingleLineRow: some View {
        HStack(spacing: SetRowColumns.spacing) {
            setNumberLabel
            labeledField(weightCaptionText) { weightInput }
            labeledField(repsCaptionText) { repsInput }
            plateColumn
            Spacer(minLength: 6)
            rirCapsule
            checkmarkButton
        }
        .frame(minHeight: 44)
    }

    /// Schmaler Fallback der klassischen Darstellung — gleiche zweite Zeile
    /// wie `twoLineInputRow` (`inputRowSecondaryLine`), nur Zeile 1 traegt
    /// zusaetzlich die Feld-Beschriftungen.
    private var classicTwoLineRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: SetRowColumns.spacing) {
                setNumberLabel
                labeledField(weightCaptionText) { weightInput }
                labeledField(repsCaptionText) { repsInput }
                Spacer(minLength: 0)
            }
            inputRowSecondaryLine
        }
    }

    /// Kleine Caption direkt ueber einem Eingabefeld — das namensgebende
    /// Merkmal der "bisherigen Darstellung" gegenueber dem gemeinsamen
    /// Spaltenkopf der Spaltenuebersicht. Nutzt `.deltiqLabel()` statt
    /// einer eigenen statischen Schriftgroesse — derselbe bereits
    /// AX5-gehaertete Stil (Runde 8, E04: `.lineLimit(1)` +
    /// `.minimumScaleFactor(0.5)`), den auch `ExerciseCard`s Spaltenkopf
    /// nutzt, statt hier erneut eine Dynamic-Type-Regression zu riskieren.
    @ViewBuilder
    private func labeledField<Content: View>(_ caption: Text, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 2) {
            caption.deltiqLabel()
            content()
        }
    }

    private var weightCaptionText: Text {
        Text(weightUnitRaw == "lbs" ? "unit.lbs.upper" : "unit.kg.upper", bundle: .module)
    }

    private var repsCaptionText: Text {
        Text(String(localized: "unit.reps.short", bundle: .module).uppercased(with: .current))
    }

    /// Eigene schmale Spalte statt Overlay auf `weightInput` (Korrektur
    /// post-Review: das Overlay ueberdeckte die Gewichtszahl). Die Breite
    /// wird FUER JEDES Equipment reserviert (auch wenn der Button bei
    /// Nicht-Hantelübungen unsichtbar bleibt) — erhaelt die mit 130f2e8
    /// eingefuehrte Eigenschaft, dass die Zeile fuer jedes Equipment gleich
    /// breit ist.
    @ViewBuilder
    private var plateColumn: some View {
        if exercise.isBarbellExercise {
            let plateShown = (weight ?? 0) > 0
            plateCalculatorButton(weight: weight ?? 0)
                .opacity(plateShown ? 1 : 0)
                .allowsHitTesting(plateShown)
        } else {
            Color.clear.frame(width: SetRowColumns.plateWidth, height: 1)
                .accessibilityHidden(true)
        }
    }

/// Quick-Access-Button fuer den Plate-Calculator. Korrektur
    /// post-Review: eigene Spalte (`plateColumn`) statt Overlay auf
    /// `weightInput` — das Overlay ueberdeckte dort die Gewichtszahl.
    /// Sichtbar (Opacity/HitTesting, Spaltenbreite bleibt reserviert) wenn
    /// ein konkretes Gewicht > 0 eingetragen ist UND die Uebung mit einer
    /// Hantelstange ausgefuehrt wird. Tap oeffnet ein Popover mit der
    /// Aufladungs-Visualisierung — der eigentliche Content lebt in
    /// `PlatePopoverContent` weiter unten.
    @ViewBuilder
    private func plateCalculatorButton(weight: Double) -> some View {
        Button {
            showingPlatePopover = true
        } label: {
            Image(systemName: "scalemass.fill")
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Color.deltiqOrangeText)
                .font(.caption)
                .frame(width: SetRowColumns.plateWidth, height: SetRowColumns.plateWidth)
                .background(Color.deltiqOrange.opacity(0.16))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("activeSet.plateCalculator.accessibilityLabel", bundle: .module))
        .popover(isPresented: $showingPlatePopover) {
            PlatePopoverContent(
                targetWeight: weight,
                barWeight: barWeightKgRaw,
                unitRaw: weightUnitRaw,
                exerciseName: exercise.name
            )
            .padding(16)
            .frame(minWidth: 260, idealWidth: 280)
            .presentationCompactAdaptation(.popover)
        }
    }

    private var weightInput: some View {
        // DEL-045-Update: Bodyweight-Fix. Placeholder ist "BW" — wenn der User
        // das Feld leer laesst, wird der Satz als 0.0 kg geloggt (Liegestuetze,
        // Pull-ups, etc.). Kein Validierungs-Blocker mehr auf weight.
        // Bei einer eben gewappten Uebung (`swappedFromOriginal != nil`)
        // hat der Migrator `suggestedWeight = nil` gesetzt — die alte Last
        // passt selten zum neuen Bewegungsablauf. Statt eines nackten "-"-
        // oder "BW"-Placeholders zeigen wir einen klaren Hint, dass das
        // Gewicht hier neu kalibriert werden muss.
        TextField(weightPlaceholder, value: displayWeightBinding, format: .number, prompt: Text(weightPlaceholder))
            .decimalKeyboard()
            .monospacedDigit()
            .frame(width: SetRowColumns.weightFieldWidth)
            .padding(.horizontal, SetRowColumns.fieldHorizontalPadding)
            .padding(.vertical, 6)
            .background(Color.secondary.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .innerLightStroke(cornerRadius: 8)
            .multilineTextAlignment(.center)
            .disabled(isCompleted)
            .opacity(isCompleted ? 0.6 : 1.0)
            // Bei groesster Dynamic-Type-
            // Einstellung (Accessibility XXXL) schnitt ein Dezimalgewicht wie
            // "72,5" in diesem festbreiten Feld zu "7..." ab, da SwiftUI ohne
            // Skalierungs-Erlaubnis lieber abschneidet als schrumpft.
            // minimumScaleFactor laesst den Text bei Bedarf kleiner rendern,
            // statt ihn zu kappen; bei normaler Textgroesse keine sichtbare
            // Aenderung, da der Platz dort ohnehin ausreicht.
            .minimumScaleFactor(0.5)
            .lineLimit(1)
            // Cap 2026-05-21: hartes 500-kg-Maximum auf der Gewichts-
            // Eingabe — verhindert utopische Werte (User-Vertipper,
            // versehentlich angetippter Zahlenpad) die dann sinnlos in
            // den Plate-Calculator + History fliessen.
            // `PlateCalculator.maxTargetKg = 500.0` ist die kanonische
            // Konstante; wenn die jemals erhoeht wird, propagiert der
            // Cap automatisch.
            // Dieselbe Vertipper-Absicherung wie der 500-kg-Cap
            // oben, nur fuer die andere Richtung — ein eingefuegtes/
            // eingetipptes negatives Gewicht floss bisher ungeprueft in
            // totalVolumeKg/e1RM/PR-History (kein canLog-Gate: Reps > 0
            // schuetzt nur die Wiederholungen, nie das Gewicht).
            .onChange(of: weight) { _, newValue in
                guard let w = newValue else { return }
                if w > PlateCalculator.maxTargetKg {
                    weight = PlateCalculator.maxTargetKg
                } else if w < 0 {
                    weight = 0
                }
            }
            .accessibilityLabel(Text(String(
                format: String(localized: "activeSet.field.weight.a11y", bundle: .module),
                weightUnitRaw == "lbs" ? "lbs" : "kg", setIndex + 1
            )))
    }

    /// `weight` bleibt die kanonische kg-Groesse (Cap/History/Logging oben
    /// rechnen weiterhin in kg) - diese Binding konvertiert NUR fuer
    /// Anzeige/Eingabe in die aktuell gewaehlte Einheit, immer ausgehend vom
    /// kanonischen kg-Wert (nie verkettet: jedes `get` liest `weight` neu).
    private var displayWeightBinding: Binding<Double?> {
        let unit = WeightUnit(rawSetting: weightUnitRaw)
        return Binding(
            get: { weight.map(unit.fromKgForInput) },
            set: { value in weight = value.map { unit.toKgFromInput($0, keeping: weight) } }
        )
    }

    private var weightPlaceholder: String {
        if exercise.swappedFromOriginal != nil, weight == nil {
            return "→ \(weightUnitRaw.uppercased(with: .current))"
        }
        return "BW"
    }

    /// shortcut: 999 als Obergrenze, anheben falls echte Endurance-Saetze
    /// (Seilspringen, Burpees) das je ueberschreiten.
    private static let maxPlausibleReps = 999

    private var repsInput: some View {
        TextField("-", value: $reps, format: .number, prompt: Text("-"))
            #if os(iOS)
            .keyboardType(.numberPad)
            #endif
            .monospacedDigit()
            .frame(width: SetRowColumns.repsFieldWidth)
            .padding(.horizontal, SetRowColumns.fieldHorizontalPadding)
            .padding(.vertical, 6)
            .background(Color.secondary.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .innerLightStroke(cornerRadius: 8)
            .multilineTextAlignment(.center)
            .disabled(isCompleted)
            .opacity(isCompleted ? 0.6 : 1.0)
            .onChange(of: reps) { _, newValue in
                if newValue > Self.maxPlausibleReps {
                    reps = Self.maxPlausibleReps
                } else if newValue < 0 {
                    reps = 0
                }
            }
            .accessibilityLabel(fieldLabel("activeSet.field.reps.a11y"))
    }

    /// Geteilte Log-Aktion fuer Checkmark-Tap UND die Rechts-Wisch-Geste
    /// (P4a, `swipeToLogGesture`) — EIN Code-Pfad statt zweier, die bei
    /// einer kuenftigen Aenderung (Haptik-Staerke, Animation, Reset-
    /// Reihenfolge) haetten auseinanderlaufen koennen.
    private func performCheckmarkLog() {
        guard !isCompleted else { return }
        // UX-204: Light-Impact-Haptik beim Satz-Check — der haptische
        // "Klick" macht das Speichern spuerbar ohne aufdringlich zu
        // werden. Wird VOR der State-Mutation getriggert, damit der
        // Impuls und die Spring-Anim synchron starten.
        DeltiqHaptics.impact(.light)
        withAnimation(checkmarkAnimation) {
            // README 2.25 (Review-Befund): ohne Reset bleibt der
            // Regler aufgeklappt, wenn der User bei offener RIR-Zone
            // direkt das Haekchen tippt statt vorher die Kapsel
            // erneut anzutippen - `rirCapsule` wuerde dann NIRGENDS
            // mehr gerendert (weder in der Eingabezeile, `!rirExpanded`
            // greift nicht mehr, noch in `rirSliderRow`, `!isCompleted`
            // greift nicht mehr), der RIR-Wert verschwindet komplett
            // aus der Zeile bis zum naechsten Un-/Relog. Gleiches
            // Reset-Muster wie beim Unlog-Pfad unten (`onTapGesture`).
            rirExpanded = false
            logCurrentValues()
        }
    }

    private var checkmarkButton: some View {
        Button {
            // Der Knopf schluckt den Tipp, das `onTapGesture` der Zeile sieht ihn nicht: das Zurueckholen
            // eines erledigten Satzes gehoert deshalb auch hierher.
            if isCompleted {
                // Der zweite Tipp eines schnellen Doppeltipps loeschte sonst den eben gespeicherten Satz.
                if let log = existingLog, Date().timeIntervalSince(log.date) < 0.6 { return }
                withAnimation(.easeInOut(duration: 0.2)) {
                    rirExpanded = false
                    onUnlog()
                }
            } else {
                performCheckmarkLog()
            }
        } label: {
            Image(systemName: isCompleted ? "checkmark.circle.fill" : "checkmark.circle")
                .font(.system(size: checkmarkIconSize))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(checkmarkColor)
                .scaleEffect((isCompleted && !reduceMotion) ? 1.06 : 1.0)
                .accessibilityLabel(Text(isCompleted ? "activeSet.checkmark.done" : "activeSet.checkmark.save",
                                         bundle: .module))
                .accessibilityHint(Text(isCompleted ? "activeSet.checkmark.undoHint" : "activeSet.checkmark.saveHint",
                                        bundle: .module))
        }
        .buttonStyle(.plain)
        .disabled(!canLog && !isCompleted)
        .opacity((!canLog && !isCompleted) ? 0.4 : 1.0)
    }

    private var checkmarkAnimation: Animation {
        reduceMotion
            ? .easeInOut(duration: 0.2)
            : .spring(response: 0.3, dampingFraction: 0.5, blendDuration: 0)
    }

    /// Checkmark-Farbe je nach Exercise-Rolle und Completed-State.
    /// Signature-Geruest 1.7: Orange bedeutet jetzt ausschliesslich "aktiv",
    /// nicht mehr "fertig" — ein abgehaktes Working-Set bekommt daher Gruen
    /// statt der Brand-Farbe. Warmup/Cooldown bleiben auf Grau, unveraendert.
    private var checkmarkColor: Color {
        if isCompleted {
            return content.role.skipsProgression
                ? Color.secondary
                : Color.Deltiq.success
        }
        return Color.secondary.opacity(0.5)
    }

    /// Korrektur post-Review (RIR strukturell statt komprimiert): Kapsel
    /// bleibt JETZT IMMER an ihrer festen Spalten-Position in der
    /// Eingabezeile sichtbar — auch waehrend der Regler aufgeklappt ist
    /// (vorher wechselte sie in `rirSliderRow` auf eine neue Zeile, das
    /// liess die Reglerposition beim Oeffnen "springen"). Tap klappt
    /// `rirSliderRow` auf/zu. Gesperrt bei abgeschlossenen Saetzen (zeigt
    /// dann nur noch den geloggten Wert), gleiches Sperr-Muster wie
    /// `weightInput`/`repsInput`.
    ///
    /// Kein "R"-Praefix mehr (reiner Wert, wie bei `weightInput`/
    /// `repsInput`) — `.fixedSize()` statt `.lineLimit(1)` +
    /// `.minimumScaleFactor(0.85)` stellt sicher, dass kein gueltiger Wert
    /// (auch "4,5", der laengste) jemals abgeschnitten oder verkleinert
    /// dargestellt wird. `SetRowColumns.rirWidth` reserviert dafuer genug
    /// Platz (siehe dortiger Kommentar zur Berechnungsgrundlage).
    private var rirCapsule: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { rirExpanded.toggle() }
        } label: {
            Text(rir.formattedRIR)
                .modifier(RIRValueTextStyle())
                .foregroundStyle(rirExpanded ? Color.deltiqOnOrange : Color.deltiqOrangeText)
                .background(rirExpanded ? Color.deltiqOrange : Color.deltiqOrange.opacity(0.12))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isCompleted)
        .opacity(isCompleted ? 0.6 : 1.0)
        .accessibilityLabel(
            Text(String(format: String(localized: "activeSet.rirCapsule.accessibilityLabel", bundle: .module), rir.formattedRIR))
        )
        .accessibilityHint(Text("activeSet.rirCapsule.accessibilityHint", bundle: .module))
    }

    /// README 2.24 (Nutzer-Feedback, zwei Simulator-Screenshots): der
    /// Erklaerungstext war ein `.overlay` mit fester `.offset(y: -38)`
    /// UEBER dem Regler - bei laengeren Texten (1-3 Zeilen je Halbschritt,
    /// neun Katalog-Eintraege `rir.tooltip.0`...`.4plus`) legte er sich
    /// damit auf `weightInput`/`repsInput`, also genau die Felder, in die
    /// man gerade tippt. Jetzt eine normale Zeile UNTER dem Regler mit
    /// reservierter Mindesthoehe statt eines Timer-gesteuerten Overlays -
    /// `RIRTooltipController`/`RIRTooltipBloop.isVisible`/`showRirTooltips`
    /// werden hier nicht mehr gebraucht. Bleiben unveraendert im Einsatz
    /// fuer `ExerciseEditorView.targetRIRSliderRow` (eigene Instanz dort) -
    /// der Regler steht dort allein in einer Section und verdeckt nichts,
    /// eine bewusst eigene Entscheidung.
    ///
    /// Dazu eine sichtbare Skala, weil der Regler vorher nicht sagte, was
    /// er misst (Label "RIR" ohne Erklaerung, keine Enden-Beschriftung,
    /// Wert doppelt). Die 11 Rasterstriche sind rein dekorativ (`.background`
    /// HINTER dem Slider, `allowsHitTesting(false)` + `accessibilityHidden`)
    /// - Drag-Gesture, Werte-Fuellung und VoiceOver-Adjustable-Action bleiben
    /// beim nativen `Slider`, absichtlich NICHT durch einen selbstgebauten
    /// Regler ersetzt (Touch-Handling + Accessibility eines Custom-Reglers
    /// liessen sich hier nicht verifizieren).
    private var rirSliderRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Korrektur post-Review: die Kapsel bleibt oben in der
            // Eingabezeile (siehe `rirCapsule`-Doc) — hier nur noch der
            // erklaerende Untertitel.
            Text("active.set.rir.subtitle", bundle: .module)
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Slider(
                value: Binding(
                    get: { Double(rir) },
                    set: { rir = Float($0) }
                ),
                in: 0...5,
                step: 0.5
            )
            .tint(Color.deltiqOrange)
            .frame(minHeight: 24)
            .accessibilityLabel(fieldLabel("activeSet.rirSlider.a11y"))
            .accessibilityValue(Text(rir.formattedRIR))
            .background(alignment: .center) {
                HStack(spacing: 0) {
                    ForEach(0..<11) { index in
                        Rectangle()
                            .fill(Color.secondary.opacity(index.isMultiple(of: 2) ? 0.35 : 0.2))
                            .frame(width: 1, height: index.isMultiple(of: 2) ? 8 : 5)
                        if index < 10 { Spacer(minLength: 0) }
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            HStack {
                Text("active.set.rir.scaleMin", bundle: .module)
                Spacer()
                Text("active.set.rir.scaleMax", bundle: .module)
            }
            // HIG-Fix (apple-design-Skill-Audit): 10pt in regulaerer
            // Schriftstaerke lag unter Apples iOS-Minimum von 11pt
            // (typography.md).
            .font(.system(size: 11))
            .foregroundStyle(.tertiary)
            if showRirTooltips {
                Text(LocalizedStringKey(RIRTooltipBloop.tooltipKey(for: rir)), bundle: .module)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 32, alignment: .topLeading)
            }
        }
    }

    /// Signature-Geruest 2.16: eigene, volle Zeile statt Inline-Anhaengsel
    /// hinter dem RIR-Regler — vorher wurde der Hinweis auf schmalen
    /// Bildschirmen (`.lineLimit(1)` + `.minimumScaleFactor(0.8)`)
    /// abgeschnitten bzw. verkleinert. Nur der aktive Satz zeigt sie
    /// (siehe Aufrufstelle), daher kein zusaetzliches Gate hier noetig.
    private func previousHintLine(_ log: ExerciseLog) -> some View {
        Text(String(format:
            String(localized: "active.set.previousFormat", bundle: .module),
            previousLogHint(log)))
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - DEL-040 + DEL-045 Schritt 4: Hold-Timer (isTimeBased)

    @ViewBuilder
    private var timeBasedSetView: some View {
        switch holdState {
        case .idle:
            holdIdleView
        case .countingDown(let secondsLeft):
            holdCountdownView(secondsLeft: secondsLeft)
        case .holding(let elapsed):
            holdRunningView(elapsedSeconds: elapsed)
        }
    }

    private var holdIdleView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(String(format: String(localized: "set.numberLabel", bundle: .module), setIndex + 1))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if isCompleted, let log = existingLog {
                    let secUnit = String(localized: "unit.seconds.short", bundle: .module)
                    Text("\(log.reps) \(secUnit) · \(log.date.formatted(.relative(presentation: .named)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if !isCompleted {
                Text(String(format: String(localized: "holdTimer.target.format", bundle: .module),
                            targetHoldSeconds))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                if isBlockedByOtherTimedExercise {
                    blockedByOtherTimerHint
                } else {
                    Button {
                        startCountdown()
                    } label: {
                        HStack {
                            Spacer()
                            Image(systemName: "play.fill")
                            Text("baseline.timer.start", bundle: .module)
                                .font(.headline)
                            Spacer()
                        }
                        .padding(.vertical, 12)
                        .background(Color.deltiqOrange.gradient)
                        .foregroundStyle(Color.deltiqOnOrange)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
            } else {
                Button {
                    withAnimation { onUnlog() }
                } label: {
                    Label(String(localized: "activeSet.correct", bundle: .module),
                          systemImage: "arrow.uturn.backward.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 6)
    }

    /// Disabled-Pseudo-Button, der anstelle des "Start"-CTAs
    /// erscheint, wenn eine andere zeitbasierte Uebung gerade laeuft.
    /// Tippbar bleibt nichts — wir wollen den User explizit zwingen, zur
    /// laufenden Uebung zurueckzunavigieren und sie abzuschliessen.
    private var blockedByOtherTimerHint: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.fill")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(blockingMessage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("set.lockedHint", bundle: .module)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .background(Color.secondary.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .opacity(0.85)
        .accessibilityLabel(blockingMessage + ". " + String(localized: "setRow.blocking.suffix", bundle: .module))
    }

    /// True wenn der Session-weite Time-Set-Lock von
    /// einem ANDEREN Satz gehalten wird (gleiche oder fremde Uebung —
    /// egal, jeder andere Satz blockt). Delegiert an `TimedExerciseGuard.
    /// isBlockedByOther` (Core) mit dem zusammengesetzten Set-Identifier.
    private var isBlockedByOtherTimedExercise: Bool {
        TimedExerciseGuard.isBlockedByOther(
            candidateID: myTimedSetID,
            candidateIsTimeBased: content.isTimeBased,
            activeTimedExerciseID: activeTimedSet
        )
    }

    /// Compound-Key fuer den Lock. exerciseName wird denormalisiert
    /// mitgespeichert, damit blockierte Rows den Namen ohne weiteren
    /// Lookup ins UI bringen koennen.
    private var myTimedSetID: ActiveTimedSetID {
        // `exercise.displayName` statt rohem `exercise.name`. Der
        // gespeicherte DE-Base wird hier in den User-sichtbaren Hint-String
        // weitergereicht — wir lokalisieren am Source, sodass der gesamte
        // blocking-Pfad (auch cross-row) sprachfest bleibt.
        ActiveTimedSetID(
            exerciseID: exercise.persistentModelID,
            setIndex: setIndex,
            exerciseName: exercise.displayName
        )
    }

    /// Anzeige-String fuer den Blocked-Hint. Same-exercise different-set
    /// (z.B. "Plank Satz 1 läuft, du bist auf Satz 2") und cross-exercise
    /// (z.B. "Plank läuft, du bist auf Wall Sit") werden mit der gleichen
    /// Formulierung abgedeckt — der User sieht eh nur die Row, in der er
    /// gerade ist, und weiss, was er als naechstes machen muss.
    private var blockingMessage: String {
        if let name = activeTimedSet?.exerciseName, !name.isEmpty {
            return String(format: String(localized: "setRow.blocking.isRunning", bundle: .module), name)
        }
        return String(localized: "setRow.blocking.otherRunning", bundle: .module)
    }

    private func holdCountdownView(secondsLeft: Int) -> some View {
        VStack(spacing: 6) {
            // UX-203: Mono-Digits, damit der 3/2/1-Countdown visuell stabil
            // bleibt (Proportional-Glyphen liessen die Zahl pro Sekunde
            // leicht "wackeln", weil die Glyph-Breite je Ziffer variiert).
            Text(secondsLeft == 0 ? String(localized: "activeSet.hold.go", bundle: .module) : "\(secondsLeft)")
                .font(.system(size: 80, weight: .black, design: .rounded).monospacedDigit())
                .foregroundStyle(Color.deltiqOrangeText)
                .frame(maxWidth: .infinity)
                .contentTransition(.numericText())
                .animation(.easeOut(duration: 0.2), value: secondsLeft)
            Text(secondsLeft == 0 ? "activeSet.hold.start" : "activeSet.hold.getReady", bundle: .module)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 12)
    }

    private func holdRunningView(elapsedSeconds elapsed: Int) -> some View {
        let target = targetHoldSeconds
        let progress = min(1.0, Double(elapsed) / Double(max(target, 1)))
        let reached = elapsed >= target
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(elapsed)")
                    .font(.system(size: 48, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(reached ? Color.deltiqOrangeText : .primary)
                    .contentTransition(.numericText())
                Text("/ \(target) \(String(localized: "unit.seconds.short", bundle: .module).uppercased(with: .current))")
                    .deltiqLabel()
                Spacer()
                if reached {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.title2)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(Color.deltiqOrangeText)
                        .scaleEffect(1.05)
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(Color.gray.opacity(0.2))
                    Rectangle()
                        .fill(reached ? Color.deltiqOrange : Color.deltiqOrange.opacity(0.6))
                        .frame(width: geo.size.width * progress)
                        .animation(.linear(duration: 0.5), value: progress)
                }
            }
            .frame(height: 4)
            .clipShape(Capsule())

            Button {
                stopHoldAndLog()
            } label: {
                HStack {
                    Spacer()
                    Image(systemName: "stop.fill")
                    Text(reached ? "activeSet.checkmark.save" : "activeSet.hold.stopAndSave", bundle: .module)
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                }
                .padding(.vertical, 8)
                .background(Color.deltiqOrange.opacity(reached ? 0.30 : 0.18))
                .foregroundStyle(Color.deltiqOrangeText)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 6)
    }

    private var targetHoldSeconds: Int {
        content.repsMin > 0 ? content.repsMin : 30
    }

    /// 3-Sekunden-Countdown mit Per-Sekunde-Beeps. Bei 3/2/1 ertoent ein
    /// kurzer System-Beep, bei 0 (= "GO!") ein laengerer, tieferer Ton.
    /// Lock-Claim direkt beim Countdown-Start. Slot-
    /// Identifier ist jetzt set-level (Exercise × setIndex), nicht mehr
    /// exercise-only. Damit blockt der naechste Plank-Satz, solange der
    /// vorige noch laeuft — Regression von DEL-097 geschlossen.
    private func startCountdown() {
        // Defensive — UI rendert den Button schon disabled, aber wenn
        // jemand die View aus einem anderen Pfad fired (Voice Control,
        // Tests), wollen wir den Lock-Check trotzdem haben.
        guard !isBlockedByOtherTimedExercise else { return }
        activeTimedSet = myTimedSetID
        setIdleTimer(disabled: true)
        holdState = .countingDown(secondsLeft: 3)
        playCountdownBeep()
        holdTimer?.invalidate()
        let countdown = Timer(timeInterval: 1.0, repeats: true) { timer in
            Task { @MainActor in
                guard case .countingDown(let left) = holdState else {
                    timer.invalidate()
                    return
                }
                if left > 1 {
                    holdState = .countingDown(secondsLeft: left - 1)
                    playCountdownBeep()
                } else if left == 1 {
                    holdState = .countingDown(secondsLeft: 0)
                    playGoSound()
                } else {
                    timer.invalidate()
                    startHolding()
                }
            }
        }
        // `.common`, damit der Takt auch waehrend des Scrollens laeuft.
        RunLoop.main.add(countdown, forMode: .common)
        holdTimer = countdown
    }

    private func startHolding() {
        holdState = .holding(elapsedSeconds: 0)
        holdClock.start()
        let target = targetHoldSeconds
        var didFireFinishedFeedback = false
        holdTimer?.invalidate()
        let tick = Timer(timeInterval: 0.2, repeats: true) { timer in
            Task { @MainActor in
                guard case .holding(let shown) = holdState else {
                    timer.invalidate()
                    return
                }
                let held = heldSeconds()
                if held != shown {
                    holdState = .holding(elapsedSeconds: held)
                }
                if held >= target && !didFireFinishedFeedback {
                    didFireFinishedFeedback = true
                    // Nach langer Abwesenheit kaeme das Signal nur noch ohne Anlass.
                    if held - target <= 2 {
                        triggerHoldCompleteFeedback()
                    }
                }
            }
        }
        RunLoop.main.add(tick, forMode: .common)
        holdTimer = tick
    }

    /// Ganze Sekunden seit dem Start des Haltens.
    private func heldSeconds() -> Int {
        max(0, Int(holdClock.elapsed()))
    }

    private func stopHoldAndLog() {
        invalidateHoldTimer()
        guard case .holding = holdState else { return }
        // Aus der Uhr, nicht aus der Anzeige: die haengt bis zu einen Takt zurueck.
        let elapsed = heldSeconds()
        // Ein Tap direkt nach "GO!" (elapsed == 0, vor
        // dem ersten Timer-Tick) ist ein Abbruch, kein abgeschlossener Satz
        // mit 0 Sekunden - sonst belegt ein Fehl-Tap den Slot dauerhaft als
        // erledigt. Lock trotzdem freigeben, sonst bleibt er verwaist haengen.
        guard elapsed > 0 else {
            holdState = .idle
            releaseTimedExerciseLockIfHeld()
            return
        }
        // TimeBased speichert die Hold-Sekunden in `reps` —
        // historische Convention, bleibt fuer Backward-Compat erhalten.
        // ZUSAETZLICH `durationSeconds` setzen, sodass spaetere
        // Analytik einheitlich auf das Duration-Feld zugreifen kann (statt
        // Sonderfall fuer TimeBased zu pflegen). `distanceKm` bleibt nil —
        // Plank/Wall-Sit haben keine Distanz.
        onLogged(LoggedSetValues(
            weight: 0,
            reps: elapsed,
            rir: 0,
            distanceKm: nil,
            durationSeconds: elapsed
        ))
        holdState = .idle
        // Lock freigeben — nur wenn WIR ihn gehalten haben.
        // Defensive Identity-Check, falls zwei Threads parallel den Slot
        // beruehren (sollte nicht passieren, schadet aber nichts).
        releaseTimedExerciseLockIfHeld()
    }

    /// Identity-checked Lock-Release. Wird auch vom
    /// Countdown-Abbruch (Tap waehrend "GO!") und vom `unlog`-Pfad genutzt,
    /// damit der Slot nicht verwaist haengen bleibt.
    /// Equality auf `ActiveTimedSetID` ist `(exerciseID, setIndex)` —
    /// exerciseName ist nur Display.
    private func releaseTimedExerciseLockIfHeld() {
        if activeTimedSet == myTimedSetID {
            activeTimedSet = nil
        }
    }

    private func invalidateHoldTimer() {
        holdTimer?.invalidate()
        holdTimer = nil
        // Nur die Zeile mit laufendem Countdown oder Halten gibt die Sperre wieder frei.
        if holdState != .idle {
            setIdleTimer(disabled: false)
        }
    }

    /// Waehrend Countdown und Halten soll der Bildschirm nicht von selbst sperren.
    private func setIdleTimer(disabled: Bool) {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = disabled
        #endif
    }

    // MARK: - Audio + Haptic Helpers

    private func playCountdownBeep() {
        if timerSoundEnabled {
            TimerSoundPlayer.shared.playShort()
        }
        #if canImport(UIKit) && !os(watchOS)
        if timerHapticsEnabled {
            UISelectionFeedbackGenerator().selectionChanged()
        }
        #endif
    }

    private func playGoSound() {
        if timerSoundEnabled {
            TimerSoundPlayer.shared.playLong()
        }
        #if canImport(UIKit) && !os(watchOS)
        if timerHapticsEnabled {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        #endif
    }

    private func triggerHoldCompleteFeedback() {
        #if canImport(UIKit) && !os(watchOS)
        if timerHapticsEnabled {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        #endif
        if timerSoundEnabled {
            // Auch hier der laengere Ton — gleicher GO-Klang als "Du hast es
            // geschafft"-Signal.
            TimerSoundPlayer.shared.playLong()
        }
    }

    // MARK: - State init / formatting / logging

    /// Kompakte Zusammenfassung des letzten Satzes dieser Uebung + Satz-Nummer.
    ///
    /// Drei Baustellen behoben.
    ///   * **Cardio zeigte Unsinn.** Der Cardio-Zweig der Row rendert diesen
    ///     Hint (siehe `editableTrailing`), die Funktion kannte aber nur
    ///     TimeBased und Strength — ein Lauf-Log landete im Gewicht/Reps-Pfad
    ///     und erschien als "letztes: 0 kg × 0", weil Cardio-Logs weight und
    ///     reps auf 0 haben. Jetzt Distanz + Dauer aus `distanceKm`/
    ///     `durationSeconds`.
    ///   * **RIR fehlte.** Der wichtigste Teil der Progressions-Entscheidung
    ///     ("8 Wdh bei RIR 0" vs. "8 Wdh bei RIR 3") war nicht sichtbar,
    ///     obwohl er geloggt wird. Nur angehaengt, wenn die Uebung ueberhaupt
    ///     RIR fuehrt (nicht bei Cardio).
    ///   * **" kg" war hartkodiert** → `unit.kg.lower`.
    ///
    /// Geraete-Abnahme (Runde 9, docs/DELTIQ_DEVICE_ACCEPTANCE.md, kg/lbs):
    /// damals bewusst NICHT geaendert, weil das direkt daneben liegende
    /// Eingabefeld (`weightInput`) ebenfalls hart auf kg stand — jetzt, wo
    /// `weightInput` die gewaehlte Einheit respektiert, wuerde ein weiterhin
    /// kg-fester Hint direkt daneben einen neuen, selbst verursachten
    /// Einheiten-Mix erzeugen. Deshalb hier mit demselben `WeightUnit`
    /// konvertiert. Bleibt WEITERHIN bewusst NICHT abgedeckt (eigenes,
    /// querschnittliches Thema): Trainingsvolumen-Aggregation, PR-Erkennung/
    /// -Banner, Uebungs-Gewichtsverlauf-Charts, CSV-Export/-Import — siehe
    /// "Fachliche Widersprueche", Punkt 6.
    private func previousLogHint(_ log: ExerciseLog) -> String {
        if content.isTimeBased {
            let secUnit = String(localized: "unit.seconds.short", bundle: .module)
            return "\(log.reps) \(secUnit)"
        }

        if content.isCardio {
            let kmUnit = String(localized: "unit.km.lower", bundle: .module)
            let distance = log.distanceKm ?? 0
            let seconds = log.durationSeconds ?? 0
            // Nur eine der beiden Groessen geloggt → die andere weglassen,
            // statt "0 km" bzw. "in 00:00" zu behaupten.
            switch (distance > 0, seconds > 0) {
            case (true, true):
                return String(
                    format: String(localized: "active.set.previousCardio", bundle: .module),
                    "\(formatWeight(distance)) \(kmUnit)",
                    PaceCalculator.formatDuration(seconds)
                )
            case (true, false):
                return "\(formatWeight(distance)) \(kmUnit)"
            case (false, true):
                return PaceCalculator.formatDuration(seconds)
            case (false, false):
                return "—"
            }
        }

        let unit = WeightUnit(rawSetting: weightUnitRaw)
        let unitLabel = String(localized: unit == .kg ? "unit.kg.lower" : "unit.lbs.lower", bundle: .module)
        let base = "\(formatWeight(unit.fromKg(log.weight), decimals: 1)) \(unitLabel) × \(log.reps)"
        let rirPart = String(
            format: String(localized: "active.set.previousRIR", bundle: .module),
            log.rir.formattedRIR
        )
        return "\(base) · \(rirPart)"
    }

    private func initializeOnce() {
        guard !didInit else { return }
        didInit = true

        // Welche Quelle gewinnt, steht in `SetSlots.prefill`. Eine erledigte Zeile liest ihren eigenen Eintrag, damit
        // die Felder nach dem Zurueckholen die eben entfernten Werte zeigen; ein dynamisch hinzugefuegter Satz erbt
        // vom Satz darueber (DEL-157).
        let values = SetSlots.prefill(
            existing: existingLog.map { prefillEntry($0) },
            above: seedLog.map { prefillEntry($0) },
            previous: previousLog.map { prefillEntry($0) },
            planned: exercise.suggestedWeight,
            repsMin: content.repsMin,
            repsMax: content.repsMax,
            targetRir: content.targetRir,
            deloadRestoredAt: exercise.deloadRestoredAt
        )
        var shown = SetDrafts<PersistentIdentifier>.Values(weight: values.weight, reps: values.reps, rir: values.rir,
                                                           distanceText: "", durationText: "")
        // DEL-058: Cardio-Felder fuellt nur der eigene Eintrag. Sonst bleiben sie leer, der Placeholder zeigt die
        // letzten Werte als Hint - ein Pre-Fill muesste vor dem Tippen geloescht werden.
        if let log = existingLog {
            if let d = log.distanceKm, d > 0 {
                shown.distanceText = d.formattedWholeOrTwoDecimals
            }
            if let s = log.durationSeconds, s > 0 {
                shown.durationText = PaceCalculator.formatDuration(s)
            }
        }
        prefilled = shown

        // Getippte, noch nicht abgehakte Werte gehen der Vorbelegung vor.
        if existingLog == nil,
           let draft = SetDraftStore.drafts.values(session: session.persistentModelID,
                                                   exercise: exercise.persistentModelID, set: setIndex) {
            shown = draft
        }
        weight = shown.weight
        reps = shown.reps
        rir = shown.rir
        cardioDistanceText = shown.distanceText
        cardioDurationText = shown.durationText
    }

    private var typedValues: SetDrafts<PersistentIdentifier>.Values {
        SetDrafts<PersistentIdentifier>.Values(weight: weight, reps: reps, rir: rir,
                                               distanceText: cardioDistanceText, durationText: cardioDurationText)
    }

    /// Nur was von der Vorbelegung abweicht, ist ein Entwurf: sonst hielte die Zeile einen alten Vorschlag fest.
    private func rememberDraft(_ values: SetDrafts<PersistentIdentifier>.Values) {
        guard let prefilled, !isCompleted else { return }
        SetDraftStore.drafts.keep(values == prefilled ? nil : values, session: session.persistentModelID,
                                  exercise: exercise.persistentModelID, set: setIndex)
    }

    private func prefillEntry(_ log: ExerciseLog) -> SetSlots.Logged {
        SetSlots.Logged(weight: log.weight, reps: log.reps, rir: log.rir, date: log.date,
                        sessionStartedAt: log.session?.startTime)
    }

    /// DEL-045-Update: Bodyweight-Fix. Strength: speicherbar sobald reps > 0
    /// (Gewicht optional, leer = 0).
    /// Cardio: speicherbar sobald Distanz ODER Dauer geparsed werden
    /// kann — User soll z.B. nur eine Dauer eintragen koennen ohne Distanz
    /// (Pace bleibt dann undefined, aber das Workout zaehlt).
    /// P4a (Round 3 Swipe-Fix): Rechts-Wischen auf einer offenen Strength-
    /// ODER Cardio-Zeile loggt den Satz (siehe `swipeToLogRow`/
    /// `SwipeToLogAnchor` fuer die UIKit-Geste selbst, inklusive derselben
    /// Breite/Horizontalitaets-Schwellwerte aus dem Brief); TimeBased-Zeilen
    /// (Hold-Timer, `stopHoldAndLog`) bleiben bewusst aussen vor — dort gibt
    /// es keine Entwurfswerte zum Committen, nur einen Start/Stop-Flow.
    private var canLog: Bool {
        if content.isCardio {
            let hasDistance = PaceCalculator.parseDistanceToKm(cardioDistanceText) != nil
            let hasDuration = PaceCalculator.parseDurationToSeconds(cardioDurationText) != nil
            return hasDistance || hasDuration
        }
        return reps > 0
    }

    private func logCurrentValues() {
        guard canLog else { return }
        // Tastatur sofort dismissen — keyboardDismissToolbar liefert auf iOS
        // keinen "Fertig"-Button mehr, daher hier explizit resignen (DEL-045-
        // Update Punkt 3).
        dismissKeyboard()
        let values: LoggedSetValues
        if content.isCardio {
            values = LoggedSetValues(
                weight: 0,
                reps: 0,
                rir: 0,
                distanceKm: PaceCalculator.parseDistanceToKm(cardioDistanceText),
                durationSeconds: PaceCalculator.parseDurationToSeconds(cardioDurationText)
            )
        } else {
            // Strength (oder Time-Based hold, das ueber stopHoldAndLog laeuft).
            // Dieselben Grenzen wie in den `.onChange` der Felder: beim Abhaken mit offener Tastatur liegt der
            // getippte Wert womoeglich erst jetzt vor, bevor `.onChange` gelaufen ist.
            let w = content.isTimeBased ? 0.0 : min(max(weight ?? 0, 0), PlateCalculator.maxTargetKg)
            values = LoggedSetValues(weight: w, reps: min(reps, Self.maxPlausibleReps), rir: rir)
        }
        onLogged(values)
    }

    /// Resigne der gerade-fokussierten responder-Kette. iOS-only; auf macOS
    /// ein No-Op (es gibt dort keine On-Screen-Tastatur).
    private func dismissKeyboard() {
        #if os(iOS)
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil, from: nil, for: nil
        )
        #endif
    }

    private func formatWeight(_ w: Double, decimals: Int = 2) -> String {
        w == w.rounded() ? "\(Int(w))" : w.truncated(to: decimals).formatted(decimals: decimals)
    }

    // MARK: - DEL-058 Cardio Set Row

    /// P4a Round 2: dieselbe Rechts-Wisch-Geste wie `compactSetRow` (via
    /// `swipeToLogRow`) — Cardio-Zeilen sind genauso "ein Satz mit Entwurfs-
    /// werten, der per Checkmark geloggt wird" wie Strength-Zeilen
    /// (`canLog`/`logCurrentValues` verzweigen beide bereits nach
    /// `content.isCardio`). Extrahiert aus `cardioSetRow`, damit die Geste
    /// NUR auf dieser Zeile liegt, nicht auf `cardioStatusZone` darunter.
    private var cardioInputRow: some View {
        HStack(spacing: 8) {
            Text("\(setIndex + 1)")
                .font(.system(size: 16, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(setNumberColor)
                .frame(width: 20, alignment: .leading)

            cardioDistanceInput
            cardioDurationInput

            Spacer(minLength: 4)

            cardioPaceLabel

            checkmarkButton
        }
    }

    /// Cardio-Eingabe: Distanz (km) + Dauer (MM:SS) + Live-Pace + Checkmark.
    /// Tighter spacing + feste Label-Breiten, damit auf iPhone-SE
    /// (375pt) nichts mehr abgeschnitten wird. KM-Label sitzt in eigener
    /// 24pt-Box, ZEIT/min-Label entfaellt komplett zugunsten von Pace
    /// rechtsbuendig.
    @ViewBuilder
    private var cardioSetRow: some View {
        VStack(spacing: 10) {
            swipeToLogRow(cardioInputRow)

            cardioStatusZone
                .frame(height: 36)
                .padding(.leading, 28)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 8)
        .background(
            RoundedRectangle(cornerRadius: isActiveSet ? 12 : 10)
                .fill(rowStateBackground)
        )
        .overlay(alignment: .leading) {
            if isActiveSet {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.deltiqOrange)
                    .frame(width: 2)
                    .padding(.vertical, 6)
            }
        }
        .opacity(isCompleted ? 0.55 : 1.0)
        .animation(.easeInOut(duration: 0.2), value: isCompleted)
        .animation(.easeInOut(duration: 0.2), value: isActiveSet)
        .contentShape(Rectangle())
        .onTapGesture {
            if isCompleted {
                withAnimation(.easeInOut(duration: 0.2)) {
                    onUnlog()
                }
            }
        }
    }

    private var cardioDistanceInput: some View {
        HStack(spacing: 4) {
            TextField("0.0", text: $cardioDistanceText, prompt: Text(cardioDistancePlaceholder))
                .decimalKeyboard()
                .monospacedDigit()
                .frame(width: 55)
                .padding(.horizontal, 6)
                .padding(.vertical, 6)
                .background(Color.secondary.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .innerLightStroke(cornerRadius: 8)
                .multilineTextAlignment(.center)
                .disabled(isCompleted)
                .opacity(isCompleted ? 0.6 : 1.0)
                .accessibilityLabel(fieldLabel("activeSet.field.distance.a11y"))
            Text(String(localized: "unit.km.upper", bundle: .module))
                .deltiqLabel()
                .frame(width: 22, alignment: .leading)
        }
    }

    private var cardioDurationInput: some View {
        TextField("MM:SS", text: $cardioDurationText, prompt: Text(cardioDurationPlaceholder))
            #if os(iOS)
            .keyboardType(.numbersAndPunctuation)
            #endif
            .monospacedDigit()
            .frame(width: 65)
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .background(Color.secondary.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .innerLightStroke(cornerRadius: 8)
            .multilineTextAlignment(.center)
            .disabled(isCompleted)
            .opacity(isCompleted ? 0.6 : 1.0)
            .accessibilityLabel(fieldLabel("activeSet.field.duration.a11y"))
    }

    /// Name eines Satzfelds fuer VoiceOver: was es ist und welcher Satz. Ohne ihn liest es nur "BW", "-" oder "0.0".
    private func fieldLabel(_ key: String.LocalizationValue) -> Text {
        Text(String(format: String(localized: key, bundle: .module), setIndex + 1))
    }

    /// Live-Pace-Anzeige in Neon-Orange. Recomputed pro Tastenanschlag
    /// dank `@State`-Bindings auf den Text-Feldern.
    /// Rechtsbuendig, fixe Box, `.lineLimit(1)` +
    /// `.minimumScaleFactor(0.8)` als Fallback bei langen Pace-Werten
    /// (z.B. "12:45 /km" Walk-Pace).
    private var cardioPaceLabel: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text("cardio.paceLabel", bundle: .module).deltiqLabel()
            Text(currentPace)
                .font(.system(size: 14, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(Color.deltiqOrangeText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(width: 72, alignment: .trailing)
    }

    private var currentPace: String {
        let km = PaceCalculator.parseDistanceToKm(cardioDistanceText)
        let secs = PaceCalculator.parseDurationToSeconds(cardioDurationText)
        return PaceCalculator.pace(distanceKm: km, durationSeconds: secs)
    }

    private var cardioDistancePlaceholder: String {
        guard let target = content.targetDistanceKm else { return "km" }
        return target == target.rounded()
            ? "\(Int(target))"
            : target.truncated(to: 2).formattedTwoDecimals
    }

    private var cardioDurationPlaceholder: String {
        guard let mins = content.targetDurationMinutes else { return "MM:SS" }
        return "\(mins):00"
    }

    /// Statuszeile unter den Inputs — abgeschlossener Set zeigt geloggtes
    /// Resultat, editable State zeigt previous-Run-Hint (falls vorhanden),
    /// Sonst (noch nichts eingeloggt, kein vorheriger Lauf) die
    /// Ziel-Pace des Tages, falls bestimmbar.
    @ViewBuilder
    private var cardioStatusZone: some View {
        if isCompleted, let log = existingLog {
            Text(cardioCompletedSummary(log))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if let prev = previousLog,
                  prev.distanceKm != nil || prev.durationSeconds != nil {
            let previousText = String(format:
                String(localized: "active.set.previousFormat", bundle: .module),
                cardioPreviousHint(prev))
            Text(previousText)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Color.clear
        }
    }

    private func cardioCompletedSummary(_ log: ExerciseLog) -> String {
        let rel = log.date.formatted(.relative(presentation: .named))
        let bits = cardioBitsString(distance: log.distanceKm, duration: log.durationSeconds)
        return "\(bits) · \(rel)"
    }

    private func cardioPreviousHint(_ log: ExerciseLog) -> String {
        cardioBitsString(distance: log.distanceKm, duration: log.durationSeconds)
    }

    /// Format: "5,20 km · 28:30 · 5:29 /km" — leere Felder werden ausgelassen.
    private func cardioBitsString(distance: Double?, duration: Int?) -> String {
        var parts: [String] = []
        if let distance, distance > 0 {
            parts.append("\(distance.formattedWholeOrTwoDecimals) km")
        }
        if let duration, duration > 0 {
            parts.append(PaceCalculator.formatDuration(duration))
        }
        if let distance, let duration, distance > 0, duration > 0,
           let pace = PaceCalculator.minutesPerKm(distanceKm: distance, durationSeconds: duration) {
            parts.append(PaceCalculator.formatPace(pace))
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - DEL-085 PlatePopoverContent

/// Kompakte Plate-Calculator-Ansicht fuer das Popover in SetRow. Reusable
/// auch von anderen Quick-Access-Punkten.
@available(iOS 17.0, macOS 14.0, *)
private struct PlatePopoverContent: View {
    let targetWeight: Double
    /// Bevorzugtes Standard-Langhantel-Gewicht (`pref_bar_weight_kg`).
    let barWeight: Double
    let unitRaw: String
    let exerciseName: String

    private enum BarType: String, Hashable {
        case standard, ezBar, trapBar
    }

    @State private var barType: BarType

    /// README 2.17 (28c): Skull Crusher ist immer SZ, Trap-Bar-Kreuzheben
    /// immer Trap - bei jedem Oeffnen auf Standard zurueckzufallen zeigt
    /// dort jedes Mal zuerst die falsche Zahl. Gemerkt wird Name -> Stange,
    /// dasselbe Muster wie der Bibliotheks-Rueckfall fuer `equipment` -
    /// kein Feld am Datenmodell, keine Migration.
    private static let barTypeByExerciseKey = "pref_bar_type_by_exercise"

    private static func rememberedBarType(for exerciseName: String) -> BarType {
        let stored = UserDefaults.standard.dictionary(forKey: barTypeByExerciseKey) as? [String: String]
        guard let raw = stored?[exerciseName], let matched = BarType(rawValue: raw) else { return .standard }
        return matched
    }

    private static func rememberBarType(_ type: BarType, for exerciseName: String) {
        var stored = (UserDefaults.standard.dictionary(forKey: barTypeByExerciseKey) as? [String: String]) ?? [:]
        stored[exerciseName] = type.rawValue
        UserDefaults.standard.set(stored, forKey: barTypeByExerciseKey)
    }

    init(targetWeight: Double, barWeight: Double, unitRaw: String, exerciseName: String) {
        self.targetWeight = targetWeight
        self.barWeight = barWeight
        self.unitRaw = unitRaw
        self.exerciseName = exerciseName
        _barType = State(initialValue: Self.rememberedBarType(for: exerciseName))
    }

    private var unit: PlateCalculator.Unit {
        PlateCalculator.Unit(rawValue: unitRaw) ?? .kg
    }

    private var effectiveBarWeight: Double {
        switch barType {
        case .standard: return barWeight
        case .ezBar: return 10
        case .trapBar: return 25
        }
    }

    /// Audit-Fund Modul 19: `targetWeight`/`effectiveBarWeight` sind kanonisch
    /// kg (SetRow uebergibt immer die Speicher-Einheit), aber
    /// `PlateCalculator.calculate(unit:)` und die Anzeige unten erwarten
    /// beide bereits die GEWAEHLTE Anzeige-Einheit - ohne Konvertierung blieb
    /// der Zahlenwert im lbs-Modus kg, nur das Label wechselte zu "lbs".
    /// `WeightUnit` ist das etablierte kg<->lbs-Konvertierungs-Utility
    /// (gleiche Konstante wie `SetRow.displayWeightBinding`).
    private var displayUnit: WeightUnit { WeightUnit(rawSetting: unitRaw) }
    private var targetWeightDisplay: Double { displayUnit.fromKg(targetWeight) }
    /// Die Voreinstellung der Standardstange (20 kg) ist in lbs die 45-lbs-Stange (wie in `PlateCalculatorView` und der
    /// Aufwaermrampe), nicht 44,09 lbs. Ein eigener Wert (`pref_bar_weight_kg`) und SZ-/Trap-Stange bleiben umgerechnet.
    private var effectiveBarWeightDisplay: Double {
        if barType == .standard, barWeight == WarmupRampCalculator.defaultBarKg { return unit.defaultBar }
        return displayUnit.fromKg(effectiveBarWeight)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label {
                    Text("barbell.loading.title", bundle: .module)
                } icon: {
                    Image(systemName: "scalemass.fill")
                }
                    .font(.headline)
                    .symbolRenderingMode(.hierarchical)
                Spacer()
                Text("\(targetWeightDisplay.formattedWholeOrTwoDecimals) \(unit.rawValue)")
                    .font(.title3.bold().monospacedDigit())
                    .foregroundStyle(Color.deltiqOrangeText)
            }

            DeltiqSegmentedPicker(
                options: [
                    DeltiqSegmentedOption(
                        BarType.standard,
                        label: String(localized: "barbell.loading.type.standard", bundle: .module)
                    ),
                    DeltiqSegmentedOption(
                        BarType.ezBar,
                        label: String(localized: "barbell.loading.type.ezBar", bundle: .module)
                    ),
                    DeltiqSegmentedOption(
                        BarType.trapBar,
                        label: String(localized: "barbell.loading.type.trapBar", bundle: .module)
                    )
                ],
                selection: $barType
            )
            .onChange(of: barType) { _, newValue in
                Self.rememberBarType(newValue, for: exerciseName)
            }

            Text(String(
                format: String(localized: "barbell.loading.barWeight", bundle: .module),
                effectiveBarWeightDisplay.formattedWholeOrTwoDecimals, unit.rawValue
            ))
                .font(.caption)
                .foregroundStyle(.secondary)

            // DEL-085 / DEL-092-Fix: PlateCalculator.calculate liefert ein
            // flaches `[PlateConfig]`, KEIN Wrapper-Struct mit `.plates` /
            // `.actualWeight`. `actualWeight` rechnen wir manuell (Stange +
            // 2× pro-Seite-Summe) — selbe Formel wie in PlateCalculatorView.
            let plates = PlateCalculator.calculate(target: targetWeightDisplay, bar: effectiveBarWeightDisplay, unit: unit)
            let perSideLoaded = plates.reduce(0.0) { $0 + Double($1.count) * $1.weight }
            let actualWeight = effectiveBarWeightDisplay + 2 * perSideLoaded

            if plates.isEmpty {
                Label {
                    Text("barbell.loading.empty", bundle: .module)
                } icon: {
                    Image(systemName: "minus")
                }
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                PlateBarVisualization(plates: plates, unit: unit)
                    .frame(height: 84)
                Text(perSideText(plates, unit: unit))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if abs(actualWeight - targetWeightDisplay) > 0.01 {
                Text(String(
                    format: String(localized: "barbell.loading.reachable", bundle: .module),
                    actualWeight.formattedWholeOrTwoDecimals, unit.rawValue,
                    (actualWeight - targetWeightDisplay).formattedWholeOrTwoDecimals, unit.rawValue
                ))
                    .font(.caption2)
                    .foregroundStyle(Color.deltiqOrangeText)
            }
        }
    }

    /// "Pro Seite: 2× 20 · 1× 10 · 1× 2,5" — kompakter Text-Output der
    /// Aufladungs-Liste, ergaenzt die visuelle Bar.
    ///
    /// Da PlateCalculator OHNEHIN pro weight nur einen Eintrag liefert
    /// (siehe `calculate()`-Implementation), ist das Dictionary-Grouping
    /// hier auch unnoetig — direkt iterieren ist klarer + bug-frei.
    private func perSideText(_ plates: [PlateConfig], unit: PlateCalculator.Unit) -> String {
        let parts = plates
            .sorted { $0.weight > $1.weight }
            .map { p in "\(p.count)× \(p.weight.formattedWholeOrTwoDecimals)" }
        return String(localized: "calc.plate.perSide", bundle: .module) + ": " + parts.joined(separator: " · ")
            + " \(unit.rawValue)"
    }
}

// MARK: - Entwuerfe

/// Getippte, noch nicht abgehakte Werte aller Satzzeilen (`SetDrafts`).
@MainActor
enum SetDraftStore {
    static var drafts = SetDrafts<PersistentIdentifier>()
}

// MARK: - DEL-058 LoggedSetValues

public struct LoggedSetValues: Sendable, Hashable {
    public let weight: Double
    public let reps: Int
    public let rir: Float
    public let distanceKm: Double?
    public let durationSeconds: Int?

    public init(
        weight: Double,
        reps: Int,
        rir: Float,
        distanceKm: Double? = nil,
        durationSeconds: Int? = nil
    ) {
        self.weight = weight
        self.reps = reps
        self.rir = rir
        self.distanceKm = distanceKm
        self.durationSeconds = durationSeconds
    }
}

// MARK: - P4a Round 3: UIKit swipe-to-log escape hatch

/// A custom, bare `UIGestureRecognizer` (deliberately NOT a
/// `UIPanGestureRecognizer` subclass — see below) that recognizes ONLY a
/// clean, mostly-horizontal RIGHTWARD drag, and fails itself as fast as
/// possible (after ~12pt of movement) for anything else — in particular
/// for a vertical drag, so an ancestor `ScrollView`'s own pan is freed
/// again almost immediately. The final pass/fail decision on release uses
/// the exact same thresholds the original brief specified for the
/// (ultimately non-working) pure-SwiftUI `DragGesture`:
/// `translation.width > 60` and `abs(translation.height) < abs(translation.width)`.
///
/// Root cause this works around (established empirically across two
/// rounds — see `swipeToLogRow`'s doc comment): `TabView(.page)` is backed
/// by a `UIPageViewController`, and each page additionally sits inside a
/// `ScrollView`. Both own real `UIScrollView` pan gesture recognizers that
/// SwiftUI's OWN gesture-priority system (`.simultaneousGesture`,
/// `.highPriorityGesture`) has no authority over. `SwipeAnchorView` below
/// calls the public `UIScrollView.panGestureRecognizer.require(toFail:)`
/// directly on every ancestor scroll view it finds — the documented,
/// supported way to make a child gesture win against a SPECIFIC ancestor
/// `UIScrollView`'s pan, without reconfiguring that scroll view's own
/// scrolling behavior or delegate. It additionally adds THIS instance
/// directly to the innermost ancestor scroll view via
/// `addGestureRecognizer` — an ordinary, supported way to have an
/// additional gesture recognizer observe a view's touches alongside its
/// own built-in ones — which is what lets it see a touch that hit-tests to
/// a `TextField`/`Button` drawn in front of it (see `shouldReceive touch:`
/// below for why that is necessary).
///
/// Subclassing bare `UIGestureRecognizer` (not `UIPanGestureRecognizer`) is
/// deliberate, not cosmetic: `UIPanGestureRecognizer`'s OWN default
/// `touchesMoved` logic auto-transitions `.possible → .began` after a few
/// points of movement, in parallel with — and potentially BEFORE — this
/// class's own direction classification runs. `.began → .failed` is not a
/// legal state transition, so forcing `.failed` for a vertical/leftward
/// drag after the superclass had already (silently) begun would either be
/// a no-op or undefined, leaving the recognizer stuck blocking the
/// ancestor `ScrollView` for the rest of that touch sequence — i.e. dead
/// vertical scrolling over an unlogged row. Managing `state` entirely by
/// hand, and staying in `.possible` until classification is actually
/// certain, avoids that failure mode outright.
final class RightSwipeGestureRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
    var onRightSwipe: (() -> Void)?
    /// The per-row `SwipeAnchorView` this instance belongs to. Used only by
    /// `shouldReceive touch:` to test "did this touch start within MY row's
    /// current bounds?" — see that method's doc. Set once by
    /// `SwipeAnchorView.init`, before the recognizer is ever attached to
    /// anything.
    weak var hitTestView: UIView?
    /// Identities of the ancestor scroll views' own `panGestureRecognizer`s
    /// that `SwipeAnchorView` wired via `require(toFail:)`. `shouldBeRequiredToFailBy`
    /// below answers "yes" ONLY to these — see that method's doc for why an
    /// unconditional "yes" is unsafe.
    var ancestorPanGestureRecognizerIDs: Set<ObjectIdentifier> = []

    private var startPoint: CGPoint = .zero
    private var committedDirection = false

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        delegate = self
    }

    override func reset() {
        super.reset()
        committedDirection = false
        startPoint = .zero
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard state == .possible, event.allTouches?.count == 1,
              let touch = touches.first, let view else {
            state = .failed
            return
        }
        startPoint = touch.location(in: view)
        // Deliberately stays `.possible` — see class doc.
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard !committedDirection, let touch = touches.first, let view else { return }
        let p = touch.location(in: view)
        let dx = p.x - startPoint.x
        let dy = p.y - startPoint.y
        // Too little movement yet to classify direction — keep waiting
        // rather than guessing from noise/jitter.
        guard abs(dx) + abs(dy) > 12 else { return }
        committedDirection = true
        if abs(dy) >= abs(dx) || dx < 0 {
            // Vertical-dominant OR leftward: bail out NOW, not at release,
            // straight from `.possible` (a legal transition we have not
            // yet left). A leftward drag can never satisfy the `dx > 60`
            // success guard below, so there is nothing to gain by holding
            // it — and failing early here (instead of waiting for
            // touchesEnded) leaves the ancestor TabView's pan the maximum
            // remaining amount of the SAME in-flight touch sequence to
            // still recognize a page-forward turn / a scroll from,
            // instead of only being freed after the finger has lifted.
            state = .failed
            return
        }
        // Only a rightward, horizontal-dominant drag reaches here. Now —
        // and only now — formally begin: the `width > 60` success
        // decision still happens on release (matching the original
        // `DragGesture.onEnded` semantics), so we must stay in the way of
        // the ancestor pan until then, but we no longer risk EVER calling
        // `.failed` from `.began` (see `touchesEnded`).
        state = .began
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        // NOTE: empirically confirmed live (temporary accessibility-value
        // instrumentation during the investigation, since removed): UIKit
        // auto-promotes a custom recognizer's `state` from `.began` to
        // `.changed` on its own once continuous tracking is under way, even
        // though this class never assigns `.changed` itself. An earlier
        // version of this guard only accepted `state == .began` here, so
        // EVERY genuine rightward swipe silently fell into the "else"
        // branch below once state had auto-promoted — a confirmed live
        // regression where `touchesMoved` correctly classified the drag and
        // committed, yet neither the log nor the page change ever
        // happened. Accepting both states is the fix.
        guard state == .began || state == .changed, let touch = touches.first, let view else {
            // Never left `.possible` (a tap, or a drag below the 12pt
            // classification floor) — `.possible -> .failed` is legal.
            state = .failed
            return
        }
        let p = touch.location(in: view)
        let dx = p.x - startPoint.x
        let dy = p.y - startPoint.y
        let isRightSwipe = dx > 60 && abs(dy) < abs(dx)
        if isRightSwipe {
            state = .ended
            onRightSwipe?()
        } else {
            // Committed rightward-dominant early but never reached the
            // 60pt threshold by release. We already left `.possible`, so
            // `.cancelled` (not `.failed`) is the legal "did not
            // recognize" terminal state from `.began` — `require(toFail:)`
            // dependents are freed by either.
            state = .cancelled
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        state = state == .possible ? .failed : .cancelled
    }

    // MARK: UIGestureRecognizerDelegate (self — instance-specific filtering)

    /// Empirically required (not just defense-in-depth): a FIRST version of
    /// this fix attached the recognizer to its own small per-row
    /// `.background` anchor view. That worked for a swipe starting in a
    /// `Spacer` gap between controls, but a swipe starting ON a `TextField`
    /// or the RIR `Button` — hit-tested to THAT sibling control, not to our
    /// background view — silently reached neither our recognizer NOR the
    /// ancestor `TabView`'s pan (verified live via `macbox ui swipe`: no
    /// log, no page change either). Gesture-recognizer touch delivery
    /// follows the hit-test view's ANCESTOR chain, and a `.background`
    /// sibling is not an ancestor of the control drawn in front of it.
    /// `SwipeAnchorView` now adds this recognizer directly to the nearest
    /// ancestor `UIScrollView` instead (a genuine ancestor of every control
    /// in the row, text fields included), and `shouldReceive touch:` below
    /// restricts it to touches that actually start within THIS row's own
    /// current bounds — so it behaves as if it were row-local, without
    /// requiring a shared cross-row registry.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let hitTestView else { return false }
        return hitTestView.bounds.contains(touch.location(in: hitTestView))
    }

    /// Defense-in-depth only: the REAL wiring is the direct
    /// `require(toFail:)` calls in `SwipeAnchorView.didMoveToWindow()`. Must
    /// NOT answer "yes" unconditionally — an earlier version did, and since
    /// this recognizer stays in `.possible` for the whole duration a finger
    /// is down, that made EVERY other gesture recognizer in the app (e.g.
    /// the row's own `.contextMenu` long-press-to-delete, see `SetRow.body`)
    /// wait on it too, risking starving long-press until finger-lift. Scoped
    /// to only the specific ancestor scroll-view pans this was wired against.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        ancestorPanGestureRecognizerIDs.contains(ObjectIdentifier(otherGestureRecognizer))
    }
}

/// Invisible, non-drawing, interaction-DISABLED anchor view installed via
/// `.background(...)` on an unlogged row's `inputRow`/`cardioInputRow` (see
/// `swipeToLogRow`). It never receives touches itself — `isUserInteractionEnabled
/// = false` — and exists only to answer "what is this row's current frame?"
/// for `RightSwipeGestureRecognizer.shouldReceive(touch:)`, and to locate the
/// ancestor `UIScrollView`s to attach the (per-row) recognizer instance to.
///
/// Because this view is placed INSIDE the row, which lives inside the
/// per-page `ScrollView`, which lives inside `TabView(.page)`'s page
/// content, it is necessarily a real descendant of both ancestor scroll
/// views in the actual rendered hierarchy — so walking the `superview`
/// chain upward from here is guaranteed to reach them, regardless of how
/// SwiftUI composes the rest of the tree. The recognizer itself is added to
/// the INNERMOST ancestor scroll view found (still an ancestor of every
/// control in the row, text fields included — see the recognizer's
/// `shouldReceive touch:` doc), while `require(toFail:)` is called against
/// every ancestor scroll view found, inner and outer alike.
final class SwipeAnchorView: UIView {
    let recognizer = RightSwipeGestureRecognizer(target: nil, action: nil)
    private weak var attachedScrollView: UIScrollView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        recognizer.hitTestView = self
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else {
            // Row was logged (swipeToLogRow stopped wrapping it) or
            // otherwise unmounted — detach so a stale recognizer never
            // lingers on the shared ancestor scroll view.
            attachedScrollView?.removeGestureRecognizer(recognizer)
            attachedScrollView = nil
            return
        }
        guard attachedScrollView == nil else { return }
        var ancestors: [UIScrollView] = []
        var current = superview
        while let candidate = current {
            if let scrollView = candidate as? UIScrollView {
                ancestors.append(scrollView)
            }
            current = candidate.superview
        }
        guard let innermost = ancestors.first else { return }
        innermost.addGestureRecognizer(recognizer)
        attachedScrollView = innermost
        recognizer.ancestorPanGestureRecognizerIDs = Set(
            ancestors.map { ObjectIdentifier($0.panGestureRecognizer) }
        )
        for scrollView in ancestors {
            scrollView.panGestureRecognizer.require(toFail: recognizer)
        }
    }

    deinit {
        attachedScrollView?.removeGestureRecognizer(recognizer)
    }
}

/// SwiftUI bridge for `SwipeAnchorView`. `updateUIView` refreshes the
/// closure on every SwiftUI re-render so it always calls back into the
/// CURRENT `SetRow` instance's `canLog`/`performCheckmarkLog` (captured by
/// the call site in `swipeToLogRow`), never a stale one from an earlier
/// render.
struct SwipeToLogAnchor: UIViewRepresentable {
    /// Fix nach Review (view-identity churn): statt diesen Anchor nur
    /// bedingt per `if isCompleted {...} else {...}` einzuhaengen (das
    /// aenderte SwiftUIs `_ConditionalContent`-Typ der ganzen Zeile bei
    /// jedem `isCompleted`-Wechsel, inkl. aller TextFields/Buttons — ein
    /// Teardown+Neuaufbau genau in dem Moment, in dem `performCheckmarkLog`
    /// die Checkmark-Spring-Animation per `withAnimation` startet), steuert
    /// `isEnabled` jetzt direkt den `UIGestureRecognizer` (Stock-API: "a
    /// disabled gesture recognizer does not receive touches" — Apple-Doku).
    /// Der Anchor selbst bleibt IMMER angehaengt; nur ob die Geste gerade
    /// aktiv ist, aendert sich.
    var isEnabled: Bool
    var onRightSwipe: () -> Void

    func makeUIView(context: Context) -> SwipeAnchorView {
        let view = SwipeAnchorView()
        view.recognizer.onRightSwipe = onRightSwipe
        view.recognizer.isEnabled = isEnabled
        return view
    }

    func updateUIView(_ uiView: SwipeAnchorView, context: Context) {
        uiView.recognizer.onRightSwipe = onRightSwipe
        uiView.recognizer.isEnabled = isEnabled
    }
}
#endif
