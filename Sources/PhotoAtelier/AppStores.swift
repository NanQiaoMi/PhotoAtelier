import AppKit
import CoreImage
import PhotoCore

// The state behind `AppModel`, split by what changes together (ADR-020). A view that
// observes one store is not redrawn when another one changes. `AppModel` still offers
// every property under its old name for views that observe the whole model.

/// Photos of the open folder, how they are listed, and tethered shooting.
final class LibraryStore: ObservableObject {
    // Set by `AppModel`, which keeps undo history, saving and inspection in step.
    var onSelectionChange: () -> Void = {}

    @Published var inputRoot: URL?
    @Published var photos: [PhotoItem] = []
    @Published var selectedID: String? {
        didSet { onSelectionChange() }
    }
    @Published var selectedIDs: Set<String> = []
    @Published var cullFilter: PhotoCullFilter = .all
    // G-03 排序与布局仅属于当前会话，不写入配方、本地索引或磁盘。
    @Published var sortDimension: PhotoSortDimension = .filePath
    @Published var sortAscending = true
    @Published var libraryLayout: PhotoLibraryLayout = .list
    @Published var gridColumnCount: Int = 3 {
        didSet {
            let clamped = min(6, max(2, gridColumnCount))
            if clamped != gridColumnCount { gridColumnCount = clamped }
        }
    }
    @Published var autoCullBusy = false
    @Published var autoCullProgress: Double = 0
    @Published var scanning = false
    /// Per-item failures from the most recent open/drop import. Empty means the
    /// whole selection was accepted; entries are shown one by one, never hidden.
    @Published var importIssues: [String] = []
    @Published var thumbnails: [String: NSImage] = [:]
    @Published var showRenameCopyAlert: Bool = false
    @Published var renameCopyNewName: String = ""
    @Published var tetheredConfig = TetheredWatchConfiguration()
    @Published var tetheredState: TetheredWatchState = .idle
    @Published var showTetheredSheet: Bool = false
}

/// The edits shown on screen and what they are derived from: styles, analysis, faces and references.
final class EditingStore: ObservableObject {
    // Set by `AppModel`, which keeps undo history, saving and inspection in step.
    var onAdjustmentsChange: (_ previous: AdjustmentSettings) -> Void = { _ in }
    var onLUTChange: (_ previous: String) -> Void = { _ in }

    @Published var isReferencePinned: Bool = false
    @Published var adjustments = AdjustmentSettings() {
        didSet { onAdjustmentsChange(oldValue) }
    }
    @Published var copiedAdjustments: AdjustmentSettings? = nil
    @Published var copiedLUT: String? = nil
    @Published var showSelectiveSyncSheet: Bool = false
    @Published var syncOptions = AdjustmentSyncOptions.allAdjustments
    @Published var lutOptions: [LUTOption] = []
    @Published var lutLibraryBusy = false
    @Published var lutImportCompleted = 0
    @Published var lutImportTotal = 0
    @Published var lutLibraryMessages: [String] = []
    @Published var showStyleBrowser = false
    @Published var selectedLUT = "none" {
        didSet { onLUTChange(oldValue) }
    }
    /// What the next undo/redo affects, for menu and toolbar; nil if there is nothing.
    /// ⌘Z may revert one step or a whole batch, so the user has to see which.
    @Published var undoTitle: String?
    @Published var redoTitle: String?
    @Published var regionalSuggestions: [RegionalAdjustmentSuggestion] = []
    @Published var analysis: PhotoAnalysis?
    @Published var analysisBusy = false
    @Published var analysisError: String?
    @Published var proposalPreviews: [String: NSImage] = [:]
    @Published var automaticRecipe: AutomaticBatchRecipe?
    @Published var sceneIntent: PhotoSceneIntent = .automatic
    /// Background face-detection state for the portrait inspector tab.
    @Published var portraitFaceStatus = PortraitFaceStatus()
    /// Portrait UX revamp state: scenario category, per-module temporary bypass, master intensity & face loupe
    @Published var portraitSelectedCategory: PortraitCategory = .quickStyles
    @Published var portraitBypassedModules: Set<PortraitModuleType> = []
    @Published var portraitMasterIntensity: Double = 1.0
    @Published var primaryFaceBoundingBox: CGRect? = nil
    @Published var primaryFaceLandmarks: FaceLandmarkSet? = nil
    @Published var selectedPersonIndex: Int? = nil
    /// Reference-color ("AI 追色") UI state. The profile itself lives in
    /// `adjustments.referenceColor`; these are display-only and never persisted.
    /// The thumbnail is only shown while `referenceColorThumbnailProfile` still
    /// equals the active profile, so undo/recipe-load can never pair a stale
    /// thumbnail with a different profile.
    @Published var referenceColorThumbnail: NSImage?
    @Published var referenceColorThumbnailProfile: ReferenceColorProfile?
    @Published var referenceColorSourceName: String?
    @Published var referenceColorBusy = false
}

