import Foundation

/// Audit-Fund (ponytail-audit, 2026-12-02): `MuscleVolumeProgressView` and
/// `StrengthProgressView` each hand-rolled an identical chunked-walk-with-
/// cancellation loop to keep a SwiftData relationship walk off the watchdog's
/// back (see their "Hang-Fix" comments) - the same loop needed the same two
/// fixes (chunking, then a cancellation race) in both files independently.
/// Shared here so a third fix only has to happen once.
public enum ChunkedWalk {

    /// Walks `items` in chunks of `chunkSize`, folding each chunk into `result`
    /// via `accumulate`, yielding cooperatively between chunks so a long walk
    /// never blocks the caller's executor for its entire duration. Returns nil
    /// if cancelled before completion - callers should leave any existing cache
    /// untouched in that case rather than overwrite it with a partial result.
    public static func run<Item, Result>(
        _ items: [Item],
        chunkSize: Int = 100,
        into initial: Result,
        accumulate: (inout Result, ArraySlice<Item>) -> Void
    ) async -> Result? {
        var result = initial
        var index = 0
        while index < items.count {
            guard !Task.isCancelled else { return nil }
            let end = min(index + chunkSize, items.count)
            accumulate(&result, items[index..<end])
            index = end
            if index < items.count {
                await Task.yield()
            }
        }
        guard !Task.isCancelled else { return nil }
        return result
    }
}
