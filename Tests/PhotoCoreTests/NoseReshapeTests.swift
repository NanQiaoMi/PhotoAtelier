import XCTest
import CoreImage
import CoreGraphics
@testable import PhotoCore

final class NoseReshapeTests: XCTestCase {

    // MARK: - Helpers

    private func makeTestFaceImage() -> (image: CIImage, face: FaceLandmarkSet) {
        let size = CGSize(width: 400, height: 400)
        let base = CIImage(color: CIColor(red: 0.85, green: 0.72, blue: 0.62, alpha: 1.0))
            .cropped(to: CGRect(origin: .zero, size: size))

        let nose: [CGPoint] = [
            CGPoint(x: 0.50, y: 0.58), // radix (top)
            CGPoint(x: 0.50, y: 0.52), // mid bridge
            CGPoint(x: 0.50, y: 0.46), // tip
            CGPoint(x: 0.44, y: 0.44), // left alar
            CGPoint(x: 0.56, y: 0.44), // right alar
            CGPoint(x: 0.50, y: 0.42)  // subnasale (bottom)
        ]

        let face = FaceLandmarkSet(
            boundingBox: CGRect(x: 0.20, y: 0.20, width: 0.60, height: 0.60),
            confidence: 0.98,
            faceContour: [
                CGPoint(x: 0.25, y: 0.75),
                CGPoint(x: 0.26, y: 0.30),
                CGPoint(x: 0.50, y: 0.20),
                CGPoint(x: 0.74, y: 0.30),
                CGPoint(x: 0.75, y: 0.75)
            ],
            leftEye: [CGPoint(x: 0.35, y: 0.60)],
            rightEye: [CGPoint(x: 0.65, y: 0.60)],
            nose: nose
        )

        return (base, face)
    }

    // MARK: - 1. Neutral Settings & Defaults

    func testNeutralSettingsSkipWarp() {
        let (image, face) = makeTestFaceImage()
        let settings = NoseReshapeSettings()
        XCTAssertTrue(settings.isNeutral)

        let result = NoseReshapeEngine.apply(to: image, faces: [face], settings: settings)
        XCTAssertFalse(result.report.applied)
        XCTAssertEqual(result.report.faceCount, 0)
        XCTAssertEqual(result.image.extent, image.extent)
    }

    // MARK: - 2. Narrow Nose Wing Warp

    func testNarrowNoseWingWarp() {
        let (image, face) = makeTestFaceImage()

        // Narrowing wings (positive value)
        let settingsNarrow = NoseReshapeSettings(enabled: true, narrowNoseWing: 0.40)
        let resNarrow = NoseReshapeEngine.apply(to: image, faces: [face], settings: settingsNarrow)
        XCTAssertTrue(resNarrow.report.applied)
        XCTAssertEqual(resNarrow.report.faceCount, 1)
        XCTAssertEqual(resNarrow.image.extent, image.extent)

        // Widening wings (negative value)
        let settingsWiden = NoseReshapeSettings(enabled: true, narrowNoseWing: -0.30)
        let resWiden = NoseReshapeEngine.apply(to: image, faces: [face], settings: settingsWiden)
        XCTAssertTrue(resWiden.report.applied)
        XCTAssertEqual(resWiden.report.faceCount, 1)
        XCTAssertEqual(resWiden.image.extent, image.extent)
    }

    // MARK: - 3. Nose Tip Size Reshaping

    func testNoseTipSizeShrinkAndEnlarge() {
        let (image, face) = makeTestFaceImage()

        // Shrinking bulbous tip (negative value)
        let settingsShrink = NoseReshapeSettings(enabled: true, noseTipSize: -0.40)
        let resShrink = NoseReshapeEngine.apply(to: image, faces: [face], settings: settingsShrink)
        XCTAssertTrue(resShrink.report.applied)
        XCTAssertEqual(resShrink.report.faceCount, 1)
        XCTAssertEqual(resShrink.image.extent, image.extent)

        // Enlarging tip (positive value)
        let settingsEnlarge = NoseReshapeSettings(enabled: true, noseTipSize: 0.35)
        let resEnlarge = NoseReshapeEngine.apply(to: image, faces: [face], settings: settingsEnlarge)
        XCTAssertTrue(resEnlarge.report.applied)
        XCTAssertEqual(resEnlarge.report.faceCount, 1)
        XCTAssertEqual(resEnlarge.image.extent, image.extent)
    }

