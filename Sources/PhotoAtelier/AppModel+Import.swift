import AppKit
import PhotoCore

/// Opening folders and files.
extension AppModel {
    func chooseInput() {
        let panel = NSOpenPanel()
        panel.title = "打开照片或文件夹"
        panel.canChooseDirectories = true; panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.prompt = "导入"
        // No allowedContentTypes filter on purpose: some RAW/AVIF extensions map to
        // dynamic UTIs on macOS 13, and a filter would hide files the decoder can
        // actually read. Unsupported picks are reported one by one instead.
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        importSelection(panel.urls)
    }

    func loadFolder(_ url: URL) {
        guard !batchRunning else { return }
        prepareLibraryTransition()
        inputRoot = url
        photos = []; selectedID = nil; beforeImage = nil; afterImage = nil; thumbnails = [:]
        reloadFolder()
    }

    /// Clears per-photo state before the library root changes. Extracted from
    /// `loadFolder` so a multi-select import can replace the library without a full
    /// folder rescan; the reset sequence itself is unchanged.
    private func prepareLibraryTransition() {
        // A different library starts a new editing session: snapshots captured
        // for the previous photos must not be undone onto the new selection.
        resetUndoHistory()
        // Import issues belong to the previous selection; never leave a stale
        // "N items were not imported" hint on the new library.
        importIssues = []
        closeNativeInspection()
        nativeInspectionRegion = .init()
        cancelMaskInteraction()
        cancelLiquifyStroke()
        liquifyBrushActive = false
        cancelRepairStroke()
        repairBrushActive = false
        repairCloneSource = nil
        maskOverlayImage = nil; maskInspection = nil
        resetStylePreviews()
        regionalSuggestions = []
        invalidatePortraitDetection()
        pendingPreview?.cancel(); previewToken?.cancel(); previewGate.invalidate()
        previewBusy = false; previewReport = .init(); histogram = Array(repeating: 0, count: 64)
        invalidateAnalysis()
        // Culling session state belongs to the previous library: cancel any
        // in-flight auto-cull and return the filter to "all" (ratings live on the
        // replaced PhotoItem values, so they disappear with the library).
        autoCullToken?.cancel()
        autoCullToken = nil
        autoCullBusy = false
        autoCullProgress = 0
        cullFilter = .all
        stopDeliveryServer()
    }

    /// Imports explicitly opened or dropped files and folders off the main thread.
    /// Folders honor the recursive setting; files are validated by
    /// `PhotoSelection.resolve`. An import inside the already-open folder extends
    /// the library with de-duplication (a second import), anything else replaces
    /// the library root. Rejected inputs are collected per item and never abort the
    /// accepted photos. The scan generation token keeps repeated imports ordered.
    func importSelection(_ urls: [URL], extraIssues: [String] = []) {
        guard !batchRunning, !urls.isEmpty else {
            if !extraIssues.isEmpty { reportImportFailure(extraIssues.joined(separator: "\n")) }
            return
        }
        let inputs = urls.map { $0.standardizedFileURL }
        let generation = UUID(); scanGeneration = generation
        let carriedIssues = extraIssues
        scanning = true; importIssues = carriedIssues
        status = "正在导入所选项目…"
        let recursive = exportSettings.recursive
        let currentRoot = inputRoot
        scanQueue.async { [weak self] in
            guard let self = self else { return }
            var directoryURLs: [URL] = []
            var fileURLs: [URL] = []
            var issues: [String] = []
            for url in inputs {
                guard url.isFileURL else {
                    issues.append("\(url.absoluteString)：只支持本地文件")
                    continue
                }
                do {
                    let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                    if values.isSymbolicLink == true {
                        issues.append("\(url.lastPathComponent)：不跟随符号链接，已跳过")
                    } else if values.isDirectory == true {
                        directoryURLs.append(url)
                    } else {
                        fileURLs.append(url)
                    }
                } catch {
                    issues.append("\(url.lastPathComponent)：无法读取文件属性：\(error.localizedDescription)")
                }
            }

            var scannedURLs: [URL] = []
            for directory in directoryURLs {
                do {
                    scannedURLs += try PhotoLoader.scan(folder: directory, recursive: recursive).map(\.url)
                } catch {
                    issues.append("\(directory.lastPathComponent)：\(error.localizedDescription)")
                }
            }
            let resolved = PhotoSelection.resolve(fileURLs: fileURLs)
            issues += resolved.issues.map { "\($0.url.lastPathComponent)：\($0.message)" }
            let importRoot = PhotoSelection.commonRoot(
                of: directoryURLs + resolved.items.map { $0.url.deletingLastPathComponent() }
            )

            DispatchQueue.main.async {
                guard self.scanGeneration == generation else { return }
                self.scanning = false
                let allIssues = carriedIssues + issues
                self.importIssues = allIssues
                defer {
                    if !allIssues.isEmpty {
                        self.errorMessage = "以下 \(allIssues.count) 个项目未导入：\n" + allIssues.joined(separator: "\n")
                    }
                }
                guard let root = importRoot else {
                    self.status = allIssues.isEmpty ? "没有可导入的照片。" : "没有可导入的照片，请查看未导入原因。"
                    return
                }
                let importedURLs = scannedURLs + resolved.items.map(\.url)
                if PhotoSelection.shouldAppend(incomingRoot: root, currentRoot: currentRoot) {
                    // Re-base to the open library root, not the dropped subfolder, so
                    // `relativePath` (used for batch output naming) stays stable.
                    let libraryRoot = currentRoot ?? root
                    let incoming = PhotoSelection.items(fileURLs: importedURLs, root: libraryRoot)
                    var merged = PhotoSelection.merge(existing: self.photos, incoming: incoming)
                    let changeNote = self.restoreCatalogAttributes(for: &merged, root: libraryRoot)
                    let added = merged.count - self.photos.count
                    self.photos = merged
                    self.status = added > 0
                        ? "已追加 \(added) 张照片 · 共 \(merged.count) 张 · 原图保持不变\(changeNote)"
                        : "没有新增照片；重复或不支持的项目已记录。\(changeNote)"
                    if self.selectedID == nil, let first = merged.first { self.selectPhoto(first) }
                } else {
                    var incoming = PhotoSelection.items(fileURLs: importedURLs, root: root)
                    let changeNote = self.restoreCatalogAttributes(for: &incoming, root: root)
                    self.prepareLibraryTransition()
                    self.inputRoot = root
                    self.photos = incoming
                    self.selectedID = incoming.first?.id
                    self.selectedIDs = incoming.first.map { [$0.id] } ?? []
                    self.loadActiveVersion()
                    self.beforeImage = nil; self.afterImage = nil; self.thumbnails = [:]
                    self.status = incoming.isEmpty
                        ? "所选项目中没有被支持的照片。"
                        : "已载入 \(incoming.count) 张照片 · \(root.lastPathComponent) · 原图保持不变\(changeNote)"
                    self.requestPreview(immediate: true)
                }
            }
        }
    }

