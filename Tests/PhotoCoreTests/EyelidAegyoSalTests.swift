import XCTest
import CoreImage
import CoreGraphics
@testable import PhotoCore

final class EyelidAegyoSalTests: XCTestCase {

    private static let sharedContext = CIContext(options: [
        .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
        .outputColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
        .workingFormat: CIFormat.RGBAf,
        .cacheIntermediates: false
    ])
    private var context: CIContext { Self.sharedContext }

    // Helper: create a 512x512 synthetic test image
    private func makeTestImage() -> CIImage {
        let color = CIColor(red: 0.85, green: 0.72, blue: 0.65, alpha: 1.0)
        return CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: 512, height: 512))
    }

    // Helper: create mock landmark set with left and right eye geometry
    private func makeMockFace() -> FaceLandmarkSet {
        // Left eye centered around (180, 320), width ~60, height ~24
        let leftEye = (0..<8).map { i -> CGPoint in
            let angle = Double(i) / 8.0 * 2.0 * .pi
            return CGPoint(x: 180.0 + 30.0 * cos(angle), y: 320.0 + 12.0 * sin(angle))
        }
        // Right eye centered around (332, 320), width ~60, height ~24
        let rightEye = (0..<8).map { i -> CGPoint in
            let angle = Double(i) / 8.0 * 2.0 * .pi
            return CGPoint(x: 332.0 + 30.0 * cos(angle), y: 320.0 + 12.0 * sin(angle))
        }
        let leftPupil = CGPoint(x: 180.0, y: 320.0)
        let rightPupil = CGPoint(x: 332.0, y: 320.0)
        return FaceLandmarkSet(
            boundingBox: CGRect(x: 100, y: 150, width: 312, height: 312),
            leftEye: leftEye,
            rightEye: rightEye,
            leftPupil: leftPupil,
            rightPupil: rightPupil
        )
    }

    // MARK: - 1. Neutrality & Default Values

    func testNeutralityAndDefaults() {
        let def = EyelidAegyoSalSettings()
        XCTAssertFalse(def.enabled)
        XCTAssertEqual(def.eyelidStyle, .off)
        XCTAssertEqual(def.eyelidStrength, 0)
        XCTAssertEqual(def.eyelidHeight, 1.0)
        XCTAssertEqual(def.eyelidWidth, 0.5)
        XCTAssertEqual(def.tapeConceal, 0)
        XCTAssertEqual(def.aegyoSalLuminance, 0)
        XCTAssertEqual(def.aegyoSalShadow, 0)
        XCTAssertEqual(def.aegyoSalWidth, 1.0)
        XCTAssertTrue(def.isNeutral)

        // When enabled is false, setting non-zero values still remains neutral
        var disabledWithValues = def
        disabledWithValues.enabled = false
        disabledWithValues.eyelidStyle = .fan
        disabledWithValues.eyelidStrength = 0.8
        XCTAssertTrue(disabledWithValues.isNeutral)

        // When enabled is true but all strengths are 0 or style is off, it is neutral
        var enabledZero = def
        enabledZero.enabled = true
        XCTAssertTrue(enabledZero.isNeutral)

        // When style is off and eyelidStrength > 0, still neutral if tape and aegyo are 0
        var styleOff = def
        styleOff.enabled = true
        styleOff.eyelidStyle = .off
        styleOff.eyelidStrength = 0.7
        XCTAssertTrue(styleOff.isNeutral)

        // Non-neutral when style is fan and strength > 0
        var active = def
        active.enabled = true
        active.eyelidStyle = .fan
        active.eyelidStrength = 0.5
        XCTAssertFalse(active.isNeutral)
    }

    func testNeutralSkipsProcessing() {
        let image = makeTestImage()
        let face = makeMockFace()
        let neutralSettings = EyelidAegyoSalSettings()

        let (outImage, report) = EyelidAegyoSalRefinementEngine.apply(
            to: image, faces: [face], settings: neutralSettings
        )
        XCTAssertFalse(report.applied)
        XCTAssertEqual(outImage, image)
    }

    func testEmptyFacesSkipsProcessing() {
        let image = makeTestImage()
        let active = EyelidAegyoSalSettings(enabled: true, eyelidStyle: .crescent, eyelidStrength: 0.6)

        let (outImage, report) = EyelidAegyoSalRefinementEngine.apply(
            to: image, faces: [], settings: active
        )
        XCTAssertFalse(report.applied)
        XCTAssertEqual(report.faceCount, 0)
        XCTAssertEqual(outImage, image)
    }

    // MARK: - 2. Parameter Validation

    func testValidationBounds() {
        var s = EyelidAegyoSalSettings()
        XCTAssertNoThrow(try s.validated())

        // Eyelid strength bounds (0...1)
        s.eyelidStrength = -0.1
        XCTAssertThrowsError(try s.validated())
        s.eyelidStrength = 1.1
        XCTAssertThrowsError(try s.validated())
        s.eyelidStrength = 0.8

        // Eyelid height bounds (0.5...2.0)
        s.eyelidHeight = 0.4
        XCTAssertThrowsError(try s.validated())
        s.eyelidHeight = 2.1
        XCTAssertThrowsError(try s.validated())
        s.eyelidHeight = 1.2

        // Eyelid width bounds (0...1)
        s.eyelidWidth = -0.1
        XCTAssertThrowsError(try s.validated())
        s.eyelidWidth = 1.1
        XCTAssertThrowsError(try s.validated())
        s.eyelidWidth = 0.6

        // Tape conceal bounds (0...1)
        s.tapeConceal = -0.05
        XCTAssertThrowsError(try s.validated())
        s.tapeConceal = 1.05
        XCTAssertThrowsError(try s.validated())
        s.tapeConceal = 0.5

        // Aegyo sal luma bounds (0...1)
        s.aegyoSalLuminance = -0.2
        XCTAssertThrowsError(try s.validated())
        s.aegyoSalLuminance = 1.2
        XCTAssertThrowsError(try s.validated())
        s.aegyoSalLuminance = 0.4

        // Aegyo sal shadow bounds (0...1)
        s.aegyoSalShadow = -0.1
        XCTAssertThrowsError(try s.validated())
        s.aegyoSalShadow = 1.1
        XCTAssertThrowsError(try s.validated())
        s.aegyoSalShadow = 0.3

        // Aegyo sal width bounds (0.5...1.5)
        s.aegyoSalWidth = 0.3
        XCTAssertThrowsError(try s.validated())
        s.aegyoSalWidth = 1.8
        XCTAssertThrowsError(try s.validated())
        s.aegyoSalWidth = 1.0

        XCTAssertNoThrow(try s.validated())
    }

    // MARK: - 3. Double Eyelid Styles

    func testAllDoubleEyelidStyles() {
        let image = makeTestImage()
        let face = makeMockFace()
        let styles: [EyelidStyle] = [.fan, .parallel, .crescent, .wide]

        for style in styles {
            let settings = EyelidAegyoSalSettings(
                enabled: true,
                eyelidStyle: style,
                eyelidStrength: 0.65,
                eyelidHeight: 1.1,
                eyelidWidth: 0.6
            )
            let (outImage, report) = EyelidAegyoSalRefinementEngine.apply(
                to: image, faces: [face], settings: settings
            )
            XCTAssertTrue(report.applied, "Style \(style) should be applied")
            XCTAssertTrue(report.eyelidApplied, "Style \(style) eyelidApplied should be true")
            XCTAssertEqual(report.faceCount, 1)
            XCTAssertEqual(outImage.extent, image.extent)
        }
    }

    // MARK: - 4. Eyelid Tape Concealing

    func testEyelidTapeConcealing() {
        let image = makeTestImage()
        let face = makeMockFace()
        let settings = EyelidAegyoSalSettings(
            enabled: true,
            eyelidStyle: .off,
            tapeConceal: 0.75
        )
        let (outImage, report) = EyelidAegyoSalRefinementEngine.apply(
            to: image, faces: [face], settings: settings
        )
        XCTAssertTrue(report.applied)
        XCTAssertFalse(report.eyelidApplied)
        XCTAssertTrue(report.tapeConcealApplied)
        XCTAssertFalse(report.aegyoSalApplied)
        XCTAssertEqual(outImage.extent, image.extent)
    }

    // MARK: - 5. Aegyo Sal (卧蚕) Sculpting

    func testAegyoSalHighlightAndShadow() {
        let image = makeTestImage()
        let face = makeMockFace()
        let settings = EyelidAegyoSalSettings(
            enabled: true,
            eyelidStyle: .off,
            aegyoSalLuminance: 0.60,
            aegyoSalShadow: 0.45,
            aegyoSalWidth: 1.15
        )
        let (outImage, report) = EyelidAegyoSalRefinementEngine.apply(
            to: image, faces: [face], settings: settings
        )
        XCTAssertTrue(report.applied)
        XCTAssertFalse(report.eyelidApplied)
        XCTAssertFalse(report.tapeConcealApplied)
        XCTAssertTrue(report.aegyoSalApplied)
        XCTAssertEqual(outImage.extent, image.extent)
    }

    // MARK: - 6. Recipe Version & Validation

    func testRecipeVersionGate() throws {
        var recipe = Recipe()
        recipe.adjustments.eyelidAegyoSal = EyelidAegyoSalSettings(
            enabled: true,
            eyelidStyle: .parallel,
            eyelidStrength: 0.70
        )

        // Version 22 must fail for active eyelidAegyoSal
        recipe.version = 22
        XCTAssertThrowsError(try recipe.validateVersion(), "Active eyelidAegyoSal requires version 23")

        // Version 23 must succeed
        recipe.version = 23
        XCTAssertNoThrow(try recipe.validateVersion(), "Version 23 must validate successfully")

        // Version 35 is future unsupported
        recipe.version = 35
        XCTAssertThrowsError(try recipe.validateVersion(), "Version 35 should be rejected")

        // Required version calculation
        let reqV = PhotoEngine.requiredRecipeVersion(adjustments: recipe.adjustments, automatic: nil)
        XCTAssertEqual(reqV, 23)
    }

    func testMultiPersonOverrideRequiresVersion23() throws {
        var recipe = Recipe()
        var profile = PersonPortraitProfile.defaultProfile(for: .femaleAdult)
        profile.faceIndex = 0
        profile.eyelidAegyoSalOverride = EyelidAegyoSalSettings(
            enabled: true,
            eyelidStyle: .fan,
            eyelidStrength: 0.60
        )
        recipe.adjustments.multiPerson = MultiPersonSettings(
            enabled: true,
            individualProfiles: [profile]
        )

        let reqV = PhotoEngine.requiredRecipeVersion(adjustments: recipe.adjustments, automatic: nil)
        XCTAssertEqual(reqV, 23)
    }

    // MARK: - 7. Selective Sync

    func testSelectiveSyncEyelidAegyoSal() {
        var source = AdjustmentSettings()
        source.eyelidAegyoSal = EyelidAegyoSalSettings(
            enabled: true,
            eyelidStyle: .crescent,
            eyelidStrength: 0.80,
            tapeConceal: 0.50,
            aegyoSalLuminance: 0.60
        )

        var target = AdjustmentSettings()
        target.eyelidAegyoSal = nil
        var targetLUT = ""

        // When eyelidAegyoSal is synced
        let syncOptsTrue = AdjustmentSyncOptions(eyelidAegyoSal: true)
        let merged = AdjustmentSyncEngine.merge(
            source: source,
            into: target,
            options: syncOptsTrue,
            sourceLUT: nil,
            targetLUT: &targetLUT
        )
        XCTAssertEqual(merged.eyelidAegyoSal?.eyelidStyle, EyelidStyle.crescent)
        XCTAssertEqual(merged.eyelidAegyoSal?.eyelidStrength, 0.80)
        XCTAssertEqual(merged.eyelidAegyoSal?.tapeConceal, 0.50)

        // When eyelidAegyoSal sync is opted out
        let syncOptsFalse = AdjustmentSyncOptions(eyelidAegyoSal: false)
        let skipped = AdjustmentSyncEngine.merge(
            source: source,
            into: target,
            options: syncOptsFalse,
            sourceLUT: nil,
            targetLUT: &targetLUT
        )
        XCTAssertNil(skipped.eyelidAegyoSal)
    }

    // MARK: - 8. Multi-Person Per-Face Override

    func testPerPersonEyelidRefinement() {
        let image = makeTestImage()
        let face = makeMockFace()
        let mask = CIImage(color: CIColor.white).cropped(to: face.boundingBox)
        let maskSet = FaceSemanticMaskSet(
            extent: image.extent,
            resolution: image.extent.size,
            faceBounds: face.boundingBox,
            confidence: 1.0,
            faceCount: 1,
            skin: mask,
            teeth: nil,
            sclera: nil,
            iris: nil,
            lips: nil,
            brows: nil
        )

        let perPersonSettings = EyelidAegyoSalSettings(
            enabled: true,
            eyelidStyle: .wide,
            eyelidStrength: 0.70,
            aegyoSalLuminance: 0.50
        )

        let outImage = EyelidAegyoSalRefinementEngine.applyPerPerson(
            to: image,
            face: face,
            faceIndex: 0,
            perFaceMask: maskSet,
            settings: perPersonSettings
        )
        XCTAssertEqual(outImage.extent, image.extent)
    }

    // MARK: - 9. R9-2c Photo Light Response

    private func makeLinearImage(
        width: Int = 512,
        height: Int = 512,
        _ color: (_ x: Double, _ y: Double) -> (Float, Float, Float)
    ) -> CIImage {
        let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
        var data = [Float](repeating: 0, count: width * height * 4)
        for row in 0..<height {
            let y = (Double(height - 1 - row) + 0.5) / Double(height)
            for col in 0..<width {
                let x = (Double(col) + 0.5) / Double(width)
                let c = color(x, y)
                let i = (row * width + col) * 4
                data[i] = c.0; data[i + 1] = c.1; data[i + 2] = c.2; data[i + 3] = 1
            }
        }
        return CIImage(
            bitmapData: Data(bytes: &data, count: data.count * MemoryLayout<Float>.stride),
            bytesPerRow: width * 16,
            size: CGSize(width: width, height: height),
            format: .RGBAf,
            colorSpace: linear
        )
    }

    private func renderedPixel(_ image: CIImage, x: Int, y: Int) -> (Float, Float, Float) {
        let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
        var px = [Float](repeating: 0, count: 4)
        context.render(image, toBitmap: &px, rowBytes: 16,
                       bounds: CGRect(x: x, y: y, width: 1, height: 1),
                       format: .RGBAf, colorSpace: linear)
        return (px[0], px[1], px[2])
    }

    /// The engine's landmarks are normalised (0...1); the older mock face in
    /// this file is expressed in pixels and only exercises reports. The R9
    /// tests need real guide coverage, so this face mirrors the same 512 px
    /// geometry in normalised coordinates.
    private func makeNormalizedFace() -> FaceLandmarkSet {
        let leftCenter = CGPoint(x: 180.0 / 512.0, y: 320.0 / 512.0)
        let rightCenter = CGPoint(x: 332.0 / 512.0, y: 320.0 / 512.0)
        let rx = 30.0 / 512.0
        let ry = 12.0 / 512.0
        func eye(_ center: CGPoint) -> [CGPoint] {
            (0..<8).map { i in
                let angle = Double(i) / 8.0 * 2.0 * .pi
                return CGPoint(x: center.x + CGFloat(cos(angle) * rx),
                               y: center.y + CGFloat(sin(angle) * ry))
            }
        }
        return FaceLandmarkSet(
            boundingBox: CGRect(x: 100.0 / 512.0, y: 150.0 / 512.0,
                                width: 312.0 / 512.0, height: 312.0 / 512.0),
            leftEye: eye(leftCenter),
            rightEye: eye(rightCenter),
            leftPupil: leftCenter,
            rightPupil: rightCenter
        )
    }

    /// Skin split into a lit and a shadowed half only in the cheek band that
    /// the light sampler reads, while the eye region stays uniform so both
    /// eyes start from the same brightness.
    private func makeCheekSplitImage(leftBright: Bool) -> CIImage {
        makeLinearImage { x, y in
            let inCheekBand = y > 255.0 / 512.0 && y < 295.0 / 512.0
            if inCheekBand {
                let lit: (Float, Float, Float) = (0.90, 0.70, 0.55)
                let shade: (Float, Float, Float) = (0.35, 0.27, 0.22)
                if leftBright { return x < 0.5 ? lit : shade }
                return x < 0.5 ? shade : lit
            }
            return (0.62, 0.50, 0.42)
        }
    }

    private func apply(_ image: CIImage, _ settings: EyelidAegyoSalSettings) -> CIImage {
        EyelidAegyoSalRefinementEngine.apply(to: image, faces: [makeNormalizedFace()], settings: settings).image
    }

    func testEyelidCreaseHighlightFollowsLightDirection() {
        let settings = EyelidAegyoSalSettings(
            enabled: true, eyelidStyle: .parallel, eyelidStrength: 0.70
        )
        let ridgeY = 342, leftX = 180, rightX = 332

        for leftBright in [true, false] {
            let source = makeCheekSplitImage(leftBright: leftBright)
            let output = apply(source, settings)

            let before = renderedPixel(source, x: leftX, y: ridgeY)
            let leftLift = renderedPixel(output, x: leftX, y: ridgeY).0 - before.0
            let rightLift = renderedPixel(output, x: rightX, y: ridgeY).0 - before.0

            if leftBright {
                XCTAssertGreaterThan(leftLift, rightLift + 0.004,
                                     "The lit-side lid ridge must carry the stronger highlight")
            } else {
                XCTAssertGreaterThan(rightLift, leftLift + 0.004)
            }
        }
    }

    func testAegyoSalHighlightAndShadowFollowLightDirection() {
        let settings = EyelidAegyoSalSettings(
            enabled: true, eyelidStyle: .off,
            aegyoSalLuminance: 0.60, aegyoSalShadow: 0.50, aegyoSalWidth: 1.0
        )
        let ridgeY = 305, shadowY = 299, leftX = 180, rightX = 332

        for leftBright in [true, false] {
            let source = makeCheekSplitImage(leftBright: leftBright)
            let output = apply(source, settings)

            let baseL = renderedPixel(source, x: leftX, y: ridgeY)
            let baseR = renderedPixel(source, x: rightX, y: ridgeY)
            let leftLift = renderedPixel(output, x: leftX, y: ridgeY).0 - baseL.0
            let rightLift = renderedPixel(output, x: rightX, y: ridgeY).0 - baseR.0

            let shadowBaseL = renderedPixel(source, x: leftX, y: shadowY)
            let shadowBaseR = renderedPixel(source, x: rightX, y: shadowY)
            let leftDarken = (shadowBaseL.0 - renderedPixel(output, x: leftX, y: shadowY).0) / shadowBaseL.0
            let rightDarken = (shadowBaseR.0 - renderedPixel(output, x: rightX, y: shadowY).0) / shadowBaseR.0

            if leftBright {
                XCTAssertGreaterThan(leftLift, rightLift + 0.004,
                                     "The lit-side aegyo ridge must be more prominent")
                XCTAssertGreaterThan(rightDarken, leftDarken + 0.004,
                                     "The shadow-side bottom crease must read deeper")
            } else {
                XCTAssertGreaterThan(rightLift, leftLift + 0.004)
                XCTAssertGreaterThan(leftDarken, rightDarken + 0.004)
            }
        }
    }

    func testEyelidTapeGlareIsJudgedRelativeToSampledSkin() {
        // Flat skin with two tape corridors: one clearly brighter than the
        // sampled skin, one only slightly brighter. The old absolute
        // `glare > 0.015` test concealed both; the relative test must leave the
        // mild one alone.
        let source = makeLinearImage { x, y in
            let inTapeBand = y > 329.0 / 512.0 && y < 339.0 / 512.0
            let px = x * 512.0
            if inTapeBand && px > 150 && px < 210 {
                return (0.90, 0.76, 0.63)
            }
            if inTapeBand && px > 302 && px < 362 {
                return (0.78, 0.65, 0.54)
            }
            return (0.72, 0.60, 0.50)
        }
        let settings = EyelidAegyoSalSettings(
            enabled: true, eyelidStyle: .off, tapeConceal: 0.80
        )
        let output = apply(source, settings)

        let leftBefore = renderedPixel(source, x: 180, y: 334)
        let leftAfter = renderedPixel(output, x: 180, y: 334)
        let rightBefore = renderedPixel(source, x: 332, y: 334)
        let rightAfter = renderedPixel(output, x: 332, y: 334)
        let skinBefore = renderedPixel(source, x: 420, y: 334)
        let skinAfter = renderedPixel(output, x: 420, y: 334)

        XCTAssertLessThan(leftAfter.0, leftBefore.0 - 0.02,
                          "A true glare must be blended toward the sampled skin")
        XCTAssertEqual(rightAfter.0, rightBefore.0, accuracy: 0.004,
                       "A mild sheen below the relative threshold must be left alone")
        XCTAssertEqual(skinAfter.0, skinBefore.0, accuracy: 0.004,
                       "Skin outside the tape corridor must be untouched")
    }

    func testEyelidShadingPreservesHDRHeadroom() {
        let source = makeLinearImage { _, _ in (1.40, 1.40, 1.40) }
        let settings = EyelidAegyoSalSettings(
            enabled: true, eyelidStyle: .off, aegyoSalLuminance: 1.0
        )
        let output = apply(source, settings)

        let ridge = renderedPixel(output, x: 180, y: 305)
        XCTAssertGreaterThan(ridge.0, 1.4001, "HDR highlights must not be clamped back to 1.0")
        XCTAssertLessThan(ridge.0, 2.0)
        XCTAssertEqual(renderedPixel(output, x: 20, y: 20).0, 1.40, accuracy: 0.01)
    }

    func testNeutralLightKeepsBothEyesSymmetric() {
        let source = makeLinearImage { _, _ in (0.62, 0.50, 0.42) }
        let settings = EyelidAegyoSalSettings(
            enabled: true, eyelidStyle: .parallel, eyelidStrength: 0.70,
            aegyoSalLuminance: 0.50, aegyoSalShadow: 0.40
        )
        let output = apply(source, settings)

        for (x, y) in [(180, 342), (180, 305), (180, 299)] {
            let leftBefore = renderedPixel(source, x: x, y: y).0
            let rightBefore = renderedPixel(source, x: 332, y: y).0
            let leftAfter = renderedPixel(output, x: x, y: y).0
            let rightAfter = renderedPixel(output, x: 332, y: y).0
            XCTAssertEqual(leftAfter - leftBefore, rightAfter - rightBefore, accuracy: 0.005,
                           "A photo with no side light must treat both eyes alike at y=\(y)")
        }
    }
}