    // MARK: - 4. Nose Bridge Width

    func testNoseBridgeWidthWarp() {
        let (image, face) = makeTestFaceImage()

        // Sculpting / narrowing bridge (negative value)
        let settingsNarrow = NoseReshapeSettings(enabled: true, noseBridgeWidth: -0.45)
        let resNarrow = NoseReshapeEngine.apply(to: image, faces: [face], settings: settingsNarrow)
        XCTAssertTrue(resNarrow.report.applied)
        XCTAssertEqual(resNarrow.report.faceCount, 1)

        // Broadening bridge (positive value)
        let settingsWide = NoseReshapeSettings(enabled: true, noseBridgeWidth: 0.40)
        let resWide = NoseReshapeEngine.apply(to: image, faces: [face], settings: settingsWide)
        XCTAssertTrue(resWide.report.applied)
        XCTAssertEqual(resWide.report.faceCount, 1)
    }

    // MARK: - 5. Nose Pitch Angle (Upturned / Hawk Correction)

    func testNosePitchAngleUpturnedAndDrooping() {
        let (image, face) = makeTestFaceImage()

        // Hawk nose correction (negative value: lifts tip)
        let settingsHawk = NoseReshapeSettings(enabled: true, nosePitchAngle: -0.40)
        let resHawk = NoseReshapeEngine.apply(to: image, faces: [face], settings: settingsHawk)
        XCTAssertTrue(resHawk.report.applied)
        XCTAssertEqual(resHawk.report.faceCount, 1)

        // Snub / upturned nose correction (positive value: lowers tip)
        let settingsSnub = NoseReshapeSettings(enabled: true, nosePitchAngle: 0.40)
        let resSnub = NoseReshapeEngine.apply(to: image, faces: [face], settings: settingsSnub)
        XCTAssertTrue(resSnub.report.applied)
        XCTAssertEqual(resSnub.report.faceCount, 1)
    }

    // MARK: - 6. Dorsal Hump Smoothing

    func testHumpSmoothingWarp() {
        let (image, face) = makeTestFaceImage()

        let settingsHump = NoseReshapeSettings(enabled: true, humpSmoothing: 0.70)
        let resHump = NoseReshapeEngine.apply(to: image, faces: [face], settings: settingsHump)
        XCTAssertTrue(resHump.report.applied)
        XCTAssertEqual(resHump.report.faceCount, 1)
        XCTAssertEqual(resHump.image.extent, image.extent)
    }

    // MARK: - 7. Nose Length Modulation & Mid-Face Balancing

    func testNoseLengthModulation() {
        let (image, face) = makeTestFaceImage()

        // Shortening nose for youthful mid-face balance (negative value)
        let settingsShort = NoseReshapeSettings(enabled: true, noseLength: -0.35)
        let resShort = NoseReshapeEngine.apply(to: image, faces: [face], settings: settingsShort)
        XCTAssertTrue(resShort.report.applied)
        XCTAssertEqual(resShort.report.faceCount, 1)

        // Lengthening nose (positive value)
        let settingsLong = NoseReshapeSettings(enabled: true, noseLength: 0.35)
        let resLong = NoseReshapeEngine.apply(to: image, faces: [face], settings: settingsLong)
        XCTAssertTrue(resLong.report.applied)
        XCTAssertEqual(resLong.report.faceCount, 1)
    }

    // MARK: - 8. 3D Contour Highlight & Micro-Shading

    func test3DContourHighlightAndShading() {
        let (image, face) = makeTestFaceImage()

        let settings3D = NoseReshapeSettings(enabled: true, nose3DContour: 0.80)
        let res3D = NoseReshapeEngine.apply(to: image, faces: [face], settings: settings3D)
        XCTAssertTrue(res3D.report.applied)
        XCTAssertEqual(res3D.report.faceCount, 1)
        XCTAssertEqual(res3D.image.extent, image.extent)

        // Guide mask generation directly
        let mask = NoseReshapeEngine.makeNose3DGuideMask(faces: [face], extent: image.extent)
        XCTAssertEqual(mask.extent, image.extent)
    }

