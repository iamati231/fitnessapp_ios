import XCTest

/// Review UI1-02: Koerpergewicht, Zielgewicht und Wochen-Differenz auf dem Dashboard werden gerundet, nicht
/// abgeschnitten. Eingetippte 151 lbs liegen als 68,49 kg im Speicher und erschienen sonst als "150,9".
final class DashboardWeightRoundingTests: XCTestCase {

    func testDashboardRoundsBodyWeights() throws {
        let source = try UISourceScan.code(of: "DashboardView.swift")

        for value in ["dashboardWeightUnit.fromKg(latest.weightKg)", "goalDisplay", "point.weight", "abs(delta)"] {
            XCTAssertTrue(source.contains("\(value).rounded(toDecimals: 1).formattedOneDecimal"), value)
        }
    }
}
