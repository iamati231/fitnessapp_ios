import Foundation

/// One row in the plate breakdown: weight (kg or lbs) + count per side.
public struct PlateConfig: Equatable, Sendable {
    public let weight: Double
    public let count: Int
    public init(weight: Double, count: Int) {
        self.weight = weight
        self.count = count
    }
}

/// Plate-Calculator with greedy + per-plate inventory cap.
///
/// Mirrors `calcPlates` in Android `CalculatorsScreen.kt`. The greedy is intentional:
/// users want the visually-cleanest stack ("1x25 + 1x15" beats "5x8"), and the cap
/// forces the algorithm into smaller plates when the heavier ones run out.
public enum PlateCalculator {

    // MARK: Constants (mirroring Android)

    public static let availablePlatesKg:  [Double] = [25.0, 20.0, 15.0, 10.0, 5.0, 2.5, 1.25]
    public static let availablePlatesLbs: [Double] = [45.0, 35.0, 25.0, 10.0, 5.0, 2.5, 1.25]

    public static let maxTargetKg:  Double = 500.0
    public static let maxTargetLbs: Double = 1100.0
    public static let maxBarKg:     Double = 30.0
    public static let maxBarLbs:    Double = 65.0

    /// Heavy-Lifter default inventory per side. Equals the hard MAX cap per plate
    /// class so 500 kg (resp. 1100 lbs) total is reachable with the heavy plates.
    public static let defaultInventoryKg: [Double: Int] = [
        25.0: 10, 20.0: 10, 15.0: 1, 10.0: 1, 5.0: 1, 2.5: 1, 1.25: 1
    ]
    public static let defaultInventoryLbs: [Double: Int] = [
        45.0: 10, 35.0: 10, 25.0: 1, 10.0: 1, 5.0: 1, 2.5: 1, 1.25: 1
    ]

    // MARK: Algorithm

    /// Greedy with per-plate cap. Iterates plates heaviest-first; for each plate,
    /// takes `min(needed, cap)`. The leftover spills into smaller plates so the
    /// breakdown stays loadable with the user's actual inventory. If the greedy stack
    /// misses the target and another combination gets closer, that one is returned
    /// (25 + 20 + 20 kg stock, 40 kg per side: 2x20 instead of only the 25).
    ///
    /// `plates` MUST be sorted heaviest-first.
    /// `inventory[plate]` missing -> treated as `Int.max` (unlimited).
    /// Returns an empty array when target <= bar.
    public static func calculate(
        targetKg target: Double,
        barKg bar: Double,
        plates: [Double],
        inventory: [Double: Int]
    ) -> [PlateConfig] {
        let perSide = (target - bar) / 2.0
        guard perSide > 0 else { return [] }

        var remaining = perSide
        var result: [PlateConfig] = []
        for plate in plates {
            if remaining < 0.01 { break }
            let cap = inventory[plate] ?? .max
            if cap <= 0 { continue }
            // Tolerance for values that came through a kg/lbs round trip (49.999999999999986 is 50).
            let needed = Int((remaining + 1e-6) / plate)
            let count = min(needed, cap)
            if count > 0 {
                result.append(PlateConfig(weight: plate, count: count))
                remaining -= Double(count) * plate
            }
        }
        guard remaining >= 0.01 else { return result }
        let closest = closestStack(perSide: perSide, plates: plates, inventory: inventory)
        return load(closest) > load(result) + 0.001 ? closest : result
    }

    private static func load(_ stack: [PlateConfig]) -> Double {
        stack.reduce(0) { $0 + Double($1.count) * $1.weight }
    }

    /// The largest load per side that is still `<= perSide`, using as many heavy plates as that load allows.
    private static func closestStack(perSide: Double, plates: [Double], inventory: [Double: Int]) -> [PlateConfig] {
        let usable = plates.filter { $0 > 0 && (inventory[$0] ?? .max) > 0 }
        // Count in whole multiples of the common plate step (in hundredths), so the sums are exact.
        var sizes = usable.map { Int(($0 * 100).rounded()) }
        let step = sizes.reduce(0, greatestCommonDivisor)
        guard step > 0 else { return [] }
        sizes = sizes.map { $0 / step }
        let goal = Int(perSide * 100 + 1e-4) / step
        let caps = usable.map { inventory[$0] ?? .max }

        // reachable[i][sum]: the plates from index i on can make exactly `sum`.
        var reachable = [[Bool]](repeating: [Bool](repeating: false, count: goal + 1), count: usable.count + 1)
        reachable[usable.count][0] = true
        for index in stride(from: usable.count - 1, through: 0, by: -1) {
            for sum in 0...goal {
                let most = min(caps[index], sum / sizes[index])
                reachable[index][sum] = (0...most).contains { reachable[index + 1][sum - $0 * sizes[index]] }
            }
        }

        guard var rest = (0...goal).last(where: { reachable[0][$0] }) else { return [] }
        var stack: [PlateConfig] = []
        for index in usable.indices {
            let most = min(caps[index], rest / sizes[index])
            let count = (0...most).reversed().first { reachable[index + 1][rest - $0 * sizes[index]] } ?? 0
            if count > 0 { stack.append(PlateConfig(weight: usable[index], count: count)) }
            rest -= count * sizes[index]
        }
        return stack
    }

    private static func greatestCommonDivisor(_ a: Int, _ b: Int) -> Int {
        b == 0 ? a : greatestCommonDivisor(b, a % b)
    }

    // MARK: Convenience

    public enum Unit: String, Sendable {
        case kg, lbs

        public var availablePlates: [Double] {
            self == .kg ? PlateCalculator.availablePlatesKg : PlateCalculator.availablePlatesLbs
        }
        public var defaultInventory: [Double: Int] {
            self == .kg ? PlateCalculator.defaultInventoryKg : PlateCalculator.defaultInventoryLbs
        }
        public var maxTarget: Double {
            self == .kg ? PlateCalculator.maxTargetKg : PlateCalculator.maxTargetLbs
        }
        public var maxBar: Double {
            self == .kg ? PlateCalculator.maxBarKg : PlateCalculator.maxBarLbs
        }
        /// Standard-Olympiastange dieser Einheit: 20 kg bzw. 45 lbs - NICHT 20 kg umgerechnet (44,09 lbs): damit
        /// waere jedes uebliche lbs-Ziel (135, 185, 225 ...) "nicht exakt erreichbar".
        public var defaultBar: Double { self == .kg ? 20 : 45 }
    }

    /// Convenience overload using a unit (auto-picks plate set + default inventory).
    public static func calculate(
        target: Double,
        bar: Double,
        unit: Unit,
        inventory: [Double: Int]? = nil
    ) -> [PlateConfig] {
        calculate(
            targetKg: target,
            barKg: bar,
            plates: unit.availablePlates,
            inventory: inventory ?? unit.defaultInventory
        )
    }
}
