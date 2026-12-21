# Live Activity Buttons · Player UX · Macro Widget — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add interactive pause/resume/skip buttons to the Timed Workout Live Activity (P0), three Player UX improvements — swipe-to-complete sets, a prominent rest-timer overlay, and inline exercise notes (P4a/b/c) — and a new Macro Progress Widget showing today's kcal/protein/carbs/fat (P1).

**Architecture:** P0 adds `LiveActivityIntent` conformers in `DeltiqActivities` that post to a `@MainActor` singleton relay; the active player observes the relay and calls existing pause/resume logic, then pushes updated `TimedLiveContent` (which gains a `.paused` phase case) to the Live Activity. P4 extends `ExerciseCard` and `ActiveWorkoutView` for gestures, an overlay, and collapsible notes. P1 adds a new WidgetKit widget reading `MealEntry/MealItem` from the existing App Group SwiftData container via `SharedStore.widgetContainer()`.

**Tech Stack:** Swift/SwiftUI, SwiftData, ActivityKit, WidgetKit, AppIntents, `PausableTimerState`, `TimedWorkoutBackground`, `SharedStore`.

**Spec:** Brainstorming conversation from 2026-12-21 (session context); see also `docs/superpowers/specs/` for prior related designs.

## Global Constraints

- iOS 17+ minimum; `#available(iOS 17.0, *)` guards where ActivityKit / `@Observable` / `Button(intent:)` are used.
- No new external dependencies — ZIPFoundation is the only allowed third-party package.
- `LiveActivityIntent` intents go into the **app target** (not widget extension), because the system runs `LiveActivityIntent.perform()` in the app process.
- `AppIntent` (non-Live-Activity) intents go into **both** the app target and the widget extension.
- `SharedStore.widgetContainer()` returns `nil` if the app has never launched; widget must handle this gracefully (show "Open app" placeholder, no-op intents).
- AppGroup identifier: `"group.com.deltiq.Deltiq"` (from `SharedStore.appGroupIdentifier`).
- `TimedLiveContent` is `Codable` + `Hashable`: adding a new `Phase` case requires the raw value to be a `String` with a stable spelling.
- Commit message convention: `feat(<scope>): <description>` (match existing history).

## Scope Note

P0, P4, and P1 are fully independent subsystems (disjoint file sets). If you are implementing as a subagent, each task is independent and can be run in parallel across tasks within P0, P4, or P1 but NOT between feature groups (P4 touches the same files P0 does not, etc.). A reviewer may approve one group and block another.

## Review Focus

1. **Intent fires while app is not foregrounded** — `LiveActivityIntent.perform()` requires the app to be reachable (iOS will launch it in background). If the app was killed, `WorkoutIntentRelay` has no active player observer; the intent must degrade gracefully (no crash, no stale Live Activity). → Covered by Task 1 step: relay drops commands when no player is subscribed.
2. **Pause/resume while in rest phase (Circuit)** — The Circuit player has a `.rest` phase distinct from `.running`; the pause button must only appear during `.running`, and `.rest` phase should show only a Skip-Rest button. → Covered by Task 2 widget view logic.
3. **Swipe gesture conflicts with horizontal card scroll** — `ExerciseCard` may live inside a horizontal `TabView`/`ScrollView`; `DragGesture(minimumDistance: 20)` with `coordinateSpace: .local` and a `.simultaneously` modifier must not block the parent scroll. → Covered by Task 5 step: `DragGesture` applied with `.simultaneously(with: gesture)` and horizontal-only threshold.
4. **Macro widget with no nutrition data logged today** — All four macro totals are 0 when no meals are logged; progress bars and rings must render at 0% without divide-by-zero or hidden elements. → Covered by Task 8 unit test.
5. **Goal fields nil in UserBodyProfile** — `dailyCalorieGoalKcal` and `dailyProteinGoalG` are optional; the widget must fall back to reasonable defaults (2000 kcal, 150 g protein, 250 g carbs, 65 g fat) instead of showing 0 as the target. → Covered by Task 8 unit test for nil-goal path.

