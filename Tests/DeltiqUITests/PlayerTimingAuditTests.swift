import Foundation
import XCTest

/// Audit 25.12.2026, Paket Training/Player: Zeitmessung und Pausen (S5-04, S6-01, S6-02, Z4-01).
/// Quelltext-Tests, weil die Player nur mit UIKit kompilieren.
final class PlayerTimingAuditTests: XCTestCase {

    // MARK: - S5-04: Halte-Dauer aus der Uhrzeit

    func testHoldDurationComesFromAClockNotFromTimerTicks() throws {
        let source = try UISourceScan.code(of: "Workout/SetRow.swift")
        XCTAssertFalse(source.contains("elapsed + 1"), "Die Haltedauer darf keine Takte zaehlen")

        let start = try body("private func startHolding() {", in: source)
        XCTAssertTrue(start.contains("holdClock.start()"))
        XCTAssertTrue(start.contains(">= target"), "Nach einer Luecke wird das Ziel uebersprungen, nicht getroffen")

        let stop = try body("private func stopHoldAndLog() {", in: source)
        XCTAssertTrue(stop.contains("let elapsed = heldSeconds()"))
        XCTAssertTrue(source.contains("holdClock.elapsed("))
    }

    func testHoldFreezesWhenTheRowDisappears() throws {
        let source = try UISourceScan.code(of: "Workout/SetRow.swift")
        XCTAssertTrue(try body(".onDisappear {", in: source).contains("holdClock.pause()"))
    }

    func testHoldTimersRunWhileScrollingAndKeepTheScreenOn() throws {
        let source = try UISourceScan.code(of: "Workout/SetRow.swift")
        XCTAssertFalse(source.contains("Timer.scheduledTimer("))
        XCTAssertTrue(source.contains("forMode: .common"))
        XCTAssertTrue(try body("private func startCountdown() {", in: source).contains("setIdleTimer(disabled: true)"))
        XCTAssertTrue(try body("private func invalidateHoldTimer() {", in: source).contains("setIdleTimer(disabled: false)"))
        XCTAssertTrue(source.contains("isIdleTimerDisabled = disabled"))
    }

    // MARK: - Z4-01: nach dem Speichern steht der Player

    func testNoPlayerKeepsRunningAfterASave() throws {
        for (name, source) in try players() {
            XCTAssertTrue(source.contains("@State private var hasSaved = false"), name)

            let save = try body("private func saveNow() {", in: source)
            XCTAssertTrue(save.contains("guard !hasSaved else { return }"), name)
            XCTAssertTrue(save.contains("hasSaved = true"), name)

            XCTAssertTrue(try body(".onReceive(tick) {", in: source).contains("!hasSaved"), "\(name): Takt")
            XCTAssertTrue(
                try body(".onChange(of: scenePhase) {", in: source).contains("!hasSaved"),
                "\(name): App-Status"
            )

            // Das `.onAppear` des Players steht direkt vor `.onDisappear`; `Color.clear.onAppear` nicht.
            let disappear = try XCTUnwrap(source.range(of: ".onDisappear {"), name)
            let appear = try XCTUnwrap(
                source.range(of: ".onAppear {", options: .backwards, range: source.startIndex..<disappear.lowerBound),
                name
            )
            XCTAssertTrue(source[appear.lowerBound..<disappear.lowerBound].contains("!hasSaved"), "\(name): onAppear")

            if source.contains("private func handleIntentCommand(") {
                XCTAssertTrue(
                    try body("private func handleIntentCommand(", in: source).contains("!hasSaved"),
                    "\(name): Live-Activity-Knoepfe"
                )
            }
        }
    }

    // MARK: - S6-01: Pausen ueberleben den Player

    func testEveryPauseChangeIsStored() throws {
        for (name, source) in try players() {
            let lines = source.components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            let writes = lines.indices.filter { lines[$0].hasPrefix("pauseStart = ") }
            XCTAssertFalse(writes.isEmpty, name)
            for index in writes {
                XCTAssertEqual(lines[index + 1], "storePause()", "\(name): nach \(lines[index])")
            }
        }
    }

