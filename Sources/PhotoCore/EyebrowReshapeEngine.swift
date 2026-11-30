import CoreGraphics
import CoreImage
import Foundation

// MARK: - Eyebrow Reshape Engine

/// P2-Y: Smart eyebrow reshaping, wild brow hair-stroke texture & symmetry calibration engine.
///
/// Features:
/// 1. 眉尾高度与走势提拉 (Eyebrow Tail Lift / `browTailLift`):
///    Vertically raises or lowers the lateral eyebrow tails to eliminate droopy/sad eyebrows (-0.5 to +0.5).
/// 2. 眉毛粗细饱满度微调 (Eyebrow Thickness Modulation / `browThickness`):
///    Expands or slenderizes eyebrow thickness for a balanced, full brow arch (-0.5 to +0.5).
/// 3. 眉身长度与眉梢延展 (Eyebrow Length & Tail Extension / `browLength`):
///    Extends or shortens eyebrow length along natural facial proportions (-0.5 to +0.5).
/// 4. 双眉对称性智能校准 (Bilateral Eyebrow Symmetry Calibration / `browSymmetry`):
///    Harmonizes bilateral eyebrow height, tilt, and arch disparity towards symmetrical balance (0.0 to 1.0).
/// 5. 根根分明野生眉毛流感与密度充盈 (Wild Brow Hair-Stroke Texture & Density / `wildBrowTexture`):
///    Enhances micro-contrast and hair-stroke definition, filling sparse gaps for natural feathery wild brows (0.0 to 1.0).
/// 6. 眉骨 3D 立体高光与眉下阴影 (Brow Bone 3D Highlight & Sub-Brow Shading / `brow3DContour`):
///    Renders 3D diffuse highlight on the brow ridge (Red channel) and subtle micro-shadow in the sub-brow socket (Green channel) (0.0 to 1.0).
///
/// 100% offline, zero external model weights, Core Image GPU & Metal accelerated via WarpField deformation.
public enum EyebrowReshapeEngine {

    // MARK: - Shader Kernels

    private static let eyebrowReshapeKernelSource = """
    kernel vec4 eyebrowReshapeKernel(
        sampler src,
        sampler guide,
        vec4 params,        // x: highlightStrength, y: shadowStrength, z: wildBrowTexture, w: reserved
        vec4 highlightTone, // rgb: the photo's own lit-skin colour
        vec4 shadowTone     // rgb: the photo's shadow/lit per-channel ratio
    ) {
        vec4 c = sample(src, samplerCoord(src));
        vec4 g = sample(guide, samplerCoord(guide));
        vec3 col = c.rgb;
        const vec3 LUMA = vec3(0.2126, 0.7152, 0.0722);

        float hl = g.r * params.x;
        float sh = g.g * params.y;
        float wb = g.b * params.z;

        // 1. Brow bone 3D highlight (Red channel).
        // R9 (2026-11-30): the ridge lift borrows the photo's own lit-skin hue
        // and scales with the pixel's remaining headroom instead of adding a
        // flat +15% white, which turned into paint on already-bright skin.
        if (hl > 0.001) {
            float hlLum = max(0.05, dot(highlightTone.rgb, LUMA));
            vec3 hlHue = highlightTone.rgb / hlLum;
            float lum = dot(col, LUMA);
            float headroom = clamp(1.0 - lum, 0.0, 1.0);
            col += hlHue * (hl * 0.15) * (0.35 + 0.65 * headroom);
        }
        // 2. Sub-brow orbital socket micro-shadow (Green channel).
        // Burns through the photo's shadow-skin ratio so the socket keeps the
        // scene's colour cast instead of a fixed neutral multiplier.
        if (sh > 0.001) {
            vec3 shHue = mix(vec3(1.0), shadowTone.rgb, 0.85);
            col *= (1.0 - sh * 0.12) * shHue;
        }
        // 3. Wild brow hair-stroke micro-contrast (Blue channel): enhances hair density & micro-fibers.
        // The darkening term is bounded so extended-linear HDR pixels (luma > 1)
        // cannot invert into a brightening pass.
        if (wb > 0.001) {
            float luma = dot(col, vec3(0.299, 0.587, 0.114));
            float darkening = (1.0 - clamp(luma, 0.0, 1.0)) * 0.18 + 0.04;
            col = mix(col, col * (1.0 - darkening), wb);
        }

        // R3 (2026-11-14): pixels outside the brow guides pass through unchanged.
        // The engine works in extended-linear-sRGB, where highlights above 1.0
        // are legitimate; an unconditional clamp clipped the whole photograph's
        // highlights whenever this pass was enabled.
        //
        // R9 (2026-11-30): the guided path only guards the lower bound now, so
        // a legal HDR highlight under the guide keeps its headroom.
        if (hl <= 0.001 && sh <= 0.001 && wb <= 0.001) { return c; }
        return vec4(max(col, vec3(0.0)), c.a);
    }
    """

