import Foundation

/// Identifies one editable version of a photo: the master (`copyID == nil`) or a virtual copy.
public struct PhotoVersionID: Hashable {
    public let photoID: String
    public let copyID: UUID?

    public init(photoID: String, copyID: UUID? = nil) {
        self.photoID = photoID
        self.copyID = copyID
    }
}

/// The edits stored for one version. `adjustments == nil` means that the photo still
/// follows the folder recipe, which undo has to restore as such.
public struct StoredEdits: Equatable {
    public var adjustments: AdjustmentSettings?
    public var lutIdentifier: String?

    public init(adjustments: AdjustmentSettings?, lutIdentifier: String?) {
        self.adjustments = adjustments
        self.lutIdentifier = lutIdentifier
    }
}

public extension PhotoItem {
    var activeVersionID: PhotoVersionID { PhotoVersionID(photoID: id, copyID: activeCopy?.id) }

    /// The active version's own edits, without falling back to another version.
    var activeStoredEdits: StoredEdits {
        StoredEdits(adjustments: effectiveAdjustments, lutIdentifier: effectiveLUTIdentifier)
    }
}

/// An edit that reaches beyond the version on screen and is undone as a whole.
public enum LibraryEdit {
    public struct Change {
        public let version: PhotoVersionID
        public let before: StoredEdits
        public let after: StoredEdits

        public init(version: PhotoVersionID, before: StoredEdits, after: StoredEdits) {
            self.version = version
            self.before = before
            self.after = after
        }
    }

    case sync([Change])
    /// `previousCopyID` is the version that was active before (nil for the master).
    case createCopy(photoID: String, copy: VirtualCopy, index: Int, previousCopyID: UUID?)
    case deleteCopy(photoID: String, copy: VirtualCopy, index: Int, wasActive: Bool)

    public var title: String {
        switch self {
        case .sync(let changes): return "批量同步（\(changes.count) 张）"
        case .createCopy(_, let copy, _, _): return "新建副本“\(copy.name)”"
        case .deleteCopy(_, let copy, _, _): return "删除副本“\(copy.name)”"
        }
    }

    public var photoIDs: Set<String> {
        switch self {
        case .sync(let changes): return Set(changes.map(\.version.photoID))
        case .createCopy(let photoID, _, _, _), .deleteCopy(let photoID, _, _, _): return [photoID]
        }
    }

    /// Undoes or redoes the edit. Photos or copies that no longer exist are skipped.
    public func apply(to photos: inout [PhotoItem], undoing: Bool) {
        switch self {
        case .sync(let changes):
            let indices = Dictionary(photos.indices.map { (photos[$0].id, $0) }, uniquingKeysWith: { first, _ in first })
            for change in changes {
                guard let index = indices[change.version.photoID] else { continue }
                let edits = undoing ? change.before : change.after
                if let copyID = change.version.copyID {
                    guard let copy = photos[index].virtualCopies.firstIndex(where: { $0.id == copyID }),
                          let adjustments = edits.adjustments else { continue }
                    photos[index].virtualCopies[copy].adjustments = adjustments
                    photos[index].virtualCopies[copy].lutIdentifier = edits.lutIdentifier
                } else {
                    photos[index].adjustments = edits.adjustments
                    photos[index].lutIdentifier = edits.lutIdentifier
                }
            }
        case .createCopy(let photoID, let copy, let position, let previousCopyID):
            guard let index = photos.firstIndex(where: { $0.id == photoID }) else { return }
            if undoing {
                Self.remove(copy, from: &photos[index], activating: previousCopyID)
            } else {
                Self.insert(copy, at: position, into: &photos[index], activating: true)
            }
        case .deleteCopy(let photoID, let copy, let position, let wasActive):
            guard let index = photos.firstIndex(where: { $0.id == photoID }) else { return }
            if undoing {
                Self.insert(copy, at: position, into: &photos[index], activating: wasActive)
            } else {
                Self.remove(copy, from: &photos[index], activating: nil)
            }
        }
    }

    private static func insert(_ copy: VirtualCopy, at position: Int, into photo: inout PhotoItem, activating: Bool) {
        photo.virtualCopies.removeAll { $0.id == copy.id }
        photo.virtualCopies.insert(copy, at: min(position, photo.virtualCopies.count))
        if activating { photo.activeCopyID = copy.id }
    }

    private static func remove(_ copy: VirtualCopy, from photo: inout PhotoItem, activating fallback: UUID?) {
        photo.virtualCopies.removeAll { $0.id == copy.id }
        if photo.activeCopyID == copy.id { photo.activeCopyID = fallback }
    }
}

