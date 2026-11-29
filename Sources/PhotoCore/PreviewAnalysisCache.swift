import Foundation

/// Preview-only cache for Vision face landmarks.
///
/// The value contains normalized geometry, never pixels. AppModel owns one
/// cache per selected photo and resets it whenever the preview source, lens
/// settings or file version change; export callers never pass one, so batch
/// output always runs a fresh detector.
///
/// Keys are canonical `AdjustmentSettings` snapshots of only the stages that
/// run before the detector. Portrait/make-up/expression sliders therefore do
/// not invalidate the landmarks they consume, while a tone, geometry, liquify
/// or repair change does.
public final class PreviewAnalysisCache {
    public enum Scope: Hashable {
        /// Detection inside `applyLiquify`, before color tools and repairs.
        case liquify
        /// Shared detection used by portrait, reference color and face-aware
        /// modules after liquify/color tools/lens effects/repair brush.
        case primary
    }

    private struct Entry {
        let key: AdjustmentSettings
        let faces: [FaceLandmarkSet]
    }

    private var entries: [Scope: Entry] = [:]
    private let lock = NSLock()

    public init() {}

    /// Clears every entry. Call on photo/source/lens change.
    public func reset() {
        lock.lock(); defer { lock.unlock() }
        entries.removeAll()
    }

    /// Returns the cached landmarks for an exactly matching pre-detection key.
    /// An empty array is a valid cached "no face" result.
    public func faces(for scope: Scope, key: AdjustmentSettings) -> [FaceLandmarkSet]? {
        lock.lock(); defer { lock.unlock() }
        guard let entry = entries[scope], entry.key == key else { return nil }
        return entry.faces
    }

    /// Stores the detector result, including an empty result.
    public func store(_ faces: [FaceLandmarkSet], for scope: Scope, key: AdjustmentSettings) {
        lock.lock(); defer { lock.unlock() }
        entries[scope] = Entry(key: key, faces: faces)
    }

    /// Inputs that can change the image handed to the liquify detector:
    /// basic tone plus geometry. Lens-correction fields are included for
    /// caller clarity even though the engine receives an already-corrected
    /// preview image.
    public static func liquifyKey(_ settings: AdjustmentSettings) -> AdjustmentSettings {
        var key = AdjustmentSettings()
        copyBasicTone(settings, into: &key)
        key.autoStraighten = settings.autoStraighten
        key.rotationDegrees = settings.rotationDegrees
        key.verticalPerspective = settings.verticalPerspective
        key.horizontalPerspective = settings.horizontalPerspective
        key.lensCorrection = settings.lensCorrection
        key.lensProfileID = settings.lensProfileID
        key.lensCropFactor = settings.lensCropFactor
        key.lensFocalLength = settings.lensFocalLength
        return key
    }

    /// Inputs that can change the image handed to the shared face detector:
    /// the liquify key plus liquify, color tools, lens effects and repair.
    /// The make-up / multi-person flags are reduced to booleans because they
    /// only raise the detector's face-count limit; their strengths are not
    /// part of the detection input.
    public static func primaryKey(_ settings: AdjustmentSettings) -> AdjustmentSettings {
        var key = liquifyKey(settings)
        key.liquify = settings.liquify
        key.colorTools = settings.colorTools
        key.lensEffects = settings.lensEffects
        key.repairBrush = settings.repairBrush
        key.makeup = (settings.makeup.map { !$0.isNeutral } ?? false) ? MakeupSettings() : nil
        let multiPersonActive = settings.multiPerson.map { $0.enabled && !$0.isNeutral } ?? false
        key.multiPerson = multiPersonActive ? MultiPersonSettings() : nil
        return key
    }

    private static func copyBasicTone(_ settings: AdjustmentSettings,
                                      into key: inout AdjustmentSettings) {
        key.autoExposure = settings.autoExposure
        key.autoWhiteBalance = settings.autoWhiteBalance
        key.exposureEV = settings.exposureEV
        key.temperature = settings.temperature
        key.tint = settings.tint
        key.contrast = settings.contrast
        key.saturation = settings.saturation
        key.highlights = settings.highlights
        key.shadows = settings.shadows
        key.tonalCurve = settings.tonalCurve
        // Basic tone uses color harmony to protect saturated adjustments.
        key.colorHarmony = settings.colorHarmony
    }
}
