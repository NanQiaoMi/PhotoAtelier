import Foundation
import PhotoCore

/// Liquify and repair brushes.
extension AppModel {
    // MARK: Liquify / face reshaping (P1)

    /// Current liquify settings; `nil` means the pre-v11 path (no warp).
    var liquifySettings: FaceReshapeSettings {
        adjustments.liquify ?? FaceReshapeSettings()
    }

    /// Face-shape preset/slider controls need a detected face; manual strokes do not.
    var canEditLiquifyFaceShape: Bool {
        !batchRunning && afterImage != nil && portraitFaceStatus.detectedFaceCount > 0
    }

    var canDrawLiquify: Bool {
        !batchRunning && afterImage != nil && selectedPhoto != nil
    }

    var liquifyStatusNote: String {
        if batchRunning { return "批处理进行中，液化编辑暂不可用。" }
        if afterImage == nil { return "打开照片后可编辑液化与微雕。" }
        if portraitFaceStatus.isDetecting { return "正在识别面部特征..." }
        if portraitFaceStatus.detectedFaceCount == 0 {
            return "未检测到人物面部 · 滑杆微调需要正面清晰人脸，手动液化笔迹随时可用。"
        }
        return "已识别 \(portraitFaceStatus.detectedFaceCount) 位人物面部，脸型与轮廓微雕已就绪。"
    }

    /// Applies one liquify edit. A fully neutral setting collapses back to `nil`
    /// so old recipes keep the exact pre-v11 decode/encode shape — except when the
    /// user explicitly turned background protection off, which is kept so the
    /// toggle cannot silently bounce back (it changes no pixels).
    func updateLiquifySettings(_ mutate: (inout FaceReshapeSettings) -> Void) {
        var settings = adjustments.liquify ?? FaceReshapeSettings()
        mutate(&settings)
        adjustments.liquify = Self.collapsedLiquifySettings(settings)
    }

    /// `nil` only for a neutral setting whose protection flag is at its default;
    /// a neutral setting with protection disabled is stored (no pixel effect) so
    /// the UI toggle state survives.
    static func collapsedLiquifySettings(_ settings: FaceReshapeSettings) -> FaceReshapeSettings? {
        if settings.isNeutral, settings.backgroundProtection { return nil }
        return settings
    }

    /// Maps an effective slider value to the stored explicit offset. The preset
    /// contribution is subtracted and the result clamped to `-1...1`, so
    /// preset+offset can never leave the validated range (otherwise
    /// `PhotoEngine.validate` would reject the whole preview).
    static func liquifyExplicitValue(forEffective effective: Double,
                                     presetValue: Double) -> Double {
        LiquifySliderMath.explicitOffset(forEffective: effective, presetValue: presetValue)
    }

    /// One slash of a liquify slider: stores the clamped explicit offset while the
    /// slider displays the effective (preset+offset) value.
    func setLiquifyParameter(_ effective: Double,
                             _ keyPath: WritableKeyPath<FaceReshapeParameters, Double>) {
        updateLiquifySettings { settings in
            settings.parameters[keyPath: keyPath] = Self.liquifyExplicitValue(
                forEffective: effective,
                presetValue: settings.preset.parameters[keyPath: keyPath])
        }
    }

    func applyLiquifyPreset(_ preset: FaceShapePreset) {
        guard preset == .classic || canEditLiquifyFaceShape else {
            status = "未检测到可用人脸，无法应用脸型预设；可先使用手动液化笔迹。"
            return
        }
        updateLiquifySettings { $0.preset = preset }
        status = preset == .classic
            ? "已恢复经典（中性）脸型。"
            : "已应用「\(preset.title)」脸型预设；请预览确认后再保存配方。"
    }

    func resetLiquify() {
        cancelLiquifyStroke()
        liquifyBrushActive = false
        adjustments.liquify = nil
        status = "已归零液化/美型设置（含手动笔迹）。"
    }

    func removeLastLiquifyStroke() {
        guard var settings = adjustments.liquify, !settings.strokes.isEmpty else { return }
        settings.strokes.removeLast()
        adjustments.liquify = Self.collapsedLiquifySettings(settings)
        status = "已删除最后一笔手动液化笔迹。"
    }

