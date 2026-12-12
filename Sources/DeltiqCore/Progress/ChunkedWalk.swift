import Foundation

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