    private static let eyebrowReshapeKernel: CIColorKernel? = {
        CIColorKernel(source: eyebrowReshapeKernelSource)
    }()

    // MARK: - Public API

    /// Applies eyebrow reshaping, wild brow texture, and 3D contouring to all detected faces.
    public static func apply(
        to image: CIImage,
        faces: [FaceLandmarkSet],
        settings: EyebrowReshapeSettings
    ) -> (image: CIImage, report: EyebrowReshapeReport) {
        guard settings.enabled, !settings.isNeutral, !faces.isEmpty else {
            return (image, EyebrowReshapeReport(applied: false, faceCount: 0, note: nil))
        }

        let startTime = Date().timeIntervalSinceReferenceDate
        let usableFaces = faces.filter { $0.hasUsableGeometry }
        guard !usableFaces.isEmpty else {
            return (image, EyebrowReshapeReport(applied: false, faceCount: 0, note: "未检测到可用人脸眉毛关键点。"))
        }

        var working = image

        // 1. Warp Field for eyebrow tail lift, thickness, length & symmetry
        let field = generateWarpField(
            faces: usableFaces,
            settings: settings,
            imageSize: working.extent.size
        )
        if !field.isIdentity {
            do {
                working = try field.apply(to: working)
            } catch {
                // If warp fails, keep working image as fallback
            }
        }

        // 2. Wild brow texture & 3D Brow Ridge Highlight / Sub-Brow Shading
        let hasTextureOrShading = settings.wildBrowTexture > 0.001 || settings.brow3DContour > 0.001
        if hasTextureOrShading, let kernel = eyebrowReshapeKernel {
            let lighting = FacialLightResponse.primarySample(for: usableFaces, in: working)
            let guide = makeEyebrowGuideMask(
                faces: usableFaces,
                extent: working.extent,
                lightX: lighting.lightX
            )
            let params = CIVector(
                x: CGFloat(settings.brow3DContour),
                y: CGFloat(settings.brow3DContour * 0.85),
                z: CGFloat(settings.wildBrowTexture),
                w: 0
            )
            if let shaded = kernel.apply(
                extent: working.extent,
                roiCallback: { _, rect in rect },
                arguments: [working, guide, params,
                            lighting.highlightToneVector, lighting.shadowToneVector]
            ) {
                working = shaded.cropped(to: working.extent)
            }
        }

        let elapsed = Date().timeIntervalSinceReferenceDate - startTime
        let report = EyebrowReshapeReport(
            applied: true,
            faceCount: usableFaces.count,
            executionTime: elapsed,
            note: "眉部微雕处理完成（\(usableFaces.count) 人）。"
        )
        return (working, report)
    }

