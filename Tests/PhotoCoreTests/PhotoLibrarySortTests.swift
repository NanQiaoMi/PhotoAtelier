import Foundation
import XCTest
@testable import PhotoCore

final class PhotoLibrarySortTests: XCTestCase {
    private func photo(_ name: String,
                       rating: Int = 0,
                       rejected: Bool = false,
                       quality: QualityReport? = nil) -> PhotoItem {
        PhotoItem(url: URL(fileURLWithPath: "/lib/\(name)"),
                  relativePath: name,
                  rating: rating,
                  isRejected: rejected,
                  qualityReport: quality)
    }

    private func quality(_ recommendation: QualityRecommendation) -> QualityReport {
        QualityReport(overallScore: 0.5, recommendation: recommendation)
    }

    private func sortedNames(_ items: [PhotoItem],
                             by dimension: PhotoSortDimension,
                             ascending: Bool,
                             labels: [String: PhotoColorLabel] = [:],
                             flags: Set<String> = []) -> [String] {
        PhotoLibrarySorter.sorted(items,
                                  by: dimension,
                                  ascending: ascending,
                                  colorLabel: { labels[$0] ?? .none },
                                  isFlagged: { flags.contains($0) })
            .map(\.relativePath)
    }

    func testFilePathSortsAscendingAndDescending() {
        let items = [photo("c.png"), photo("a.png"), photo("b.png")]

        XCTAssertEqual(sortedNames(items, by: .filePath, ascending: true),
                       ["a.png", "b.png", "c.png"])
        XCTAssertEqual(sortedNames(items, by: .filePath, ascending: false),
                       ["c.png", "b.png", "a.png"])
    }

    func testRatingSortsAscendingAndDescending() {
        let items = [photo("three.png", rating: 3),
                     photo("one.png", rating: 1),
                     photo("five.png", rating: 5)]

        XCTAssertEqual(sortedNames(items, by: .rating, ascending: true),
                       ["one.png", "three.png", "five.png"])
        XCTAssertEqual(sortedNames(items, by: .rating, ascending: false),
                       ["five.png", "three.png", "one.png"])
    }

    func testRejectionSortsUnmarkedBeforeRejected() {
        let items = [photo("rejected-first.png", rejected: true),
                     photo("kept-a.png"),
                     photo("rejected-second.png", rejected: true),
                     photo("kept-b.png")]

        XCTAssertEqual(sortedNames(items, by: .rejection, ascending: true),
                       ["kept-a.png", "kept-b.png",
                        "rejected-first.png", "rejected-second.png"])
        XCTAssertEqual(sortedNames(items, by: .rejection, ascending: false),
                       ["rejected-first.png", "rejected-second.png",
                        "kept-a.png", "kept-b.png"])
    }

    func testQualityRecommendationSortsByAdvisoryRank() {
        let items = [photo("review.png", quality: quality(.review)),
                     photo("keep.png", quality: quality(.keep)),
                     photo("unknown.png"),
                     photo("reject.png", quality: quality(.reject))]

        // 升序：未分析 → 建议淘汰 → 待复核 → 推荐保留。
        XCTAssertEqual(sortedNames(items, by: .qualityRecommendation, ascending: true),
                       ["unknown.png", "reject.png", "review.png", "keep.png"])
        XCTAssertEqual(sortedNames(items, by: .qualityRecommendation, ascending: false),
                       ["keep.png", "review.png", "reject.png", "unknown.png"])
    }

    func testColorLabelSortsByCanonicalRankAscendingAndDescending() {
        let items = [photo("gray.png"), photo("red.png"), photo("none.png"),
                     photo("green.png"), photo("blue.png"), photo("orange.png"),
                     photo("yellow.png"), photo("purple.png")]
        let labels: [String: PhotoColorLabel] = [
            items[0].id: .gray,
            items[1].id: .red,
            items[2].id: .none,
            items[3].id: .green,
            items[4].id: .blue,
            items[5].id: .orange,
            items[6].id: .yellow,
            items[7].id: .purple
        ]

        XCTAssertEqual(sortedNames(items, by: .colorLabel, ascending: true, labels: labels),
                       ["none.png", "red.png", "orange.png", "yellow.png",
                        "green.png", "blue.png", "purple.png", "gray.png"])
        XCTAssertEqual(sortedNames(items, by: .colorLabel, ascending: false, labels: labels),
                       ["gray.png", "purple.png", "blue.png", "green.png",
                        "yellow.png", "orange.png", "red.png", "none.png"])
    }

    func testFlagSortsUnflaggedBeforeFlagged() {
        let items = [photo("a.png"), photo("b.png"), photo("c.png"), photo("d.png")]
        let flags: Set<String> = [items[1].id, items[2].id]

        XCTAssertEqual(sortedNames(items, by: .flag, ascending: true, flags: flags),
                       ["a.png", "d.png", "b.png", "c.png"])
        XCTAssertEqual(sortedNames(items, by: .flag, ascending: false, flags: flags),
                       ["b.png", "c.png", "a.png", "d.png"])
    }

    func testEmptySingleAndEqualKeysKeepInputOrder() {
        XCTAssertTrue(PhotoLibrarySorter.sorted([], by: .rating, ascending: true,
                                                  colorLabel: { _ in .none },
                                                  isFlagged: { _ in false }).isEmpty)

        let single = photo("single.png", rating: 4)
        XCTAssertEqual(sortedNames([single], by: .rating, ascending: false), ["single.png"])

        // 相等键不因升/降序而反转：平局始终使用输入原索引。
        let tied = [photo("c.png", rating: 3),
                    photo("a.png", rating: 3),
                    photo("b.png", rating: 3)]
        XCTAssertEqual(sortedNames(tied, by: .rating, ascending: true),
                       ["c.png", "a.png", "b.png"])
        XCTAssertEqual(sortedNames(tied, by: .rating, ascending: false),
                       ["c.png", "a.png", "b.png"])
    }

    func testFilteringBeforeSortingDoesNotMutateSourceOrFilteredArrays() {
        let items = [photo("recommended.png", rating: 5, quality: quality(.keep)),
                     photo("waste.png", rating: 1, rejected: true,
                           quality: quality(.keep)),
                     photo("unrated.png")]
        let original = items
        let filtered = PhotoSelection.filtered(items, filter: .recommended)
        let filteredBeforeSort = filtered

        let sorted = sortedNames(filtered, by: .rating, ascending: false)

        XCTAssertEqual(sorted, ["recommended.png"])
        XCTAssertEqual(items, original, "过滤后排序不得修改资料库源数组")
        XCTAssertEqual(filtered, filteredBeforeSort, "排序不得修改过滤结果数组")
    }
}
