import Foundation
import PhotoCore

extension AppModel {
    /// Applies a theme as one undoable make-up edit.
    ///
    /// The current per-person settings are the interpolation source, so a partial
    /// strength blends from the selected face's existing look. Multi-person edits
    /// still go through `updateMakeup`, which owns the per-face override routing.
    func applyMakeupThemePreset(_ preset: MakeupThemePreset, strength: Double) {
        guard canEditMakeup, !batchRunning else {
            if batchRunning {
                status = "批处理进行中，主题妆容暂不可用。"
            } else if afterImage == nil {
                status = "打开照片后可套用主题妆容。"
            } else if portraitFaceStatus.detectedFaceCount == 0 {
                status = "未检测到人物面部，主题妆容暂不可用。"
            } else {
                status = "当前状态暂不可套用主题妆容。"
            }
            return
        }

        let clamped = strength.isFinite ? min(1, max(0, strength)) : 0
        guard clamped > 0 else {
            status = "套用程度为 0%，主题妆容未改变。"
            return
        }

        let current = effectiveMakeup(forPersonIndex: selectedPersonIndex)
        let target = MakeupThemeMath.interpolated(from: current,
                                                  to: preset.settings,
                                                  strength: clamped)
        let recorded = performUndoableEdit("portrait.makeupTheme.\(preset.rawValue)") {
            updateMakeup { $0 = target }
        }
        let percent = Int((clamped * 100).rounded())
        status = recorded
            ? "已套用「\(preset.title)」主题妆容（\(percent)%），整套调整可一步撤销。"
            : "当前妆容已与「\(preset.title)」一致，未产生新编辑。"
    }

    /// Reverse lookup for the UI highlight. Returns `nil` for a custom look.
    func currentMakeupThemePresetMatch(tolerance: Double = 0.08) -> MakeupThemePreset? {
        MakeupThemeMath.match(settings: effectiveMakeup(forPersonIndex: selectedPersonIndex),
                              tolerance: tolerance)
    }
}