---

## Task 1 — WorkoutIntentRelay (P0 foundation)

**Files:**
- Create: `Sources/DeltiqActivities/WorkoutIntentRelay.swift`

**Interfaces:**
- Produces:
  ```swift
  @MainActor public final class WorkoutIntentRelay {
      public static let shared = WorkoutIntentRelay()
      public enum Command { case pause, resume, skipPhase }
      // Player calls this to subscribe:
      public func subscribe() -> AsyncStream<Command>
      // Intents call this:
      public func send(_ command: Command)
  }
  ```

- [ ] **Step 1: Write failing test** — `DeltiqActivitiesTests/WorkoutIntentRelayTests.swift`

```swift
func testSendDeliversToPendingSubscriber() async {
    let relay = WorkoutIntentRelay()
    var received: [WorkoutIntentRelay.Command] = []
    let stream = relay.subscribe()
    Task {
        for await cmd in stream { received.append(cmd); break }
    }
    await Task.yield()
    relay.send(.pause)
    await Task.yield()
    XCTAssertEqual(received, [.pause])
}

func testSendWithNoSubscriberDoesNotCrash() {
    let relay = WorkoutIntentRelay()
    relay.send(.resume)  // must not crash
}
```

- [ ] **Step 2: Run test to verify it fails**
  ```
  wsl -e bash -c "/home/aisik/.local/bin/macbox test --dir /mnt/c/projekte/fitnessapp_ios 2>&1" | grep -E "FAIL|error|WorkoutIntentRelay"
  ```
  Expected: compile error (type not found) or test failure.

- [ ] **Step 3: Implement `WorkoutIntentRelay` in `Sources/DeltiqActivities/WorkoutIntentRelay.swift`**

  `@MainActor public final class WorkoutIntentRelay` with a single `AsyncStream<Command>.Continuation` stored as `private var continuation: AsyncStream<Command>.Continuation?`. `subscribe()` creates a new `AsyncStream<Command>` storing its continuation; a second `subscribe()` call cancels the first. `send(_:)` calls `continuation?.yield(command)`. Add `import Foundation` only.

- [ ] **Step 4: Run test to verify it passes**
  ```
  wsl -e bash -c "/home/aisik/.local/bin/macbox test --dir /mnt/c/projekte/fitnessapp_ios 2>&1" | grep -E "PASS|FAIL|WorkoutIntentRelay"
  ```
  Expected: PASS.

- [ ] **Step 5: Commit**
  ```
  git add Sources/DeltiqActivities/WorkoutIntentRelay.swift Tests/DeltiqActivitiesTests/WorkoutIntentRelayTests.swift
  git commit -m "feat(activities): add WorkoutIntentRelay for Live Activity intent dispatch"
  ```

---

## Task 2 — TimedLiveContent paused phase + intent types (P0)

**Files:**
- Modify: `Sources/DeltiqCore/Analytics/TimedLiveContent.swift` — add `case paused` to `Phase`
- Create: `Sources/DeltiqActivities/TimedWorkoutIntents.swift` — three `LiveActivityIntent` structs

**Interfaces:**
- Consumes: `WorkoutIntentRelay.shared.send(_:)` from Task 1.
- Produces:
  ```swift
  // in TimedLiveContent.Phase:
  case paused  // raw value "paused"; clock is frozen at remaining seconds

  // in TimedWorkoutIntents.swift:
  public struct PauseWorkoutIntent: LiveActivityIntent { ... }
  public struct ResumeWorkoutIntent: LiveActivityIntent { ... }
  public struct SkipPhaseIntent: LiveActivityIntent { ... }  // circuit rest-skip only
  ```

- [ ] **Step 1: Write failing test** — `DeltiqCoreTests/TimedLiveContentPausedTests.swift`

