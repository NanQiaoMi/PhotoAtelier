import XCTest
import CoreImage
import CoreGraphics
@testable import PhotoCore

final class FacialContourTests: XCTestCase {

    // MARK: - Helpers

    private func makeTestFaceImage() -> (image: CIImage, face: FaceLandmarkSet) {
        let size = CGSize(width: 400, height: 400)
        let base = CIImage(color: CIColor(red: 0.85, green: 0.72, blue: 0.62, alpha: 1.0))
            .cropped(to: CGRect(origin: .zero, size: size))

        let contour: [CGPoint] = [
            CGPoint(x: 0.30, y: 0.72), // left temple
            CGPoint(x: 0.25, y: 0.52), // left zygoma peak
            CGPoint(x: 0.32, y: 0.38), // left cheek fossa / buccal hollow
            CGPoint(x: 0.38, y: 0.28), // left jawline
            CGPoint(x: 0.50, y: 0.22), // chin tip
            CGPoint(x: 0.62, y: 0.28), // right jawline
            CGPoint(x: 0.68, y: 0.38), // right cheek fossa / buccal hollow
            CGPoint(x: 0.75, y: 0.52), // right zygoma peak
            CGPoint(x: 0.70, y: 0.72)  // right temple
        ]

        let face = FaceLandmarkSet(
            boundingBox: CGRect(x: 0.20, y: 0.20, width: 0.60, height: 0.60),
            confidence: 0.98,
            faceContour: contour,
            leftEye: [CGPoint(x: 0.38, y: 0.62)],
            rightEye: [CGPoint(x: 0.62, y: 0.62)],
            nose: [CGPoint(x: 0.50, y: 0.48)]
        )

        return (base, face)
    }

    // MARK: - 1. Neutral Settings & Defaults

    func testNeutralSettingsSkipWarp() {
        let (image, face) = makeTestFaceImage()
        let settings = FacialContourSettings()
        XCTAssertTrue(settings.isNeutral)

        let result = FacialContourEngine.apply(to: image, faces: [face], settings: settings)
        XCTAssertFalse(result.report.applied)
        XCTAssertEqual(result.report.faceCount, 0)
        XCTAssertEqual(result.image.extent, image.extent)
    }

    // MARK: - 2. Temple Plumping

    func testTemplePlumpWarp() {
        let (image, face) = makeTestFaceImage()

        let settings = FacialContourSettings(enabled: true, templePlump: 0.65)
        let result = FacialContourEngine.apply(to: image, faces: [face], settings: settings)
        XCTAssertTrue(result.report.applied)
        XCTAssertEqual(result.report.faceCount, 1)
        XCTAssertEqual(result.image.extent, image.extent)
    }

    // MARK: - 3. Cheekbone & Zygoma Narrowing

    func testCheekboneNarrowWarp() {
        let (image, face) = makeTestFaceImage()

        let settings = FacialContourSettings(enabled: true, cheekboneNarrow: 0.70)
        let result = FacialContourEngine.apply(to: image, faces: [face], settings: settings)
        XCTAssertTrue(result.report.applied)
        XCTAssertEqual(result.report.faceCount, 1)
        XCTAssertEqual(result.image.extent, image.extent)
    }

    // MARK: - 4. Buccal Hollow & Cheek Plumping

    func testCheekPlumpWarp() {
        let (image, face) = makeTestFaceImage()

        let settings = FacialContourSettings(enabled: true, cheekPlump: 0.60)
        let result = FacialContourEngine.apply(to: image, faces: [face], settings: settings)
        XCTAssertTrue(result.report.applied)
        XCTAssertEqual(result.report.faceCount, 1)
        XCTAssertEqual(result.image.extent, image.extent)
    }

    // MARK: - 5. Contour Curvature Smoothness

