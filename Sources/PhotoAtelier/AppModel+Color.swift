import AppKit
import CoreImage
import PhotoCore

/// Reference colour, colour tools and lens effects.
extension AppModel {
    // MARK: Reference color ("AI 追色")

    /// Opens an image panel and measures the chosen photo into a reference profile.
    ///
    /// The reference photo is read locally only; the recipe stores the measured
    /// OKLab profile, never the image. This is a global colour-distribution match,
    /// not a face/object transfer and not a guarantee of a commercial-grade look.
    func chooseReferenceColorImage() {
        guard !batchRunning, !referenceColorBusy else { return }
        let panel = NSOpenPanel()
        panel.title = "选择参考图（仅在本机测量色彩分布，不上传）"
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadReferenceColor(from: url)
    }

    /// Measures `url` off the main thread and applies the resulting profile to the
    /// current edit. Failure is explicit: the previous profile (if any) stays and
    /// the error is surfaced instead of silently disabling the stage.
    func loadReferenceColor(from url: URL) {
        guard !batchRunning else { return }
        lastReferenceColorURL = url
        let generation = UUID(); referenceColorGeneration = generation
        let previous = adjustments.referenceColor
        referenceColorBusy = true
        referenceQueue.async { [weak self] in
            let result = Result { () throws -> (profile: ReferenceColorProfile, thumbnail: NSImage?) in
                let loaded = try PhotoLoader.load(url: url, lensCorrection: false)
                let profile = try ReferenceColorMatcher.profile(reference: loaded.image)
                let cg = try? PhotoLoader.thumbnail(url: url, maxDimension: 160)
                return (profile, cg.map { NSImage(cgImage: $0, size: .zero) })
            }
            DispatchQueue.main.async {
                guard let self = self, self.referenceColorGeneration == generation else { return }
                self.referenceColorBusy = false
                switch result {
                case .success(let loaded):
                    // Merge against the settings that are current *now*: an
                    // earlier `previous` capture would overwrite a strength /
                    // skin-only edit made while the measurement was running.
                    let current = self.adjustments.referenceColor ?? previous
                    self.adjustments.referenceColor = PhotoEngine.mergedReferenceColorSettings(
                        measured: loaded.profile, current: current)
                    self.referenceColorThumbnail = loaded.thumbnail
                    self.referenceColorThumbnailProfile = loaded.profile
                    self.referenceColorSourceName = url.lastPathComponent
                    self.status = "已建立参考图色彩 profile；追色只做全局 OKLab 分布匹配，不保证审美效果。"
                    self.requestPreview(immediate: true)
                case .failure(let error):
                    if self.adjustments.referenceColor == nil {
                        self.referenceColorThumbnail = nil
                        self.referenceColorThumbnailProfile = nil
                        self.referenceColorSourceName = nil
                    }
                    self.present(error)
                }
            }
        }
    }

    func clearReferenceColor() {
        lastReferenceColorURL = nil
        referenceColorGeneration = UUID()
        referenceColorBusy = false
        adjustments.referenceColor = nil
        referenceColorThumbnail = nil
        referenceColorThumbnailProfile = nil
        referenceColorSourceName = nil
        status = "已清除参考图追色。"
        requestPreview(immediate: true)
    }

    // MARK: - Pinned Reference across folders (P1-D)

    func pinCurrentReference() {
        guard let url = lastReferenceColorURL else { return }
        if let cg = try? PhotoLoader.thumbnail(url: url, maxDimension: 1024) {
            try? referencePinStorage.pinReference(image: cg, name: referenceColorSourceName ?? url.lastPathComponent)
            isReferencePinned = referencePinStorage.hasPinnedReference
            status = "已将当前参考图「\(referenceColorSourceName ?? url.lastPathComponent)」钉住到项目库，跨文件夹均可复用。"
        }
    }

