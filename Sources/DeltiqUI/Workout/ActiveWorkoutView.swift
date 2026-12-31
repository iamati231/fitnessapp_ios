#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import SwiftUI
import SwiftData
import DeltiqCore
import DeltiqData
import DeltiqActivities
import DeltiqHealth

/// `exerciseName` ist denormalisiert fuer den Blocked-Hint im UI; geht
/// NICHT in Equality/Hashing ein, damit Renames der Live-Exercise nicht
/// versehentlich den Lock zerschiessen.
@available(iOS 17.0, macOS 14.0, *)
public struct ActiveTimedSetID: Hashable, Sendable {
    public let exerciseID: PersistentIdentifier
    public let setIndex: Int
    public let exerciseName: String

    public init(exerciseID: PersistentIdentifier, setIndex: Int, exerciseName: String) {
        self.exerciseID = exerciseID
        self.setIndex = setIndex
        self.exerciseName = exerciseName
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(exerciseID)
        hasher.combine(setIndex)
    }

    public static func == (lhs: ActiveTimedSetID, rhs: ActiveTimedSetID) -> Bool {
        lhs.exerciseID == rhs.exerciseID && lhs.setIndex == rhs.setIndex
    }
}

@available(iOS 17.0, macOS 14.0, *)
public struct ActiveWorkoutView: View {

    @Bindable public var session: WorkoutSession
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(AppNavigation.self) private var navigation
    @Environment(RestTimerActivityController.self) private var restTimerActivity
    @Environment(PRNotificationCenter.self) private var prNotifications
    @Environment(HealthKitController.self) private var healthKit

    /// Globaler PR-Celebration-Toggle aus Settings. Wenn false,
    /// skippen wir Save-Screen-Popups, Live-Activity-Linger und Notifications.
    /// PR-Detection selbst (Trophy-Room) bleibt unangetastet.
    @AppStorage("pref_pr_celebrations") private var prCelebrationsEnabled: Bool = true

    /// Globaler Opt-out fuer Warmup-/Cooldown-Uebungen. Wenn `false`,
    /// werden alle Uebungen mit `role == .warmup` oder `.cooldown` in der
    /// Active-Workout-Ansicht versteckt — der Paginator springt direkt zur
    /// ersten Working-Set-Uebung, die Stats-Karte zaehlt sie nicht mit, und
    /// auch HealthKit-Categorization beruecksichtigt nur das, was der User
    /// tatsaechlich macht.
    @AppStorage("pref_show_warmups") private var showWarmups: Bool = true

    /// Gleiche Keys wie RestTimerBar/Settings — gaten die
    /// Background-Notification fürs Timer-Ende. Beide aus = kein Banner.
    @AppStorage("pref_timer_sound") private var timerSoundEnabled: Bool = true
    @AppStorage("pref_timer_haptics") private var timerHapticsEnabled: Bool = true

    /// Interference-Banner-Dismiss-State. User kann das Warn-Banner
    /// per Tap auf "x" wegklicken; persistiert nur fuer diese Session-View-
    /// Instanz (State, kein AppStorage — bei der naechsten Session
    /// soll's wieder erscheinen, wenn die Bedingungen erfuellt sind).
    @State private var interferenceWarningDismissed: Bool = false

    /// Recent-Cardio-Sessions fuer die Interference-Detection.
    /// FetchDescriptor mit Datums-Predikat auf die letzten 24 Stunden,
    /// nur isCompleted-Sessions.
    @Query private var recentSessions: [WorkoutSession]

    /// README 2.16 (28c): liefert die Tonlage fuer `PRCelebration.make` -
    /// Emoji nur bei "Motivierend", damit PR-Feier und Coach-Texte
    /// konsistent bleiben.
    @Query private var profiles: [UserBodyProfile]

    /// Aktuelle Page in der paginierten TabView. 0..N-1 sind die
    /// Uebungs-Pages, Page N ist die "Finish"-Seite mit Save/Discard.
    @State private var currentPageIndex: Int = 0

    /// Audit-Fund Modul 19: Schutz gegen einen laengst veralteten, per
    /// `asyncAfter` verzoegerten `maybeAutoAdvance`-Seitenwechsel. Wird bei
    /// jeder Aenderung von `currentPageIndex` erhoeht (manuelle Navigation
    /// zaehlt genauso wie Auto-Advance selbst); ein verzoegerter Closure
    /// darf nur dann noch feuern, wenn sich seit seiner Planung nichts
    /// geaendert hat.
    @State private var pageNavigationGeneration: Int = 0

    @State private var showingFinishConfirm = false
    @State private var showingDiscardConfirm = false

    @State private var saveErrorMessage: String?

    @State private var showingAdHocPicker = false

    /// Session-weiter Single-Lock fuer time-based Halte-
    /// Timer. Nur EIN Halte-Set (Exercise × setIndex) darf gleichzeitig
    /// laufen. DEL-097 hat ursprünglich nur Exercise-Identitaet gespeichert
    /// → mehrere Saetze derselben Uebung konnten parallel starten (Regression
    /// auf dem Screenshot). DEL-108 schliesst die Luecke mit dem
    /// `ActiveTimedSetID`-Tuple.
    /// Wichtig: Rein UI-State, NICHT persistiert — wenn die App killt
    /// werden Timer eh nicht resumed (sind `@State` in der Row), also
    /// muss der Lock auch nicht ueberleben.
    @State private var activeTimedSet: ActiveTimedSetID?

    /// Rest-timer state. nil = no timer running.
    @State private var restTimerEnd: Date?
    @State private var restTimerOriginalSeconds: Int = 0
    /// Formatted background-notification text, stashed at `startRestTimer`
    /// time so `adjustRestTimer(by:)` can re-schedule after a +/-15s press
    /// without needing the `exercise`/`entry`/`setIndex` that produced it.
    @State private var restTimerNotificationTitle: String?
    @State private var restTimerNotificationBody: String?
    /// Letzte Uebung/Satz-Position, waehrend derer eine Pause lief - erlaubt
    /// `continueLoggingAfterRest()`, die Session-Live-Activity beim
    /// Pausen-Ende auf die Logging-Anzeige zurueckzuschalten, ohne die
    /// Uebung erneut uebergeben zu bekommen.
    @State private var restTimerExerciseName: String?
    @State private var restTimerSetNumber: Int = 1
    @State private var restTimerTotalSets: Int = 1
    /// Drives the fullscreen `RestTimerOverlay` hero-moment (P4b) —
    /// deliberately separate from `restTimerEnd` so the persistent
    /// `RestTimerBar` (gated on `restTimerEnd` alone, see `.safeAreaInset`
    /// below) keeps surviving after the overlay auto-dismisses.
    @State private var showRestTimerOverlay = false

    @State private var exerciseToEdit: Exercise?
    @State private var exercisePendingDelete: Exercise?

    /// Geraet fehlt/besetzt: oeffnet den Austausch-Dialog fuer diese Uebung (`ExerciseReplaceSheet`). Haelt den
    /// eingefrorenen Session-Eintrag UND die Live-Zeile - `SessionExerciseReplacer` braucht beide.
    @State private var replaceRequest: ReplaceRequest?

    private struct ReplaceRequest: Identifiable {
        let entry: TrainingDayContentSnapshot.ExerciseEntry
        let exercise: Exercise
        var id: Int { entry.orderIndex }
    }

    /// `discardWorkout()` deletes `session` (and its ad-hoc
    /// `day`) and calls `dismiss()`, which triggers this view's own
    /// `.onDisappear { sweepEmptyAdHocSession() }` — that sweep re-reads
    /// `session.isAdHoc`/`isCompleted`/`logs.isEmpty` on the very object just
    /// marked for deletion (still readable pre-save) and, for an empty
    /// ad-hoc session, all three still evaluate true, so it deletes `session`
    /// and `day` a SECOND time. Harmless with SwiftData today, but relies on
    /// undocumented behavior for a very common path (open an ad-hoc workout,
    /// discard it immediately). This flag makes the sweep a deliberate no-op
    /// once `discardWorkout()` has already handled cleanup.
    @State private var isDiscarding = false

    public init(session: WorkoutSession) {
        self.session = session
    }

    /// Gleiche Loeschungs-Race wie PlanEditorView/DayEditorView
    /// - `session` wird im init eingesammelt und in `body`
    /// ungeprueft gelesen. Anders als dort leitet der init hier kein `@State`
    /// aus `session` ab, daher genuegt der body-Split ohne Aenderung am init.
    internal var isSessionStillValid: Bool { session.modelContext != nil }

    public var body: some View {
        if isSessionStillValid {
            validBody
        } else {
            Color.clear.onAppear { dismiss() }
        }
    }

    private var validBody: some View {
        // Signature-Geruest 1.2/1.3: eigene Kopfzone (Eyebrow = Live-Timer)
        // statt navigationTitle, Kontextzeile statt statsCard. Der Rest der
        // paginatedBody-Struktur (TabView.page mit einer ExerciseCard pro
        // Seite) bleibt unangetastet - .deltiqScreen() eignet sich hier
        // NICHT, weil es eine eigene ScrollView um den gesamten Inhalt legt,
        // die mit der TabView-Pagination kollidieren wuerde.
        VStack(spacing: 0) {
            // War ein `@State private var now` + `.onReceive`
            // -Combine-Timer, der `now` bei JEDEM Tick unbedingt schrieb, nur
            // um ein Redraw zu erzwingen - exakt das Muster, das in
            // TimedWorkoutPlayerView.swift bereits als Ursache des
            // Vordergrund-Freeze-Bugs identifiziert wurde (siehe dortiger
            // Kommentar bei `tick`). `TimelineView` uebernimmt den Redraw
            // jetzt eigenstaendig, `context.date` ist die sichtbare Eingabe.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                DeltiqHeader(
                    eyebrow: String(
                        format: String(localized: "active.context.eyebrow.running", bundle: .module),
                        formattedDuration(at: context.date)
                    ),
                    title: session.displayDayName,
                    onBack: { dismiss() },
                    actions: headerActions
                )
            }

            VStack(alignment: .leading, spacing: 12) {
                interferenceBanner
                activeContextRow
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)