    /// Applies per-person eyebrow reshaping and texture enhancement with optional face mask.
    public static func applyPerPerson(
        to image: CIImage,
        face: FaceLandmarkSet,
        faceIndex: Int,
        settings: EyebrowReshapeSettings,
        perFaceMask: FaceSemanticMaskSet? = nil
    ) -> (image: CIImage, report: EyebrowReshapeReport) {
        guard settings.enabled, !settings.isNeutral, face.hasUsableGeometry else {
            return (image, EyebrowReshapeReport(applied: false, faceCount: 0, note: "人脸 \(faceIndex + 1) 未启用或参数中性。"))
        }

        let startTime = Date().timeIntervalSinceReferenceDate
        var working = image

        let field = generateWarpField(faces: [face], settings: settings, imageSize: image.extent.size)
        if !field.isIdentity {
            do {
                let warped = try field.apply(to: working)
                if let maskSet = perFaceMask, let faceMask = maskSet.skin ?? maskSet.lips {
                    working = warped.applyingFilter("CIBlendWithMask", parameters: [
                        kCIInputBackgroundImageKey: working,
                        kCIInputMaskImageKey: faceMask
                    ])
                } else {
                    working = warped
                }
            } catch {
                // Keep working image
            }
        }

        let hasTextureOrShading = settings.wildBrowTexture > 0.001 || settings.brow3DContour > 0.001
        if hasTextureOrShading, let kernel = eyebrowReshapeKernel {
            let lighting = FacialLightResponse.sample(for: face, in: working)
            let guide = makeEyebrowGuideMask(
                faces: [face],
                extent: image.extent,
                lightX: lighting.lightX
            )
            let params = CIVector(
                x: CGFloat(settings.brow3DContour),
                y: CGFloat(settings.brow3DContour * 0.85),
                z: CGFloat(settings.wildBrowTexture),
                w: 0
            )
            if let shaded = kernel.apply(
                extent: image.extent,
                roiCallback: { _, rect in rect },
                arguments: [working, guide, params,
                            lighting.highlightToneVector, lighting.shadowToneVector]
            ) {
                working = shaded.cropped(to: image.extent)
            }
        }

        let elapsed = Date().timeIntervalSinceReferenceDate - startTime
        let report = EyebrowReshapeReport(
            applied: true,
            faceCount: 1,
            executionTime: elapsed,
            note: nil
        )
        return (working, report)
    }

    // MARK: - Warp Field Construction

    /// Generates the combined WarpField for eyebrow reshaping.
    public static func generateWarpField(
        faces: [FaceLandmarkSet],
        settings: EyebrowReshapeSettings,
        imageSize: CGSize,
        resolution: Int = WarpField.defaultResolution
    ) -> WarpField {
        var field = WarpField(columns: resolution, rows: resolution)
        guard imageSize.width > 1, imageSize.height > 1, !settings.isNeutral else {
            return field
        }

        for face in faces {
            guard let geometry = EyebrowGeometry(face: face, imageSize: imageSize) else { continue }

            // R10-2a: each face gets its own field so the background guard over
            // one face cannot wipe the warp already written for another.
            var faceField = WarpField(columns: resolution, rows: resolution)
            addEyebrowControls(to: &faceField, geometry: geometry, settings: settings, imageSize: imageSize)

            // Protected bounding box around upper face / eye-brow region
            let protectedRect = geometry.boundingBox.insetBy(
                dx: -geometry.boundingBox.width * 0.20,
                dy: -geometry.boundingBox.height * 0.20
            )
            let feather = max(Double(geometry.boundingBox.width), Double(geometry.boundingBox.height)) * 0.25
            faceField.attenuateOutside(rect: protectedRect, feather: feather)
            field.add(faceField)
        }

        field.smooth(passes: 2)
        field.clampMagnitude()
        return field
    }

    /// Converts a face-local `(right, up)` displacement into the image-space
    /// vector `WarpField` expects. For an upright face this is `(right, up)`.
    private static func localVector(
        _ frame: FaceLocalFrame,
        right: Double,
        up: Double
    ) -> SIMD2<Double> {
        right * frame.rightAxis + up * frame.upAxis
    }

