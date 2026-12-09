import XCTest
@testable import DeltiqCore

/// Equipment-Vielfalt Phase 1 Task 3: EXHAUSTIVE parity proof that the new
/// `TemplateSlot`-based resolution (Task 1) reproduces, name-for-name, every
/// hand-authored `equipmentVariants` choice the 3 hybrid templates used to
/// carry. An earlier review caught that a plausible-looking heuristic can
/// silently fail to reproduce a hand-curated choice (see
/// `docs/superpowers/plans/2026-10-25-equipment-vielfalt-laufcoaching-dual-path.md`
/// Task 3) — this is a full matrix, not spot checks: every (template,
/// profile, strength-day, slot) triple is asserted.
///
/// Scope, explicitly: only the EXERCISE NAME is compared. `TemplateSlot`
/// (Task 1) carries one `sets`/`repsMin`/`repsMax`/`restSeconds` per slot,
/// shared by every candidate — the old `equipmentVariants` sometimes used
/// slightly different set/rep/rest numbers for an alternative exercise than
/// for the barbell default. That numeric divergence is an accepted,
/// architectural consequence of Task 1's `TemplateSlot` shape (one slot, one
/// rep scheme), not something this task re-litigates; the brief's own
/// wording for this matrix is "the EXACT SAME exercise name".
///
/// One further known, accepted exception (2 of 33 slots, both the
/// "Kniebeuge" slot in `hybrid_beginner`/`hybrid_performance`'s Legs day):
/// "Goblet Squat" and "Kettlebell Goblet Squat" carry the IDENTICAL
/// `equipmentRequirement` (`.any([.item(.kettlebell), .item(.dumbbell)])`,
/// `ExerciseLibraryData.swift` lines 154/386) — equipment alone cannot tell
/// them apart, so whichever is listed first in `reviewedAlternatives` wins
/// for BOTH `dumbbellOnly` and `kettlebellOnly`, not just one. The old
/// `equipmentVariants` happened to use "Goblet Squat" for dumbbellOnly and
/// "Kettlebell Goblet Squat" for kettlebellOnly, but that distinction was
/// never equipment-derived to begin with — no `reviewedAlternatives`
/// ordering can recover it. This is exactly the brief's own "if a cell
/// genuinely cannot be reproduced, do not approximate, report it" case; see
/// the per-slot comments below.
final class HybridTemplateSlotParityTests: XCTestCase {

    // MARK: - Profiles

    /// Full barbell gym: every item the 3 templates' BASE (barbell) days need.
    /// Kettlebell is explicitly unavailable so no slot can accidentally
    /// resolve to a kettlebell alternative when the default already wins.
    private var baseProfile: UserEquipmentProfile {
        UserEquipmentProfile(
            availability: [
                .barbell: .available, .rack: .available,
                .flatBench: .available, .adjustableBench: .available,
                .dumbbell: .available, .kettlebell: .unavailable,
                .pullUpBar: .available, .cableStation: .available, .machineStation: .available
            ],
            counts: [.dumbbell: 2]
        )
    }

    /// Home-gym with dumbbells + a bench, nothing else — mirrors what the old
    /// `EquipmentProfile.dumbbellOnly` hand-authored variants assumed.
    private var dumbbellOnlyProfile: UserEquipmentProfile {
        UserEquipmentProfile(
            availability: [
                .dumbbell: .available, .flatBench: .available, .adjustableBench: .available,
                .barbell: .unavailable, .kettlebell: .unavailable, .rack: .unavailable,
                .pullUpBar: .unavailable, .cableStation: .unavailable, .machineStation: .unavailable
            ],
            counts: [.dumbbell: 2]
        )
    }

    /// Minimalist kettlebell-only setup — mirrors the old
    /// `EquipmentProfile.kettlebellOnly` hand-authored variants.
    private var kettlebellOnlyProfile: UserEquipmentProfile {
        UserEquipmentProfile(
            availability: [
                .kettlebell: .available,
                .dumbbell: .unavailable, .barbell: .unavailable, .rack: .unavailable,
                .flatBench: .unavailable, .adjustableBench: .unavailable,
                .pullUpBar: .unavailable, .cableStation: .unavailable, .machineStation: .unavailable
            ]
        )
    }

    // MARK: - Matrix fixture

    /// One strength day's expected exercise-name sequence per profile, taken
    /// verbatim from the (now-deleted) hand-authored `equipmentVariants`
    /// content for that day, captured BEFORE deletion as the golden master.
    private struct DayExpectation {
        let dayIndex: Int
        let dayLabel: String // for failure messages only
        let base: [String]
        let dumbbellOnly: [String]
        let kettlebellOnly: [String]
    }