/// Masks, liquify and repair brushes used on the canvas. Changes with every brush move.
final class CanvasToolStore: ObservableObject {
    @Published var selectedMask: UUID?
    @Published var drawingMask = false
    @Published var maskKind: MaskKind = .radial
    @Published var showMaskOverlay = true
    @Published var maskDrawMode: MaskDrawMode = .new
    @Published var brushRadius: Double = 0.06
    @Published var brushFeather: Double = 0.65
    @Published var maskEditMode = false
    @Published var pickingMaskColor = false
    @Published var showMaskCoverage = false
    // P1 liquify / face-reshape editing state (settings live in adjustments.liquify).
    @Published var liquifyBrushActive = false
    @Published var liquifyBrushMode: WarpStroke.Mode = .push
    @Published var liquifyBrushRadius: Double = 0.08
    @Published var liquifyBrushStrength: Double = 0.6
    @Published var liquifyStrokeInProgress = false
    @Published var liquifyDraftStroke: WarpStroke?
    // P1-B manual repair / clone brush editing state (settings live in adjustments.repairBrush).
    @Published var repairBrushActive = false
    @Published var repairBrushMode: RepairBrushMode = .heal
    @Published var repairBrushRadius: Double = 0.06
    @Published var repairBrushFeather: Double = 0.5
    @Published var repairBrushStrength: Double = 1
    @Published var repairCloneSource: MaskPoint?
    @Published var repairSamplingCloneSource = false
    @Published var repairStrokeInProgress = false
    @Published var repairDraftStroke: RepairStroke?
    @Published var maskOverlayOpacity: Double = 0.55
    @Published var maskOverlayImage: NSImage?
    @Published var maskInspection: MaskInspection?
}

/// Rendered images and how the canvas presents them.
final class PreviewStore: ObservableObject {
    /// Bounded global-adjustment reference; excludes masks, LUTs and effects.
    @Published var styleReference: CIImage?
    @Published var showNativeInspection = false
    @Published var nativeInspectionRegion = NativeInspectionRegion()
    @Published var beforeImage: NSImage?
    @Published var afterImage: NSImage?
    @Published var comparisonMode: ComparisonMode = .original
    @Published var histogram = Array(repeating: 0.0, count: 64)
    @Published var previewReport = ProcessingReport()
    @Published var previewBusy = false
    @Published var focusOnFaceEvent: Int = 0
    @Published var showFaceLandmarksHUD: Bool = false
    @Published var holdOriginalActive: Bool = false
    @Published var comparisonLayout: ComparisonLayout = .split
}

/// Batch export, the client page and its preview server.
final class DeliveryStore: ObservableObject {
    // Set by `AppModel`, which keeps undo history, saving and inspection in step.
    var onColorSpaceChange: () -> Void = {}

