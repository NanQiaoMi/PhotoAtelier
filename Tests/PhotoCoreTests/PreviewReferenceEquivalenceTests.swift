import CoreImage
import Foundation
import XCTest
@testable import PhotoCore

/// P4-1a: the preview must be able to reuse `ProcessedPhoto.referenceImage`
/// instead of running `maskReferenceImage` as a second full pipeline pass.
/// These tests pin the pixel contract between the two construction paths.
final class PreviewReferenceEquivalenceTests: XCTestCase {
    private let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!

    func testSinglePassReferenceMatchesLegacyReferenceForGlobalRecipe() throws {
        try assertReferenceEquivalence(settings: globalRecipe(), lut: nil)
    }

    func testSinglePassReferenceMatchesLegacyReferenceForLookAndMasks() throws {
        var settings = globalRecipe()
        settings.masks = [
            LocalMask(name: "before", kind: .radial, exposureEV: 0.25, stage: .beforeLook),
            LocalMask(name: "after", kind: .luminance, exposureEV: -0.1, stage: .afterLook),
        ]
        settings.lutIntensity = 0.7
        settings.creativeEffects = CreativeEffectsSettings(bloom: 0.2, vignette: 0.3, grain: 0.2)
        settings.adaptiveLUT = AdaptiveLUTSettings()
        let lut = try XCTUnwrap(LUTCube.builtIns.dropFirst().first).cube
        try assertReferenceEquivalence(settings: settings, lut: lut)
    }

    func testSinglePassReferenceMatchesLegacyReferenceForSemanticMasks() throws {
        var settings = globalRecipe()
        settings.masks = [
            LocalMask(name: "skin", kind: .luminance, exposureEV: 0.15,
                      stage: .beforeLook, contentSelection: .faceSkin),
        ]
        settings.lutIntensity = 0.6
        settings.adaptiveLUT = AdaptiveLUTSettings()
        let lut = try XCTUnwrap(LUTCube.builtIns.dropFirst().first).cube
        try assertReferenceEquivalence(settings: settings, lut: lut)
    }

    func testDefaultProcessedPhotoReferenceIsItsImage() {
        let image = CIImage(color: CIColor(red: 0.2, green: 0.3, blue: 0.4))
            .cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8))
        let photo = ProcessedPhoto(image: image, report: ProcessingReport())
        XCTAssertTrue(photo.referenceImage === image)
    }

    // MARK: - Helpers

    private func assertReferenceEquivalence(settings: AdjustmentSettings, lut: LUTCube?,
                                            file: StaticString = #filePath, line: UInt = #line) throws {
        let engine = PhotoEngine()
        let source = fixtureImage()
        let output = try engine.process(source, settings: settings, lut: lut, outputColorSpace: .sRGB)
        let legacy = try engine.maskReferenceImage(source, settings: settings)

        XCTAssertEqual(output.referenceImage.extent, legacy.extent,
                       "single-pass reference extent must match the legacy reference",
                       file: file, line: line)
        let actual = try pixels(of: output.referenceImage, engine: engine)
        let expected = try pixels(of: legacy, engine: engine)
        XCTAssertEqual(actual.count, expected.count, file: file, line: line)

        var maximumDelta: Float = 0
        for (lhs, rhs) in zip(actual, expected) {
            if lhs.isNaN || rhs.isNaN {
                XCTAssertEqual(lhs.isNaN, rhs.isNaN, file: file, line: line)
                continue
            }
            maximumDelta = max(maximumDelta, abs(lhs - rhs))
        }
        XCTAssertLessThanOrEqual(maximumDelta, 1e-6,
                                 "single-pass reference must stay pixel-identical (max Δ \(maximumDelta))",
                                 file: file, line: line)
    }

    private func globalRecipe() -> AdjustmentSettings {
        var settings = AdjustmentSettings()
        settings.autoExposure = false
        settings.autoWhiteBalance = true
        settings.exposureEV = 0.35
        settings.temperature = 0.18
        settings.tint = -0.08
        settings.contrast = 1.12
        settings.saturation = 1.08
        settings.highlights = -0.15
        settings.shadows = 0.2
        settings.rotationDegrees = 3
        settings.verticalPerspective = 0.04
        settings.horizontalPerspective = -0.03

        var curves = ColorCurveSettings()
        curves.luminance = [
            CurveControlPoint(x: 0, y: 0),
            CurveControlPoint(x: 0.5, y: 0.56),
            CurveControlPoint(x: 1, y: 1),
        ]
        settings.colorTools = ColorToolsSettings(curves: curves)
        settings.lensEffects = LensEffectsSettings(vignetteAmount: 0.35,
                                                   chromaticAberrationRed: 0.15)
        settings.liquify = FaceReshapeSettings(strokes: [
            WarpStroke(mode: .push,
                       points: [MaskPoint(x: 0.4, y: 0.55), MaskPoint(x: 0.6, y: 0.55)],
                       radius: 0.08, strength: 0.6),
        ])
        // No face in the synthetic fixture: these stages must record a skip and
        // leave the reference pixels untouched, exactly like the legacy pass.
        settings.portrait = PortraitRefinementSettings(skinSmoothing: 0.4)
        return settings
    }

    private func fixtureImage() -> CIImage {
        let width = 64, height = 48
        var values = [Float](repeating: 1, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                let fx = Float(x) / Float(width - 1)
                let fy = Float(y) / Float(height - 1)
                values[offset] = 0.08 + 0.5 * fx
                values[offset + 1] = 0.12 + 0.4 * fy
                values[offset + 2] = 0.2 + 0.3 * (1 - fx * fy)
                values[offset + 3] = 1
            }
        }
        let data = values.withUnsafeBufferPointer { Data(buffer: $0) }
        let image = CIImage(bitmapData: data, bytesPerRow: width * 16,
                            size: CGSize(width: width, height: height),
                            format: .RGBAf, colorSpace: linear)
        return image.cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
    }

    private func pixels(of image: CIImage, engine: PhotoEngine) throws -> [Float] {
        let extent = image.extent.integral
        XCTAssertFalse(extent.isEmpty, "reference image must have a finite extent")
        let width = Int(extent.width), height = Int(extent.height)
        var values = [Float](repeating: .nan, count: width * height * 4)
        values.withUnsafeMutableBytes { buffer in
            engine.context.render(image, toBitmap: buffer.baseAddress!, rowBytes: width * 16,
                                  bounds: extent, format: .RGBAf, colorSpace: linear)
        }
        return values
    }
}
