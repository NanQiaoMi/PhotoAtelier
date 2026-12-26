import AppKit
import CoreImage
import ImageIO
import PhotoCore

/// Selecting, rating and marking photos.
extension AppModel {
    func selectPhoto(_ photo: PhotoItem) {
        selectPhotoInternal(photo, updateMultiSelect: true)
    }

    /// A click selects a photo; with Command it adds or removes one.
    func handlePhotoClick(_ photo: PhotoItem) {
        if NSEvent.modifierFlags.contains(.command) { togglePhotoSelection(photo) } else { selectPhoto(photo) }
    }

    /// Selects the photo before or after the current one, as listed on screen.
    func selectAdjacentPhoto(by offset: Int) {
        let visible = visiblePhotos
        guard !visible.isEmpty else { return }
        guard let index = visible.firstIndex(where: { $0.id == selectedID }) else { return selectPhoto(visible[0]) }
        let target = min(visible.count - 1, max(0, index + offset))
        if target != index { selectPhoto(visible[target]) }
    }

    func togglePhotoSelection(_ photo: PhotoItem) {
        if selectedIDs.contains(photo.id) {
            selectedIDs.remove(photo.id)
            if selectedID == photo.id {
                if let nextID = selectedIDs.first, let nextPhoto = photos.first(where: { $0.id == nextID }) {
                    selectPhotoInternal(nextPhoto, updateMultiSelect: false)
                } else {
                    selectedID = nil
                    beforeImage = nil; afterImage = nil
                }
            }
        } else {
            selectedIDs.insert(photo.id)
            selectPhotoInternal(photo, updateMultiSelect: false)
        }
    }

    func selectAllPhotos() {
        selectedIDs = Set(photos.map(\.id))
        if selectedID == nil, let first = photos.first {
            selectPhotoInternal(first, updateMultiSelect: false)
        }
    }

    func clearPhotoSelection() {
        selectedIDs.removeAll()
        selectedID = nil
        beforeImage = nil; afterImage = nil
    }

    private func selectPhotoInternal(_ photo: PhotoItem, updateMultiSelect: Bool) {
        if updateMultiSelect {
            selectedIDs = [photo.id]
        }
        guard selectedID != photo.id else { return }

        // Save current adjustments for outgoing photo
        persistLiveVersion()

        nativeInspection.cancel()
        nativeInspectionRegion.center = .init(x: 0.5, y: 0.5)
        cancelMaskInteraction()
        cancelLiquifyStroke()
        liquifyBrushActive = false
        cancelRepairStroke()
        repairBrushActive = false
        repairCloneSource = nil
        maskOverlayImage = nil; maskInspection = nil
        resetStylePreviews()
        invalidatePortraitDetection()
        selectedID = photo.id

        // Load incoming photo's active virtual copy or custom adjustments without dirtying undo history
        loadActiveVersion()

        beforeImage = nil; afterImage = nil
        regionalSuggestions = []
        invalidateAnalysis()
        requestPreview(immediate: true)
    }