            paginatedBody
        }
        .background(Color.Deltiq.background.ignoresSafeArea())
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .navigationBarBackButtonHidden(true)
        .overlay(alignment: .bottom) {
            timedWorkoutSaveErrorOverlay(saveErrorMessage)
        }
        // .navigationBarBackButtonHidden(true) nimmt auf iOS die
        // Swipe-Back-Geste als Nebenwirkung mit runter - siehe
        // deltiqSwipeBackEnabled()-Dokumentation in Theme.swift.
        .deltiqSwipeBackEnabled()
        .keyboardDismissToolbar()
        // Session-weite Live Activity (Logging-Phase) - laeuft die ganze
        // Session ueber, nicht nur waehrend Pausen (vorher gab es
        // ausserhalb von Pausen gar keine Live Activity). Idempotent:
        // "Fortsetzen" baut diese View neu auf und ruft .onAppear erneut,
        // `beginSession` adoptiert dann die schon laufende Activity statt
        // eine zweite anzulegen.
        .onAppear {
            restTimerActivity.beginSession(
                sessionKey: session.backgroundSessionKey,
                workoutStartDate: session.startTime,
                exerciseName: session.liveDay?.displayName ?? "",
                setNumber: 1,
                totalSets: 1,
                texts: restTimerLiveTexts(setNumber: 1, totalSets: 1)
            )
        }
        // Wenn ein Halte-Timer-Set startet, killt das den Rest-
        // Timer sofort. Rationale — ein laufender Pausen-Timer waehrend
        // einer aktiven Plank ist semantisch widerspruechlich (User
        // pausiert nicht, sondern haelt aktiv). Wir clearen die Bar, ohne
        // Sound/Haptic-Feedback (ist kein Timer-Ende, nur Cleanup).
        .onChange(of: activeTimedSet) { oldValue, newValue in
            guard oldValue == nil, newValue != nil else { return }
            if restTimerEnd != nil {
                restTimerEnd = nil
                cancelRestTimerNotification()
                continueLoggingAfterRest()
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let end = restTimerEnd {
                RestTimerBar(
                    endDate: end,
                    originalSeconds: restTimerOriginalSeconds,
                    onDismiss: { _ in
                        restTimerEnd = nil
                        // Bei .completed im Vordergrund hat die
                        // Notification nie gefeuert (Foreground-Suppression)
                        // — pending + delivered abräumen ist in beiden
                        // Fällen das Richtige. Reason wird nicht mehr
                        // gebraucht: beide Faelle schalten jetzt gleich auf
                        // Logging um statt die Activity zu beenden.
                        cancelRestTimerNotification()
                        continueLoggingAfterRest()
                    },
                    onAdjust: { adjustRestTimer(by: $0) }
                )
            }
        }
        // Statt einem flachen Confirmation-Dialog jetzt ein
        // Half-Sheet, das den User nach dem subjektiven Session-Gefuehl
        // fragt. Das Feeling fliesst in den `ProgressionApplicator` ein:
        // Bei "Sehr schwer" oder "Zerstoert" wird jede `.increaseWeight`-
        // Action gevetoed.
        .sheet(isPresented: $showingFinishConfirm) {
            FinishWorkoutSheet(
                durationText: finishSheetDurationText,
                setsCount: loggedSetsCount,
                volumeText: formatVolume(),
                sessionCategory: dayCategory,
                distanceText: formatTotalDistance(),
                avgPaceText: formatAveragePace(),
                showGearPicker: sessionHasLoggedCardio,
                onConfirm: { feeling, gear in
                    showingFinishConfirm = false
                    session.sessionFeeling = feeling.rawValue
                    // Gear zuweisen + Cardio-Distanz auf
                    // Gear buchen (auch bei Mixed Workouts). `distanceKm` ist
                    // bei Strength-Logs nil → totalKm zaehlt nur die Cardio-km.
                    if let gear, sessionHasLoggedCardio {
                        session.gear = gear
                        // Buchung ueber GearOdometer — den einen
                        // Schreiber von currentDistanceKm.
                        GearOdometer.book(
                            deltaKm: GearOdometer.distanceKm(of: session),
                            to: gear
                        )
                    }
                    finishWorkout()
                },
                onCancel: { showingFinishConfirm = false }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .confirmationDialog(
            Text("active.confirm.discard.title", bundle: .module),
            isPresented: $showingDiscardConfirm,
            titleVisibility: .visible
        ) {
            Button(role: .destructive) {
                discardWorkout()
            } label: {
                Text("active.action.discard", bundle: .module)
            }
            Button(role: .cancel) {} label: {
                Text("common.cancel", bundle: .module)
            }
        } message: {
            Text(String(format: String(localized: "active.discard.message", bundle: .module), loggedSetsCount))
        }
        .sheet(isPresented: $showingAdHocPicker) {
            ExerciseLibraryPickerSheet(
                planEnvironment: nil,
                onSelect: { template in
                    addAdHocExercise(from: template)
                    showingAdHocPicker = false
                },
                onCreateCustom: { draft in
                    addAdHocCustomExercise(draft)
                    showingAdHocPicker = false
                }
            )
        }
        // Edit-Sheet fuer Ad-Hoc-Uebungen. ExerciseEditorView ist
        // fuer day.plan == nil voll editierbar (isReadOnly greift nur bei
        // Template-Plaenen) — Sets/Reps/Pause/RIR/Equipment-Flags/Notes
        // koennen also mitten im Workout angepasst werden.
        .sheet(item: $exerciseToEdit) { exercise in
            NavigationStack {
                ExerciseEditorView(exercise: exercise)
            }
            // P8 Stufe-2: "ausdrücklich innerhalb der Session" vorgenommene
            // Änderung — aktualisiert den eigenen Snapshot-Eintrag dieser
            // Ad-hoc-Übung (Guard in `recordAdHocExerciseEdited` lehnt
            // regulaere Plan-Sessions ohnehin ab; dieses Sheet ist dafuer
            // sowieso nicht erreichbar, siehe `onEdit`-Gate oben).
            .onDisappear {
                TrainingDayContentSnapshotWriter.recordAdHocExerciseEdited(exercise, within: session, in: modelContext)
            }
        }
        // Geraet fehlt/besetzt: Austausch-Dialog (Reichweite + Ersatzuebung). Der Austausch selbst - Plan, Snapshot und
        // Geraete-Profil in EINEM Save - laeuft in `SessionExerciseReplacer`; scheitert er, ist nichts veraendert.
        .sheet(item: $replaceRequest) { request in
            ExerciseReplaceSheet(
                entry: request.entry,
                siblings: replacementSiblings(of: request.entry),
                equipmentProfile: equipmentPlanningContext?.effectiveProfile ?? .gymFull,
                baselineBands: profiles.first?.baselineAssessment.map { BaselineAssessmentEvaluator.evaluate($0) },
                canExcludeEquipment: profiles.first != nil,
                onConfirm: { alternative, scope in
                    replaceExercise(request, with: alternative, scope: scope)
                }
            )
        }
        .confirmationDialog(
            Text("active.exercise.removeConfirmTitle", bundle: .module),
            isPresented: Binding(
                get: { exercisePendingDelete != nil },
                set: { if !$0 { exercisePendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(role: .destructive) {
                if let exercise = exercisePendingDelete {
                    deleteAdHocExercise(exercise)
                }
                exercisePendingDelete = nil
            } label: {
                Text("active.exercise.removeConfirmCta", bundle: .module)
            }
            Button(role: .cancel) {
                exercisePendingDelete = nil
            } label: {
                Text("common.cancel", bundle: .module)
            }
        } message: {
            Text("active.exercise.removeConfirmMessage", bundle: .module)
        }
        .onDisappear {
            sweepEmptyAdHocSession()
        }
        // P4b: fullscreen hero-moment the instant a rest period starts.
        // Must come AFTER `.safeAreaInset(edge: .bottom)` above in the
        // modifier chain — a later `.overlay` draws on top of the view's
        // full bounds as they stand at that point, inset bar included, so
        // the dim scrim actually covers `RestTimerBar` (and its tap target)
        // instead of leaving it exposed above an otherwise-dimmed screen.
        .overlay {
            if showRestTimerOverlay, let end = restTimerEnd {
                RestTimerOverlay(
                    endDate: end,
                    originalSeconds: restTimerOriginalSeconds,
                    onDismiss: { reason in
                        showRestTimerOverlay = false
                        if reason == .skipped {
                            // Same three-step skip path as RestTimerBar's own
                            // onDismiss above (the .safeAreaInset block) —
                            // every rest-timer-ending path needs all three,
                            // see cancelRestTimerNotification()'s doc comment.
                            restTimerEnd = nil
                            cancelRestTimerNotification()
                            continueLoggingAfterRest()
                        }
                    }
                )
            }
        }
    }

    // MARK: Sections

    /// Signature-Geruest 1.2: max. 2 Kopfzeilen-Aktionen. "+Übung" nur bei
    /// non-empty Ad-Hoc-Sessions (User darf jederzeit weitere Uebungen
    /// einschieben, Plan-Sessions kriegen den Button bewusst NICHT — dort
    /// kommt die Uebungs-Liste aus dem Plan und mid-workout-Adds wuerden
    /// den Pagination-State unter den Fuessen wegrotieren). Ellipsis ist
    /// immer da und haengt am bereits existierenden Discard-Dialog.
    private var headerActions: [DeltiqHeaderAction] {
        var actions: [DeltiqHeaderAction] = []
        if session.isAdHoc, let day = session.liveDay, !day.activeExercises.isEmpty {
            actions.append(DeltiqHeaderAction(systemImage: "plus", accessibilityLabel: String(localized: "common.add", bundle: .module)) {
                showingAdHocPicker = true
            })
        }
        // Explizites `menu:`-Label statt bare trailing closure - sonst muss
        // der Compiler zwischen den beiden DeltiqHeaderAction-Initializern
        // (action: () -> Void vs. menu: () -> MenuContent) per Typ-Inferenz
        // entscheiden, was bei einem View-liefernden Closure-Body unnoetig
        // fragil waere.
        actions.append(DeltiqHeaderAction(systemImage: "ellipsis", accessibilityLabel: String(localized: "common.moreOptions", bundle: .module), menu: {
            Button(role: .destructive) {
                showingDiscardConfirm = true
            } label: {
                Text("active.action.discard", bundle: .module)
            }
        }))
        return actions
    }

    /// DEL-061 + DEL-081, umgestellt auf Signature-Geruest 1.3: ersetzt die
    /// bisherige statsCard (Dauer|Saetze/Distanz|Volumen/Pace) durch zwei
    /// Kapseln. Dauer wandert in den Eyebrow (Live-Timer, siehe body).
    /// Die zweite Kapsel passt sich an die Tages-Kategorie an: bei reinem
    /// Cardio zeigt sie Distanz statt Volumen (Ruecksprache — eine woertlich
    /// feste "Volumen"-Kapsel waere an einem Cardio-Tag bedeutungslos, weil
    /// Cardio-Logs keine Gewicht×Wdh-Volumen-Zahl haben). ⌀-Pace und die
    /// Satz-Zaehlung fallen damit aus der Kopfzone — beide bleiben aber
    /// weiterhin Teil des Finish-Sheets (siehe .sheet(isPresented:
    /// $showingFinishConfirm) weiter oben, unveraendert).
    @ViewBuilder
    private var activeContextRow: some View {
        let exercises = resolvedExercises
        let currentVolumeKg = session.logs.reduce(0.0) { $0 + $1.weight * Double($1.reps) }
        let secondPill: DeltiqContextItem? = {
            if dayCategory == .pureCardio {
                return DeltiqContextItem(
                    String(
                        format: String(localized: "active.context.distance", bundle: .module),
                        formatTotalDistance(stripUnit: true)
                    ),
                    style: .neutral
                )
            }
            guard currentVolumeKg > 0 else { return nil }
            return DeltiqContextItem(
                String(
                    format: String(localized: "active.context.volume", bundle: .module),
                    formatVolume()
                ),
                style: .neutral
            )
        }()

        if !exercises.isEmpty {
            if currentPageIndex < exercises.count {
                // %1$d/%2$d bewusst manuell ersetzt statt via String(format:) -
                // gleiche Konvention wie an anderen Mehrfach-Platzhalter-
                // Stellen im Catalog (z.B. dashboard.openSession.message.
                // withInfo): vermeidet %d-vs-%lld-Interger-Groessen-
                // Mismatches bei mehreren positionellen Platzhaltern.
                let exerciseTemplate = String(localized: "active.context.exercise", bundle: .module)
                let exerciseText = exerciseTemplate
                    .replacingOccurrences(of: "%1$d", with: "\(currentPageIndex + 1)")
                    .replacingOccurrences(of: "%2$d", with: "\(exercises.count)")
                let firstPill = DeltiqContextItem(exerciseText, style: .accent)
                let items = secondPill.map { [firstPill, $0] } ?? [firstPill]
                DeltiqContextRow(items)
            } else {
                DeltiqContextRow(secondPill.map { [$0] } ?? [])
            }
        }
    }

    // MARK: - DEL-086 Hybrid-Interference-Banner

    /// True wenn der User in den letzten 24h eine harte Cardio-Einheit
    /// absolviert hat UND heute schwere Lower-Body-Compounds geplant sind.
    /// Logik in `InterferenceDetector` (Core, pure value-type).
    private var shouldShowInterferenceWarning: Bool {
        guard !interferenceWarningDismissed else { return false }
        // `ActiveRecoveryDay`s eigene Uebungen ("Bodyweight Squat",
        // "Bodyweight Lunges") matchen selbst `heavyLowerBodyKeywords` -
        // ohne diesen Ausschluss wuerde der leichteste, extra fuer
        // Erholung gedachte Tag im Plan faelschlich eine Verletzungs-
        // Warnung zeigen.
        guard session.liveDay?.localizationKey != ActiveRecoveryDay.localizationKey else { return false }
        let cutoff = Calendar.current.date(byAdding: .hour, value: -24, to: Date()) ?? Date.distantPast
        let recentCardioTuples = recentSessions
            .filter { $0.isCompleted && !$0.isRestDay && $0.endTime >= cutoff }
            .filter { $0.persistentModelID != session.persistentModelID } // nicht die JETZT laufende
            .filter { $0.logs.contains { $0.resolvedIsCardio } }
            .map { sess -> (feeling: Int?, durationMin: Int, distanceKm: Double) in
                (feeling: sess.sessionFeeling,
                 durationMin: sess.durationMinutes,
                 distanceKm: sess.totalDistanceKm)
            }
        // Interference-Detection schaut nur auf das, was der User
        // tatsaechlich macht — gefilterte Warmup-Liste, falls Toggle off.
        // P8 Stufe-2: Namen aus dem eingefrorenen Inhaltsstand dieser Session.
        let plannedNames = resolvedExercises.map { $0.entry.nameSnapshot }
        return InterferenceDetector.shouldWarn(
            recentCardioSessions: recentCardioTuples,
            plannedExerciseNames: plannedNames
        )
    }

    @ViewBuilder
    private var interferenceBanner: some View {
        if shouldShowInterferenceWarning {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.deltiqOrange)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text("active.interference.title", bundle: .module)
                        .font(.subheadline.weight(.semibold))
                    Text("active.interference.message", bundle: .module)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Button {
                    withAnimation(.easeOut(duration: 0.2)) {
                        interferenceWarningDismissed = true
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                        .font(.title3)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("active.interference.dismiss", bundle: .module))
            }
            .padding(12)
            .background(Color.deltiqOrange.opacity(0.10))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .innerLightStroke(cornerRadius: 12, opacity: 0.08)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    /// Tages-Kategorie aus der Plan-Day-Komposition. Mixed-Day =
    /// mind. eine Cardio- UND mind. eine Strength-Uebung. Wir lesen das aus
    /// `day.activeExercises`, NICHT aus den geloggten Saetzen — sonst
    /// switcht der Header von "pureStrength" zu "mixed" mitten in der
    /// Session, sobald der User das erste Cardio-Set abhakt.
    private var dayCategory: SessionCategory {
        // Respektiert Warmup-Filter — wenn der User Warmups off-toggled,
        // wird ein Hybrid-Day mit Run-Warmup + Strength als pureStrength
        // klassifiziert.
        let exercises = resolvedExercises
        guard !exercises.isEmpty else { return .pureStrength }
        let hasCardio = exercises.contains { $0.entry.isCardio }
        let hasStrength = exercises.contains { !$0.entry.isCardio }
        switch (hasStrength, hasCardio) {
        case (true, true):   return .mixed
        case (false, true):  return .pureCardio
        default:             return .pureStrength
        }
    }

    /// Paging-aware Cardio-Detection FUER DEN HEADER.
    ///   * Reiner Cardio-Day → immer Cardio-Header.
    ///   * Reiner Strength-Day → immer Strength-Header.
    ///   * Mixed-Day → Header reagiert auf die GERADE SICHTBARE Page
    ///     (`currentPageIndex`). Auf der Bankdruecken-Page = Strength-
    ///     Header, auf der Run-Page = Cardio-Header.
    private var isCardioSession: Bool {
        let exercises = resolvedExercises
        guard !exercises.isEmpty else { return false }
        let allCardio = exercises.allSatisfy { $0.entry.isCardio }
        let allStrength = exercises.allSatisfy { !$0.entry.isCardio }
        if allCardio   { return true }
        if allStrength { return false }
        guard currentPageIndex >= 0, currentPageIndex < exercises.count else {
            return false
        }
        return exercises[currentPageIndex].entry.isCardio
    }

    /// True wenn die Session MINDESTENS eine Cardio-Uebung mit
    /// geloggter Distanz oder Dauer enthaelt — unabhaengig davon, ob das
    /// Workout rein Cardio oder gemischt (Kraft + Cardio) war. Steuert die
    /// Sichtbarkeit des Gear-Pickers + die Distanz-Buchung. Bewusst getrennt
    /// von der Health-Klassifikation (`HealthWorkoutPlanner`): ein Mix-Day mit
    /// wenig Cardio soll als Krafttraining in Apple Health landen, aber sehr
    /// wohl Laufschuhe zuordnen koennen.
    private var sessionHasLoggedCardio: Bool {
        session.logs.contains { log in
            log.resolvedIsCardio
            && (((log.distanceKm ?? 0) > 0) || ((log.durationSeconds ?? 0) > 0))
        }
    }

    /// Summe aller `distanceKm` der Session-Logs. Format: "5,5 km".
    /// Optional ohne "km"-Suffix (wenn das Label bereits "Distanz km"
    /// signalisiert — Mixed-Header).
    private func formatTotalDistance(stripUnit: Bool = false) -> String {
        let total = session.logs.compactMap(\.distanceKm).reduce(0.0, +)
        guard total > 0 else { return "—" }
        // Nicht `Int(total)`: ein frueher gespeicherter Riesenwert liesse die App abstuerzen (Review TR2-03).
        let valueStr = total.formattedWholeOrTwoDecimals
        guard !stripUnit else { return valueStr }
        return String(format: String(localized: "active.finish.valueWithKm", bundle: .module), valueStr)
    }

    /// Gewichtete Average-Pace ueber die Cardio-Logs der Session, ohne das
    /// Gehen zum Auf- und Auslaufen (siehe `CardioPace`).
    /// `total_seconds / total_km` → korrekt auch bei unterschiedlichen
    /// Splits pro Set.
    private func formatAveragePace() -> String {
        guard let totals = CardioPace.totals(session.logs.map(\.paceSample), keepWalkingOnlySessions: true)
        else { return "—:——" }
        let pace = PaceCalculator.minutesPerKm(
            distanceKm: totals.distanceKm, durationSeconds: totals.durationSeconds)
        // Wir wollen die "/km"-Suffix-Variante hier KOMPAKT — also Format
        // selbst kuerzen.
        guard let pace, pace > 0 else { return "—:——" }
        let totalSeconds = Int((pace * 60.0).rounded())
        return String(format: "%d:%02d", totalSeconds / 60, totalSeconds % 60)
    }

    @ViewBuilder
    private var paginatedBody: some View {
        // Empty-check faellt jetzt auf das gefilterte Set —
        // wenn der User Warmups deaktiviert hat, aber ein Tag NUR Warmups
        // enthaelt, zeigen wir die Empty-State-Karte.
        let exercises = resolvedExercises
        if !exercises.isEmpty {
            #if os(iOS)
            TabView(selection: $currentPageIndex) {
                // Identitaet ueber die Uebung selbst, nicht
                // die Array-Position - sonst uebernimmt SwiftUI nach dem
                // Loeschen einer Uebung mitten im Ad-Hoc-Workout die bereits
                // gemountete SetRow-Instanz (samt getippter Werte) fuer die
                // nachgerueckte Uebung an derselben Position weiter.
                ForEach(Array(exercises.enumerated()), id: \.element.id) { idx, item in
                    ScrollView {
                        exercisePageContent(item, idx: idx)
                            .padding()
                    }
                    .tag(idx)
                }
                // Finish-Page als letzte Tab
                ScrollView {
                    actionsCard
                        .padding()
                }
                .tag(exercises.count)
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))
            .onChange(of: currentPageIndex) { _, _ in pageNavigationGeneration += 1 }
            #else
            // macOS-Preview-Fallback: keine paginierte TabView, klassische
            // ScrollView-Liste.
            ScrollView {
                VStack(spacing: 14) {
                    ForEach(Array(exercises.enumerated()), id: \.element.id) { idx, item in
                        exercisePageContent(item, idx: idx)
                    }
                    actionsCard
                }
                .padding()
            }
            #endif
        } else if session.isAdHoc {
            // Empty-State fuer eine frisch gestartete Ad-Hoc-Session.
            // KEIN "Diese Session hat keine Uebungen"-Warnton — das ist hier
            // der erwartete Zustand. Stattdessen freundlicher Hero-CTA, der
            // direkt in den ExercisePicker springt.
            adHocEmptyState
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    Label {
                        Text("active.empty.session.title", bundle: .module)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                    }
                        .font(.headline)
                    Text("active.empty.session.message", bundle: .module)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 16))
                actionsCard
                    .padding(.horizontal)
                    .padding(.top, 12)
            }
        }
    }

    /// P8 Stufe-2: EINZIGE Stelle, die aus einem aufgelösten Snapshot-
    /// Eintrag die tatsächliche Karte baut — live editierbar/loggbar
    /// (`.live`) oder read-only mit sichtbarem Hinweis (`.removedFromLiveDay`,
    /// die zugehörige Live-Übung wurde extern gelöscht, während die Session
    /// offen war). Niemals ein Snapshot-Eintrag OHNE Live-Gegenstück
    /// stillschweigend übersprungen.
    @ViewBuilder
    private func exercisePageContent(_ item: ResolvedSessionExercise, idx: Int) -> some View {
        switch item {
        case .live(let entry, let exercise):
            ExerciseCard(
                exercise: exercise,
                content: entry,
                session: session,
                current5kReferenceSeconds: nil,
                isGeneratorPlan: (session.liveDay?.plan?.generationSource).map { $0 != .manual } ?? false,
                activeTimedSet: $activeTimedSet,
                onSetLogged: { setIndex in
                    startRestTimer(for: exercise, entry: entry, setIndex: setIndex)
                    maybeAutoAdvance(after: exercise, targetSets: entry.sets, currentIndex: idx)
                },
                onEdit: session.isAdHoc ? { exerciseToEdit = exercise } : nil,
                onDelete: session.isAdHoc ? { requestDeleteExercise(exercise) } : nil,
                // Geraet fehlt/besetzt: Austausch nur in Plan-Sessions und nur fuer Katalog-Kraftuebungen ohne
                // geloggten Satz (`SessionExerciseReplacer.canReplace`).
                onReplace: canOfferReplace(exercise, entry: entry)
                    ? { replaceRequest = ReplaceRequest(entry: entry, exercise: exercise) }
                    : nil
            )
            // Nach einem Austausch erbt die neue Uebung den `orderIndex` (= ForEach-Identitaet) - eigene Karten-
            // Identitaet, damit weder getippte, noch nicht geloggte Satzwerte der alten Uebung uebernommen werden.
            .id(exercise.forEachIdentity)
        case .removedFromLiveDay(let entry):
            RemovedExerciseCard(entry: entry)
        }
    }

    /// Austausch nur fuer Katalog-Kraftuebungen (Cardio und eigene Uebungen haben keine Ersatzkandidaten) und nur,
    /// solange `SessionExerciseReplacer.canReplace` es erlaubt (Plan-Session, offen, noch kein Satz dieser Uebung).
    private func canOfferReplace(_ exercise: Exercise, entry: TrainingDayContentSnapshot.ExerciseEntry) -> Bool {
        !entry.isCardio
            && ExerciseLibraryData.byName[entry.nameSnapshot] != nil
            && SessionExerciseReplacer.canReplace(exercise, in: session)
    }

    /// Die uebrigen Uebungen dieser Session als Specs - der Dialog bietet nie eine Uebung an, die der Tag schon traegt.
    private func replacementSiblings(of entry: TrainingDayContentSnapshot.ExerciseEntry) -> [ExerciseSpec] {
        guard case .available(let snapshot) = session.contentSnapshotState else { return [] }
        return snapshot.exercises.filter { $0.orderIndex != entry.orderIndex }.map(\.planSpec)
    }

    /// Wie in `PlanEditorView`: der EFFEKTIVE Geraete-Kontext (inkl. Gym-Standardannahme), nicht das rohe Profil - ein
    /// Gym-Nutzer ohne eigene Einrichtung bekommt sonst keine Kandidaten.
    private var equipmentPlanningContext: EquipmentPlanningContext? {
        guard let profile = profiles.first else { return nil }
        return EquipmentPlanningResolver.resolve(
            environment: profile.environment,
            individualProfile: profile.equipmentProfile,
            confirmedComplete: profile.equipmentProfileConfirmedComplete
        )
    }

    private func replaceExercise(
        _ request: ReplaceRequest, with alternative: ExerciseTemplateSpec, scope: ExerciseReplacementScope
    ) {
        // Ein zweiter Tipp auf "Ersetzen", solange der Dialog noch ausblendet, kommt mit der schon verbrauchten Anfrage.
        guard replaceRequest != nil else { return }
        let replaced = SessionExerciseReplacer.replace(
            request.entry, liveExercise: request.exercise, with: alternative, scope: scope,
            in: session, profile: profiles.first, context: modelContext
        )
        replaceRequest = nil
        // Alles oder nichts: bei `nil` ist weder Plan noch Snapshot noch Geraete-Profil veraendert.
        if replaced == nil { showTimedWorkoutSaveErrorToast($saveErrorMessage) }
    }

    /// Hero-Empty-State fuer Ad-Hoc-Sessions ohne geloggte Uebungen.
    /// Primaerer CTA "Übung hinzufuegen" oeffnet den ExercisePicker.
    /// Sekundaerer Verwerfen-Link, falls der User es sich anders ueberlegt
    /// und gar nicht erst loslegen will — die `.onDisappear`-Sweep-Logik
    /// raeumt die Session dann automatisch weg.
    @ViewBuilder
    private var adHocEmptyState: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 64))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.deltiqOrange)
                    .padding(.top, 40)

                VStack(spacing: 6) {
                    Text("active.empty.adhoc.title", bundle: .module)
                        .font(.title3.weight(.bold))
                    Text("active.empty.adhoc.message", bundle: .module)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }

                Button {
                    showingAdHocPicker = true
                } label: {
                    Label {
                        Text("active.addExerciseCTA", bundle: .module)
                    } icon: {
                        Image(systemName: "plus.circle.fill")
                    }
                }
                .buttonStyle(.plain)
                .deltiqButtonStyle()
                .padding(.horizontal, 24)
                .padding(.top, 8)

                Button(role: .destructive) {
                    showingDiscardConfirm = true
                } label: {
                    Text("active.discard.cta", bundle: .module)
                        .font(.subheadline)
                }
                .padding(.top, 8)
            }
            .padding(.bottom, 40)
        }
    }

    /// Wenn alle Saetze der aktuellen Uebung jetzt geloggt sind, swipe nach
    /// kurzer Pause auf die naechste Page. Gibt dem User Zeit, den Rest-Timer-
    /// Start visuell zu registrieren (kommt parallel als safeAreaInset).
    private func maybeAutoAdvance(after exercise: Exercise,
                                   targetSets: Int,
                                   currentIndex idx: Int) {
        let loggedSets = exercise.logs.filter { $0.session?.persistentModelID == session.persistentModelID }.count
        // Alle Saetze inkl. dem gerade geloggten sind durch? P8 Stufe-2:
        // `targetSets` kommt aus dem eingefrorenen Snapshot-Eintrag, nicht
        // mehr aus `exercise.sets` live.
        guard loggedSets >= targetSets else { return }
        // Bereits auf der letzten Page? Naechste waere die Finish-Page —
        // advance ist hier OK (zeigt automatisch Save/Discard).
        let nextIndex = idx + 1
        pageNavigationGeneration += 1
        let expectedGeneration = pageNavigationGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            // Audit-Fund Modul 19: ohne diese beiden Checks ueberschreibt ein
            // laengst veralteter Closure eine zwischenzeitliche manuelle
            // Navigation, oder springt nach einer Loeschung auf eine
            // inzwischen falsche/nicht mehr existente Seite.
            guard pageNavigationGeneration == expectedGeneration else { return }
            guard nextIndex <= resolvedExercises.count else { return }
            withAnimation(.easeInOut(duration: 0.3)) {
                currentPageIndex = nextIndex
            }
        }
    }

    private var actionsCard: some View {
        // Save-Button hat KEINE all-sets-completed-Gate — Warmups
        // (und auch nicht-abgehakte Working-Sets) duerfen den Abschluss
        // niemals blockieren. Es gibt valide Use-Cases ("ich bin warm,
        // ueberspring den Mobility-Block"), die wir nicht bestrafen wollen.
        VStack(spacing: 8) {
            Button {
                showingFinishConfirm = true
            } label: {
                Label {
                    Text("active.action.save", bundle: .module)
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                }
            }
            .buttonStyle(.plain)
            .deltiqButtonStyle()

            Button(role: .destructive) {
                showingDiscardConfirm = true
            } label: {
                HStack {
                    Spacer()
                    Label {
                        Text("active.action.discard", bundle: .module)
                    } icon: {
                        Image(systemName: "trash")
                    }
                    .font(.subheadline)
                    Spacer()
                }
                .padding(.vertical, 8)
            }

            Text("active.placeholder.subtext", bundle: .module)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.top, 4)
        }
    }

    // MARK: Derived

    /// Filtert archivierte Urlaubs-Modus-Snapshots aus dem Active-
    /// Workout-Flow — sonst sieht der User bei Plan-Switch Geist-Uebungen
    /// in der TabView. Nur noch als Fallback-Quelle fuer `resolvedExercises`
    /// genutzt (Alt-Sessions ohne Snapshot) — der Warmup-Filter
    /// wird dort zentral auf das AUFGELOESTE Ergebnis angewendet, nicht mehr
    /// hier, damit er fuer Snapshot- UND Fallback-Pfad identisch greift.
    private func orderedExercises(in day: TrainingDay) -> [Exercise] {
        day.activeExercises.sorted { $0.orderIndex < $1.orderIndex }
    }

    /// P8 Stufe-2 (Session-Inhaltsvertrag, Wiederaufnahme-Isolation): was
    /// diese Session TATSÄCHLICH trainiert. Bei vorhandenem, lesbarem
    /// Snapshot der zum Start (bzw. durch Ad-hoc-Edits/"+ Satz")
    /// eingefrorene Stand, aufgelöst gegen die aktuell noch existierenden
    /// Live-Objekte (`SessionContentResolver`) — unabhängig von externen
    /// Änderungen am Tag seit Session-Start (Übung hinzugefügt/entfernt,
    /// umsortiert, Zielwerte geändert). Fällt auf das bisherige, rein live
    /// gelesene Verhalten zurück, wenn (noch) nie ein Snapshot aufgenommen
    /// wurde (Alt-Sessions vor diesem Feature) oder er unlesbar ist
    /// (Store-Korruption) — niemals stillschweigend ersetzt, aber auch kein
    /// Totalausfall des Workouts. EINZIGE Stelle, über die diese View ihre
    /// Übungsliste/-reihenfolge/-Rollenfilter bezieht (ersetzt die frühere,
    /// direkt live lesende Verwendung von `orderedExercises(in:)`).
    private var resolvedExercises: [ResolvedSessionExercise] {
        guard let day = session.liveDay else { return [] }
        let resolved: [ResolvedSessionExercise]
        switch session.contentSnapshotState {
        case .available(let snapshot):
            // `liveExercises(for:snapshot:)` = `day.activeExercises` plus die archivierten "nur diese Einheit"-
            // Ersatzzeilen, die der Snapshot dieser Session selbst benennt (sonst waere ein getauschtes Workout nach
            // einer Wiederaufnahme "aus dem Tag entfernt").
            resolved = SessionContentResolver.resolve(
                snapshot: snapshot,
                liveExercises: SessionContentResolver.liveExercises(for: day, snapshot: snapshot)
            )
        case .notCaptured, .unreadable:
            resolved = orderedExercises(in: day).map { exercise in
                .live(entry: TrainingDayContentSnapshotWriter.snapshotEntry(for: exercise), exercise: exercise)
            }
        }
        return showWarmups ? resolved : resolved.filter { $0.entry.role == .workingSet }
    }

    /// Verstrichene Zeit der live-tickenden Kopfzone (`context.date` aus der
    /// `TimelineView` in `body`). Das Beenden-Sheet nutzt stattdessen
    /// `finishSheetDurationText` (Dauer nach der Nachtrags-Regel).
    private func formattedDuration(at now: Date) -> String {
        formatElapsed(max(0, Int(now.timeIntervalSince(session.startTime))))
    }

    private func formatElapsed(_ elapsed: Int) -> String {
        let h = elapsed / 3600
        let m = (elapsed % 3600) / 60
        let s = elapsed % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    /// Dauer im Beenden-Sheet: dieselbe Regel wie `finalizeTiming` beim Speichern
    /// (live = Wanduhr; nachgetragen = eingetragene Cardio-Zeit bzw. Schaetzung
    /// aus den Saetzen) — sonst stuende hier "0:45" und danach "26 Min".
    private var finishSheetDurationText: String {
        let elapsed = max(0, Int(Date().timeIntervalSince(session.startTime)))
        let estimate = SessionDurationEstimator.estimate(
            wallClockSeconds: elapsed,
            logs: session.durationLogInputs
        )
        return formatElapsed(estimate.isCorrected ? estimate.seconds : elapsed)
    }

    private var loggedSetsCount: Int {
        session.logs.count
    }

    private func formatVolume() -> String {
        let total = session.logs.reduce(0.0) { $0 + $1.weight * Double($1.reps) }
        return total.truncated(to: 0).formattedNoDecimals
    }

    // MARK: Rest-timer

    /// Das Widget-Target der Rest-Timer-Live-Activity hat
    /// keinen String-Katalog — die App uebersetzt hier und schickt das
    /// Ergebnis mit (siehe `RestTimerLiveTexts`).
    private func restTimerLiveTexts(setNumber: Int, totalSets: Int) -> RestTimerLiveTexts {
        RestTimerLiveTexts(
            setLabel: String(
                format: String(localized: "active.restTimer.setLabel", bundle: .module),
                String(setNumber), String(totalSets)
            ),
            setLabelShort: String(
                format: String(localized: "active.restTimer.setLabelShort", bundle: .module),
                String(setNumber)
            ),
            pauseRunning: String(localized: "rest.timer.label.active", bundle: .module),
            pauseOver: String(localized: "rest.timer.label.finished", bundle: .module),
            personalRecordTitle: String(localized: "active.restTimer.personalRecordTitle", bundle: .module),
            viewInTrophyRoom: String(localized: "active.restTimer.viewInTrophyRoom", bundle: .module),
            sessionRunning: String(localized: "active.restTimer.sessionRunning", bundle: .module)
        )
    }

    /// `restSeconds == 0` is intentional (drop sets, supersets, rest-pause) — DO NOT
    /// auto-start a timer in that case. Otherwise cap at 600s (10 min) as a safety
    /// guard against typo'd 9000-second rests. Also drives the Live Activity, so
    /// the timer keeps running on the lock-screen and Dynamic Island when the user
    /// backgrounds the app.
    /// Der In-App-Timer-State wird zuerst invalidiert. Die Live-
    /// Activity selbst managed `RestTimerActivityController.startRestTimer`
    /// komplett selbst (reuse-oder-respawn je nach `exerciseName`, siehe
    /// dessen DEL-112-Doku) — kein zusaetzlicher Reset hier noetig.
    /// Garantiert: immer maximal ein laufender Timer pro Workout.
    private func startRestTimer(for exercise: Exercise, entry: TrainingDayContentSnapshot.ExerciseEntry, setIndex: Int) {
        // Superset-Hook. Wenn diese Uebung Teil einer Superset-Gruppe
        // ist, starten wir die Pause NUR wenn alle Partner-Uebungen den
        // aktuellen Set-Index auch schon abgehakt haben (A1 → B1 → Pause;
        // nicht: A1 → Pause → B1).
        if let supersetId = entry.supersetId,
           !isSupersetRoundComplete(supersetId: supersetId, setIndex: setIndex) {
            // Partner-Uebung steht noch aus → kein Timer-Start, kein Live-
            // Activity-Push. User soll erstmal zur Partner-Page swipen.
            return
        }
        // Vor dem harten Reset merken, ob gerade wirklich ein Timer lief —
        // der 0-Pausen-Zweig unten braucht das, um Aufraeumen (Notification +
        // Live-Activity-Umschaltung) nur dann nachzuholen, wenn es wirklich
        // einen vorherigen Timer zu beenden gibt (siehe dortiger Kommentar).
        let hadRunningTimer = restTimerEnd != nil

        // ── 1) Harter Reset des aktuellen In-App-Timers ─────────────────
        // Das eigentliche "Timer-State" sitzt in restTimerEnd. Auf nil
        // setzen blendet die RestTimerBar aus + verhindert dass die alte
        // Bar fuer einen Frame mit-rendert.
        restTimerEnd = nil
        restTimerOriginalSeconds = 0
        showRestTimerOverlay = false

        // ── 2) Validate + neuen Timer setzen ────────────────────────────
        // P8 Stufe-2: Pausendauer kommt aus dem eingefrorenen Snapshot-
        // Eintrag, nicht mehr aus der (ggf. extern geänderten) Live-Übung.
        let raw = entry.restSeconds
        guard raw > 0 else {
            // 0-Pause-Uebung (z.B. Superset-Partner) direkt nach einem
            // echt laufenden Timer: der harte Reset oben hat die
            // Notification nicht abgeraeumt und die Live-Activity nicht auf
            // Logging umgeschaltet — ohne das faellt spaeter die Notification
            // einer laengst beendeten Pause auf, und die Live-Activity zeigt
            // weiter den alten Countdown. NICHT unconditional aufrufen:
            // `continueLoggingAfterRest()` faellt ohne vorherigen Timer-Namen
            // auf `endRestTimer(reason: .skipped)` zurueck, was beim allerersten
            // (0-Pausen-)Satz einer Session die session-weite Live-Activity
            // faelschlich beenden wuerde, bevor sie je gestartet war.
            if hadRunningTimer {
                cancelRestTimerNotification()
                continueLoggingAfterRest()
            }
            return
        }
        let bounded = min(raw, 600)
        let endDate = Date().addingTimeInterval(TimeInterval(bounded))

        restTimerOriginalSeconds = bounded
        restTimerEnd = endDate
        // P4b: fullscreen hero-moment overlay. RestTimerBar below stays up
        // after this flips back to false (own gate is restTimerEnd alone).
        showRestTimerOverlay = true

        restTimerExerciseName = exercise.displayName
        restTimerSetNumber = setIndex + 1
        restTimerTotalSets = entry.sets
        restTimerActivity.startRestTimer(
            sessionKey: session.backgroundSessionKey,
            workoutStartDate: session.startTime,
            exerciseName: exercise.displayName,
            setNumber: setIndex + 1,
            totalSets: entry.sets,
            endDate: endDate,
            originalSeconds: bounded,
            texts: restTimerLiveTexts(setNumber: setIndex + 1, totalSets: entry.sets)
        )
        // Background-Feedback. Sound/Haptik der RestTimerBar
        // feuern nur im Vordergrund — wenn der User das Handy weglegt
        // oder die App wechselt, kam bisher NICHTS. Die Local Notification
        // schließt die Lücke; im Vordergrund unterdrückt der AppDelegate
        // sie (kein Doppel-Feedback). Gated über dieselben Prefs wie das
        // In-App-Feedback: wer Sound UND Haptik aus hat, will auch keine
        // Banner.
        restTimerNotificationTitle = nil
        restTimerNotificationBody = nil
        if timerSoundEnabled || timerHapticsEnabled {
            let title = String(localized: "rest.notification.title", bundle: .module)
            let body = String(
                format: String(localized: "rest.notification.body", bundle: .module),
                exercise.displayName, setIndex + 2, entry.sets
            )
            restTimerNotificationTitle = title
            restTimerNotificationBody = body
            Task {
                await ReminderScheduler.scheduleRestTimerEnd(
                    after: bounded, title: title, body: body
                )
            }
        }
    }

    /// Schaltet die Session-Live-Activity nach Pausen-Ende zurueck auf die
    /// Logging-Anzeige, statt sie zu beenden - die Activity laeuft jetzt die
    /// ganze Session ueber. Faellt defensiv auf ein hartes Ende zurueck,
    /// falls aus irgendeinem Grund keine gespeicherte Uebung vorliegt
    /// (sollte praktisch nie eintreten, `startRestTimer` setzt sie immer
    /// zuerst).
    private func continueLoggingAfterRest() {
        guard let name = restTimerExerciseName else {
            restTimerActivity.endRestTimer(reason: .skipped)
            return
        }
        restTimerActivity.switchToLogging(
            exerciseName: name,
            setNumber: restTimerSetNumber,
            totalSets: restTimerTotalSets,
            texts: restTimerLiveTexts(setNumber: restTimerSetNumber, totalSets: restTimerTotalSets)
        )
    }

    /// +15s/-15s buttons in `RestTimerBar`. Re-flows the new end time to the
    /// in-app `@State`, the background notification (re-scheduled at the new
    /// remaining time, or cancelled outright if the press already finishes
    /// the rest) and the Live Activity — same three places every other
    /// rest-timer-ending path already keeps in sync (see `cancelRestTimerNotification()`'s
    /// doc comment). Clamped so the rest can't go negative: a press that
    /// would push it below zero just ends the rest now, same as it
    /// naturally hitting 0.
    private func adjustRestTimer(by delta: TimeInterval) {
        guard let currentEnd = restTimerEnd else { return }
        let newEnd = max(Date(), currentEnd.addingTimeInterval(delta))
        let newOriginal = max(1, restTimerOriginalSeconds + Int(delta))
        restTimerEnd = newEnd
        restTimerOriginalSeconds = newOriginal

        restTimerActivity.adjustRestTimer(endDate: newEnd, originalSeconds: newOriginal)

        let remaining = max(0, Int(newEnd.timeIntervalSinceNow.rounded(.up)))
        if remaining > 0, let title = restTimerNotificationTitle, let body = restTimerNotificationBody {
            Task {
                await ReminderScheduler.scheduleRestTimerEnd(after: remaining, title: title, body: body)
            }
        } else {
            cancelRestTimerNotification()
        }
    }

    /// Räumt die geplante "Pause vorbei"-Notification ab. Muss in
    /// JEDEM Pfad laufen, der den Timer beendet/ersetzt — sonst ploppt das
    /// Banner einer längst geskippten Pause auf.
    private func cancelRestTimerNotification() {
        Task { await ReminderScheduler.cancelRestTimerEnd() }
    }

    /// True wenn fuer alle Uebungen des Supersets der aktuelle
    /// Set-Index bereits geloggt ist. Vergleicht log-counts pro Plan-Uebung
    /// in der Session.
    private func isSupersetRoundComplete(supersetId: UUID, setIndex: Int) -> Bool {
        // P8 Stufe-2: Partner-Übungen werden über den eingefrorenen
        // Snapshot-Eintrag identifiziert (`entry.supersetId`), nicht über
        // die ggf. extern geänderte Live-Gruppierung. `.removedFromLiveDay`-
        // Partner (kein Live-Objekt mehr) können ohnehin nichts mehr loggen
        // und werden bewusst nicht mitgezählt.
        let group = resolvedExercises.compactMap { item -> Exercise? in
            guard case .live(let entry, let exercise) = item, entry.supersetId == supersetId else { return nil }
            return exercise
        }
        guard !group.isEmpty else { return true }
        let neededLoggedCount = setIndex + 1
        return group.allSatisfy { partner in
            let count = partner.logs.filter {
                $0.session?.persistentModelID == session.persistentModelID
            }.count
            return count >= neededLoggedCount
        }
    }

    // MARK: Lifecycle

    private func finishWorkout() {
        // UX-204: Success-Notification-Haptik zum Workout-Ende. Drei kurze
        // Impulse (das Standard-`.success` Pattern auf iOS) markieren den
        // Reward-Moment haptisch — synchron zum Spring-In des grossen
        // Checkmarks auf WorkoutSummaryView, der gleich erscheint.
        DeltiqHaptics.notify(.success)

        // Audit-Fix Modul 19: Snapshot aller Felder, die dieser Aufruf unten
        // mutiert, fuer einen gezielten Rollback bei gescheitertem Save.
        // KEIN `modelContext.rollback()` - das wuerde auch unabhaengige,
        // anderswo im Context pendente Aenderungen verwerfen (Konvention
        // dieses Repos, siehe z.B. ExerciseCard.logSet/addAdHocExercise).
        let priorStartTime = session.startTime
        let priorEndTime = session.endTime
        let priorDurationMinutes = session.durationMinutes
        let priorTotalSets = session.totalSets
        let priorTotalVolumeKg = session.totalVolumeKg
        let priorExerciseCount = session.exerciseCount
        let priorSuggestedWeights = (session.liveDay?.activeExercises ?? []).map { ($0, $0.suggestedWeight) }
        let priorInsertedIDs = Set(modelContext.insertedModelsArray.map(\.persistentModelID))

        // Ende und Dauer: live aufgezeichnet = Wanduhr; nachgetragen (z.B. ein Lauf,
        // der erst nach dem Laufen eingetragen wird) = eingetragene Cardio-Zeit
        // bzw. eine Schaetzung aus den Saetzen, dann mit zurueckgesetztem Beginn.
        // MUSS vor dem Health-Push unten stehen, der Beginn und Dauer liest.
        session.finalizeTiming(endingAt: Date())
        // Aggregate ueber den einen Schreiber (recomputeTotals).
        // exerciseCount zaehlt das, was der User tatsaechlich gemacht
        // hat — wenn Warmups versteckt waren, fliessen sie nicht in die
        // History-Stat. Deshalb explizit uebergeben statt abgeleitet.
        session.recomputeTotals(exerciseCount: resolvedExercises.count)
        // P8 Stufe-2: ABSICHTLICH KEIN erneuter
        // `TrainingDayContentSnapshotWriter.capture`-Aufruf hier — der bei
        // Erzeugung (bzw. durch Ad-hoc-Edits) bereits vorhandene Stand wird
        // eingefroren, nicht aus dem (ggf. zwischenzeitlich extern
        // veränderten) Live-Tag neu erzeugt.
        session.isCompleted = true

        // Persist any newly-set PRs to the Trophy Room (`PersonalRecordEntry`).
        // Runs against all OTHER completed sessions in the store as history —
        // strict-greater-than only, so a tied session produces no rows.
        let detectedPRs = PersonalRecordSync.recordPRs(for: session, in: modelContext)

        // DEL-052/053 — Smart Auto-Progression. Iteriert ueber die
        // Plan-Uebungen der Session, evaluiert pro Uebung "Double-Progression"
        // und schreibt das neue Ziel-Gewicht in `Exercise.suggestedWeight`.
        // Side-effects sind unkritisch fuer die nachfolgenden Steps —
        // PR-Sync + HealthKit-Push haben die Logs schon konsumiert.
        // Die `ProgressionApplicator`-Result wird IM SUMMARY-VIEW erneut
        // (read-only) berechnet, daher hier Discard.
        _ = ProgressionApplicator.apply(to: session, in: modelContext)

        // Bis hierhin haengt der komplette Finish
        // (finalizeTiming/recomputeTotals/isCompleted/PR-Sync/Progression)
        // am impliziten SwiftData-Autosave - ein Kaltstart direkt nach
        // "Speichern" konnte die ganze fertig trainierte Session verlieren,
        // obwohl die UI (Haptik oben) schon Erfolg signalisiert hatte.
        // WorkoutSummaryView geht laut eigener Doku davon aus, dass die
        // Session an dieser Stelle bereits gespeichert ist - bei einem
        // Fehler NICHT dorthin navigieren, sondern Toast + Abbruch, der
        // User kann "Workout beenden" erneut antippen.
        do {
            try modelContext.save()
        } catch {
            // Audit-Fix Modul 19: gezielter Undo nur dessen, was DIESER
            // Aufruf selbst mutiert/eingefuegt hat (siehe Snapshot oben) -
            // sonst bleibt die Session nach einem gescheiterten Save als
            // `isCompleted = true` im Speicher stehen, bis ein spaeterer
            // impliziter Autosave sie lautlos genau so uebernimmt, ohne dass
            // Health-Push, PR-Feier oder Summary-Navigation je liefen.
            session.startTime = priorStartTime
            session.endTime = priorEndTime
            session.durationMinutes = priorDurationMinutes
            session.totalSets = priorTotalSets
            session.totalVolumeKg = priorTotalVolumeKg
            session.exerciseCount = priorExerciseCount
            session.isCompleted = false
            for (exercise, weight) in priorSuggestedWeights {
                exercise.suggestedWeight = weight
            }
            for inserted in modelContext.insertedModelsArray where !priorInsertedIDs.contains(inserted.persistentModelID) {
                modelContext.delete(inserted)
            }
            showTimedWorkoutSaveErrorToast($saveErrorMessage)
            return
        }

        // Nach Apple Health schreiben — gemaess den Schaltern (Einstellungen →
        // Apple Health → Trainings in Health: Krafttraining / Cardio) und der
        // log-basierten Klassifikation (`HealthWorkoutPlanner`): Cardio ohne
        // Distanz bleibt Cardio, Radfahren ist kein Laufen, Laufband ist
        // indoor. Der Draft wird SYNCHRON als Wert gebaut (session.* mutiert
        // spaeter), danach wird die Session nicht mehr angefasst.
        HealthWorkoutWriter.pushLive(session: session, healthKit: healthKit, context: modelContext)

        // Clear any running rest timer (in-app + Live Activity). Branching:
        //   - PRs detected + Celebrations on → push final state with trophy
        //     headline, fire a local notification, let the activity linger ~8s.
        //   - PRs detected + Celebrations off → quiet skip-dismiss,
        //     der Trophy-Room bleibt aber gefuellt fuer den User, der's
        //     spaeter aktiv anschauen will.
        //   - No PRs → quiet skip-dismiss as before.
        restTimerEnd = nil
        cancelRestTimerNotification()
        let celebration = prCelebrationsEnabled
            ? PRCelebration.make(from: detectedPRs, tone: profiles.first?.coachingTone ?? .analytical)
            : nil
        if let celebration {
            restTimerActivity.endRestTimerWithPR(prMessage: celebration.activityLine)
            Task {
                await prNotifications.scheduleCelebration(
                    title: celebration.title,
                    body: celebration.body
                )
            }
        } else {
            restTimerActivity.endRestTimer(reason: .skipped)
        }

        // Push the summary onto the workout-tab navigation stack. The user reviews
        // the workout there and ends the flow with "Speichern & zum Dashboard".
        navigation.workoutPath.append(SummaryRoute(session: session))
    }

    private func discardWorkout() {
        // Dieselben drei Stellen wie finishWorkout() oben: In-App-State,
        // Benachrichtigung und Live Activity muessen hier GENAUSO
        // abgeraeumt werden wie dort - discardWorkout() rief bisher nur
        // die Activity-Seite auf, die geplante Lokale Notification blieb
        // stehen und feuerte dann fuer ein laengst verworfenes Training.
        restTimerEnd = nil
        cancelRestTimerNotification()
        restTimerActivity.endRestTimer(reason: .skipped)
        isDiscarding = true
        // Ad-Hoc-Sessions schleppen einen ephemeren TrainingDay
        // mit sich — der muss bei Discard mit weg, sonst bleibt ein
        // verwaister Tag mit `plan: nil` im Store zurueck.
        let adHocDay = session.isAdHoc ? session.liveDay : nil
        session.deleteWithLogs(in: modelContext)
        if let adHocDay {
            modelContext.delete(adHocDay)
        }
        // delete() wirkt sofort auf den Live-Graphen
        // (die Session ist fuer die App ab hier weg, unabhaengig vom Save),
        // ohne expliziten Save haengt das Persistieren dieser Loeschung aber
        // am impliziten Autosave. `dismiss()` direkt danach laesst keinen
        // sinnvollen Toast-Ort mehr zu — best-effort speichern reicht hier,
        // wie beim analogen `HealthWorkoutWriter.pushLive`-Save.
        try? modelContext.save()
        dismiss()
    }

    // MARK: - DEL-096 Ad-Hoc-Workflow

    /// Fuegt eine Library-Uebung als neue `Exercise` zum ephemeren
    /// Ad-Hoc-TrainingDay hinzu. ActiveWorkoutView re-rendert automatisch,
    /// sobald der `day.activeExercises`-Array wieder non-empty ist —
    /// SwiftData reactivity macht den Rest.
    private func addAdHocExercise(from template: ExerciseTemplate) {
        guard let day = session.liveDay else { return }
        // Library-Base-Name (deutsche Anker-Form) statt
        // template.displayName. Begruendung siehe DayEditorView.addExercise.
        // Der locale-aware Display-Lookup laeuft beim Render-Pfad ueber die
        // `Exercise.displayName`-Extension.
        let exercise = Exercise(
            name: template.name,
            // Stabile Rueckreferenz,
            // ueberlebt ein spaeteres Umbenennen der Vorlage.
            exerciseTemplateID: template.id,
            sets: (template.isCardio || template.isTimeBased) ? 1 : 3,
            orderIndex: nextAdHocOrderIndex(day),
            isCardio: template.isCardio,
            isTimeBased: template.isTimeBased,
            isCompound: template.isSystemCompound,
            // Recovery-Faktoren mit propagieren — Ad-Hoc-Sessions
            // sollen genauso korrekt in den Scoring-Algorithmus fliessen
            // wie Plan-Workouts.
            systemicFatigueFactor: template.systemicFatigueFactor,
            localMuscleDamageFactor: template.localMuscleDamageFactor,
            cnsDemandFactor: template.cnsDemandFactor,
            axialLoadFactor: template.axialLoadFactor,
            technicalComplexityFactor: template.technicalComplexityFactor,
            recoveryClass: template.recoveryClass,
            primaryMuscle: template.primaryMuscle,
            equipment: template.equipment,
            day: day
        )
        modelContext.insert(exercise)
        // Sportart aus dem Katalog-Template übernehmen, damit
        // der Log-Snapshot sofort den korrekten Typ trägt — kein Raten aus Namen.
        exercise.enduranceSportKind = template.enduranceSportKind
        // P8 Stufe-2: explizite In-Session-Änderung — hängt GENAU diese
        // Übung an den bestehenden Snapshot an, liest NICHT den ganzen
        // Live-Tag erneut.
        TrainingDayContentSnapshotWriter.recordAdHocExerciseAdded(exercise, to: session, in: modelContext)
        do {
            try modelContext.save()
        } catch {
            modelContext.delete(exercise)
            showTimedWorkoutSaveErrorToast($saveErrorMessage)
        }
        // Wie deleteAdHocExercise - exerciseCount sonst
        // bis zum finishWorkout() um die hinzugefuegte(n) Uebung(en) zu
        // niedrig. Bei gescheitertem Save ist der Insert oben schon
        // rueckgaengig gemacht, resolvedExercises.count spiegelt dann den
        // unveraenderten Stand.
        session.recomputeTotals(exerciseCount: resolvedExercises.count)
    }

    /// Freie Positionsnummer, auch gegenueber dem Snapshot: ein gescheiterter Save beim
    /// Hinzufuegen kann dort einen Eintrag ohne Uebung hinterlassen.
    private func nextAdHocOrderIndex(_ day: TrainingDay) -> Int {
        guard case .available(let snapshot) = session.contentSnapshotState else { return day.nextOrderIndex() }
        return day.nextOrderIndex(alsoUsed: snapshot.exercises.map(\.orderIndex))
    }

    /// Custom-Uebung im Ad-Hoc-Flow — analog zu `DayEditorView.addCustomExercise`.
    /// Legt ein neues `ExerciseTemplate` (`isCustom: true`) in der Library
    /// an, damit die Uebung beim naechsten Picker-Open auswaehlbar bleibt.
    private func addAdHocCustomExercise(_ draft: CustomExerciseDraft) {
        let trimmed = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let day = session.liveDay else { return }

        let loadFactors = ExerciseTemplate.customLoadFactors(isCompound: draft.isCompound)
        let template = ExerciseTemplate(
            name: trimmed,
            equipment: draft.equipment,
            primaryMuscle: draft.primaryMuscle,
            isCustom: true,
            isSystemCompound: draft.isCompound,
            systemicFatigueFactor: loadFactors.systemicFatigueFactor,
            localMuscleDamageFactor: loadFactors.localMuscleDamageFactor,
            cnsDemandFactor: loadFactors.cnsDemandFactor,
            axialLoadFactor: loadFactors.axialLoadFactor,
            technicalComplexityFactor: loadFactors.technicalComplexityFactor,
            recoveryClass: loadFactors.recoveryClass
        )
        modelContext.insert(template)

        let exercise = Exercise(
            name: trimmed,
            orderIndex: nextAdHocOrderIndex(day),
            isCompound: draft.isCompound,
            primaryMuscle: draft.primaryMuscle,
            equipment: draft.equipment,
            day: day
        )
        modelContext.insert(exercise)
        TrainingDayContentSnapshotWriter.recordAdHocExerciseAdded(exercise, to: session, in: modelContext)
        do {
            try modelContext.save()
        } catch {
            modelContext.delete(exercise)
            modelContext.delete(template)
            showTimedWorkoutSaveErrorToast($saveErrorMessage)
        }
        session.recomputeTotals(exerciseCount: resolvedExercises.count)
    }

    /// Entry-Point fuer das Entfernen einer Ad-Hoc-Uebung. Hat die
    /// Uebung in DIESER Session schon geloggte Saetze, fragen wir per
    /// Confirm-Dialog nach (Saetze gehen mit verloren). Sonst entfernen wir
    /// direkt — eine eben erst hinzugefuegte, noch unbenutzte Uebung soll
    /// ohne Reibung wieder verschwinden.
    private func requestDeleteExercise(_ exercise: Exercise) {
        let hasLogs = session.logs.contains { $0.exercise == exercise }
        if hasLogs {
            exercisePendingDelete = exercise
        } else {
            deleteAdHocExercise(exercise)
        }
    }

    /// Entfernt eine Ad-Hoc-Uebung samt ihrer in dieser Session
    /// geloggten Saetze. `ExerciseLog.exercise` ist `.nullify`, also muessen
    /// die Logs explizit geloescht werden (sonst blieben verwaiste Logs mit
    /// Snapshot in der Session-Statistik haengen). Danach den Paginator-Index
    /// clampen, damit die TabView nicht auf eine entfernte Seite zeigt.
    private func deleteAdHocExercise(_ exercise: Exercise) {
        guard session.day != nil else { return }

        // 1) Logs dieser Uebung in DIESER Session loeschen.
        let logs = session.logs.filter { $0.exercise == exercise }
        for log in logs {
            modelContext.delete(log)
        }

        // P8 Stufe-2: VOR dem Delete aufrufen — liest `exercise.orderIndex`,
        // um den passenden Snapshot-Eintrag zu finden.
        TrainingDayContentSnapshotWriter.recordAdHocExerciseRemoved(exercise, from: session, in: modelContext)

        // 2) Uebung selbst entfernen.
        modelContext.delete(exercise)

        // recordAdHocExerciseRemoved() oben speichert
        // schon, aber VOR diesen beiden deletes (siehe dessen Doku) - die
        // eigentliche Loeschung haengt bisher am impliziten Autosave. Delete
        // wirkt sofort auf den Live-Graphen (wie `unlogSet`), kein Undo
        // sinnvoll moeglich, daher nur Toast bei Fehler.
        do {
            try modelContext.save()
        } catch {
            showTimedWorkoutSaveErrorToast($saveErrorMessage)
        }

        // 3) Paginator-Index clampen + Exercise-Count auffrischen. Nach dem
        // Delete kann currentPageIndex auf eine nicht mehr existente Seite
        // zeigen → auf die letzte gueltige Seite (oder die Finish-Page) ziehen.
        // P8 Stufe-2: `resolvedExercises` spiegelt hier bereits den gerade
        // aktualisierten Snapshot (recordAdHocExerciseRemoved lief oben).
        let remaining = resolvedExercises.count
        if currentPageIndex > remaining {
            currentPageIndex = remaining
        }
        // Dieser Pfad hat gerade Logs geloescht (Schritt 1), also
        // muessen totalSets/totalVolumeKg mit. Vorher wurde nur
        // exerciseCount aktualisiert und die Summen blieben auf dem Stand
        // VOR dem Delete stehen — unkritisch solange die Session offen ist
        // (der Finish rechnet neu), aber inkonsistent, sobald irgendetwas
        // die offene Session liest.
        session.recomputeTotals(exerciseCount: remaining)
    }

    /// Discard-Sweep: wenn die Session ad-hoc ist, keine Logs hat und
    /// nicht als abgeschlossen markiert wurde, raeumen wir sie auf —
    /// inklusive ephemeres TrainingDay. Verhindert "0 Sätze · 0 kg"-Ghost-
    /// Eintraege in der History, wenn der User nur kurz reingeschaut und
    /// wieder rausnavigiert hat.
    private func sweepEmptyAdHocSession() {
        guard !isDiscarding else { return }
        guard session.isAdHoc,
              !session.isCompleted,
              session.logs.isEmpty
        else { return }
        // Die Session-Live-Activity laeuft seit `beginSession` (onAppear)
        // schon hier - ohne diesen Call bliebe sie nach dem Delete unten
        // verwaist auf dem Lock-Screen stehen (siehe `discardWorkout()`,
        // das denselben Call schon fuer den expliziten Verwerfen-Pfad hat).
        restTimerActivity.endRestTimer(reason: .skipped)
        let day = session.liveDay
        modelContext.delete(session)
        if let day { modelContext.delete(day) }
        // Siehe discardWorkout() - .onDisappear hat
        // keinen sinnvollen Toast-Ort mehr, best-effort speichern reicht.
        try? modelContext.save()
    }
}