    func testEveryPlayerRestoresTheStoredPause() throws {
        for (name, source) in try players() {
            XCTAssertTrue(
                try body("init(session: WorkoutSession) {", in: source)
                    .contains("WorkoutPauseStore.load(sessionStart: session.startTime)"),
                name
            )
        }
    }

    /// Vorlauf "Aus": `finishPreroll` laeuft nie, der Marker fehlt bis zur ersten Runde. Die
    /// gespeicherte Pause muss trotzdem zurueckkommen. (Endurance beginnt ohne Vorlauf nicht.)
    func testThePauseIsAlsoRestoredWithPrerollOff() throws {
        for (name, source) in try players() where name != "Endurance" {
            let function = try body("init(session: WorkoutSession) {", in: source)
            let condition = try XCTUnwrap(function.range(of: "!= nil || storedPrerollSeconds() == 0 {"), name)
            let load = try XCTUnwrap(function.range(of: "WorkoutPauseStore.load("), name)
            let markerBranch = try XCTUnwrap(function.range(of: "if let "), name)
            XCTAssertLessThan(condition.lowerBound, load.lowerBound, name)
            XCTAssertLessThan(load.lowerBound, markerBranch.lowerBound, "\(name): nicht nur im Marker-Zweig")
        }
    }

    func testStoredPauseIsClearedOnlyAfterTheWorkoutIsSaved() throws {
        let source = try UISourceScan.code(of: "Workout/TimedWorkoutPlayerView.swift")
        for marker in ["func finishTimedSession(", "func discardTimedSession("] {
            let function = try body(marker, in: source)
            let catchStart = try XCTUnwrap(function.range(of: "} catch {"), marker)
            let failed = try XCTUnwrap(
                function.range(of: "return false", range: catchStart.upperBound..<function.endIndex), marker
            )
            let cleared = try XCTUnwrap(
                function.range(of: "WorkoutPauseStore.clear(", range: catchStart.upperBound..<function.endIndex), marker
            )
            XCTAssertLessThan(failed.lowerBound, cleared.lowerBound, marker)
        }
    }

    func testPauseStoreIsUsedOutsideThePlayers() throws {
        let editor = try UISourceScan.code(of: "Workout/DayEditorView.swift")
        XCTAssertTrue(
            try body("private func completeOpenSessionAndStartNew() {", in: editor).contains("WorkoutPauseStore.load(")
        )
        XCTAssertTrue(try UISourceScan.code(of: "Settings/SettingsView.swift").contains("WorkoutPauseStore.defaultsKey"))
        XCTAssertTrue(try UISourceScan.code(of: "RootView.swift").contains("WorkoutPauseStore.prune("))
    }

    // MARK: - Vorlauf "Aus": Start beim ersten Erscheinen

