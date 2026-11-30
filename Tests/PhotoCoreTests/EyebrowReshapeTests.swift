import XCTest
import CoreImage
import CoreGraphics
@testable import PhotoCore

final class EyebrowReshapeTests: XCTestCase {

    // MARK: - Helpers

    private func makeTestFaceImage() -> (image: CIImage, face: FaceLandmarkSet) {
        let size = CGSize(width: 400, height: 400)
        let base = CIImage(color: CIColor(red: 0.85, green: 0.72, blue: 0.62, alpha: 1.0))
            .cropped(to: CGRect(origin: .zero, size: size))

        let leftBrow: [CGPoint] = [
            CGPoint(x: 0.18, y: 0.68), // tail
            CGPoint(x: 0.28, y: 0.73), // arch
            CGPoint(x: 0.42, y: 0.70)  // head
        ]

        let rightBrow: [CGPoint] = [
            CGPoint(x: 0.58, y: 0.70), // head
            CGPoint(x: 0.72, y: 0.73), // arch
            CGPoint(x: 0.82, y: 0.68)  // tail
        ]

        let face = FaceLandmarkSet(
            boundingBox: CGRect(x: 0.15, y: 0.20, width: 0.70, height: 0.65),
            confidence: 0.98,
            faceContour: [
                CGPoint(x: 0.20, y: 0.70),
                CGPoint(x: 0.25, y: 0.40),
                CGPoint(x: 0.50, y: 0.20),
                CGPoint(x: 0.75, y: 0.40),
                CGPoint(x: 0.80, y: 0.70)
            ],
            leftEye: [CGPoint(x: 0.35, y: 0.62)],
            rightEye: [CGPoint(x: 0.65, y: 0.62)],
            leftEyebrow: leftBrow,
            rightEyebrow: rightBrow,
            nose: [CGPoint(x: 0.50, y: 0.48)]
        )

        return (base, face)
    }

    // MARK: - 1. Neutral Settings & Defaults

    func testNeutralSettingsSkipWarp() {
        let (image, face) = makeTestFaceImage()
        let settings = EyebrowReshapeSettings()
        XCTAssertTrue(settings.isNeutral)

        let result = EyebrowReshapeEngine.apply(to: image, faces: [face], settings: settings)
        XCTAssertFalse(result.report.applied)
        XCTAssertEqual(result.report.faceCount, 0)
        XCTAssertEqual(result.image.extent, image.extent)
    }

    // MARK: - 2. Eyebrow Tail Lift

    func testEyebrowTailLiftWarp() {
        let (image, face) = makeTestFaceImage()

        // Positive lift: raises drooping eyebrow tails
        let settingsLift = EyebrowReshapeSettings(enabled: true, browTailLift: 0.45)
        let resLift = EyebrowReshapeEngine.apply(to: image, faces: [face], settings: settingsLift)
        XCTAssertTrue(resLift.report.applied)
        XCTAssertEqual(resLift.report.faceCount, 1)
        XCTAssertEqual(resLift.image.extent, image.extent)

        // Negative lift: softens overly raised brows
        let settingsRelax = EyebrowReshapeSettings(enabled: true, browTailLift: -0.35)
        let resRelax = EyebrowReshapeEngine.apply(to: image, faces: [face], settings: settingsRelax)
        XCTAssertTrue(resRelax.report.applied)
        XCTAssertEqual(resRelax.report.faceCount, 1)
    }

    // MARK: - 3. Eyebrow Thickness Modulation

    func testEyebrowThicknessWarp() {
        let (image, face) = makeTestFaceImage()

        // Positive: thickens and plumps sparse brows
        let settingsThick = EyebrowReshapeSettings(enabled: true, browThickness: 0.40)
        let resThick = EyebrowReshapeEngine.apply(to: image, faces: [face], settings: settingsThick)
        XCTAssertTrue(resThick.report.applied)
        XCTAssertEqual(resThick.report.faceCount, 1)
        XCTAssertEqual(resThick.image.extent, image.extent)

        // Negative: thins out heavy brows
        let settingsThin = EyebrowReshapeSettings(enabled: true, browThickness: -0.35)
        let resThin = EyebrowReshapeEngine.apply(to: image, faces: [face], settings: settingsThin)
        XCTAssertTrue(resThin.report.applied)
        XCTAssertEqual(resThin.report.faceCount, 1)
    }

