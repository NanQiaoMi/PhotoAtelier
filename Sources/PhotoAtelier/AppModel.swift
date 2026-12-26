import AppKit
import Combine
import CoreImage
import ImageIO
import os
import PhotoCore
import UniformTypeIdentifiers

struct LUTOption: Identifiable {
    let id: String
    let name: String
    let detail: String
    let cube: LUTCube?
    let path: String?
    var group: LUTPresetGroup? = nil
    var recommendedIntensity: Double? = nil
    var tags: [String] = []
    var provenance: LUTProvenance? = nil
}

public enum ComparisonLayout: String, CaseIterable, Identifiable {
    case split = "分屏"
    case sideBySide = "并排"
    public var id: String { rawValue }
}

enum MaskDrawMode: String, CaseIterable {
    case new, add, subtract, intersect
    var title: String {
        switch self {
        case .new: return "新建"
        case .add: return "加选"
        case .subtract: return "减选"
        case .intersect: return "交集"
        }
    }
    var operation: MaskCombineMode? {
        switch self {
        case .new: return nil
        case .add: return .add
        case .subtract: return .subtract
        case .intersect: return .intersect
        }
    }
}

enum LocalMaskPreset: String, CaseIterable {
    case shadowDetail, highlightSoftness, subjectLift, colorSelection
    var title: String {
        switch self {
        case .shadowDetail: return "暗部细节"
        case .highlightSoftness: return "高光过渡"
        case .subjectLift: return "主体提亮"
        case .colorSelection: return "取样颜色"
        }
    }
}

/// UI-facing result of the background face detection used by the portrait tab.
/// Detection is explicit about unusable results instead of silently disabling
/// controls: the panel shows the summary and keeps the sliders disabled.
struct PortraitFaceStatus: Equatable {
    var isDetecting = false
    var hasCompleted = false
    var photoID: String?
    var detectedFaceCount = 0
    var maximumConfidence = 0.0
    var hasUsableSkinMask = false
    var detectedDemographics: [PersonDemographicRole] = []
    var summary = "选择人物照片后将自动识别面部与肤质网格。"
}

/// Commands of the app and the state they work on. The published state lives in the
/// stores below (`AppStores.swift`); commands are grouped in `AppModel+….swift` (ADR-020).
final class AppModel: ObservableObject {
    let library = LibraryStore()
    let editing = EditingStore()
    let tools = CanvasToolStore()
    let previewing = PreviewStore()
    let delivery = DeliveryStore()
    /// Not forwarded: see `InterfaceStore`.
    let interface: InterfaceStore
    private var storeChanges: [AnyCancellable] = []

    static let shared = AppModel(catalogDirectory: selfTestCatalogDirectory())
    /// Self-tests need a known starting state: never read or write the user's catalogs.
    private static func selfTestCatalogDirectory() -> URL? {
        guard CommandLine.arguments.contains(where: { $0.hasSuffix("self-test") }) else { return nil }
        return FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoAtelier-self-test-\(UUID().uuidString)", isDirectory: true)
    }
    /// Enabled only by `ATELIER_PROFILE=1`; see `ProcessingProfiler`.
    static let previewProfilerLog = Logger(subsystem: "com.photoatelier.app",
                                                   category: "preview-timeline")

    // P1-D: Persistent non-destructive attribute library & pinned reference storage
    let libraryIndex: PhotoLibraryIndex
    let referencePinStorage = ReferencePinStorage()
    var lastReferenceColorURL: URL?
    lazy var catalogSaver = CatalogSaveCoordinator(index: libraryIndex) { [weak self] outcome in
        DispatchQueue.main.async { self?.reportCatalogOutcome(outcome) }
    }
    /// Set when a catalog exists but cannot be read. Saving is blocked for that
    /// folder, otherwise blank attributes would replace the unread ones.
    var unreadableCatalogRoot: URL?
    /// Folders whose latest save failed; each failure streak alerts only once.
    var failedCatalogRoots: Set<URL> = []
    /// True while a stored version is copied into the live editor state.
    var loadingVersion = false