    private static func addEyebrowControls(
        to field: inout WarpField,
        geometry: EyebrowGeometry,
        settings: EyebrowReshapeSettings,
        imageSize: CGSize
    ) {
        let fw = geometry.faceWidth
        let fh = geometry.faceHeight
        let bw = geometry.leftBrowWidth
        let frame = geometry.frame

        // 1. 眉尾高度与走势提拉 (browTailLift: -0.5...0.5)
        // 正值向上提拉眉尾消除下垂八字眉，负值舒缓过于上挑的眉毛
        if abs(settings.browTailLift) > 0.0001 {
            let tailLiftUp = settings.browTailLift * fh * 0.12
            let rx = bw * 0.45
            let ry = fh * 0.09
            let lift = localVector(frame, right: 0, up: tailLiftUp)

            field.addGaussian(
                center: geometry.leftTail,
                radiusX: rx, radiusY: ry,
                displacement: lift,
                falloff: .cosine
            )
            field.addGaussian(
                center: geometry.rightTail,
                radiusX: rx, radiusY: ry,
                displacement: lift,
                falloff: .cosine
            )
        }

        // 2. 眉毛粗细饱满度微调 (browThickness: -0.5...0.5)
        // 正值增粗饱满细弱眉毛，负值纤细化浓粗生硬眉毛
        if abs(settings.browThickness) > 0.0001 {
            let thickUp = settings.browThickness * fh * 0.07
            let rx = bw * 0.50
            let ry = fh * 0.08
            let upper = localVector(frame, right: 0, up: thickUp)
            let lower = localVector(frame, right: 0, up: -thickUp)

            // 上边缘向上扩展
            field.addGaussian(
                center: frame.offset(geometry.leftArch, right: 0, up: fh * 0.02),
                radiusX: rx, radiusY: ry,
                displacement: upper,
                falloff: .cosine
            )
            // 下边缘向下扩展
            field.addGaussian(
                center: frame.offset(geometry.leftArch, right: 0, up: -fh * 0.02),
                radiusX: rx, radiusY: ry,
                displacement: lower,
                falloff: .cosine
            )

            // 右眉同理
            field.addGaussian(
                center: frame.offset(geometry.rightArch, right: 0, up: fh * 0.02),
                radiusX: rx, radiusY: ry,
                displacement: upper,
                falloff: .cosine
            )
            field.addGaussian(
                center: frame.offset(geometry.rightArch, right: 0, up: -fh * 0.02),
                radiusX: rx, radiusY: ry,
                displacement: lower,
                falloff: .cosine
            )
        }

        // 3. 眉身长度与眉梢延展 (browLength: -0.5...0.5)
        // 正值向外延展短眉眉梢，负值适度收敛短眉梢
        if abs(settings.browLength) > 0.0001 {
            let len = settings.browLength * fw * 0.08
            let rx = bw * 0.40
            let ry = fh * 0.08

            // 左眉梢向外延展 (-right)，并轻微下沉
            field.addGaussian(
                center: geometry.leftTail,
                radiusX: rx, radiusY: ry,
                displacement: localVector(frame, right: -len, up: -len * 0.25),
                falloff: .cosine
            )
            // 右眉梢向外延展 (+right)，并轻微下沉
            field.addGaussian(
                center: geometry.rightTail,
                radiusX: rx, radiusY: ry,
                displacement: localVector(frame, right: len, up: -len * 0.25),
                falloff: .cosine
            )
        }

        // 4. 双眉对称性智能校准 (browSymmetry: 0.0...1.0)
        // 自动将双侧眉毛向对称中位线插值。R10-2a: 高度差在面部自身的 up 轴上比较，
        // 正常歪头下左右对称的双眉不会因为图像 y 差被误判成高低眉。
        if settings.browSymmetry > 0.0001 {
            let leftArchUp = frame.projectUp(geometry.leftArch)
            let rightArchUp = frame.projectUp(geometry.rightArch)
            let leftTailUp = frame.projectUp(geometry.leftTail)
            let rightTailUp = frame.projectUp(geometry.rightTail)
            let meanArchUp = (leftArchUp + rightArchUp) * 0.5
            let meanTailUp = (leftTailUp + rightTailUp) * 0.5

            let leftArchDelta = (meanArchUp - leftArchUp) * settings.browSymmetry
            let rightArchDelta = (meanArchUp - rightArchUp) * settings.browSymmetry
            let leftTailDelta = (meanTailUp - leftTailUp) * settings.browSymmetry
            let rightTailDelta = (meanTailUp - rightTailUp) * settings.browSymmetry

            let rx = bw * 0.45
            let ry = fh * 0.09

            field.addGaussian(
                center: geometry.leftArch,
                radiusX: rx, radiusY: ry,
                displacement: localVector(frame, right: 0, up: leftArchDelta),
                falloff: .cosine
            )
            field.addGaussian(
                center: geometry.rightArch,
                radiusX: rx, radiusY: ry,
                displacement: localVector(frame, right: 0, up: rightArchDelta),
                falloff: .cosine
            )

            field.addGaussian(
                center: geometry.leftTail,
                radiusX: rx, radiusY: ry,
                displacement: localVector(frame, right: 0, up: leftTailDelta),
                falloff: .cosine
            )
            field.addGaussian(
                center: geometry.rightTail,
                radiusX: rx, radiusY: ry,
                displacement: localVector(frame, right: 0, up: rightTailDelta),
                falloff: .cosine
            )
        }
    }

