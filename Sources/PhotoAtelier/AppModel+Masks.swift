import Foundation
import PhotoCore

/// Local masks.
extension AppModel {
    func addMask(start: MaskPoint, end: MaskPoint, points: [MaskPoint]) {
        guard !batchRunning, [.radial, .linear, .brush].contains(maskKind) else { return }
        guard maskKind != .brush || !points.isEmpty, points.count <= 4096 else { return }
        guard maskPointCount + points.count <= 32768 else {
            status = "笔迹总点数已达到 32768 点，请移除部分笔迹后再绘制。"; return
        }
        if let operation = maskDrawMode.operation {
            guard let index = activeMaskIndex else { status = "先选中一个蒙版，再添加或擦除区域。"; return }
            let current = adjustments.masks[index]
            let count = current.points.count + current.components.reduce(0) { $0 + $1.points.count }
            guard current.components.count < 64, maskComponentCount < 64, count + points.count <= 32768 else {
                status = "修边步骤或笔迹已达到上限，请移除不需要的修边后再绘制。"; return
            }
            adjustments.masks[index].components.append(MaskComponent(operation: operation, kind: maskKind,
                start: start, end: end, points: points, radius: brushRadius, feather: brushFeather))
            status = "已\(maskDrawMode.title)区域；可继续绘制，或点击完成修边。"
        } else {
            guard adjustments.masks.count < 16 else { status = "最多使用 16 个局部蒙版。"; return }
            let mask = LocalMask(name: "\(maskKind.title) \(adjustments.masks.count + 1)", kind: maskKind,
                                 start: start, end: end, points: points, radius: brushRadius,
                                 feather: brushFeather, exposureEV: 0)
            adjustments.masks.append(mask); selectedMask = mask.id; drawingMask = false
            status = "已建立选区。可采用区域实测建议，再微调局部参数。"
        }
        maskInspection = nil; showMaskCoverage = true
        requestPreview()
    }

    func addContentMask(_ target: ContentSelectionTarget) {
        guard !batchRunning, !scanning, selectedPhoto != nil, adjustments.masks.count < 16 else { return }
        cancelMaskInteraction()
        let mask = LocalMask(name: target.title, kind: .luminance, exposureEV: 0,
                             highlightProtection: 0.65, colorProtection: 0.8,
                             contentSelection: target)
        adjustments.masks.append(mask); selectedMask = mask.id
        showMaskCoverage = true; showMaskOverlay = true
        status = "正在检测“\(target.title)”；每张照片独立重算，请检查覆盖后调整。"
        requestPreview(immediate: true)
    }

    func addPortraitRefinement() {
        guard canAddPortraitRefinement else { return }
        cancelMaskInteraction()
        if let index = safePortraitMaskIndex {
            var mask = adjustments.masks[index]
            mask.enabled = true
            if var adaptation = mask.detailAdaptation {
                adaptation.intent = .portrait
                mask.detailAdaptation = adaptation
            } else {
                mask.detailAdaptation = LocalDetailAdaptation(intent: .portrait, strength: 0.6)
            }
            adjustments.masks[index] = mask
            selectedMask = mask.id
        } else {
            let mask = LocalMask(name: "智能人像精修 · 面部皮肤候选", kind: .luminance,
                                 exposureEV: 0, highlightProtection: 0.65, colorProtection: 0.8,
                                 contentSelection: .faceSkin,
                                 detailAdaptation: LocalDetailAdaptation(intent: .portrait, strength: 0.6))
            adjustments.masks.append(mask)
            selectedMask = mask.id
        }
        showMaskCoverage = false
        showMaskOverlay = false
        status = "正在测量本张照片的面部候选；若未检测到可靠覆盖，细节处理会跳过。不会重置其他蒙版或已保存的局部参数。"
        requestPreview(immediate: true)
    }