    var autoCullToken: CancellationToken?
    let autoCullQueue = DispatchQueue(label: "PhotoAtelier.culling", qos: .userInitiated)

    /// Latest-wins guard for async preview work; a slow render can never publish
    /// pixels over a newer request.
    var previewGate = PreviewRequestGate()
    let stylePreviews: StylePreviewController
    /// Advances only when the reference pixels change. The style shelf uses it
    /// to deduplicate requests across LUT-only edits.
    var styleBaseToken = UUID()
    var stylePreviewDebounce: DispatchWorkItem?
    var styleShelfVisible = false
    var styleBrowserVisible = false
    var canUndo: Bool { undoTitle != nil }
    var canRedo: Bool { redoTitle != nil }
    let nativeInspection: NativeInspectionController
    var renameTarget: PhotoVersionID?

    var comparisonLeftTitle: String {
        if comparisonMode == .master && selectedPhoto?.activeCopyID != nil {
            return "主版本"
        }
        return "原片"
    }

    var comparisonRightTitle: String {
        if let activeCopy = selectedPhoto?.activeCopy {
            return activeCopy.name
        }
        return "调色后"
    }

    @Published var status = "选择一个照片文件夹，开始你的调色工作。"
    @Published var errorMessage: String?
    var liquifyStrokeUndoBase: UndoSnapshot?
    var liquifyStrokeLastPoint: MaskPoint?
    var repairStrokeUndoBase: UndoSnapshot?
    var repairStrokeLastPoint: MaskPoint?
    // P1-E: Embedded local & LAN delivery HTTP server
    let deliveryServer = DeliveryServer()
    // P2-E: Tethered shooting hot folder watcher
    public let tetheredWatcher = TetheredWatchManager()
    // Full-source decode/inspection/export share one serial resource queue.
    // A cancelled synchronous RAW stage must finish before the next decode.
    let previewQueue = DispatchQueue(label: "atelier.photo-processing", qos: .userInitiated)
    /// Style cards render on their own utility queue so a 38-card refresh can
    /// never occupy the preview queue while the user is dragging a slider.
    private let stylePreviewQueue = DispatchQueue(label: "atelier.style-previews", qos: .utility)
    let scanQueue = DispatchQueue(label: "atelier.scan", qos: .utility)
    let analysisQueue = DispatchQueue(label: "atelier.analysis", qos: .userInitiated)
    let lutQueue = DispatchQueue(label: "atelier.lut-library", qos: .userInitiated)
    /// Measures reference-color profiles off the main thread; kept separate from
    /// the preview/scan queues so importing a reference never blocks the editor.
    let referenceQueue = DispatchQueue(label: "atelier.reference-color", qos: .userInitiated)
    var lutImportToken: CancellationToken?
    var analysisSourceKey: String?
    var analysisGeneration = UUID()
    var analysisBaseline = AdjustmentSettings()
    /// Parameter snapshots only: bounded, cheap to restore, never pixels.
    var undoHistory = VersionedUndoHistory()
    /// Set while the model itself changes editing state (undo/redo, per-photo
    /// automatic resolution, multi-property commands) so those writes never
    /// enter the user's undo history.
    var undoSuppressed = false
    var analysisIntent: PhotoSceneIntent = .automatic
    var analysisImage: CIImage?
    var proposalSettings: AdjustmentSettings?
    var proposalLUTID: String?
    var proposalOutputSpace: OutputColorSpace?
    var proposalToken: CancellationToken?
    var pendingPreview: DispatchWorkItem?
    var previewToken: CancellationToken?
    var batchToken: CancellationToken?
    var scanGeneration = UUID()
    var portraitDetectionGeneration = UUID()
    var referenceColorGeneration = UUID()
    var thumbnailPending = Set<String>()
    let engine = PhotoEngine()
    /// Accessed only on previewQueue; retains one bounded preview, never the full RAW graph.
    var cachedPreviewKey: String?
    var cachedPreview: LoadedPhoto?
    /// These graphs are bounded preview images and are accessed on previewQueue only.
    var cachedMaskReference: CIImage?
    var cachedMaskReferenceSettings: AdjustmentSettings?
    var cachedMaskReferenceSource: String?
    var cachedMaskReferencePhotoID: String?
    var cachedContentTargets = Set<ContentSelectionTarget>()
    var cachedContentSelections: ContentSelectionResult?
    var cachedRegionalSuggestions: [RegionalAdjustmentSuggestion]?
    var cachedLUTContext: LUTSemanticContext?
    /// Preview-only landmark reuse. Accessed on previewQueue; cleared whenever
    /// the decoded source or lens settings change (cacheKey includes both).
    let previewAnalysisCache = PreviewAnalysisCache()
    var previewAnalysisCacheSourceKey: String?
    private let libraryRootOverride: URL?
    let preferences: UserDefaults
    var rememberedSpaces: [String: String]
    var lutColorContracts: [String: String] {
        rememberedSpaces
    }
    var lutSpaceConfirmed: Bool { selectedOption?.path == nil || rememberedSpaces[selectedLUT] != nil }
    var lutContractReady: Bool { lutSpaceConfirmed }

