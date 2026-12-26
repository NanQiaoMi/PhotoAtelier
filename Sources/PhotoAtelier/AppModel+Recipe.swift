import AppKit
import PhotoCore

/// Saving and loading recipes.
extension AppModel {
    func saveRecipe() {
        guard lutContractReady else { status = "先确认自定义 LUT 空间，再保存逐图适配配方。"; return }
        let panel = NSSavePanel(); panel.title = "保存调色配方"
        panel.nameFieldStringValue = "光屿配方.json"; panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(recipe).write(to: url, options: .atomic)
            status = "配方已保存。自定义 LUT 存在本机资料库中，跨设备使用时需一并复制 LUT。"
        } catch { present(error) }
    }

    func loadRecipe() {
        let panel = NSOpenPanel(); panel.title = "载入调色配方"; panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            guard data.count < 4_000_000 else { throw AtelierError.invalidConfiguration("配方文件过大") }
            let saved = try JSONDecoder().decode(Recipe.self, from: data)
            try saved.validateVersion()
            try PhotoEngine.validate(saved.adjustments)
            try saved.automatic?.validate()
            var target = "none"
            if let path = saved.lutPath {
                let lutURL = URL(fileURLWithPath: path)
                if let existing = lutOptions.first(where: { $0.path == path }) { target = existing.id }
                else {
                    let cube = try LUTCube.load(url: lutURL)
                    lutOptions.append(LUTOption(id: path, name: cube.title, detail: "配方 LUT", cube: cube, path: path))
                    target = path
                }
            } else if let id = saved.lutIdentifier {
                guard lutOptions.contains(where: { $0.id == id }) else { throw AtelierError.invalidLUT("配方引用的内置 LUT 不存在") }
                target = id
            }
            performUndoableEdit("recipe.load") {
                adjustments = saved.adjustments; exportSettings = saved.export; selectedLUT = target
                if saved.lutPath != nil { rememberLUTSpace() }
                automaticRecipe = saved.automatic; invalidateAnalysis()
                sceneIntent = saved.automatic?.sceneIntent ?? .automatic
                selectedMask = nil; cancelMaskInteraction(); maskOverlayImage = nil; maskInspection = nil
                // A recipe carries the measured profile, not the reference image:
                // drop any stale thumbnail so the panel never pairs them.
                referenceColorGeneration = UUID()
                referenceColorBusy = false
                referenceColorThumbnail = nil
                referenceColorThumbnailProfile = nil
                referenceColorSourceName = saved.adjustments.referenceColor == nil ? nil : "配方内 profile"
                status = "配方已载入。"
            }
            reloadFolder(); requestPreview(immediate: true)
        } catch { present(error) }
    }
}