    func clearLiquifyStrokes() {
        guard var settings = adjustments.liquify, !settings.strokes.isEmpty else { return }
        settings.strokes.removeAll()
        adjustments.liquify = Self.collapsedLiquifySettings(settings)
        status = "已清除全部手动液化笔迹。"
    }

    func toggleLiquifyBrush() {
        guard canDrawLiquify else {
            status = "当前没有可编辑的照片，无法进入液化画笔。"
            return
        }
        if liquifyBrushActive {
            cancelLiquifyStroke()
            liquifyBrushActive = false
            if !AtelierTheme.isWorkspace { status = "已退出手动液化画笔。" }
        } else {
            cancelMaskInteraction()
            selectedMask = nil
            repairBrushActive = false
            cancelRepairStroke()
            liquifyBrushActive = true
            if !AtelierTheme.isWorkspace { status = "手动液化画笔已开启（\(liquifyBrushMode.title)）；在画布拖动绘制，松开后应用预览，⌘Z 可撤销整笔。" }
        }
    }

    /// Starts one manual liquify stroke. Points are accumulated in
    /// `liquifyDraftStroke` (no recipe mutation) so a drag produces exactly one
    /// preview and one undo step.
    func beginLiquifyStroke(at point: MaskPoint) {
        guard liquifyBrushActive, canDrawLiquify, !liquifyStrokeInProgress else { return }
        guard point.x.isFinite, point.y.isFinite, (0...1).contains(point.x),
              (0...1).contains(point.y) else { return }
        liquifyDraftStroke = WarpStroke(mode: liquifyBrushMode, points: [point],
                                        radius: liquifyBrushRadius,
                                        strength: liquifyBrushStrength)
        liquifyStrokeLastPoint = point
        liquifyStrokeUndoBase = currentUndoSnapshot
        liquifyStrokeInProgress = true
    }

    func extendLiquifyStroke(to point: MaskPoint) {
        guard liquifyStrokeInProgress, var stroke = liquifyDraftStroke else { return }
        guard point.x.isFinite, point.y.isFinite, (0...1).contains(point.x),
              (0...1).contains(point.y) else { return }
        if let last = liquifyStrokeLastPoint {
            let dx = point.x - last.x
            let dy = point.y - last.y
            guard (dx * dx + dy * dy).squareRoot() >= 0.003 else { return }
        }
        guard stroke.points.count < FaceReshapeEngine.maximumStrokePoints else { return }
        stroke.points.append(point)
        liquifyDraftStroke = stroke
        liquifyStrokeLastPoint = point
    }

    /// Commits the draft stroke as one undoable edit and requests one preview.
    func endLiquifyStroke() {
        guard liquifyStrokeInProgress else { return }
        liquifyStrokeInProgress = false
        defer {
            liquifyDraftStroke = nil
            liquifyStrokeLastPoint = nil
            liquifyStrokeUndoBase = nil
        }
        guard let stroke = liquifyDraftStroke, stroke.points.count >= 2 else { return }
        undoSuppressed = true
        var settings = adjustments.liquify ?? FaceReshapeSettings()
        settings.strokes.append(stroke)
        adjustments.liquify = settings.isNeutral ? nil : settings
        undoSuppressed = false
        if let base = liquifyStrokeUndoBase { recordUndoStep(from: base, key: "liquify.stroke") }
        status = "已添加 1 笔\(stroke.mode.title)液化笔迹（共 \(liquifySettings.strokes.count) 笔）；可 ⌘Z 撤销整笔。"
        // The adjustments change above triggers ContentView's single debounced
        // preview request; requesting an immediate one here would cancel it and
        // render twice for no benefit.
    }

    func cancelLiquifyStroke() {
        liquifyStrokeInProgress = false
        liquifyDraftStroke = nil
        liquifyStrokeLastPoint = nil
        liquifyStrokeUndoBase = nil
    }

    // MARK: Manual repair / clone brush (P1-B)

    /// UI/slider radius range, aligned with `RepairStroke`/`RepairBrushEngine`
    /// bounds (fraction of the shorter image edge). One source of truth for the
    /// panel slider, its binding clamp and the committed draft stroke.
    static let repairBrushRadiusRange: ClosedRange<Double> = 0.0005...0.5
    static let repairBrushDefaultRadius: Double = 0.06

