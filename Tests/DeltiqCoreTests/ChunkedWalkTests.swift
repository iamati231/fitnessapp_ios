import XCTest
@testable import DeltiqCore

final class ChunkedWalkTests: XCTestCase {

    func testAccumulatesAcrossChunkBoundaryAndPartialLastChunk() async throws {
        let items = Array(1...250) // several chunks, the last one partial
        let result = await ChunkedWalk.run(items, into: [Int]()) { acc, chunk in
            acc += chunk
        }
        XCTAssertEqual(result, items)
    }

    func testEmptyInputReturnsInitialValue() async throws {
        let result = await ChunkedWalk.run([Int](), into: ["seed"]) { acc, chunk in
            acc += chunk.map(String.init)
        }
        XCTAssertEqual(result, ["seed"])
    }

    func testCancellationReturnsNilInsteadOfPartialResult() async throws {
        let task = Task<[Int]?, Never> {
            await ChunkedWalk.run(Array(1...500), chunkSize: 10, into: []) { acc, chunk in
                acc += chunk
            }
        }
        task.cancel()
        let result = await task.value
        XCTAssertNil(result)
    }

    // Swift-5-Modus: eine nicht isolierte async-Funktion verlaesst den Actor des Aufrufers (SE-0338).
    // Die Aufrufer lesen in der Closure SwiftData-Objekte des Haupt-Kontexts.
    @MainActor
    func testAccumulateStaysOnTheMainActorOfItsCallers() async {
        let onMain = await ChunkedWalk.run(Array(1...250), chunkSize: 100, into: [Bool]()) { acc, _ in
            acc.append(Thread.isMainThread)
        }
        XCTAssertEqual(onMain, [true, true, true])
    }
}
