import XCTest
@testable import PhotoCore

final class CatalogDataSafetyTests: XCTestCase {
    private var tempDir: URL!
    private var index: PhotoLibraryIndex!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CatalogSafety-\(UUID().uuidString)", isDirectory: true)
        index = PhotoLibraryIndex(storageDirectory: tempDir.appendingPathComponent("catalogs", isDirectory: true))
        try FileManager.default.createDirectory(at: index.storageDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir { try? FileManager.default.removeItem(at: tempDir) }
        try super.tearDownWithError()
    }

    private func makePhoto(folder: String, rating: Int = 0) throws -> (root: URL, photo: PhotoItem) {
        let root = tempDir.appendingPathComponent(folder, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("a.jpg")
        try Data(repeating: 1, count: 64).write(to: url)
        return (root, PhotoItem(url: url, relativePath: "a.jpg", rating: rating))
    }

    private func settings(ev: Double) -> AdjustmentSettings {
        var value = AdjustmentSettings()
        value.exposureEV = ev
        return value
    }

    func testStoringActiveCopyLeavesMasterAndOtherCopiesUntouched() throws {
        let first = VirtualCopy(name: "1", adjustments: settings(ev: 0.1), lutIdentifier: "one")
        let second = VirtualCopy(name: "2", adjustments: settings(ev: 0.2), lutIdentifier: "two")
        var photo = PhotoItem(url: URL(fileURLWithPath: "/tmp/a.jpg"), relativePath: "a.jpg",
                              adjustments: settings(ev: 1), lutIdentifier: "master",
                              virtualCopies: [first, second], activeCopyID: second.id)

        photo.storeActiveVersion(adjustments: settings(ev: -1), lutIdentifier: "edited")

        XCTAssertEqual(photo.adjustments?.exposureEV, 1)
        XCTAssertEqual(photo.lutIdentifier, "master")
        XCTAssertEqual(photo.virtualCopies[0], first)
        XCTAssertEqual(photo.virtualCopies[1].adjustments.exposureEV, -1)
        XCTAssertEqual(photo.virtualCopies[1].lutIdentifier, "edited")
    }

    func testStoringMasterLeavesCopiesUntouched() throws {
        let copy = VirtualCopy(name: "1", adjustments: settings(ev: 0.1), lutIdentifier: "one")
        var photo = PhotoItem(url: URL(fileURLWithPath: "/tmp/a.jpg"), relativePath: "a.jpg", virtualCopies: [copy])
        photo.storeActiveVersion(adjustments: settings(ev: 0.7), lutIdentifier: "m")
        XCTAssertEqual(photo.adjustments?.exposureEV, 0.7)
        XCTAssertEqual(photo.lutIdentifier, "m")
        XCTAssertEqual(photo.virtualCopies, [copy])
    }

    func testCorruptCatalogIsBackedUpBeforeSaving() throws {
        let (root, photo) = try makePhoto(folder: "p", rating: 4)
        let corrupt = Data("{\"records\": truncated".utf8)
        try corrupt.write(to: index.catalogURL(forRoot: root))

        let backup = try XCTUnwrap(try index.mergeAndSave(photos: [photo], forRoot: root))

        XCTAssertEqual(try Data(contentsOf: backup), corrupt)
        XCTAssertEqual(index.loadCatalog(forRoot: root).records["a.jpg"]?.rating, 4)
        XCTAssertNil(try index.mergeAndSave(photos: [photo], forRoot: root))
    }

    func testMissingCatalogIsNotReportedAsCorrupt() throws {
        let (root, _) = try makePhoto(folder: "p")
        let loaded = try index.loadCatalogPreservingCorruption(forRoot: root)
        XCTAssertNil(loaded.corruptBackup)
        XCTAssertEqual(loaded.catalog.records.count, 0)
    }

    func testUnreadableCatalogThrowsInsteadOfBeingReplaced() throws {
        let (root, photo) = try makePhoto(folder: "p")
        // A directory at the catalog path exists but can never be read as data.
        let path = index.catalogURL(forRoot: root)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        XCTAssertThrowsError(try index.mergeAndSave(photos: [photo], forRoot: root))
        var isDirectory: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: path.path, isDirectory: &isDirectory))
        XCTAssertTrue(isDirectory.boolValue)
    }

    func testUnreachablePhotoKeepsItsRecordedIdentity() throws {
        let (root, photo) = try makePhoto(folder: "p", rating: 3)
        try index.mergeAndSave(photos: [photo], forRoot: root)
        let before = try XCTUnwrap(index.loadCatalog(forRoot: root).records["a.jpg"])
        try FileManager.default.removeItem(at: photo.url)
        try index.mergeAndSave(photos: [photo], forRoot: root)
        let after = try XCTUnwrap(index.loadCatalog(forRoot: root).records["a.jpg"])
        XCTAssertEqual(after.fileSize, 64)
        XCTAssertEqual(after.modificationTimestamp, before.modificationTimestamp)
    }

    func testFlushWritesPendingSaveImmediately() throws {
        let (root, photo) = try makePhoto(folder: "p", rating: 5)
        let saver = CatalogSaveCoordinator(index: index, delay: 60)
        saver.schedule(photos: [photo], root: root)
        XCTAssertEqual(saver.flush().count, 1)
        XCTAssertEqual(index.loadCatalog(forRoot: root).records["a.jpg"]?.rating, 5)
        XCTAssertTrue(saver.flush().isEmpty)
    }

    func testSwitchingFoldersDoesNotDropThePreviousSave() throws {
        let one = try makePhoto(folder: "one", rating: 1)
        let two = try makePhoto(folder: "two", rating: 2)
        let saver = CatalogSaveCoordinator(index: index, delay: 60)
        saver.schedule(photos: [one.photo], root: one.root)
        saver.schedule(photos: [two.photo], root: two.root)
        saver.flush()
        XCTAssertEqual(index.loadCatalog(forRoot: one.root).records["a.jpg"]?.rating, 1)
        XCTAssertEqual(index.loadCatalog(forRoot: two.root).records["a.jpg"]?.rating, 2)
    }

    func testFailedSaveStaysPendingForRetry() throws {
        let (root, photo) = try makePhoto(folder: "p", rating: 2)
        let path = index.catalogURL(forRoot: root)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        let saver = CatalogSaveCoordinator(index: index, delay: 60)
        saver.schedule(photos: [photo], root: root)
        guard case .failure? = saver.flush().first?.result else { return XCTFail("save must fail") }
        try FileManager.default.removeItem(at: path)
        guard case .success? = saver.flush().first?.result else { return XCTFail("retry must succeed") }
        XCTAssertEqual(index.loadCatalog(forRoot: root).records["a.jpg"]?.rating, 2)
    }

    func testFailedSaveSurvivesSwitchingFolders() throws {
        let one = try makePhoto(folder: "one", rating: 1)
        let two = try makePhoto(folder: "two", rating: 2)
        let blocked = index.catalogURL(forRoot: one.root)
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
        let saver = CatalogSaveCoordinator(index: index, delay: 60)
        saver.schedule(photos: [one.photo], root: one.root)
        saver.flush()

        saver.schedule(photos: [two.photo], root: two.root)
        XCTAssertEqual(saver.flush().count, 2)
        XCTAssertEqual(index.loadCatalog(forRoot: two.root).records["a.jpg"]?.rating, 2)
        XCTAssertEqual(saver.pendingPhotos(forRoot: one.root)?.first?.rating, 1)
        XCTAssertNil(saver.pendingPhotos(forRoot: two.root))

        try FileManager.default.removeItem(at: blocked)
        XCTAssertEqual(saver.flush().count, 1)
        XCTAssertEqual(index.loadCatalog(forRoot: one.root).records["a.jpg"]?.rating, 1)
        XCTAssertNil(saver.pendingPhotos(forRoot: one.root))
    }

    func testDebouncedSaveRetriesEarlierFailureOfAnotherFolder() throws {
        let one = try makePhoto(folder: "one", rating: 1)
        let two = try makePhoto(folder: "two", rating: 2)
        let blocked = index.catalogURL(forRoot: one.root)
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
        let saver = CatalogSaveCoordinator(index: index, delay: 0.05)
        saver.schedule(photos: [one.photo], root: one.root)
        saver.flush()
        try FileManager.default.removeItem(at: blocked)

        saver.schedule(photos: [two.photo], root: two.root)
        let deadline = Date().addingTimeInterval(5)
        while saver.pendingPhotos(forRoot: one.root) != nil, Date() < deadline { usleep(10_000) }
        XCTAssertEqual(index.loadCatalog(forRoot: one.root).records["a.jpg"]?.rating, 1)
    }

    func testPendingSnapshotIsReadableWithoutWaitingForTheSave() throws {
        let (root, photo) = try makePhoto(folder: "p", rating: 1)
        // The outcome callback runs on the save queue, so blocking it stands in for a slow save.
        let saveIsBusy = DispatchSemaphore(value: 0)
        let finishSave = DispatchSemaphore(value: 0)
        let saver = CatalogSaveCoordinator(index: index, delay: 0) { _ in
            saveIsBusy.signal()
            _ = finishSave.wait(timeout: .now() + 5)
        }
        saver.schedule(photos: [photo], root: root)
        XCTAssertTrue(saveIsBusy.wait(timeout: .now() + 5) == .success)

        var newer = photo
        newer.rating = 5
        let start = Date()
        saver.schedule(photos: [newer], root: root)
        XCTAssertEqual(saver.pendingPhotos(forRoot: root)?.first?.rating, 5)
        XCTAssertTrue(Date().timeIntervalSince(start) < 2)
        finishSave.signal(); finishSave.signal()
        saver.flush()
        XCTAssertEqual(index.loadCatalog(forRoot: root).records["a.jpg"]?.rating, 5)
    }

    // MARK: - Flags and colour labels

    func testFlagAndEveryColorLabelSurviveSaving() throws {
        var (root, photo) = try makePhoto(folder: "p")
        for label in PhotoColorLabel.allCases {
            photo.isFlagged = true
            photo.colorLabel = label
            try index.mergeAndSave(photos: [photo], forRoot: root)
            let record = try XCTUnwrap(index.loadCatalog(forRoot: root).records["a.jpg"])
            XCTAssertTrue(record.isFlagged)
            XCTAssertEqual(record.colorLabel, label)
        }
    }

    func testClearedMarksDoNotComeBack() throws {
        var (root, photo) = try makePhoto(folder: "p", rating: 3)
        photo.isFlagged = true
        photo.colorLabel = .red
        try index.mergeAndSave(photos: [photo], forRoot: root)
        photo.isFlagged = false
        photo.colorLabel = .none
        try index.mergeAndSave(photos: [photo], forRoot: root)
        let record = try XCTUnwrap(index.loadCatalog(forRoot: root).records["a.jpg"])
        XCTAssertFalse(record.isFlagged)
        XCTAssertEqual(record.colorLabel, .none)
        XCTAssertEqual(record.rating, 3)
    }

    /// Rewrites the saved record of `a.jpg` as another app version would have.
    private func editSavedRecord(root: URL, _ change: (inout [String: Any]) -> Void) throws {
        let url = index.catalogURL(forRoot: root)
        var json = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var records = try XCTUnwrap(json["records"] as? [String: Any])
        var record = try XCTUnwrap(records["a.jpg"] as? [String: Any])
        change(&record)
        records["a.jpg"] = record
        json["records"] = records
        try JSONSerialization.data(withJSONObject: json).write(to: url)
    }

    func testCatalogWrittenBeforeMarksWereSavedStillLoads() throws {
        let (root, photo) = try makePhoto(folder: "p", rating: 4)
        try index.mergeAndSave(photos: [photo], forRoot: root)
        try editSavedRecord(root: root) {
            XCTAssertNotNil($0.removeValue(forKey: "isFlagged"))
            XCTAssertNotNil($0.removeValue(forKey: "colorLabel"))
        }
        let loaded = try index.loadCatalogPreservingCorruption(forRoot: root)
        XCTAssertNil(loaded.corruptBackup)
        let record = try XCTUnwrap(loaded.catalog.records["a.jpg"])
        XCTAssertEqual(record.rating, 4)
        XCTAssertFalse(record.isFlagged)
        XCTAssertEqual(record.colorLabel, .none)
    }

    func testUnknownColorLabelDoesNotCorruptTheCatalog() throws {
        var (root, photo) = try makePhoto(folder: "p", rating: 4)
        photo.isFlagged = true
        try index.mergeAndSave(photos: [photo], forRoot: root)
        try editSavedRecord(root: root) { $0["colorLabel"] = "teal" }
        let loaded = try index.loadCatalogPreservingCorruption(forRoot: root)
        XCTAssertNil(loaded.corruptBackup)
        let record = try XCTUnwrap(loaded.catalog.records["a.jpg"])
        XCTAssertEqual(record.rating, 4)
        XCTAssertTrue(record.isFlagged)
        XCTAssertEqual(record.colorLabel, .none)
    }

    func testMarksOfAFailedSaveAreWrittenOnRetry() throws {
        var (root, photo) = try makePhoto(folder: "p")
        photo.isFlagged = true
        photo.colorLabel = .purple
        let path = index.catalogURL(forRoot: root)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        let saver = CatalogSaveCoordinator(index: index, delay: 60)
        saver.schedule(photos: [photo], root: root)
        guard case .failure? = saver.flush().first?.result else { return XCTFail("save must fail") }
        try FileManager.default.removeItem(at: path)
        guard case .success? = saver.flush().first?.result else { return XCTFail("retry must succeed") }
        let record = try XCTUnwrap(index.loadCatalog(forRoot: root).records["a.jpg"])
        XCTAssertTrue(record.isFlagged)
        XCTAssertEqual(record.colorLabel, .purple)
    }

    // MARK: - Files changed by another app

    private func fullyEdited(_ photo: PhotoItem) -> PhotoItem {
        PhotoItem(url: photo.url, relativePath: photo.relativePath, rating: 5, isRejected: true,
                  isFlagged: true, colorLabel: .green,
                  qualityReport: QualityReport(overallScore: 0.5, recommendation: .keep),
                  adjustments: settings(ev: 2), lutIdentifier: "lut",
                  virtualCopies: [VirtualCopy(name: "1", adjustments: settings(ev: 1),
                                              createdAt: Date(timeIntervalSince1970: 1_000))])
    }

    private func reload(_ photo: PhotoItem, root: URL) throws -> (photo: PhotoItem, changedFiles: Int) {
        var photos = [PhotoItem(url: photo.url, relativePath: photo.relativePath)]
        let catalog = try index.loadCatalogPreservingCorruption(forRoot: root).catalog
        let changed = PhotoLibraryIndex.restore(&photos, from: catalog, root: root)
        return (photos[0], changed)
    }

    func testUnchangedFileRestoresEverything() throws {
        let (root, blank) = try makePhoto(folder: "p")
        let photo = fullyEdited(blank)
        try index.mergeAndSave(photos: [photo], forRoot: root)
        let restored = try reload(photo, root: root)
        XCTAssertEqual(restored.photo, photo)
        XCTAssertEqual(restored.changedFiles, 0)
    }

    func testChangedFileKeepsEditsAndTheNextSaveDoesNotEraseThem() throws {
        let (root, blank) = try makePhoto(folder: "p")
        let photo = fullyEdited(blank)
        try index.mergeAndSave(photos: [photo], forRoot: root)
        try Data(repeating: 2, count: 99).write(to: photo.url)

        var expected = photo
        expected.qualityReport = nil
        let restored = try reload(photo, root: root)
        XCTAssertEqual(restored.photo, expected)
        XCTAssertEqual(restored.changedFiles, 1)

        try index.mergeAndSave(photos: [restored.photo], forRoot: root)
        let again = try reload(photo, root: root)
        XCTAssertEqual(again.photo, expected)
        XCTAssertEqual(again.changedFiles, 0, "saving records the new file identity")
    }

    func testUnreachableFileKeepsItsRecordAndIsNotReportedAsChanged() throws {
        let (root, blank) = try makePhoto(folder: "p")
        let photo = fullyEdited(blank)
        try index.mergeAndSave(photos: [photo], forRoot: root)
        try FileManager.default.removeItem(at: photo.url)
        let restored = try reload(photo, root: root)
        XCTAssertEqual(restored.photo, photo)
        XCTAssertEqual(restored.changedFiles, 0)
    }

    func testChangedFileWithoutEditsIsNotReported() throws {
        let (root, photo) = try makePhoto(folder: "p")
        try index.mergeAndSave(photos: [photo], forRoot: root)
        try Data(repeating: 2, count: 99).write(to: photo.url)
        XCTAssertEqual(try reload(photo, root: root).changedFiles, 0)
    }
}
