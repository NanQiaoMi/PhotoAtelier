import XCTest
import Foundation
@testable import PhotoCore

/// 「多图色彩统一」（对照像素蛋糕同类能力）的数值契约：
/// 只做相对参考的增量、有上限、可解释、不改配方。
final class MultiPhotoColorUnificationTests: XCTestCase {
    private func sample(_ id: String, exposure: Double?, warm: Double?, green: Double?,
                        neutral: Int = 40) -> UnifiedColorSample {
        UnifiedColorSample(id: id, exposureEVFromGray: exposure, warmCast: warm,
                           greenCast: green, neutralSampleCount: neutral)
    }

    func testReferencePrefersExplicitID() {
        let samples = [sample("a", exposure: 0.2, warm: 0.02, green: 0.01, neutral: 50),
                       sample("b", exposure: -0.4, warm: -0.03, green: -0.01, neutral: 120)]
        let result = MultiPhotoColorUnifier.unify(samples: samples, referenceID: "a")
        XCTAssertEqual(result.referenceID, "a")
        XCTAssertEqual(result.delta(for: "a")?.exposureEV, 0)
        // b 比参考暗 0.6EV → 需要提亮，但被 ±0.35 截断
        XCTAssertEqual(result.delta(for: "b")?.exposureEV, MultiPhotoColorUnifier.maximumExposureDelta)
        XCTAssertTrue(result.delta(for: "b")?.clamped.contains("exposure") == true)
    }

    func testReferenceFallsBackToMostReliableNeutralSample() {
        let samples = [sample("a", exposure: 0.1, warm: 0.02, green: 0.0, neutral: 12),
                       sample("b", exposure: 0.0, warm: 0.0, green: 0.0, neutral: 90),
                       sample("c", exposure: 0.3, warm: 0.05, green: 0.02, neutral: 30)]
        let result = MultiPhotoColorUnifier.unify(samples: samples)
        XCTAssertEqual(result.referenceID, "b", "neutral sample count decides the reference")
    }

    func testWarmPhotoIsCooledTowardsReference() {
        let samples = [sample("ref", exposure: 0, warm: 0.0, green: 0.0),
                       sample("warm", exposure: 0, warm: 0.04, green: 0.0)]
        let delta = try? XCTUnwrap(MultiPhotoColorUnifier.unify(samples: samples).delta(for: "warm"))
        // 滑杆正方向为暖；更暖的照片需要降温（负增量）
        XCTAssertEqual(delta?.temperature ?? 0, -0.12, accuracy: 1e-9)
        XCTAssertEqual(delta?.tint ?? 1, 0, accuracy: 1e-9)
    }

    func testGreenPhotoIsNeutralisedTowardsReference() {
        let samples = [sample("ref", exposure: 0, warm: 0, green: 0),
                       sample("green", exposure: 0, warm: 0, green: 0.05)]
        let delta = MultiPhotoColorUnifier.unify(samples: samples, referenceID: "ref").delta(for: "green")
        XCTAssertEqual(delta?.tint ?? 0, -0.15, accuracy: 1e-9)
    }

    func testCastsAreClampedAndReported() {
        let samples = [sample("ref", exposure: 0, warm: 0, green: 0),
                       sample("extreme", exposure: 0.9, warm: 0.4, green: -0.5)]
        let delta = MultiPhotoColorUnifier.unify(samples: samples, referenceID: "ref").delta(for: "extreme")
        XCTAssertEqual(delta?.exposureEV ?? 0, -MultiPhotoColorUnifier.maximumExposureDelta, accuracy: 1e-9)
        XCTAssertEqual(delta?.temperature ?? 0, -MultiPhotoColorUnifier.maximumTemperatureDelta, accuracy: 1e-9)
        XCTAssertEqual(delta?.tint ?? 0, MultiPhotoColorUnifier.maximumTintDelta, accuracy: 1e-9)
        XCTAssertEqual(Set(delta?.clamped ?? []), ["exposure", "temperature", "tint"])
    }

    func testThinNeutralSamplesAreSkippedWithReason() {
        let samples = [sample("ref", exposure: 0, warm: 0, green: 0),
                       sample("thin", exposure: 0.2, warm: 0.05, green: 0.05, neutral: 3)]
        let delta = MultiPhotoColorUnifier.unify(samples: samples).delta(for: "thin")
        XCTAssertEqual(delta?.applied, false)
        XCTAssertEqual(delta?.exposureEV, 0)
        XCTAssertTrue(delta?.reason?.contains("中性候选不足") == true)
    }