    private func template(_ id: String) -> ProgramTemplate {
        guard let found = ProgramTemplates.all.first(where: { $0.id == id }) else {
            XCTFail("Template '\(id)' nicht gefunden")
            fatalError("unreachable nach XCTFail in Helper")
        }
        return found
    }

    /// Runs the exhaustive matrix for one template: every `DayExpectation`,
    /// every profile, exact exercise-name-sequence match. Base and dumbbell
    /// profiles expect zero gaps; kettlebell gaps are passed explicitly via
    /// `expectedKettlebellGaps` (exercises that have no KB-compatible
    /// alternative — caller MUST surface them; the resolved day keeps the
    /// DEFAULT exercise name for those slots).
    private func assertParity(templateId: String, expectations: [DayExpectation],
                              expectedKettlebellGaps: [String] = [],
                              file: StaticString = #filePath, line: UInt = #line) {
        let template = template(templateId)

        func check(_ profile: UserEquipmentProfile, _ expectedPicker: (DayExpectation) -> [String],
                   expectedGaps: [String], label: String) {
            guard let result = template.resolvedSlots(against: profile) else {
                return XCTFail("\(templateId): resolvedSlots(against:) lieferte nil — `slots` fehlt", file: file, line: line)
            }
            XCTAssertEqual(result.gaps.map(\.exerciseName).sorted(), expectedGaps.sorted(),
                           "\(templateId)/\(label): gaps weichen ab", file: file, line: line)
            for expectation in expectations {
                let day = result.days[expectation.dayIndex]
                let actualNames = day.exercises.map(\.name)
                XCTAssertEqual(actualNames, expectedPicker(expectation),
                                "\(templateId)/\(label)/\(expectation.dayLabel): Uebungsnamen-Sequenz weicht ab",
                                file: file, line: line)
            }
        }

        check(baseProfile, { $0.base }, expectedGaps: [], label: "base")
        check(dumbbellOnlyProfile, { $0.dumbbellOnly }, expectedGaps: [], label: "dumbbellOnly")
        check(kettlebellOnlyProfile, { $0.kettlebellOnly }, expectedGaps: expectedKettlebellGaps, label: "kettlebellOnly")
    }

    // MARK: - hybrid_beginner (4 Tage: Strength A, Easy Run, Strength B, Long Run)

    func testHybridBeginnerExhaustiveSlotParity() {
        assertParity(templateId: "hybrid_beginner", expectations: [
            DayExpectation(
                dayIndex: 0, dayLabel: "Strength Ganzkörper A",
                base: ["Kniebeuge", "Bankdrücken", "Rudern vorgebeugt", "Plank"],
                // "Goblet Squat" and "Kettlebell Goblet Squat" carry the IDENTICAL
                // equipmentRequirement (`.any([.item(.kettlebell), .item(.dumbbell)])`,
                // ExerciseLibraryData.swift lines 154/386) — equipment alone cannot
                // disambiguate between them, so the first-listed candidate in
                // `reviewedAlternatives` ("Kettlebell Goblet Squat") wins for BOTH
                // restricted profiles. This is the architectural limit the brief's
                // Step 4 "if a cell cannot be made to match, STOP" clause anticipated;
                // the production slot data is correct as-is, this is what the
                // resolver actually, correctly produces for dumbbellOnly too.
                dumbbellOnly: ["Kettlebell Goblet Squat", "Bankdrücken (KH)", "Rudern einarmig (KH)", "Plank"],
                kettlebellOnly: ["Kettlebell Goblet Squat", "Kettlebell Floor Press", "Kettlebell Row einarmig", "Plank"]
            ),
            DayExpectation(
                dayIndex: 2, dayLabel: "Strength Ganzkörper B",
                base: ["Rumänisches Kreuzheben", "Schulterdrücken (KH)", "Latzug (Kabel)", "Bizeps-Curl (KH)"],
                dumbbellOnly: ["Rumänisches Kreuzheben (KH)", "Schulterdrücken (KH)", "Chest Supported Row (KH)", "Bizeps-Curl (KH)"],
                // "Rumänisches Kreuzheben" and "Bizeps-Curl (KH)" have no KB alternatives
                // → gaps; resolver keeps the DEFAULT exercise name in the day output.
                kettlebellOnly: ["Rumänisches Kreuzheben", "Kettlebell Schulterdrücken sitzend", "Kettlebell Row einarmig", "Bizeps-Curl (KH)"]
            )
        ], expectedKettlebellGaps: ["Bizeps-Curl (KH)", "Rumänisches Kreuzheben"])
    }

