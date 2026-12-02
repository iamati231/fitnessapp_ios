import Foundation

/// Audit-Fund (2026-12-01): `OneRMForecaster.projectOneRM` and
/// `BodyCalculations.projectWeightTrend` were two copies of the same
/// least-squares trend projection that had already drifted apart — only the
/// 1RM version clamped the regression slope before projecting, so a short,
/// steep weigh-in streak in `projectWeightTrend` could extrapolate an
/// implausible trend that still happened to clear its final sanity range.
/// Shared here so both get the same slope cap; the guards that legitimately
/// differ per domain (minimum data spread, max plausible slope, plausible
/// output range) stay as parameters/call-site logic.
enum LinearTrendProjector {

    private static let secondsPerWeek: Double = 7 * 24 * 3600

    /// Least-squares projection `weeksAhead` out from `points` (must already be
    /// sorted ascending by date and windowed to the desired sample count by the
    /// caller). `nil` when: fewer than 3 points, date span under `minSpanWeeks`,
    /// degenerate (zero-variance) dates, or the projection falls outside
    /// `sanityRange`. The raw slope is clamped to `±slopeClampPerWeek` first.
    static func project(
        points: [(date: Date, value: Double)],
        weeksAhead: Int,
        minSpanWeeks: Double,
        slopeClampPerWeek: Double,
        sanityRange: ClosedRange<Double>
    ) -> Double? {
        guard points.count >= 3 else { return nil }

        let firstDate = points.first!.date
        let lastDate = points.last!.date
        let spanWeeks = lastDate.timeIntervalSince(firstDate) / secondsPerWeek
        guard spanWeeks >= minSpanWeeks else { return nil }

        let xValues = points.map { $0.date.timeIntervalSince(firstDate) / secondsPerWeek }
        let yValues = points.map(\.value)
        let xMean = xValues.reduce(0, +) / Double(xValues.count)
        let yMean = yValues.reduce(0, +) / Double(yValues.count)

        let ssXX = xValues.reduce(0.0) { acc, x in acc + (x - xMean) * (x - xMean) }
        guard ssXX >= 1e-9 else { return nil }

        let rawSlope = zip(xValues, yValues).reduce(0.0) { acc, pair in
            acc + (pair.0 - xMean) * (pair.1 - yMean)
        } / ssXX
        let slope = max(-slopeClampPerWeek, min(slopeClampPerWeek, rawSlope))

        let projectedX = xValues.last! + Double(weeksAhead)
        let projected = yMean + slope * (projectedX - xMean)
        return sanityRange.contains(projected) ? projected : nil
    }
}
