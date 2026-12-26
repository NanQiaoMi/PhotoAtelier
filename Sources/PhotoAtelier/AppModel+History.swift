import Foundation
import PhotoCore

/// Undo, redo and history (ADR-017).
extension AppModel {
    // MARK: - Undo / redo

    func undoSnapshot(_ adjustments: AdjustmentSettings, lutID: String) -> UndoSnapshot {
        UndoSnapshot(adjustments: adjustments, lutID: lutID,
                     lutColorSpace: adjustments.lutColorSpace,
                     automaticRecipe: automaticRecipe, sceneIntent: sceneIntent)
    }

    var currentUndoSnapshot: UndoSnapshot { undoSnapshot(adjustments, lutID: selectedLUT) }

    /// Undo steps belong to the version on screen; each photo and copy has its own.
    var currentVersionID: PhotoVersionID? { selectedPhoto?.activeVersionID }

    func recordUndoStep(from base: UndoSnapshot, key: String) {
        undoHistory.record(currentVersionID, from: base, to: currentUndoSnapshot, key: key, at: Date())
        refreshUndoAvailability()
    }

    func recordUndoAdjustmentChange(from previous: AdjustmentSettings) {
        guard !undoSuppressed else { return }
        guard let key = adjustments.undoEditKey(comparedTo: previous) else { return }
        recordUndoStep(from: undoSnapshot(previous, lutID: selectedLUT), key: key)
    }

    func recordUndoLookChange(previousLUT: String) {
        guard !undoSuppressed, previousLUT != selectedLUT else { return }
        recordUndoStep(from: undoSnapshot(adjustments, lutID: previousLUT), key: "look.lutIdentifier")
    }

    /// Runs a command that touches several properties as one undo step.
    func performUndoableEdit(_ key: String, _ body: () -> Void) {
        guard !undoSuppressed else { body(); return }
        let previous = currentUndoSnapshot
        undoSuppressed = true
        body()
        undoSuppressed = false
        recordUndoStep(from: previous, key: key)
    }

    func refreshUndoAvailability() {
        let version = currentVersionID
        let undo = undoHistory.undoTitle(for: version), redo = undoHistory.redoTitle(for: version)
        if undoTitle != undo { undoTitle = undo }
        if redoTitle != redo { redoTitle = redo }
    }

    func resetUndoHistory() {
        undoHistory.reset()
        refreshUndoAvailability()
    }

    /// Restores one snapshot as a whole. It must not record a new step and must not
    /// leave an automatic baseline from a different state in place, so analysis is
    /// re-run instead of showing proposals measured against the old baseline.
    private func restoreUndoSnapshot(_ snapshot: UndoSnapshot, leaving source: UndoSnapshot) {
        undoSuppressed = true
        if adjustments != snapshot.adjustments { adjustments = snapshot.adjustments }
        let lutID = lutOptions.contains { $0.id == snapshot.lutID } ? snapshot.lutID : "none"
        if selectedLUT != lutID { selectedLUT = lutID }
        let automatic = snapshot.automaticRecipe(leaving: source, live: automaticRecipe)
        if automaticRecipe != automatic { automaticRecipe = automatic }
        // Shared by all photos as well: only a step that changed it may restore it.
        if source.sceneIntent != snapshot.sceneIntent { sceneIntent = snapshot.sceneIntent }
        undoSuppressed = false
        finishHistoryRestore()
    }

    private func finishHistoryRestore() {
        reconcileReferenceColorSource(restoredProfile: adjustments.referenceColor?.profile,
                                      label: "profile（历史恢复）")
        if let selected = selectedMask, !adjustments.masks.contains(where: { $0.id == selected }) {
            selectedMask = adjustments.masks.last?.id
        }
        cancelMaskInteraction(); maskOverlayImage = nil; maskInspection = nil
        invalidateAnalysis()
        refreshUndoAvailability()
        requestPreview(immediate: true)
    }

    func undo() {
        guard !batchRunning else { return }
        restore(undoHistory.undo(currentVersionID), undoing: true)
    }

    func redo() {
        guard !batchRunning else { return }
        restore(undoHistory.redo(currentVersionID), undoing: false)
    }

    func restore(_ step: VersionedUndoHistory.Step?, undoing: Bool) {
        let verb = undoing ? "已撤销" : "已重做"
        switch step {
        case .snapshot(let source, let target):
            restoreUndoSnapshot(target, leaving: source)
            status = "\(verb)上一步编辑。"
        case .library(let edit):
            restoreLibraryEdit(edit, undoing: undoing)
            status = "\(verb)\(edit.title)。"
        case nil:
            break
        }
    }

    /// Undoes or redoes an edit that is not limited to the version on screen.
    private func restoreLibraryEdit(_ edit: LibraryEdit, undoing: Bool) {
        edit.apply(to: &photos, undoing: undoing)
        let affected = edit.photoIDs
        thumbnails = thumbnails.filter { !affected.contains($0.key) }
        // Bringing back or removing the active copy changes the version on screen.
        undoHistory.followLibraryEdit(to: currentVersionID)
        if let selectedID, affected.contains(selectedID) {
            cancelLiquifyStroke()
            cancelRepairStroke()
            loadActiveVersion()
            finishHistoryRestore()
        } else {
            refreshUndoAvailability()
        }
        saveCatalogDebounced()
    }

    // MARK: - History stack inspection and jumping (P1-D)

    var historyEntries: [UndoHistory.Entry] { undoHistory.entries(for: currentVersionID) }
    var currentHistoryIndex: Int { undoHistory.currentIndex(for: currentVersionID) }

    func jumpToHistory(at index: Int) {
        guard !batchRunning else { return }
        guard case .snapshot(let source, let target)? = undoHistory.jump(currentVersionID, to: index) else { return }
        restoreUndoSnapshot(target, leaving: source)
        let entries = historyEntries
        let title = entries.indices.contains(index) ? entries[index].title : "历史记录"
        status = "已跳转至历史记录：\(title)。"
    }

    func resetAdjustments() {
        performUndoableEdit("settings.reset") {
            sceneIntent = .automatic
            regionalSuggestions = []
            automaticRecipe = nil; invalidateAnalysis()
            cancelMaskInteraction(); maskOverlayImage = nil; maskInspection = nil
            adjustments = .init(); selectedLUT = "none"; selectedMask = nil; drawingMask = false
            referenceColorThumbnail = nil
            referenceColorThumbnailProfile = nil
            referenceColorSourceName = nil
        }
        requestPreview(immediate: true)
    }
}