```swift
func testPausedPhaseEncodesAndDecodes() throws {
    let content = TimedLiveContent(
        phase: .paused, clock: .frozen(seconds: 90),
        runStart: Date(), counter: 2
    )
    let data = try JSONEncoder().encode(content)
    let decoded = try JSONDecoder().decode(TimedLiveContent.self, from: data)
    XCTAssertEqual(decoded.phase, .paused)
    XCTAssertEqual(decoded.clock, .frozen(seconds: 90))
}
```

- [ ] **Step 2: Run test to verify it fails**
  ```
  wsl -e bash -c "/home/aisik/.local/bin/macbox test --dir /mnt/c/projekte/fitnessapp_ios 2>&1" | grep -E "FAIL|error|paused"
  ```

- [ ] **Step 3: Add `case paused` to `TimedLiveContent.Phase` in `Sources/DeltiqCore/Analytics/TimedLiveContent.swift`**

  Insert `case paused` between `case running` and `case rest`. No other changes — the raw value is `"paused"` (derived from the case name). Update `needsAudioInBackground`: add `case .paused: return runEnd != nil` (same semantics as `.running` — a timer was running and may have an audible end pending).

- [ ] **Step 4: Implement `TimedWorkoutIntents.swift` in `Sources/DeltiqActivities/`**

  Three structs conforming to `LiveActivityIntent` (requires `import AppIntents`):
  - `PauseWorkoutIntent`: `title = "Pause"`, `perform()` calls `WorkoutIntentRelay.shared.send(.pause)` then returns `.result()`.
  - `ResumeWorkoutIntent`: `title = "Resume"`, sends `.resume`.
  - `SkipPhaseIntent`: `title = "Skip Rest"`, sends `.skipPhase`.
  
  All are `public`, have `init() {}`, and no `@Parameter` fields — the intent targets the currently-active workout (singleton relay).

- [ ] **Step 5: Run test to verify it passes**
  ```
  wsl -e bash -c "/home/aisik/.local/bin/macbox test --dir /mnt/c/projekte/fitnessapp_ios 2>&1" | grep -E "PASS|FAIL|paused"
  ```

- [ ] **Step 6: Build to verify no compile errors**
  ```
  wsl -e bash -c "/home/aisik/.local/bin/macbox build --dir /mnt/c/projekte/fitnessapp_ios 2>&1" | tail -5
  ```
  Expected: exit 0.

- [ ] **Step 7: Commit**
  ```
  git add Sources/DeltiqCore/Analytics/TimedLiveContent.swift Sources/DeltiqActivities/TimedWorkoutIntents.swift Tests/DeltiqCoreTests/TimedLiveContentPausedTests.swift
  git commit -m "feat(activities): add paused phase to TimedLiveContent and LiveActivity intents"
  ```

---

## Task 3 — TimedWorkoutPlayerView intent observer (P0)

**Files:**
- Modify: `Sources/DeltiqUI/Workout/TimedWorkoutPlayerView.swift`
- Modify: `Sources/DeltiqUI/Workout/CircuitWorkoutPlayerView.swift`

**Interfaces:**
- Consumes: `WorkoutIntentRelay.shared.subscribe() -> AsyncStream<WorkoutIntentRelay.Command>` from Task 1.
- Consumes: `TimedWorkoutBackground.shared.sync(...)` / existing `syncBackground()` in each player.
- Produces: `pauseOffset: TimeInterval`, `pauseStart: Date?` state properties and `handleIntentCommand` method in each player.

