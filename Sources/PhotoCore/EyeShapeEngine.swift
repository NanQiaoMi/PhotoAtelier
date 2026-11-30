import CoreGraphics
import CoreImage
import Foundation

// MARK: - Eye Shape Engine

/// P2-U: Smart eye shape reshaping, canthoplasty & mid-face proportion balancing engine.
///
/// Features:
/// 1. 开内眼角 (Inner Canthoplasty / `innerCanthoplasty`):
///    Subtly opens and elongates the inner canthus towards the nasal bridge, smoothing epicanthic folds.
/// 2. 开外眼角与眼尾下至 (Outer Canthoplasty & Lower Lid Drop / `outerCanthoplasty`):
///    Expands the outer canthus laterally and slightly downward to enlarge the ocular contour.
/// 3. 眼型圆润/猫眼微调 (Eye Roundness & Contour Curvature / `eyeRoundness`):
///    Modulates upper and lower eyelid curvature (-0.5 almond/cat eye to +0.5 round doe eye).
/// 4. 眼位倾斜与走势校准 (Eye Tilt Calibration / `eyeTilt`):
///    Calibrates outer canthus slant (-0.5 puppy droop to +0.5 uplifted cat/phoenix eye).
/// 5. 眼距微调 (Interpupillary Distance / `interpupillaryDistance`):
///    Narrows or widens the space between the eyes to optimize golden facial ratio.
/// 6. 眼位垂直微调与中庭缩短 (Eye Vertical Position & Mid-Face Balance / `eyeVerticalPosition`):
///    Moves eyes downward to shorten mid-face length for a youthful look, or upward for mature proportions.
/// 7. 双眼大小与水平对称性校准 (Eye Symmetry Harmonization / `eyeSymmetry`):
///    Detects size and vertical height asymmetry between eyes, leveling heights and balancing sizes.
///
/// 100% offline, zero external model weights, Core Image & Metal accelerated via WarpField deformation.
public enum EyeShapeEngine {

    // MARK: - Public API

    /// Applies eye shape and proportion adjustments to all detected faces.
    public static func apply(
        to image: CIImage,
        faces: [FaceLandmarkSet],
        settings: EyeShapeSettings
    ) -> (image: CIImage, report: EyeShapeReport) {
        guard settings.enabled, !settings.isNeutral, !faces.isEmpty else {
            return (image, EyeShapeReport(applied: false, faceCount: 0, note: nil))
        }

        let startTime = Date().timeIntervalSinceReferenceDate
        let usableFaces = faces.filter { $0.hasUsableGeometry && (!$0.leftEye.isEmpty || !$0.rightEye.isEmpty) }
        guard !usableFaces.isEmpty else {
            return (image, EyeShapeReport(applied: false, faceCount: 0, note: "未检测到可用眼部关键点。"))
        }

        var working = image
        let field = generateWarpField(faces: usableFaces, settings: settings, imageSize: image.extent.size)
        if !field.isIdentity {
            do {
                working = try field.apply(to: working)
            } catch {
                // If warp fails, keep working as is
            }
        }

        let elapsedMs = (Date().timeIntervalSinceReferenceDate - startTime) * 1000.0
        let report = EyeShapeReport(
            applied: true,
            faceCount: usableFaces.count,
            averageCanthoplasty: (settings.innerCanthoplasty + settings.outerCanthoplasty) * 0.5,
            averageRoundness: settings.eyeRoundness,
            averageTilt: settings.eyeTilt,
            processingTimeMs: elapsedMs,
            note: nil
        )

        return (working, report)
    }