    func testContourSmoothnessWarp() {
        let (image, face) = makeTestFaceImage()

        let settings = FacialContourSettings(enabled: true, contourSmoothness: 0.80)
        let result = FacialContourEngine.apply(to: image, faces: [face], settings: settings)
        XCTAssertTrue(result.report.applied)
        XCTAssertEqual(result.report.faceCount, 1)
        XCTAssertEqual(result.image.extent, image.extent)
    }

    // MARK: - 6. Apple Cheek Vertical Lift

    func testAppleCheekLiftWarp() {
        let (image, face) = makeTestFaceImage()

        // Positive lift: lifts and perks up apple cheeks
        let settingsLift = FacialContourSettings(enabled: true, appleCheekLift: 0.40)
        let resLift = FacialContourEngine.apply(to: image, faces: [face], settings: settingsLift)
        XCTAssertTrue(resLift.report.applied)
        XCTAssertEqual(resLift.report.faceCount, 1)
        XCTAssertEqual(resLift.image.extent, image.extent)

        // Negative lift: relaxes apple cheeks
        let settingsRelax = FacialContourSettings(enabled: true, appleCheekLift: -0.30)
        let resRelax = FacialContourEngine.apply(to: image, faces: [face], settings: settingsRelax)
        XCTAssertTrue(resRelax.report.applied)
        XCTAssertEqual(resRelax.report.faceCount, 1)
        XCTAssertEqual(resRelax.image.extent, image.extent)
    }

    // MARK: - 7. 3D Facial Contour Highlight & Micro-Shading

    func test3DContourHighlightAndShading() {
        let (image, face) = makeTestFaceImage()

        let settings3D = FacialContourSettings(enabled: true, contour3DShading: 0.75)
        let res3D = FacialContourEngine.apply(to: image, faces: [face], settings: settings3D)
        XCTAssertTrue(res3D.report.applied)
        XCTAssertEqual(res3D.report.faceCount, 1)
        XCTAssertEqual(res3D.image.extent, image.extent)

        // Direct guide mask generation
        let guide = FacialContourEngine.makeContour3DGuideMask(faces: [face], extent: image.extent)
        XCTAssertEqual(guide.extent, image.extent)
    }

    // MARK: - 8. Multi-Person Demographic Profile Override

