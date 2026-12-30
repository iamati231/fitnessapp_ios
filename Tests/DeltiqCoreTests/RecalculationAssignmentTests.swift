import XCTest
@testable import DeltiqCore

/// „Neu rechnen“ mit trainierten oder geänderten Tagen: keine Einheit doppelt, keine verloren. Die SwiftData-Seite
/// pinnt `RecalculateLockedDayTests`.
final class RecalculationAssignmentTests: XCTestCase {

    private typealias Day = PlanGenerator.Result.GeneratedDay

    private func day(_ unit: Int, at position: Int, _ suffix: String, _ exercises: [String]) -> Day {
        Day(spec: DaySpec(
            name: "Oberkörper \(suffix)", localizationKey: "plan.day.upper#\(suffix)", type: .upper,
            sequenceIndex: position,
            exercises: exercises.map { ExerciseSpec(name: $0, sets: 3, repsMin: 8, repsMax: 10, restSeconds: 90) }
        ), loadLevel: .easy, unitID: unit)
    }

    private func recovery(_ unit: Int, at position: Int) -> Day {
        Day(spec: ActiveRecoveryDay.spec(sequenceIndex: position), loadLevel: .easy, unitID: unit)
    }

    private func stored(_ spec: DaySpec, locked: Bool = false, at position: Int? = nil) -> RecalculationAssignment.StoredDay {
        RecalculationAssignment.StoredDay(
            sequenceIndex: position ?? spec.sequenceIndex, isLocked: locked,
            isRecovery: ActiveRecoveryDay.isRecoveryDay(spec), name: spec.name,
            type: spec.type, exerciseNames: Set(spec.exercises.map(\.name))
        )
    }

    private func stored(_ day: Day, locked: Bool = false, at position: Int? = nil) -> RecalculationAssignment.StoredDay {
        stored(day.spec, locked: locked, at: position)
    }

    private func names(_ spec: DaySpec?) -> [String] { spec?.exercises.map(\.name) ?? [] }

    /// Alte Woche A, B - die neue Rechnung ordnet sie B, A und zählt die Titel nach Wochenstelle neu.
    private var old: [Day] { [day(0, at: 1, "A", ["Bench"]), day(1, at: 2, "B", ["Row"])] }
    private var reordered: [Day] { [day(1, at: 1, "A", ["RowNew"]), day(0, at: 2, "B", ["BenchNew"])] }

    /// Ein Plan aus der Zeit vor dem Split (Review GE1-01): der gesperrte Zug-Tag traegt vor allem Druecken. Er haelt
    /// trotzdem die Zug-Einheit, sonst kaeme Zug doppelt und Druecken gar nicht.
    func testALockedDayFromAnOlderGeneratorHoldsTheUnitOfItsType() {
        func unit(_ id: Int, _ type: DayType, _ exercises: [String]) -> Day {
            Day(spec: DaySpec(
                name: type.rawValue, localizationKey: nil, type: type, sequenceIndex: id,
                exercises: exercises.map { ExerciseSpec(name: $0, sets: 3, repsMin: 8, repsMax: 10, restSeconds: 90) }
            ), loadLevel: .easy, unitID: id)
        }
        let units = [unit(1, .push, ["Bench", "Press", "Dips"]), unit(2, .pull, ["Row", "Curl", "Pulldown"])]
        let oldPush = RecalculationAssignment.StoredDay(
            sequenceIndex: 1, isLocked: false, isRecovery: false, name: "Push", type: .push,
            exerciseNames: ["Bench", "Row", "Squat"]
        )
        let oldPull = RecalculationAssignment.StoredDay(
            sequenceIndex: 2, isLocked: true, isRecovery: false, name: "Pull", type: .pull,
            exerciseNames: ["Row", "Bench", "Press"]
        )

        let result = RecalculationAssignment.assign([oldPush, oldPull], previous: units, next: units)

        XCTAssertEqual(result[0]?.type, .push)
    }

    func testWithNothingLockedEveryDayGetsTheUnitAtItsPosition() {
        let result = RecalculationAssignment.assign(old.map { stored($0) }, previous: old, next: reordered)

        XCTAssertEqual(result, reordered.map { Optional($0.spec) })
    }

    func testALockedDayConsumesItsOwnUnitSoTheFreeDayGetsTheOther() {
        let result = RecalculationAssignment.assign(
            [stored(old[0], locked: true), stored(old[1])], previous: old, next: reordered
        )

        XCTAssertNil(result[0], "der gesperrte Tag wird nicht beschrieben")
        XCTAssertEqual(names(result[1]), ["RowNew"])
    }