    /// Re-opens the per-item import report in the alert; used by the library panel.
    func reviewImportIssues() {
        guard !importIssues.isEmpty else { return }
        errorMessage = "以下 \(importIssues.count) 个项目未导入：\n" + importIssues.joined(separator: "\n")
    }

    /// Records a drop that never produced a usable file URL (for example a text
    /// selection or an unreadable provider) so drag-and-drop failures stay visible.
    func reportImportFailure(_ message: String) {
        importIssues.append(message)
        errorMessage = "以下 \(importIssues.count) 个项目未导入：\n" + importIssues.joined(separator: "\n")
    }

    func reloadFolder() {
        guard let root = inputRoot, !batchRunning else { return }
        nativeInspection.cancel()
        regionalSuggestions = []
        // A rescan replaces the selection, so previous per-item import failures
        // are no longer relevant (W1 review nit F2).
        importIssues = []
        let generation = UUID(); scanGeneration = generation
        let recursive = exportSettings.recursive
        scanning = true; status = "正在扫描照片…"
        scanQueue.async { [weak self] in
            let result = Result { try PhotoLoader.scan(folder: root, recursive: recursive) }
            DispatchQueue.main.async {
                guard let self = self, self.scanGeneration == generation else { return }
                self.scanning = false
                switch result {
                case .success(let items):
                    var restoredItems = items
                    let changeNote = self.restoreCatalogAttributes(for: &restoredItems, root: root)
                    // The active version is session state; a rescan must not reset it.
                    let activeCopies = self.photos.reduce(into: [String: UUID]()) { $0[$1.id] = $1.activeCopyID }
                    for i in restoredItems.indices {
                        restoredItems[i].activeCopyID = activeCopies[restoredItems[i].id]
                    }
                    self.photos = restoredItems
                    if !restoredItems.contains(where: { $0.id == self.selectedID }) {
                        self.selectedID = restoredItems.first?.id
                    }
                    self.selectedIDs = self.selectedID.map { [$0] } ?? []
                    self.loadActiveVersion()
                    self.status = restoredItems.isEmpty ? "此文件夹中没有支持的照片。" : "已载入 \(restoredItems.count) 张照片 · 原图保持不变\(changeNote)"
                    self.requestPreview(immediate: true)
                case .failure(let error): self.present(error)
                }
            }
        }
    }
}
