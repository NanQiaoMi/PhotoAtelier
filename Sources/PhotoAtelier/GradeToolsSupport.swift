import PhotoCore

/// `ColorToolsPanel` 的 v34 编辑入口。
///
/// 放在独立扩展文件中，避免与其它面板并行开发时改动 `AppModel.swift`。
/// 所有修改都收口到 `performUndoableEdit`：拖动期间由同一个 key 合并为
/// 一次撤销，批处理运行时不接受编辑。
extension AppModel {
    var hasActiveGradeTools: Bool {
        !(adjustments.gradeTools?.isNeutral ?? true)
    }

    /// 修改色阶/可选颜色/校准。`key` 用于把同一滑块的连续拖动合并为一次撤销。
    func updateGradeTools(_ key: String = "gradeTools",
                          _ mutate: (inout GradeToolsSettings) -> Void) {
        guard !batchRunning else { return }
        performUndoableEdit(key) {
            var tools = adjustments.gradeTools ?? GradeToolsSettings()
            mutate(&tools)
            adjustments.gradeTools = tools.isNeutral ? nil : tools
        }
    }

    func resetGradeTools() {
        guard !batchRunning else { return }
        performUndoableEdit("gradeTools.reset") {
            adjustments.gradeTools = nil
        }
        status = "已归零色阶、可选颜色与三原色校准。"
    }

    /// 面板顶部「归零」同时清理 v11 调色工具与 v34 grade tools。
    func resetAllColorTools() {
        guard !batchRunning else { return }
        performUndoableEdit("colorTools.resetAll") {
            adjustments.colorTools = nil
            adjustments.lensEffects = nil
            adjustments.gradeTools = nil
        }
        status = "已归零曲线、HSL、颜色分级、色阶、可选颜色、校准与镜头效果。"
    }

    func resetLevelsChannel(_ channel: LevelsChannel) {
        updateGradeTools("gradeTools.levels.\(channel.rawValue)") { tools in
            var levels = tools.levels ?? LevelsSettings()
            levels[channel] = LevelsCurveSettings()
            tools.levels = levels
        }
    }

    func resetSelectiveColorBand(_ band: SelectiveColorBand) {
        updateGradeTools("gradeTools.selectiveColor.\(band.rawValue)") { tools in
            var selective = tools.selectiveColor ?? SelectiveColorSettings()
            selective[band] = SelectiveColorAdjustment()
            tools.selectiveColor = selective
        }
    }

    func resetCalibrationPrimary(_ primary: CalibrationPrimary) {
        updateGradeTools("gradeTools.calibration.\(primary.rawValue)") { tools in
            var calibration = tools.calibration ?? CalibrationSettings()
            calibration[primary] = CalibrationPrimaryAdjustment()
            tools.calibration = calibration
        }
    }
}
