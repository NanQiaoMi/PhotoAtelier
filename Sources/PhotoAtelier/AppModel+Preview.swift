import AppKit
import CoreImage
import os
import PhotoCore

/// Rendering the photo on screen.
extension AppModel {
    func requestPreview(immediate: Bool = false) {
        refreshNativeInspection()
        // Start the style idle timer only after this preview completes.
        cancelStylePreviewDebounce()
        pendingPreview?.cancel(); previewToken?.cancel()
        let generation = previewGate.begin()
        maskOverlayImage = nil; maskInspection = nil
        previewReport.contentSelection = nil
        previewReport.localDetails = nil
        guard let photo = selectedPhoto else {
            regionalSuggestions = []; previewBusy = false
            return
        }
        guard lutContractReady else {
            afterImage = nil; previewBusy = false; previewReport = .init()
            status = "先依作者说明确认此自定义 LUT 的输入／输出空间，再进行逐图适配。"
            return
        }
        let settings = effectiveAdjustmentsForPreview(adjustments); let cube = selectedOption?.cube
        let outputSpace = exportSettings.colorSpace
        let selectedMask = selectedLocalMask
        let needsMaskOverlay = showMaskCoverage
        let token = CancellationToken(); previewToken = token
        previewBusy = true
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, !token.isCancelled else { return }
            let timeline = ProcessingProfiler.optional()
            do {
                timeline?.begin("preview.decode")
                let version = try photo.url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                let cacheParts: [String] = [photo.url.path, String(settings.lensCorrection),
                                            settings.lensProfileID ?? "auto", String(settings.lensCropFactor),
                                            String(settings.lensFocalLength),
                                            String(version.contentModificationDate?.timeIntervalSince1970 ?? 0),
                                            String(version.fileSize ?? 0)]
                let cacheKey = cacheParts.joined(separator: ":")
                if self.previewAnalysisCacheSourceKey != cacheKey {
                    self.previewAnalysisCache.reset()
                    self.previewAnalysisCacheSourceKey = cacheKey
                }
                let loaded: LoadedPhoto
                if self.cachedPreviewKey == cacheKey, let cached = self.cachedPreview {
                    loaded = cached
                } else {
                    let decoded = try PhotoLoader.load(url: photo.url, lensCorrection: settings.lensCorrection,
                                                       lensProfileID: settings.lensProfileID,
                                                       lensCropFactor: settings.lensCropFactor,
                                                       lensFocalLength: settings.lensFocalLength)
                    try token.check()
                    let extent = decoded.image.extent
                    let scale = min(1, 1500 / max(extent.width, extent.height))
                    let scaled = decoded.image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                    let working = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
                    let baked = try PreviewRaster.make(scaled, context: self.engine.context,
                                                        colorSpace: working, format: .RGBAh)
                    loaded = LoadedPhoto(image: CIImage(cgImage: baked), properties: decoded.properties, report: decoded.report)
                    self.cachedPreviewKey = cacheKey; self.cachedPreview = loaded
                }
                timeline?.end("preview.decode")
                try token.check()
                let small = loaded.image
                // The engine now returns the pre-look reference as part of the
                // single pipeline pass. `referenceSettings` only describes the
                // inputs that can change those pixels; it is the cache key for
                // that reference and for analyses derived from it.
                var referenceSettings = settings
                referenceSettings.masks = []
                referenceSettings.creativeEffects = nil
                referenceSettings.adaptiveLUT = nil
                // LUT-only fields cannot affect a LUT-free reference, so
                // canonicalize them to keep caches warm across look changes.
                let defaults = AdjustmentSettings()
                referenceSettings.lutIntensity = 0
                referenceSettings.lutColorSpace = .sRGB
                referenceSettings.preserveLuminance = defaults.preserveLuminance
                referenceSettings.protectSkin = defaults.protectSkin
                referenceSettings.protectNeutrals = defaults.protectNeutrals
                referenceSettings.gamutCompression = defaults.gamutCompression
                referenceSettings.colorHarmony = nil
                let referenceCacheHit = self.cachedMaskReferenceSource == cacheKey
                    && self.cachedMaskReferenceSettings == referenceSettings
                    && self.cachedMaskReference != nil
                let cachedReference = referenceCacheHit ? self.cachedMaskReference : nil
                var contentTargets = Set(settings.masks.filter { $0.enabled && $0.opacity > 0 }
                    .compactMap(\.contentSelection))
                let adaptive = settings.adaptiveLUT?.enabled == true && cube != nil && settings.lutIntensity > 0
                if adaptive { contentTargets.insert(.faceSkin) }
                let preparedSelections: ContentSelectionResult?
                if referenceCacheHit, self.cachedContentTargets == contentTargets,
                   let cached = self.cachedContentSelections {
                    preparedSelections = cached
                } else {
                    preparedSelections = nil
                }
                let preparedLUTContext: LUTSemanticContext?
                if referenceCacheHit, adaptive, let cached = self.cachedLUTContext {
                    preparedLUTContext = cached
                } else {
                    preparedLUTContext = nil
                }
                timeline?.begin("preview.process")
                let output = try self.engine.process(small, settings: settings, lut: cube, initialReport: loaded.report,
                                                     outputColorSpace: outputSpace, cancellation: token,
                                                     preparedContentSelections: preparedSelections,
                                                     preparedLUTContext: preparedLUTContext,
                                                     analysisCache: self.previewAnalysisCache)
                timeline?.end("preview.process")
                let reference = cachedReference ?? output.referenceImage
                if !referenceCacheHit {
                    self.cachedMaskReference = output.referenceImage
                    self.cachedMaskReferenceSettings = referenceSettings
                    self.cachedMaskReferenceSource = cacheKey
                    self.cachedRegionalSuggestions = nil
                    self.cachedLUTContext = nil
                }
                self.cachedMaskReferencePhotoID = photo.id
                if !referenceCacheHit || preparedSelections == nil {
                    self.cachedContentTargets = contentTargets
                    self.cachedContentSelections = output.contentSelections
                }
                if adaptive, let measured = output.lutSemanticContext {
                    self.cachedLUTContext = measured
                }
                let space = outputSpace.cgColorSpace
                timeline?.begin("preview.beforeRender")
                let before: CGImage
                if self.comparisonMode == .master, photo.activeCopyID != nil {
                    let masterSettings = photo.adjustments ?? self.recipe.adjustments
                    var masterCube = cube
                    if let masterLUTID = photo.lutIdentifier {
                        if masterLUTID == "none" { masterCube = nil }
                        else if let preset = LUTCube.builtIns.first(where: { $0.id == masterLUTID }) ?? FilmLUTCatalog.preset(id: masterLUTID) {
                            masterCube = preset.cube
                        }
                    }
                    let masterOutput = try self.engine.process(small, settings: masterSettings, lut: masterCube, initialReport: loaded.report,
                                                              outputColorSpace: outputSpace, cancellation: token)
                    before = try PreviewRaster.make(masterOutput.image, context: self.engine.context, colorSpace: space)
                } else {
                    before = try PreviewRaster.make(small, context: self.engine.context, colorSpace: space)
                }
                timeline?.end("preview.beforeRender")
                timeline?.begin("preview.afterRender")
                let after = try PreviewRaster.make(output.image, context: self.engine.context, colorSpace: space)
                timeline?.end("preview.afterRender")
                timeline?.begin("preview.histogram")
                let histogram = self.makeHistogram(output.image)
                timeline?.end("preview.histogram")
                var maskOverlay: CGImage?
                var inspection: MaskInspection?
                let regionalSuggestions: [RegionalAdjustmentSuggestion]
                timeline?.begin("preview.regionalSuggestions")
                if let cached = self.cachedRegionalSuggestions { regionalSuggestions = cached }
                else {
                    regionalSuggestions = try RegionalAdjustmentAnalyzer.suggestions(reference: reference,
                                                                                      context: self.engine.context)
                    self.cachedRegionalSuggestions = regionalSuggestions
                }
                timeline?.end("preview.regionalSuggestions")
                timeline?.begin("preview.maskInspection")
                if let mask = selectedMask {
                    try token.check()
                    inspection = try self.engine.inspectLocalMask(mask, reference: reference,
                                                                  contentSelections: output.contentSelections)
                    if needsMaskOverlay {
                        let coverage = try self.engine.localMaskImage(mask, reference: reference,
                                                                      contentSelections: output.contentSelections)
                        let color = CIImage(color: CIColor(red: 0.95, green: 0.18, blue: 0.4)).cropped(to: reference.extent)
                        let clear = CIImage(color: .clear).cropped(to: reference.extent)
                        let overlay = color.applyingFilter("CIBlendWithMask", parameters: [
                            "inputBackgroundImage": clear, "inputMaskImage": coverage
                        ]).cropped(to: reference.extent)
                        guard let rendered = self.engine.context.createCGImage(overlay, from: overlay.extent,
                                                                              format: .RGBA8, colorSpace: space) else {
                            throw AtelierError.imageRead("无法渲染局部选区覆盖预览")
                        }
                        maskOverlay = rendered
                    }
                }
                timeline?.end("preview.maskInspection")
                if let timeline {
                    let previewSummary = timeline.snapshot().summary
                    let engineSummary = output.profile?.summary ?? "engine-profile-off"
                    Self.previewProfilerLog.info(
                        "preview \(previewSummary, privacy: .public) | engine \(engineSummary, privacy: .public)")
                }
                try token.check()
                DispatchQueue.main.async {
                    guard self.previewGate.admits(generation) else { return }
                    self.beforeImage = NSImage(cgImage: before, size: .zero)
                    self.afterImage = NSImage(cgImage: after, size: .zero)
                    self.previewReport = output.report; self.histogram = histogram
                    self.regionalSuggestions = regionalSuggestions
                    if self.selectedMask == selectedMask?.id {
                        self.maskOverlayImage = maskOverlay.map { NSImage(cgImage: $0, size: .zero) }
                        self.maskInspection = inspection
                    }
                    self.previewBusy = false
                    if self.styleReference !== reference {
                        self.styleReference = reference
                        self.styleBaseToken = UUID()
                    }
                    // Schedule the idle refresh after every successful preview;
                    // the controller deduplicates when nothing relevant changed.
                    self.requestStylePreviewsIfNeeded()
                    self.enqueueAnalysis(loaded, photo: photo, key: cacheKey)
                }
            } catch {
                DispatchQueue.main.async {
                    guard self.previewGate.admits(generation) else { return }
                    self.previewBusy = false
                    if !token.isCancelled { self.afterImage = nil; self.present(error) }
                }
            }
        }
        pendingPreview = item
        previewQueue.asyncAfter(deadline: .now() + (immediate ? 0 : 0.22), execute: item)
    }

    private func makeHistogram(_ image: CIImage) -> [Double] {
        let scale = 128 / max(image.extent.width, image.extent.height)
        let small = image.transformed(by: .init(scaleX: scale, y: scale))
        let width = max(1, Int(small.extent.width)), height = max(1, Int(small.extent.height))
        var data = [UInt8](repeating: 0, count: width * height * 4)
        engine.context.render(small, toBitmap: &data, rowBytes: width * 4,
                              bounds: CGRect(x: 0, y: 0, width: width, height: height), format: .RGBA8,
                              colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        var bins = Array(repeating: 0.0, count: 64)
        for i in stride(from: 0, to: data.count, by: 4) {
            let y = (0.2126 * Double(data[i]) + 0.7152 * Double(data[i + 1]) + 0.0722 * Double(data[i + 2])) / 255
            bins[min(63, Int(y * 63))] += 1
        }
        let maximum = max(1, bins.max() ?? 1)
        return bins.map { sqrt($0 / maximum) }
    }

    func openNativeInspection() {
        guard !batchRunning, !scanning, selectedPhoto != nil else { return }
        guard lutContractReady else { status = "请先确认自定义 LUT 空间，再做原尺寸检查。"; return }
        cancelMaskInteraction()
        showNativeInspection = true
        refreshNativeInspection(immediate: true)
    }

    func closeNativeInspection() {
        showNativeInspection = false
        nativeInspection.cancel()
    }

    func updateNativeInspection(center: MaskPoint? = nil, pixelSize: Int? = nil) {
        guard !batchRunning else { return }
        var region = nativeInspectionRegion
        if let center { region.center = center }
        if let pixelSize { region.pixelSize = pixelSize }
        do { try region.validate() } catch { return }
        guard region != nativeInspectionRegion else { return }
        nativeInspectionRegion = region
        refreshNativeInspection()
    }

    func refreshNativeInspection(immediate: Bool = false, force: Bool = false) {
        guard showNativeInspection, !batchRunning, !scanning, lutContractReady, let photo = selectedPhoto else {
            nativeInspection.cancel(); return
        }
        nativeInspection.request(photo: photo, recipe: recipe, lut: selectedOption?.cube,
            lutID: selectedLUT, region: nativeInspectionRegion, immediate: immediate, force: force)
    }
}