    func testAFreeDayDoesNotTakeTheTitleOfALockedDay() {
        let first = RecalculationAssignment.assign(
            [stored(old[0], locked: true), stored(old[1])], previous: old, next: reordered
        )
        XCTAssertEqual(first[1]?.name, "Oberkörper B", "\"A\" steht schon beim gesperrten Tag")
        XCTAssertEqual(first[1]?.localizationKey, "plan.day.upper#B")

        let second = RecalculationAssignment.assign(
            [stored(old[0]), stored(old[1], locked: true)], previous: old, next: reordered
        )
        XCTAssertEqual(second[0]?.name, "Oberkörper A")
        XCTAssertEqual(second[0]?.localizationKey, "plan.day.upper#A")
    }

    /// Nach einem Geräte-Wechsel tragen die neuen Titel oft kein Geräte-Präfix mehr - „A“ bleibt trotzdem vergeben.
    func testAnEquipmentPrefixDoesNotHideATakenTitle() {
        let locked = DaySpec(
            name: "Langhantel · Oberkörper A", localizationKey: "kind.barbell·plan.day.upper#A", type: .upper,
            sequenceIndex: 1, exercises: old[0].spec.exercises
        )
        let previous = [Day(spec: locked, loadLevel: .easy, unitID: 0), old[1]]

        let result = RecalculationAssignment.assign(
            [stored(previous[0], locked: true), stored(previous[1])], previous: previous, next: reordered
        )

        XCTAssertEqual(result[1]?.name, "Oberkörper B")
        XCTAssertEqual(result[1]?.localizationKey, "plan.day.upper#B")
    }

    /// Im Wizard verschobene Tage tragen die neue Stelle, aber den Inhalt einer anderen Einheit.
    func testALockedDayIsRecognisedByItsContentBeforeItsPosition() {
        let result = RecalculationAssignment.assign(
            [stored(old[1], locked: true, at: 1), stored(old[0], at: 2)], previous: old, next: old
        )

        XCTAssertEqual(names(result[1]), ["Bench"])
    }

    /// Nach einem früheren "Neu rechnen" steht der gesperrte Tag an der alten Stelle: welche Einheit er ist, ergibt
    /// sich aus dem, was die freien Tage halten.
    func testAfterAnEarlierRecalculationTheFreeDaysShowWhichUnitIsLocked() {
        let previous = [day(1, at: 1, "A", ["RowNew"]), day(0, at: 2, "B", ["BenchNew"])]
        let next = [day(0, at: 1, "A", ["DumbbellPress"]), day(1, at: 2, "B", ["DumbbellRow"])]

        let result = RecalculationAssignment.assign(
            [stored(old[0], locked: true), stored(previous[0], at: 2)], previous: previous, next: next
        )

        XCTAssertEqual(names(result[1]), ["DumbbellRow"])
    }

    func testTheUnitOfADeletedDayStaysAway() {
        let result = RecalculationAssignment.assign([stored(old[1])], previous: old, next: reordered)

        XCTAssertEqual(names(result[0]), ["RowNew"])
    }

    func testRecoveryDaysStayOnTheRecoveryPlaces() {
        let previous = [day(0, at: 1, "A", ["Bench"]), recovery(-1, at: 2), day(1, at: 3, "B", ["Row"])]
        let next = [day(1, at: 1, "A", ["RowNew"]), recovery(-1, at: 2), day(0, at: 3, "B", ["BenchNew"])]

        let result = RecalculationAssignment.assign(
            [stored(previous[0], locked: true), stored(previous[1]), stored(previous[2])],
            previous: previous, next: next
        )

        XCTAssertEqual(result[1], next[1].spec)
        XCTAssertEqual(names(result[2]), ["RowNew"])
    }

    func testAFreeDayWithoutAUnitLeftGetsNone() {
        let result = RecalculationAssignment.assign(
            old.map { stored($0) }, previous: old, next: [day(0, at: 1, "A", ["BenchNew"])]
        )

        XCTAssertNil(result[1])
    }

    // MARK: - Mit echter Generator-Ausgabe

    private typealias Week = [(spec: DaySpec, unit: Int)]

    /// Wie `recalculate`: freie Tage übernehmen ihre neue Einheit, gesperrte bleiben, die Stelle bleibt dieselbe.
    private func recalculated(_ week: Week, locked: Set<Int>, previous: [Day], next: [Day]) -> Week {
        let result = RecalculationAssignment.assign(
            week.indices.map { stored(week[$0].spec, locked: locked.contains($0), at: $0 + 1) },
            previous: previous, next: next
        )
        return week.indices.map { index in
            result[index].map { (spec: $0, unit: next[$0.sequenceIndex - 1].unitID) } ?? week[index]
        }
    }