// MARK: - Subviews

// MARK: - P8 Stufe-2 RemovedExerciseCard

/// Platzhalter für einen Snapshot-Eintrag, dessen Live-`Exercise` seit
/// Session-Start extern gelöscht wurde (z. B. über `DayEditorView`,
/// während diese Session offen blieb). Read-only — KEIN neues Logging, da
/// kein Live-Objekt mehr existiert, an das ein `ExerciseLog` sicher binden
/// könnte (analog zur orphanen Darstellung in `WorkoutSummaryView`).
/// Bereits vor der Löschung erfasste Logs bleiben über ihre eigenen
/// Snapshot-Felder unverändert sichtbar/zählend — nur NEUES Logging ist
/// hier gesperrt.
@available(iOS 17.0, macOS 14.0, *)
private struct RemovedExerciseCard: View {
    let entry: TrainingDayContentSnapshot.ExerciseEntry

    private var displayName: String {
        if let custom = entry.customNameSnapshot, !custom.isEmpty { return custom }
        return Exercise.resolvedDisplayName(forStoredName: entry.nameSnapshot)
    }

    var body: some View {
        DeltiqCard(accentEdge: true) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                    Text(displayName)
                        .font(.headline)
                        .strikethrough()
                }
                Text("active.exercise.removedDuringSession", bundle: .module)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
    }
}

