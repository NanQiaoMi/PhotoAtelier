import Foundation
import CoreImage
import PhotoCore

/// Face detection, portrait refinement, make-up and per-person profiles.
extension AppModel {
    // MARK: Portrait contract (limits, coverage, recipe version)

    /// The portrait pipeline (`PortraitSemanticMaskProvider`) evaluates at most
    /// four faces. The UI detection must use the same cap so the panel never
    /// reports a face count the retouch cannot actually process.
    static let portraitMaximumFaces = 4
    /// A skin matte covering no more than this fraction of the frame is treated
    /// as unusable (gray/blank frames, false positives). The rule lives in
    /// PhotoCore so the portrait inspector and the skin-limited reference-color
    /// stage share one threshold.
    static let portraitMinimumSkinCoverage = PhotoEngine.minimumSkinMaskCoverage

    static func isUsableSkinCoverage(_ coverage: Double) -> Bool {
        PhotoEngine.isUsableSkinCoverage(coverage)
    }

    /// Fraction of the frame covered by a soft matte, sampled by PhotoCore at most
    /// 128px on the longest edge; used only for UI state decisions, never output.
    static func portraitSkinCoverage(of mask: CIImage, context: CIContext) -> Double {
        PhotoEngine.skinMaskCoverage(of: mask, context: context)
    }

    /// True when the adjustment payload requires recipe version 10 because of the
    /// portrait field. The save path uses this so non-neutral portrait settings
    /// cannot silently be written as v9 (which `validateVersion` rejects).
    static func portraitRecipeNeedsVersion10(_ adjustments: AdjustmentSettings) -> Bool {
        !(adjustments.portrait?.isNeutral ?? true)
    }

    /// Version written for a portrait-only payload: neutral stays v9, any
    /// non-neutral control upgrades to v10.
    static func portraitRecipeVersion(_ settings: PortraitRefinementSettings) -> Int {
        settings.isNeutral ? 9 : 10
    }