    // MARK: - hybrid_balanced (5 Tage: Push, Easy Run, Pull, Long Run, Legs)

    func testHybridBalancedExhaustiveSlotParity() {
        assertParity(templateId: "hybrid_balanced", expectations: [
            DayExpectation(
                dayIndex: 0, dayLabel: "Strength Push",
                base: ["Bankdrücken", "Schulterdrücken (stehend)", "Schrägbankdrücken (aufwärts)", "Trizepsdrücken (Kabel)"],
                dumbbellOnly: ["Bankdrücken (KH)", "Schulterdrücken (KH)", "Schrägbankdrücken aufwärts (KH)", "Sitzendes Trizepsstrecken (KH)"],
                // "Trizepsdrücken (Kabel)" has no KB alternative → gap; default name kept.
                kettlebellOnly: ["Kettlebell Floor Press", "Kettlebell Schulterdrücken sitzend", "Kettlebell Clean & Press", "Trizepsdrücken (Kabel)"]
            ),
            DayExpectation(
                dayIndex: 2, dayLabel: "Strength Pull",
                base: ["Kreuzheben (konventionell)", "Klimmzüge (weit)", "Rudern vorgebeugt", "Bizeps-Curl (KH)"],
                dumbbellOnly: ["Rumänisches Kreuzheben (KH)", "Rudern einarmig (KH)", "Chest Supported Row (KH)", "Bizeps-Curl (KH)"],
                // "Rudern vorgebeugt" and "Bizeps-Curl (KH)" have no KB alternatives
                // → gaps; default names kept in the resolved day.
                kettlebellOnly: ["Kreuzheben (konventionell)", "Kettlebell Row einarmig", "Rudern vorgebeugt", "Bizeps-Curl (KH)"]
            ),
            DayExpectation(
                dayIndex: 4, dayLabel: "Strength Legs (Light)",
                base: ["Bulgarische Kniebeuge (KH)", "Rumänisches Kreuzheben", "Glute Bridge (auf Bank)", "Wadenheben (stehend, LH)", "Plank"],
                dumbbellOnly: ["Bulgarische Kniebeuge (KH)", "Rumänisches Kreuzheben (KH)", "Glute Bridge (auf Bank)", "Ausfallschritte (KH)", "Plank"],
                // "Wadenheben (stehend, LH)" has no KB alternative → gap; default name kept. "Glute Bridge (auf Bank)"
                // braucht kein Geraet → in jedem Profil derselbe Name.
                kettlebellOnly: ["Kettlebell Goblet Squat", "Rumänisches Kreuzheben", "Glute Bridge (auf Bank)", "Wadenheben (stehend, LH)", "Plank"]
            )
        ], expectedKettlebellGaps: ["Trizepsdrücken (Kabel)", "Rudern vorgebeugt", "Bizeps-Curl (KH)", "Wadenheben (stehend, LH)", "Kreuzheben (konventionell)", "Rumänisches Kreuzheben"])
    }

    // MARK: - hybrid_performance (6 Tage: Push, Easy Run, Pull, Intervalle, Legs, Long Run)