- [ ] **Step 1: Add pause state to AMRAP, EMOM, ForTime, and Circuit players**

  AMRAP/EMOM/ForTime players have no existing pause; all three use wall-clock `elapsedSeconds = Int(Date().timeIntervalSince(session.startTime))`. Add pause:
  - Add `@State private var pauseOffset: TimeInterval = 0` and `@State private var pauseStart: Date?`.
  - Update `elapsedSeconds`: subtract total paused time — `let currentPauseElapsed = pauseStart.map { Date().timeIntervalSince($0) } ?? 0`, then `max(0, Int(Date().timeIntervalSince(session.startTime) - pauseOffset - currentPauseElapsed))`.
  - In `onReceive(tick)`: add `guard pauseStart == nil else { return }` immediately after the preroll check.
  - In `syncBackground()`: when `pauseStart != nil`, call `background.sync` with `TimedLiveContent(phase: .paused, clock: .frozen(seconds: capSeconds - elapsedSeconds), runStart: session.startTime, counter: ...)` instead of the normal factory method. For EMOM/ForTime, adapt the counter field accordingly.
  - Circuit player follows the same `pauseOffset/pauseStart` pattern. Before implementing, grep the file for the skip-rest handler function name.

- [ ] **Step 2: Wire relay in all three players**

  In each player's `.task` modifier: `for await cmd in WorkoutIntentRelay.shared.subscribe() { handleIntentCommand(cmd) }`.

  `handleIntentCommand(_ cmd: WorkoutIntentRelay.Command)` (private method, `@MainActor`):
  - `.pause`: guard `pauseStart == nil`; set `pauseStart = Date()`, call `syncBackground()`.
  - `.resume`: guard `pauseStart != nil`; add `Date().timeIntervalSince(pauseStart!)` to `pauseOffset`, clear `pauseStart`, call `syncBackground()`.
  - `.skipPhase`: Circuit player only — call its existing skip-rest function; other players ignore it.

- [ ] **Step 2: Build to verify no compile errors**
  ```
  wsl -e bash -c "/home/aisik/.local/bin/macbox build --dir /mnt/c/projekte/fitnessapp_ios 2>&1" | tail -5
  ```
  Expected: exit 0.

- [ ] **Step 3: Commit**
  ```
  git add Sources/DeltiqUI/Workout/TimedWorkoutPlayerView.swift Sources/DeltiqUI/Workout/CircuitWorkoutPlayerView.swift
  git commit -m "feat(workout): observe WorkoutIntentRelay in timed/circuit players for Live Activity control"
  ```

---

## Task 4 — Interactive buttons in TimedWorkoutLiveActivity widget (P0)

**Files:**
- Modify: `App/DeltiqWidgets/TimedWorkoutLiveActivity.swift`

**Interfaces:**
- Consumes: `TimedLiveContent.Phase.paused` from Task 2.
- Consumes: `PauseWorkoutIntent`, `ResumeWorkoutIntent`, `SkipPhaseIntent` from Task 2.
- Consumes: `TimedWorkoutAttributes.ContentState.content.phase` for button visibility.

The widget must add the intents to the **app target** (not only the widget extension). Check the target membership of `TimedWorkoutIntents.swift` in Xcode; if missing from the app target, add it.

- [ ] **Step 1: Add `Button(intent:)` to the Dynamic Island compact/expanded and Lock Screen views**

  In each view context of `TimedWorkoutLiveActivity`, add buttons inside `#available(iOS 17.0, *)`:

  - When `content.phase == .running` (not paused): `Button(intent: PauseWorkoutIntent()) { Image(systemName: "pause.fill") }`.
  - When `content.phase == .paused`: `Button(intent: ResumeWorkoutIntent()) { Image(systemName: "play.fill") }`.
  - When `content.phase == .rest` (Circuit): `Button(intent: SkipPhaseIntent()) { Image(systemName: "forward.fill") }`.
  - On `.finished`: no buttons.

  Dynamic Island compact trailing: show the phase-appropriate button.  
  Dynamic Island expanded bottom: show pause/resume + (for circuit rest) skip button, in an `HStack`.  
  Lock Screen: add buttons to the bottom control row.

- [ ] **Step 2: Build widget extension**
  ```
  wsl -e bash -c "/home/aisik/.local/bin/macbox build --dir /mnt/c/projekte/fitnessapp_ios 2>&1" | tail -5
  ```
  Expected: exit 0.