    var selectedPhoto: PhotoItem? { photos.first { $0.id == selectedID } }

    /// 当前筛选下可见的照片，再按六维会话排序输出。
    /// 排序只生成新数组，绝不修改 `photos` 或选中集合。
    var visiblePhotos: [PhotoItem] {
        let filtered = PhotoSelection.filtered(photos, filter: cullFilter)
        return PhotoLibrarySorter.sorted(filtered,
                                         by: sortDimension,
                                         ascending: sortAscending)
    }

    /// 当前操作目标是否全部带旗标；供工具栏按钮显示状态。
    var selectedPhotosAreFlagged: Bool {
        let targets = cullingTargetIndices
        return !targets.isEmpty && targets.allSatisfy { photos[$0].isFlagged }
    }

    /// 当前操作目标共用的色标；混合选中与空选中都显示为“无”。
    var selectedPhotosColorLabel: PhotoColorLabel {
        let labels = Set(cullingTargetIndices.map { photos[$0].colorLabel })
        return labels.count == 1 ? (labels.first ?? .none) : .none
    }

    var cullingTargetIndices: [Int] {
        let targets = selectedIDs.isEmpty ? Set(selectedID.map { [$0] } ?? []) : selectedIDs
        return photos.indices.filter { targets.contains(photos[$0].id) }
    }
    var selectedOption: LUTOption? { lutOptions.first { $0.id == selectedLUT } }
    var activeMaskIndex: Int? { adjustments.masks.firstIndex { $0.id == selectedMask } }
    var maskInteractionActive: Bool { drawingMask || maskEditMode || pickingMaskColor }
    var selectedLocalMask: LocalMask? { adjustments.masks.first { $0.id == selectedMask } }
    var canAddPortraitRefinement: Bool {
        guard !batchRunning, !previewBusy, !scanning, selectedPhoto != nil,
              !(automaticRecipe != nil && (analysisBusy || analysis == nil || analysisError != nil)) else { return false }
        return safePortraitMaskIndex != nil || adjustments.masks.count < 16
    }
    var safePortraitMaskIndex: Int? {
        if let index = activeMaskIndex, isSafePortraitMask(adjustments.masks[index]) { return index }
        return adjustments.masks.firstIndex(where: isSafePortraitMask)
    }
    private func isSafePortraitMask(_ mask: LocalMask) -> Bool {
        mask.contentSelection == .faceSkin && mask.opacity > 0 && !mask.inverted
            && !mask.components.contains { $0.operation == .add }
    }
    var maskPointCount: Int {
        adjustments.masks.reduce(0) { count, mask in
            count + mask.points.count + mask.components.reduce(0) { $0 + $1.points.count }
        }
    }
    var maskComponentCount: Int { adjustments.masks.reduce(0) { $0 + $1.components.count } }
    var recipe: Recipe {
        var recipe = Recipe(adjustments: adjustments, export: exportSettings,
                            lutPath: selectedOption?.path,
                            lutIdentifier: selectedLUT == "none" || selectedOption?.path != nil ? nil : selectedLUT,
                            automatic: automaticRecipe)
        // v10 features: non-neutral portrait refinement, any reference-color
        // setting, and any export extension (HEIC/resize/template). Saving them
        // as v9 would be rejected by validateVersion() on load (silent downgrade
        // ban). The shared rule also covers the automatic recipe's
        // baseline/reference settings, so a hand-edited recipe cannot be saved as
        // v9 and then rejected by our own v10 gate.
        var requiredVersion = PhotoEngine.requiredRecipeVersion(adjustments: adjustments,
                                                                automatic: automaticRecipe)
        if exportSettings.requiresVersion10Recipe { requiredVersion = max(requiredVersion, 10) }
        // Any stored watermark payload needs v11 (its data only exists there), so
        // a saved recipe can be loaded back instead of failing our own v11 gate.
        // Approved P1-7 scope extension: this is the only AppModel change.
        if exportSettings.storesWatermarkData { requiredVersion = max(requiredVersion, 11) }
        // The delivery page payload only exists in v12 recipes; bumping on save
        // keeps the recipe loadable by our own v12 gate.
        if exportSettings.storesDeliveryPageData { requiredVersion = max(requiredVersion, 12) }
        if requiredVersion > recipe.version { recipe.version = requiredVersion }
        return recipe
    }
    var progress: Double { photos.isEmpty ? 0 : Double(processed) / Double(photos.count) }

