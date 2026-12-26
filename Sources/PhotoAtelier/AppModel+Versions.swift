import Foundation
import PhotoCore

/// Copying edits between photos, and virtual copies.
extension AppModel {
    // MARK: - P2-K: Selective Adjustments Copy & Multi-Photo Batch Sync

    /// Copies adjustments and LUT identifier from currently selected photo to clipboard.
    func copyAdjustments() {
        copiedAdjustments = adjustments
        copiedLUT = selectedLUT
        let name = selectedPhoto?.url.lastPathComponent ?? "当前照片"
        status = "已复制调整参数（\(name)）"
    }

    /// Pastes copied adjustments to currently selected photos using the specified or default sync options.
    func pasteAdjustments(options: AdjustmentSyncOptions = .allAdjustments) {
        guard let source = copiedAdjustments else {
            status = "剪贴板无有效调整参数，请先使用 复制调整参数。"
            return
        }
        let targetIDs = selectedIDs.isEmpty ? (selectedID.map { [$0] } ?? []) : Array(selectedIDs)
        guard !targetIDs.isEmpty else { return }

        syncAdjustments(source: source, sourceLUT: copiedLUT, targetIDs: targetIDs, options: options, actionTitle: "粘贴调整参数")
    }

    /// Synchronizes source adjustments into multiple target photos with granular options.
    /// ⌘Z right afterwards restores all of them; later, each photo undoes its own step.
    func syncAdjustments(
        source: AdjustmentSettings,
        sourceLUT: String?,
        targetIDs: [String],
        options: AdjustmentSyncOptions,
        actionTitle: String = "同步调整参数"
    ) {
        guard !targetIDs.isEmpty else { return }

        let targets = Set(targetIDs)
        let selectedIsTarget = selectedID.map(targets.contains) ?? false
        if selectedIsTarget { persistLiveVersion() }
        // Collected in a copy, so that the library is published once and not per photo.
        var updated = photos
        var synced: [VersionedUndoHistory.SyncedVersion] = []
        for idx in updated.indices where targets.contains(updated[idx].id) {
            let before = updated[idx].activeStoredEdits
            let current = before.adjustments ?? adjustments
            let currentLUT = before.lutIdentifier ?? selectedLUT
            var targetLUT = currentLUT
            let merged = AdjustmentSyncEngine.merge(
                source: source,
                into: current,
                options: options,
                sourceLUT: sourceLUT,
                targetLUT: &targetLUT
            )
            updated[idx].storeActiveVersion(adjustments: merged, lutIdentifier: targetLUT)
            let after = updated[idx].activeStoredEdits
            guard before != after else { continue }
            synced.append(.init(
                change: .init(version: updated[idx].activeVersionID, before: before, after: after),
                base: undoSnapshot(current, lutID: currentLUT),
                result: undoSnapshot(merged, lutID: targetLUT)))
        }
        photos = updated
        thumbnails = thumbnails.filter { !targets.contains($0.key) }
        undoHistory.recordSync(synced, from: currentVersionID, at: Date())
        refreshUndoAvailability()

        // If currently displayed photo is in the synced targets, update live active adjustments
        if selectedIsTarget {
            loadActiveVersion()
            requestPreview(immediate: true)
        }

        saveCatalogDebounced()
        status = "已向 \(targetIDs.count) 张照片\(actionTitle)"
    }

    // MARK: - P2-L: Virtual Copies & Version Branching

    /// Creates a new virtual copy derived from the given or selected photo.
    @discardableResult
    func createVirtualCopy(for photoID: String? = nil, name: String? = nil) -> VirtualCopy? {
        let targetID = photoID ?? selectedID
        guard let targetID, let idx = photos.firstIndex(where: { $0.id == targetID }) else { return nil }

        // Determine base adjustments and LUT to duplicate
        let baseAdjustments: AdjustmentSettings
        let baseLUT: String?
        if targetID == selectedID {
            baseAdjustments = adjustments
            baseLUT = selectedLUT
        } else {
            baseAdjustments = photos[idx].effectiveAdjustments ?? adjustments
            baseLUT = photos[idx].effectiveLUTIdentifier ?? selectedLUT
        }

        preserveVersionBeingLeft(at: idx)

        let copyCount = photos[idx].virtualCopies.count
        let copyName = name ?? "版本 \(copyCount + 1)"
        let newCopy = VirtualCopy(
            id: UUID(),
            name: copyName,
            adjustments: baseAdjustments,
            lutIdentifier: baseLUT,
            createdAt: Date()
        )

        addVirtualCopy(newCopy, at: idx)

        saveCatalogDebounced()
        status = "已创建虚拟副本：\(newCopy.name)"
        if targetID == selectedID {
            requestPreview(immediate: true)
        }
        return newCopy
    }

