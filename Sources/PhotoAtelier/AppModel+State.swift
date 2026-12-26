import AppKit
import CoreImage
import PhotoCore

/// Forwards to the stores that own the state. New views should observe the store.
extension AppModel {
    // LibraryStore
    var inputRoot: URL? { get { library.inputRoot } set { library.inputRoot = newValue } }
    var photos: [PhotoItem] { get { library.photos } set { library.photos = newValue } }
    var selectedID: String? { get { library.selectedID } set { library.selectedID = newValue } }
    var selectedIDs: Set<String> { get { library.selectedIDs } set { library.selectedIDs = newValue } }
    var cullFilter: PhotoCullFilter { get { library.cullFilter } set { library.cullFilter = newValue } }
    var sortDimension: PhotoSortDimension { get { library.sortDimension } set { library.sortDimension = newValue } }
    var sortAscending: Bool { get { library.sortAscending } set { library.sortAscending = newValue } }
    var libraryLayout: PhotoLibraryLayout { get { library.libraryLayout } set { library.libraryLayout = newValue } }
    var gridColumnCount: Int { get { library.gridColumnCount } set { library.gridColumnCount = newValue } }
    var autoCullBusy: Bool { get { library.autoCullBusy } set { library.autoCullBusy = newValue } }
    var autoCullProgress: Double { get { library.autoCullProgress } set { library.autoCullProgress = newValue } }
    var scanning: Bool { get { library.scanning } set { library.scanning = newValue } }
    var importIssues: [String] { get { library.importIssues } set { library.importIssues = newValue } }
    var thumbnails: [String: NSImage] { get { library.thumbnails } set { library.thumbnails = newValue } }
    var showRenameCopyAlert: Bool { get { library.showRenameCopyAlert } set { library.showRenameCopyAlert = newValue } }
    var renameCopyNewName: String { get { library.renameCopyNewName } set { library.renameCopyNewName = newValue } }
    var tetheredConfig: TetheredWatchConfiguration { get { library.tetheredConfig } set { library.tetheredConfig = newValue } }
    var tetheredState: TetheredWatchState { get { library.tetheredState } set { library.tetheredState = newValue } }
    var showTetheredSheet: Bool { get { library.showTetheredSheet } set { library.showTetheredSheet = newValue } }

    // EditingStore
    var isReferencePinned: Bool { get { editing.isReferencePinned } set { editing.isReferencePinned = newValue } }
    var adjustments: AdjustmentSettings { get { editing.adjustments } set { editing.adjustments = newValue } }
    var copiedAdjustments: AdjustmentSettings? { get { editing.copiedAdjustments } set { editing.copiedAdjustments = newValue } }
    var copiedLUT: String? { get { editing.copiedLUT } set { editing.copiedLUT = newValue } }
    var showSelectiveSyncSheet: Bool { get { editing.showSelectiveSyncSheet } set { editing.showSelectiveSyncSheet = newValue } }
    var syncOptions: AdjustmentSyncOptions { get { editing.syncOptions } set { editing.syncOptions = newValue } }
    var lutOptions: [LUTOption] { get { editing.lutOptions } set { editing.lutOptions = newValue } }
    var lutLibraryBusy: Bool { get { editing.lutLibraryBusy } set { editing.lutLibraryBusy = newValue } }
    var lutImportCompleted: Int { get { editing.lutImportCompleted } set { editing.lutImportCompleted = newValue } }
    var lutImportTotal: Int { get { editing.lutImportTotal } set { editing.lutImportTotal = newValue } }
    var lutLibraryMessages: [String] { get { editing.lutLibraryMessages } set { editing.lutLibraryMessages = newValue } }
    var showStyleBrowser: Bool { get { editing.showStyleBrowser } set { editing.showStyleBrowser = newValue } }
    var selectedLUT: String { get { editing.selectedLUT } set { editing.selectedLUT = newValue } }
    var undoTitle: String? { get { editing.undoTitle } set { editing.undoTitle = newValue } }
    var redoTitle: String? { get { editing.redoTitle } set { editing.redoTitle = newValue } }
    var regionalSuggestions: [RegionalAdjustmentSuggestion] { get { editing.regionalSuggestions } set { editing.regionalSuggestions = newValue } }
    var analysis: PhotoAnalysis? { get { editing.analysis } set { editing.analysis = newValue } }
    var analysisBusy: Bool { get { editing.analysisBusy } set { editing.analysisBusy = newValue } }
    var analysisError: String? { get { editing.analysisError } set { editing.analysisError = newValue } }
    var proposalPreviews: [String: NSImage] { get { editing.proposalPreviews } set { editing.proposalPreviews = newValue } }
    var automaticRecipe: AutomaticBatchRecipe? { get { editing.automaticRecipe } set { editing.automaticRecipe = newValue } }
    var sceneIntent: PhotoSceneIntent { get { editing.sceneIntent } set { editing.sceneIntent = newValue } }
    var portraitFaceStatus: PortraitFaceStatus { get { editing.portraitFaceStatus } set { editing.portraitFaceStatus = newValue } }
    var portraitSelectedCategory: PortraitCategory { get { editing.portraitSelectedCategory } set { editing.portraitSelectedCategory = newValue } }
    var portraitBypassedModules: Set<PortraitModuleType> { get { editing.portraitBypassedModules } set { editing.portraitBypassedModules = newValue } }
    var portraitMasterIntensity: Double { get { editing.portraitMasterIntensity } set { editing.portraitMasterIntensity = newValue } }
    var primaryFaceBoundingBox: CGRect? { get { editing.primaryFaceBoundingBox } set { editing.primaryFaceBoundingBox = newValue } }
    var primaryFaceLandmarks: FaceLandmarkSet? { get { editing.primaryFaceLandmarks } set { editing.primaryFaceLandmarks = newValue } }
    var selectedPersonIndex: Int? { get { editing.selectedPersonIndex } set { editing.selectedPersonIndex = newValue } }
    var referenceColorThumbnail: NSImage? { get { editing.referenceColorThumbnail } set { editing.referenceColorThumbnail = newValue } }
    var referenceColorThumbnailProfile: ReferenceColorProfile? { get { editing.referenceColorThumbnailProfile } set { editing.referenceColorThumbnailProfile = newValue } }
    var referenceColorSourceName: String? { get { editing.referenceColorSourceName } set { editing.referenceColorSourceName = newValue } }
    var referenceColorBusy: Bool { get { editing.referenceColorBusy } set { editing.referenceColorBusy = newValue } }

