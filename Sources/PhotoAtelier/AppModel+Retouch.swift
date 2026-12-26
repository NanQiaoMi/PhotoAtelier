import AppKit
import PhotoCore

/// Settings of the individual retouching modules.
extension AppModel {
    // MARK: Certificate photo / background replacement (P1-B)

    /// Current certificate-photo settings; the field is optional for v1–v11
    /// recipe pixel compatibility and `enabled == false` is the neutral state.
    var certificatePhotoSettings: CertificatePhotoSettings {
        adjustments.certificatePhoto ?? CertificatePhotoSettings()
    }

    var certificateIsActive: Bool {
        adjustments.certificatePhoto.map { !$0.isNeutral } ?? false
    }

    /// Applies one certificate-photo edit. The field is kept while the panel is
    /// used (even disabled, which is explicitly neutral) so the UI state and
    /// background/shadow choices survive; reset removes it entirely.
    func updateCertificatePhoto(_ mutate: (inout CertificatePhotoSettings) -> Void) {
        var settings = adjustments.certificatePhoto ?? CertificatePhotoSettings()
        mutate(&settings)
        adjustments.certificatePhoto = settings
    }

    func setCertificatePhotoEnabled(_ enabled: Bool) {
        updateCertificatePhoto { settings in
            settings.enabled = enabled
            if enabled, settings.size == nil { settings.size = .oneInch }
        }
        status = enabled
            ? "证件照/换背景已启用：预览会逐张检测人物；无人物时显式跳过并说明。"
            : "证件照/换背景已关闭（显式中性）：不改像素，旧配方路径保持不变。"
    }

    func resetCertificatePhoto() {
        adjustments.certificatePhoto = nil
        status = "已移除证件照/换背景设置（配方回到 v1–v11 兼容路径）。"
    }