    var supportRoot: URL {
        libraryRootOverride ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PhotoAtelier", isDirectory: true)
    }

    /// Keeps undo history, saving and inspection in step with the edits, and redraws
    /// views that observe the whole model when any store changes.
    private func connectStores() {
        library.onSelectionChange = { [weak self] in self?.refreshUndoAvailability() }
        editing.onAdjustmentsChange = { [weak self] previous in
            guard let self else { return }
            self.refreshNativeInspection()
            self.recordUndoAdjustmentChange(from: previous)
            self.persistLiveVersion()
        }
        editing.onLUTChange = { [weak self] previous in
            guard let self else { return }
            self.refreshNativeInspection()
            self.recordUndoLookChange(previousLUT: previous)
            if previous != self.selectedLUT { self.persistLiveVersion() }
        }
        // The new interface shows larger thumbnails.
        interface.onLayoutChange = { [weak self] in self?.thumbnails = [:] }
        delivery.onColorSpaceChange = { [weak self] in self?.refreshNativeInspection() }
        let changes = [library.objectWillChange, editing.objectWillChange, tools.objectWillChange,
                       previewing.objectWillChange, delivery.objectWillChange]
        storeChanges = changes.map { change in
            change.sink { [weak self] in self?.objectWillChange.send() }
        }
    }