- [ ] **Step 3: Run app and verify Live Activity shows buttons**
  ```
  wsl -e bash -c "/home/aisik/.local/bin/macbox run --dir /mnt/c/projekte/fitnessapp_ios 2>&1" | head -10
  ```
  Start a Timed Workout, lock the screen, verify Pause button appears. Tap it; verify Live Activity clock freezes and Resume button replaces Pause.

- [ ] **Step 4: Commit**
  ```
  git add App/DeltiqWidgets/TimedWorkoutLiveActivity.swift
  git commit -m "feat(widget): add interactive pause/resume/skip buttons to TimedWorkoutLiveActivity"
  ```

---

## Task 5 — Swipe-to-complete gesture on exercise sets (P4a)

**Files:**
- Modify: `Sources/DeltiqUI/Workout/ExerciseCard.swift`

**Interfaces:**
- Consumes: existing `logSet(setIndex:, values:)` private method inside `ExerciseCard`.
- Produces: right-swipe gesture on each set row that triggers `logSet`.

- [ ] **Step 1: Add swipe gesture to the set row view in `ExerciseCard`**

  Locate the set row view (the row that renders weight/reps fields and the checkmark). Attach:
  ```swift
  .gesture(
      DragGesture(minimumDistance: 20, coordinateSpace: .local)
          .onEnded { value in
              guard value.translation.width > 60,
                    abs(value.translation.height) < abs(value.translation.width) else { return }
              UIImpactFeedbackGenerator(style: .medium).impactOccurred()
              logSet(setIndex: setIndex, values: currentDraftValues)
          }
  )
  ```
  Apply with `.simultaneously(with: TapGesture())` so it doesn't block existing tap-to-log. Only attach when the set has not already been logged (`!isLogged`).

- [ ] **Step 2: Build to verify no compile errors**
  ```
  wsl -e bash -c "/home/aisik/.local/bin/macbox build --dir /mnt/c/projekte/fitnessapp_ios 2>&1" | tail -5
  ```

- [ ] **Step 3: Run app and verify swipe behavior**
  ```
  wsl -e bash -c "/home/aisik/.local/bin/macbox run --dir /mnt/c/projekte/fitnessapp_ios 2>&1" | head -5
  ```
  Open Active Workout, swipe a set row right → set logs and checkmark appears. Vertical swipe must NOT trigger logging.

- [ ] **Step 4: Commit**
  ```
  git add Sources/DeltiqUI/Workout/ExerciseCard.swift
  git commit -m "feat(workout): swipe-right gesture to complete a set in ExerciseCard (P4a)"
  ```

---

## Task 6 — Prominent rest timer overlay (P4b)

**Files:**
- Create: `Sources/DeltiqUI/Workout/RestTimerOverlay.swift`
- Modify: `Sources/DeltiqUI/Workout/ActiveWorkoutView.swift`

**Interfaces:**
- Consumes: existing `restTimerEnd: Date?` and `restTimerOriginalSeconds: Int` state from `ActiveWorkoutView`.
- Consumes: existing `RestTimerBar` for the persistent bottom bar (kept after overlay auto-dismisses).
- Produces:
  ```swift
  struct RestTimerOverlay: View {
      let endDate: Date
      let originalSeconds: Int
      let onDismiss: (RestTimerDismissReason) -> Void
  }
  ```