    /// Direct debug assertion of the portrait contract. Runs on every debug app
    /// launch (including `--self-test`) and prints its result when smoke-testing,
    /// so the v10-upgrade rule and the face/coverage limits are exercised by the
    /// app itself instead of only by review.
    static func portraitContractSelfCheckFailure() -> String? {
        if portraitMaximumFaces != 4 {
            return "portraitMaximumFaces must stay 4 to match PortraitSemanticMaskProvider"
        }
        guard portraitMinimumSkinCoverage > 0 else {
            return "portraitMinimumSkinCoverage must be positive"
        }
        if isUsableSkinCoverage(0) || isUsableSkinCoverage(portraitMinimumSkinCoverage)
            || !isUsableSkinCoverage(portraitMinimumSkinCoverage * 2)
            || isUsableSkinCoverage(Double.nan) || isUsableSkinCoverage(Double.infinity) {
            return "isUsableSkinCoverage threshold behaviour is wrong"
        }
        if portraitRecipeVersion(PortraitRefinementSettings()) != 9 {
            return "neutral portrait settings must stay on recipe v9"
        }
        if portraitRecipeVersion(PortraitRefinementSettings(blemishStrength: 0.2)) != 10 {
            return "non-neutral portrait settings must save as recipe v10"
        }
        var neutral = AdjustmentSettings()
        neutral.portrait = PortraitRefinementSettings()
        if portraitRecipeNeedsVersion10(neutral) {
            return "explicitly neutral portrait settings must not require v10"
        }
        var active = AdjustmentSettings()
        active.portrait = PortraitRefinementSettings(teethWhiten: 0.3)
        if !portraitRecipeNeedsVersion10(active) {
            return "non-neutral portrait settings must require v10"
        }
        // P1-6 liquify contract: non-neutral liquify must save as v11, explicitly
        // neutral liquify must stay on the legacy version.
        var activeLiquify = AdjustmentSettings()
        activeLiquify.liquify = FaceReshapeSettings(preset: .youthful)
        if PhotoEngine.requiredRecipeVersion(adjustments: activeLiquify, automatic: nil) != 11 {
            return "non-neutral liquify settings must require recipe v11"
        }
        var neutralLiquify = AdjustmentSettings()
        neutralLiquify.liquify = FaceReshapeSettings()
        if PhotoEngine.requiredRecipeVersion(adjustments: neutralLiquify, automatic: nil) != 9 {
            return "explicitly neutral liquify settings must not require v11"
        }
        var strokeOnlyLiquify = AdjustmentSettings()
        strokeOnlyLiquify.liquify = FaceReshapeSettings(strokes: [
            WarpStroke(mode: .push, points: [MaskPoint(x: 0.4, y: 0.5), MaskPoint(x: 0.6, y: 0.5)],
                       radius: 0.08, strength: 0.6)
        ])
        if PhotoEngine.requiredRecipeVersion(adjustments: strokeOnlyLiquify, automatic: nil) != 11 {
            return "manual liquify strokes must require recipe v11"
        }
        // P1-6 review F1: preset+slider edits must stay inside the validated
        // -1...1 explicit range (otherwise the whole preview is rejected).
        if Self.liquifyExplicitValue(forEffective: -1, presetValue: 0.55) != -1 {
            return "liquify slider must clamp preset-relative offsets (negative side)"
        }
        if Self.liquifyExplicitValue(forEffective: 1, presetValue: -0.30) != 1 {
            return "liquify slider must clamp preset-relative offsets (positive side)"
        }
        if abs(Self.liquifyExplicitValue(forEffective: 0.2, presetValue: 0.55) - (-0.35)) > 1e-12 {
            return "liquify slider offset arithmetic is wrong"
        }
        // P1-6 review F5: a neutral setting with protection disabled must stay
        // stored so the toggle cannot bounce back.
        if Self.collapsedLiquifySettings(FaceReshapeSettings()) != nil {
            return "neutral liquify with default protection must collapse to nil"
        }
        var unprotected = FaceReshapeSettings()
        unprotected.backgroundProtection = false
        if Self.collapsedLiquifySettings(unprotected) == nil {
            return "neutral liquify with protection disabled must be kept"
        }
        // P1-B certificate photo contract: active settings require v12, while an
        // explicitly disabled (neutral) field keeps the legacy version path.
        var activeCertificate = AdjustmentSettings()
        activeCertificate.certificatePhoto = CertificatePhotoSettings(enabled: true,
                                                                      size: .oneInch)
        if PhotoEngine.requiredRecipeVersion(adjustments: activeCertificate, automatic: nil) != 12 {
            return "active certificate photo settings must require recipe v12"
        }
        var neutralCertificate = AdjustmentSettings()
        neutralCertificate.certificatePhoto = CertificatePhotoSettings(enabled: false,
                                                                        size: .oneInch)
        if PhotoEngine.requiredRecipeVersion(adjustments: neutralCertificate, automatic: nil) != 9 {
            return "explicitly neutral certificate settings must not require v12"
        }
        var legacyCertificateRecipe = Recipe(adjustments: activeCertificate)
        legacyCertificateRecipe.version = 11
        if (try? legacyCertificateRecipe.validateVersion()) != nil {
            return "v11 recipe must reject an active certificate stage"
        }
        var v12CertificateRecipe = legacyCertificateRecipe
        v12CertificateRecipe.version = 12
        if (try? v12CertificateRecipe.validateVersion()) == nil {
            return "v12 recipe must accept an active certificate stage"
        }
        if (try? CertificatePhotoSettings().validated()) == nil {
            return "default certificate settings must validate"
        }
        // P1-B v12 manual repair contract: non-empty strokes require v12, while an
        // empty/absent stroke list keeps the legacy version and v11 recipes reject it.
        var activeRepair = AdjustmentSettings()
        activeRepair.repairBrush = RepairBrushSettings(strokes: [
            RepairStroke(mode: .heal, points: [MaskPoint(x: 0.5, y: 0.5)], radius: 0.05)
        ])
        if PhotoEngine.requiredRecipeVersion(adjustments: activeRepair, automatic: nil) != 12 {
            return "non-empty repair brush strokes must require recipe v12"
        }
        var neutralRepair = AdjustmentSettings()
        neutralRepair.repairBrush = RepairBrushSettings()
        if PhotoEngine.requiredRecipeVersion(adjustments: neutralRepair, automatic: nil) != 9 {
            return "empty repair brush settings must not require v12"
        }
        var legacyRepairRecipe = Recipe(adjustments: activeRepair)
        legacyRepairRecipe.version = 11
        if (try? legacyRepairRecipe.validateVersion()) != nil {
            return "v11 recipe must reject non-empty repair brush strokes"
        }
        var v12RepairRecipe = legacyRepairRecipe
        v12RepairRecipe.version = 12
        if (try? v12RepairRecipe.validateVersion()) == nil {
            return "v12 recipe must accept repair brush strokes"
        }
        if (try? RepairBrushSettings().validate()) == nil {
            return "default repair brush settings must validate"
        }
        // S4: the repair-brush radius UI range must stay aligned with the engine
        // 0.0005...0.5 bounds; the clamp also guards non-finite slider input.
        if Self.repairBrushRadiusRange != 0.0005...0.5 {
            return "repair brush radius UI range must match the engine bounds"
        }
        if Self.clampedRepairBrushRadius(0.0005) != 0.0005
            || Self.clampedRepairBrushRadius(0.5) != 0.5
            || Self.clampedRepairBrushRadius(0.9) != 0.5
            || Self.clampedRepairBrushRadius(-1) != 0.0005
            || Self.clampedRepairBrushRadius(.nan) != 0.06 {
            return "repair brush radius clamp must match the engine 0.0005...0.5 bounds"
        }
        return nil
    }