    /// Eine Kennung muss überall dieselbe Tag-Art meinen - sonst hielte ein gesperrter Tag die falsche Einheit, und die
    /// Prüfung der Kennungen allein sähe die doppelte Tag-Art nicht. Einzige Ausnahme: der EMOM-Finisher hat ohne
    /// Kettlebell kein Gegenstück, an seiner Stelle steht dann ein Split-Tag.
    private func assertSameTypes(_ first: [Day], _ second: [Day], _ message: String) {
        let finisher = Set((first + second).filter { $0.spec.timeFormat != nil }.map(\.unitID))
        func types(_ days: [Day]) -> [Int: DayType] {
            Dictionary(uniqueKeysWithValues: days.filter { !finisher.contains($0.unitID) }.map { ($0.unitID, $0.spec.type) })
        }
        XCTAssertEqual(types(first), types(second), message)
    }

    private func isWholeWeek(_ week: Week, of next: [Day]) -> Bool {
        func titles(_ specs: [DaySpec]) -> Int { Set(specs.map { $0.name.components(separatedBy: " · ").last }).count }
        let newTitlesAreUnique = titles(next.map(\.spec)) == next.count
        return week.map(\.unit).sorted() == next.map(\.unitID).sorted()
            && (!newTitlesAreUnique || titles(week.map(\.spec)) == week.count)
    }

    /// Jede Sperre aus einem oder zwei Tagen gegen jede Änderung und danach gegen jede weitere: die Woche enthält jede
    /// neue Einheit genau einmal, und kein Titel steht doppelt da.
    func testNoUnitIsRepeatedOrLostForAnyLockAndChange() {
        let changes: [(String, (PlanGeneratorInput) -> PlanGeneratorInput)] = [
            ("Zug sehr niedrig", { $0.refreshing(baselineBands: BaselineBands(
                push: .high, legs: .high, pull: .veryLow, core: .high, cardio: .unknown), experienceTrack: nil) }),
            ("Wiedereinstieg", { $0.refreshing(baselineBands: nil, experienceTrack: .returner) }),
            ("Kurzhanteln", { $0.withEquipmentProfile(Self.profile([.dumbbell, .flatBench, .adjustableBench, .pullUpBar])) }),
            ("nur Bänder", { $0.withEquipmentProfile(Self.profile([.resistanceBand])) }),
            ("ohne Geräte", { $0.withEquipmentProfile(Self.profile([])) }),
            ("Ausdauer sehr niedrig", { $0.refreshing(baselineBands: BaselineBands(
                push: .high, legs: .high, pull: .high, core: .high, cardio: .veryLow), experienceTrack: nil) })
        ]
        var failures: [String] = []
        for kind in [TrainingTypeKind.barbell, .dumbbell, .kettlebell] {
            for days in 2...6 {
                for running in 0...2 {
                    var selections = [PlanGeneratorTypeSelection(
                        kind: kind, daysPerWeek: days, sessionDurationMinutes: 45, experience: .intermediate)]
                    if running > 0 {
                        selections.append(PlanGeneratorTypeSelection(
                            kind: .running, daysPerWeek: running, sessionDurationMinutes: 45, experience: .intermediate))
                    }
                    let input = PlanGeneratorInput(selections: selections, equipmentPreferences: [], usesFixedWeekdays: false)
                    let previous = PlanGenerator.generate(from: input).days
                    XCTAssertEqual(Set(previous.map(\.unitID)).count, previous.count, "jede Einheit hat ihre Kennung")
                    let original: Week = previous.map { (spec: $0.spec, unit: $0.unitID) }

                    for (label, change) in changes {
                        let changed = change(input)
                        let next = PlanGenerator.generate(from: changed).days
                        guard next.count == previous.count else { continue }
                        let later = changes.map { ($0.0, PlanGenerator.generate(from: $0.1(changed)).days) }
                        let configuration = "\(kind) \(days)+\(running) \(label)"
                        assertSameTypes(previous, next, configuration)
                        for (laterLabel, after) in later where after.count == next.count {
                            assertSameTypes(next, after, "\(configuration), dann \(laterLabel)")
                        }
                        for first in previous.indices {
                            for second in previous.indices where second >= first {
                                let locked: Set<Int> = [first, second]
                                let week = recalculated(original, locked: locked, previous: previous, next: next)
                                let context = "\(configuration) gesperrt \(locked.sorted())"
                                if !isWholeWeek(week, of: next) { failures.append("\(context): \(week.map(\.spec.name))") }

                                for (laterLabel, after) in later where after.count == previous.count {
                                    let again = recalculated(week, locked: locked, previous: next, next: after)
                                    if !isWholeWeek(again, of: after) {
                                        failures.append("\(context), dann \(laterLabel): \(again.map(\.spec.name))")
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(failures.count, 0, failures.prefix(5).joined(separator: "\n"))
    }

    private static func profile(_ present: Set<EquipmentItem>) -> UserEquipmentProfile {
        var profile = UserEquipmentProfile()
        for item in EquipmentItem.allCases {
            profile.availability[item] = present.contains(item) ? .available : .unavailable
            if present.contains(item), item.supportsCount { profile.counts[item] = 2 }
        }
        return profile
    }
}