/// Keeps a separate `UndoHistory` for every photo version, so undo can never put one
/// photo's edits onto another.
///
/// The latest library edit can additionally be undone and redone as a whole, as long
/// as no other edit, undo or redo happened since and the version it was made from is
/// on screen. After that, each synced photo still has the step in its own history.
///
/// Callers pass the version on screen, or nil when no photo is selected. Use from one
/// thread; nothing is locked.
public struct VersionedUndoHistory {
    public enum Step {
        /// Restore `target`; `source` is the recorded state being left.
        case snapshot(source: UndoSnapshot, target: UndoSnapshot)
        case library(LibraryEdit)
    }

    public struct SyncedVersion {
        let change: LibraryEdit.Change
        let base: UndoSnapshot
        let result: UndoSnapshot

        public init(change: LibraryEdit.Change, base: UndoSnapshot, result: UndoSnapshot) {
            self.change = change
            self.base = base
            self.result = result
        }
    }

    private struct LatestLibraryEdit {
        var edit: LibraryEdit
        let origin: PhotoVersionID?
        /// Versions that got a step of their own, which has to move along.
        let steps: [PhotoVersionID]
        var undone = false
    }

    private let maximumEntries: Int
    private var histories: [PhotoVersionID?: UndoHistory] = [:]
    private var lastUse: [PhotoVersionID?: Int] = [:]
    private var useCounter = 0
    private var latest: LatestLibraryEdit?

    /// - Parameter maximumEntries: total over all versions, beyond which the least
    ///   recently edited histories are forgotten. A snapshot takes about 8 KB, so the
    ///   default stays around 40 MB.
    public init(maximumEntries: Int = 5_000) {
        self.maximumEntries = max(1, maximumEntries)
    }

    public func entries(for version: PhotoVersionID?) -> [UndoHistory.Entry] { histories[version]?.entries ?? [] }
    public func currentIndex(for version: PhotoVersionID?) -> Int { histories[version]?.currentIndex ?? -1 }

    /// Names what the next undo reverts, or nil if there is nothing to undo.
    public func undoTitle(for version: PhotoVersionID?) -> String? {
        if let edit = libraryEdit(from: version, undone: false) { return edit.title }
        guard let history = histories[version], history.canUndo else { return nil }
        return history.entries[history.currentIndex].title
    }

    /// Names what the next redo reapplies, or nil if there is nothing to redo.
    public func redoTitle(for version: PhotoVersionID?) -> String? {
        if let edit = libraryEdit(from: version, undone: true) { return edit.title }
        guard let history = histories[version], history.canRedo else { return nil }
        return history.entries[history.currentIndex + 1].title
    }

    /// Records one edit of `version`, from `base` to `result`.
    public mutating func record(_ version: PhotoVersionID?, from base: UndoSnapshot, to result: UndoSnapshot,
                                key: String, at date: Date) {
        guard push(version, from: base, to: result, key: key, at: date) else { return }
        latest = nil
        forgetOldHistories()
    }

    public mutating func recordSync(_ synced: [SyncedVersion], from origin: PhotoVersionID?, at date: Date) {
        guard !synced.isEmpty else { return }
        var steps: [PhotoVersionID] = []
        for item in synced {
            // Never merge into a preceding sync: undoing this one must remove just this one.
            histories[item.change.version]?.endCoalescing()
            if push(item.change.version, from: item.base, to: item.result, key: "adjustments.sync", at: date) {
                histories[item.change.version]?.endCoalescing()
                steps.append(item.change.version)
            }
        }
        latest = LatestLibraryEdit(edit: .sync(synced.map(\.change)), origin: origin, steps: steps)
        forgetOldHistories()
    }

    /// - Parameter origin: the version on screen after the creation.
    public mutating func recordCreation(of copy: VirtualCopy, at index: Int, previousCopyID: UUID?,
                                        photoID: String, from origin: PhotoVersionID?) {
        latest = LatestLibraryEdit(edit: .createCopy(photoID: photoID, copy: copy, index: index,
                                                     previousCopyID: previousCopyID),
                                   origin: origin, steps: [])
    }

    /// Renaming is not an undo step; redoing a creation must still keep the new name.
    public mutating func renameCopy(_ copyID: UUID, to name: String) {
        guard case .createCopy(let photoID, var copy, let index, let previousCopyID)? = latest?.edit,
              copy.id == copyID else { return }
        copy.name = name
        latest?.edit = .createCopy(photoID: photoID, copy: copy, index: index, previousCopyID: previousCopyID)
    }