    /// Appends and activates a new copy. ⌘Z right afterwards removes it again.
    private func addVirtualCopy(_ copy: VirtualCopy, at index: Int) {
        let previousCopyID = photos[index].activeCopy?.id
        photos[index].virtualCopies.append(copy)
        photos[index].activeCopyID = copy.id
        thumbnails.removeValue(forKey: photos[index].id)
        undoHistory.recordCreation(of: copy, at: photos[index].virtualCopies.count - 1,
                                   previousCopyID: previousCopyID, photoID: photos[index].id,
                                   from: currentVersionID)
        refreshUndoAvailability()
    }

    /// Switches the active version of a photo to a specific virtual copy (or nil for master).
    func selectVirtualCopy(_ copyID: UUID?, for photoID: String? = nil) {
        let targetID = photoID ?? selectedID
        guard let targetID, let idx = photos.firstIndex(where: { $0.id == targetID }) else { return }

        preserveVersionBeingLeft(at: idx)

        photos[idx].activeCopyID = copyID
        thumbnails.removeValue(forKey: targetID)

        if targetID == selectedID {
            loadActiveVersion()
            status = photos[idx].activeCopy.map { "已切换至虚拟副本：\($0.name)" } ?? "已切换至原图主版本"
            requestPreview(immediate: true)
        }

        saveCatalogDebounced()
    }

    /// Duplicates an existing virtual copy into a new branched copy.
    @discardableResult
    func duplicateVirtualCopy(_ copyID: UUID, for photoID: String? = nil) -> VirtualCopy? {
        let targetID = photoID ?? selectedID
        guard let targetID, let idx = photos.firstIndex(where: { $0.id == targetID }) else { return nil }
        preserveVersionBeingLeft(at: idx)
        guard let sourceCopy = photos[idx].virtualCopies.first(where: { $0.id == copyID }) else { return nil }

        let newName = "\(sourceCopy.name) 副本"
        let branchedCopy = VirtualCopy(
            id: UUID(),
            name: newName,
            adjustments: sourceCopy.adjustments,
            lutIdentifier: sourceCopy.lutIdentifier,
            createdAt: Date()
        )

        addVirtualCopy(branchedCopy, at: idx)

        saveCatalogDebounced()
        status = "已复制虚拟副本：\(branchedCopy.name)"
        if targetID == selectedID {
            loadActiveVersion()
            requestPreview(immediate: true)
        }
        return branchedCopy
    }

    /// Renames an existing virtual copy.
    func renameVirtualCopy(_ copyID: UUID, newName: String, for photoID: String? = nil) {
        let targetID = photoID ?? selectedID
        guard let targetID, let idx = photos.firstIndex(where: { $0.id == targetID }),
              let copyIdx = photos[idx].virtualCopies.firstIndex(where: { $0.id == copyID }) else { return }

        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        photos[idx].virtualCopies[copyIdx].name = trimmed
        undoHistory.renameCopy(copyID, to: trimmed)
        refreshUndoAvailability()
        saveCatalogDebounced()
        status = "已重命名副本为：\(trimmed)"
    }

    /// Deletes a virtual copy. ⌘Z right afterwards brings it back with its edits.
    func deleteVirtualCopy(_ copyID: UUID, for photoID: String? = nil) {
        let targetID = photoID ?? selectedID
        guard let targetID, let idx = photos.firstIndex(where: { $0.id == targetID }),
              let copyIdx = photos[idx].virtualCopies.firstIndex(where: { $0.id == copyID }) else { return }

        let wasActive = photos[idx].activeCopyID == copyID
        let deleted = photos[idx].virtualCopies.remove(at: copyIdx)
        if wasActive { photos[idx].activeCopyID = nil }
        thumbnails.removeValue(forKey: targetID)
        undoHistory.recordDeletion(of: deleted, at: copyIdx, wasActive: wasActive,
                                   photoID: targetID, from: currentVersionID)
        refreshUndoAvailability()

        if targetID == selectedID, wasActive {
            loadActiveVersion()
            requestPreview(immediate: true)
        }

        saveCatalogDebounced()
        status = "已删除虚拟副本：\(deleted.name)；可立即按 ⌘Z 找回。"
    }

    func promptRenameActiveVirtualCopy(for photoID: String? = nil) {
        guard let photo = photos.first(where: { $0.id == photoID ?? selectedID }),
              let copy = photo.activeCopy else { return }
        renameTarget = photo.activeVersionID
        renameCopyNewName = copy.name
        showRenameCopyAlert = true
    }

    func confirmRenameActiveVirtualCopy() {
        guard let target = renameTarget, let copyID = target.copyID else { return }
        renameVirtualCopy(copyID, newName: renameCopyNewName, for: target.photoID)
        renameTarget = nil
        renameCopyNewName = ""
    }
}