    /// Clamps a slider value into the engine-accepted radius range; non-finite
    /// input (SwiftUI can hand us NaN while typing) falls back to the default.
    static func clampedRepairBrushRadius(_ value: Double) -> Double {
        guard value.isFinite else { return repairBrushDefaultRadius }
        return min(repairBrushRadiusRange.upperBound,
                   max(repairBrushRadiusRange.lowerBound, value))
    }

    /// Current manual repair-brush settings; `nil` means the pre-v12 path.
    var repairBrushSettings: RepairBrushSettings {
        adjustments.repairBrush ?? RepairBrushSettings()
    }

    var repairBrushIsActive: Bool {
        adjustments.repairBrush.map { !$0.isNeutral } ?? false
    }

    var canDrawRepairBrush: Bool {
        !batchRunning && afterImage != nil && selectedPhoto != nil
    }

    var repairStatusNote: String {
        if batchRunning { return "批处理进行中，修复画笔暂不可用。" }
        if afterImage == nil { return "打开照片后可手动修补/仿制；画笔只改预览与导出像素，不改原图。" }
        let strokes = repairBrushSettings.strokes
        guard !strokes.isEmpty else {
            return "尚未添加修复笔迹：heal 为启发式局部修补（非生成式），clone 原样复制来源像素。"
        }
        let heal = strokes.filter { $0.mode == .heal }.count
        return "共 \(strokes.count) 笔（修补 \(heal) · 仿制 \(strokes.count - heal)）；每笔可整体撤销。"
    }

    /// Applies one repair-brush edit. An empty stroke list collapses back to `nil`
    /// so recipes without manual repair keep the exact pre-v12 payload.
    func updateRepairBrushSettings(_ mutate: (inout RepairBrushSettings) -> Void) {
        var settings = adjustments.repairBrush ?? RepairBrushSettings()
        mutate(&settings)
        adjustments.repairBrush = settings.isNeutral ? nil : settings
    }

    func toggleRepairBrush() {
        guard canDrawRepairBrush || repairBrushActive else {
            status = "当前没有可编辑的照片，无法进入修复画笔。"
            return
        }
        if repairBrushActive {
            cancelRepairStroke()
            repairBrushActive = false
            repairSamplingCloneSource = false
            if !AtelierTheme.isWorkspace { status = "已退出修复画笔。" }
        } else {
            cancelMaskInteraction()
            selectedMask = nil
            cancelLiquifyStroke()
            liquifyBrushActive = false
            repairBrushActive = true
            repairSamplingCloneSource = repairBrushMode == .clone && repairCloneSource == nil
            // The canvas says how to use it in the new interface.
            if !AtelierTheme.isWorkspace { status = repairBrushMode == .heal
                ? "修复画笔已开启（启发式修补，非生成式）：在画布拖动涂抹，松开后应用 1 笔，⌘Z 可撤销整笔。"
                : "仿制画笔已开启：先设置来源点，再拖动涂抹；松开后应用 1 笔，⌘Z 可撤销整笔。" }
        }
    }

    func setRepairBrushMode(_ mode: RepairBrushMode) {
        repairBrushMode = mode
        repairSamplingCloneSource = mode == .clone && repairCloneSource == nil
        status = mode == .heal
            ? "修复画笔：拖动涂抹需要修补的区域。"
            : "仿制画笔：点击「设置仿制来源」后在画布选择来源点，再拖动涂抹。"
    }

    func beginRepairSamplingCloneSource() {
        guard canDrawRepairBrush else {
            status = "当前没有可编辑的照片，无法设置仿制来源。"
            return
        }
        if liquifyBrushActive {
            cancelLiquifyStroke()
            liquifyBrushActive = false
        }
        cancelMaskInteraction()
        repairBrushActive = true
        repairSamplingCloneSource = true
        status = "点击画布选择仿制来源点（之后的笔迹会从该点偏移复制）；Esc 可退出画笔。"
    }

    func sampleRepairCloneSource(at point: MaskPoint) {
        guard repairSamplingCloneSource else { return }
        guard point.x.isFinite, point.y.isFinite,
              (0...1).contains(point.x), (0...1).contains(point.y) else { return }
        let formattedX = String(format: "%.2f", point.x)
        let formattedY = String(format: "%.2f", point.y)
        repairCloneSource = point
        repairSamplingCloneSource = false
        status = "仿制来源已设为 (\(formattedX), \(formattedY))；拖动涂抹即可复制。"
    }