    // MARK: Make-up (P1-C)

    var makeupSettings: MakeupSettings {
        if let idx = selectedPersonIndex, (adjustments.multiPerson?.enabled ?? false) {
            return effectiveMakeup(forPersonIndex: idx)
        }
        return adjustments.makeup ?? MakeupSettings()
    }

    var makeupIsActive: Bool {
        adjustments.makeup.map { !$0.isNeutral } ?? false
    }

    /// Make-up needs usable face landmarks; controls stay disabled until the
    /// background portrait detection found at least one face.
    var canEditMakeup: Bool {
        !batchRunning && afterImage != nil && portraitFaceStatus.detectedFaceCount > 0
    }

    var makeupStatusNote: String {
        if batchRunning { return "批处理进行中，妆容编辑暂不可用。" }
        if afterImage == nil { return "打开照片后可编辑妆容。" }
        if portraitFaceStatus.isDetecting { return "正在识别面部特征..." }
        if portraitFaceStatus.detectedFaceCount == 0 {
            return "未检测到人物面部 · 妆容效果将在识别到清晰面部后自动应用。"
        }
        return "已识别 \(portraitFaceStatus.detectedFaceCount) 位人物面部，原生彩妆精修已就绪。"
    }

    /// Applies one make-up edit. Only an all-default setting collapses back to
    /// `nil`: a neutral setting whose colour/radius was edited stays stored so the
    /// ColorPicker selection is not lost before an intensity is raised (the field is
    /// still neutral: no pixels change and old recipe versions stay legal).
    func updateMakeup(_ mutate: (inout MakeupSettings) -> Void) {
        if let idx = selectedPersonIndex, (adjustments.multiPerson?.enabled ?? false) {
            var mp = adjustments.multiPerson ?? MultiPersonSettings(enabled: true)
            mp.enabled = true
            let role = assignedRole(forPersonIndex: idx)
            if let pIdx = mp.individualProfiles.firstIndex(where: { $0.faceIndex == idx }) {
                var m = mp.individualProfiles[pIdx].makeupOverride ?? adjustments.makeup ?? MakeupSettings()
                mutate(&m)
                mp.individualProfiles[pIdx].makeupOverride = MakeupSettings.collapsed(m)
            } else {
                var m = adjustments.makeup ?? MakeupSettings()
                mutate(&m)
                let prof = PersonPortraitProfile(faceIndex: idx, role: role, enabled: true, makeupOverride: MakeupSettings.collapsed(m))
                mp.individualProfiles.append(prof)
            }
            adjustments.multiPerson = mp
        } else {
            var settings = adjustments.makeup ?? MakeupSettings()
            mutate(&settings)
            adjustments.makeup = MakeupSettings.collapsed(settings)
        }
    }

