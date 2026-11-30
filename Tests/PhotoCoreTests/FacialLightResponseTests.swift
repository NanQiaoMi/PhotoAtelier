import XCTest
import CoreImage
import CoreGraphics
@testable import PhotoCore

final class FacialLightResponseTests: XCTestCase {

    // MARK: - Helpers

    private let imageSize = CGSize(width: 400, height: 400)

    /// Builds a 400x400 image split into two flat colours at `splitX`.
    private func splitImage(left: CIColor, right: CIColor, splitX: CGFloat) -> CIImage {
        let leftImage = CIImage(color: left)
            .cropped(to: CGRect(x: 0, y: 0, width: splitX, height: imageSize.height))
        let rightImage = CIImage(color: right)
            .cropped(to: CGRect(x: splitX, y: 0,
                                width: imageSize.width - splitX, height: imageSize.height))
        return rightImage.composited(over: leftImage)
            .cropped(to: CGRect(origin: .zero, size: imageSize))
    }

    /// Paints flat, opaque segments side by side (used for multi-face images).
    private func segmentedImage(
        _ segments: [(start: CGFloat, end: CGFloat, color: CIColor)]
    ) -> CIImage {
        var result = CIImage(color: .black)
            .cropped(to: CGRect(origin: .zero, size: imageSize))
        for segment in segments {
            let layer = CIImage(color: segment.color)
                .cropped(to: CGRect(x: segment.start, y: 0,
                                    width: segment.end - segment.start,
                                    height: imageSize.height))
            result = layer.composited(over: result)
        }
        return result
    }