    init(libraryRoot: URL? = nil, preferences: UserDefaults = .standard, catalogDirectory: URL? = nil) {
        self.libraryIndex = PhotoLibraryIndex(storageDirectory: catalogDirectory)
        self.libraryRootOverride = libraryRoot
        self.preferences = preferences
        self.interface = InterfaceStore(preferences: preferences)
        self.rememberedSpaces = preferences.dictionary(forKey: "lutColorSpaces") as? [String: String] ?? [:]
        nativeInspection = NativeInspectionController(queue: previewQueue)
        stylePreviews = StylePreviewController(queue: stylePreviewQueue)
        connectStores()
        isReferencePinned = referencePinStorage.hasPinnedReference
        lutOptions = [LUTOption(id: "none", name: "原色", detail: "只做基础调整", cube: nil, path: nil)]
            + LUTCube.builtIns.map { LUTOption(id: $0.id, name: $0.name, detail: $0.detail, cube: $0.cube, path: nil,
                                               group: $0.group, recommendedIntensity: $0.recommendedIntensity, tags: $0.tags) }
        let library = supportRoot.appendingPathComponent("LUTs", isDirectory: true)
        lutLibraryBusy = true
        lutQueue.async { [weak self] in
            var options: [LUTOption] = FilmLUTCatalog.presets.map {
                LUTOption(id: $0.id, name: $0.name, detail: $0.detail, cube: $0.cube, path: nil,
                    group: $0.group, recommendedIntensity: $0.recommendedIntensity, tags: $0.tags, provenance: $0.provenance)
            }
            var failures = 0
            if let urls = try? FileManager.default.contentsOfDirectory(at: library, includingPropertiesForKeys: nil) {
                for url in urls.filter({ $0.pathExtension.lowercased() == "cube" }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                    if let cube = try? LUTCube.load(url: url) {
                        options.append(LUTOption(id: url.path, name: cube.title, detail: "自定义 · 请确认输入空间", cube: cube, path: url.path))
                    } else { failures += 1 }
                }
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.lutOptions += options.filter { option in !self.lutOptions.contains { $0.id == option.id } }
                if self.lutImportToken == nil { self.lutLibraryBusy = false }
                if failures > 0 { self.lutLibraryMessages = ["资料库中有 \(failures) 个 LUT 无法读取，已隔离；其余风格可继续使用。"] }
            }
        }
        #if DEBUG
        // Executed by every debug launch, including `--self-test`: the direct
        // assertion for the portrait limits/coverage/v10-upgrade contract.
        let portraitContractFailure = Self.portraitContractSelfCheckFailure()
        assert(portraitContractFailure == nil, portraitContractFailure ?? "")
        if ProcessInfo.processInfo.arguments.contains("--self-test") {
            var liquifyProbe = AdjustmentSettings()
            liquifyProbe.liquify = FaceReshapeSettings(preset: .youthful)
            let liquifyVersion = PhotoEngine.requiredRecipeVersion(adjustments: liquifyProbe,
                                                                   automatic: nil)
            var certificateProbe = AdjustmentSettings()
            certificateProbe.certificatePhoto = CertificatePhotoSettings(enabled: true, size: .oneInch)
            let certificateVersion = PhotoEngine.requiredRecipeVersion(adjustments: certificateProbe,
                                                                       automatic: nil)
            var makeupProbe = AdjustmentSettings()
            makeupProbe.makeup = MakeupSettings(lipIntensity: 0.5)
            let makeupVersion = PhotoEngine.requiredRecipeVersion(adjustments: makeupProbe,
                                                                  automatic: nil)
            print("PORTRAIT_CONTRACT_SELF_CHECK \(portraitContractFailure == nil ? "PASS" : "FAIL")"
                + " · maxFaces=\(Self.portraitMaximumFaces)"
                + " · minSkinCoverage=\(Self.portraitMinimumSkinCoverage)"
                + " · neutralVersion=\(Self.portraitRecipeVersion(PortraitRefinementSettings()))"
                + " · nonNeutralVersion=\(Self.portraitRecipeVersion(PortraitRefinementSettings(blemishStrength: 0.2)))"
                + " · liquifyVersion=\(liquifyVersion)"
                + " · certificateVersion=\(certificateVersion)"
                + " · makeupVersion=\(makeupVersion)")
        }
        #endif
        setupTetheredWatcher()
    }

    func present(_ error: Error) { errorMessage = error.localizedDescription; status = error.localizedDescription }
}