    func applyNaturalDetailStartingPoint() {
        guard !batchRunning, !previewBusy, !scanning, selectedPhoto != nil,
              !(automaticRecipe != nil && (analysisBusy || analysis == nil || analysisError != nil)),
              let index = activeMaskIndex,
              maskInspection?.coverage ?? 0 > 0.0005 else { return }
        adjustments.masks[index].detail = LocalDetailSettings(smoothing: 0.25,
                                                             textureRetention: 0.9, toneUniformity: 0.12)
        adjustments.masks[index].detailAdaptation = nil
        status = "已采用轻度细节起点；请放大检查，其他局部光色参数保留。"
        requestPreview(immediate: true)
    }

    func addAdaptiveDetailMask() {
        guard !batchRunning, !scanning, selectedPhoto != nil, adjustments.masks.count < 16 else { return }
        cancelMaskInteraction()
        let mask = LocalMask(name: "整图 · 逐图细节", kind: .luminance, exposureEV: 0,
                             highlightProtection: 0.65, colorProtection: 0.8,
                             detailAdaptation: LocalDetailAdaptation())
        adjustments.masks.append(mask); selectedMask = mask.id
        showMaskCoverage = true; showMaskOverlay = true
        status = "已启用逐图细节；请查看本图方向与依据，人物皮肤需另建面部候选。"
        requestPreview(immediate: true)
    }

    func deleteSelectedMask() {
        guard !batchRunning else { return }
        cancelMaskInteraction()
        adjustments.masks.removeAll { $0.id == selectedMask }
        selectedMask = adjustments.masks.last?.id
        requestPreview()
    }

    func cancelMaskInteraction() {
        drawingMask = false; maskEditMode = false; pickingMaskColor = false
    }

    func maskSelectionChanged() {
        maskOverlayImage = nil; maskInspection = nil
        requestPreview()
    }

    func beginMaskDrawing() {
        guard !batchRunning, afterImage != nil else { return }
        if drawingMask { drawingMask = false; return }
        guard maskDrawMode == .new || activeMaskIndex != nil else {
            status = "先选中一个蒙版，再添加或擦除区域。"; return
        }
        cancelMaskInteraction()
        if maskKind == .luminance || maskKind == .color {
            guard maskDrawMode == .new else { maskKind = .brush; drawingMask = true; return }
            addRangeMask(kind: maskKind)
        } else { drawingMask = true }
        showMaskCoverage = true
    }

    func addRangeMask(kind: MaskKind) {
        guard !batchRunning, afterImage != nil, adjustments.masks.count < 16 else { return }
        var mask = LocalMask(name: "\(kind.title) \(adjustments.masks.count + 1)", kind: kind, exposureEV: 0)
        if kind == .luminance { mask.luminanceMin = 0.2; mask.luminanceMax = 0.8 }
        adjustments.masks.append(mask); selectedMask = mask.id
        cancelMaskInteraction(); showMaskCoverage = true
        if kind == .color { pickingMaskColor = true; status = "点击照片中的目标颜色取样；颜色按全局校正后的原色判断，不受 LUT 染色影响。" }
        requestPreview()
    }

    func addMaskPreset(_ preset: LocalMaskPreset) {
        guard !batchRunning, afterImage != nil, adjustments.masks.count < 16 else { return }
        var mask = LocalMask(name: preset.title, exposureEV: 0)
        switch preset {
        case .shadowDetail:
            mask.kind = .luminance; mask.luminanceMax = 0.5
            mask.shadows = 0.3; mask.exposureEV = 0.15
        case .highlightSoftness:
            mask.kind = .luminance; mask.luminanceMin = 0.62
            mask.highlights = -0.35; mask.exposureEV = -0.1
        case .subjectLift:
            mask.feather = 0.85; mask.exposureEV = 0.25; mask.highlightProtection = 0.75
        case .colorSelection:
            mask.kind = .color
        }
        adjustments.masks.append(mask); selectedMask = mask.id
        cancelMaskInteraction(); maskDrawMode = .new; showMaskCoverage = true
        if preset == .colorSelection { pickingMaskColor = true }
        status = preset == .subjectLift
            ? "已建立柔和径向选区，可编辑位置贴合主体；此选区不是自动主体识别。"
            : "已添加\(preset.title)。请查看覆盖区域后调整范围与强度。"
        requestPreview()
    }