    /// A face with usable geometry whose bounding box drives the patch sampling.
    private func makeFace(
        box: CGRect = CGRect(x: 0.20, y: 0.10, width: 0.60, height: 0.70)
    ) -> FaceLandmarkSet {
        FaceLandmarkSet(
            boundingBox: box,
            confidence: 0.98,
            faceContour: [
                CGPoint(x: box.minX + box.width * 0.10, y: box.minY + box.height * 0.20),
                CGPoint(x: box.midX, y: box.minY),
                CGPoint(x: box.maxX - box.width * 0.10, y: box.minY + box.height * 0.20),
                CGPoint(x: box.maxX, y: box.midY),
                CGPoint(x: box.minX, y: box.midY)
            ]
        )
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

    private let warmLit = CIColor(red: 0.88, green: 0.76, blue: 0.66)
    private let coolDark = CIColor(red: 0.36, green: 0.30, blue: 0.26)

    // MARK: - 1. Light direction flips with the light source

    func testLightFromLeftVsRightFlipsLightX() {
        let face = makeFace()
        let fromLeft = FacialLightResponse.sample(
            for: face, in: splitImage(left: warmLit, right: coolDark, splitX: 200))
        let fromRight = FacialLightResponse.sample(
            for: face, in: splitImage(left: coolDark, right: warmLit, splitX: 200))

        XCTAssertFalse(fromLeft.isNeutralFallback)
        XCTAssertFalse(fromRight.isNeutralFallback)
        XCTAssertLessThan(fromLeft.lightX, -0.3, "左光应得到负的 lightX（照片左侧更亮）")
        XCTAssertGreaterThan(fromRight.lightX, 0.3, "右光应得到正的 lightX（照片右侧更亮）")
        XCTAssertEqual(fromLeft.lightX, -fromRight.lightX, accuracy: 0.02,
                       "同一张脸左右对调光向后，lightX 应严格反号")
    }

    // MARK: - 2. Per-channel shadow ratio keeps the photo's colour cast

    func testWarmLitCoolShadowPreservesPerChannelShadowRatio() {
        let warm = CIColor(red: 0.90, green: 0.80, blue: 0.72)
        let cool = CIColor(red: 0.55, green: 0.50, blue: 0.62)
        let sample = FacialLightResponse.sample(
            for: makeFace(), in: splitImage(left: warm, right: cool, splitX: 200))

        // Lit tone is the warm cheek, shadow tone the cool cheek; the ratio
        // must keep the blue cast instead of collapsing to neutral grey.
        XCTAssertGreaterThan(sample.shadowRatio.z, sample.shadowRatio.x + 0.10,
                             "冷阴影的蓝色比值应明显高于红色比值")
        XCTAssertGreaterThan(sample.shadowRatio.z, 0.70)
        XCTAssertLessThan(sample.shadowRatio.z, 1.10)
        XCTAssertGreaterThan(sample.highlightTone.x, sample.highlightTone.z,
                             "受光色应保留暖调（R > B）")
    }

    // MARK: - 3. Multiple faces sample independently

    func testMultipleFacesSampleIndependently() {
        let leftBox = CGRect(x: 0.02, y: 0.10, width: 0.40, height: 0.70)
        let rightBox = CGRect(x: 0.58, y: 0.10, width: 0.40, height: 0.70)
        let leftFace = makeFace(box: leftBox)
        let rightFace = makeFace(box: rightBox)

        // Left face lit from its left, right face lit from its right:
        // bright | dark | bright, with each face's own midline on a boundary.
        let leftSplit = leftBox.midX * imageSize.width
        let rightSplit = rightBox.midX * imageSize.width
        let image = segmentedImage([
            (0, leftSplit, warmLit),
            (leftSplit, rightSplit, coolDark),
            (rightSplit, imageSize.width, warmLit)
        ])

        let leftSample = FacialLightResponse.sample(for: leftFace, in: image)
        let rightSample = FacialLightResponse.sample(for: rightFace, in: image)

        XCTAssertLessThan(leftSample.lightX, -0.3)
        XCTAssertGreaterThan(rightSample.lightX, 0.3)
        XCTAssertGreaterThan(leftSample.lightX * rightSample.lightX, -1,
                             "两张受光方向相反的脸必须各自得到相反符号，互不污染")
    }

    // MARK: - 4. Neutral fallback

    func testInvalidOrMissingFaceReturnsNeutralFallback() {
        let image = CIImage(color: warmLit).cropped(to: CGRect(origin: .zero, size: imageSize))
        let emptyFace = FaceLandmarkSet(
            boundingBox: CGRect(x: 0.25, y: 0.25, width: 0.50, height: 0.50),
            confidence: 0.90
        )

        let sample = FacialLightResponse.sample(for: emptyFace, in: image)
        XCTAssertTrue(sample.isNeutralFallback)
        XCTAssertEqual(sample.lightX, 0)
        XCTAssertEqual(sample.lightY, 0)
        XCTAssertEqual(sample.highlightTone, SIMD3<Double>(1, 1, 1))
        XCTAssertEqual(sample.shadowRatio, SIMD3<Double>(1, 1, 1))
        XCTAssertEqual(sample.faceWidth, 0)

        let none = FacialLightResponse.primarySample(for: [], in: image)
        XCTAssertTrue(none.isNeutralFallback)
        XCTAssertEqual(none.midlineX, image.extent.midX)
    }

    // MARK: - 5. Underexposed faces still resolve the light direction

    func testUnderexposedFaceStillDetectsLightDirection() {
        let face = makeFace()
        let lit = splitImage(left: warmLit, right: coolDark, splitX: 200)
        let normal = FacialLightResponse.sample(for: face, in: lit)
        let under = FacialLightResponse.sample(for: face, in: dimmed(lit, by: 0.25))

        XCTAssertFalse(under.isNeutralFallback)
        XCTAssertLessThan(under.lightX, -0.3, "欠曝 0.25x 后仍应判出光来自左侧")
        XCTAssertEqual(under.lightX, normal.lightX, accuracy: 0.15)
        let normalLum = 0.2126 * normal.highlightTone.x
            + 0.7152 * normal.highlightTone.y + 0.0722 * normal.highlightTone.z
        let underLum = 0.2126 * under.highlightTone.x
            + 0.7152 * under.highlightTone.y + 0.0722 * under.highlightTone.z
        XCTAssertLessThan(underLum, normalLum, "欠曝照片的受光色应确实更暗")
    }

    // MARK: - 6. Deterministic sampling

    func testRepeatedSamplingIsDeterministic() {
        let face = makeFace()
        let image = splitImage(left: warmLit, right: coolDark, splitX: 200)
        let first = FacialLightResponse.sample(for: face, in: image)
        let second = FacialLightResponse.sample(for: face, in: image)
        XCTAssertEqual(first, second)
    }
}