    func testSinglePersonAndMultiPersonProfileOverride() {
        let (image, face) = makeTestFaceImage()
        let settings = FacialContourSettings(
            enabled: true,
            templePlump: 0.50,
            cheekboneNarrow: 0.40,
            cheekPlump: 0.30,
            contourSmoothness: 0.60
        )

        let perPersonResult = FacialContourEngine.applyPerPerson(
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

    // MARK: - 9. Recipe Version 31 Gate

    func testRecipeVersion31Gate() throws {
        var recipe = Recipe()
        recipe.adjustments.facialContour = FacialContourSettings(enabled: true, templePlump: 0.40)

        // Version 30 should fail loudly (cannot silently downgrade)
        recipe.version = 30
        XCTAssertThrowsError(try recipe.validateVersion())

        // Version 31 must pass
        recipe.version = 31
        XCTAssertNoThrow(try recipe.validateVersion())

        // Future version 34 should fail
        recipe.version = 34
        XCTAssertThrowsError(try recipe.validateVersion(), "Version 34 is future unsupported")

        // PhotoEngine requiredRecipeVersion check
        let requiredVersion = PhotoEngine.requiredRecipeVersion(adjustments: recipe.adjustments, automatic: nil)
        XCTAssertEqual(requiredVersion, 31)
    }

    // MARK: - 10. Multi-Person FacialContour Override Requires Version 31

    func testMultiPersonFacialContourOverrideRequiresVersion31() throws {
        var recipe = Recipe()
        var multi = MultiPersonSettings(enabled: true)
        let profile = PersonPortraitProfile(
            faceIndex: 0,
            role: .femaleAdult,
            enabled: true,
            facialContourOverride: FacialContourSettings(enabled: true, cheekboneNarrow: 0.45)
        )
        multi.individualProfiles = [profile]
        recipe.adjustments.multiPerson = multi

        // Version 30 should fail
        recipe.version = 30
        XCTAssertThrowsError(try recipe.validateVersion())

        // Version 31 must succeed
        recipe.version = 31
        XCTAssertNoThrow(try recipe.validateVersion())

        let reqV = PhotoEngine.requiredRecipeVersion(adjustments: recipe.adjustments, automatic: nil)
        XCTAssertEqual(reqV, 31)
    }

    // MARK: - 11. Selective Sync

    func testSelectiveSyncFacialContour() {
        var source = AdjustmentSettings()
        source.facialContour = FacialContourSettings(
            enabled: true,
            templePlump: 0.45,
            cheekboneNarrow: 0.35,
            cheekPlump: 0.50,
            contourSmoothness: 0.60,
            appleCheekLift: 0.25,
            contour3DShading: 0.40
        )

        let target = AdjustmentSettings()

        // Sync with facialContour enabled
        var syncOptions = AdjustmentSyncOptions.none
        syncOptions.facialContour = true
        var targetLUT = ""
        let merged = AdjustmentSyncEngine.merge(
            source: source,
            into: target,
            options: syncOptions,
            sourceLUT: "",
            targetLUT: &targetLUT
        )
        XCTAssertNotNil(merged.facialContour)
        XCTAssertEqual(merged.facialContour?.templePlump, 0.45)
        XCTAssertEqual(merged.facialContour?.cheekboneNarrow, 0.35)
        XCTAssertEqual(merged.facialContour?.cheekPlump, 0.50)
        XCTAssertEqual(merged.facialContour?.contourSmoothness, 0.60)
        XCTAssertEqual(merged.facialContour?.appleCheekLift, 0.25)
        XCTAssertEqual(merged.facialContour?.contour3DShading, 0.40)

        // Sync with facialContour disabled
        syncOptions.facialContour = false
        let mergedDisabled = AdjustmentSyncEngine.merge(
            source: source,
            into: target,
            options: syncOptions,
            sourceLUT: "",
            targetLUT: &targetLUT
        )
        XCTAssertNil(mergedDisabled.facialContour)
    }

    // MARK: - 12. Parameter Validation

    func testValidationRanges() {
        var invalid = FacialContourSettings(enabled: true)
        invalid.templePlump = 1.4
        XCTAssertThrowsError(try invalid.validated())

        invalid = FacialContourSettings(enabled: true)
        invalid.templePlump = -0.2
        XCTAssertThrowsError(try invalid.validated())

        invalid = FacialContourSettings(enabled: true)
        invalid.cheekboneNarrow = 1.5
        XCTAssertThrowsError(try invalid.validated())

        invalid = FacialContourSettings(enabled: true)
        invalid.cheekPlump = -0.1
        XCTAssertThrowsError(try invalid.validated())

        invalid = FacialContourSettings(enabled: true)
        invalid.contourSmoothness = 1.2
        XCTAssertThrowsError(try invalid.validated())

        invalid = FacialContourSettings(enabled: true)
        invalid.appleCheekLift = 0.8
        XCTAssertThrowsError(try invalid.validated())

        invalid = FacialContourSettings(enabled: true)
        invalid.appleCheekLift = -0.9
        XCTAssertThrowsError(try invalid.validated())

        invalid = FacialContourSettings(enabled: true)
        invalid.contour3DShading = 1.5
        XCTAssertThrowsError(try invalid.validated())

        let valid = FacialContourSettings(
            enabled: true,
            templePlump: 0.50,
            cheekboneNarrow: 0.40,
            cheekPlump: 0.30,
            contourSmoothness: 0.60,
            appleCheekLift: 0.20,
            contour3DShading: 0.35
        )
        XCTAssertNoThrow(try valid.validated())
    }

    // MARK: - 13. Edge Case: Sparse or Empty Face Contour Handled Gracefully

    func testSparseContourHandledGracefully() {
        let (image, _) = makeTestFaceImage()
        let emptyFace = FaceLandmarkSet(
            boundingBox: CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6),
            confidence: 0.9,
            faceContour: [], // Empty contour
            leftEye: [],
            rightEye: [],
            nose: []
        )
        let settings = FacialContourSettings(enabled: true, cheekboneNarrow: 0.40)
        let result = FacialContourEngine.apply(to: image, faces: [emptyFace], settings: settings)
        XCTAssertFalse(result.report.applied)
        XCTAssertEqual(result.report.faceCount, 0)
        XCTAssertEqual(result.image.extent, image.extent)

        // Minimal 3-point contour
        let minimalContourFace = FaceLandmarkSet(
            boundingBox: CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6),
            confidence: 0.9,
            faceContour: [
                CGPoint(x: 0.30, y: 0.70),
                CGPoint(x: 0.25, y: 0.50),
                CGPoint(x: 0.50, y: 0.20)
            ],
            leftEye: [CGPoint(x: 0.35, y: 0.60), CGPoint(x: 0.36, y: 0.61), CGPoint(x: 0.37, y: 0.60)],
            rightEye: [CGPoint(x: 0.65, y: 0.60), CGPoint(x: 0.66, y: 0.61), CGPoint(x: 0.67, y: 0.60)],
            nose: []
        )
        let resMinimal = FacialContourEngine.apply(to: image, faces: [minimalContourFace], settings: settings)
        XCTAssertTrue(resMinimal.report.applied)
        XCTAssertEqual(resMinimal.report.faceCount, 1)
    }