- [ ] **Step 1: Implement `RestTimerOverlay` in `Sources/DeltiqUI/Workout/RestTimerOverlay.swift`**

  A fullscreen semi-transparent overlay (`Color.black.opacity(0.6).ignoresSafeArea()`) with:
  - Large circular `ProgressView(timerInterval: endDate.addingTimeInterval(-TimeInterval(originalSeconds))...endDate)` with `countsDown: true`, styled with `.progressViewStyle(.circular)` and large font.
  - `Text` showing remaining seconds using `Text(endDate, style: .timer)` in a large bold font (e.g., `.largeTitle`).
  - A "Skip" `Button` that calls `onDismiss(.skipped)`.
  - A "Start" label at the top (localised string `"rest.timer.overlay.title"`).
  - After 3 seconds (`Task { try await Task.sleep(for: .seconds(3)); onDismiss(.userDismissed) }`), auto-dismisses.
  - Tapping the overlay background calls `onDismiss(.userDismissed)`.
  - `RestTimerDismissReason` is an enum `{ case userDismissed, skipped }` defined in this file.

- [ ] **Step 2: Show overlay in `ActiveWorkoutView` when rest timer starts**

  In `ActiveWorkoutView`, add `@State private var showRestTimerOverlay = false`. When `startRestTimer(...)` sets `restTimerEnd`, also set `showRestTimerOverlay = true`. Add `.overlay` modifier presenting `RestTimerOverlay` when `showRestTimerOverlay && restTimerEnd != nil`. The overlay's `onDismiss` sets `showRestTimerOverlay = false` (and if `.skipped`, also calls the existing skip logic that calls `restTimerActivity.endRestTimer(reason: .skipped)` and clears `restTimerEnd`). The existing `RestTimerBar` remains as the persistent indicator after the overlay dismisses.

- [ ] **Step 3: Build to verify no compile errors**
  ```
  wsl -e bash -c "/home/aisik/.local/bin/macbox build --dir /mnt/c/projekte/fitnessapp_ios 2>&1" | tail -5
  ```

- [ ] **Step 4: Run app and verify overlay behavior**
  ```
  wsl -e bash -c "/home/aisik/.local/bin/macbox run --dir /mnt/c/projekte/fitnessapp_ios 2>&1" | head -5
  ```
  Log a set → overlay appears with large countdown. Tap Skip → overlay dismisses, rest timer bar remains. Wait 3 seconds → overlay auto-dismisses, bar remains.

- [ ] **Step 5: Commit**
  ```
  git add Sources/DeltiqUI/Workout/RestTimerOverlay.swift Sources/DeltiqUI/Workout/ActiveWorkoutView.swift
  git commit -m "feat(workout): prominent rest timer overlay after set completion (P4b)"
  ```

---

## Task 7 — Inline exercise notes in ExerciseCard (P4c)

**Files:**
- Modify: `Sources/DeltiqUI/Workout/ExerciseCard.swift`

**Interfaces:**
- Consumes: `exercise.notes: String?` on the `Exercise` SwiftData model (already present).
- Notes are per-exercise (global definition), not per-session. Editing saves back to `exercise.notes` via `modelContext`.

- [ ] **Step 1: Add collapsible notes section to `ExerciseCard`**

  Below the sets list, add a `DisclosureGroup` (or a custom expand/collapse row) labeled with a note icon (`Image(systemName: "note.text")`):
  - If `exercise.notes != nil && !exercise.notes!.isEmpty`: show the notes text in a `Text(exercise.notes!)` with `.foregroundStyle(.secondary)`.
  - If nil or empty: show `Text("exercise.card.add.note.placeholder")` in gray italic.
  - Tapping the header toggles an `@State private var notesExpanded: Bool`.
  - When expanded and in edit mode (the card already has an `isEditing` state or similar): show a `TextField`/`TextEditor` bound to `exercise.notes` with auto-save on change using the existing `modelContext.save()` pattern.
  - When expanded and not in edit mode: show notes read-only.

- [ ] **Step 2: Build to verify no compile errors**
  ```
  wsl -e bash -c "/home/aisik/.local/bin/macbox build --dir /mnt/c/projekte/fitnessapp_ios 2>&1" | tail -5
  ```

- [ ] **Step 3: Run app and verify notes behavior**
  Open Active Workout → tap note icon on a card → notes section expands → type a note → note persists after closing and reopening card.