    /// Ohne Vorlauf laeuft `finishPreroll` nie. Der Marker fehlte dann bis zur ersten Runde (Endurance: das
    /// Aufwaermen lief ohne Uhr): Haekchen der ersten Zirkel-Runde gingen beim Zurueckgehen verloren, und eine
    /// geaenderte Vorlauf-Einstellung setzte Pausenstand oder gelaufene Zeit zurueck.
    func testEveryPlayerStartsOnFirstAppearanceWithoutPreroll() throws {
        let markers = [
            "AMRAP": "session.roundsCompleted",
            "EMOM": "session.completedMinuteCount",
            "ForTime": "session.forTimeCheckedRoundsRaw",
            "Circuit": "session.circuitRoundsCompleted",
            "Endurance": "session.endurancePhase",
        ]
        for (name, source) in try players() {
            let marker = try XCTUnwrap(markers[name], name)
            let disappear = try XCTUnwrap(source.range(of: ".onDisappear {"), name)
            let appearStart = try XCTUnwrap(
                source.range(of: ".onAppear {", options: .backwards, range: source.startIndex..<disappear.lowerBound),
                name
            )
            let appear = source[appearStart.lowerBound..<disappear.lowerBound]
            let noPreroll = try XCTUnwrap(appear.range(of: "} else {"), name)
            let start = try XCTUnwrap(
                appear.range(of: "startWithoutPrerollIfNeeded()"), "\(name): beim Erscheinen"
            )
            let background = try XCTUnwrap(appear.range(of: "startBackground()"), name)
            XCTAssertLessThan(noPreroll.lowerBound, start.lowerBound, "\(name): nur ohne Vorlauf")
            XCTAssertLessThan(start.lowerBound, background.lowerBound, "\(name): vor dem Hintergrund-Start")

            let function = try body("private func startWithoutPrerollIfNeeded() {", in: source)
            // `.onAppear` kommt bei jeder Rueckkehr auf den Tab: nur ein Training ohne Marker beginnt.
            XCTAssertTrue(function.contains("guard \(marker) == nil else { return }"), name)
            XCTAssertFalse(function.contains("startTime"), "\(name): die Uhr laeuft weiter")
        }
    }

    func testTheStartWithoutPrerollSetsTheSameMarkerAsThePreroll() throws {
        let players = Dictionary(uniqueKeysWithValues: try players().map { ($0.name, $0.source) })
        let markers = [
            "AMRAP": "session.roundsCompleted = 0",
            "EMOM": "session.completedMinuteCount = 0",
            "ForTime": "session.forTimeCheckedRoundsRaw = Self.encodeCheckedRounds(",
            "Circuit": "session.circuitRoundsCompleted = 0",
        ]
        for (name, assignment) in markers {
            let source = try XCTUnwrap(players[name], name)
            let function = try body("private func startWithoutPrerollIfNeeded() {", in: source)
            let store = try XCTUnwrap(function.range(of: "storeTimedWorkoutStartMarker("), name)
            let set = try XCTUnwrap(function.range(of: assignment), name)
            XCTAssertLessThan(store.lowerBound, set.lowerBound, "\(name): gespeichert statt nur gesetzt")
        }

        // Endurance: `beginPhase` setzt die Phase (= Marker), stellt die Uhr und speichert.
        let endurance = try body(
            "private func startWithoutPrerollIfNeeded() {", in: try XCTUnwrap(players["Endurance"])
        )
        let rounds = try XCTUnwrap(endurance.range(of: "session.enduranceRoundsCompleted = 0"))
        let warmup = try XCTUnwrap(endurance.range(of: "beginPhase(.warmup)"))
        XCTAssertLessThan(rounds.lowerBound, warmup.lowerBound)
    }

    func testStoringTheStartMarkerSavesAndKeepsTheClock() throws {
        let source = try UISourceScan.code(of: "Workout/TimedWorkoutPlayerView.swift")
        let function = try body("func storeTimedWorkoutStartMarker(", in: source)
        let marked = try XCTUnwrap(function.range(of: "markStarted()"))
        let saved = try XCTUnwrap(function.range(of: "try modelContext.save()"))
        XCTAssertLessThan(marked.lowerBound, saved.lowerBound)
        XCTAssertTrue(function.contains("showTimedWorkoutSaveErrorToast(saveErrorMessage)"))
        XCTAssertFalse(function.contains("startTime"), "`startTime` ist der Schluessel des Pausenspeichers")
    }

    // MARK: - S6-02: Runden-Kaestchen brechen um

    func testForTimeRoundBoxesWrap() throws {
        let forTime = try XCTUnwrap(try players().first { $0.name == "ForTime" }).source
        let row = try body("private func exerciseRoundsRow(", in: forTime)
        XCTAssertTrue(row.contains("LazyVGrid("))
        XCTAssertTrue(row.contains(".adaptive(minimum: 44"))
        XCTAssertTrue(row.contains(".frame(width: 44, height: 44)"))
        XCTAssertFalse(row.contains("HStack(spacing: 6)"))
    }

