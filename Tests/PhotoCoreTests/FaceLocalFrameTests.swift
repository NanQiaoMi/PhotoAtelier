import XCTest
import CoreGraphics
@testable import PhotoCore

final class FaceLocalFrameTests: XCTestCase {

    // MARK: - Helpers

    private func makeFace(
        leftEye: [CGPoint],
        rightEye: [CGPoint],
        boundingBox: CGRect = CGRect(x: 0.20, y: 0.20, width: 0.60, height: 0.60)
    ) -> FaceLandmarkSet {
        FaceLandmarkSet(boundingBox: boundingBox, leftEye: leftEye, rightEye: rightEye)
    }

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

    private func unitLength(_ vector: SIMD2<Double>) -> Double {
        (vector.x * vector.x + vector.y * vector.y).squareRoot()
    }

    // MARK: - 1. Upright Face

    func testUprightFaceProducesIdentityAxes() {
        let face = makeFace(
            leftEye: [CGPoint(x: 0.40, y: 0.50), CGPoint(x: 0.42, y: 0.50)],
            rightEye: [CGPoint(x: 0.58, y: 0.50), CGPoint(x: 0.60, y: 0.50)]
        )
        let frame = FaceLocalFrame(face: face)

        XCTAssertEqual(frame.rightAxis.x, 1, accuracy: 1e-12)
        XCTAssertEqual(frame.rightAxis.y, 0, accuracy: 1e-12)
        XCTAssertEqual(frame.upAxis.x, 0, accuracy: 1e-12)
        XCTAssertEqual(frame.upAxis.y, 1, accuracy: 1e-12)
        XCTAssertEqual(frame.rollRadians, 0, accuracy: 1e-12)
        XCTAssertEqual(frame.origin.x, 0.50, accuracy: 1e-12)
        XCTAssertEqual(frame.origin.y, 0.50, accuracy: 1e-12)
    }

    // MARK: - 2. Tilted Face

    func testTiltedFaceProducesOrthonormalRightAndUpAxes() {
        let pivot = CGPoint(x: 0.50, y: 0.50)
        let left = [CGPoint(x: 0.40, y: 0.55), CGPoint(x: 0.44, y: 0.55)]
        let right = [CGPoint(x: 0.56, y: 0.55), CGPoint(x: 0.60, y: 0.55)]

        for degrees in [30.0, -30.0] {
            let tilted = makeFace(
                leftEye: rotated(left, by: degrees, around: pivot),
                rightEye: rotated(right, by: degrees, around: pivot)
            )
            let frame = FaceLocalFrame(face: tilted)

            XCTAssertEqual(unitLength(frame.rightAxis), 1, accuracy: 1e-12,
                           "rightAxis must be a unit vector at \(degrees)°")
            XCTAssertEqual(unitLength(frame.upAxis), 1, accuracy: 1e-12,
                           "upAxis must be a unit vector at \(degrees)°")
            XCTAssertEqual(frame.rightAxis.x * frame.upAxis.x + frame.rightAxis.y * frame.upAxis.y,
                           0, accuracy: 1e-12,
                           "right and up must stay orthogonal at \(degrees)°")

            // The eye line itself, from the rotated eye centroids.
            let leftCenter = rotated([CGPoint(x: 0.42, y: 0.55)], by: degrees, around: pivot)[0]
            let rightCenter = rotated([CGPoint(x: 0.58, y: 0.55)], by: degrees, around: pivot)[0]
            let eyeVector = CGVector(dx: rightCenter.x - leftCenter.x,
                                     dy: rightCenter.y - leftCenter.y)

            let world = frame.worldVector(right: 1, up: 0)
            let cross = Double(world.dx * eyeVector.dy - world.dy * eyeVector.dx)
            XCTAssertEqual(cross, 0, accuracy: 1e-12,
                           "worldVector(right:1, up:0) must run along the eye line")
            let dot = Double(world.dx * eyeVector.dx + world.dy * eyeVector.dy)
            XCTAssertGreaterThan(dot, 0, "right must point towards the right eye")
            XCTAssertEqual(frame.rollRadians, atan2(frame.rightAxis.y, frame.rightAxis.x),
                           accuracy: 1e-12)
        }
    }

    // MARK: - 3. Swapped Eye Order

    func testSwappedLeftRightEyeOrderDoesNotFlipAxis180Degrees() {
        let left = [CGPoint(x: 0.40, y: 0.54), CGPoint(x: 0.44, y: 0.56)]
        let right = [CGPoint(x: 0.56, y: 0.56), CGPoint(x: 0.60, y: 0.54)]

        let normal = FaceLocalFrame(face: makeFace(leftEye: left, rightEye: right))
        let swapped = FaceLocalFrame(face: makeFace(leftEye: right, rightEye: left))

        XCTAssertGreaterThanOrEqual(normal.rightAxis.x, 0)
        XCTAssertGreaterThanOrEqual(swapped.rightAxis.x, 0)
        XCTAssertEqual(normal.rightAxis, swapped.rightAxis,
                       "Swapping the eye arrays must not flip the basis 180°")
        XCTAssertEqual(normal.upAxis, swapped.upAxis)
        XCTAssertEqual(normal.rollRadians, swapped.rollRadians, accuracy: 1e-12)
        XCTAssertEqual(normal.origin.x, swapped.origin.x, accuracy: 1e-12)
        XCTAssertEqual(normal.origin.y, swapped.origin.y, accuracy: 1e-12)
    }