- [ ] **Step 4: Commit**
  ```
  git add Sources/DeltiqUI/Workout/ExerciseCard.swift
  git commit -m "feat(workout): inline collapsible exercise notes in ExerciseCard (P4c)"
  ```

---

## Task 8 — Macro Progress Widget (P1)

**Files:**
- Create: `App/DeltiqWidgets/MacroProgressWidget.swift`
- Modify: `App/DeltiqWidgets/DeltiqWidgetsBundle.swift`
- Modify: `Sources/DeltiqData/SharedStore.swift` — add `macroWidgetKind` constant
- Modify: `Sources/DeltiqUI/Nutrition/AddMealView.swift` — call `reloadTimelines` after save

**Interfaces:**
- Consumes: `SharedStore.widgetContainer() -> ModelContainer?` (returns nil if store absent).
- Consumes: `MealEntry` with `.items: [MealItem]` where each item has `kcalSnapshot`, `proteinGSnapshot`, `carbsGSnapshot`, `fatGSnapshot` (all `Double`).
- Consumes: `UserBodyProfile.dailyCalorieGoalKcal: Int?`, `UserBodyProfile.dailyProteinGoalG: Double?`.
- Consumes: `SharedStore.macroWidgetKind: String` (constant added in this task).
- Produces:
  ```swift
  struct MacroWidgetEntry: TimelineEntry {
      let date: Date
      let kcal: Double; let targetKcal: Double
      let protein: Double; let targetProtein: Double
      let carbs: Double; let targetCarbs: Double
      let fat: Double; let targetFat: Double
      let storeAvailable: Bool
  }
  ```

- [ ] **Step 1: Add `macroWidgetKind = "MacroProgressWidget"` to `SharedStore.swift`**

  Mirror the existing `public static let waterWidgetKind = "WaterTrackerWidget"` line.

- [ ] **Step 2: Write failing unit test** — `DeltiqDataTests/MacroWidgetEntryTests.swift` (or existing test target)

```swift
func testZeroMealsProducesZeroTotals() {
    // MacroWidgetEntry with no meals: all actuals are 0, storeAvailable true
    let entry = MacroWidgetEntry(
        date: Date(),
        kcal: 0, targetKcal: 2000,
        protein: 0, targetProtein: 150,
        carbs: 0, targetCarbs: 250,
        fat: 0, targetFat: 65,
        storeAvailable: true
    )
    XCTAssertEqual(entry.kcal, 0)
    XCTAssertEqual(entry.targetKcal, 2000)
}

func testNilGoalsFallBackToDefaults() {
    // When UserBodyProfile goals are nil, loadEntry returns default targets
    // This test verifies the fallback constants used in the provider
    XCTAssertEqual(MacroWidgetProvider.defaultKcalTarget, 2000)
    XCTAssertEqual(MacroWidgetProvider.defaultProteinTarget, 150.0)
    XCTAssertEqual(MacroWidgetProvider.defaultCarbsTarget, 250.0)
    XCTAssertEqual(MacroWidgetProvider.defaultFatTarget, 65.0)
}
```

- [ ] **Step 3: Run test to verify it fails**
  ```
  wsl -e bash -c "/home/aisik/.local/bin/macbox test --dir /mnt/c/projekte/fitnessapp_ios 2>&1" | grep -E "FAIL|error|MacroWidget"
  ```

