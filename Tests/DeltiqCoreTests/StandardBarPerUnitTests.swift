import XCTest
@testable import DeltiqCore

/// Das Plaettchen-Popover im Training rechnete die Voreinstellung der Standardstange (20 kg, `pref_bar_weight_kg`) im
/// lbs-Modus zu 44,09 lbs um. Damit war KEIN uebliches lbs-Ziel exakt ladbar: 135 lbs zeigten "1 x 45 pro Seite" und die
/// orange Warnung "134,09 lbs, 0,91 daneben". `PlateCalculatorView` und die Aufwaermrampe nehmen die 45-lbs-Stange.
final class StandardBarPerUnitTests: XCTestCase {

    private func loaded(target: Double, bar: Double, unit: PlateCalculator.Unit) -> Double {
        let plates = PlateCalculator.calculate(target: target, bar: bar, unit: unit)
        return bar + 2 * plates.reduce(0.0) { $0 + Double($1.count) * $1.weight }
    }

    func testTheStandardBarOfEachUnit() {
        XCTAssertEqual(PlateCalculator.Unit.kg.defaultBar, 20)
        XCTAssertEqual(PlateCalculator.Unit.lbs.defaultBar, 45)
        XCTAssertEqual(PlateCalculator.Unit.kg.defaultBar, WarmupRampCalculator.defaultBarKg, "die kg-Voreinstellung der Einstellung")
    }

    func testCommonLbsTargetsAreExactlyLoadableOnTheStandardBar() {
        for target in [95.0, 135, 185, 225, 315] {
            XCTAssertEqual(loaded(target: target, bar: PlateCalculator.Unit.lbs.defaultBar, unit: .lbs), target, accuracy: 0.001, "\(target) lbs")
        }
    }

    /// Gegenprobe: so rechnete das Popover vorher - 135 lbs wurden zu 134,09.
    func testTwentyKgConvertedToLbsMissesTheCommonTargets() {
        let converted = WeightUnit.lbs.fromKg(PlateCalculator.Unit.kg.defaultBar)
        XCTAssertEqual(converted, 44.09, accuracy: 0.01)
        XCTAssertGreaterThan(abs(loaded(target: 135, bar: converted, unit: .lbs) - 135), 0.5)
    }

    /// Quelltext-Scan (die UI-Tests laufen im CI nicht): das Popover nimmt fuer die Voreinstellung die Stange der Einheit;
    /// ein eigener Wert und SZ-/Trap-Stange bleiben umgerechnet.
    func testThePopoverUsesTheUnitsStandardBarForTheDefaultPreference() throws {
        let setRow = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/DeltiqUI/Workout/SetRow.swift"),
            encoding: .utf8
        )
        XCTAssertEqual(
            setRow.components(separatedBy: "if barType == .standard, barWeight == WarmupRampCalculator.defaultBarKg { return unit.defaultBar }").count - 1, 1
        )
        XCTAssertTrue(setRow.contains("return displayUnit.fromKg(effectiveBarWeight)"), "eigener Wert und SZ-/Trap-Stange bleiben umgerechnet")
    }
}