    // MARK: - 4. Eyebrow Length Extension

    func testEyebrowLengthWarp() {
        let (image, face) = makeTestFaceImage()

        // Positive: extends short brow tail
        let settingsLong = EyebrowReshapeSettings(enabled: true, browLength: 0.45)
        let resLong = EyebrowReshapeEngine.apply(to: image, faces: [face], settings: settingsLong)
        XCTAssertTrue(resLong.report.applied)
        XCTAssertEqual(resLong.report.faceCount, 1)
        XCTAssertEqual(resLong.image.extent, image.extent)

        // Negative: shortens long brow
        let settingsShort = EyebrowReshapeSettings(enabled: true, browLength: -0.30)
        let resShort = EyebrowReshapeEngine.apply(to: image, faces: [face], settings: settingsShort)
        XCTAssertTrue(resShort.report.applied)
        XCTAssertEqual(resShort.report.faceCount, 1)
    }

    // MARK: - 5. Bilateral Eyebrow Symmetry Calibration

    func testBilateralEyebrowSymmetryWarp() {
        let (image, _) = makeTestFaceImage()

        // Asymmetrical face with uneven left and right eyebrow heights
        let asymmetricalFace = FaceLandmarkSet(
            boundingBox: CGRect(x: 0.15, y: 0.20, width: 0.70, height: 0.65),
            confidence: 0.98,
            faceContour: [
                CGPoint(x: 0.20, y: 0.70),
                CGPoint(x: 0.50, y: 0.20),
                CGPoint(x: 0.80, y: 0.70)
            ],
            leftEye: [CGPoint(x: 0.35, y: 0.62)],
            rightEye: [CGPoint(x: 0.65, y: 0.62)],
            leftEyebrow: [
                CGPoint(x: 0.18, y: 0.65), // Lower left tail
                CGPoint(x: 0.28, y: 0.70), // Lower left arch
                CGPoint(x: 0.42, y: 0.68)
            ],
            rightEyebrow: [
                CGPoint(x: 0.58, y: 0.72),
                CGPoint(x: 0.72, y: 0.76), // Higher right arch
                CGPoint(x: 0.82, y: 0.71)  // Higher right tail
            ],
            nose: [CGPoint(x: 0.50, y: 0.48)]
        )

        let settings = EyebrowReshapeSettings(enabled: true, browSymmetry: 0.75)
        let result = EyebrowReshapeEngine.apply(to: image, faces: [asymmetricalFace], settings: settings)
        XCTAssertTrue(result.report.applied)
        XCTAssertEqual(result.report.faceCount, 1)
        XCTAssertEqual(result.image.extent, image.extent)
    }

    // MARK: - 6. Wild Brow Hair-Stroke Texture

    func testWildBrowTextureEnhancement() {
        let (image, face) = makeTestFaceImage()

        let settings = EyebrowReshapeSettings(enabled: true, wildBrowTexture: 0.80)
        let result = EyebrowReshapeEngine.apply(to: image, faces: [face], settings: settings)
        XCTAssertTrue(result.report.applied)
        XCTAssertEqual(result.report.faceCount, 1)
        XCTAssertEqual(result.image.extent, image.extent)
    }

    // MARK: - 7. 3D Brow Ridge Highlight & Sub-Brow Shading

    func test3DBrowBoneHighlightAndSubBrowShading() {
        let (image, face) = makeTestFaceImage()

        let settings = EyebrowReshapeSettings(enabled: true, brow3DContour: 0.70)
        let result = EyebrowReshapeEngine.apply(to: image, faces: [face], settings: settings)
        XCTAssertTrue(result.report.applied)
        XCTAssertEqual(result.report.faceCount, 1)
        XCTAssertEqual(result.image.extent, image.extent)

        // Direct guide mask test
        let guide = EyebrowReshapeEngine.makeEyebrowGuideMask(faces: [face], extent: image.extent)
        XCTAssertEqual(guide.extent, image.extent)
    }

    // MARK: - 8. Multi-Person Demographic Profile Override