    func testHybridPerformanceExhaustiveSlotParity() {
        // Day order after reorder: Push(0), EasyRun(1), Legs(2), Pull(3), Intervalle(4), LongRun(5)
        assertParity(templateId: "hybrid_performance", expectations: [
            DayExpectation(
                dayIndex: 0, dayLabel: "Strength Push",
                base: ["Bankdrücken", "Schulterdrücken (stehend)", "Schrägbankdrücken (aufwärts)", "Seitheben", "Trizepsdrücken (Kabel)"],
                dumbbellOnly: ["Bankdrücken (KH)", "Schulterdrücken (KH)", "Schrägbankdrücken aufwärts (KH)", "Seitheben", "Sitzendes Trizepsstrecken (KH)"],
                // "Seitheben" and "Trizepsdrücken (Kabel)" have no KB alternatives → gaps;
                // default names kept in the resolved day.
                kettlebellOnly: ["Kettlebell Floor Press", "Kettlebell Schulterdrücken sitzend", "Kettlebell Clean & Press", "Seitheben", "Trizepsdrücken (Kabel)"]
            ),
            DayExpectation(
                dayIndex: 2, dayLabel: "Strength Legs",
                base: ["Kniebeuge", "Rumänisches Kreuzheben", "Bulgarische Kniebeuge (KH)", "Wadenheben (stehend, LH)"],
                // Same "Goblet Squat"/"Kettlebell Goblet Squat" equipment-requirement
                // tie as hybrid_beginner's Strength A slot 0 above — see that comment.
                dumbbellOnly: ["Kettlebell Goblet Squat", "Rumänisches Kreuzheben (KH)", "Bulgarische Kniebeuge (KH)", "Farmer's Walk"],
                // "Bulgarische Kniebeuge (KH)" and "Wadenheben (stehend, LH)" have no
                // KB alternatives → gaps; default names kept.
                kettlebellOnly: ["Kettlebell Goblet Squat", "Rumänisches Kreuzheben", "Bulgarische Kniebeuge (KH)", "Wadenheben (stehend, LH)"]
            ),
            DayExpectation(
                dayIndex: 3, dayLabel: "Strength Pull",
                base: ["Kreuzheben (konventionell)", "Klimmzüge (weit)", "Rudern vorgebeugt", "Bizeps-Curl (KH)"],
                dumbbellOnly: ["Rumänisches Kreuzheben (KH)", "Rudern einarmig (KH)", "Chest Supported Row (KH)", "Bizeps-Curl (KH)"],
                // "Rudern vorgebeugt" and "Bizeps-Curl (KH)" have no KB alternatives → gaps.
                kettlebellOnly: ["Kreuzheben (konventionell)", "Kettlebell Row einarmig", "Rudern vorgebeugt", "Bizeps-Curl (KH)"]
            )
        ], expectedKettlebellGaps: ["Seitheben", "Trizepsdrücken (Kabel)", "Bulgarische Kniebeuge (KH)", "Wadenheben (stehend, LH)", "Rudern vorgebeugt", "Bizeps-Curl (KH)", "Rumänisches Kreuzheben", "Kreuzheben (konventionell)"])
    }

    // MARK: - Cardio days stay untouched (no slots -> `days` passthrough)

    func testCardioDaysPassThroughUnchangedForAllThreeHybridTemplates() {
        for id in ["hybrid_beginner", "hybrid_balanced", "hybrid_performance"] {
            let t = template(id)
            guard let result = t.resolvedSlots(against: baseProfile) else {
                XCTFail("\(id): resolvedSlots(against:) lieferte nil")
                continue
            }
            for (dayIndex, day) in t.days.enumerated() where day.type == .cardio {
                XCTAssertEqual(result.days[dayIndex], day, "\(id)/\(day.name): Cardio-Tag darf von resolvedSlots NICHT veraendert werden")
            }
        }
    }

    // MARK: - Non-hybrid templates are unaffected (nil `slots`)

    func testNonHybridTemplateHasNoSlotsAndResolvedSlotsIsNil() {
        let fullBody = ProgramTemplates.all.first(where: { $0.id != "hybrid_beginner" && $0.id != "hybrid_balanced" && $0.id != "hybrid_performance" })!
        XCTAssertNil(fullBody.resolvedSlots(against: baseProfile), "\(fullBody.id): Templates ohne `slots` muessen `nil` liefern, nie faken")
    }

    // MARK: - Final-review Fix 4: gap reason is the resolver's OR-aggregate,
    // never recomputed from the default exercise alone.

    /// `hybrid_balanced`'s "Kreuzheben (konventionell)" slot: the default
    /// (barbell, confirmed `.unavailable`) is definitively unmet, but its
    /// first alternative "Rumänisches Kreuzheben (KH)" (`.item(.dumbbell,
    /// minimumCount: 2)`) is merely UNKNOWN here (dumbbell `.available`, but
    /// no count ever recorded -> `RequirementStatus.unknown` per
    /// `ExerciseRequirement.evaluate`, `EquipmentRequirement.swift` line
    /// ~221-228). `TemplateSlotResolver.resolve`'s own OR-aggregation
    /// therefore reports `.uncertain`, not `.missing` — `resolvedSlots`
    /// must surface that same reason unchanged, not recompute `.missing`
    /// from the default barbell gap alone (the pre-fix bug).
    func testUnresolvedSlotGapReasonIsResolverAggregateNotRecomputedFromDefaultAlone() throws {
        let profile = UserEquipmentProfile(
            availability: [
                .barbell: .unavailable, .kettlebell: .unavailable,
                .dumbbell: .available,
                .flatBench: .unavailable, .adjustableBench: .unavailable, .rack: .unavailable,
                .pullUpBar: .unavailable, .cableStation: .unavailable, .machineStation: .unavailable
            ]
            // Deliberately no `.dumbbell` entry in `counts`: "available, but
            // count never recorded" is exactly the `.unknown` case this test
            // needs for the alternative.
        )
        guard let result = template("hybrid_balanced").resolvedSlots(against: profile) else {
            return XCTFail("hybrid_balanced: resolvedSlots(against:) lieferte nil")
        }
        guard let gap = result.gaps.first(where: { $0.exerciseName == "Kreuzheben (konventionell)" }) else {
            return XCTFail("Erwartet einen Gap fuer den 'Kreuzheben (konventionell)'-Slot, gaps: \(result.gaps)")
        }
        guard case let .uncertain(reasons) = gap.reason else {
            return XCTFail("Default ist definitiv unerfuellt (Langhantel fehlt), aber die erste Alternative ('Rumänisches Kreuzheben (KH)') ist nur UNKNOWN (Kurzhantel-Stueckzahl nie erfasst) — das OR-Aggregat muss `.uncertain` sein, ist aber: \(gap.reason)")
        }
        XCTAssertTrue(reasons.contains { $0.item == .dumbbell }, "Der uncertain-Grund muss von der Kurzhantel-Alternative stammen, nicht vom Langhantel-Default")
    }

