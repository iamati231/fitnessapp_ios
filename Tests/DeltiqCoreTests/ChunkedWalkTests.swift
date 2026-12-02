import XCTest
@testable import DeltiqCore

final class ChunkedWalkTests: XCTestCase {

    func testAccumulatesAcrossChunkBoundaryAndPartialLastChunk() async throws {
        let items = Array(1...250) // 3 chunks of 100/100/50 at the default chunk size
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
}