    func testSinglePersonAndMultiPersonProfileOverride() {
        let (image, face) = makeTestFaceImage()
        let settings = EyebrowReshapeSettings(
            enabled: true,
            browTailLift: 0.35,
            browThickness: 0.25,
            browLength: 0.20,
            browSymmetry: 0.60
        )

        let perPersonResult = EyebrowReshapeEngine.applyPerPerson(
            to: image,
            face: face,
            faceIndex: 0,
            settings: settings,
            perFaceMask: nil
        )
        XCTAssertTrue(perPersonResult.report.applied)
        XCTAssertEqual(perPersonResult.report.faceCount, 1)
        XCTAssertEqual(perPersonResult.image.extent, image.extent)
    }

    // MARK: - 9. Recipe Version 32 Gate

    func testRecipeVersion32Gate() throws {
        var recipe = Recipe()
        recipe.adjustments.eyebrowReshape = EyebrowReshapeSettings(enabled: true, browTailLift: 0.30)

        // Version 31 should fail loudly (cannot silently downgrade)
        recipe.version = 31
        XCTAssertThrowsError(try recipe.validateVersion())

        // Version 32 must pass
        recipe.version = 32
        XCTAssertNoThrow(try recipe.validateVersion())

        // Future version 34 should fail
        recipe.version = 34
        XCTAssertThrowsError(try recipe.validateVersion(), "Version 34 is future unsupported")

        // PhotoEngine requiredRecipeVersion check
        let requiredVersion = PhotoEngine.requiredRecipeVersion(adjustments: recipe.adjustments, automatic: nil)
        XCTAssertEqual(requiredVersion, 32)
    }

    // MARK: - 10. Multi-Person EyebrowReshape Override Requires Version 32

    func testMultiPersonEyebrowReshapeOverrideRequiresVersion32() throws {
        var recipe = Recipe()
        var multi = MultiPersonSettings(enabled: true)
        let profile = PersonPortraitProfile(
            faceIndex: 0,
            role: .femaleAdult,
            enabled: true,
            eyebrowReshapeOverride: EyebrowReshapeSettings(enabled: true, browThickness: 0.30)
        )
        multi.individualProfiles = [profile]
        recipe.adjustments.multiPerson = multi

        // Version 31 should fail
        recipe.version = 31
        XCTAssertThrowsError(try recipe.validateVersion())

        // Version 32 must succeed
        recipe.version = 32
        XCTAssertNoThrow(try recipe.validateVersion())

        let reqV = PhotoEngine.requiredRecipeVersion(adjustments: recipe.adjustments, automatic: nil)
        XCTAssertEqual(reqV, 32)
    }

    // MARK: - 11. Selective Sync

    func testSelectiveSyncEyebrowReshape() {
        var source = AdjustmentSettings()
        source.eyebrowReshape = EyebrowReshapeSettings(
            enabled: true,
            browTailLift: 0.35,
            browThickness: -0.20,
            browLength: 0.30,
            browSymmetry: 0.50,
            wildBrowTexture: 0.60,
            brow3DContour: 0.40
        )

        let target = AdjustmentSettings()

        // Sync with eyebrowReshape enabled
        var syncOptions = AdjustmentSyncOptions.none
        syncOptions.eyebrowReshape = true
        var targetLUT = ""
        let merged = AdjustmentSyncEngine.merge(
            source: source,
            into: target,
            options: syncOptions,
            sourceLUT: "",
            targetLUT: &targetLUT
        )
        XCTAssertNotNil(merged.eyebrowReshape)
        XCTAssertEqual(merged.eyebrowReshape?.browTailLift, 0.35)
        XCTAssertEqual(merged.eyebrowReshape?.browThickness, -0.20)
        XCTAssertEqual(merged.eyebrowReshape?.browLength, 0.30)
        XCTAssertEqual(merged.eyebrowReshape?.browSymmetry, 0.50)
        XCTAssertEqual(merged.eyebrowReshape?.wildBrowTexture, 0.60)
        XCTAssertEqual(merged.eyebrowReshape?.brow3DContour, 0.40)

        // Sync with eyebrowReshape disabled
        syncOptions.eyebrowReshape = false
        let mergedDisabled = AdjustmentSyncEngine.merge(
            source: source,
            into: target,
            options: syncOptions,
            sourceLUT: "",
            targetLUT: &targetLUT
        )
        XCTAssertNil(mergedDisabled.eyebrowReshape)
    }

    // MARK: - 12. Parameter Validation