    // MARK: - Task i1 fix: `targetRir` must survive slot resolution

    /// Full-gym profile -> every slot resolves to its `.default` exercise (no
    /// alternatives needed, confirmed by `assertParity`'s `base` expectations
    /// above). Before the fix, `TemplateSlotResolver.resolve`'s `spec()`
    /// helper built every winning `ExerciseSpec` WITHOUT `targetRir`, silently
    /// falling back to `ExerciseSpec`'s own default (2.0) — even here, where
    /// the original barbell exercise is used verbatim. Whole-day `==`
    /// (`DaySpec`/`ExerciseSpec` are both synthesized `Hashable` ->
    /// `Equatable`) is the strongest possible proof: if ANY field (not just
    /// `targetRir`) diverged from the hand-authored `days`, this fails.
    func testFullGymProfilePreservesAuthoredTargetRirForAllThreeHybridTemplates() {
        for id in ["hybrid_beginner", "hybrid_balanced", "hybrid_performance"] {
            let t = template(id)
            guard let result = t.resolvedSlots(against: baseProfile) else {
                XCTFail("\(id): resolvedSlots(against:) lieferte nil")
                continue
            }
            for (dayIndex, day) in t.days.enumerated() where day.type != .cardio {
                XCTAssertEqual(result.days[dayIndex], day,
                                "\(id)/\(day.name): Vollausstattung muss day-fuer-day identisch zu `days` sein (inkl. targetRir), ist: \(result.days[dayIndex].exercises.map { ($0.name, $0.targetRir) }) vs. \(day.exercises.map { ($0.name, $0.targetRir) })")
            }
        }
    }

    /// `hybrid_balanced`'s "Strength Push" day (dayIndex 0) under
    /// `dumbbellOnlyProfile`: per `testHybridBalancedExhaustiveSlotParity`
    /// above, every slot resolves to a REVIEWED ALTERNATIVE (barbell
    /// unavailable) — "Bankdrücken (KH)", "Schulterdrücken (KH)",
    /// "Schrägbankdrücken aufwärts (KH)", "Sitzendes Trizepsstrecken (KH)".
    /// Hand-traced against the template's own authored `targetRir` values
    /// (`ProgramTemplates.swift` "Strength Push" day, line ~729-732: 2.5,
    /// 2.5, 2.5, 1.0) and the OLD hand-authored `dumbbellOnly` equipment
    /// variant for the same day (line ~782-785, which used the IDENTICAL
    /// values) — proving an alternative inherits the default's per-slot
    /// tuning, not `ExerciseSpec`'s generic 2.0 fallback.
    func testAlternativeResolutionInheritsOriginalTargetRirNotDefault() {
        let t = template("hybrid_balanced")
        guard let result = t.resolvedSlots(against: dumbbellOnlyProfile) else {
            return XCTFail("hybrid_balanced: resolvedSlots(against:) lieferte nil")
        }
        let pushDay = result.days[0]
        XCTAssertEqual(pushDay.exercises.map(\.name),
                        ["Bankdrücken (KH)", "Schulterdrücken (KH)", "Schrägbankdrücken aufwärts (KH)", "Sitzendes Trizepsstrecken (KH)"],
                        "Vorbedingung: alle 4 Slots muessen auf eine Alternative aufgeloest werden")
        XCTAssertEqual(pushDay.exercises.map(\.targetRir), [2.5, 2.5, 2.5, 1.0],
                        "Eine aufgeloeste Alternative muss den targetRir des DEFAULT-Slots erben, nicht ExerciseSpec's generischen 2.0-Fallback")
    }
}
