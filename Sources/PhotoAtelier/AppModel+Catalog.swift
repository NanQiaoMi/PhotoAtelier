import Foundation
import PhotoCore

/// Saving and restoring per-photo records (ADR-016, ADR-019).
extension AppModel {
    // MARK: - P1-D Library Persistence (Non-destructive attribute catalog)

    /// Returns a note to append to the status when files with saved edits were
    /// changed by another app; empty otherwise.
    func restoreCatalogAttributes(for items: inout [PhotoItem], root: URL) -> String {
        // Edits that are not on disk yet are newer than the catalog. Overlaying them
        // avoids waiting for a save on the main thread, and also keeps them when
        // saving keeps failing. Must be read before the catalog.
        let unsaved = catalogSaver.pendingPhotos(forRoot: root) ?? []
        defer { Self.overlay(unsaved, onto: &items) }
        let catalog: FolderCatalog
        do {
            let loaded = try libraryIndex.loadCatalogPreservingCorruption(forRoot: root)
            catalog = loaded.catalog
            unreadableCatalogRoot = nil
            if let backup = loaded.corruptBackup { reportCorruptCatalog(backup) }
        } catch {
            unreadableCatalogRoot = root.standardizedFileURL
            errorMessage = "无法读取此文件夹已保存的评级与调整，本次修改不会写入，以免覆盖原有记录。请检查磁盘权限后重新打开文件夹。\n\(error.localizedDescription)"
            return ""
        }
        let changedFiles = PhotoLibraryIndex.restore(&items, from: catalog, root: root)
        return changedFiles == 0 ? "" : " · \(changedFiles) 张照片的文件已被改动，沿用原有标记与调整"
    }

    static func overlay(_ unsaved: [PhotoItem], onto items: inout [PhotoItem]) {
        guard !unsaved.isEmpty else { return }
        let byURL = Dictionary(unsaved.map { ($0.url.standardizedFileURL, $0) }, uniquingKeysWith: { $1 })
        for i in items.indices {
            guard let photo = byURL[items[i].url.standardizedFileURL] else { continue }
            items[i].rating = photo.rating
            items[i].isRejected = photo.isRejected
            items[i].isFlagged = photo.isFlagged
            items[i].colorLabel = photo.colorLabel
            items[i].qualityReport = photo.qualityReport
            items[i].adjustments = photo.adjustments
            items[i].lutIdentifier = photo.lutIdentifier
            items[i].virtualCopies = photo.virtualCopies
        }
    }

    func saveCatalogDebounced() {
        guard let root = inputRoot, root.standardizedFileURL != unreadableCatalogRoot else { return }
        catalogSaver.schedule(photos: photos, root: root)
    }

    /// Writes all pending catalog saves and waits for them, so only use it when
    /// quitting. Returns the first error, if any folder could not be saved.
    @discardableResult
    func flushCatalog() -> Error? {
        var firstError: Error?
        for outcome in catalogSaver.flush() {
            reportCatalogOutcome(outcome)
            if case .failure(let error) = outcome.result, firstError == nil { firstError = error }
        }
        return firstError
    }

    func reportCatalogOutcome(_ outcome: CatalogSaveCoordinator.Outcome) {
        switch outcome.result {
        case .success(let backup):
            failedCatalogRoots.remove(outcome.root)
            if let backup { reportCorruptCatalog(backup) }
        case .failure(let error):
            status = "评级与调整保存失败：\(error.localizedDescription)"
            // Every slider tick schedules a save; one alert per failure streak is enough.
            if failedCatalogRoots.insert(outcome.root).inserted { errorMessage = status }
        }
    }

    private func reportCorruptCatalog(_ backup: URL) {
        errorMessage = "此文件夹的评级与调整记录已损坏，无法读取。原文件已备份，没有被覆盖：\n\(backup.path)"
    }

    /// Writes the live editor state to the version being edited (master or copy).
    func persistLiveVersion() {
        guard !loadingVersion, let selectedID,
              let index = photos.firstIndex(where: { $0.id == selectedID }) else { return }
        photos[index].storeActiveVersion(adjustments: adjustments, lutIdentifier: selectedLUT)
        saveCatalogDebounced()
    }

    /// Call before changing a photo's active version, so the one being left keeps its
    /// own edits. A master without stored edits gets the folder recipe it is showing,
    /// never those of an active copy; left empty, it would inherit the copy's edits
    /// from the editor when switching back.
    func preserveVersionBeingLeft(at index: Int) {
        if photos[index].id == selectedID {
            persistLiveVersion()
        } else if photos[index].adjustments == nil {
            photos[index].adjustments = adjustments
            photos[index].lutIdentifier = selectedLUT
        }
    }

    /// Loads the selected photo's active version into the editor without recording
    /// undo steps or writing half-loaded state back. A photo without its own
    /// adjustments keeps the current folder recipe.
    func loadActiveVersion() {
        defer { refreshUndoAvailability() }
        guard let photo = selectedPhoto, let stored = photo.effectiveAdjustments else { return }
        let wasSuppressed = undoSuppressed
        undoSuppressed = true
        loadingVersion = true
        adjustments = stored
        if photo.activeCopy != nil {
            selectedLUT = photo.effectiveLUTIdentifier ?? "none"
        } else if let lut = photo.lutIdentifier {
            selectedLUT = lut
        }
        loadingVersion = false
        undoSuppressed = wasSuppressed
    }
}