    /// Applies eye shape adjustments for a single person in multi-person demographic processing.
    public static func applyPerPerson(
        to image: CIImage,
        face: FaceLandmarkSet,
        faceIndex: Int,
        settings: EyeShapeSettings,
        perFaceMask: FaceSemanticMaskSet? = nil
    ) -> (image: CIImage, report: EyeShapeReport) {
        guard settings.enabled, !settings.isNeutral,
              face.hasUsableGeometry && (!face.leftEye.isEmpty || !face.rightEye.isEmpty) else {
            return (image, EyeShapeReport(applied: false, faceCount: 0, note: "人脸 \(faceIndex + 1) 未启用或参数中性。"))
        }

        let startTime = Date().timeIntervalSinceReferenceDate
        var working = image

        let field = generateWarpField(faces: [face], settings: settings, imageSize: image.extent.size)
        if !field.isIdentity {
            do {
                let warped = try field.apply(to: working)
                // If per-face skin mask is available, blend warped result within face region to isolate effect
                if let maskSet = perFaceMask, let faceMask = maskSet.skin ?? maskSet.lips {
                    working = warped.applyingFilter("CIBlendWithMask", parameters: [
                        kCIInputBackgroundImageKey: working,
                        kCIInputMaskImageKey: faceMask
                    ])
                } else {
                    working = warped
                }
            } catch {
                // Fallback to unwarped image
            }
        }

        let elapsedMs = (Date().timeIntervalSinceReferenceDate - startTime) * 1000.0
        let report = EyeShapeReport(
            applied: true,
            faceCount: 1,
            averageCanthoplasty: (settings.innerCanthoplasty + settings.outerCanthoplasty) * 0.5,
            averageRoundness: settings.eyeRoundness,
            averageTilt: settings.eyeTilt,
            processingTimeMs: elapsedMs,
            note: "完成人脸 \(faceIndex + 1) 眼型微雕。"
        )

        return (working, report)
    }

    // MARK: - Warp Field Generation

    /// Builds a WarpField displacement map tailored to the eye geometry of each face.
    public static func generateWarpField(
        faces: [FaceLandmarkSet],
        settings: EyeShapeSettings,
        imageSize: CGSize,
        resolution: Int = WarpField.defaultResolution
    ) -> WarpField {
        var field = WarpField(columns: resolution, rows: resolution)
        guard imageSize.width > 1, imageSize.height > 1, !settings.isNeutral else {
            return field
        }

        for face in faces {
            guard let geometry = EyeShapeGeometry(face: face, imageSize: imageSize) else { continue }

            // R10-2a: each face owns its displacement field so the background
            // guard above one face can never erase the warp a previous face
            // already wrote into the shared field.
            var faceField = WarpField(columns: resolution, rows: resolution)
            addEyeShapeControls(to: &faceField, geometry: geometry, settings: settings, imageSize: imageSize)

            // Background protection around the eyes
            let protectedRect = geometry.boundingBox.insetBy(
                dx: -geometry.boundingBox.width * 0.20,
                dy: -geometry.boundingBox.height * 0.25
            )
            let feather = max(Double(geometry.boundingBox.width), Double(geometry.boundingBox.height)) * 0.25
            faceField.attenuateOutside(rect: protectedRect, feather: feather)
            field.add(faceField)
        }

        field.smooth(passes: 2)
        field.clampMagnitude()
        return field
    }

    // MARK: - Eye Shape Controls

    /// Converts a face-local `(right, up)` displacement into the image-space
    /// vector `WarpField` expects. For an upright face this is `(right, up)`.
    private static func localVector(
        _ frame: FaceLocalFrame,
        right: Double,
        up: Double
    ) -> SIMD2<Double> {
        right * frame.rightAxis + up * frame.upAxis
    }

