import Foundation
import CoreImage
import CoreGraphics

/// A per-face read of the photograph's own lighting, shared by the portrait
/// shading engines (R9).
///
/// The sample answers the three questions every "3D" shading kernel needs:
///  * which side of the face the light comes from (`lightX` / `lightY`);
///  * what the photo's own lit skin looks like (`highlightTone`);
///  * how its shadowed skin differs from the lit skin (`shadowRatio`).
///
/// Deriving highlights and shadows from these instead of fixed white / fixed
/// grey keeps the result attached to the photograph: a cool-shadow portrait
/// keeps its cool shadows, a deep-skin portrait is not lifted with white paint,
/// and a side-lit face no longer gets highlights on the shadow side.
public struct FaceLightSample: Equatable {
    /// Horizontal light direction: `-1` lit from image-left, `+1` lit from
    /// image-right, `0` neutral / unknown.
    public let lightX: Double
    /// Vertical light direction: `+1` lit from above, `-1` lit from below.
    public let lightY: Double
    /// Face midline in image pixels (matches the shading kernels' guide frame).
    public let midlineX: CGFloat
    /// Face width in image pixels.
    public let faceWidth: CGFloat
    /// The photo's own lit-skin colour (rgb, normalised to the sampled values).
    public let highlightTone: SIMD3<Double>
    /// The photo's shadowed-skin colour as a per-channel ratio to its lit tone,
    /// clamped to `0.55...1.10`; `1` where lit and shadowed skin are identical.
    public let shadowRatio: SIMD3<Double>
    /// `true` when no usable face or image patch was found and the strictly
    /// neutral fallback is returned.
    public let isNeutralFallback: Bool

    public init(lightX: Double,
                lightY: Double,
                midlineX: CGFloat,
                faceWidth: CGFloat,
                highlightTone: SIMD3<Double>,
                shadowRatio: SIMD3<Double>,
                isNeutralFallback: Bool = false) {
        self.lightX = lightX
        self.lightY = lightY
        self.midlineX = midlineX
        self.faceWidth = faceWidth
        self.highlightTone = highlightTone
        self.shadowRatio = shadowRatio
        self.isNeutralFallback = isNeutralFallback
    }

    /// `x: lightX, y: lightY, z: face midline px, w: face width px`.
    public var lightInfo: CIVector {
        CIVector(x: CGFloat(lightX), y: CGFloat(lightY), z: midlineX, w: faceWidth)
    }

    /// The lit-skin colour as a kernel argument (`w = 1`).
    public var highlightToneVector: CIVector {
        CIVector(x: CGFloat(highlightTone.x),
                 y: CGFloat(highlightTone.y),
                 z: CGFloat(highlightTone.z),
                 w: 1)
    }

    /// The shadow/lit per-channel ratio as a kernel argument (`w = 1`).
    public var shadowToneVector: CIVector {
        CIVector(x: CGFloat(shadowRatio.x),
                 y: CGFloat(shadowRatio.y),
                 z: CGFloat(shadowRatio.z),
                 w: 1)
    }
}

/// Samples the photograph's own light response for one or more faces.
///
/// Extracted from `FacialBoneContourEngine` (R9-1) so every shading pass —
/// bone contour, nose, jaw, contour, brow, lips, lids and makeup — reads the
/// same photograph, the same way.
public enum FacialLightResponse {
    /// One shared context for every sample. The original implementation built
    /// a fresh `CIContext` per call, which is expensive and needless: a
    /// `CIContext` is thread-safe and meant to be reused.
    private static let samplingContext = CIContext(options: [.workingColorSpace: NSNull()])

    // MARK: - Public API