    func beginRepairStroke(at point: MaskPoint) {
        guard repairBrushActive, canDrawRepairBrush, !repairStrokeInProgress else { return }
        if repairSamplingCloneSource {
            sampleRepairCloneSource(at: point)
            return
        }
        guard point.x.isFinite, point.y.isFinite,
              (0...1).contains(point.x), (0...1).contains(point.y) else { return }
        if repairBrushMode == .clone, repairCloneSource == nil {
            status = "仿制画笔需要先设置来源点：点击「设置仿制来源」后在画布选择。"
            return
        }
        var stroke = RepairStroke(mode: repairBrushMode,
                                  points: [point],
                                  radius: Self.clampedRepairBrushRadius(repairBrushRadius),
                                  feather: min(1, max(0, repairBrushFeather)),
                                  strength: min(1, max(0, repairBrushStrength)))
        if repairBrushMode == .clone, let source = repairCloneSource {
            stroke.cloneOffset = MaskPoint(x: source.x - point.x, y: source.y - point.y)
        }
        repairDraftStroke = stroke
        repairStrokeLastPoint = point
        repairStrokeUndoBase = currentUndoSnapshot
        repairStrokeInProgress = true
    }

    func extendRepairStroke(to point: MaskPoint) {
        guard repairStrokeInProgress, var stroke = repairDraftStroke else { return }
        guard point.x.isFinite, point.y.isFinite,
              (0...1).contains(point.x), (0...1).contains(point.y) else { return }
        if let last = repairStrokeLastPoint {
            let dx = point.x - last.x
            let dy = point.y - last.y
            guard (dx * dx + dy * dy).squareRoot() >= 0.002 else { return }
        }
        guard stroke.points.count < RepairBrushEngine.maximumPointsPerStroke else { return }
        stroke.points.append(point)
        repairDraftStroke = stroke
        repairStrokeLastPoint = point
    }

    /// Commits the draft stroke as one undoable edit and lets ContentView's single
    /// debounced preview request render it. A single click is a valid one-point heal.
    func endRepairStroke() {
        guard repairStrokeInProgress else { return }
        repairStrokeInProgress = false
        defer {
            repairDraftStroke = nil
            repairStrokeLastPoint = nil
            repairStrokeUndoBase = nil
        }
        guard let stroke = repairDraftStroke, !stroke.points.isEmpty else { return }
        undoSuppressed = true
        var settings = adjustments.repairBrush ?? RepairBrushSettings()
        settings.strokes.append(stroke)
        adjustments.repairBrush = settings.isNeutral ? nil : settings
        undoSuppressed = false
        if let base = repairStrokeUndoBase { recordUndoStep(from: base, key: "repair.stroke") }
        let modeTitle = stroke.mode == .heal ? "修补" : "仿制"
        status = "已添加 1 笔\(modeTitle)笔迹（共 \(repairBrushSettings.strokes.count) 笔）；⌘Z 可撤销整笔。"
    }

    func cancelRepairStroke() {
        repairStrokeInProgress = false
        repairDraftStroke = nil
        repairStrokeLastPoint = nil
        repairStrokeUndoBase = nil
        repairSamplingCloneSource = false
    }

    func removeLastRepairStroke() {
        guard var settings = adjustments.repairBrush, !settings.strokes.isEmpty else { return }
        settings.strokes.removeLast()
        adjustments.repairBrush = settings.isNeutral ? nil : settings
        status = settings.isNeutral
            ? "已删除最后一笔修复笔迹；配方回到 v1–v11 兼容路径。"
            : "已删除最后一笔修复笔迹。"
    }

    func clearRepairStrokes() {
        guard let settings = adjustments.repairBrush, !settings.strokes.isEmpty else { return }
        let base = currentUndoSnapshot
        undoSuppressed = true
        adjustments.repairBrush = nil
        undoSuppressed = false
        recordUndoStep(from: base, key: "repair.clear")
        status = "已清除全部修复笔迹（配方回到 v1–v11 兼容路径）。"
    }
}