    // MARK: - 4. Missing or Unreliable Eyes

    func testMissingEyeLandmarksFallsBackToImageAxes() {
        let boundingBox = CGRect(x: 0.20, y: 0.20, width: 0.60, height: 0.60)
        let cases: [FaceLandmarkSet] = [
            makeFace(leftEye: [CGPoint(x: 0.40, y: 0.50)], rightEye: []),
            makeFace(leftEye: [], rightEye: [CGPoint(x: 0.60, y: 0.50)]),
            makeFace(leftEye: [CGPoint(x: 0.50, y: 0.50)],
                     rightEye: [CGPoint(x: 0.502, y: 0.50)]),
            makeFace(leftEye: [], rightEye: [])
        ]

        for face in cases {
            let frame = FaceLocalFrame(face: face)
            XCTAssertEqual(frame.rightAxis, SIMD2<Double>(1, 0))
            XCTAssertEqual(frame.upAxis, SIMD2<Double>(0, 1))
            XCTAssertEqual(frame.rollRadians, 0, accuracy: 1e-12)
            XCTAssertTrue(frame.rightAxis.x.isFinite && frame.rightAxis.y.isFinite)
            XCTAssertTrue(frame.upAxis.x.isFinite && frame.upAxis.y.isFinite)
            XCTAssertTrue(frame.rollRadians.isFinite)
        }

        // With no eye pair to midpoint, the origin falls back to the face box.
        let noEyes = FaceLocalFrame(face: cases[3])
        XCTAssertEqual(noEyes.origin.x, boundingBox.midX, accuracy: 1e-12)
        XCTAssertEqual(noEyes.origin.y, boundingBox.midY, accuracy: 1e-12)

        // Two tiny-but-present eye sets still midpoint their centres even though
        // their distance is too small to define an axis.
        let tooClose = FaceLocalFrame(face: cases[2])
        XCTAssertEqual(tooClose.origin.x, 0.501, accuracy: 1e-12)
        XCTAssertEqual(tooClose.origin.y, 0.50, accuracy: 1e-12)
    }

    // MARK: - 5. ExpressionGeometry Uses the Shared Frame

    func testExpressionGeometryUsesFaceLocalFrameAxes() throws {
        let pivot = CGPoint(x: 0.50, y: 0.50)
        let outerLips: [CGPoint] = [
            CGPoint(x: 0.40, y: 0.35),
            CGPoint(x: 0.43, y: 0.37),
            CGPoint(x: 0.47, y: 0.38),
            CGPoint(x: 0.50, y: 0.375),
            CGPoint(x: 0.53, y: 0.38),
            CGPoint(x: 0.57, y: 0.37),
            CGPoint(x: 0.60, y: 0.35),
            CGPoint(x: 0.57, y: 0.33),
            CGPoint(x: 0.50, y: 0.32),
            CGPoint(x: 0.43, y: 0.33)
        ]
        let face = FaceLandmarkSet(
            boundingBox: CGRect(x: 0.30, y: 0.20, width: 0.40, height: 0.60),
            leftEye: rotated([CGPoint(x: 0.40, y: 0.62), CGPoint(x: 0.44, y: 0.62)], by: 20, around: pivot),
            rightEye: rotated([CGPoint(x: 0.56, y: 0.62), CGPoint(x: 0.60, y: 0.62)], by: 20, around: pivot),
            outerLips: rotated(outerLips, by: 20, around: pivot)
        )

        let frame = FaceLocalFrame(face: face)
        let geometry = try XCTUnwrap(ExpressionGeometry(face: face))

        XCTAssertEqual(geometry.rightAxis, frame.rightAxis,
                       "ExpressionGeometry must take its right axis from FaceLocalFrame")
        XCTAssertEqual(geometry.upAxis, frame.upAxis)
        XCTAssertEqual(geometry.rollRadiansForTest, frame.rollRadians, accuracy: 1e-12)
        XCTAssertLessThan(frame.projectRight(geometry.leftCorner),
                          frame.projectRight(geometry.rightCorner),
                          "The left corner must be the minimum along the shared right axis")
    }
}

private extension ExpressionGeometry {
    /// Test-only convenience mirroring `FaceLocalFrame.rollRadians` through the
    /// geometry's own axes; ExpressionGeometry does not expose roll publicly.
    var rollRadiansForTest: Double {
        atan2(rightAxis.y, rightAxis.x)
    }
}