// MARK: - DEL-057 FinishWorkoutSheet

/// Half-Sheet, die beim Tappen auf "Training beenden" hochkommt. Zeigt die
/// Eckdaten (Dauer, Saetze, Volumen) und fragt das subjektive Session-
/// Gefuehl ab. Erst nach Auswahl + Tippen auf "Speichern" wird der
/// Workout-Finish-Pfad in `ActiveWorkoutView` durchgeschaltet — das Feeling
/// fliesst dann in den `ProgressionApplicator`-Veto-Check.
@available(iOS 17.0, macOS 14.0, *)
private struct FinishWorkoutSheet: View {
    let durationText: String
    let setsCount: Int
    let volumeText: String
    let sessionCategory: SessionCategory
    /// Distanz-Text (z.B. "5 km"), nur bei pureCardio + mixed
    /// gerendert.
    let distanceText: String
    /// Ø Pace ("8:00 /km"), nur bei pureCardio gerendert.
    let avgPaceText: String
    /// Gear-Picker nur einblenden bei Cardio-Sessions — bei Strength
    /// hat ein "Laufschuh-Picker" keinen Sinn.
    var showGearPicker: Bool = false
    /// onConfirm liefert jetzt zusaetzlich das gewaehlte Gear (nil
    /// bei Strength-Sessions oder wenn User keine Schuhe pflegt).
    let onConfirm: (SessionFeeling, Gear?) -> Void
    let onCancel: () -> Void