    /// - Parameter origin: the version on screen after the deletion.
    public mutating func recordDeletion(of copy: VirtualCopy, at index: Int, wasActive: Bool,
                                        photoID: String, from origin: PhotoVersionID?) {
        latest = LatestLibraryEdit(edit: .deleteCopy(photoID: photoID, copy: copy, index: index, wasActive: wasActive),
                                   origin: origin, steps: [])
    }

    public mutating func undo(_ version: PhotoVersionID?) -> Step? {
        if let edit = libraryEdit(from: version, undone: false) {
            latest?.steps.forEach { histories[$0]?.undo() }
            latest?.undone = true
            return .library(edit)
        }
        return move(version) { $0.undo() }
    }

    public mutating func redo(_ version: PhotoVersionID?) -> Step? {
        if let edit = libraryEdit(from: version, undone: true) {
            latest?.steps.forEach { histories[$0]?.redo() }
            latest?.undone = false
            return .library(edit)
        }
        return move(version) { $0.redo() }
    }

    public mutating func jump(_ version: PhotoVersionID?, to index: Int) -> Step? {
        move(version) { $0.jumpTo(index: index) }
    }

    /// Updates the version a library edit belongs to, after undoing or redoing it
    /// changed which version is on screen.
    public mutating func followLibraryEdit(to version: PhotoVersionID?) {
        guard let current = latest else { return }
        latest = LatestLibraryEdit(edit: current.edit, origin: version, steps: current.steps, undone: current.undone)
    }

    public mutating func reset() {
        histories = [:]
        lastUse = [:]
        latest = nil
    }

    private func libraryEdit(from version: PhotoVersionID?, undone: Bool) -> LibraryEdit? {
        guard let latest, latest.undone == undone, latest.origin == version else { return nil }
        return latest.edit
    }

    private mutating func move(_ version: PhotoVersionID?,
                               _ body: (inout UndoHistory) -> UndoSnapshot?) -> Step? {
        guard var history = histories[version], let source = history.current,
              let target = body(&history) else { return nil }
        histories[version] = history
        latest = nil
        return .snapshot(source: source, target: target)
    }

    private mutating func push(_ version: PhotoVersionID?, from base: UndoSnapshot, to result: UndoSnapshot,
                               key: String, at date: Date) -> Bool {
        guard base != result else { return false }
        useCounter += 1
        lastUse[version] = useCounter
        histories[version]?.adoptSharedState(of: base)
        if let current = histories[version]?.current {
            // The photo changed without a recorded edit, for example through automatic
            // analysis or by following the folder recipe. Undo must return to what was
            // on screen, not to an older recorded state.
            if current.adjustments != base.adjustments || current.lutID != base.lutID {
                histories[version]?.push(base, key: UndoHistory.unrecordedKey, at: date)
            }
        } else {
            histories[version, default: UndoHistory()].push(base, key: UndoHistory.initialKey, at: date)
        }
        return histories[version, default: UndoHistory()].push(result, key: key, at: date)
    }

    private mutating func forgetOldHistories() {
        var total = histories.values.reduce(0) { $0 + $1.count }
        guard total > maximumEntries else { return }
        // The most recently edited version always keeps its history.
        for (version, _) in lastUse.sorted(by: { $0.value < $1.value }).dropLast() {
            guard total > maximumEntries else { return }
            total -= histories[version]?.count ?? 0
            histories[version] = nil
            lastUse[version] = nil
        }
    }
}

public extension UndoSnapshot {
    /// The automatic mode to use after restoring this snapshot. The mode is shared by
    /// all photos, so one that was changed while another photo was on screen stays,
    /// unless the step being undone changed the mode itself. Within the same mode the
    /// recorded recipe is restored, because its reference belongs to `adjustments`.
    func automaticRecipe(leaving source: UndoSnapshot, live: AutomaticBatchRecipe?) -> AutomaticBatchRecipe? {
        if AutomaticBatchRecipe.sameMode(source.automaticRecipe, automaticRecipe),
           !AutomaticBatchRecipe.sameMode(live, automaticRecipe) { return live }
        return automaticRecipe
    }
}

extension AutomaticBatchRecipe {
    /// Whether two recipes differ at most in the reference that belongs to one photo.
    static func sameMode(_ a: AutomaticBatchRecipe?, _ b: AutomaticBatchRecipe?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        return a.styleID == b.styleID && a.baseline == b.baseline && a.sceneIntent == b.sceneIntent
    }
}