    // MARK: - R9 Light-Response: 14. Guide highlight & shadow follow the photo's light

    func testGuideHighlightAndShadowFollowPhotoLightDirection() {
        let (_, face) = makeTestFaceImage()
        let extent = CGRect(x: 0, y: 0, width: 400, height: 400)
        let leftHalf = CGRect(x: 0, y: 0, width: 200, height: 400)
        let rightHalf = CGRect(x: 200, y: 0, width: 200, height: 400)

        let litFromLeft = FacialContourEngine.makeContour3DGuideMask(
            faces: [face], extent: extent, lightX: -1)
        let litFromRight = FacialContourEngine.makeContour3DGuideMask(
            faces: [face], extent: extent, lightX: 1)

        // The apple-cheek highlight belongs on the lit side.
        XCTAssertGreaterThan(channelSum(litFromLeft, in: leftHalf, channel: 0),
                             channelSum(litFromLeft, in: rightHalf, channel: 0),
                             "左光时苹果肌高光应偏左")
        XCTAssertGreaterThan(channelSum(litFromRight, in: rightHalf, channel: 0),
                             channelSum(litFromRight, in: leftHalf, channel: 0),
                             "右光时苹果肌高光应偏右")

        // The lateral contour shadow belongs on the side away from the light.
        XCTAssertGreaterThan(channelSum(litFromLeft, in: rightHalf, channel: 1),
                             channelSum(litFromRight, in: rightHalf, channel: 1),
                             "左光时右侧颧弓阴影应更强")
        XCTAssertGreaterThan(channelSum(litFromRight, in: leftHalf, channel: 1),
                             channelSum(litFromLeft, in: leftHalf, channel: 1),
                             "右光时左侧颧弓阴影应更强")
    }

    // MARK: - 15. Guided HDR highlight keeps its headroom