    // CanvasToolStore
    var selectedMask: UUID? { get { tools.selectedMask } set { tools.selectedMask = newValue } }
    var drawingMask: Bool { get { tools.drawingMask } set { tools.drawingMask = newValue } }
    var maskKind: MaskKind { get { tools.maskKind } set { tools.maskKind = newValue } }
    var showMaskOverlay: Bool { get { tools.showMaskOverlay } set { tools.showMaskOverlay = newValue } }
    var maskDrawMode: MaskDrawMode { get { tools.maskDrawMode } set { tools.maskDrawMode = newValue } }
    var brushRadius: Double { get { tools.brushRadius } set { tools.brushRadius = newValue } }
    var brushFeather: Double { get { tools.brushFeather } set { tools.brushFeather = newValue } }
    var maskEditMode: Bool { get { tools.maskEditMode } set { tools.maskEditMode = newValue } }
    var pickingMaskColor: Bool { get { tools.pickingMaskColor } set { tools.pickingMaskColor = newValue } }
    var showMaskCoverage: Bool { get { tools.showMaskCoverage } set { tools.showMaskCoverage = newValue } }
    var liquifyBrushActive: Bool { get { tools.liquifyBrushActive } set { tools.liquifyBrushActive = newValue } }
    var liquifyBrushMode: WarpStroke.Mode { get { tools.liquifyBrushMode } set { tools.liquifyBrushMode = newValue } }
    var liquifyBrushRadius: Double { get { tools.liquifyBrushRadius } set { tools.liquifyBrushRadius = newValue } }
    var liquifyBrushStrength: Double { get { tools.liquifyBrushStrength } set { tools.liquifyBrushStrength = newValue } }
    var liquifyStrokeInProgress: Bool { get { tools.liquifyStrokeInProgress } set { tools.liquifyStrokeInProgress = newValue } }
    var liquifyDraftStroke: WarpStroke? { get { tools.liquifyDraftStroke } set { tools.liquifyDraftStroke = newValue } }
    var repairBrushActive: Bool { get { tools.repairBrushActive } set { tools.repairBrushActive = newValue } }
    var repairBrushMode: RepairBrushMode { get { tools.repairBrushMode } set { tools.repairBrushMode = newValue } }
    var repairBrushRadius: Double { get { tools.repairBrushRadius } set { tools.repairBrushRadius = newValue } }
    var repairBrushFeather: Double { get { tools.repairBrushFeather } set { tools.repairBrushFeather = newValue } }
    var repairBrushStrength: Double { get { tools.repairBrushStrength } set { tools.repairBrushStrength = newValue } }
    var repairCloneSource: MaskPoint? { get { tools.repairCloneSource } set { tools.repairCloneSource = newValue } }
    var repairSamplingCloneSource: Bool { get { tools.repairSamplingCloneSource } set { tools.repairSamplingCloneSource = newValue } }
    var repairStrokeInProgress: Bool { get { tools.repairStrokeInProgress } set { tools.repairStrokeInProgress = newValue } }
    var repairDraftStroke: RepairStroke? { get { tools.repairDraftStroke } set { tools.repairDraftStroke = newValue } }
    var maskOverlayOpacity: Double { get { tools.maskOverlayOpacity } set { tools.maskOverlayOpacity = newValue } }
    var maskOverlayImage: NSImage? { get { tools.maskOverlayImage } set { tools.maskOverlayImage = newValue } }
    var maskInspection: MaskInspection? { get { tools.maskInspection } set { tools.maskInspection = newValue } }

