import AppKit
import Combine
import CoreImage
import os
import PhotoCore

/// Small comparison rasters only. Full previews and exports keep their normal pipeline.
final class StylePreviewController: ObservableObject {
    private static let timingLog = Logger(subsystem: "com.photoatelier.app",
                                          category: "style-timeline")
    @Published private(set) var images: [String: NSImage] = [:]
    @Published private(set) var busy = false
    @Published private(set) var error: String?
    @Published private(set) var cardErrors: [String: String] = [:]
    @Published private(set) var completed = 0
    @Published private(set) var total = 0
    private let queue: DispatchQueue
    private let engine = PhotoEngine()
    private var token: CancellationToken?
    private var generation = UUID()
    private struct RequestKey: Equatable {
        /// Stable identity of the pre-look image. AppModel advances this only
        /// when the reference pixels change, so LUT-only edits reuse the shelf
        /// instead of forcing a full 38-card rerender.
        let baseToken: UUID?
        /// Legacy identity for direct callers that do not supply a token.
        let source: ObjectIdentifier?
        let options: [String]
        let settings: AdjustmentSettings
        let outputSpace: OutputColorSpace
        let spaces: [String: String]
    }
    private var lastRequest: RequestKey?

    init(queue: DispatchQueue) { self.queue = queue }

    func cancel() {
        token?.cancel(); token = nil; generation = UUID()
        images = [:]; cardErrors = [:]; busy = false; completed = 0; total = 0; error = nil
        lastRequest = nil
    }

