import XCTest
@testable import PhotoCore

final class LibraryTrashTests: XCTestCase {
    private let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
    private let day: TimeInterval = 24 * 60 * 60

    func testMoveRestoreAndRepeatMoveRefreshesDeletedAt() {
        var trash = TrashBin()
        trash.moveToTrash(relativePaths: ["a.jpg", "nested/b.jpg"], at: baseDate)
        XCTAssertEqual(trash.trashedPaths, ["a.jpg", "nested/b.jpg"])
        XCTAssertEqual(trash.record(for: "a.jpg")?.deletedAt, baseDate)

        let later = baseDate.addingTimeInterval(3 * day)
        trash.moveToTrash(relativePaths: ["a.jpg"], at: later)
        XCTAssertEqual(trash.records.count, 2)
        XCTAssertEqual(trash.record(for: "a.jpg")?.deletedAt, later)

        trash.restore(relativePaths: ["a.jpg"])
        XCTAssertNil(trash.record(for: "a.jpg"))
        XCTAssertNotNil(trash.record(for: "nested/b.jpg"))
    }

    func testRestoreUnknownPathIsNoOp() {
        var trash = TrashBin()
        trash.moveToTrash(relativePaths: ["keep.jpg"], at: baseDate)
        trash.restore(relativePaths: ["missing.jpg"])
        XCTAssertEqual(trash.trashedPaths, ["keep.jpg"])
        XCTAssertEqual(trash.record(for: "keep.jpg")?.deletedAt, baseDate)
    }

    func testRetentionBoundaryAtThirtyDays() {
        let deletedAt = baseDate
        XCTAssertFalse(TrashRetention.isExpired(deletedAt: deletedAt,
                                                now: deletedAt.addingTimeInterval(29 * day + 23 * 60 * 60)))
        XCTAssertTrue(TrashRetention.isExpired(deletedAt: deletedAt,
                                               now: deletedAt.addingTimeInterval(30 * day)))
        XCTAssertTrue(TrashRetention.isExpired(deletedAt: deletedAt,
                                               now: deletedAt.addingTimeInterval(30 * day + 1)))
    }

    func testRemainingDaysRoundsUpAndClampsToZero() {
        let deletedAt = baseDate
        XCTAssertEqual(TrashRetention.remainingDays(deletedAt: deletedAt, now: deletedAt), 30)
        XCTAssertEqual(TrashRetention.remainingDays(deletedAt: deletedAt,
                                                    now: deletedAt.addingTimeInterval(29 * day + 23 * 60 * 60)), 1)
        XCTAssertEqual(TrashRetention.remainingDays(deletedAt: deletedAt,
                                                    now: deletedAt.addingTimeInterval(28 * day + 1 * 60 * 60)), 2)
        XCTAssertEqual(TrashRetention.remainingDays(deletedAt: deletedAt,
                                                    now: deletedAt.addingTimeInterval(30 * day)), 0)
        XCTAssertEqual(TrashRetention.remainingDays(deletedAt: deletedAt,
                                                    now: deletedAt.addingTimeInterval(45 * day)), 0)
    }

    func testPurgeExpiredReturnsSortedPathsAndKeepsUnexpiredRecords() {
        var trash = TrashBin()
        trash.moveToTrash(relativePaths: ["z.jpg", "a.jpg", "keep.jpg"], at: baseDate)
        trash.moveToTrash(relativePaths: ["keep.jpg"], at: baseDate.addingTimeInterval(10 * day))

        let expired = trash.purgeExpired(now: baseDate.addingTimeInterval(30 * day))

        XCTAssertEqual(expired, ["a.jpg", "z.jpg"], "purgeExpired must return a deterministic sorted list")
        XCTAssertEqual(trash.trashedPaths, ["keep.jpg"])
        XCTAssertEqual(trash.purgedPaths, ["a.jpg", "z.jpg"],
                       "Expired paths stay hidden as tombstones instead of returning to the library")
        XCTAssertEqual(trash.hiddenPaths, ["a.jpg", "keep.jpg", "z.jpg"])
        XCTAssertEqual(trash.record(for: "keep.jpg")?.deletedAt, baseDate.addingTimeInterval(10 * day))
    }

    func testEmptyClearsAllRecordsAndKeepsPathsHidden() {
        var trash = TrashBin()
        trash.moveToTrash(relativePaths: ["a.jpg", "b.jpg"], at: baseDate)
        trash.empty()
        XCTAssertTrue(trash.records.isEmpty)
        XCTAssertTrue(trash.trashedPaths.isEmpty)
        XCTAssertEqual(trash.purgedPaths, ["a.jpg", "b.jpg"])
        XCTAssertEqual(trash.hiddenPaths, ["a.jpg", "b.jpg"])
    }