    func resetMakeup() {
        adjustments.makeup = nil
        status = "已归零妆容设置。"
    }

    // MARK: Portrait refinement

    /// Requests face detection on a background queue. The panel stays disabled
    /// until a useful skin matte exists, and the summary states why.
    func requestPortraitDetection(force: Bool = true) {
        guard let photo = selectedPhoto, !batchRunning else {
            invalidatePortraitDetection()
            return
        }
        if !force, portraitFaceStatus.isDetecting == false,
           portraitFaceStatus.hasCompleted, portraitFaceStatus.photoID == photo.id {
            return
        }
        let generation = UUID(); portraitDetectionGeneration = generation
        portraitFaceStatus = PortraitFaceStatus(isDetecting: true, photoID: photo.id,
            summary: "正在检测人脸与皮肤蒙版（最多处理前 \(Self.portraitMaximumFaces) 张）…")
        let engine = self.engine
        analysisQueue.async { [weak self] in
            let result = Result { () throws ->
                (faces: [FaceLandmarkSet], usableSkin: Bool, maximumCoverage: Double, demographics: [PersonDemographicRole]) in
                let loaded = try PhotoLoader.load(url: photo.url, lensCorrection: false)
                let faces = FaceSemanticAnalyzer.detect(in: loaded.image, maxFaces: Self.portraitMaximumFaces)
                let demographics = faces.map { FaceSemanticAnalyzer.estimateDemographicRole(face: $0, in: loaded.image) }
                var maximumCoverage = 0.0
                for landmarks in faces {
                    guard let skin = FaceSemanticAnalyzer.masks(image: loaded.image,
                                                                faceBounds: landmarks.boundingBox,
                                                                landmarks: landmarks).skin else { continue }
                    let coverage = Self.portraitSkinCoverage(of: skin, context: engine.context)
                    maximumCoverage = max(maximumCoverage, coverage)
                    if Self.isUsableSkinCoverage(maximumCoverage) { break }
                }
                return (faces, Self.isUsableSkinCoverage(maximumCoverage), maximumCoverage, demographics)
            }
            DispatchQueue.main.async {
                guard let self = self, self.portraitDetectionGeneration == generation else { return }
                switch result {
                case .success(let detection):
                    let confidence = detection.faces.map(\.confidence).max() ?? 0
                    let coveragePercent = String(format: "%.3f%%", detection.maximumCoverage * 100)
                    self.primaryFaceBoundingBox = detection.faces.first?.boundingBox
                    self.primaryFaceLandmarks = detection.faces.first
                    if detection.faces.isEmpty {
                        self.portraitFaceStatus = PortraitFaceStatus(hasCompleted: true,
                            photoID: photo.id, detectedDemographics: [], summary:
                            "未检测到清晰人物面部 · 人像精修功能将在识别到人脸后自动启用")
                    } else if !detection.usableSkin {
                        self.portraitFaceStatus = PortraitFaceStatus(hasCompleted: true,
                            photoID: photo.id, detectedFaceCount: detection.faces.count,
                            maximumConfidence: confidence, detectedDemographics: detection.demographics,
                            summary: "已定位人物面部轮廓（局部覆盖约 \(coveragePercent)）· 建议使用局部调整或放大面部精修")
                    } else {
                        self.portraitFaceStatus = PortraitFaceStatus(hasCompleted: true,
                            photoID: photo.id, detectedFaceCount: detection.faces.count,
                            maximumConfidence: confidence, hasUsableSkinMask: true,
                            detectedDemographics: detection.demographics,
                            summary: "✨ 已识别 \(detection.faces.count) 位人物 · 骨相与肤质网格已就绪")
                    }
                case .failure(let error):
                    self.portraitFaceStatus = PortraitFaceStatus(hasCompleted: true, photoID: photo.id,
                        detectedDemographics: [],
                        summary: "面部识别暂停：\(error.localizedDescription)")
                }
            }
        }
    }