    func unpinReference() {
        referencePinStorage.clearPinnedReference()
        isReferencePinned = referencePinStorage.hasPinnedReference
        status = "已取消钉住参考图。"
    }

    func applyPinnedReference() {
        guard !batchRunning, let pinned = referencePinStorage.loadPinnedReference() else { return }
        let ciImage = CIImage(cgImage: pinned.image)
        if let profile = try? ReferenceColorMatcher.profile(reference: ciImage) {
            let current = adjustments.referenceColor
            adjustments.referenceColor = PhotoEngine.mergedReferenceColorSettings(
                measured: profile, current: current)
            referenceColorThumbnail = NSImage(cgImage: pinned.image, size: .zero)
            referenceColorThumbnailProfile = profile
            referenceColorSourceName = "📌 " + pinned.name
            status = "已应用钉住参考图：「\(pinned.name)」"
            requestPreview(immediate: true)
        }
    }

    /// Applies one reference-color edit. The profile is kept when only strength or
    /// the skin-only flag changes; a zero strength stays neutral in the engine.
    func updateReferenceColorSettings(_ mutate: (inout ReferenceColorSettings) -> Void) {
        guard var settings = adjustments.referenceColor else { return }
        mutate(&settings)
        settings.strength = min(max(settings.strength, 0), 1)
        adjustments.referenceColor = settings
    }

    func setReferenceColorStrength(_ value: Double) {
        updateReferenceColorSettings { $0.strength = value }
    }

    func setReferenceColorSkinOnly(_ enabled: Bool) {
        updateReferenceColorSettings { $0.skinOnly = enabled }
    }

    /// The thumbnail is display-only sugar; it is only shown while it still
    /// describes the active profile (undo/recipe-load can replace the profile).
    var referenceColorThumbnailMatchesProfile: Bool {
        guard let active = adjustments.referenceColor?.profile else { return false }
        return referenceColorThumbnail != nil && referenceColorThumbnailProfile == active
    }

    /// Keeps the display-only source label consistent with the active profile
    /// after a history restore or recipe load. When the restored profile no longer
    /// matches the retained thumbnail both are cleared and the label says where
    /// the profile came from, so the panel can never show a stale file name next
    /// to a placeholder thumbnail.
    func reconcileReferenceColorSource(restoredProfile: ReferenceColorProfile?,
                                               label: String) {
        if let restoredProfile, restoredProfile == referenceColorThumbnailProfile,
           referenceColorThumbnail != nil {
            return
        }
        referenceColorThumbnail = nil
        referenceColorThumbnailProfile = nil
        referenceColorSourceName = restoredProfile == nil ? nil : label
    }

    // MARK: Color tools (P1)

    /// Applies one P1 color-tools edit. The value stays non-nil while the panel is
    /// being edited (a neutral tool can be mid-edit, e.g. a hue chosen before its
    /// saturation); the engine skips neutral values so pixels and the recipe
    /// version gate are unaffected. The explicit reset action clears it to `nil`.
    func updateColorTools(_ mutate: (inout ColorToolsSettings) -> Void) {
        var tools = adjustments.colorTools ?? ColorToolsSettings()
        mutate(&tools)
        adjustments.colorTools = tools
    }

    /// Applies one lens-effects edit (vignette / chromatic aberration). Kept
    /// non-nil for the same mid-edit reason as `updateColorTools`.
    func updateLensEffects(_ mutate: (inout LensEffectsSettings) -> Void) {
        var effects = adjustments.lensEffects ?? LensEffectsSettings()
        mutate(&effects)
        adjustments.lensEffects = effects
    }

    /// True when any P1 color tool can currently change pixels.
    var hasActiveColorTools: Bool {
        !(adjustments.colorTools?.isNeutral ?? true) || !(adjustments.lensEffects?.isNeutral ?? true)
    }

    func resetColorTools() {
        adjustments.colorTools = nil
        adjustments.lensEffects = nil
        status = "已归零曲线、HSL、颜色分级与镜头效果。"
    }
}
