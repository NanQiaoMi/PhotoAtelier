import AppKit
import PhotoCore
import UniformTypeIdentifiers

/// LUT library and style previews.
extension AppModel {
    func importLUT() {
        let panel = NSOpenPanel()
        panel.title = "导入 3D .cube LUT"
        panel.allowedContentTypes = [UTType(filenameExtension: "cube") ?? .data]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        importLUTFiles(panel.urls)
    }

    func importLUTFiles(_ urls: [URL]) {
        guard !urls.isEmpty, !batchRunning, lutImportToken == nil else { return }
        let token = CancellationToken(); lutImportToken = token
        let selectionAtStart = selectedLUT
        let library = supportRoot.appendingPathComponent("LUTs", isDirectory: true)
        lutLibraryBusy = true; lutImportCompleted = 0; lutImportTotal = urls.count; lutLibraryMessages = []
        lutQueue.async { [weak self] in
            var imported: [LUTOption] = []
            var failures: [String] = []
            for (index, url) in urls.enumerated() {
                if token.isCancelled { break }
                autoreleasepool {
                    do {
                        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                        guard size <= 48_000_000 else { throw AtelierError.invalidLUT("文件超过 48 MB") }
                        let data = try Data(contentsOf: url, options: .mappedIfSafe)
                        guard data.count <= 48_000_000 else { throw AtelierError.invalidLUT("文件超过 48 MB") }
                        guard let text = String(data: data, encoding: .utf8) else { throw AtelierError.invalidLUT("请选择 UTF-8 文本 .cube") }
                        let cube = try LUTCube.parse(text)
                        try token.check()
                        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
                        let target = library.appendingPathComponent(UUID().uuidString + ".cube")
                        try data.write(to: target, options: .atomic)
                        imported.append(LUTOption(id: target.path, name: cube.title, detail: "自定义 · 请确认输入空间", cube: cube, path: target.path))
                    } catch {
                        if !token.isCancelled { failures.append("第 \(index + 1) 个文件：\(error.localizedDescription)") }
                    }
                }
                DispatchQueue.main.async { [weak self] in self?.lutImportCompleted = index + 1 }
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.lutOptions += imported
                self.lutLibraryMessages = failures
                self.lutLibraryBusy = false; self.lutImportToken = nil
                if let last = imported.last, self.selectedLUT == selectionAtStart {
                    self.selectLUT(last.id); self.requestPreview(immediate: true)
                }
                self.status = "\(token.isCancelled ? "已停止导入" : "导入完成")：成功 \(imported.count)，失败 \(failures.count)。请按作者说明确认自定义 LUT 的输入空间。"
            }
        }
    }

    func cancelLUTImport() {
        lutImportToken?.cancel()
        if lutImportToken != nil { status = "正在停止导入；当前文件的解析返回后停止，已导入风格保留。" }
    }

    func adoptRecommendedLUTIntensity() {
        guard let strength = selectedOption?.recommendedIntensity else { return }
        adjustments.lutIntensity = strength
    }

    func selectLUT(_ id: String) {
        guard !batchRunning, lutOptions.contains(where: { $0.id == id }) else { return }
        performUndoableEdit("look.lutIdentifier") {
            selectedLUT = id
            if selectedOption?.path == nil { adjustments.lutColorSpace = .sRGB }
            else { adjustments.lutColorSpace = LUTColorSpace(rawValue: rememberedSpaces[id] ?? "") ?? .sRGB }
            if selectedOption?.provenance != nil, adjustments.adaptiveLUT == nil {
                adjustments.adaptiveLUT = .init()
                status = "已启用逐图胶片适配；LUT 强度作为上限，每张照片分别评估。"
            }
        }
    }

    func rememberLUTSpace() {
        guard selectedOption?.path != nil else { return }
        rememberedSpaces[selectedLUT] = adjustments.lutColorSpace.rawValue
        preferences.set(rememberedSpaces, forKey: "lutColorSpaces")
        requestPreview(immediate: true)
    }

    func setLUTColorSpace(_ space: LUTColorSpace) {
        adjustments.lutColorSpace = space
        rememberLUTSpace()
    }

    /// True when the style shelf or its full-screen browser is on screen.
    private var stylePreviewsVisible: Bool { styleShelfVisible || styleBrowserVisible }

    func setStyleShelfVisible(_ visible: Bool) {
        guard styleShelfVisible != visible else { return }
        styleShelfVisible = visible
        stylePreviewVisibilityChanged()
    }

    func setStyleBrowserVisible(_ visible: Bool) {
        guard styleBrowserVisible != visible else { return }
        styleBrowserVisible = visible
        stylePreviewVisibilityChanged()
    }

    private func stylePreviewVisibilityChanged() {
        if stylePreviewsVisible { requestStylePreviewsIfNeeded() }
        else { cancelStylePreviewDebounce() }
    }

    func cancelStylePreviewDebounce() {
        stylePreviewDebounce?.cancel()
        stylePreviewDebounce = nil
    }

    func resetStylePreviews() {
        cancelStylePreviewDebounce()
        styleReference = nil
        stylePreviews.cancel()
    }

    /// Debounced after a preview completes: dragging keeps the previous cards
    /// on screen, and only an idle moment (0.6s) starts the 38-card refresh.
    public func requestStylePreviewsIfNeeded() {
        cancelStylePreviewDebounce()
        guard stylePreviewsVisible, styleReference != nil, !batchRunning, !lutOptions.isEmpty else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.stylePreviewsVisible, !self.batchRunning,
                  let source = self.styleReference, !self.lutOptions.isEmpty else { return }
            self.stylePreviews.request(
                source: source,
                baseToken: self.styleBaseToken,
                options: self.lutOptions,
                adjustments: self.adjustments,
                outputSpace: self.exportSettings.colorSpace,
                colorContracts: self.lutColorContracts,
                preserveExistingImages: true
            )
        }
        stylePreviewDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }
}
