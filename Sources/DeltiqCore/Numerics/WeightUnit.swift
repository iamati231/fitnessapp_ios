import Foundation

/// Display-only kg<->lbs conversion backing the `weight_unit` app setting
/// (`@AppStorage("weight_unit")`, values `"kg"`/`"lbs"`).
///
/// Storage stays kg everywhere (`*Kg`-named properties, `ExerciseLog.weight`)
/// - this converts ONLY for presenting or parsing a value in the user's
/// chosen display unit, never for persisting a non-kg number. Replaces the
/// previously duplicated `kg / 0.453592` call sites in `ExerciseDetailView`,
/// `ExerciseCard` and `SettingsView`.
public enum WeightUnit: String, Sendable {
    case kg, lbs

    /// Same constant every existing conversion already used.
    static let kgPerLb = 0.453592
    static let cmPerInch = 2.54

    public init(rawSetting: String) {
        self = rawSetting == "lbs" ? .lbs : .kg
    }

    /// Canonical kg value -> this unit, for display.
    public func fromKg(_ kg: Double) -> Double {
        self == .kg ? kg : kg / Self.kgPerLb
    }

    /// A value entered in this unit -> canonical kg, for storage.
    public func toKg(_ value: Double) -> Double {
        self == .kg ? value : value * Self.kgPerLb
    }

    /// What an editable weight field shows for a stored kg value. Typed entries keep up to two decimals; a converted
    /// plan value (60 kg is 132.2773... lbs) is shown with one.
    public func fromKgForInput(_ kg: Double) -> Double {
        let value = fromKg(kg)
        let typed = value.rounded(toDecimals: 2)
        return abs(value - typed) < 1e-6 ? typed : value.rounded(toDecimals: 1)
    }

    /// A stored kg value for a read-only display in this unit: kilograms as stored, converted values like the input
    /// fields show them (61.23497 kg reads as 135 lbs).
    public func fromKgForDisplay(_ kg: Double) -> Double {
        self == .kg ? kg : fromKgForInput(kg)
    }

    /// The kg value an edited field stores. A write-back of the shown text keeps the stored value, so showing 132.3 lbs
    /// does not turn 60 kg into 60.01.
    public func toKgFromInput(_ value: Double, keeping current: Double?) -> Double {
        if let current, value == fromKgForInput(current) { return current }
        return toKg(value)
    }

    /// Canonical cm value -> this unit, for display.
    public func fromCm(_ cm: Double) -> Double {
        self == .kg ? cm : cm / Self.cmPerInch
    }

    /// A value entered in this unit -> canonical cm, for storage.
    public func toCm(_ value: Double) -> Double {
        self == .kg ? value : value * Self.cmPerInch
    }

    public var heightLabel: String { self == .kg ? "cm" : "in" }
    public var weightLabel: String { self == .kg ? "kg" : "lbs" }
}