    /// Imports a local background image via the standard open panel. Only local
    /// image files are stored; nothing is uploaded or fetched from the network.
    func importCertificateBackgroundImage() {
        let panel = NSOpenPanel()
        panel.title = "选择本地背景图片"
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.png, .jpeg, .tiff]
        panel.prompt = "使用"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        updateCertificatePhoto { settings in
            settings.backgroundSource = .image
            settings.backgroundImagePath = url.path
            settings.enabled = true
            if settings.size == nil { settings.size = .oneInch }
        }
        status = "已选择本地背景图片：\(url.lastPathComponent)；预览按比例裁切填满画面。"
    }

    // MARK: Studio backdrop refinement (P2-D)

    var backdropSettings: BackdropRefinementSettings {
        adjustments.backdrop ?? BackdropRefinementSettings()
    }

    var backdropIsActive: Bool {
        adjustments.backdrop.map { !$0.isNeutral } ?? false
    }

    func updateBackdrop(_ mutate: (inout BackdropRefinementSettings) -> Void) {
        var settings = adjustments.backdrop ?? BackdropRefinementSettings()
        mutate(&settings)
        adjustments.backdrop = settings
    }

    func setBackdropEnabled(_ enabled: Bool) {
        updateBackdrop { settings in
            settings.enabled = enabled
        }
        status = enabled
            ? "影棚背景修复已启用：智能平整背景纸折痕并清除污斑，保护人物边缘与自然接触阴影。"
            : "影棚背景修复已关闭（显式中性）：不改像素，原有路径保持不变。"
    }

    func resetBackdrop() {
        adjustments.backdrop = nil
        status = "已重置影棚背景修复设置。"
    }

    // MARK: - Smart clothing wrinkle smoothing (P2-F)

    var clothingSettings: ClothingRefinementSettings {
        adjustments.clothing ?? ClothingRefinementSettings()
    }

    var clothingIsActive: Bool {
        adjustments.clothing.map { !$0.isNeutral } ?? false
    }

    func updateClothing(_ mutate: (inout ClothingRefinementSettings) -> Void) {
        var settings = adjustments.clothing ?? ClothingRefinementSettings()
        mutate(&settings)
        adjustments.clothing = settings
    }

    func setClothingEnabled(_ enabled: Bool) {
        updateClothing { settings in
            settings.enabled = enabled
        }
        status = enabled
            ? "衣物平整与祛皱已启用：平滑面料折痕与褶皱，保护纺织纹理与人物皮肤。"
            : "衣物平整与祛皱已关闭（显式中性）：不改像素，原有路径保持不变。"
    }

    func resetClothing() {
        adjustments.clothing = nil
        status = "已重置衣物平整设置。"
    }

    // MARK: - Smart body and hand skin refinement (P2-G)

    var bodySkinSettings: BodySkinRefinementSettings {
        adjustments.bodySkin ?? BodySkinRefinementSettings()
    }

    var bodySkinIsActive: Bool {
        adjustments.bodySkin.map { !$0.isNeutral } ?? false
    }

    func updateBodySkin(_ mutate: (inout BodySkinRefinementSettings) -> Void) {
        var settings = adjustments.bodySkin ?? BodySkinRefinementSettings()
        mutate(&settings)
        adjustments.bodySkin = settings
    }

    func setBodySkinEnabled(_ enabled: Bool) {
        updateBodySkin { settings in
            settings.enabled = enabled
        }
        status = enabled
            ? "身体与手部美肤已启用：平整颈纹、淡化青筋、身体中性灰磨皮与肤色统一。"
            : "身体与手部美肤已关闭（显式中性）：不改像素，原有路径保持不变。"
    }

    func resetBodySkin() {
        adjustments.bodySkin = nil
        status = "已重置身体与手部美肤设置。"
    }

    // MARK: - Smart facial zonal wrinkle smoothing & anti-shine (P2-H)

    var facialZonalSettings: FacialZonalRefinementSettings {
        if let idx = selectedPersonIndex, (adjustments.multiPerson?.enabled ?? false) {
            return effectiveFacialZonal(forPersonIndex: idx)
        }
        return adjustments.facialZonal ?? FacialZonalRefinementSettings()
    }

    var facialZonalIsActive: Bool {
        adjustments.facialZonal.map { !$0.isNeutral } ?? false
    }

    func updateFacialZonal(_ mutate: (inout FacialZonalRefinementSettings) -> Void) {
        if let idx = selectedPersonIndex, (adjustments.multiPerson?.enabled ?? false) {
            var mp = adjustments.multiPerson ?? MultiPersonSettings(enabled: true)
            mp.enabled = true
            let role = assignedRole(forPersonIndex: idx)
            if let pIdx = mp.individualProfiles.firstIndex(where: { $0.faceIndex == idx }) {
                var z = mp.individualProfiles[pIdx].facialZonalOverride ?? adjustments.facialZonal ?? FacialZonalRefinementSettings()
                mutate(&z)
                mp.individualProfiles[pIdx].facialZonalOverride = z
            } else {
                var z = adjustments.facialZonal ?? FacialZonalRefinementSettings()
                mutate(&z)
                let prof = PersonPortraitProfile(faceIndex: idx, role: role, enabled: true, facialZonalOverride: z)
                mp.individualProfiles.append(prof)
            }
            adjustments.multiPerson = mp
        } else {
            var settings = adjustments.facialZonal ?? FacialZonalRefinementSettings()
            mutate(&settings)
            adjustments.facialZonal = settings
        }
    }

    func setFacialZonalEnabled(_ enabled: Bool) {
        updateFacialZonal { settings in
            settings.enabled = enabled
        }
        status = enabled
            ? "面部五区精修已启用：淡化黑眼圈、平整眼袋泪沟、抚平法令纹与抬头纹、面部去油光与下颌线修容。"
            : "面部五区精修已关闭（显式中性）：不改像素，原有路径保持不变。"
    }

    func resetFacialZonal() {
        adjustments.facialZonal = nil
        status = "已重置面部五区精修设置。"
    }

    // MARK: - P2-N: Eye Catchlight & Aesthetic Teeth Refinement

    var currentEyeTeethSettings: EyeTeethRefinementSettings {
        if let idx = selectedPersonIndex, (adjustments.multiPerson?.enabled ?? false) {
            return effectiveEyeTeeth(forPersonIndex: idx)
        }
        return adjustments.eyeTeeth ?? EyeTeethRefinementSettings()
    }

    var eyeTeethIsActive: Bool {
        adjustments.eyeTeeth.map { !$0.isNeutral } ?? false
    }

    func updateEyeTeeth(_ mutate: (inout EyeTeethRefinementSettings) -> Void) {
        if let idx = selectedPersonIndex, (adjustments.multiPerson?.enabled ?? false) {
            var mp = adjustments.multiPerson ?? MultiPersonSettings(enabled: true)
            mp.enabled = true
            let role = assignedRole(forPersonIndex: idx)
            if let pIdx = mp.individualProfiles.firstIndex(where: { $0.faceIndex == idx }) {
                var et = mp.individualProfiles[pIdx].eyeTeethOverride ?? adjustments.eyeTeeth ?? EyeTeethRefinementSettings()
                mutate(&et)
                mp.individualProfiles[pIdx].eyeTeethOverride = et
            } else {
                var et = adjustments.eyeTeeth ?? EyeTeethRefinementSettings()
                mutate(&et)
                var prof = PersonPortraitProfile.defaultProfile(for: role)
                prof.faceIndex = idx
                prof.eyeTeethOverride = et
                mp.individualProfiles.append(prof)
            }
            adjustments.multiPerson = mp
        } else {
            var settings = adjustments.eyeTeeth ?? EyeTeethRefinementSettings()
            mutate(&settings)
            adjustments.eyeTeeth = settings
        }
    }

    func setEyeTeethEnabled(_ enabled: Bool) {
        updateEyeTeeth { settings in
            settings.enabled = enabled
        }
        status = enabled
            ? "眼神光与牙齿美学精修已启用：眼镜去反光、眼白去红血丝、虹膜明眸、摄影级眼神光、牙齿污斑净化与珐琅质微光。"
            : "眼神光与牙齿美学精修已关闭（显式中性）：不改像素，原有路径保持不变。"
    }

    func resetEyeTeeth() {
        adjustments.eyeTeeth = nil
        status = "已重置眼神光与牙齿美学精修设置。"
    }

    // MARK: - Smart body reshaping & skeleton posture refinement (P2-O)

    var bodyReshapeSettings: BodyReshapeSettings {
        if let idx = selectedPersonIndex, (adjustments.multiPerson?.enabled ?? false) {
            return effectiveBodyReshape(forPersonIndex: idx)
        }
        return adjustments.bodyReshape ?? BodyReshapeSettings()
    }

    var bodyReshapeIsActive: Bool {
        adjustments.bodyReshape.map { !$0.isNeutral } ?? false
    }

    func updateBodyReshape(_ mutate: (inout BodyReshapeSettings) -> Void) {
        if let idx = selectedPersonIndex, (adjustments.multiPerson?.enabled ?? false) {
            var mp = adjustments.multiPerson ?? MultiPersonSettings(enabled: true)
            mp.enabled = true
            let role = assignedRole(forPersonIndex: idx)
            if let pIdx = mp.individualProfiles.firstIndex(where: { $0.faceIndex == idx }) {
                var br = mp.individualProfiles[pIdx].bodyReshapeOverride ?? adjustments.bodyReshape ?? BodyReshapeSettings()
                mutate(&br)
                mp.individualProfiles[pIdx].bodyReshapeOverride = br
            } else {
                var br = adjustments.bodyReshape ?? BodyReshapeSettings()
                mutate(&br)
                var prof = PersonPortraitProfile.defaultProfile(for: role)
                prof.faceIndex = idx
                prof.bodyReshapeOverride = br
                mp.individualProfiles.append(prof)
            }
            adjustments.multiPerson = mp
        } else {
            var settings = adjustments.bodyReshape ?? BodyReshapeSettings()
            mutate(&settings)
            adjustments.bodyReshape = settings
        }
    }

    func setBodyReshapeEnabled(_ enabled: Bool) {
        updateBodyReshape { settings in
            settings.enabled = enabled
        }
        status = enabled
            ? "全身身形与姿态塑形已启用：天鹅颈、直角肩、整体瘦身、细腰、长腿增高、瘦手臂与背景保护。"
            : "全身身形与姿态塑形已关闭（显式中性）：不改像素，原有路径保持不变。"
    }

    func resetBodyReshape() {
        if let idx = selectedPersonIndex, (adjustments.multiPerson?.enabled ?? false) {
            if var mp = adjustments.multiPerson,
               let pIdx = mp.individualProfiles.firstIndex(where: { $0.faceIndex == idx }) {
                mp.individualProfiles[pIdx].bodyReshapeOverride = nil
                adjustments.multiPerson = mp
            }
        } else {
            adjustments.bodyReshape = nil
        }
        status = "已重置全身身形与姿态塑形设置。"
    }

    // MARK: - Smart double eyelid sculpting, tape concealing & aegyo sal sculpting (P2-P)

    var eyelidAegyoSalSettings: EyelidAegyoSalSettings {
        if let idx = selectedPersonIndex, (adjustments.multiPerson?.enabled ?? false) {
            return effectiveEyelidAegyoSal(forPersonIndex: idx)
        }
        return adjustments.eyelidAegyoSal ?? EyelidAegyoSalSettings()
    }

    var eyelidAegyoSalIsActive: Bool {
        adjustments.eyelidAegyoSal.map { !$0.isNeutral } ?? false
    }

    func updateEyelidAegyoSal(_ mutate: (inout EyelidAegyoSalSettings) -> Void) {
        if let idx = selectedPersonIndex, (adjustments.multiPerson?.enabled ?? false) {
            var mp = adjustments.multiPerson ?? MultiPersonSettings(enabled: true)
            mp.enabled = true
            let role = assignedRole(forPersonIndex: idx)
            if let pIdx = mp.individualProfiles.firstIndex(where: { $0.faceIndex == idx }) {
                var el = mp.individualProfiles[pIdx].eyelidAegyoSalOverride ?? adjustments.eyelidAegyoSal ?? EyelidAegyoSalSettings()
                mutate(&el)
                mp.individualProfiles[pIdx].eyelidAegyoSalOverride = el
            } else {
                var el = adjustments.eyelidAegyoSal ?? EyelidAegyoSalSettings()
                mutate(&el)
                var prof = PersonPortraitProfile.defaultProfile(for: role)
                prof.faceIndex = idx
                prof.eyelidAegyoSalOverride = el
                mp.individualProfiles.append(prof)
            }
            adjustments.multiPerson = mp
        } else {
            var settings = adjustments.eyelidAegyoSal ?? EyelidAegyoSalSettings()
            mutate(&settings)
            adjustments.eyelidAegyoSal = settings
        }
    }

    func setEyelidAegyoSalEnabled(_ enabled: Bool) {
        updateEyelidAegyoSal { settings in
            settings.enabled = enabled
        }
        status = enabled
            ? "双眼皮雕刻与卧蚕立体塑形已启用：4款双眼皮折痕微雕、去双眼皮贴反光与阶梯纹、卧蚕珠光高光与阴影修容。"
            : "双眼皮雕刻与卧蚕立体塑形已关闭（显式中性）：不改像素，原有路径保持不变。"
    }

    func resetEyelidAegyoSal() {
        if let idx = selectedPersonIndex, (adjustments.multiPerson?.enabled ?? false) {
            if var mp = adjustments.multiPerson,
               let pIdx = mp.individualProfiles.firstIndex(where: { $0.faceIndex == idx }) {
                mp.individualProfiles[pIdx].eyelidAegyoSalOverride = nil
                adjustments.multiPerson = mp
            }
        } else {
            adjustments.eyelidAegyoSal = nil
        }
        status = "已重置双眼皮与卧蚕微雕设置。"
    }

    // MARK: - Smart bokeh and optical depth-of-field synthesis (P2-Q)

    var bokehBlurSettings: BokehBlurSettings {
        adjustments.bokehBlur ?? BokehBlurSettings()
    }

    var bokehBlurIsActive: Bool {
        adjustments.bokehBlur.map { !$0.isNeutral } ?? false
    }

    func updateBokehBlur(_ mutate: (inout BokehBlurSettings) -> Void) {
        var settings = adjustments.bokehBlur ?? BokehBlurSettings()
        mutate(&settings)
        adjustments.bokehBlur = settings
    }

    func setBokehBlurEnabled(_ enabled: Bool) {
        updateBokehBlur { settings in
            settings.enabled = enabled
        }
        status = enabled
            ? "大光圈景深虚化与光斑雕刻已启用：4款光学光圈形状、连续物理景深场、高光光斑爆发与主体防溢色保护。"
            : "大光圈景深虚化与光斑雕刻已关闭（显式中性）：不改像素，原有路径保持不变。"
    }

    func resetBokehBlur() {
        adjustments.bokehBlur = nil
        status = "已重置大光圈景深虚化与光斑雕刻设置。"
    }

    // MARK: - Smart hair color harmonization, gray hair removal & recoloring (P2-R)

    var hairColorSettings: HairColorSettings {
        adjustments.hairColor ?? HairColorSettings()
    }

    var hairColorIsActive: Bool {
        adjustments.hairColor.map { !$0.isNeutral } ?? false
    }

    func updateHairColor(_ mutate: (inout HairColorSettings) -> Void) {
        var settings = adjustments.hairColor ?? HairColorSettings()
        mutate(&settings)
        adjustments.hairColor = settings
    }

    func setHairColorEnabled(_ enabled: Bool) {
        updateHairColor { settings in
            settings.enabled = enabled
        }
        status = enabled
            ? "发色统一与白发修整已启用：智能白发消除、斑驳发色统一与7款沙龙发色调色。"
            : "发色统一与白发修整已关闭（显式中性）：不改像素，原有路径保持不变。"
    }

    func resetHairColor() {
        adjustments.hairColor = nil
        status = "已重置发色统一与白发修整设置。"
    }

    // MARK: - Smart facial hair, peach fuzz removal & feature mole management (P2-S)

    var facialHairSettings: FacialHairSettings {
        adjustments.facialHair ?? FacialHairSettings()
    }

    var facialHairIsActive: Bool {
        adjustments.facialHair.map { !$0.isNeutral } ?? false
    }

    func updateFacialHair(_ mutate: (inout FacialHairSettings) -> Void) {
        var settings = adjustments.facialHair ?? FacialHairSettings()
        mutate(&settings)
        adjustments.facialHair = settings
    }

    func setFacialHairEnabled(_ enabled: Bool) {
        updateFacialHair { settings in
            settings.enabled = enabled
        }
        status = enabled
            ? "唇毛胡青与特征痣精修已启用：消除唇毛与胡青、平滑胡茬、智能管理特征痣。"
            : "唇毛胡青与特征痣精修已关闭（显式中性）：不改像素，原有路径保持不变。"
    }

    func resetFacialHair() {
        adjustments.facialHair = nil
        status = "已重置唇毛胡青与特征痣精修设置。"
    }

    // MARK: - Smart facial micro-expression, smile & lip shape enhancement (P2-T)

    var expressionSettings: ExpressionSettings {
        adjustments.expression ?? ExpressionSettings()
    }

    var expressionIsActive: Bool {
        adjustments.expression.map { !$0.isNeutral } ?? false
    }

    func updateExpression(_ mutate: (inout ExpressionSettings) -> Void) {
        var settings = adjustments.expression ?? ExpressionSettings()
        mutate(&settings)
        adjustments.expression = settings
    }

    func setExpressionEnabled(_ enabled: Bool) {
        updateExpression { settings in
            settings.enabled = enabled
        }
        status = enabled
            ? "智能微表情与微笑唇形微雕已启用：嘴角自然上扬、微笑宽度调节、唇角对称校准、幼态人中缩短与丰唇高光。"
            : "智能微表情与微笑唇形微雕已关闭（显式中性）：不改像素，原有路径保持不变。"
    }

    func resetExpression() {
        adjustments.expression = nil
        status = "已重置智能微表情与微笑唇形微雕设置。"
    }

    // MARK: - Smart eye shape reshaping & mid-face balance (P2-U)

    var eyeShapeSettings: EyeShapeSettings {
        adjustments.eyeShape ?? EyeShapeSettings()
    }

    var eyeShapeIsActive: Bool {
        adjustments.eyeShape.map { !$0.isNeutral } ?? false
    }

    func updateEyeShape(_ mutate: (inout EyeShapeSettings) -> Void) {
        var settings = adjustments.eyeShape ?? EyeShapeSettings()
        mutate(&settings)
        adjustments.eyeShape = settings
    }

    func setEyeShapeEnabled(_ enabled: Bool) {
        updateEyeShape { settings in
            settings.enabled = enabled
        }
        status = enabled
            ? "智能眼型微雕与眼位平衡已启用：开内外眼角、眼型圆润度、眼位倾斜校准、眼距微调与中庭缩短。"
            : "智能眼型微雕与眼位平衡已关闭（显式中性）：不改像素，原有路径保持不变。"
    }

    func resetEyeShape() {
        adjustments.eyeShape = nil
        status = "已重置智能眼型微雕与眼位平衡设置。"
    }

    // MARK: - Smart nose reshaping, 3D bridge contouring & structural correction (P2-V)

    var noseReshapeSettings: NoseReshapeSettings {
        adjustments.noseReshape ?? NoseReshapeSettings()
    }

    var noseReshapeIsActive: Bool {
        adjustments.noseReshape.map { !$0.isNeutral } ?? false
    }

    func updateNoseReshape(_ mutate: (inout NoseReshapeSettings) -> Void) {
        var settings = adjustments.noseReshape ?? NoseReshapeSettings()
        mutate(&settings)
        adjustments.noseReshape = settings
    }

    func setNoseReshapeEnabled(_ enabled: Bool) {
        updateNoseReshape { settings in
            settings.enabled = enabled
        }
        status = enabled
            ? "智能鼻部微雕与立体塑形已启用：鼻翼收窄、鼻头微缩、鼻梁挺拔、朝天鼻/鹰钩鼻矫正、驼峰抚平与3D立体高光修容。"
            : "智能鼻部微雕与立体塑形已关闭（显式中性）：不改像素，原有路径保持不变。"
    }

    func resetNoseReshape() {
        adjustments.noseReshape = nil
        status = "已重置智能鼻部微雕与立体塑形设置。"
    }

    // MARK: - Smart jawline sculpting, chin reshaping & lower-face proportions (P2-W)

    var jawChinReshapeSettings: JawChinReshapeSettings {
        adjustments.jawChinReshape ?? JawChinReshapeSettings()
    }

    var jawChinReshapeIsActive: Bool {
        adjustments.jawChinReshape.map { !$0.isNeutral } ?? false
    }

    func updateJawChinReshape(_ mutate: (inout JawChinReshapeSettings) -> Void) {
        var settings = adjustments.jawChinReshape ?? JawChinReshapeSettings()
        mutate(&settings)
        adjustments.jawChinReshape = settings
    }

    func setJawChinReshapeEnabled(_ enabled: Bool) {
        updateJawChinReshape { settings in
            settings.enabled = enabled
        }
        status = enabled
            ? "智能下颌与下巴微雕已启用：下颌角收窄、下巴长短翘度微调、精致V脸/幼态圆下巴塑形、下颌缘紧致与3D立体高光修容。"
            : "智能下颌与下巴微雕已关闭（显式中性）：不改像素，原有路径保持不变。"
    }

    func resetJawChinReshape() {
        adjustments.jawChinReshape = nil
        status = "已重置智能下颌与下巴微雕设置。"
    }

    // MARK: - Smart temples, cheekbones & facial contour smoothness (P2-X)

    var facialContourSettings: FacialContourSettings {
        adjustments.facialContour ?? FacialContourSettings()
    }

    var facialContourIsActive: Bool {
        adjustments.facialContour.map { !$0.isNeutral } ?? false
    }

    func updateFacialContour(_ mutate: (inout FacialContourSettings) -> Void) {
        var settings = adjustments.facialContour ?? FacialContourSettings()
        mutate(&settings)
        adjustments.facialContour = settings
    }

    func setFacialContourEnabled(_ enabled: Bool) {
        updateFacialContour { settings in
            settings.enabled = enabled
        }
        status = enabled
            ? "智能面部外轮廓微雕已启用：太阳穴充盈、颧骨内推、面颊丰盈、外轮廓波折平滑、苹果肌提拉与3D立体光影。"
            : "智能面部外轮廓微雕已关闭（显式中性）：不改像素，原有路径保持不变。"
    }

    func resetFacialContour() {
        adjustments.facialContour = nil
        status = "已重置智能面部外轮廓微雕设置。"
    }

    // MARK: - Smart eyebrow reshaping, wild brow texture & symmetry calibration (P2-Y)

    var eyebrowReshapeSettings: EyebrowReshapeSettings {
        adjustments.eyebrowReshape ?? EyebrowReshapeSettings()
    }

    var eyebrowReshapeIsActive: Bool {
        adjustments.eyebrowReshape.map { !$0.isNeutral } ?? false
    }

    func updateEyebrowReshape(_ mutate: (inout EyebrowReshapeSettings) -> Void) {
        var settings = adjustments.eyebrowReshape ?? EyebrowReshapeSettings()
        mutate(&settings)
        adjustments.eyebrowReshape = settings
    }

    func setEyebrowReshapeEnabled(_ enabled: Bool) {
        updateEyebrowReshape { settings in
            settings.enabled = enabled
        }
        status = enabled
            ? "智能眉形微雕已启用：眉尾提拉、粗细长短微调、双眉对称性校准、野生眉毛流质感与眉骨3D立体光影。"
            : "智能眉形微雕已关闭（显式中性）：不改像素，原有路径保持不变。"
    }

    func resetEyebrowReshape() {
        adjustments.eyebrowReshape = nil
        status = "已重置智能眉形微雕设置。"
    }

    // MARK: - Smart facial bone 3D contour shading, facial folding angle & studio lighting (P2-Z)

    var facialBoneContourSettings: FacialBoneContourSettings {
        adjustments.facialBoneContour ?? FacialBoneContourSettings()
    }

    var facialBoneContourIsActive: Bool {
        adjustments.facialBoneContour.map { !$0.isNeutral } ?? false
    }

    func updateFacialBoneContour(_ mutate: (inout FacialBoneContourSettings) -> Void) {
        var settings = adjustments.facialBoneContour ?? FacialBoneContourSettings()
        mutate(&settings)
        adjustments.facialBoneContour = settings
    }

    func setFacialBoneContourEnabled(_ enabled: Bool) {
        updateFacialBoneContour { settings in
            settings.enabled = enabled
        }
        status = enabled
            ? "全脸骨相光影修容已启用：面部折叠度、T区/C区立体高光、面颊与下颌修容阴影、人中高光与修容色温。"
            : "全脸骨相光影修容已关闭（显式中性）：不改像素，原有路径保持不变。"
    }

    func resetFacialBoneContour() {
        adjustments.facialBoneContour = nil
        status = "已重置全脸骨相光影修容设置。"
    }

    // MARK: - Smart pet enhancement (P2-I)

    var petEnhancementSettings: PetEnhancementSettings {
        adjustments.petEnhancement ?? PetEnhancementSettings()
    }

    var petEnhancementIsActive: Bool {
        adjustments.petEnhancement.map { !$0.isNeutral } ?? false
    }

    func updatePetEnhancement(_ mutate: (inout PetEnhancementSettings) -> Void) {
        var settings = adjustments.petEnhancement ?? PetEnhancementSettings()
        mutate(&settings)
        adjustments.petEnhancement = settings
    }

    func setPetEnhancementEnabled(_ enabled: Bool) {
        updatePetEnhancement { settings in
            settings.enabled = enabled
        }
        status = enabled
            ? "智能宠物美化已启用：毛发蓬松质感、宠物明眸提亮、鼻吻立体润泽、毛发去灰提纯与白毛去黄。"
            : "智能宠物美化已关闭（显式中性）：不改像素，原有路径保持不变。"
    }

    func resetPetEnhancement() {
        adjustments.petEnhancement = nil
        status = "已重置智能宠物美化设置。"
    }

    // MARK: - Smart sky detection, atmospheric relighting & replacement (P2-J)

    var skyEnhancementSettings: SkyEnhancementSettings {
        adjustments.sky ?? SkyEnhancementSettings()
    }

    var skyEnhancementIsActive: Bool {
        adjustments.sky.map { !$0.isNeutral } ?? false
    }

    func updateSkyEnhancement(_ mutate: (inout SkyEnhancementSettings) -> Void) {
        var settings = adjustments.sky ?? SkyEnhancementSettings()
        mutate(&settings)
        adjustments.sky = settings
    }

    func setSkyEnhancementEnabled(_ enabled: Bool) {
        updateSkyEnhancement { settings in
            settings.enabled = enabled
        }
        status = enabled
            ? "智能天空氛围与置换已启用：湛蓝天色还原、云层反差立体、晚霞氛围渲染与前景环境光匹配。"
            : "智能天空氛围与置换已关闭（显式中性）：不改像素，原有路径保持不变。"
    }

    func resetSkyEnhancement() {
        adjustments.sky = nil
        status = "已重置智能天空氛围与置换设置。"
    }
}