    func duplicateSelectedMask() {
        guard !batchRunning, var mask = selectedLocalMask, adjustments.masks.count < 16 else { return }
        let points = mask.points.count + mask.components.reduce(0) { $0 + $1.points.count }
        guard maskPointCount + points <= 32768 else {
            status = "复制将超过笔迹总点数上限，请先减少修边笔迹。"; return
        }
        guard maskComponentCount + mask.components.count <= 64 else {
            status = "复制将超过修边总数上限，请先移除不需要的修边。"; return
        }
        mask.id = UUID(); mask.name = String((mask.name + " 副本").prefix(256))
        for index in mask.components.indices { mask.components[index].id = UUID() }
        adjustments.masks.append(mask); selectedMask = mask.id
        requestPreview()
    }

    func moveSelectedMask(by distance: Int) {
        guard !batchRunning, let index = activeMaskIndex else { return }
        let target = index + distance
        guard adjustments.masks.indices.contains(target) else { return }
        adjustments.masks.swapAt(index, target)
        requestPreview()
    }

    func moveMaskGeometry(id: UUID, start: MaskPoint, end: MaskPoint) {
        guard !batchRunning, let index = adjustments.masks.firstIndex(where: { $0.id == id }) else { return }
        adjustments.masks[index].start = start; adjustments.masks[index].end = end
        requestPreview()
    }

    func removeMaskComponent(_ id: UUID? = nil) {
        guard !batchRunning, let index = activeMaskIndex, !adjustments.masks[index].components.isEmpty else { return }
        if let id = id { adjustments.masks[index].components.removeAll { $0.id == id } }
        else { adjustments.masks[index].components.removeLast() }
        requestPreview()
    }

    func resetSelectedMaskAdjustments() {
        guard !batchRunning, let index = activeMaskIndex else { return }
        var mask = adjustments.masks[index]
        mask.exposureEV = 0; mask.highlights = 0; mask.shadows = 0; mask.contrast = 1
        mask.saturation = 1; mask.warmth = 0; mask.tint = 0; mask.sharpness = 0
        mask.detail = nil
        mask.detailAdaptation = nil
        adjustments.masks[index] = mask
        requestPreview()
    }

    func applyMaskSuggestion() {
        guard !batchRunning, !previewBusy, !scanning, selectedPhoto != nil, let index = activeMaskIndex,
              !(automaticRecipe != nil && (analysisBusy || analysis == nil || analysisError != nil)),
              let inspection = maskInspection, inspection.coverage > 0.005,
              inspection.lightGuidance?.hasSuggestion == true else { return }
        var mask = adjustments.masks[index]
        mask.exposureEV = inspection.suggestedExposureEV
        adjustments.masks[index] = mask
        status = "已采用选区曝光建议，保留其他局部微调；批处理使用当前局部参数。"
        requestPreview()
    }

    func pickMaskColor(at point: MaskPoint) {
        guard !batchRunning, !previewBusy, let id = selectedMask, let photoID = selectedID else { return }
        pickingMaskColor = false
        let generation = previewGate.currentGeneration
        previewQueue.async { [weak self] in
            guard let self = self else { return }
            let result = Result { () throws -> MaskColor in
                guard self.cachedMaskReferencePhotoID == photoID, let reference = self.cachedMaskReference else {
                    throw AtelierError.invalidConfiguration("请等待本张照片预览完成后再取样。")
                }
                return try self.engine.sampleMaskColor(at: point, reference: reference)
            }
            DispatchQueue.main.async {
                guard self.selectedID == photoID, self.selectedMask == id,
                      self.previewGate.admits(generation), !self.batchRunning,
                      let index = self.adjustments.masks.firstIndex(where: { $0.id == id }) else { return }
                switch result {
                case .success(let color):
                    self.adjustments.masks[index].color = color
                    self.adjustments.masks[index].restrictColor = true
                    self.status = "已取样全局校正后的原色。调节颜色容差和柔化，检查是否选中所需区域。"
                    self.requestPreview()
                case .failure(let error): self.status = error.localizedDescription
                }
            }
        }
    }
}