    /// `preserveExistingImages` is used by the idle-refresh path: during a drag
    /// the previous cards stay visible until replacements arrive. Direct callers
    /// keep the historical clear-on-new-request behavior.
    func request(source: CIImage?, baseToken: UUID? = nil, options: [LUTOption], adjustments: AdjustmentSettings,
                 outputSpace: OutputColorSpace, colorContracts: [String: String] = [:],
                 preserveExistingImages: Bool = false) {
        guard let source = source, !options.isEmpty else { cancel(); return }
        var style = AdjustmentSettings()
        let remembered = colorContracts.filter { contract in options.contains { $0.id == contract.key } }
        style.lutIntensity = adjustments.lutIntensity
        style.preserveLuminance = adjustments.preserveLuminance
        style.protectSkin = adjustments.protectSkin
        style.protectNeutrals = adjustments.protectNeutrals
        style.gamutCompression = adjustments.gamutCompression
        style.colorHarmony = adjustments.colorHarmony
        style.creativeEffects = adjustments.creativeEffects
        style.adaptiveLUT = adjustments.adaptiveLUT
        let key = RequestKey(baseToken: baseToken,
                             source: baseToken == nil ? ObjectIdentifier(source) : nil,
                             options: options.map(\.id), settings: style,
                             outputSpace: outputSpace, spaces: remembered)
        guard lastRequest != key else { return }
        // A new request supersedes the in-flight cards, but keeps the previous
        // thumbnails on screen until replacements arrive. Only `cancel()` clears
        // them (photo change or the shelf closing).
        token?.cancel()
        generation = UUID()
        if !preserveExistingImages { images = [:] }
        let token = CancellationToken(); self.token = token
        let generation = self.generation
        lastRequest = key
        busy = true; completed = 0; total = options.count; cardErrors = [:]; error = nil
        let timeline = ProcessingProfiler.optional()
        timeline?.begin("style.shelf")
        queue.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self = self, !token.isCancelled else { return }
            do {
                let small = try autoreleasepool { () throws -> CIImage in
                    let extent = source.extent
                    let scale = min(1, 240 / max(extent.width, extent.height))
                    let scaled = source.transformed(by: .init(translationX: -extent.minX, y: -extent.minY))
                        .transformed(by: .init(scaleX: scale, y: scale))
                    let working = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
                    guard let baked = self.engine.context.createCGImage(scaled, from: scaled.extent,
                                format: .RGBAh, colorSpace: working, deferred: false) else {
                        throw AtelierError.imageRead("无法准备风格缩图")
                    }
                    try token.check()
                    return CIImage(cgImage: baked)
                }
                let selections: ContentSelectionResult?
                let semantics: LUTSemanticContext?
                if style.adaptiveLUT?.enabled == true {
                    // Shared once per comparison request, never per LUT candidate.
                    selections = try ContentSelectionAnalyzer.analyze(reference: small, targets: [.faceSkin],
                        context: self.engine.context, cancellation: token)
                    semantics = try LUTSemanticContext.analyze(small, cancellation: token)
                } else { selections = nil; semantics = nil }
                self.renderNext(0, source: small, options: options, settings: style,
                                space: outputSpace, spaces: remembered, selections: selections,
                                semantics: semantics, token: token, generation: generation,
                                timeline: timeline)
            } catch { self.fail(error, token: token, generation: generation) }
        }
    }

    private func renderNext(_ index: Int, source: CIImage, options: [LUTOption], settings: AdjustmentSettings,
                            space: OutputColorSpace, spaces: [String: String], selections: ContentSelectionResult?,
                            semantics: LUTSemanticContext?, token: CancellationToken, generation: UUID,
                            timeline: ProcessingProfiler?) {
        // One card per queue job lets current-photo work enter between cards.
        queue.async { [weak self] in
            guard let self = self, !token.isCancelled else { return }
            do {
                let cg = try autoreleasepool { () throws -> CGImage in
                    var selected = settings
                    if options[index].path != nil, spaces[options[index].id] == nil {
                        throw AtelierError.invalidConfiguration("先选择并确认此 LUT 的输入／输出空间，再比较逐图适配效果。")
                    }
                    selected.lutColorSpace = options[index].path == nil ? .sRGB :
                        LUTColorSpace(rawValue: spaces[options[index].id] ?? "") ?? .sRGB
                    let result = try self.engine.process(source, settings: selected, lut: options[index].cube,
                        outputColorSpace: space, cancellation: token,
                        preparedContentSelections: selections, preparedLUTContext: semantics)
                    let raster = try PreviewRaster.make(result.image, context: self.engine.context,
                                                        colorSpace: space.cgColorSpace)
                    try token.check()
                    return raster
                }
                self.finishShelfIfNeeded(index, options: options, timeline: timeline)
                DispatchQueue.main.async {
                    guard self.generation == generation, !token.isCancelled else { return }
                    self.images[options[index].id] = NSImage(cgImage: cg, size: .zero)
                    self.completed = index + 1
                    if index + 1 == options.count { self.busy = false }
                    else { self.renderNext(index + 1, source: source, options: options, settings: settings,
                                          space: space, spaces: spaces, selections: selections,
                                          semantics: semantics, token: token, generation: generation,
                                          timeline: timeline) }
                }
            } catch {
                self.finishShelfIfNeeded(index, options: options, timeline: timeline)
                DispatchQueue.main.async {
                    guard self.generation == generation, !token.isCancelled else { return }
                    self.cardErrors[options[index].id] = error.localizedDescription
                    self.completed = index + 1
                    if index + 1 == options.count { self.busy = false }
                    else { self.renderNext(index + 1, source: source, options: options, settings: settings,
                                          space: space, spaces: spaces, selections: selections,
                                          semantics: semantics, token: token, generation: generation,
                                          timeline: timeline) }
                }
            }
        }
    }

    private func finishShelfIfNeeded(_ index: Int, options: [LUTOption], timeline: ProcessingProfiler?) {
        guard index + 1 == options.count, let timeline else { return }
        timeline.end("style.shelf")
        Self.timingLog.info("style \(timeline.snapshot().summary, privacy: .public) cards=\(options.count, privacy: .public)")
    }

    private func fail(_ error: Error, token: CancellationToken, generation: UUID) {
        DispatchQueue.main.async {
            guard self.generation == generation, !token.isCancelled else { return }
            self.busy = false; self.error = error.localizedDescription
        }
    }
}
