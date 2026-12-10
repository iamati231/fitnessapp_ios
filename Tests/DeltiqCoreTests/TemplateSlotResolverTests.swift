import XCTest
@testable import DeltiqCore

/// Task 1 (equipment vielfalt): bounded three-state slot resolver. Only the
/// curated default and the pre-authorized `reviewedAlternatives` are ever
/// considered; `.unknown` is never a win.
final class TemplateSlotResolverTests: XCTestCase {

    private func slot(_ defaultName: String, alternatives: [String] = []) -> TemplateSlot {
        TemplateSlot(defaultExerciseName: defaultName, reviewedAlternatives: alternatives,
                     sets: 3, repsMin: 8, repsMax: 12, restSeconds: 90)
    }

    /// Barbell, flat bench, two dumbbells, machine and cable station, all confirmed.
    private var fullProfile: UserEquipmentProfile {
        UserEquipmentProfile(
            availability: [.barbell: .available, .flatBench: .available, .dumbbell: .available,
                           .machineStation: .available, .cableStation: .available],
            counts: [.dumbbell: 2]
        )
    }

    func testResolveKeepsDefaultExerciseWhenEquipmentAvailable() {
        // Alternative would also work, but quality-first: default is tried first and wins.
        let result = TemplateSlotResolver.resolve(
            slot: slot("Bench Press", alternatives: ["Dumbbell Bench Press"]), against: fullProfile)
        guard case let .default(spec) = result else {
            return XCTFail("Default ist erfuellt, muss .default liefern, ist: \(result)")
        }
        XCTAssertEqual(spec.name, "Bench Press")
        XCTAssertEqual(spec.sets, 3)
        XCTAssertEqual(spec.repsMin, 8)
        XCTAssertEqual(spec.repsMax, 12)
        XCTAssertEqual(spec.restSeconds, 90)
    }

    func testResolveUsesFirstSatisfiedAlternativeWhenDefaultEquipmentMissing() {
        var profile = fullProfile
        profile.availability[.barbell] = .unavailable
        // Both alternatives are satisfied; the first in priority order must win.
        let result = TemplateSlotResolver.resolve(
            slot: slot("Bench Press", alternatives: ["Dumbbell Bench Press", "Machine Chest Press"]),
            against: profile)
        guard case let .alternative(spec, usedName) = result else {
            return XCTFail("Default unerfuellt, erste erfuellte Alternative erwartet, ist: \(result)")
        }
        XCTAssertEqual(usedName, "Dumbbell Bench Press")
        XCTAssertEqual(spec.name, "Dumbbell Bench Press")
    }

    func testResolveIsDeterministicAcrossRepeatedCalls() {
        var profile = fullProfile
        profile.availability[.barbell] = .unavailable
        let s = slot("Bench Press", alternatives: ["Dumbbell Bench Press", "Machine Chest Press"])
        let first = TemplateSlotResolver.resolve(slot: s, against: profile)
        for _ in 0..<5 {
            XCTAssertEqual(TemplateSlotResolver.resolve(slot: s, against: profile), first)
        }
    }

    func testResolveReturnsUnresolvedNeverSilentFallbackWhenNothingSatisfiable() {
        var profile = UserEquipmentProfile()
        profile.availability[.barbell] = .unavailable
        profile.availability[.dumbbell] = .unavailable
        let result = TemplateSlotResolver.resolve(
            slot: slot("Bench Press", alternatives: ["Dumbbell Bench Press"]), against: profile)
        guard case .unresolved(.missing(_)) = result else {
            return XCTFail("Nichts erfuellbar muss .unresolved(.missing) liefern, ist: \(result)")
        }
    }

    func testResolveReturnsUncertainWhenDefaultMissingButAlternativeUnknown() {
        // Default is definitively unmet (barbell unavailable); the alternative's kettlebell is
        // still .unknown, so it is not ruled out -> .uncertain, never .missing (OR semantics).
        var profile = UserEquipmentProfile()
        profile.availability[.barbell] = .unavailable
        let result = TemplateSlotResolver.resolve(
            slot: slot("Bench Press", alternatives: ["Kettlebell Swing"]), against: profile)
        guard case .unresolved(.uncertain(_)) = result else {
            return XCTFail("Default unmet + Alternative unknown muss .uncertain liefern, ist: \(result)")
        }
    }

    func testResolveTreatsUnknownAsNotSatisfiedNeverAsAWin() {
        // gymDefault leaves kettlebell .unknown: both candidates are .unknown, not .satisfied.
        let result = TemplateSlotResolver.resolve(
            slot: slot("Kettlebell Swing", alternatives: ["Turkish Get-Up"]),
            against: UserEquipmentProfile.gymDefault)
        guard case .unresolved(.uncertain(_)) = result else {
            return XCTFail(".unknown darf nie gewinnen, muss .unresolved(.uncertain) liefern, ist: \(result)")
        }
    }

    func testResolveNeverConsidersExerciseOutsideDefaultAndReviewedAlternatives() {
        // "Machine Chest Press" is satisfied by this profile but NOT listed in the slot.
        var profile = UserEquipmentProfile()
        profile.availability[.barbell] = .unavailable
        profile.availability[.dumbbell] = .unavailable
        profile.availability[.flatBench] = .available
        profile.availability[.machineStation] = .available
        let result = TemplateSlotResolver.resolve(
            slot: slot("Bench Press", alternatives: ["Dumbbell Bench Press"]), against: profile)
        guard case .unresolved = result else {
            return XCTFail("Nur Default und reviewedAlternatives duerfen gewinnen, ist: \(result)")
        }
    }

    // MARK: - P1-Review (Issue #314): deaktivierte Uebungen duerfen nie gewinnen

    /// "Smith Machine Leg Press" ist im Katalog als vorbereitet markiert
    /// (isDeactivated, Review-Nachbesserung Issue #314: "Leg Press" selbst
    /// wurde reaktiviert), ihre equipmentRequirement (.smithMachine) ist hier
    /// aber erfuellt. Vor diesem Fix haette der Resolver sie trotzdem als
    /// `.default` gewaehlt.
    func testResolveNeverPicksADeactivatedDefaultEvenWhenItsEquipmentIsSatisfied() {
        var profile = fullProfile
        profile.availability[.smithMachine] = .available
        let result = TemplateSlotResolver.resolve(slot: slot("Smith Machine Leg Press"), against: profile)
        guard case .unresolved = result else {
            return XCTFail("\"Smith Machine Leg Press\" ist deaktiviert -- darf nie gewinnen, auch bei erfuelltem Equipment, ist: \(result)")
        }
    }

    func testResolveSkipsADeactivatedDefaultAndUsesTheNextSatisfiedAlternative() {
        var profile = fullProfile
        profile.availability[.smithMachine] = .available
        let result = TemplateSlotResolver.resolve(
            slot: slot("Smith Machine Leg Press", alternatives: ["Dumbbell Bench Press"]), against: profile)
        guard case let .alternative(spec, usedName) = result else {
            return XCTFail("deaktivierter Default muss uebersprungen werden, erste erfuellte Alternative erwartet, ist: \(result)")
        }
        XCTAssertEqual(usedName, "Dumbbell Bench Press")
        XCTAssertEqual(spec.name, "Dumbbell Bench Press")
    }
}