    private static func addEyeShapeControls(
        to field: inout WarpField,
        geometry: EyeShapeGeometry,
        settings: EyeShapeSettings,
        imageSize: CGSize
    ) {
        let frame = geometry.frame

        // Process Left Eye (image-left)
        if let left = geometry.leftEyeMetrics {
            addSingleEyeControls(to: &field, eye: left, isLeftEye: true, settings: settings, frame: frame)
        }

        // Process Right Eye (image-right)
        if let right = geometry.rightEyeMetrics {
            addSingleEyeControls(to: &field, eye: right, isLeftEye: false, settings: settings, frame: frame)
        }

        // Interpupillary Distance (眼距微调)
        if abs(settings.interpupillaryDistance) > 0.0001,
           let left = geometry.leftEyeMetrics, let right = geometry.rightEyeMetrics {
            let avgWidth = (left.width + right.width) * 0.5
            let avgHeight = (left.height + right.height) * 0.5
            let shiftRight = avgWidth * 0.32 * settings.interpupillaryDistance

            // +distance widens: the left eye moves away from the nose along
            // -right, the right eye along +right. Both are face-local, so a
            // tilted head widens along the eye line rather than image x.
            field.addGaussian(
                center: left.center,
                radiusX: avgWidth * 0.85,
                radiusY: avgHeight * 1.30,
                displacement: localVector(frame, right: -shiftRight, up: 0),
                falloff: .gaussian
            )
            field.addGaussian(
                center: right.center,
                radiusX: avgWidth * 0.85,
                radiusY: avgHeight * 1.30,
                displacement: localVector(frame, right: shiftRight, up: 0),
                falloff: .gaussian
            )
        }

        // Eye Vertical Position & Mid-Face Balance (眼位垂直微调与中庭比例缩短)
        if abs(settings.eyeVerticalPosition) > 0.0001 {
            let avgHeight = ((geometry.leftEyeMetrics?.height ?? 0.03) + (geometry.rightEyeMetrics?.height ?? 0.03)) * 0.5
            let avgWidth = ((geometry.leftEyeMetrics?.width ?? 0.06) + (geometry.rightEyeMetrics?.width ?? 0.06)) * 0.5
            // Positive moves eyes downward (towards -up) to shorten mid-face length
            let shiftUp = -avgHeight * 0.35 * settings.eyeVerticalPosition

            if let left = geometry.leftEyeMetrics {
                field.addGaussian(
                    center: left.center,
                    radiusX: avgWidth * 0.90,
                    radiusY: avgHeight * 1.35,
                    displacement: localVector(frame, right: 0, up: shiftUp),
                    falloff: .gaussian
                )
            }
            if let right = geometry.rightEyeMetrics {
                field.addGaussian(
                    center: right.center,
                    radiusX: avgWidth * 0.90,
                    radiusY: avgHeight * 1.35,
                    displacement: localVector(frame, right: 0, up: shiftUp),
                    falloff: .gaussian
                )
            }
        }

        // Eye Symmetry Harmonization (双眼大小与水平对称性校准)
        if settings.eyeSymmetry > 0.0001,
           let left = geometry.leftEyeMetrics, let right = geometry.rightEyeMetrics {
            // 1. Level eye height difference measured in the face's own up axis.
            // A symmetric pair on a tilted head projects to the same height, so
            // a normal head roll no longer reads as a false "one eye higher".
            //
            // The two eye centres sit on the frame's right axis, so their up
            // projection only differs when the centres come from pupils (real
            // detector output) or from a genuinely asymmetric eye shape. Pure
            // roll alone can therefore never trigger this correction.
            let dy = (frame.projectUp(right.center) - frame.projectUp(left.center))
                * 0.5 * settings.eyeSymmetry
            let avgHeight = (left.height + right.height) * 0.5
            let avgWidth = (left.width + right.width) * 0.5

            if abs(dy) > 0.00005 {
                field.addGaussian(
                    center: left.center,
                    radiusX: avgWidth * 0.80,
                    radiusY: avgHeight * 1.20,
                    displacement: localVector(frame, right: 0, up: dy),
                    falloff: .gaussian
                )
                field.addGaussian(
                    center: right.center,
                    radiusX: avgWidth * 0.80,
                    radiusY: avgHeight * 1.20,
                    displacement: localVector(frame, right: 0, up: -dy),
                    falloff: .gaussian
                )
            }

            // 2. Harmonize eye size disparity
            let leftSize = left.width * left.height
            let rightSize = right.width * right.height
            if leftSize > 0.0001, rightSize > 0.0001 {
                let sizeRatio = leftSize / rightSize
                if abs(sizeRatio - 1.0) > 0.02 {
                    let balanceFactor = min(0.35, abs(sizeRatio - 1.0) * 0.40) * settings.eyeSymmetry
                    if sizeRatio < 1.0 {
                        // Left eye is smaller: subtle expansion
                        expandEye(to: &field, eye: left, factor: balanceFactor, frame: frame)
                    } else {
                        // Right eye is smaller: subtle expansion
                        expandEye(to: &field, eye: right, factor: balanceFactor, frame: frame)
                    }
                }
            }
        }
    }

