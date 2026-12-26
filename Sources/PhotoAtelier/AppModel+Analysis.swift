import AppKit
import PhotoCore

/// Photo analysis and automatic proposals.
extension AppModel {
    func invalidateAnalysis() {
        analysisGeneration = UUID(); analysisSourceKey = nil
        analysis = nil; analysisBusy = false; analysisError = nil; proposalPreviews = [:]
        analysisImage = nil; proposalSettings = nil; proposalLUTID = nil; proposalToken?.cancel()
    }

    func reanalyze() {
        guard !batchRunning else { return }
        invalidateAnalysis()
        requestPreview(immediate: true)
    }

    func setSceneIntent(_ intent: PhotoSceneIntent) {
        guard !batchRunning, sceneIntent != intent else { return }
        performUndoableEdit("analysis.sceneIntent") {
            sceneIntent = intent
            if var automatic = automaticRecipe {
                if intent == .preserveStyle {
                    // Freeze the currently visible global result instead of
                    // removing a previously accepted automatic correction.
                    automatic.baseline = adjustments
                    automatic.referenceSettings = adjustments
                }
                automatic.sceneIntent = intent
                automaticRecipe = automatic
            }
        }
        invalidateAnalysis()
        requestPreview(immediate: true)
    }

    func enqueueAnalysis(_ loaded: LoadedPhoto, photo: PhotoItem, key: String) {
        guard selectedID == photo.id else { return }
        let baseline = automaticRecipe?.baseline ?? adjustments
        let intent = automaticRecipe?.sceneIntent ?? sceneIntent
        let baselineBasicsChanged = AutomaticBatchRecipe.copyBasicAdjustments(
            from: baseline, into: analysisBaseline) != analysisBaseline
        guard analysisSourceKey != key || baselineBasicsChanged || analysisIntent != intent else {
            refreshProposalPreviews()
            return
        }
        analysisSourceKey = key
        let generation = UUID(); analysisGeneration = generation
        analysis = nil; proposalToken?.cancel(); proposalSettings = nil; proposalLUTID = nil
        analysisBaseline = baseline
        analysisIntent = intent
        // Analysis only needs a capped sample; the export path still uses the
        // full-resolution image, so downsampling here cannot change exported pixels.
        let analysisInput = engine.analysisSample(loaded.image)
        analysisImage = analysisInput
        analysisBusy = true; analysisError = nil; proposalPreviews = [:]
        analysisQueue.async { [weak self] in
            let result = Result { () throws -> PhotoAnalysis in
                try autoreleasepool {
                    try PhotoAnalyzer().analyze(image: analysisInput, properties: loaded.properties,
                                               sourceURL: photo.url, baseline: baseline, intent: intent)
                }
            }
            DispatchQueue.main.async {
                guard let self = self, self.analysisGeneration == generation, self.selectedID == photo.id else { return }
                self.analysisBusy = false
                switch result {
                case .success(let analysis):
                    self.analysis = analysis
                    if var automatic = self.automaticRecipe,
                       let reference = analysis.proposals.first(where: { $0.id == automatic.styleID }) {
                        do {
                            let resolved = try automatic.resolve(analysis: analysis, current: self.adjustments)
                            self.undoSuppressed = true
                            self.adjustments = resolved
                            self.undoSuppressed = false
                            automatic.referenceSettings = reference.settings
                            self.automaticRecipe = automatic
                            self.requestPreview(immediate: true)
                        } catch { self.analysisError = error.localizedDescription }
                    }
                    self.refreshProposalPreviews()
                case .failure(let error):
                    self.analysisError = error.localizedDescription
                }
            }
        }
    }

    private func refreshProposalPreviews() {
        guard let analysis = analysis, let image = analysisImage,
              proposalSettings != adjustments || proposalLUTID != selectedLUT || proposalOutputSpace != exportSettings.colorSpace else { return }
        proposalToken?.cancel()
        let token = CancellationToken(); proposalToken = token
        let current = adjustments; let cube = selectedOption?.cube
        let outputSpace = exportSettings.colorSpace
        proposalSettings = current; proposalLUTID = selectedLUT
        proposalOutputSpace = outputSpace
        proposalPreviews = [:]
        let generation = analysisGeneration
        analysisQueue.async { [weak self] in
            do {
                let previews: [String: CGImage] = try autoreleasepool {
                    let engine = PhotoEngine()
                    let scale = min(1, 620 / max(image.extent.width, image.extent.height))
                    let small = image.transformed(by: .init(scaleX: scale, y: scale))
                    var result: [String: CGImage] = [:]
                    for proposal in analysis.proposals {
                        try token.check()
                        let settings = AutomaticBatchRecipe.copyBasicAdjustments(from: proposal.settings, into: current)
                        let processed = try engine.process(small, settings: settings, lut: cube,
                                                           outputColorSpace: outputSpace, cancellation: token)
                        let cg = try PreviewRaster.make(processed.image, context: engine.context,
                                                        colorSpace: outputSpace.cgColorSpace)
                        result[proposal.id] = cg
                    }
                    return result
                }
                DispatchQueue.main.async {
                    guard let self = self, self.analysisGeneration == generation, !token.isCancelled else { return }
                    self.proposalPreviews = previews.mapValues { NSImage(cgImage: $0, size: .zero) }
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self = self, self.analysisGeneration == generation, !token.isCancelled else { return }
                    self.analysisError = error.localizedDescription
                }
            }
        }
    }

    func applyProposal(_ id: String) {
        guard !batchRunning, let proposal = analysis?.proposals.first(where: { $0.id == id }) else { return }
        performUndoableEdit("analysis.proposal") {
            automaticRecipe = AutomaticBatchRecipe(styleID: id, baseline: analysisBaseline,
                                                   referenceSettings: proposal.settings, sceneIntent: analysisIntent)
            adjustments = AutomaticBatchRecipe.copyBasicAdjustments(from: proposal.settings, into: adjustments)
            cancelMaskInteraction()
        }
        status = "已采用“\(proposal.title)”。可继续微调；批量导出会逐张分析并叠加这些微调。"
        requestPreview(immediate: true)
    }

    func useManualParameters() {
        performUndoableEdit("analysis.manualMode") { automaticRecipe = nil }
        status = "已改为统一手动配方，保留当前参数。"
    }

    @discardableResult
    func applyRegionalSuggestion(_ id: String) -> Bool {
        guard !batchRunning, !previewBusy, !scanning, selectedPhoto != nil,
              !(automaticRecipe != nil && (analysisBusy || analysis == nil || analysisError != nil)),
              let suggestion = regionalSuggestions.first(where: { $0.id == id }) else { return false }
        cancelMaskInteraction()
        if let index = adjustments.masks.firstIndex(where: { $0.id == suggestion.mask.id }) {
            adjustments.masks[index] = suggestion.mask
        } else {
            guard adjustments.masks.count < 16 else {
                present(AtelierError.invalidConfiguration("蒙版数量已达上限，请先移除不需要的蒙版。"))
                return false
            }
            adjustments.masks.append(suggestion.mask)
        }
        selectedMask = suggestion.mask.id
        showMaskOverlay = true
        showMaskCoverage = true
        status = "已建立“\(suggestion.title)”可编辑蒙版；请检查覆盖，整批使用前复核其他构图。"
        requestPreview(immediate: true)
        return true
    }

    func saveAnalysis() {
        guard let analysis = analysis else { return }
        let panel = NSSavePanel(); panel.title = "保存照片分析"
        panel.nameFieldStringValue = "照片分析.json"; panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(analysis).write(to: url, options: .atomic)
            status = "详细分析已保存。"
        } catch { present(error) }
    }
}
