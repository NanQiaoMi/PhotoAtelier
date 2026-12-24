import XCTest
@testable import PhotoCore

final class VersionedUndoHistoryTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)
    private let a = PhotoVersionID(photoID: "/a.jpg")
    private let b = PhotoVersionID(photoID: "/b.jpg")

    private func settings(_ ev: Double) -> AdjustmentSettings {
        var value = AdjustmentSettings()
        value.exposureEV = ev
        return value
    }

    private func snapshot(_ ev: Double) -> UndoSnapshot { UndoSnapshot(adjustments: settings(ev)) }

    private func photo(_ version: PhotoVersionID, ev: Double?) -> PhotoItem {
        PhotoItem(url: URL(fileURLWithPath: version.photoID), relativePath: "x", adjustments: ev.map(settings))
    }

    private func target(_ step: VersionedUndoHistory.Step?) -> Double? {
        guard case .snapshot(_, let target)? = step else { return nil }
        return target.adjustments.exposureEV
    }

    private func synced(_ version: PhotoVersionID, _ before: Double?, _ after: Double) -> VersionedUndoHistory.SyncedVersion {
        .init(change: .init(version: version, before: StoredEdits(adjustments: before.map(settings), lutIdentifier: nil),
                            after: StoredEdits(adjustments: settings(after), lutIdentifier: nil)),
              base: snapshot(before ?? 0), result: snapshot(after))
    }

    func testEachVersionUndoesOnlyItsOwnEdits() {
        let copy = PhotoVersionID(photoID: a.photoID, copyID: UUID())
        var history = VersionedUndoHistory()
        history.record(a, from: snapshot(0), to: snapshot(1), key: "k", at: start)
        XCTAssertNil(history.undoTitle(for: b))
        XCTAssertNil(history.undoTitle(for: copy))
        XCTAssertNil(target(history.undo(b)))
        history.record(copy, from: snapshot(1), to: snapshot(2), key: "k", at: start)
        XCTAssertEqual(target(history.undo(copy)), 1)
        XCTAssertEqual(target(history.undo(a)), 0)
        XCTAssertEqual(target(history.redo(a)), 1)
        XCTAssertEqual(history.entries(for: b).count, 0)
    }

    func testUnrecordedChangeIsNotSkippedByUndo() {
        var history = VersionedUndoHistory()
        history.record(a, from: snapshot(0), to: snapshot(1), key: "k", at: start)
        // The photo was changed to 5 without a step, then edited.
        history.record(a, from: snapshot(5), to: snapshot(6), key: "k", at: start)
        XCTAssertEqual(target(history.undo(a)), 5)
        XCTAssertEqual(target(history.undo(a)), 1)
    }

    func testSyncIsUndoneAndRedoneAsAWhole() {
        let origin = PhotoVersionID(photoID: "/source.jpg")
        var photos = [photo(a, ev: 3), photo(b, ev: 3)]
        var history = VersionedUndoHistory()
        // `b` followed the folder recipe before the sync and must do so again.
        history.recordSync([synced(a, 1, 3), synced(b, nil, 3)], from: origin, at: start)

        XCTAssertNotNil(history.undoTitle(for: origin))
        guard case .library(let edit)? = history.undo(origin) else { return XCTFail("expected the whole sync") }
        edit.apply(to: &photos, undoing: true)
        XCTAssertEqual(photos[0].adjustments?.exposureEV, 1)
        XCTAssertNil(photos[1].adjustments)
        XCTAssertNil(history.undoTitle(for: a))
        XCTAssertNil(history.undoTitle(for: origin))

        guard case .library(let again)? = history.redo(origin) else { return XCTFail("expected the whole sync") }
        again.apply(to: &photos, undoing: false)
        XCTAssertEqual(photos.map { $0.adjustments?.exposureEV }, [3, 3])
        XCTAssertNotNil(history.undoTitle(for: a))
    }

    func testAfterAnotherEditASyncIsUndonePerPhoto() {
        let origin = PhotoVersionID(photoID: "/source.jpg")
        var history = VersionedUndoHistory()
        history.recordSync([synced(a, 1, 3), synced(b, 2, 3)], from: origin, at: start)
        history.record(origin, from: snapshot(0), to: snapshot(9), key: "k", at: start)
        XCTAssertEqual(target(history.undo(origin)), 0)
        XCTAssertNil(history.undoTitle(for: origin))
        XCTAssertEqual(target(history.undo(a)), 1)
        XCTAssertEqual(target(history.undo(b)), 2)
    }

    func testAnotherPhotoOnScreenUndoesOnlyItself() {
        let origin = PhotoVersionID(photoID: "/source.jpg")
        var history = VersionedUndoHistory()
        history.recordSync([synced(a, 1, 3), synced(b, 2, 3)], from: origin, at: start)
        XCTAssertEqual(target(history.undo(a)), 1)
        XCTAssertNil(history.undoTitle(for: origin), "拆开之后不能再整批撤销")
        XCTAssertNotNil(history.undoTitle(for: b))
    }

    func testTitlesNameWhatWillBeRestored() {
        var history = VersionedUndoHistory()
        history.record(a, from: snapshot(0), to: snapshot(1), key: "basic.exposureEV", at: start)
        XCTAssertEqual(history.undoTitle(for: a), "调整曝光")
        history.recordSync([synced(a, 1, 3), synced(b, 2, 3)], from: a, at: start)
        XCTAssertEqual(history.undoTitle(for: a), "批量同步（2 张）")
        XCTAssertEqual(history.undoTitle(for: b), "批量同步调整")
        _ = history.undo(a)
        XCTAssertEqual(history.redoTitle(for: a), "批量同步（2 张）")
        XCTAssertEqual(history.undoTitle(for: a), "调整曝光")
    }

    func testQuickSuccessiveSyncsStaySeparate() {
        var history = VersionedUndoHistory()
        history.recordSync([synced(a, 1, 2)], from: b, at: start)
        history.recordSync([synced(a, 2, 3)], from: b, at: start)
        guard case .library? = history.undo(b) else { return XCTFail("expected the latest sync") }
        XCTAssertEqual(target(history.undo(a)), 1)
    }

    func testDeletedCopyComesBackInPlaceWithItsEdits() {
        let copies = (1...3).map { VirtualCopy(name: "\($0)", adjustments: settings(Double($0)), lutIdentifier: "l\($0)") }
        var item = photo(a, ev: 0)
        item.virtualCopies = [copies[0], copies[2]]
        var photos = [item]
        var history = VersionedUndoHistory()
        history.recordDeletion(of: copies[1], at: 1, wasActive: true, photoID: a.photoID, from: a)

        guard case .library(let edit)? = history.undo(a) else { return XCTFail("expected the deletion") }
        edit.apply(to: &photos, undoing: true)
        XCTAssertEqual(photos[0].virtualCopies, copies)
        XCTAssertEqual(photos[0].activeCopyID, copies[1].id)

        history.followLibraryEdit(to: photos[0].activeVersionID)
        guard case .library(let again)? = history.redo(photos[0].activeVersionID) else { return XCTFail("expected redo") }
        again.apply(to: &photos, undoing: false)
        XCTAssertEqual(photos[0].virtualCopies, [copies[0], copies[2]])
        XCTAssertNil(photos[0].activeCopyID)
    }

    func testCreatedCopyIsRemovedAndPreviousVersionReturns() {
        let first = VirtualCopy(name: "1", adjustments: settings(1))
        var second = VirtualCopy(name: "2", adjustments: settings(2))
        var item = photo(a, ev: 0)
        item.virtualCopies = [first, second]
        item.activeCopyID = second.id
        var photos = [item]
        var history = VersionedUndoHistory()
        history.recordCreation(of: second, at: 1, previousCopyID: first.id, photoID: a.photoID, from: item.activeVersionID)
        second.name = "黑白"
        photos[0].virtualCopies[1].name = second.name
        history.renameCopy(second.id, to: second.name)
        XCTAssertEqual(history.undoTitle(for: item.activeVersionID), "新建副本“黑白”")

        guard case .library(let edit)? = history.undo(item.activeVersionID) else { return XCTFail("expected the creation") }
        edit.apply(to: &photos, undoing: true)
        XCTAssertEqual(photos[0].virtualCopies, [first])
        XCTAssertEqual(photos[0].activeCopyID, first.id)

        history.followLibraryEdit(to: photos[0].activeVersionID)
        guard case .library(let again)? = history.redo(photos[0].activeVersionID) else { return XCTFail("expected redo") }
        again.apply(to: &photos, undoing: false)
        XCTAssertEqual(photos[0].virtualCopies, [first, second])
        XCTAssertEqual(photos[0].activeCopyID, second.id)
    }

    func testSharedStateChangedElsewhereIsNotUndone() {
        func state(_ ev: Double, _ intent: PhotoSceneIntent, _ recipe: AutomaticBatchRecipe?) -> UndoSnapshot {
            UndoSnapshot(adjustments: settings(ev), automaticRecipe: recipe, sceneIntent: intent)
        }
        let recipe = AutomaticBatchRecipe(styleID: "soft", baseline: settings(0), referenceSettings: settings(0))
        let intents = PhotoSceneIntent.allCases
        var history = VersionedUndoHistory()
        // The first step itself changes the intent, the second does not.
        history.record(a, from: state(0, intents[0], nil), to: state(0, intents[1], nil), key: "i", at: start)
        history.record(a, from: state(0, intents[1], nil), to: state(1, intents[1], nil), key: "k", at: start)
        // While `b` is on screen both shared values change; then `a` is edited again.
        history.record(a, from: state(1, intents[2], recipe), to: state(3, intents[2], recipe), key: "z", at: start)

        XCTAssertEqual(history.entries(for: a).count, 4, "共用状态变化不应多出一步")
        for expected in [1.0, 0.0] {
            guard case .snapshot(let source, let target)? = history.undo(a) else { return XCTFail("expected a step") }
            XCTAssertEqual(target.adjustments.exposureEV, expected)
            XCTAssertEqual(target.sceneIntent, source.sceneIntent)
            XCTAssertEqual(target.automaticRecipe(leaving: source, live: recipe), recipe)
        }
        guard case .snapshot(_, let first)? = history.undo(a) else { return XCTFail("expected a step") }
        XCTAssertEqual(first.sceneIntent, intents[0])
    }

    func testOldHistoriesAreForgottenAndResetClearsAll() {
        // a: 3 entries, b: 2, c: 2.
        var history = VersionedUndoHistory(maximumEntries: 5)
        let c = PhotoVersionID(photoID: "/c.jpg")
        for version in [a, b, a, c] {
            let ev = history.entries(for: version).last?.snapshot.adjustments.exposureEV ?? 0
            history.record(version, from: snapshot(ev), to: snapshot(ev + 1), key: "k", at: start)
        }
        XCTAssertNotNil(history.undoTitle(for: a))
        XCTAssertNil(history.undoTitle(for: b))
        XCTAssertNotNil(history.undoTitle(for: c))
        history.recordDeletion(of: VirtualCopy(name: "x", adjustments: settings(0)), at: 0, wasActive: false,
                               photoID: a.photoID, from: a)
        history.reset()
        XCTAssertNil(history.undoTitle(for: a))
        XCTAssertNil(history.undoTitle(for: c))
    }

    func testAutomaticModeChangedElsewhereIsKept() {
        func recipe(_ style: String, reference: Double) -> AutomaticBatchRecipe {
            AutomaticBatchRecipe(styleID: style, baseline: settings(0), referenceSettings: settings(reference))
        }
        let manual = snapshot(1)
        XCTAssertEqual(manual.automaticRecipe(leaving: snapshot(2), live: recipe("soft", reference: 0)),
                       recipe("soft", reference: 0))
        var automatic = manual
        automatic.automaticRecipe = recipe("soft", reference: 1)
        // The step itself switched the mode on, so undoing it switches it off.
        XCTAssertNil(manual.automaticRecipe(leaving: automatic, live: recipe("soft", reference: 1)))
        // Same mode: the reference recorded with the adjustments wins.
        XCTAssertEqual(automatic.automaticRecipe(leaving: automatic, live: recipe("soft", reference: 7)),
                       recipe("soft", reference: 1))
    }
}