    private static func addSingleEyeControls(
        to field: inout WarpField,
        eye: SingleEyeMetrics,
        isLeftEye: Bool,
        settings: EyeShapeSettings,
        frame: FaceLocalFrame
    ) {
        let ew = eye.width
        let eh = eye.height

        // 1. 开内眼角 (Inner Canthoplasty)
        if settings.innerCanthoplasty > 0.0001 {
            let canthoRight = ew * 0.20 * settings.innerCanthoplasty
            // Medial is +right on the image-left eye and -right on the image-right eye.
            let right = isLeftEye ? canthoRight : -canthoRight
            let up = -eh * 0.04 * settings.innerCanthoplasty // slight downward natural slant

            field.addGaussian(
                center: eye.innerCanthus,
                radiusX: ew * 0.42,
                radiusY: eh * 0.70,
                displacement: localVector(frame, right: right, up: up),
                falloff: .gaussian
            )
        }

        // 2. 开外眼角与眼尾下至 (Outer Canthoplasty & Lower Lid Drop)
        if settings.outerCanthoplasty > 0.0001 {
            let canthoRight = ew * 0.22 * settings.outerCanthoplasty
            // Lateral is -right on the image-left eye and +right on the image-right eye.
            let right = isLeftEye ? -canthoRight : canthoRight
            // Droop outer canthus downward for natural enlarged lower lid extension
            let up = -eh * 0.18 * settings.outerCanthoplasty

            field.addGaussian(
                center: eye.outerCanthus,
                radiusX: ew * 0.45,
                radiusY: eh * 0.75,
                displacement: localVector(frame, right: right, up: up),
                falloff: .gaussian
            )
        }

        // 3. 眼型圆润/猫眼微调 (Eye Roundness)
        if abs(settings.eyeRoundness) > 0.0001 {
            // Positive increases vertical aperture (round eye), negative flattens (almond/cat eye)
            let dy = eh * 0.38 * settings.eyeRoundness

            // Upper lid moves +up
            field.addGaussian(
                center: eye.upperLidApex,
                radiusX: ew * 0.45,
                radiusY: eh * 0.55,
                displacement: localVector(frame, right: 0, up: dy),
                falloff: .gaussian
            )

            // Lower lid moves -up
            field.addGaussian(
                center: eye.lowerLidCenter,
                radiusX: ew * 0.45,
                radiusY: eh * 0.55,
                displacement: localVector(frame, right: 0, up: -dy),
                falloff: .gaussian
            )
        }

        // 4. 眼位倾斜与走势校准 (Eye Tilt)
        if abs(settings.eyeTilt) > 0.0001 {
            // Positive lifts outer canthus (+up) and lowers inner canthus slightly (-up)
            let dyOuter = eh * 0.42 * settings.eyeTilt
            let dyInner = -eh * 0.12 * settings.eyeTilt

            field.addGaussian(
                center: eye.outerCanthus,
                radiusX: ew * 0.42,
                radiusY: eh * 0.68,
                displacement: localVector(frame, right: 0, up: dyOuter),
                falloff: .gaussian
            )

            field.addGaussian(
                center: eye.innerCanthus,
                radiusX: ew * 0.35,
                radiusY: eh * 0.55,
                displacement: localVector(frame, right: 0, up: dyInner),
                falloff: .gaussian
            )
        }
    }

    private static func expandEye(
        to field: inout WarpField,
        eye: SingleEyeMetrics,
        factor: Double,
        frame: FaceLocalFrame
    ) {
        let ew = eye.width
        let eh = eye.height
        let radX = ew * 0.75
        let radY = eh * 1.10
        let expandDist = factor * 0.008

        // Displace radially outward from the eye centre along the face axes.
        let rightPoint = frame.offset(eye.center, right: ew * 0.3, up: 0)
        let leftPoint = frame.offset(eye.center, right: -ew * 0.3, up: 0)
        let upperPoint = frame.offset(eye.center, right: 0, up: eh * 0.3)
        let lowerPoint = frame.offset(eye.center, right: 0, up: -eh * 0.3)

        field.addGaussian(center: leftPoint,
                          radiusX: radX * 0.5, radiusY: radY * 0.5,
                          displacement: localVector(frame, right: -expandDist, up: 0),
                          falloff: .gaussian)
        field.addGaussian(center: rightPoint,
                          radiusX: radX * 0.5, radiusY: radY * 0.5,
                          displacement: localVector(frame, right: expandDist, up: 0),
                          falloff: .gaussian)
        field.addGaussian(center: upperPoint,
                          radiusX: radX * 0.5, radiusY: radY * 0.5,
                          displacement: localVector(frame, right: 0, up: expandDist),
                          falloff: .gaussian)
        field.addGaussian(center: lowerPoint,
                          radiusX: radX * 0.5, radiusY: radY * 0.5,
                          displacement: localVector(frame, right: 0, up: -expandDist),
                          falloff: .gaussian)
    }
}

