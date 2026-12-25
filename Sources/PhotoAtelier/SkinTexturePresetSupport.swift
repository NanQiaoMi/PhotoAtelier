import Foundation
import PhotoCore

// MARK: - G-07 肤质预设 UI 支撑

/// 肤质预设的 UI 入口：只把预设插值进已有的 `PortraitRefinementSettings` 字段，
/// 不新增配方字段，也不改变 v33 版本门禁。
extension AppModel {
    /// 按「套用程度」把预设插值进当前选中人物的肤质滑杆。
    ///
    /// 编辑统一经过 `updatePortraitSettings`，因此多人分人路径与单人物路径
    /// 都不会被绕过；整次套用作为一步撤销记录。
    func applySkinTexturePreset(_ preset: SkinTexturePreset, strength: Double) {
        guard !batchRunning else {
            status = "批处理进行中，肤质预设暂不可用。"
            return
        }
        guard portraitFaceStatus.hasUsableSkinMask, !portraitFaceStatus.isDetecting else {
            status = "人脸检测未完成或皮肤蒙版不可用，无法套用肤质预设。"
            return
        }

        let amount = strength.isFinite ? min(1, max(0, strength)) : 0
        performUndoableEdit("portrait.skinTexturePreset.\(preset.rawValue)") {
            updatePortraitSettings {
                $0 = SkinTexturePresets.apply(preset, strength: amount, to: $0)
            }
        }

        if amount <= 0 {
            status = "套用程度 0%：肤质预设未改变任何滑杆。"
        } else {
            let percent = Int((amount * 100).rounded())
            status = "已按 \(percent)% 套用“\(preset.title)”肤质预设；仍可继续逐项微调。"
        }
    }

    /// 返回当前选中人物最接近的肤质预设；超出容差时返回 `nil`，UI 显示「自定义」。
    func currentSkinTexturePresetMatch(tolerance: Double = 0.08) -> SkinTexturePreset? {
        SkinTexturePresets.match(effectivePortrait(forPersonIndex: selectedPersonIndex),
                                 tolerance: tolerance)
    }
}