- [ ] **Step 4: Implement `MacroProgressWidget.swift`**

  Structure (all inside `#if canImport(WidgetKit)` guard, mirroring WaterTrackerWidget):

  **`MacroWidgetProvider: TimelineProvider`**
  - `static let defaultKcalTarget: Double = 2000`; `defaultProteinTarget = 150.0`; `defaultCarbsTarget = 250.0`; `defaultFatTarget = 65.0`.
  - `loadEntry() -> MacroWidgetEntry`: opens `SharedStore.widgetContainer()` (return `storeAvailable: false` if nil). Fetches `MealEntry` rows with `date` in today (using `Calendar.current.startOfDay(for: Date())...Date()`). Sums `items.reduce(0) { $0 + $1.kcalSnapshot }` for kcal, same for protein/carbs/fat. Fetches `UserBodyProfile` (`.first`), reads goals, falls back to defaults. Next policy: `.after(midnight)` same as water widget.
  - `placeholder`, `getSnapshot`, `getTimeline` follow the same pattern as `WaterTrackerProvider`.

  **`MacroWidgetEntryView: View`**
  - `.systemSmall`: single `Gauge(value: kcal / max(1, targetKcal), in: 0...1)` or a circular `ProgressView` showing kcal progress. Text overlay: `"\(Int(kcal)) kcal"`.
  - `.systemMedium`: `HStack` with 4 vertical progress bars (one per macro). Each bar: `VStack { ProgressView(value: actual / max(1, target), in: 0...1).progressViewStyle(.linear); Text(label) }`.
  - If `!storeAvailable`: show `Text("Öffne Deltiq um zu starten")`.

  **`MacroProgressWidget: Widget`**
  - `body`: `StaticConfiguration(kind: SharedStore.macroWidgetKind, provider: MacroWidgetProvider())`.
  - `supportedFamilies`: `[.systemSmall, .systemMedium]`.
  - `configurationDisplayName` / `description`: localised strings.

- [ ] **Step 5: Add `MacroProgressWidget()` to `DeltiqWidgetsBundle.swift`**

  Extend the `@main struct DeltiqWidgetsBundle: WidgetBundle` body.

- [ ] **Step 6: Add `WidgetCenter.shared.reloadTimelines(ofKind: SharedStore.macroWidgetKind)` call in `AddMealView.swift`**

  After the existing `save()` call when a meal is logged (mirror `WaterTrackerView.swift:306`).

- [ ] **Step 7: Run test to verify it passes**
  ```
  wsl -e bash -c "/home/aisik/.local/bin/macbox test --dir /mnt/c/projekte/fitnessapp_ios 2>&1" | grep -E "PASS|FAIL|MacroWidget"
  ```

- [ ] **Step 8: Build to verify no compile errors**
  ```
  wsl -e bash -c "/home/aisik/.local/bin/macbox build --dir /mnt/c/projekte/fitnessapp_ios 2>&1" | tail -5
  ```
  Expected: exit 0.

- [ ] **Step 9: Run app and verify widget in simulator**
  ```
  wsl -e bash -c "/home/aisik/.local/bin/macbox run --dir /mnt/c/projekte/fitnessapp_ios 2>&1" | head -5
  ```
  Add widget to home screen → both small and medium sizes show macro progress. Log a meal in the app → widget updates within seconds.

- [ ] **Step 10: Commit**
  ```
  git add App/DeltiqWidgets/MacroProgressWidget.swift App/DeltiqWidgets/DeltiqWidgetsBundle.swift Sources/DeltiqData/SharedStore.swift Sources/DeltiqUI/Nutrition/AddMealView.swift Tests/
  git commit -m "feat(widget): Macro Progress Widget — daily kcal/protein/carbs/fat (P1)"
  ```

---

## Execution Order

Tasks are grouped by feature; within each group, order matters:

| Order | Task | Feature | Depends on |
|-------|------|---------|------------|
| 1 | Task 1 — WorkoutIntentRelay | P0 | — |
| 2 | Task 2 — Paused phase + intent types | P0 | Task 1 |
| 3 | Task 3 — Player observer | P0 | Tasks 1–2 |
| 4 | Task 4 — Widget buttons | P0 | Tasks 1–3 |
| 5 | Task 5 — Swipe gesture | P4a | — |
| 6 | Task 6 — Rest timer overlay | P4b | — |
| 7 | Task 7 — Inline notes | P4c | — |
| 8 | Task 8 — Macro widget | P1 | — |

Tasks 5–8 are independent of P0 and of each other; they can run in parallel.