    // MARK: - 3D Contour & Texture Guide Mask

    /// Renders brow bone highlight (Red), sub-brow socket shadow (Green), and wild brow hair stroke mask (Blue).
    ///
    /// `lightX` (-1 left .. +1 right) places the ridge highlight on the brow the
    /// light reaches and deepens the socket shadow on the opposite side; the
    /// hair-stroke mask stays symmetric because it is intrinsic to the brow.
    public static func makeEyebrowGuideMask(
        faces: [FaceLandmarkSet],
        extent: CGRect,
        lightX: Double = 0
    ) -> CIImage {
        let width = Int(max(1, extent.width))
        let height = Int(max(1, extent.height))
        guard let ctx = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return makeTransparentImage(extent: extent)
        }

        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))

        for face in faces {
            guard let geometry = EyebrowGeometry(face: face, imageSize: extent.size) else { continue }
            renderSingleFaceEyebrowGuide(geometry: geometry, in: ctx, extent: extent, lightX: lightX)
        }

        guard let cgImg = ctx.makeImage() else { return makeTransparentImage(extent: extent) }
        let rawMask = CIImage(cgImage: cgImg)
        let blurRadius = max(1.5, extent.height * 0.005)
        return rawMask.clampedToExtent().applyingGaussianBlur(sigma: blurRadius).cropped(to: extent)
    }

    private static func renderSingleFaceEyebrowGuide(
        geometry: EyebrowGeometry,
        in ctx: CGContext,
        extent: CGRect,
        lightX: Double
    ) {
        let fw = geometry.faceWidth * extent.width
        let fh = geometry.faceHeight * extent.height
        let bw = geometry.leftBrowWidth * extent.width

        let leftArch = CGPoint(x: geometry.leftArch.x * extent.width, y: geometry.leftArch.y * extent.height)
        let leftTail = CGPoint(x: geometry.leftTail.x * extent.width, y: geometry.leftTail.y * extent.height)
        let leftHead = CGPoint(x: geometry.leftHead.x * extent.width, y: geometry.leftHead.y * extent.height)

        let rightArch = CGPoint(x: geometry.rightArch.x * extent.width, y: geometry.rightArch.y * extent.height)
        let rightTail = CGPoint(x: geometry.rightTail.x * extent.width, y: geometry.rightTail.y * extent.height)
        let rightHead = CGPoint(x: geometry.rightHead.x * extent.width, y: geometry.rightHead.y * extent.height)

        let faceMidX = geometry.boundingBox.midX * extent.width
        let halfFaceWidth = max(1, fw * 0.5)

        // 1. 眉弓骨 3D 柔光立体高光 (Red channel)
        ctx.saveGState()
        let hlRadiusX = max(3.0, bw * 0.22)
        let hlRadiusY = max(2.0, fh * 0.035)

        // 左眉骨迎光高光点（略偏外上方）
        let leftHL = CGPoint(x: leftArch.x - bw * 0.10, y: leftArch.y + fh * 0.02)
        let leftHLAlpha = 0.90 * litSideWeight(
            x: leftHL.x, centerX: faceMidX, halfWidth: halfFaceWidth, lightX: lightX)
        ctx.setFillColor(red: 1.0, green: 0, blue: 0, alpha: leftHLAlpha)
        ctx.fillEllipse(in: CGRect(
            x: leftHL.x - hlRadiusX, y: leftHL.y - hlRadiusY,
            width: hlRadiusX * 2, height: hlRadiusY * 2
        ))

        // 右眉骨迎光高光点
        let rightHL = CGPoint(x: rightArch.x + bw * 0.10, y: rightArch.y + fh * 0.02)
        let rightHLAlpha = 0.90 * litSideWeight(
            x: rightHL.x, centerX: faceMidX, halfWidth: halfFaceWidth, lightX: lightX)
        ctx.setFillColor(red: 1.0, green: 0, blue: 0, alpha: rightHLAlpha)
        ctx.fillEllipse(in: CGRect(
            x: rightHL.x - hlRadiusX, y: rightHL.y - hlRadiusY,
            width: hlRadiusX * 2, height: hlRadiusY * 2
        ))
        ctx.restoreGState()

        // 2. 眉下眼窝微修容阴影 (Green channel)
        ctx.saveGState()
        ctx.setLineWidth(max(2.0, fw * 0.03))
        ctx.setLineCap(.round)

        // 左眉下方走廊
        ctx.setStrokeColor(red: 0, green: 1.0, blue: 0, alpha: 0.85 * shadowSideWeight(
            x: leftArch.x, centerX: faceMidX, halfWidth: halfFaceWidth, lightX: lightX))
        ctx.beginPath()
        ctx.move(to: CGPoint(x: leftHead.x, y: leftHead.y - fh * 0.03))
        ctx.addQuadCurve(
            to: CGPoint(x: leftTail.x, y: leftTail.y - fh * 0.02),
            control: CGPoint(x: leftArch.x, y: leftArch.y - fh * 0.035)
        )
        ctx.strokePath()

        // 右眉下方走廊
        ctx.setStrokeColor(red: 0, green: 1.0, blue: 0, alpha: 0.85 * shadowSideWeight(
            x: rightArch.x, centerX: faceMidX, halfWidth: halfFaceWidth, lightX: lightX))
        ctx.beginPath()
        ctx.move(to: CGPoint(x: rightHead.x, y: rightHead.y - fh * 0.03))
        ctx.addQuadCurve(
            to: CGPoint(x: rightTail.x, y: rightTail.y - fh * 0.02),
            control: CGPoint(x: rightArch.x, y: rightArch.y - fh * 0.035)
        )
        ctx.strokePath()
        ctx.restoreGState()

        // 3. 野生眉毛流纹理强化带 (Blue channel)
        ctx.saveGState()
        ctx.setStrokeColor(red: 0, green: 0, blue: 1.0, alpha: 0.88)
        ctx.setLineWidth(max(2.5, fw * 0.04))
        ctx.setLineCap(.round)

        // 左眉中轴线
        ctx.beginPath()
        ctx.move(to: leftHead)
        ctx.addQuadCurve(to: leftTail, control: leftArch)
        ctx.strokePath()

        // 右眉中轴线
        ctx.beginPath()
        ctx.move(to: rightHead)
        ctx.addQuadCurve(to: rightTail, control: rightArch)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// 1 on the lit side, 0.30 on the shadow side.
    private static func litSideWeight(
        x: CGFloat,
        centerX: CGFloat,
        halfWidth: CGFloat,
        lightX: Double
    ) -> CGFloat {
        guard abs(lightX) > 0.12, halfWidth > 1 else { return 1 }
        let rel = (x - centerX) / halfWidth
        let lit = rel * CGFloat(lightX > 0 ? 1 : -1)
        let litPosition = min(1, max(0, lit * 2.0 + 0.5))
        let strength = CGFloat(min(1.0, abs(lightX) / 0.6))
        return 1.0 - 0.70 * (1 - litPosition) * strength
    }

    /// 1 on the shadow side, 0.45 on the lit side.
    private static func shadowSideWeight(
        x: CGFloat,
        centerX: CGFloat,
        halfWidth: CGFloat,
        lightX: Double
    ) -> CGFloat {
        guard abs(lightX) > 0.12, halfWidth > 1 else { return 1 }
        let rel = (x - centerX) / halfWidth
        let lit = rel * CGFloat(lightX > 0 ? 1 : -1)
        let litPosition = min(1, max(0, lit * 2.0 + 0.5))
        let strength = CGFloat(min(1.0, abs(lightX) / 0.6))
        return 1.0 - 0.55 * litPosition * strength
    }

    private static func makeTransparentImage(extent: CGRect) -> CIImage {
        CIImage(color: .clear).cropped(to: extent)
    }
}