// MARK: - Internal Metrics & Geometry

public struct SingleEyeMetrics: Equatable {
    public var innerCanthus: CGPoint
    public var outerCanthus: CGPoint
    public var upperLidApex: CGPoint
    public var lowerLidCenter: CGPoint
    public var center: CGPoint
    public var width: Double
    public var height: Double

    public init(innerCanthus: CGPoint, outerCanthus: CGPoint,
                upperLidApex: CGPoint, lowerLidCenter: CGPoint,
                center: CGPoint, width: Double, height: Double) {
        self.innerCanthus = innerCanthus
        self.outerCanthus = outerCanthus
        self.upperLidApex = upperLidApex
        self.lowerLidCenter = lowerLidCenter
        self.center = center
        self.width = width
        self.height = height
    }
}

public struct EyeShapeGeometry: Equatable {
    public var boundingBox: CGRect
    /// R10-2a: the face's own orthonormal basis, shared with every other warp.
    public var frame: FaceLocalFrame
    public var leftEyeMetrics: SingleEyeMetrics?
    public var rightEyeMetrics: SingleEyeMetrics?

    public init?(face: FaceLandmarkSet, imageSize: CGSize) {
        guard face.hasUsableGeometry, !face.leftEye.isEmpty || !face.rightEye.isEmpty else { return nil }
        self.boundingBox = face.boundingBox
        let frame = FaceLocalFrame(face: face)
        self.frame = frame

        if !face.leftEye.isEmpty {
            self.leftEyeMetrics = Self.extractMetrics(
                points: face.leftEye, pupil: face.leftPupil, isLeftEye: true, frame: frame
            )
        }
        if !face.rightEye.isEmpty {
            self.rightEyeMetrics = Self.extractMetrics(
                points: face.rightEye, pupil: face.rightPupil, isLeftEye: false, frame: frame
            )
        }

        if self.leftEyeMetrics == nil && self.rightEyeMetrics == nil {
            return nil
        }
    }

    private static func extractMetrics(
        points: [CGPoint],
        pupil: CGPoint?,
        isLeftEye: Bool,
        frame: FaceLocalFrame
    ) -> SingleEyeMetrics? {
        guard points.count >= 3 else { return nil }

        // R10-2a: canthi and lid extremes are found along the face's own right
        // and up axes, so a tilted head keeps its inner corner on the nose side
        // instead of whichever landmark happens to have the smallest image x.
        let minRightPt = points.min(by: { frame.projectRight($0) < frame.projectRight($1) })!
        let maxRightPt = points.max(by: { frame.projectRight($0) < frame.projectRight($1) })!
        let minUpPt = points.min(by: { frame.projectUp($0) < frame.projectUp($1) })!
        let maxUpPt = points.max(by: { frame.projectUp($0) < frame.projectUp($1) })!

        // For the image-left eye the inner canthus faces the nose (+right); for
        // the image-right eye it faces the nose (-right).
        let inner = isLeftEye ? maxRightPt : minRightPt
        let outer = isLeftEye ? minRightPt : maxRightPt

        let upper = maxUpPt
        let lower = minUpPt

        let width = max(0.01, abs(frame.projectRight(outer) - frame.projectRight(inner)))
        let height = max(0.005, abs(frame.projectUp(upper) - frame.projectUp(lower)))

        let midRight = (frame.projectRight(inner) + frame.projectRight(outer)) * 0.5
        let midUp = (frame.projectUp(upper) + frame.projectUp(lower)) * 0.5
        let basis = frame.worldVector(right: midRight, up: midUp)
        let calculatedCenter = CGPoint(x: basis.dx, y: basis.dy)
        let eyeCenter = pupil ?? calculatedCenter

        return SingleEyeMetrics(
            innerCanthus: inner,
            outerCanthus: outer,
            upperLidApex: upper,
            lowerLidCenter: lower,
            center: eyeCenter,
            width: width,
            height: height
        )
    }
}