    /// Samples the light response of a single face.
    ///
    /// Returns a strictly neutral fallback when the face has no usable
    /// geometry, the image is too small, or no patch could be read.
    public static func sample(for face: FaceLandmarkSet, in image: CIImage) -> FaceLightSample {
        let extent = image.extent
        guard face.hasUsableGeometry, extent.width > 4, extent.height > 4 else {
            return neutralSample(extent: extent)
        }

        let box = face.boundingBox

        /// Mean colour of a small patch, ignoring near-black pixels (eyes,
        /// brows, nostrils) that would otherwise dominate a shadow sample.
        func patch(_ normalized: CGPoint, radiusFraction: CGFloat) -> (r: Double, g: Double, b: Double)? {
            let radius = max(1.0, box.width * extent.width * radiusFraction)
            let center = CGPoint(x: normalized.x * extent.width, y: normalized.y * extent.height)
            var rect = CGRect(x: center.x - radius, y: center.y - radius,
                              width: radius * 2, height: radius * 2)
            rect = rect.intersection(extent)
            let width = Int(rect.width.rounded()), height = Int(rect.height.rounded())
            guard width >= 1, height >= 1, width * height <= 1_000_000 else { return nil }
            var buffer = [UInt8](repeating: 0, count: width * height * 4)
            samplingContext.render(image, toBitmap: &buffer, rowBytes: width * 4, bounds: rect,
                                   format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
            var sum = (r: 0.0, g: 0.0, b: 0.0)
            var count = 0.0
            for index in 0..<(width * height) {
                let r = Double(buffer[index * 4]) / 255.0
                let g = Double(buffer[index * 4 + 1]) / 255.0
                let b = Double(buffer[index * 4 + 2]) / 255.0
                let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
                guard lum > 0.06 else { continue }
                sum.r += r; sum.g += g; sum.b += b; count += 1
            }
            guard count > 0 else { return nil }
            return (sum.r / count, sum.g / count, sum.b / count)
        }

        func luminance(_ tone: (r: Double, g: Double, b: Double)) -> Double {
            0.2126 * tone.r + 0.7152 * tone.g + 0.0722 * tone.b
        }

        // Sample five face landmarks that exist on every usable face.
        let samples: [(name: String, point: CGPoint, radius: CGFloat)] = [
            ("leftCheek", CGPoint(x: box.minX + box.width * 0.24, y: box.minY + box.height * 0.40), 0.05),
            ("rightCheek", CGPoint(x: box.minX + box.width * 0.76, y: box.minY + box.height * 0.40), 0.05),
            ("forehead", CGPoint(x: box.midX, y: box.minY + box.height * 0.92), 0.06),
            ("chin", CGPoint(x: box.midX, y: box.minY + box.height * 0.12), 0.04),
            ("noseBridge", CGPoint(x: box.midX, y: box.minY + box.height * 0.62), 0.03)
        ]
        var tones: [String: (r: Double, g: Double, b: Double)] = [:]
        for sample in samples {
            tones[sample.name] = patch(sample.point, radiusFraction: sample.radius)
        }
        guard !tones.isEmpty else { return neutralSample(extent: extent) }

        let all = tones.values.sorted { luminance($0) < luminance($1) }
        let highlight = all.last ?? (r: 1, g: 1, b: 1)
        let shadow = all.first ?? highlight
        // The shadow tone is reported as a per-channel RATIO to the lit tone,
        // so a face with no colour cast produces an exactly neutral burn, and
        // a cool-shadow portrait keeps its cool shadow.
        let shadowRatio = SIMD3<Double>(
            min(1.10, max(0.55, shadow.r / max(0.05, highlight.r))),
            min(1.10, max(0.55, shadow.g / max(0.05, highlight.g))),
            min(1.10, max(0.55, shadow.b / max(0.05, highlight.b)))
        )

        let leftLum = tones["leftCheek"].map(luminance)
        let rightLum = tones["rightCheek"].map(luminance)
        let topLum = tones["forehead"].map(luminance)
        let bottomLum = tones["chin"].map(luminance)

        var lightX = 0.0
        var lightY = 0.0
        if let leftLum, let rightLum, abs(rightLum - leftLum) > 0.015 {
            lightX = max(-1, min(1, (rightLum - leftLum) / 0.06))
        }
        if let topLum, let bottomLum, abs(topLum - bottomLum) > 0.015 {
            lightY = max(-1, min(1, (topLum - bottomLum) / 0.08))
        }

        return FaceLightSample(
            lightX: lightX,
            lightY: lightY,
            midlineX: box.midX * extent.width,
            faceWidth: box.width * extent.width,
            highlightTone: SIMD3<Double>(highlight.r, highlight.g, highlight.b),
            shadowRatio: shadowRatio
        )
    }

    /// Samples the largest face in `faces`.
    ///
    /// This is the behaviour the whole-image bone-contour pass has always used;
    /// per-face callers (e.g. `applyPerPerson`) should call
    /// ``sample(for:in:)`` with the face they are shading instead.
    public static func primarySample(for faces: [FaceLandmarkSet], in image: CIImage) -> FaceLightSample {
        guard let face = faces.max(by: {
            $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height
        }) else {
            return neutralSample(extent: image.extent)
        }
        return sample(for: face, in: image)
    }

    // MARK: - Helpers

    private static func neutralSample(extent: CGRect) -> FaceLightSample {
        FaceLightSample(
            lightX: 0,
            lightY: 0,
            midlineX: extent.midX,
            faceWidth: 0,
            highlightTone: SIMD3<Double>(1, 1, 1),
            shadowRatio: SIMD3<Double>(1, 1, 1),
            isNeutralFallback: true
        )
    }
}