    // MARK: - 9. Multi-Person Demographic Profile Override

    func testSinglePersonAndMultiPersonProfileOverride() {
        let (image, face) = makeTestFaceImage()
        let settings = NoseReshapeSettings(enabled: true, narrowNoseWing: 0.50, nose3DContour: 0.60)

        let perPersonResult = NoseReshapeEngine.applyPerPerson(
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

    // MARK: - 10. Recipe Version 29 Gate

    func testRecipeVersion29Gate() throws {
        var recipe = Recipe()
        recipe.adjustments.noseReshape = NoseReshapeSettings(enabled: true, narrowNoseWing: 0.30)

        // Version 28 should fail loudly (cannot silently downgrade)
        recipe.version = 28
        XCTAssertThrowsError(try recipe.validateVersion())

        // Version 29 must pass
        recipe.version = 29
        XCTAssertNoThrow(try recipe.validateVersion())

        // Future version 34 should fail
        recipe.version = 34
        XCTAssertThrowsError(try recipe.validateVersion(), "Version 34 is future unsupported")

        // PhotoEngine requiredRecipeVersion check
        let requiredVersion = PhotoEngine.requiredRecipeVersion(adjustments: recipe.adjustments, automatic: nil)
        XCTAssertEqual(requiredVersion, 29)
    }

    // MARK: - 11. Multi-Person NoseReshape Override Requires Version 29

    func testMultiPersonNoseReshapeOverrideRequiresVersion29() throws {
        var recipe = Recipe()
        var multi = MultiPersonSettings(enabled: true)
        let profile = PersonPortraitProfile(
            faceIndex: 0,
            role: .femaleAdult,
            enabled: true,
            noseReshapeOverride: NoseReshapeSettings(enabled: true, noseTipSize: -0.30)
        )
        multi.individualProfiles = [profile]
        recipe.adjustments.multiPerson = multi

        // Version 28 should fail
        recipe.version = 28
        XCTAssertThrowsError(try recipe.validateVersion())

        // Version 29 must succeed
        recipe.version = 29
        XCTAssertNoThrow(try recipe.validateVersion())

        let reqV = PhotoEngine.requiredRecipeVersion(adjustments: recipe.adjustments, automatic: nil)
        XCTAssertEqual(reqV, 29)
    }

    // MARK: - 12. Selective Sync

    func testSelectiveSyncNoseReshape() {
        var source = AdjustmentSettings()
        source.noseReshape = NoseReshapeSettings(
            enabled: true,
            narrowNoseWing: 0.45,
            noseTipSize: -0.30,
            nose3DContour: 0.50
        )

        let target = AdjustmentSettings()

        // Sync with noseReshape enabled
        var syncOptions = AdjustmentSyncOptions.none
        syncOptions.noseReshape = true
        var targetLUT = ""
        let merged = AdjustmentSyncEngine.merge(
            source: source,
            into: target,
            options: syncOptions,
            sourceLUT: "",
            targetLUT: &targetLUT
        )
        XCTAssertNotNil(merged.noseReshape)
        XCTAssertEqual(merged.noseReshape?.narrowNoseWing, 0.45)
        XCTAssertEqual(merged.noseReshape?.noseTipSize, -0.30)
        XCTAssertEqual(merged.noseReshape?.nose3DContour, 0.50)

        // Sync with noseReshape disabled
        syncOptions.noseReshape = false
        let mergedDisabled = AdjustmentSyncEngine.merge(
            source: source,
            into: target,
            options: syncOptions,
            sourceLUT: "",
            targetLUT: &targetLUT
        )
        XCTAssertNil(mergedDisabled.noseReshape)
    }

    // MARK: - 13. Parameter Validation

    func testValidationRanges() {
        var invalid = NoseReshapeSettings(enabled: true)
        invalid.narrowNoseWing = 0.8
        XCTAssertThrowsError(try invalid.validated())

        invalid = NoseReshapeSettings(enabled: true)
        invalid.narrowNoseWing = -0.9
        XCTAssertThrowsError(try invalid.validated())

        invalid = NoseReshapeSettings(enabled: true)
        invalid.noseTipSize = 0.6
        XCTAssertThrowsError(try invalid.validated())

        invalid = NoseReshapeSettings(enabled: true)
        invalid.noseBridgeWidth = -0.7
        XCTAssertThrowsError(try invalid.validated())

        invalid = NoseReshapeSettings(enabled: true)
        invalid.nosePitchAngle = 0.9
        XCTAssertThrowsError(try invalid.validated())

        invalid = NoseReshapeSettings(enabled: true)
        invalid.humpSmoothing = 1.5
        XCTAssertThrowsError(try invalid.validated())

        invalid = NoseReshapeSettings(enabled: true)
        invalid.humpSmoothing = -0.2
        XCTAssertThrowsError(try invalid.validated())

        invalid = NoseReshapeSettings(enabled: true)
        invalid.noseLength = 0.7
        XCTAssertThrowsError(try invalid.validated())

        invalid = NoseReshapeSettings(enabled: true)
        invalid.nose3DContour = 1.2
        XCTAssertThrowsError(try invalid.validated())

        let valid = NoseReshapeSettings(
            enabled: true,
            narrowNoseWing: 0.35,
            noseTipSize: -0.25,
            noseBridgeWidth: -0.20,
            nosePitchAngle: 0.15,
            humpSmoothing: 0.50,
            noseLength: -0.10,
            nose3DContour: 0.65
        )
        XCTAssertNoThrow(try valid.validated())
    }

    // MARK: - 14. Edge Case: Empty Nose Landmarks Handled Gracefully

    func testEmptyNoseLandmarksHandledGracefully() {
        let (image, _) = makeTestFaceImage()
        let emptyFace = FaceLandmarkSet(
            boundingBox: CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6),
            confidence: 0.9,
            faceContour: [],
            leftEye: [],
            rightEye: [],
            nose: []
        )
        let settings = NoseReshapeSettings(enabled: true, narrowNoseWing: 0.30)
        let result = NoseReshapeEngine.apply(to: image, faces: [emptyFace], settings: settings)
        XCTAssertFalse(result.report.applied)
        XCTAssertEqual(result.report.faceCount, 0)
    }

    // MARK: - R9 Light-Response: 15. Guide shadows follow the photo's light

    func testGuideShadowFollowsPhotoLightDirection() {
        let (_, face) = makeTestFaceImage()
        let extent = CGRect(x: 0, y: 0, width: 400, height: 400)
        let leftHalf = CGRect(x: 0, y: 0, width: 200, height: 400)
        let rightHalf = CGRect(x: 200, y: 0, width: 200, height: 400)

        let litFromLeft = NoseReshapeEngine.makeNose3DGuideMask(
            faces: [face], extent: extent, lightX: -1)
        let litFromRight = NoseReshapeEngine.makeNose3DGuideMask(
            faces: [face], extent: extent, lightX: 1)

        // Light from the left: the left sidewall shadow must be weaker than
        // when the same nose is lit from the right, and vice versa.
        XCTAssertLessThan(greenSum(litFromLeft, in: leftHalf),
                          greenSum(litFromRight, in: leftHalf),
                          "左光时鼻左侧影应更弱")
        XCTAssertGreaterThan(greenSum(litFromLeft, in: rightHalf),
                             greenSum(litFromRight, in: rightHalf),
                             "左光时鼻右侧影应更强")
    }

    // MARK: - 16. Guided HDR highlight keeps its headroom

    func testContourDoesNotClipGuidedHDRHighlight() {
        let (_, face) = makeTestFaceImage()
        let hdrImage = makeHDRImage(value: 1.45)
        let settings = NoseReshapeSettings(enabled: true, nose3DContour: 0.80)
        let result = NoseReshapeEngine.apply(to: hdrImage, faces: [face], settings: settings)
        XCTAssertTrue(result.report.applied)

        let before = renderHDRPixel(hdrImage, at: CGPoint(x: 200, y: 200))
        let inside = renderHDRPixel(result.image, at: CGPoint(x: 200, y: 200))
        XCTAssertEqual(before.r, 1.45, accuracy: 1e-4, "HDR 夹具应保留 > 1.0 的值")
        XCTAssertGreaterThan(inside.r, before.r, "引导区内的鼻梁提亮应生效")
        XCTAssertGreaterThan(inside.r, 1.40, "引导区内的 HDR 高光不应被压回 1.0")

        let outside = renderHDRPixel(result.image, at: CGPoint(x: 12, y: 12))
        XCTAssertEqual(outside.r, 1.45, accuracy: 1e-4, "引导区外必须逐位不变")
    }

    // MARK: - 17. Zero contour weight leaves pixels unchanged

    func testZeroContourLeavesImageUnchanged() {
        let (image, face) = makeTestFaceImage()
        let settings = NoseReshapeSettings(enabled: true, nose3DContour: 0)
        XCTAssertTrue(settings.isNeutral)

        let result = NoseReshapeEngine.apply(to: image, faces: [face], settings: settings)
        XCTAssertFalse(result.report.applied)
        XCTAssertEqual(renderedBytes(result.image), renderedBytes(image))
    }

    // MARK: - 18. Underexposed faces still get a natural response

    func testUnderexposedFaceStillGetsNaturalContourResponse() {
        let (litImage, face) = makeLitFaceImage()
        let under = dimmed(litImage, by: 0.25)
        let lightSample = FacialLightResponse.sample(for: face, in: under)
        XCTAssertLessThan(lightSample.lightX, -0.3, "欠曝照片仍应判出左侧来光")

        let settings = NoseReshapeSettings(enabled: true, nose3DContour: 0.80)
        let result = NoseReshapeEngine.apply(to: under, faces: [face], settings: settings)
        XCTAssertTrue(result.report.applied)

        let bridgeBefore = renderPixel(under, at: CGPoint(x: 200, y: 200))
        let bridgeAfter = renderPixel(result.image, at: CGPoint(x: 200, y: 200))
        XCTAssertGreaterThan(bridgeAfter.r, bridgeBefore.r, "欠曝下鼻梁高光仍应生效")

        let shadowBefore = renderPixel(under, at: CGPoint(x: 215, y: 200))
        let shadowAfter = renderPixel(result.image, at: CGPoint(x: 215, y: 200))
        XCTAssertLessThan(shadowAfter.r, shadowBefore.r, "欠曝下背光侧影仍应加深")
    }

    // MARK: - 19. Report honesty when nose landmarks are missing

    func testMissingNoseLandmarksReportsNotApplied() {
        let image = CIImage(color: CIColor(red: 0.85, green: 0.72, blue: 0.62))
            .cropped(to: CGRect(x: 0, y: 0, width: 400, height: 400))
        let faceWithoutNose = FaceLandmarkSet(
            boundingBox: CGRect(x: 0.20, y: 0.20, width: 0.60, height: 0.60),
            confidence: 0.95,
            faceContour: [
                CGPoint(x: 0.25, y: 0.75),
                CGPoint(x: 0.50, y: 0.20),
                CGPoint(x: 0.75, y: 0.75)
            ]
        )
        let settings = NoseReshapeSettings(enabled: true, nose3DContour: 0.80)

        let result = NoseReshapeEngine.apply(to: image, faces: [faceWithoutNose], settings: settings)
        XCTAssertFalse(result.report.applied)
        XCTAssertEqual(result.report.faceCount, 0)
        XCTAssertNotNil(result.report.note)

        let perPerson = NoseReshapeEngine.applyPerPerson(
            to: image, face: faceWithoutNose, faceIndex: 0, settings: settings)
        XCTAssertFalse(perPerson.report.applied)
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

    private func greenSum(_ image: CIImage, in rect: CGRect) -> Int {
        let width = Int(rect.width), height = Int(rect.height)
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        Self.sharedContext.render(image, toBitmap: &buffer, rowBytes: width * 4,
                                  bounds: rect, format: .RGBA8, colorSpace: nil)
        var sum = 0
        for index in stride(from: 0, to: buffer.count, by: 4) {
            sum += Int(buffer[index + 1])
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
}
