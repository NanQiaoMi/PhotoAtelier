import CoreGraphics
import Foundation

// MARK: - Face-Local Frame

/// The face's own orthonormal basis (R10-1).
///
/// Every portrait warp that has to follow a tilted head needs the same two
/// answers: which way this face points sideways, and which way is "up" for it.
/// Before R10 each engine rebuilt that basis by hand from the eye centres, with
/// slightly different fallbacks. This is the one shared answer.
///
/// - `rightAxis` runs along the line between the two eye centres and is forced
///   towards increasing image x. A detector that returns the eyes in the other
///   order therefore cannot flip the basis by 180°.
/// - `upAxis` is its perpendicular, rotated towards the forehead.
/// - `rollRadians` is the head roll, `0` for an upright face.
///
/// When an eye is missing or the eyes are too close together to define a
/// direction, the frame safely falls back to the image axes instead of
/// producing NaNs.
public struct FaceLocalFrame: Equatable {

    /// Face-local "to the right" unit vector in image coordinates.
    public let rightAxis: SIMD2<Double>
    /// Face-local "up" unit vector, orthogonal to `rightAxis`.
    public let upAxis: SIMD2<Double>
    /// Head roll in radians: `atan2(rightAxis.y, rightAxis.x)`.
    public let rollRadians: Double
    /// Reference point for local offsets: the midpoint of the eye centres when
    /// both eyes are known, otherwise the face bounding box centre.
    public let origin: CGPoint

    /// Below this eye-centre distance (normalized image units) the eye line is
    /// considered unreliable and the image axes are used instead.
    private static let minimumEyeDistance = 0.005

    // MARK: Init

    public init(face: FaceLandmarkSet) {
        let leftCenter = Self.center(of: face.leftEye)
        let rightCenter = Self.center(of: face.rightEye)

        var rightAxis = SIMD2<Double>(1, 0)
        if let leftCenter, let rightCenter {
            var dx = Double(rightCenter.x - leftCenter.x)
            var dy = Double(rightCenter.y - leftCenter.y)
            let length = (dx * dx + dy * dy).squareRoot()
            if length > Self.minimumEyeDistance {
                if dx < 0 {
                    dx = -dx
                    dy = -dy
                }
                rightAxis = SIMD2<Double>(dx / length, dy / length)
            }
        }

        self.rightAxis = rightAxis
        self.upAxis = SIMD2<Double>(-rightAxis.y, rightAxis.x)
        self.rollRadians = atan2(rightAxis.y, rightAxis.x)

        if let leftCenter, let rightCenter {
            self.origin = CGPoint(x: (leftCenter.x + rightCenter.x) * 0.5,
                                  y: (leftCenter.y + rightCenter.y) * 0.5)
        } else {
            self.origin = CGPoint(x: face.boundingBox.midX, y: face.boundingBox.midY)
        }
    }

    // MARK: Projection

    /// Projection of `point` onto the face-local right axis.
    public func projectRight(_ point: CGPoint) -> Double {
        Double(point.x) * rightAxis.x + Double(point.y) * rightAxis.y
    }

    /// Projection of `point` onto the face-local up axis.
    public func projectUp(_ point: CGPoint) -> Double {
        Double(point.x) * upAxis.x + Double(point.y) * upAxis.y
    }

    /// Converts a face-local displacement `(right, up)` into an image-space
    /// displacement.
    public func worldVector(right: Double, up: Double) -> CGVector {
        CGVector(dx: right * rightAxis.x + up * upAxis.x,
                 dy: right * rightAxis.y + up * upAxis.y)
    }

    /// Returns `point` moved by `(right, up)` in face-local coordinates.
    public func offset(_ point: CGPoint, right: Double, up: Double) -> CGPoint {
        let vector = worldVector(right: right, up: up)
        return CGPoint(x: point.x + CGFloat(vector.dx),
                       y: point.y + CGFloat(vector.dy))
    }

    /// Face-local bounding extent of `points` along both axes, or `nil` when no
    /// finite point is supplied.
    public func boundingExtent(
        of points: [CGPoint]
    ) -> (minR: Double, maxR: Double, minU: Double, maxU: Double)? {
        let finite = points.filter { $0.x.isFinite && $0.y.isFinite }
        guard let first = finite.first else { return nil }

        var minR = projectRight(first)
        var maxR = minR
        var minU = projectUp(first)
        var maxU = minU
        for point in finite.dropFirst() {
            let r = projectRight(point)
            let u = projectUp(point)
            if r < minR { minR = r }
            if r > maxR { maxR = r }
            if u < minU { minU = u }
            if u > maxU { maxU = u }
        }
        return (minR, maxR, minU, maxU)
    }

    // MARK: Helpers

    private static func center(of points: [CGPoint]) -> CGPoint? {
        let finite = points.filter { $0.x.isFinite && $0.y.isFinite }
        guard !finite.isEmpty else { return nil }
        let count = CGFloat(finite.count)
        return CGPoint(x: finite.map(\.x).reduce(0, +) / count,
                       y: finite.map(\.y).reduce(0, +) / count)
    }
}