    // PreviewStore
    var styleReference: CIImage? { get { previewing.styleReference } set { previewing.styleReference = newValue } }
    var showNativeInspection: Bool { get { previewing.showNativeInspection } set { previewing.showNativeInspection = newValue } }
    var nativeInspectionRegion: NativeInspectionRegion { get { previewing.nativeInspectionRegion } set { previewing.nativeInspectionRegion = newValue } }
    var beforeImage: NSImage? { get { previewing.beforeImage } set { previewing.beforeImage = newValue } }
    var afterImage: NSImage? { get { previewing.afterImage } set { previewing.afterImage = newValue } }
    var comparisonMode: ComparisonMode { get { previewing.comparisonMode } set { previewing.comparisonMode = newValue } }
    var histogram: [Double] { get { previewing.histogram } set { previewing.histogram = newValue } }
    var previewReport: ProcessingReport { get { previewing.previewReport } set { previewing.previewReport = newValue } }
    var previewBusy: Bool { get { previewing.previewBusy } set { previewing.previewBusy = newValue } }
    var focusOnFaceEvent: Int { get { previewing.focusOnFaceEvent } set { previewing.focusOnFaceEvent = newValue } }
    var showFaceLandmarksHUD: Bool { get { previewing.showFaceLandmarksHUD } set { previewing.showFaceLandmarksHUD = newValue } }
    var holdOriginalActive: Bool { get { previewing.holdOriginalActive } set { previewing.holdOriginalActive = newValue } }
    var comparisonLayout: ComparisonLayout { get { previewing.comparisonLayout } set { previewing.comparisonLayout = newValue } }

    // DeliveryStore
    var outputRoot: URL? { get { delivery.outputRoot } set { delivery.outputRoot = newValue } }
    var exportSelectionOptions: ExportSelectionOptions { get { delivery.exportSelectionOptions } set { delivery.exportSelectionOptions = newValue } }
    var exportSettings: ExportSettings { get { delivery.exportSettings } set { delivery.exportSettings = newValue } }
    var batchConcurrency: Int { get { delivery.batchConcurrency } set { delivery.batchConcurrency = newValue } }
    var batchRunning: Bool { get { delivery.batchRunning } set { delivery.batchRunning = newValue } }
    var processed: Int { get { delivery.processed } set { delivery.processed = newValue } }
    var succeeded: Int { get { delivery.succeeded } set { delivery.succeeded = newValue } }
    var failed: Int { get { delivery.failed } set { delivery.failed = newValue } }
    var skipped: Int { get { delivery.skipped } set { delivery.skipped = newValue } }
    var currentFile: String { get { delivery.currentFile } set { delivery.currentFile = newValue } }
    var batchMessages: [String] { get { delivery.batchMessages } set { delivery.batchMessages = newValue } }
    var lastManifest: URL? { get { delivery.lastManifest } set { delivery.lastManifest = newValue } }
    var lastDeliveryPage: URL? { get { delivery.lastDeliveryPage } set { delivery.lastDeliveryPage = newValue } }
    var deliveryPageBusy: Bool { get { delivery.deliveryPageBusy } set { delivery.deliveryPageBusy = newValue } }
    var deliveryServerRunning: Bool { get { delivery.deliveryServerRunning } set { delivery.deliveryServerRunning = newValue } }
    var deliveryServerLocalURL: String? { get { delivery.deliveryServerLocalURL } set { delivery.deliveryServerLocalURL = newValue } }
    var deliveryServerLANURL: String? { get { delivery.deliveryServerLANURL } set { delivery.deliveryServerLANURL = newValue } }
}