    func testContourDoesNotClipGuidedHDRHighlight() {
        let (_, face) = makeTestFaceImage()
        let hdrImage = makeHDRImage(value: 1.45)
        let settings = FacialContourSettings(enabled: true, contour3DShading: 0.80)
        let result = FacialContourEngine.apply(to: hdrImage, faces: [face], settings: settings)
        XCTAssertTrue(result.report.applied)

        // Left apple cheek: (0.38, 0.542) in a 400x400 image.
        let point = CGPoint(x: 152, y: 217)
        let before = renderHDRPixel(hdrImage, at: point)
        let inside = renderHDRPixel(result.image, at: point)
        XCTAssertEqual(before.r, 1.45, accuracy: 1e-4, "HDR 夹具应保留 > 1.0 的值")
        XCTAssertGreaterThan(inside.r, before.r, "引导区内的苹果肌高光应生效")
        XCTAssertGreaterThan(inside.r, 1.40, "引导区内的 HDR 高光不应被压回 1.0")
        XCTAssertLessThan(inside.r, 1.60, "欠曝的高光余量下提升幅度应克制")

        let outside = renderHDRPixel(result.image, at: CGPoint(x: 12, y: 12))
        XCTAssertEqual(outside.r, 1.45, accuracy: 1e-4, "引导区外必须逐位不变")
    }

    // MARK: - 16. Zero contour weight leaves pixels unchanged

    func testZeroContourLeavesImageUnchanged() {
        let (image, face) = makeTestFaceImage()
        let settings = FacialContourSettings(enabled: true, contour3DShading: 0)
        XCTAssertTrue(settings.isNeutral)

        let result = FacialContourEngine.apply(to: image, faces: [face], settings: settings)
        XCTAssertFalse(result.report.applied)
        XCTAssertEqual(renderedBytes(result.image), renderedBytes(image))
    }

    // MARK: - 17. Underexposed faces still get a natural response

    func testUnderexposedFaceStillGetsNaturalContourResponse() {
        let (litImage, face) = makeLitFaceImage()
        let under = dimmed(litImage, by: 0.25)
        let lightSample = FacialLightResponse.sample(for: face, in: under)
        XCTAssertLessThan(lightSample.lightX, -0.3, "欠曝照片仍应判出左侧来光")

        let settings = FacialContourSettings(enabled: true, contour3DShading: 0.80)
        let result = FacialContourEngine.apply(to: under, faces: [face], settings: settings)
        XCTAssertTrue(result.report.applied)

        let appleBefore = renderPixel(under, at: CGPoint(x: 152, y: 217))
        let appleAfter = renderPixel(result.image, at: CGPoint(x: 152, y: 217))
        XCTAssertGreaterThan(appleAfter.r, appleBefore.r, "欠曝下受光侧苹果肌高光仍应生效")

        // Right zygoma sits mid-curve of the lateral shadow (0.72, 0.535).
        let shadowBefore = renderPixel(under, at: CGPoint(x: 288, y: 214))
        let shadowAfter = renderPixel(result.image, at: CGPoint(x: 288, y: 214))
        XCTAssertLessThan(shadowAfter.r, shadowBefore.r, "欠曝下背光侧颧弓阴影仍应加深")
    }

    // MARK: - 18. Report honesty when contour landmarks are missing

    func testMissingContourLandmarksReportsNotApplied() {
        let image = CIImage(color: CIColor(red: 0.85, green: 0.72, blue: 0.62))
            .cropped(to: CGRect(x: 0, y: 0, width: 400, height: 400))
        let faceWithoutContour = FaceLandmarkSet(
            boundingBox: CGRect(x: 0.20, y: 0.20, width: 0.60, height: 0.60),
            confidence: 0.95,
            faceContour: [],
            leftEye: [CGPoint(x: 0.38, y: 0.62)],
            rightEye: [CGPoint(x: 0.62, y: 0.62)]
        )
        let settings = FacialContourSettings(enabled: true, contour3DShading: 0.80)

        let result = FacialContourEngine.apply(to: image, faces: [faceWithoutContour], settings: settings)
        XCTAssertFalse(result.report.applied)
        XCTAssertEqual(result.report.faceCount, 0)
        XCTAssertNotNil(result.report.note)

        let perPerson = FacialContourEngine.applyPerPerson(
            to: image, face: faceWithoutContour, faceIndex: 0, settings: settings)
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
}
