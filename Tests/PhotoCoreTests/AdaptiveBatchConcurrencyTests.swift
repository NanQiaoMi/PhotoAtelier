import XCTest
import Foundation
import CoreGraphics
import CoreImage
@testable import PhotoCore

/// P4-4：批量并发的「像素预算」策略与它写进清单的可核对证据。
///
/// 目标不是“更快”的口号，而是：并发窗口内解码像素总额有上界，
/// 大图自动降并发、小图不会被无故限制，且清单记录的是实际生效值。
final class AdaptiveBatchConcurrencyTests: XCTestCase {
    // MARK: - 策略本体

    func testTwentyFourMegapixelBatchKeepsDefaultFour() {
        let counts = Array(repeating: 24_000_000, count: 20)
        XCTAssertEqual(ParallelBatch.adaptiveConcurrency(pixelCounts: counts, requested: 4), 4,
                       "24MP × 4 is exactly the historical working set; behaviour must not change")
    }

    func testLargeStillsReduceTheWindow() {
        XCTAssertEqual(ParallelBatch.adaptiveConcurrency(pixelCounts: [45_000_000], requested: 4), 2)
        XCTAssertEqual(ParallelBatch.adaptiveConcurrency(pixelCounts: [60_000_000], requested: 4), 1)
        XCTAssertEqual(ParallelBatch.adaptiveConcurrency(pixelCounts: [120_000_000], requested: 8), 1)
    }

    func testWindowFollowsTheLargestItemNotTheAverage() {
        // One 45MP frame anywhere in the run caps the window at 2 even if the
        // rest are 6MP: the window is sized by the worst case it must hold.
        let counts = Array(repeating: 6_000_000, count: 50) + [45_000_000]
        XCTAssertEqual(ParallelBatch.adaptiveConcurrency(pixelCounts: counts, requested: 4), 2)
    }

    func testSmallImagesUseTheFullRequestedWindow() {
        let counts = Array(repeating: 6_000_000, count: 10)
        XCTAssertEqual(ParallelBatch.adaptiveConcurrency(pixelCounts: counts, requested: 4), 4)
        XCTAssertEqual(ParallelBatch.adaptiveConcurrency(pixelCounts: counts, requested: 8), 8)
        XCTAssertEqual(ParallelBatch.adaptiveConcurrency(pixelCounts: counts, requested: 99), 8,
                       "requests above the supported range are clamped, never honoured")
    }

    func testUnknownSizesFallBackToTheRequestedWindow() {
        XCTAssertEqual(ParallelBatch.adaptiveConcurrency(pixelCounts: [0, 0, 0], requested: 6), 6)
        XCTAssertEqual(ParallelBatch.adaptiveConcurrency(pixelCounts: [], requested: 4), 4)
        // Unknown entries must not drag a known-large batch back up.
        XCTAssertEqual(ParallelBatch.adaptiveConcurrency(pixelCounts: [0, 0, 45_000_000], requested: 4), 2)
    }

    func testNeverBelowOneAndNeverAboveTheRequest() {
        for requested in 1...8 {
            XCTAssertEqual(ParallelBatch.adaptiveConcurrency(pixelCounts: [120_000_000], requested: requested),
                           max(1, min(requested, 1)))
        }
        XCTAssertEqual(ParallelBatch.adaptiveConcurrency(pixelCounts: [24_000_000], requested: 0), 1)
        XCTAssertEqual(ParallelBatch.adaptiveConcurrency(pixelCounts: [24_000_000], requested: -4), 1)
    }

    func testNonsenseBudgetIsFloored() {
        XCTAssertEqual(ParallelBatch.adaptiveConcurrency(pixelCounts: [1_000_000], requested: 8,
                                                         pixelBudget: 0), 8)
        XCTAssertEqual(ParallelBatch.adaptiveConcurrency(pixelCounts: [120_000_000], requested: 8,
                                                         pixelBudget: 1), 1)
    }

    func testSummaryRecordsTheNumbersBehindTheDecision() {
        let summary = ParallelBatch.concurrencySummary(requested: 4, effective: 2,
                                                       pixelCounts: [45_000_000, 24_000_000])
        XCTAssertTrue(summary.contains("requested 4"), summary)
        XCTAssertTrue(summary.contains("effective 2"), summary)
        XCTAssertTrue(summary.contains("45.0MP"), summary)
        XCTAssertTrue(summary.contains("known sizes 2/2"), summary)

        let unknown = ParallelBatch.concurrencySummary(requested: 3, effective: 3, pixelCounts: [0])
        XCTAssertTrue(unknown.contains("largest item unknown"), unknown)
        XCTAssertTrue(unknown.contains("known sizes 0/1"), unknown)
    }

    // MARK: - 批量清单与摘要

    func testBatchManifestRecordsEffectiveConcurrency() throws {
        let temp = try TestFiles.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }
        let input = temp.appendingPathComponent("input", isDirectory: true)
        let output = temp.appendingPathComponent("output", isDirectory: true)
        try FileManager.default.createDirectory(at: input, withIntermediateDirectories: true)
        for index in 0..<2 {
            try TestFiles.writeFixture(to: input.appendingPathComponent("shot-\(index).png"),
                                       width: 64, height: 48)
        }

        let summary = try BatchProcessor().run(items: PhotoLoader.scan(folder: input, recursive: false),
                                               inputRoot: input, outputRoot: output,
                                               recipe: Recipe(), lut: nil,
                                               cancellation: CancellationToken(), onEvent: { _ in })
        XCTAssertEqual(summary.succeeded, 2)
        XCTAssertEqual(summary.effectiveConcurrency, 4,
                       "two tiny stills stay inside the 96MP budget at the default request")

        let manifestURL = try XCTUnwrap(summary.manifestURL)
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL))
            as? [String: Any])
        let exportSummary = try XCTUnwrap(manifest["exportSummary"] as? [String])
        XCTAssertTrue(exportSummary.contains { $0.contains("concurrency=requested 4 → effective 4") },
                      "manifest must record the window that actually ran: \(exportSummary)")
    }

    func testBatchSummaryDecodesLegacyJSONWithoutConcurrency() throws {
        let legacy = Data("""
        {"succeeded": 3, "failed": 0, "cancelled": false}
        """.utf8)
        let summary = try JSONDecoder().decode(BatchSummary.self, from: legacy)
        XCTAssertEqual(summary.succeeded, 3)
        XCTAssertEqual(summary.skipped, 0)
        XCTAssertEqual(summary.effectiveConcurrency, ParallelBatch.defaultConcurrency,
                       "older summaries predate the adaptive window; they ran at the fixed default")
    }

    func testBatchSummaryRoundTripsConcurrency() throws {
        var summary = BatchSummary()
        summary.effectiveConcurrency = 2
        let data = try JSONEncoder().encode(summary)
        let decoded = try JSONDecoder().decode(BatchSummary.self, from: data)
        XCTAssertEqual(decoded.effectiveConcurrency, 2)
    }
}