    func invalidatePortraitDetection() {
        portraitDetectionGeneration = UUID()
        portraitFaceStatus = PortraitFaceStatus()
        selectedPersonIndex = nil
        primaryFaceBoundingBox = nil
        primaryFaceLandmarks = nil
    }

    // MARK: - P2-M: Multi-Person Face Demographic Grouping & Profiles

    func effectivePortrait(forPersonIndex idx: Int?) -> PortraitRefinementSettings {
        if let idx, let multiPerson = adjustments.multiPerson, multiPerson.enabled {
            let role = assignedRole(forPersonIndex: idx)
            if let profile = multiPerson.profile(for: idx, detectedRole: role), let p = profile.portraitOverride {
                return p
            }
        }
        return adjustments.portrait ?? PortraitRefinementSettings()
    }

    func effectiveMakeup(forPersonIndex idx: Int?) -> MakeupSettings {
        if let idx, let multiPerson = adjustments.multiPerson, multiPerson.enabled {
            let role = assignedRole(forPersonIndex: idx)
            if let profile = multiPerson.profile(for: idx, detectedRole: role), let m = profile.makeupOverride {
                return m
            }
        }
        return adjustments.makeup ?? MakeupSettings()
    }

    func effectiveFacialZonal(forPersonIndex idx: Int?) -> FacialZonalRefinementSettings {
        if let idx, let multiPerson = adjustments.multiPerson, multiPerson.enabled {
            let role = assignedRole(forPersonIndex: idx)
            if let profile = multiPerson.profile(for: idx, detectedRole: role), let z = profile.facialZonalOverride {
                return z
            }
        }
        return adjustments.facialZonal ?? FacialZonalRefinementSettings()
    }

    func effectiveEyeTeeth(forPersonIndex idx: Int?) -> EyeTeethRefinementSettings {
        if let idx, let multiPerson = adjustments.multiPerson, multiPerson.enabled {
            let role = assignedRole(forPersonIndex: idx)
            if let profile = multiPerson.profile(for: idx, detectedRole: role), let et = profile.eyeTeethOverride {
                return et
            }
        }
        return adjustments.eyeTeeth ?? EyeTeethRefinementSettings()
    }

    func effectiveBodyReshape(forPersonIndex idx: Int?) -> BodyReshapeSettings {
        if let idx, let multiPerson = adjustments.multiPerson, multiPerson.enabled {
            let role = assignedRole(forPersonIndex: idx)
            if let profile = multiPerson.profile(for: idx, detectedRole: role), let br = profile.bodyReshapeOverride {
                return br
            }
        }
        return adjustments.bodyReshape ?? BodyReshapeSettings()
    }

    func effectiveEyelidAegyoSal(forPersonIndex idx: Int?) -> EyelidAegyoSalSettings {
        if let idx, let multiPerson = adjustments.multiPerson, multiPerson.enabled {
            let role = assignedRole(forPersonIndex: idx)
            if let profile = multiPerson.profile(for: idx, detectedRole: role), let el = profile.eyelidAegyoSalOverride {
                return el
            }
        }
        return adjustments.eyelidAegyoSal ?? EyelidAegyoSalSettings()
    }

    func assignedRole(forPersonIndex idx: Int) -> PersonDemographicRole {
        if let prof = adjustments.multiPerson?.individualProfiles.first(where: { $0.faceIndex == idx }), prof.role != .unassigned {
            return prof.role
        }
        return idx < portraitFaceStatus.detectedDemographics.count ? portraitFaceStatus.detectedDemographics[idx] : .unassigned
    }