    @Published var outputRoot: URL?
    @Published var exportSelectionOptions = ExportSelectionOptions()
    @Published var exportSettings = ExportSettings() {
        didSet { if oldValue.colorSpace != exportSettings.colorSpace { onColorSpaceChange() } }
    }
    /// Bounded-concurrency batch export width (1...8; 1 = serial). Session setting,
    /// deliberately not part of the recipe or the export settings: it only changes
    /// how fast the same pixels are produced, never the bytes.
    @Published var batchConcurrency: Int = ParallelBatch.defaultConcurrency {
        didSet {
            let clamped = ParallelBatch.effectiveConcurrency(batchConcurrency)
            if clamped != batchConcurrency { batchConcurrency = clamped }
        }
    }
    @Published var batchRunning = false
    @Published var processed = 0
    @Published var succeeded = 0
    @Published var failed = 0
    @Published var skipped = 0
    @Published var currentFile = ""
    @Published var batchMessages: [String] = []
    @Published var lastManifest: URL?
    /// Last generated customer delivery page (its index.html); nil until the
    /// "导出客户交付页" action succeeds once.
    @Published var lastDeliveryPage: URL?
    @Published var deliveryPageBusy = false
    @Published var deliveryServerRunning: Bool = false
    @Published var deliveryServerLocalURL: String?
    @Published var deliveryServerLANURL: String?
}

/// Where the user is in the new interface (ADR-021). `AppModel` does not forward these
/// changes: switching a tool must not redraw views that observe the photo.
final class InterfaceStore: ObservableObject {
    /// Shows the new interface instead of the previous one. Remembered between launches.
    @Published var usesWorkspaces: Bool {
        didSet {
            guard usesWorkspaces != oldValue else { return }
            AtelierTheme.current = usesWorkspaces ? .workspace : .classic
            preferences.set(usesWorkspaces, forKey: Self.key)
            onLayoutChange()
        }
    }
    @Published var workspace: Workspace = .cull
    @Published var tool: EditTool = .light
    @Published var deliveryPage: DeliveryPage = .export
    @Published var showsSidebar = false
    @Published var compare = false
    @Published var tileWidth: CGFloat = 200
    var onLayoutChange: () -> Void = {}

    private static let key = "interface.usesWorkspaces"
    private let preferences: UserDefaults

    /// `--workspace <cull|edit|deliver>` opens the new interface for one launch.
    init(preferences: UserDefaults, arguments: [String] = CommandLine.arguments) {
        self.preferences = preferences
        var requested: Workspace?
        if let index = arguments.firstIndex(of: "--workspace"), arguments.count > index + 1 {
            requested = Workspace(rawValue: arguments[index + 1])
        }
        // Self-tests drive the previous interface and must not depend on a preference.
        let testing = arguments.contains { $0.hasSuffix("self-test") }
        usesWorkspaces = requested != nil || (!testing && preferences.bool(forKey: Self.key))
        workspace = requested ?? .cull
        AtelierTheme.current = usesWorkspaces ? .workspace : .classic
    }

    /// The tool panel on screen, if any.
    var panel: InspectorPanel? {
        switch workspace {
        case .cull: return nil
        case .deliver: return deliveryPage == .export ? .export : .idPhoto
        case .edit:
            switch tool {
            case .light: return .basic
            case .style: return .reference
            case .local: return .local
            case .portrait: return .portrait
            case .scene: return .scene
            case .repair: return .repair
            }
        }
    }
}

enum Workspace: String, CaseIterable, Identifiable {
    case cull, edit, deliver
    var id: String { rawValue }
    var title: String {
        switch self {
        case .cull: return "选片"
        case .edit: return "修图"
        case .deliver: return "交付"
        }
    }
}

enum EditTool: String, CaseIterable, Identifiable {
    case light, style, local, portrait, scene, repair
    var id: String { rawValue }
    var title: String {
        switch self {
        case .light: return "光线色彩"
        case .style: return "风格"
        case .local: return "局部"
        case .portrait: return "人像"
        case .scene: return "场景"
        case .repair: return "修复"
        }
    }
    var icon: String {
        switch self {
        case .light: return "sun.max"
        case .style: return "camera.filters"
        case .local: return "circle.dashed"
        case .portrait: return "person.crop.circle"
        case .scene: return "mountain.2"
        case .repair: return "bandage"
        }
    }
}

enum DeliveryPage: String, CaseIterable, Identifiable {
    case export, idPhoto
    var id: String { rawValue }
    var title: String { self == .export ? "导出照片" : "证件照" }
    var icon: String { self == .export ? "square.and.arrow.up" : "person.text.rectangle" }
}