    func testMissingReferenceReadingsKeepEverythingUnchanged() {
        let samples = [sample("a", exposure: nil, warm: nil, green: nil, neutral: 0),
                       sample("b", exposure: 0.3, warm: nil, green: nil)]
        let result = MultiPhotoColorUnifier.unify(samples: samples)
        XCTAssertTrue(result.deltas.allSatisfy { !$0.applied })
        XCTAssertTrue(result.summary.contains("原样保留"))
    }

    func testIdentityWhenAllPhotosAgree() {
        let samples = (0..<3).map { sample("p\($0)", exposure: 0.12, warm: 0.01, green: -0.02) }
        let result = MultiPhotoColorUnifier.unify(samples: samples)
        for delta in result.deltas {
            XCTAssertEqual(delta.exposureEV, 0, accuracy: 1e-12)
            XCTAssertEqual(delta.temperature, 0, accuracy: 1e-12)
            XCTAssertEqual(delta.tint, 0, accuracy: 1e-12)
        }
        XCTAssertTrue(result.summary.contains("已统一 3/3"))
    }

    func testEmptyInputIsReportedNotCrashed() {
        let result = MultiPhotoColorUnifier.unify(samples: [])
        XCTAssertTrue(result.deltas.isEmpty)
        XCTAssertNil(result.referenceID)
        XCTAssertFalse(result.summary.isEmpty)
    }

    func testApplyAddsDeltaAndStaysInsideSliderRange() {
        var settings = AdjustmentSettings()
        settings.temperature = 0.9
        settings.tint = -0.9
        let delta = UnifiedColorDelta(id: "x", exposureEV: 0.25, temperature: 0.2, tint: -0.2,
                                      applied: true, reason: nil, clamped: [])
        let updated = MultiPhotoColorUnifier.apply(delta, to: settings)
        XCTAssertEqual(updated.exposureEV, 0.25, accuracy: 1e-12)
        XCTAssertEqual(updated.temperature, 1.0, accuracy: 1e-12)
        XCTAssertEqual(updated.tint, -1.0, accuracy: 1e-12)

        let skipped = UnifiedColorDelta(id: "y", exposureEV: 1, temperature: 1, tint: 1,
                                       applied: false, reason: "no reading", clamped: [])
        let untouched = MultiPhotoColorUnifier.apply(skipped, to: settings)
        XCTAssertEqual(untouched.exposureEV, settings.exposureEV)
        XCTAssertEqual(untouched.temperature, settings.temperature)
        XCTAssertEqual(untouched.tint, settings.tint)
    }

    func testResultRoundTripsThroughJSON() throws {
        let samples = [sample("ref", exposure: 0, warm: 0, green: 0),
                       sample("p", exposure: 0.15, warm: 0.03, green: -0.02)]
        let result = MultiPhotoColorUnifier.unify(samples: samples)
        let data = try JSONEncoder().encode(result)
        let decoded = try JSONDecoder().decode(MultiPhotoColorUnification.self, from: data)
        XCTAssertEqual(decoded, result, "报告必须能进批次清单并被重新读出")
    }

    func testSampleInitialisesFromAnalyzerMetrics() {
        // 只验证字段搬运方向，不伪造 PhotoAnalyzer 的测量结果。
        let metrics = PhotoAnalysisMetrics(
            sampleWidth: 1, sampleHeight: 1, sampleCount: 1,
            medianLuminance: 0.18, p05Luminance: 0, p95Luminance: 1, p99Luminance: 1,
            nearBlackFraction: 0, nearWhiteFraction: 0, overDisplayWhiteFraction: 0,
            dynamicRangeStops: 1, medianExposureFrom18PercentGrayEV: 0.4,
            meanRed: 0.5, meanGreen: 0.5, meanBlue: 0.5,
            neutralMeanRed: 0.5, neutralMeanGreen: 0.5, neutralMeanBlue: 0.48,
            neutralWarmCast: 0.02, neutralGreenCast: -0.01, neutralSampleCount: 64,
            neutralSampleFraction: 0.2, meanSaturation: 0.1, histogram: Array(repeating: 0, count: 64),
            faceCount: 0, analysisConfidence: 0.5)
        let sample = UnifiedColorSample(id: "photo", metrics: metrics)
        XCTAssertEqual(sample.exposureEVFromGray, 0.4)
        XCTAssertEqual(sample.warmCast, 0.02)
        XCTAssertEqual(sample.greenCast, -0.01)
        XCTAssertEqual(sample.neutralSampleCount, 64)
        XCTAssertTrue(sample.hasUsableNeutralCast)
    }
}