    func loadThumbnail(_ item: PhotoItem) {
        guard thumbnails[item.id] == nil, !thumbnailPending.contains(item.id) else { return }
        thumbnailPending.insert(item.id)
        let size = interface.usesWorkspaces ? 420 : 112
        scanQueue.async { [weak self] in
            let cg = try? PhotoLoader.thumbnail(url: item.url, maxDimension: size)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.thumbnailPending.remove(item.id)
                if let cg = cg, self.photos.contains(where: { $0.id == item.id }) {
                    if self.thumbnails.count > 256 { self.thumbnails.removeAll(keepingCapacity: true) }
                    self.thumbnails[item.id] = NSImage(cgImage: cg, size: .zero)
                }
            }
        }
    }

    // MARK: - Culling / selection (P1-C C4)

    func setCullFilter(_ filter: PhotoCullFilter) {
        cullFilter = filter
        status = filter == .all
            ? "显示全部 \(photos.count) 张照片。"
            : "当前筛选：\(filter.title)；评级/废片为会话状态，不写配方。"
    }

    func setRating(_ rating: Int, for photoID: String) {
        guard let index = photos.firstIndex(where: { $0.id == photoID }) else { return }
        photos[index].rating = PhotoSelection.clampedRating(rating)
    }

    /// 单项评级入口，供列表行与网格卡片的上下文菜单复用。
    func ratePhoto(_ rating: Int, for photoID: String) {
        guard photos.contains(where: { $0.id == photoID }) else { return }
        let clamped = PhotoSelection.clampedRating(rating)
        setRating(clamped, for: photoID)
        saveCatalogDebounced()
        status = clamped == 0 ? "已清除该照片的星级。" : "已为该照片评 \(clamped) 星。"
    }

    func rateSelectedPhoto(_ rating: Int) {
        let targets = selectedIDs.isEmpty ? (selectedID.map { [$0] } ?? []) : Array(selectedIDs)
        guard !targets.isEmpty else { return }
        let clamped = PhotoSelection.clampedRating(rating)
        for id in targets {
            setRating(clamped, for: id)
        }
        saveCatalogDebounced()
        status = targets.count > 1
            ? "已为选中的 \(targets.count) 张照片评 \(clamped) 星。"
            : (clamped == 0 ? "已清除当前照片的星级。" : "已为当前照片评 \(clamped) 星。")
    }

    func stepSelectedRating(by delta: Int) {
        guard let photo = selectedPhoto else { return }
        rateSelectedPhoto(PhotoSelection.steppedRating(photo.rating, delta: delta))
    }

    func toggleSelectedRejection() {
        let targets = selectedIDs.isEmpty ? (selectedID.map { [$0] } ?? []) : Array(selectedIDs)
        guard !targets.isEmpty else { return }
        let indices = targets.compactMap { id in photos.firstIndex(where: { $0.id == id }) }
        guard !indices.isEmpty else { return }
        let allRejected = indices.allSatisfy { photos[$0].isRejected }
        let newState = !allRejected
        for idx in indices {
            photos[idx].isRejected = newState
        }
        saveCatalogDebounced()
        status = targets.count > 1
            ? (newState ? "已将选中的 \(targets.count) 张照片标记为废片。" : "已取消选中照片的废片标记。")
            : (newState ? "已标记为废片；导出时可勾选「跳过废片」。" : "已取消废片标记。")
    }

    /// 单项废片切换；上下文菜单操作不改变当前选中集合。
    func toggleRejection(for photoID: String) {
        guard let index = photos.firstIndex(where: { $0.id == photoID }) else { return }
        photos[index].isRejected.toggle()
        saveCatalogDebounced()
        status = photos[index].isRejected
            ? "已标记为废片；导出时可勾选「跳过废片」。"
            : "已取消废片标记。"
    }

    /// G-03：色标随照片写入本地索引，不写入配方或原片。
    func setPhotoColorLabel(_ label: PhotoColorLabel, for photoID: String) {
        guard let index = photos.firstIndex(where: { $0.id == photoID }) else { return }
        applyColorLabel(label, to: [index])
        status = label == .none
            ? "已清除该照片的色标。"
            : "已为该照片设置色标「\(label.title)」。"
    }

    func setColorLabelForSelection(_ label: PhotoColorLabel) {
        let targets = cullingTargetIndices
        guard !targets.isEmpty else { return }
        applyColorLabel(label, to: targets)
        if targets.count > 1 {
            status = label == .none
                ? "已清除选中的 \(targets.count) 张照片色标。"
                : "已为选中的 \(targets.count) 张照片设置色标「\(label.title)」。"
        } else {
            status = label == .none
                ? "已清除当前照片的色标。"
                : "已为当前照片设置色标「\(label.title)」。"
        }
    }

    private func applyColorLabel(_ label: PhotoColorLabel, to indices: [Int]) {
        updatePhotos(at: indices) { $0.colorLabel = label }
    }

    /// 在副本上改完再一次性发布，避免批量标记时逐张刷新界面。
    private func updatePhotos(at indices: [Int], _ change: (inout PhotoItem) -> Void) {
        var updated = photos
        for index in indices { change(&updated[index]) }
        photos = updated
        saveCatalogDebounced()
    }

    /// G-03：旗标随照片写入本地索引，不写入配方或原片。
    func togglePhotoFlag(for photoID: String) {
        guard let index = photos.firstIndex(where: { $0.id == photoID }) else { return }
        updatePhotos(at: [index]) { $0.isFlagged.toggle() }
        status = photos[index].isFlagged ? "已为该照片添加旗标。" : "已取消该照片的旗标。"
    }

    func toggleSelectedPhotoFlags() {
        let targets = cullingTargetIndices
        guard !targets.isEmpty else { return }
        if targets.allSatisfy({ photos[$0].isFlagged }) {
            updatePhotos(at: targets) { $0.isFlagged = false }
            status = targets.count > 1
                ? "已取消选中的 \(targets.count) 张照片旗标。"
                : "已取消当前照片的旗标。"
        } else {
            updatePhotos(at: targets) { $0.isFlagged = true }
            status = targets.count > 1
                ? "已为选中的 \(targets.count) 张照片添加旗标。"
                : "已为当前照片添加旗标。"
        }
    }

    /// Runs the heuristic culling analysis in the background. Results are applied
    /// on the main thread; manual ratings/rejections are never overwritten.
    func runAutoCull() {
        guard !batchRunning, !autoCullBusy, !photos.isEmpty, !scanning else { return }
        let token = CancellationToken()
        autoCullToken = token
        autoCullBusy = true
        autoCullProgress = 0
        status = "自动挑图：正在分析 \(photos.count) 张照片（启发式 v1）…"
        let items = photos
        autoCullQueue.async { [weak self] in
            var reports: [String: QualityReport] = [:]
            var unreadable = 0
            for (offset, item) in items.enumerated() {
                if token.isCancelled { break }
                if let image = Self.cullingAnalysisImage(url: item.url) {
                    let faces = FaceSemanticAnalyzer.detect(in: image, maxFaces: 4)
                    if let report = try? QualityAnalyzer.report(for: image, faces: faces) {
                        reports[item.id] = report
                    } else {
                        unreadable += 1
                    }
                } else {
                    unreadable += 1
                }
                let progress = Double(offset + 1) / Double(items.count)
                DispatchQueue.main.async { [weak self] in
                    // A library transition nils the token; do not let a stale
                    // in-flight loop write progress over a newer library/session.
                    guard let self = self, self.autoCullToken === token else { return }
                    self.autoCullProgress = progress
                }
            }
            DispatchQueue.main.async {
                // A library transition nils the token: never apply stale results
                // to a different library (a user cancel keeps the token).
                guard let self = self, self.autoCullToken === token else { return }
                self.autoCullToken = nil
                self.autoCullBusy = false
                self.autoCullProgress = 1
                var updated = self.photos
                let applied = PhotoSelection.applyingAutoCull(reports: reports, to: &updated)
                self.photos = updated
                self.saveCatalogDebounced()
                let cancelled = token.isCancelled
                self.status = cancelled
                    ? "自动挑图已取消：已分析 \(applied) / \(items.count) 张，结果保留。"
                    : "自动挑图完成：分析 \(applied) 张" + (unreadable > 0 ? "，\(unreadable) 张读取失败" : "") + "；星级/废片建议已填入，未覆盖手动标记。"
            }
        }
    }

    func cancelAutoCull() {
        guard autoCullBusy else { return }
        autoCullToken?.cancel()
        status = "正在取消自动挑图；已分析结果会保留。"
    }

    /// Builds a ≤1024px analysis image from the file thumbnail so auto-culling
    /// does not decode full-resolution originals.
    private static func cullingAnalysisImage(url: URL) -> CIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1024
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0,
                                                               options as CFDictionary) else {
            return nil
        }
        return CIImage(cgImage: cgImage)
    }
}