// MARK: - Internal Eyebrow Geometry

public struct EyebrowGeometry: Equatable {
    public var boundingBox: CGRect
    /// R10-2a: the face's own orthonormal basis, shared with every other warp.
    public var frame: FaceLocalFrame
    public var leftHead: CGPoint
    public var leftArch: CGPoint
    public var leftTail: CGPoint
    public var rightHead: CGPoint
    public var rightArch: CGPoint
    public var rightTail: CGPoint
    public var faceWidth: Double
    public var faceHeight: Double
    public var leftBrowWidth: Double
    public var rightBrowWidth: Double

    public init?(face: FaceLandmarkSet, imageSize: CGSize) {
        guard face.hasUsableGeometry else { return nil }
        self.boundingBox = face.boundingBox
        let box = face.boundingBox
        let frame = FaceLocalFrame(face: face)
        self.frame = frame

        let fw = max(0.02, Double(box.width))
        let fh = max(0.02, Double(box.height))

        let validLeftBrow = face.leftEyebrow.filter { $0.x.isFinite && $0.y.isFinite }
        let validRightBrow = face.rightEyebrow.filter { $0.x.isFinite && $0.y.isFinite }

        func medial(_ points: [CGPoint]) -> CGPoint? {
            points.max(by: { frame.projectRight($0) < frame.projectRight($1) })
        }
        func lateral(_ points: [CGPoint]) -> CGPoint? {
            points.min(by: { frame.projectRight($0) < frame.projectRight($1) })
        }
        func peak(_ points: [CGPoint]) -> CGPoint? {
            points.max(by: { frame.projectUp($0) < frame.projectUp($1) })
        }

        // Left Eyebrow (image left). R10-2a: head/tail/arch are ordered along the
        // face's own right and up axes, so a tilted brow keeps its inner head on
        // the nose side and its peak at the true top of the brow.
        if !validLeftBrow.isEmpty {
            self.leftHead = medial(validLeftBrow) ??
                CGPoint(x: box.minX + box.width * 0.42, y: box.minY + box.height * 0.70)
            self.leftTail = lateral(validLeftBrow) ??
                CGPoint(x: box.minX + box.width * 0.18, y: box.minY + box.height * 0.68)
            self.leftArch = peak(validLeftBrow) ??
                CGPoint(x: box.minX + box.width * 0.28, y: box.minY + box.height * 0.73)
        } else {
            self.leftHead = CGPoint(x: box.minX + box.width * 0.42, y: box.minY + box.height * 0.70)
            self.leftArch = CGPoint(x: box.minX + box.width * 0.28, y: box.minY + box.height * 0.73)
            self.leftTail = CGPoint(x: box.minX + box.width * 0.18, y: box.minY + box.height * 0.68)
        }

        // Right Eyebrow (image right): the head is the point nearest the nose
        // (-right), the tail is the outermost (+right).
        if !validRightBrow.isEmpty {
            self.rightHead = lateral(validRightBrow) ??
                CGPoint(x: box.maxX - box.width * 0.42, y: box.minY + box.height * 0.70)
            self.rightTail = medial(validRightBrow) ??
                CGPoint(x: box.maxX - box.width * 0.18, y: box.minY + box.height * 0.68)
            self.rightArch = peak(validRightBrow) ??
                CGPoint(x: box.maxX - box.width * 0.28, y: box.minY + box.height * 0.73)
        } else {
            self.rightHead = CGPoint(x: box.maxX - box.width * 0.42, y: box.minY + box.height * 0.70)
            self.rightArch = CGPoint(x: box.maxX - box.width * 0.28, y: box.minY + box.height * 0.73)
            self.rightTail = CGPoint(x: box.maxX - box.width * 0.18, y: box.minY + box.height * 0.68)
        }

        self.faceWidth = fw
        self.faceHeight = fh
        self.leftBrowWidth = max(0.02, abs(frame.projectRight(leftHead) - frame.projectRight(leftTail)))
        self.rightBrowWidth = max(0.02, abs(frame.projectRight(rightTail) - frame.projectRight(rightHead)))
    }
}