    func testReTrashingAPurgedPathMakesItRestorableAgain() {
        var trash = TrashBin()
        trash.moveToTrash(relativePaths: ["a.jpg"], at: baseDate)
        trash.empty()
        XCTAssertTrue(trash.hiddenPaths.contains("a.jpg"))

        let later = baseDate.addingTimeInterval(day)
        trash.moveToTrash(relativePaths: ["a.jpg"], at: later)
        XCTAssertEqual(trash.trashedPaths, ["a.jpg"])
        XCTAssertTrue(trash.purgedPaths.isEmpty)

        trash.restore(relativePaths: ["a.jpg"])
        XCTAssertTrue(trash.hiddenPaths.isEmpty)
    }

    func testTrashBinCodableRoundTrip() throws {
        var trash = TrashBin()
        trash.moveToTrash(relativePaths: ["a.jpg", "nested/b.jpg"], at: baseDate)
        trash.moveToTrash(relativePaths: ["purged.jpg"], at: baseDate)
        trash.restore(relativePaths: ["purged.jpg"])
        trash.empty()

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(trash)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(TrashBin.self, from: data)

        XCTAssertEqual(decoded, trash)
    }

    func testLegacyTrashJSONWithoutPurgedPathsDecodesEmptyTombstones() throws {
        let legacyJSON = """
        {
            "records": {
                "a.jpg": { "relativePath": "a.jpg", "deletedAt": "2026-11-01T12:00:00Z" }
            }
        }
        """.data(using: .utf8)!
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let trash = try decoder.decode(TrashBin.self, from: legacyJSON)
        XCTAssertEqual(trash.trashedPaths, ["a.jpg"])
        XCTAssertTrue(trash.purgedPaths.isEmpty)
        XCTAssertEqual(trash.hiddenPaths, ["a.jpg"])
    }

    func testLegacyFolderCatalogJSONWithoutTrashOrProjectDecodesNil() throws {
        let legacyJSON = """
        {
            "version": 3,
            "rootPath": "/Users/test/Photos",
            "records": {
                "img1.jpg": {
                    "relativePath": "img1.jpg",
                    "fileSize": 2048,
                    "modificationTimestamp": 1690000000.0,
                    "rating": 4,
                    "isRejected": false,
                    "updatedAt": "2026-11-01T12:00:00Z"
                }
            },
            "updatedAt": "2026-11-01T12:00:00Z"
        }
        """.data(using: .utf8)!

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let catalog = try decoder.decode(FolderCatalog.self, from: legacyJSON)

        XCTAssertEqual(catalog.version, 3)
        XCTAssertEqual(catalog.records.count, 1)
        XCTAssertNil(catalog.trash, "Catalogs written before G-04 must decode trash as nil")
        XCTAssertNil(catalog.project, "Catalogs written before G-04 must decode project as nil")
        XCTAssertEqual(PhotoLibraryIndex.trash(for: catalog), TrashBin())
    }

    func testProjectRecordEmptyDisplayNameFallsBackToRootName() throws {
        let record = ProjectRecord(rootPath: "/tmp/PhotoAtelierAlbum", displayName: "")
        XCTAssertEqual(record.displayName, "PhotoAtelierAlbum")
        XCTAssertEqual(record.resolvedDisplayName, "PhotoAtelierAlbum")

        let whitespace = ProjectRecord(rootPath: "/tmp/SecondAlbum", displayName: "   ")
        XCTAssertEqual(whitespace.displayName, "SecondAlbum")

        let json = """
        {
            "rootPath": "/tmp/DecodedAlbum",
            "displayName": "",
            "lastOpenedAt": "2026-12-01T10:00:00Z"
        }
        """.data(using: .utf8)!
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(ProjectRecord.self, from: json)
        XCTAssertEqual(decoded.displayName, "DecodedAlbum")
    }

    func testFolderCatalogTrashAndProjectRoundTrip() throws {
        var trash = TrashBin()
        trash.moveToTrash(relativePaths: ["photo.jpg"], at: baseDate)
        let project = ProjectRecord(rootPath: "/tmp/Album", displayName: "Autumn", lastOpenedAt: baseDate)
        let catalog = FolderCatalog(rootPath: "/tmp/Album", trash: trash, project: project)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(catalog)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(FolderCatalog.self, from: data)

        XCTAssertEqual(decoded.trash, trash)
        XCTAssertEqual(decoded.project, project)
    }
}