    /// Default-Selektion: Okay (3) — neutraler Mittelpunkt, der das
    /// Progression-Veto NICHT triggert. So crasht ein Default-Submit den
    /// Algorithmus nicht.
    @State private var selected: SessionFeeling = .okay
    @State private var selectedGear: Gear?
    /// Doppel-Tap-Sperre fuer den Speichern-Button unten
    /// (gleiches Muster wie `NewCustomExerciseSheet`/`RecipeDetailView`).
    /// Ohne sie blieb der Button waehrend der Sheet-Dismiss-Animation
    /// antippbar - ein zweiter Tap rief `onConfirm` -> `finishWorkout()`
    /// erneut auf. `PersonalRecordSync.recordPRs` prueft dort nur
    /// `session.isCompleted` (vom ersten Tap bereits gesetzt), nicht ob die
    /// Session schon verarbeitet wurde, und legte jeden Rekord doppelt an;
    /// `ProgressionApplicator` rechnete die Gewichtsempfehlung ein zweites
    /// Mal auf den bereits erhoehten Wert drauf.
    @State private var isSaving = false

    @Query(filter: #Predicate<Gear> { $0.isActive == true },
           sort: \Gear.createdAt, order: .reverse)
    private var activeGears: [Gear]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    summarySection
                    feelingSection
                    if showGearPicker, !activeGears.isEmpty {
                        gearPickerSection
                    }
                    actionButtons
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .background(Color.Deltiq.background.ignoresSafeArea())
            .navigationTitle(Text("active.finish.title", bundle: .module))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(action: onCancel) {
                        Text("common.cancel", bundle: .module)
                    }
                }
            }
            .onAppear {
                if selectedGear == nil {
                    selectedGear = activeGears.first
                }
            }
        }
    }

    private var gearPickerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("active.finish.gear", bundle: .module)
                .font(.headline)
            ForEach(activeGears) { gear in
                Button {
                    selectedGear = (selectedGear?.persistentModelID == gear.persistentModelID) ? nil : gear
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: gear.type == .shoe ? "shoe" : "bicycle")
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(Color.deltiqOrange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(gear.name)
                                .font(.body.weight(.medium))
                                .foregroundStyle(.primary)
                            Text(String(
                                format: String(localized: "active.finish.valueWithKm", bundle: .module),
                                "\(gear.currentDistanceKm.formattedWholeOrTwoDecimals) / \(gear.maxDistanceKm.formattedWholeOrTwoDecimals)"
                            ))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(gear.needsReplacement ? Color.Deltiq.error : Color.Deltiq.textSecondary)
                        }
                        Spacer()
                        if selectedGear?.persistentModelID == gear.persistentModelID {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(Color.deltiqOrange)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(selectedGear?.persistentModelID == gear.persistentModelID
                                    ? Color.deltiqOrange
                                    : Color.Deltiq.divider,
                                    lineWidth: selectedGear?.persistentModelID == gear.persistentModelID ? 1.5 : 1)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var summarySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("active.finish.summary", bundle: .module)
                .font(.headline)
            HStack(spacing: 0) {
                summaryStat(label: String(localized: "active.summary.duration", bundle: .module), value: durationText)
                Divider().frame(height: 32)
                switch sessionCategory {
                case .pureCardio:
                    summaryStat(label: String(localized: "active.stats.distance", bundle: .module),
                                value: distanceText)
                    Divider().frame(height: 32)
                    summaryStat(label: String(localized: "active.stats.avgPace", bundle: .module),
                                value: avgPaceText)
                case .mixed:
                    summaryStat(label: String(localized: "active.summary.volume", bundle: .module),
                                value: String(format: String(localized: "active.finish.valueWithKg", bundle: .module), volumeText))
                    Divider().frame(height: 32)
                    summaryStat(label: String(localized: "active.stats.distance", bundle: .module),
                                value: distanceText)
                case .pureStrength:
                    summaryStat(label: String(localized: "active.summary.sets", bundle: .module),
                                value: "\(setsCount)")
                    Divider().frame(height: 32)
                    summaryStat(label: String(localized: "active.summary.volume", bundle: .module),
                                value: String(format: String(localized: "active.finish.valueWithKg", bundle: .module), volumeText))
                }
            }
            .padding(.vertical, 8)
            .background(Color.Deltiq.surface)
            .clipShape(RoundedRectangle(cornerRadius: 20))
        }
    }

    private func summaryStat(label: String, value: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
            Text(label)
                .font(.caption2)
                .foregroundStyle(Color.Deltiq.textSecondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var feelingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("active.finish.feeling.title", bundle: .module)
                .font(.headline)
            Text("active.finish.feeling.message", bundle: .module)
                .font(.caption)
                .foregroundStyle(Color.Deltiq.textSecondary)
            VStack(spacing: 8) {
                ForEach(SessionFeeling.allCases, id: \.self) { feeling in
                    feelingRow(feeling)
                }
            }
        }
    }

    private func feelingRow(_ feeling: SessionFeeling) -> some View {
        Button {
            selected = feeling
        } label: {
            HStack(spacing: 12) {
                Image(systemName: feeling.symbol)
                    .font(.title3)
                    .foregroundStyle(selected == feeling ? .white : Color.deltiqOrange)
                    .frame(width: 32, height: 32)
                    .background(
                        Circle()
                            .fill(selected == feeling ? Color.deltiqOrange : Color.deltiqOrange.opacity(0.12))
                    )
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(feeling.rawValue). \(String(localized: feeling.localizedName))")
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                    if feeling.vetoesProgression {
                        Text("active.finish.feeling.noProgression", bundle: .module)
                            .font(.caption2)
                            .foregroundStyle(Color.Deltiq.textSecondary)
                    }
                }
                Spacer()
                if selected == feeling {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.deltiqOrange)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(selected == feeling ? Color.deltiqOrange : Color.Deltiq.divider,
                            lineWidth: selected == feeling ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var actionButtons: some View {
        Button {
            guard !isSaving else { return }
            isSaving = true
            onConfirm(selected, selectedGear)
        } label: {
            Label {
                Text("active.finish.save", bundle: .module)
            } icon: {
                Image(systemName: "checkmark.seal.fill")
            }
        }
        .buttonStyle(.plain)
        .deltiqButtonStyle()
        .opacity(isSaving ? 0.5 : 1.0)
        .disabled(isSaving)
    }
}
#endif