    func testValidationRanges() {
        var invalid = EyebrowReshapeSettings(enabled: true)
        invalid.browTailLift = 0.8
        XCTAssertThrowsError(try invalid.validated())

        invalid = EyebrowReshapeSettings(enabled: true)
        invalid.browTailLift = -0.9
        XCTAssertThrowsError(try invalid.validated())

        invalid = EyebrowReshapeSettings(enabled: true)
        invalid.browThickness = 0.7
        XCTAssertThrowsError(try invalid.validated())

        invalid = EyebrowReshapeSettings(enabled: true)
        invalid.browLength = -0.8
        XCTAssertThrowsError(try invalid.validated())

        invalid = EyebrowReshapeSettings(enabled: true)
        invalid.browSymmetry = 1.3
        XCTAssertThrowsError(try invalid.validated())

        invalid = EyebrowReshapeSettings(enabled: true)
        invalid.browSymmetry = -0.1
        XCTAssertThrowsError(try invalid.validated())

        invalid = EyebrowReshapeSettings(enabled: true)
        invalid.wildBrowTexture = 1.5
        XCTAssertThrowsError(try invalid.validated())

        invalid = EyebrowReshapeSettings(enabled: true)
        invalid.brow3DContour = 1.4
        XCTAssertThrowsError(try invalid.validated())

        let valid = EyebrowReshapeSettings(
            enabled: true,
            browTailLift: 0.30,
            browThickness: -0.20,
            browLength: 0.25,
            browSymmetry: 0.60,
            wildBrowTexture: 0.50,
            brow3DContour: 0.40
        )
        XCTAssertNoThrow(try valid.validated())
    }

    // MARK: - 13. Edge Case: Sparse or Empty Eyebrow Handled Gracefully

    func testSparseOrEmptyEyebrowHandledGracefully() {
        let (image, _) = makeTestFaceImage()

        // Empty landmarks
        let emptyFace = FaceLandmarkSet(
            boundingBox: CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6),
            confidence: 0.9,
            faceContour: [],
            leftEye: [],
            rightEye: [],
            leftEyebrow: [],
            rightEyebrow: [],
            nose: []
        )
        let settings = EyebrowReshapeSettings(enabled: true, browTailLift: 0.30)
        let result = EyebrowReshapeEngine.apply(to: image, faces: [emptyFace], settings: settings)
        XCTAssertFalse(result.report.applied)
        XCTAssertEqual(result.report.faceCount, 0)
        XCTAssertEqual(result.image.extent, image.extent)