    func setPersonRole(_ role: PersonDemographicRole, forPersonIndex idx: Int) {
        var mp = adjustments.multiPerson ?? MultiPersonSettings(enabled: true)
        mp.enabled = true
        if let pIdx = mp.individualProfiles.firstIndex(where: { $0.faceIndex == idx }) {
            mp.individualProfiles[pIdx].role = role
        } else {
            var prof = PersonPortraitProfile.defaultProfile(for: role)
            prof.faceIndex = idx
            mp.individualProfiles.append(prof)
        }
        adjustments.multiPerson = mp
    }

    func applyRolePresetToPerson(_ role: PersonDemographicRole, forPersonIndex idx: Int) {
        var mp = adjustments.multiPerson ?? MultiPersonSettings(enabled: true)
        mp.enabled = true
        var prof = PersonPortraitProfile.defaultProfile(for: role)
        prof.faceIndex = idx
        if let pIdx = mp.individualProfiles.firstIndex(where: { $0.faceIndex == idx }) {
            mp.individualProfiles[pIdx] = prof
        } else {
            mp.individualProfiles.append(prof)
        }
        adjustments.multiPerson = mp
    }

    func resetPersonProfile(forPersonIndex idx: Int) {
        guard var mp = adjustments.multiPerson else { return }
        mp.individualProfiles.removeAll(where: { $0.faceIndex == idx })
        adjustments.multiPerson = mp.isNeutral ? nil : mp
    }

    /// Applies one portrait-field edit. Neutral settings collapse back to `nil`
    /// so old recipes keep the exact pre-v10 decode/encode shape.
    func updatePortraitSettings(_ mutate: (inout PortraitRefinementSettings) -> Void) {
        if let idx = selectedPersonIndex, (adjustments.multiPerson?.enabled ?? false) {
            var mp = adjustments.multiPerson ?? MultiPersonSettings(enabled: true)
            mp.enabled = true
            let role = assignedRole(forPersonIndex: idx)
            if let pIdx = mp.individualProfiles.firstIndex(where: { $0.faceIndex == idx }) {
                var p = mp.individualProfiles[pIdx].portraitOverride ?? adjustments.portrait ?? PortraitRefinementSettings()
                mutate(&p)
                mp.individualProfiles[pIdx].portraitOverride = p
            } else {
                var p = adjustments.portrait ?? PortraitRefinementSettings()
                mutate(&p)
                let prof = PersonPortraitProfile(faceIndex: idx, role: role, enabled: true, portraitOverride: p)
                mp.individualProfiles.append(prof)
            }
            adjustments.multiPerson = mp
        } else {
            var settings = adjustments.portrait ?? PortraitRefinementSettings()
            mutate(&settings)
            adjustments.portrait = settings.isNeutral ? nil : settings
        }
    }

    func setPortraitToneReference(_ reference: PortraitToneReference) {
        var settings = adjustments.portrait ?? PortraitRefinementSettings()
        settings.skinToneReference = reference
        if settings.isNeutral { adjustments.portrait = nil } else { adjustments.portrait = settings }
    }

    /// Conservative "light retouch" starting point. Requires a usable face so the
    /// button cannot silently do nothing on a frame without landmarks.
    func applyLightPortraitStart() {
        guard portraitFaceStatus.hasUsableSkinMask, !batchRunning else {
            status = "未检测到可用人脸或皮肤蒙版，无法应用人像精修起点。"
            return
        }
        adjustments.portrait = PortraitRefinementSettings(
            blemishStrength: 0.25, skinSmoothing: 0.45,
            dodgeBurn: 0.30, structure: 0.15, texture: 0.15,
            gloss: 0.15, teethWhiten: 0.20, eyeBrighten: 0.20, skinToneUnify: 0.20)
        status = "已应用轻度人像精修起点；请逐张预览确认，算法不保证真实照片效果。"
    }

    func resetPortraitSettings() {
        adjustments.portrait = nil
        status = "已归零人像调整。"
    }
}