    // MARK: - Auf Zeit: "fertig" ueberlebt den Player

    /// Nach dem letzten Haekchen steht die Zeit. Ging man ohne Speichern zurueck, lief die Uhr nach "Training
    /// fortsetzen" weiter, und gespeichert wurde eine zu lange Zielzeit mit `completedTarget = false`.
    func testForTimeStoresTheFrozenTimeWithTheCheckmark() throws {
        let forTime = try XCTUnwrap(try players().first { $0.name == "ForTime" }).source
        let toggle = try body("private func toggleRound(", in: forTime)
        let unfinished = try XCTUnwrap(toggle.range(of: "isFinished = false"))
        let stored = try XCTUnwrap(toggle.range(of: "session.finishTimeSeconds = finishedElapsedSeconds"))
        let saved = try XCTUnwrap(toggle.range(of: "try modelContext.save()"))
        XCTAssertLessThan(unfinished.lowerBound, stored.lowerBound, "erst nach dem Uebergang steht die Zeit fest")
        XCTAssertLessThan(stored.lowerBound, saved.lowerBound, "ungespeichert fehlt sie nach einem Kaltstart")
    }

    func testForTimeResumeRestoresTheFinishedState() throws {
        let forTime = try XCTUnwrap(try players().first { $0.name == "ForTime" }).source
        let function = try body("init(session: WorkoutSession) {", in: forTime)
        XCTAssertTrue(function.contains("ForTimeResume.finishedSeconds("))
        XCTAssertTrue(function.contains("storedSeconds: session.finishTimeSeconds"))
        XCTAssertTrue(function.contains("pause.elapsedSeconds(since: session.startTime)"), "Pausen zaehlen nicht mit")
        XCTAssertTrue(function.contains("_finishedElapsedSeconds = State(initialValue:"))
        XCTAssertTrue(function.contains("_isFinished = State(initialValue:"))
    }

    /// Nach dem Fortsetzen ist die Uhr oft schon ueber dem Deckel. Die wiederhergestellte Zielzeit darf dann nicht
    /// mit offenem Kaestchen stehen bleiben: nur ein Ende durch den Deckel selbst uebersteht das Zurueck-Abhaken.
    func testForTimeUncheckingUndoesACheckboxFinishEvenPastTheCap() throws {
        let forTime = try XCTUnwrap(try players().first { $0.name == "ForTime" }).source
        let toggle = try body("private func toggleRound(", in: forTime)
        XCTAssertTrue(toggle.contains("else if let capSeconds, finishedElapsedSeconds == capSeconds"))
    }

    // MARK: - Hilfen

    private func body(_ marker: String, in source: String) throws -> String {
        try XCTUnwrap(UISourceScan.functionBody(startingAt: marker, in: source), "nicht gefunden: \(marker)")
    }

    /// Die fuenf Zeit-Player, jeder mit genau seinem Quelltext.
    private func players() throws -> [(name: String, source: String)] {
        let timed = try UISourceScan.code(of: "Workout/TimedWorkoutPlayerView.swift")
        let amrap = try XCTUnwrap(timed.range(of: "private struct AMRAPPlayerView"))
        let emom = try XCTUnwrap(timed.range(of: "private struct EMOMPlayerView"))
        let forTime = try XCTUnwrap(timed.range(of: "private struct ForTimePlayerView"))
        return [
            ("AMRAP", String(timed[amrap.lowerBound..<emom.lowerBound])),
            ("EMOM", String(timed[emom.lowerBound..<forTime.lowerBound])),
            ("ForTime", String(timed[forTime.lowerBound...])),
            ("Circuit", try UISourceScan.code(of: "Workout/CircuitWorkoutPlayerView.swift")),
            ("Endurance", try UISourceScan.code(of: "Workout/EnduranceIntervalPlayerView.swift")),
        ]
    }
}