        // Usable face but empty eyebrows (falls back to bounding box derived geometry)
        let faceWithoutBrows = FaceLandmarkSet(
            boundingBox: CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6),
            confidence: 0.9,
            faceContour: [
                CGPoint(x: 0.30, y: 0.70),
                CGPoint(x: 0.50, y: 0.20),
                CGPoint(x: 0.70, y: 0.70)
            ],
            leftEye: [CGPoint(x: 0.35, y: 0.60), CGPoint(x: 0.36, y: 0.61), CGPoint(x: 0.37, y: 0.60)],
            rightEye: [CGPoint(x: 0.65, y: 0.60), CGPoint(x: 0.66, y: 0.61), CGPoint(x: 0.67, y: 0.60)],
            leftEyebrow: [],
            rightEyebrow: [],
            nose: []
        )
        let resFallback = EyebrowReshapeEngine.apply(to: image, faces: [faceWithoutBrows], settings: settings)
        XCTAssertTrue(resFallback.report.applied)
        XCTAssertEqual(resFallback.report.faceCount, 1)
    }

    // MARK: - R9 Light-Response: 14. Guide highlight & shadow follow the photo's light

    func testGuideHighlightAndShadowFollowPhotoLightDirection() {
        let (_, face) = makeTestFaceImage()
        let extent = CGRect(x: 0, y: 0, width: 400, height: 400)
        let leftHalf = CGRect(x: 0, y: 0, width: 200, height: 400)
        let rightHalf = CGRect(x: 200, y: 0, width: 200, height: 400)

        let litFromLeft = EyebrowReshapeEngine.makeEyebrowGuideMask(
            faces: [face], extent: extent, lightX: -1)
        let litFromRight = EyebrowReshapeEngine.makeEyebrowGuideMask(
            faces: [face], extent: extent, lightX: 1)

        // The brow-ridge highlight belongs on the lit brow.
        XCTAssertGreaterThan(channelSum(litFromLeft, in: leftHalf, channel: 0),
                             channelSum(litFromLeft, in: rightHalf, channel: 0),
                             "左光时左眉骨高光应更强")
        XCTAssertGreaterThan(channelSum(litFromRight, in: rightHalf, channel: 0),
                             channelSum(litFromRight, in: leftHalf, channel: 0),
                             "右光时右眉骨高光应更强")

        // The sub-brow socket shadow belongs on the side away from the light.
        XCTAssertGreaterThan(channelSum(litFromLeft, in: rightHalf, channel: 1),
                             channelSum(litFromRight, in: rightHalf, channel: 1),
                             "左光时右眉下阴影应更深")
        XCTAssertGreaterThan(channelSum(litFromRight, in: leftHalf, channel: 1),
                             channelSum(litFromLeft, in: leftHalf, channel: 1),
                             "右光时左眉下阴影应更深")
    }

    // MARK: - 15. Guided HDR highlight keeps its headroom

    func testBrowHighlightDoesNotClipGuidedHDR() {
        let (_, face) = makeTestFaceImage()
        let hdrImage = makeHDRImage(value: 1.45)
        let settings = EyebrowReshapeSettings(enabled: true, brow3DContour: 0.80)
        let result = EyebrowReshapeEngine.apply(to: hdrImage, faces: [face], settings: settings)
        XCTAssertTrue(result.report.applied)

        // Left brow ridge highlight sits at (0.256, 0.743) in a 400x400 image.
        let point = CGPoint(x: 102, y: 297)
        let before = renderHDRPixel(hdrImage, at: point)
        let inside = renderHDRPixel(result.image, at: point)
        XCTAssertEqual(before.r, 1.45, accuracy: 1e-4, "HDR 夹具应保留 > 1.0 的值")
        XCTAssertGreaterThan(inside.r, before.r, "引导区内的眉骨高光应生效")
        XCTAssertGreaterThan(inside.r, 1.40, "引导区内的 HDR 高光不应被压回 1.0")
        XCTAssertLessThan(inside.r, 1.60, "欠曝的高光余量下提升幅度应克制")

        let outside = renderHDRPixel(result.image, at: CGPoint(x: 12, y: 12))
        XCTAssertEqual(outside.r, 1.45, accuracy: 1e-4, "引导区外必须逐位不变")
    }

    // MARK: - 16. Zero contour weight leaves pixels unchanged

    func testZeroContourLeavesImageUnchanged() {
        let (image, face) = makeTestFaceImage()
        let settings = EyebrowReshapeSettings(enabled: true, brow3DContour: 0)
        XCTAssertTrue(settings.isNeutral)

        let result = EyebrowReshapeEngine.apply(to: image, faces: [face], settings: settings)
        XCTAssertFalse(result.report.applied)
        XCTAssertEqual(renderedBytes(result.image), renderedBytes(image))
    }

    // MARK: - 17. Underexposed faces still get a natural response

    func testUnderexposedFaceStillGetsNaturalBrowResponse() {
        let (litImage, face) = makeLitFaceImage()
        let under = dimmed(litImage, by: 0.25)
        let lightSample = FacialLightResponse.sample(for: face, in: under)
        XCTAssertLessThan(lightSample.lightX, -0.3, "欠曝照片仍应判出左侧来光")

        let settings = EyebrowReshapeSettings(enabled: true, brow3DContour: 0.80)
        let result = EyebrowReshapeEngine.apply(to: under, faces: [face], settings: settings)
        XCTAssertTrue(result.report.applied)

        let ridgeBefore = renderPixel(under, at: CGPoint(x: 102, y: 297))
        let ridgeAfter = renderPixel(result.image, at: CGPoint(x: 102, y: 297))
        XCTAssertGreaterThan(ridgeAfter.r, ridgeBefore.r, "欠曝下受光侧眉骨高光仍应生效")

        // Right sub-brow socket at the stroke's midpoint (0.71, 0.708).
        let socketBefore = renderPixel(under, at: CGPoint(x: 284, y: 283))
        let socketAfter = renderPixel(result.image, at: CGPoint(x: 284, y: 283))
        XCTAssertLessThan(socketAfter.r, socketBefore.r, "欠曝下背光侧眉下阴影仍应加深")
    }

    // MARK: - 18. Report honesty when eyebrow landmarks are missing

    func testMissingEyebrowGeometryReportsHonestly() {
        let image = CIImage(color: CIColor(red: 0.85, green: 0.72, blue: 0.62))
            .cropped(to: CGRect(x: 0, y: 0, width: 400, height: 400))
        // No contour and no eye landmarks: no usable geometry at all.
        let unusableFace = FaceLandmarkSet(
            boundingBox: CGRect(x: 0.20, y: 0.20, width: 0.60, height: 0.60),
            confidence: 0.90
        )
        let settings = EyebrowReshapeSettings(enabled: true, brow3DContour: 0.80)

        let result = EyebrowReshapeEngine.apply(to: image, faces: [unusableFace], settings: settings)
        XCTAssertFalse(result.report.applied)
        XCTAssertEqual(result.report.faceCount, 0)
        XCTAssertNotNil(result.report.note)

        let perPerson = EyebrowReshapeEngine.applyPerPerson(
            to: image, face: unusableFace, faceIndex: 0, settings: settings)
        XCTAssertFalse(perPerson.report.applied)
        XCTAssertNotNil(perPerson.report.note)
    }

    // MARK: - R9 Helpers

    private static let sharedContext = CIContext(options: [.workingColorSpace: NSNull()])
    private static let extendedLinearSpace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!

    private func makeLitFaceImage() -> (image: CIImage, face: FaceLandmarkSet) {
        let (_, face) = makeTestFaceImage()
        let size = CGSize(width: 400, height: 400)
        let left = CIImage(color: CIColor(red: 0.85, green: 0.72, blue: 0.62))
            .cropped(to: CGRect(x: 0, y: 0, width: 200, height: 400))
        let right = CIImage(color: CIColor(red: 0.34, green: 0.28, blue: 0.24))
            .cropped(to: CGRect(x: 200, y: 0, width: 200, height: 400))
        return (right.composited(over: left).cropped(to: CGRect(origin: .zero, size: size)), face)
    }

    private func dimmed(_ image: CIImage, by scale: CGFloat) -> CIImage {
        image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: scale, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: scale, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: scale, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0)
        ])
    }

    private func makeHDRImage(value: Float) -> CIImage {
        let width = 400, height = 400
        var pixels = [Float](repeating: 0, count: width * height * 4)
        for index in stride(from: 0, to: pixels.count, by: 4) {
            pixels[index] = value
            pixels[index + 1] = value
            pixels[index + 2] = value
            pixels[index + 3] = 1
        }
        let data = pixels.withUnsafeBufferPointer { Data(buffer: $0) }
        return CIImage(bitmapData: data,
                       bytesPerRow: width * 4 * MemoryLayout<Float>.size,
                       size: CGSize(width: width, height: height),
                       format: .RGBAf,
                       colorSpace: Self.extendedLinearSpace)
    }

    private func renderPixel(_ image: CIImage, at point: CGPoint) -> (r: Double, g: Double, b: Double) {
        var pixel: [UInt8] = [0, 0, 0, 0]
        Self.sharedContext.render(image, toBitmap: &pixel, rowBytes: 4,
                                  bounds: CGRect(x: point.x, y: point.y, width: 1, height: 1),
                                  format: .RGBA8, colorSpace: nil)
        return (Double(pixel[0]) / 255.0, Double(pixel[1]) / 255.0, Double(pixel[2]) / 255.0)
    }

    private func renderHDRPixel(_ image: CIImage, at point: CGPoint) -> (r: Float, g: Float, b: Float) {
        var pixel = [Float](repeating: 0, count: 4)
        Self.sharedContext.render(image, toBitmap: &pixel,
                                  rowBytes: 4 * MemoryLayout<Float>.size,
                                  bounds: CGRect(x: point.x, y: point.y, width: 1, height: 1),
                                  format: .RGBAf, colorSpace: Self.extendedLinearSpace)
        return (pixel[0], pixel[1], pixel[2])
    }

    private func channelSum(_ image: CIImage, in rect: CGRect, channel: Int) -> Int {
        let width = Int(rect.width), height = Int(rect.height)
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        Self.sharedContext.render(image, toBitmap: &buffer, rowBytes: width * 4,
                                  bounds: rect, format: .RGBA8, colorSpace: nil)
        var sum = 0
        for index in stride(from: 0, to: buffer.count, by: 4) {
            sum += Int(buffer[index + channel])
        }
        return sum
    }

    private func renderedBytes(_ image: CIImage) -> [UInt8] {
        let width = Int(image.extent.width), height = Int(image.extent.height)
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        Self.sharedContext.render(image, toBitmap: &buffer, rowBytes: width * 4,
                                  bounds: image.extent, format: .RGBA8, colorSpace: nil)
        return buffer
    }

    // MARK: - 19. R10-2a: Head Roll Alignment

    private func rotated(_ points: [CGPoint], by degrees: Double, around pivot: CGPoint) -> [CGPoint] {
        let angle = degrees * Double.pi / 180
        let cosine = cos(angle)
        let sine = sin(angle)
        return points.map { point in
            let dx = Double(point.x - pivot.x)
            let dy = Double(point.y - pivot.y)
            return CGPoint(x: pivot.x + CGFloat(dx * cosine - dy * sine),
                           y: pivot.y + CGFloat(dx * sine + dy * cosine))
        }
    }

    private func rotatedFace(_ face: FaceLandmarkSet, by degrees: Double) -> FaceLandmarkSet {
        let pivot = CGPoint(x: face.boundingBox.midX, y: face.boundingBox.midY)
        return FaceLandmarkSet(
            boundingBox: face.boundingBox,
            confidence: face.confidence,
            faceContour: rotated(face.faceContour, by: degrees, around: pivot),
            leftEye: rotated(face.leftEye, by: degrees, around: pivot),
            rightEye: rotated(face.rightEye, by: degrees, around: pivot),
            leftEyebrow: rotated(face.leftEyebrow, by: degrees, around: pivot),
            rightEyebrow: rotated(face.rightEyebrow, by: degrees, around: pivot),
            nose: rotated(face.nose, by: degrees, around: pivot)
        )
    }

    private func vectorLength(_ vector: SIMD2<Double>) -> Double {
        (vector.x * vector.x + vector.y * vector.y).squareRoot()
    }

    func testTiltedHeadAlignsBrowLiftAndLengthWarpToFaceAxes() throws {
        let (_, uprightFace) = makeTestFaceImage()
        let tilted = rotatedFace(uprightFace, by: 25)
        let frame = FaceLocalFrame(face: tilted)
        let imageSize = CGSize(width: 400, height: 400)
        let geometry = try XCTUnwrap(EyebrowGeometry(face: tilted, imageSize: imageSize))

        // Tail lift: both tails must rise along the face's own up axis.
        let liftField = EyebrowReshapeEngine.generateWarpField(
            faces: [tilted],
            settings: EyebrowReshapeSettings(enabled: true, browTailLift: 0.50),
            imageSize: imageSize)
        for tail in [geometry.leftTail, geometry.rightTail] {
            let d = liftField.displacement(at: tail)
            let alongRight = d.x * frame.rightAxis.x + d.y * frame.rightAxis.y
            let alongUp = d.x * frame.upAxis.x + d.y * frame.upAxis.y
            XCTAssertGreaterThan(alongUp, 1e-4, "tail lift must run along +up")
            XCTAssertLessThan(abs(alongRight), alongUp * 0.35,
                              "tail lift must not leak across the right axis")
        }

        // Length: the left tail extends outward (-right), the right tail (+right).
        let lengthField = EyebrowReshapeEngine.generateWarpField(
            faces: [tilted],
            settings: EyebrowReshapeSettings(enabled: true, browLength: 0.50),
            imageSize: imageSize)
        let leftLength = lengthField.displacement(at: geometry.leftTail)
        let rightLength = lengthField.displacement(at: geometry.rightTail)
        XCTAssertLessThan(leftLength.x * frame.rightAxis.x + leftLength.y * frame.rightAxis.y, -1e-4,
                          "left tail must extend along -right")
        XCTAssertGreaterThan(rightLength.x * frame.rightAxis.x + rightLength.y * frame.rightAxis.y, 1e-4,
                             "right tail must extend along +right")
    }

    func testTiltedSymmetricBrowsDoNotTriggerSymmetryCorrection() {
        let imageSize = CGSize(width: 400, height: 400)
        let pivot = CGPoint(x: 0.5, y: 0.5)

        func symmetricFace(roll degrees: Double, shiftRightBrowUp shift: Double = 0) -> FaceLandmarkSet {
            let leftBrow = [CGPoint(x: 0.28, y: 0.70),
                            CGPoint(x: 0.36, y: 0.74),
                            CGPoint(x: 0.45, y: 0.70)]
            let rightBrow = [CGPoint(x: 0.55, y: 0.70 + shift),
                             CGPoint(x: 0.64, y: 0.74 + shift),
                             CGPoint(x: 0.72, y: 0.70 + shift)]
            return FaceLandmarkSet(
                boundingBox: CGRect(x: 0.20, y: 0.20, width: 0.60, height: 0.60),
                leftEye: rotated([CGPoint(x: 0.38, y: 0.62)], by: degrees, around: pivot),
                rightEye: rotated([CGPoint(x: 0.62, y: 0.62)], by: degrees, around: pivot),
                leftEyebrow: rotated(leftBrow, by: degrees, around: pivot),
                rightEyebrow: rotated(rightBrow, by: degrees, around: pivot)
            )
        }

        let settings = EyebrowReshapeSettings(enabled: true, browSymmetry: 1.0)
        let symmetricField = EyebrowReshapeEngine.generateWarpField(
            faces: [symmetricFace(roll: 25)], settings: settings, imageSize: imageSize)
        XCTAssertLessThan(symmetricField.maximumMagnitude, 1e-6,
                          "a symmetric brow pair on a rolled head must not be levelled")

        let asymmetricField = EyebrowReshapeEngine.generateWarpField(
            faces: [symmetricFace(roll: 25, shiftRightBrowUp: 0.02)], settings: settings, imageSize: imageSize)
        XCTAssertGreaterThan(asymmetricField.maximumMagnitude, 1e-4,
                             "a real brow height difference must still be corrected")
    }

    func testMultiFaceBrowWarpProtectsBackgroundAndPreservesEveryFace() throws {
        let imageSize = CGSize(width: 400, height: 400)
        let settings = EyebrowReshapeSettings(enabled: true, browTailLift: 0.50)

        func face(offsetX: Double, offsetY: Double, width: Double) -> FaceLandmarkSet {
            FaceLandmarkSet(
                boundingBox: CGRect(x: offsetX, y: offsetY, width: width, height: width * 0.9),
                leftEye: [CGPoint(x: offsetX + width * 0.35, y: offsetY + width * 0.55)],
                rightEye: [CGPoint(x: offsetX + width * 0.65, y: offsetY + width * 0.55)],
                // Three points per brow: FaceLandmarkSet.hasUsableGeometry needs a
                // polygon with at least three finite points before EyebrowGeometry
                // will build, so a bare head/tail pair yields no geometry at all.
                leftEyebrow: [CGPoint(x: offsetX + width * 0.20, y: offsetY + width * 0.72),
                              CGPoint(x: offsetX + width * 0.31, y: offsetY + width * 0.75),
                              CGPoint(x: offsetX + width * 0.42, y: offsetY + width * 0.74)],
                rightEyebrow: [CGPoint(x: offsetX + width * 0.58, y: offsetY + width * 0.74),
                               CGPoint(x: offsetX + width * 0.69, y: offsetY + width * 0.75),
                               CGPoint(x: offsetX + width * 0.80, y: offsetY + width * 0.72)]
            )
        }

        let faceA = face(offsetX: 0.02, offsetY: 0.02, width: 0.30)
        let faceB = face(offsetX: 0.66, offsetY: 0.62, width: 0.32)
        let field = EyebrowReshapeEngine.generateWarpField(
            faces: [faceA, faceB], settings: settings, imageSize: imageSize)

        let geometryA = try XCTUnwrap(EyebrowGeometry(face: faceA, imageSize: imageSize))
        let geometryB = try XCTUnwrap(EyebrowGeometry(face: faceB, imageSize: imageSize))
        XCTAssertGreaterThan(vectorLength(field.displacement(at: geometryA.leftTail)), 1e-4,
                             "the first face must keep its warp")
        XCTAssertGreaterThan(vectorLength(field.displacement(at: geometryB.rightTail)), 1e-4,
                             "the second face must warp too")

        for background in [CGPoint(x: 0.50, y: 0.50),
                           CGPoint(x: 0.50, y: 0.10),
                           CGPoint(x: 0.10, y: 0.90)] {
            XCTAssertLessThan(vectorLength(field.displacement(at: background)), 1e-6,
                              "background at \(background) must stay untouched")
        }
    }
}
