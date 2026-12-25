import CoreGraphics
import CoreImage
import Foundation
import XCTest
@testable import PhotoCore

/// v34 色阶 / 可选颜色 / 三原色校准的算法契约与兼容性测试。
///
/// 测试只使用合成像素，不读取用户照片；重点验证中性对象恒等、端点与单调
/// 性、色带选择性、公式方向、JSON 往返和 v33/v34 门禁。
final class GradeToolsTests: XCTestCase {
    private static let colorSpace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    private static let context = CIContext(options: [
        .workingColorSpace: extendedLinearSRGBSpace(),
        .outputColorSpace: extendedLinearSRGBSpace(),
        .workingFormat: CIFormat.RGBAf,
        .outputPremultiplied: false,
        .cacheIntermediates: false
    ])
    private static let engine = PhotoEngine()

    private static func extendedLinearSRGBSpace() -> CGColorSpace {
        CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    }

    // MARK: - Neutral identity

    func testNeutralGradeToolsReturnIdenticalImageObjects() throws {
        let image = solidImage(linearRGB: (0.3, 0.2, 0.15),
                               extent: CGRect(x: 0, y: 0, width: 16, height: 12))
        let neutral = GradeToolsSettings(levels: LevelsSettings(),
                                         selectiveColor: SelectiveColorSettings(),
                                         calibration: CalibrationSettings())
        XCTAssertTrue(neutral.isNeutral)
        XCTAssertFalse(neutral.requiresVersion34)
        let aggregate = try GradeToolsEngine.apply(neutral, to: image)
        XCTAssertTrue(aggregate === image)

        let levels = LevelsSettings()
        let levelsOutput = try LevelsEngine.apply(levels, to: image)
        XCTAssertTrue(levelsOutput === image)
        let selective = SelectiveColorSettings()
        let selectiveOutput = try SelectiveColorEngine.apply(selective, to: image)
        XCTAssertTrue(selectiveOutput === image)
        let calibration = CalibrationSettings()
        let calibrationOutput = try CalibrationEngine.apply(calibration, to: image)
        XCTAssertTrue(calibrationOutput === image)
    }

    // MARK: - Levels

    func testLevelsEndpointClampingGammaAndMasterFirstOrder() throws {
        let curve = LevelsCurveSettings(blackPoint: 0.1, whitePoint: 0.9, gamma: 2.2)
        XCTAssertEqual(curve.evaluate(0.0), 0, accuracy: 1e-12)
        XCTAssertEqual(curve.evaluate(0.1), 0, accuracy: 1e-12)
        XCTAssertEqual(curve.evaluate(0.9), 1, accuracy: 1e-12)
        XCTAssertEqual(curve.evaluate(1.0), 1, accuracy: 1e-12)

        let samples = stride(from: 0.1, through: 0.9, by: 0.02).map { curve.evaluate($0) }
        for pair in zip(samples, samples.dropFirst()) {
            XCTAssertLessThanOrEqual(pair.0, pair.1 + 1e-12, "固定 gamma 的色阶必须单调递增")
        }
        XCTAssertGreaterThan(curve.evaluate(0.5), LevelsCurveSettings().evaluate(0.5),
                             "gamma > 1 必须提亮中间调")
        XCTAssertLessThan(LevelsCurveSettings(gamma: 0.5).evaluate(0.5),
                          LevelsCurveSettings().evaluate(0.5),
                          "gamma < 1 必须压暗中间调")

        var settings = LevelsSettings()
        settings.rgb = LevelsCurveSettings(blackPoint: 0.08, whitePoint: 0.92, gamma: 1.4)
        settings.red = LevelsCurveSettings(blackPoint: 0.2, whitePoint: 0.8, gamma: 0.8)
        let source = SIMD3<Double>(0.62, 0.41, 0.28)
        let output = LevelsEngine.evaluate(encodedRGB: source, settings: settings)
        let afterMaster = settings.rgb.evaluate(source.x)
        XCTAssertEqual(output.x, settings.red.evaluate(afterMaster), accuracy: 1e-12,
                       "必须先应用主通道，再应用红通道")
        XCTAssertEqual(output.y, settings.green.evaluate(settings.rgb.evaluate(source.y)),
                       accuracy: 1e-12)
        XCTAssertEqual(output.z, settings.blue.evaluate(settings.rgb.evaluate(source.z)),
                       accuracy: 1e-12)
    }

    func testLevelsRejectInvalidValues() {
        let invalidCurves = [
            LevelsCurveSettings(blackPoint: -0.01),
            LevelsCurveSettings(blackPoint: 0.26),
            LevelsCurveSettings(whitePoint: 0.74),
            LevelsCurveSettings(whitePoint: 1.01),
            LevelsCurveSettings(gamma: 0.19),
            LevelsCurveSettings(gamma: 5.01),
            LevelsCurveSettings(blackPoint: 0.2, whitePoint: 0.1),
            LevelsCurveSettings(gamma: .nan)
        ]
        for curve in invalidCurves {
            XCTAssertThrowsError(try LevelsSettings(rgb: curve).validate(),
                                 "非法色阶必须拒绝：\(curve)")
        }
    }

    // MARK: - Selective color

    func testSelectiveColorSingleBandDirectionsAndChromaticProtection() {
        let source = SIMD3<Double>(0.55, 0.12, 0.08)
        let weights = SelectiveColorEngine.bandWeights(rgb: source)
        XCTAssertGreaterThan(weights[.red] ?? 0, 0.9, "测试像素必须落在红色带中心附近")
        let baseline = SelectiveColorEngine.evaluate(rgb: source,
                                                     settings: SelectiveColorSettings())

        var cyan = SelectiveColorSettings()
        cyan.red.cyan = 0.35
        let cyanOutput = SelectiveColorEngine.evaluate(rgb: source, settings: cyan)
        XCTAssertLessThan(cyanOutput.x, baseline.x - 1e-4,
                          "红带增加青色必须降低红通道")

        var magenta = SelectiveColorSettings()
        magenta.red.magenta = 0.35
        let magentaOutput = SelectiveColorEngine.evaluate(rgb: source, settings: magenta)
        XCTAssertLessThan(magentaOutput.y, baseline.y - 1e-4,
                          "红带增加洋红必须降低绿通道")

        var yellow = SelectiveColorSettings()
        yellow.red.yellow = 0.35
        let yellowOutput = SelectiveColorEngine.evaluate(rgb: source, settings: yellow)
        XCTAssertLessThan(yellowOutput.z, baseline.z - 1e-4,
                          "红带增加黄色必须降低蓝通道")

        var black = SelectiveColorSettings()
        black.red.black = 0.25
        let blackOutput = SelectiveColorEngine.evaluate(rgb: source, settings: black)
        XCTAssertLessThan(blackOutput.x, baseline.x)
        XCTAssertLessThan(blackOutput.y, baseline.y)
        XCTAssertLessThan(blackOutput.z, baseline.z)

        var blueBand = SelectiveColorSettings()
        blueBand.blue.cyan = 1
        blueBand.blue.magenta = 1
        blueBand.blue.yellow = 1
        let blueOutput = SelectiveColorEngine.evaluate(rgb: source, settings: blueBand)
        XCTAssertEqual(blueOutput.x, baseline.x, accuracy: 1e-9,
                       "蓝色带不得误伤红色像素")
        XCTAssertEqual(blueOutput.y, baseline.y, accuracy: 1e-9)
        XCTAssertEqual(blueOutput.z, baseline.z, accuracy: 1e-9)
    }

    func testSelectiveColorProtectsNeutralPixels() {
        let gray = SIMD3<Double>(repeating: 0.25)
        let neutralWeights = SelectiveColorEngine.bandWeights(rgb: gray)
        for band in SelectiveColorBand.allCases where band.isChromatic {
            XCTAssertEqual(neutralWeights[band] ?? -1, 0, accuracy: 1e-12,
                           "中性灰不得获得彩色带权重")
        }

        var settings = SelectiveColorSettings()
        settings.red.cyan = 1
        settings.yellow.magenta = 1
        settings.green.yellow = 1
        settings.cyan.black = 1
        settings.blue.cyan = 1
        settings.magenta.magenta = 1
        let output = SelectiveColorEngine.evaluate(rgb: gray, settings: settings)
        XCTAssertEqual(output.x, gray.x, accuracy: 1e-9)
        XCTAssertEqual(output.y, gray.y, accuracy: 1e-9)
        XCTAssertEqual(output.z, gray.z, accuracy: 1e-9)
    }

    func testSelectiveColorRejectsOutOfRangeValues() {
        var settings = SelectiveColorSettings()
        settings.blue.cyan = 1.01
        XCTAssertThrowsError(try settings.validate())
        settings = SelectiveColorSettings()
        settings.white.black = -1.01
        XCTAssertThrowsError(try settings.validate())
        settings = SelectiveColorSettings()
        settings.neutral.yellow = .nan
        XCTAssertThrowsError(try settings.validate())
    }

    // MARK: - Calibration

    func testCalibrationHueDirectionIsPrimarySelective() {
        var red = CalibrationSettings()
        red.red.hue = 1
        let redBefore = oklab(SIMD3<Double>(1, 0, 0))
        let redAfter = oklab(CalibrationEngine.evaluate(rgb: SIMD3<Double>(1, 0, 0), settings: red))
        XCTAssertGreaterThan(redAfter.hue - redBefore.hue, 5,
                             "红色原色 +色相必须向黄方向旋转")

        var green = CalibrationSettings()
        green.green.hue = 1
        let greenBefore = oklab(SIMD3<Double>(0, 1, 0))
        let greenAfter = oklab(CalibrationEngine.evaluate(rgb: SIMD3<Double>(0, 1, 0), settings: green))
        XCTAssertGreaterThan(greenAfter.hue - greenBefore.hue, 5,
                             "绿色原色 +色相必须向青方向旋转")

        var blue = CalibrationSettings()
        blue.blue.hue = 1
        let blueBefore = oklab(SIMD3<Double>(0, 0, 1))
        let blueAfter = oklab(CalibrationEngine.evaluate(rgb: SIMD3<Double>(0, 0, 1), settings: blue))
        XCTAssertGreaterThan(blueAfter.hue - blueBefore.hue, 5,
                             "蓝色原色 +色相必须向洋红方向旋转")

        let untouched = CalibrationEngine.evaluate(rgb: SIMD3<Double>(0, 1, 0), settings: red)
        XCTAssertEqual(untouched.x, 0, accuracy: 1e-6)
        XCTAssertEqual(untouched.y, 1, accuracy: 1e-6)
        XCTAssertEqual(untouched.z, 0, accuracy: 1e-6,
                       "红色原色校准不得改变纯绿色")
    }

    func testCalibrationSaturationIsMonotonicAndBoundaryNeutral() {
        let source = SIMD3<Double>(0.45, 0.12, 0.08)
        let chromas = [-0.8, -0.4, 0, 0.4, 0.8].map { value -> Double in
            var settings = CalibrationSettings()
            settings.red.saturation = value
            return oklab(CalibrationEngine.evaluate(rgb: source, settings: settings)).chroma
        }
        for pair in zip(chromas, chromas.dropFirst()) {
            XCTAssertLessThan(pair.0, pair.1, "红色原色饱和度必须单调提高彩度")
        }

        var extremes = CalibrationSettings()
        extremes.red = CalibrationPrimaryAdjustment(hue: 1, saturation: 1)
        extremes.green = CalibrationPrimaryAdjustment(hue: 1, saturation: 1)
        extremes.blue = CalibrationPrimaryAdjustment(hue: 1, saturation: 1)
        let gray = SIMD3<Double>(repeating: 0.35)
        let grayOutput = CalibrationEngine.evaluate(rgb: gray, settings: extremes)
        XCTAssertEqual(grayOutput.x, gray.x, accuracy: 1e-6)
        XCTAssertEqual(grayOutput.y, gray.y, accuracy: 1e-6)
        XCTAssertEqual(grayOutput.z, gray.z, accuracy: 1e-6)
    }

    func testCalibrationRejectsOutOfRangeValues() {
        var settings = CalibrationSettings()
        settings.red.hue = 1.01
        XCTAssertThrowsError(try settings.validate())
        settings = CalibrationSettings()
        settings.green.saturation = -1.01
        XCTAssertThrowsError(try settings.validate())
        settings = CalibrationSettings()
        settings.blue.hue = .infinity
        XCTAssertThrowsError(try settings.validate())
    }

    // MARK: - JSON and version gates

    func testGradeToolsJSONRoundTrip() throws {
        let settings = GradeToolsSettings(
            levels: LevelsSettings(rgb: LevelsCurveSettings(blackPoint: 0.05,
                                                            whitePoint: 0.94,
                                                            gamma: 1.3)),
            selectiveColor: {
                var value = SelectiveColorSettings()
                value.red.cyan = 0.2
                value.neutral.black = -0.1
                return value
            }(),
            calibration: {
                var value = CalibrationSettings()
                value.blue.hue = -0.35
                value.green.saturation = 0.25
                return value
            }()
        )
        let data = try JSONEncoder().encode(settings)
        XCTAssertEqual(try JSONDecoder().decode(GradeToolsSettings.self, from: data), settings)
    }

    func testVersion33RejectsNonNeutralGradeToolsAndVersion34Accepts() throws {
        var adjustments = AdjustmentSettings()
        adjustments.gradeTools = GradeToolsSettings(
            levels: LevelsSettings(rgb: LevelsCurveSettings(blackPoint: 0.1,
                                                            whitePoint: 0.9,
                                                            gamma: 1.4)))

        var version33 = Recipe(adjustments: adjustments)
        version33.version = 33
        XCTAssertThrowsError(try version33.validateVersion())

        var version34 = Recipe(adjustments: adjustments)
        version34.version = 34
        XCTAssertNoThrow(try version34.validateVersion())

        let automatic = AutomaticBatchRecipe(styleID: "balanced",
                                             baseline: adjustments,
                                             referenceSettings: AdjustmentSettings())
        var automaticV33 = Recipe()
        automaticV33.version = 33
        automaticV33.automatic = automatic
        XCTAssertThrowsError(try automaticV33.validateVersion(),
                             "automatic.baseline 中的非中性 gradeTools 也必须要求 v34")

        var reference = AdjustmentSettings()
        reference.gradeTools = GradeToolsSettings(
            calibration: {
                var value = CalibrationSettings()
                value.red.hue = 0.2
                return value
            }())
        var referenceV33 = Recipe(adjustments: AdjustmentSettings(),
                                  automatic: AutomaticBatchRecipe(
                                    styleID: "balanced",
                                    baseline: AdjustmentSettings(),
                                    referenceSettings: reference))
        referenceV33.version = 33
        XCTAssertThrowsError(try referenceV33.validateVersion(),
                             "automatic.referenceSettings 中的非中性 gradeTools 也必须要求 v34")
    }

    func testOldRecipeDecodesWithoutGradeTools() throws {
        let encoded = try JSONEncoder().encode(Recipe(adjustments: AdjustmentSettings()))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let adjustmentsObject = try XCTUnwrap(object["adjustments"] as? [String: Any])
        XCTAssertNil(adjustmentsObject["gradeTools"], "旧配方不应凭空产生 gradeTools")

        let decoded = try JSONDecoder().decode(Recipe.self, from: encoded)
        XCTAssertNil(decoded.adjustments.gradeTools)
        XCTAssertNoThrow(try decoded.validateVersion())
    }

    func testRequiredRecipeVersionIs34ForNonNeutralGradeTools() {
        var adjustments = AdjustmentSettings()
        adjustments.gradeTools = GradeToolsSettings(
            selectiveColor: {
                var value = SelectiveColorSettings()
                value.yellow.yellow = 0.1
                return value
            }())
        XCTAssertEqual(PhotoEngine.requiredRecipeVersion(adjustments: adjustments, automatic: nil), 34)

        var automaticAdjustments = AdjustmentSettings()
        automaticAdjustments.gradeTools = GradeToolsSettings(
            calibration: {
                var value = CalibrationSettings()
                value.blue.saturation = -0.2
                return value
            }())
        let automatic = AutomaticBatchRecipe(styleID: "balanced",
                                             baseline: AdjustmentSettings(),
                                             referenceSettings: automaticAdjustments)
        XCTAssertEqual(PhotoEngine.requiredRecipeVersion(adjustments: AdjustmentSettings(),
                                                         automatic: automatic), 34)

        let neutral = AdjustmentSettings()
        XCTAssertEqual(PhotoEngine.requiredRecipeVersion(adjustments: neutral, automatic: nil), 9)
    }

    // MARK: - Pipeline report and GPU/CPU agreement

    func testPipelineReportsGradeStagesInDocumentedOrder() throws {
        var settings = AdjustmentSettings()
        settings.gradeTools = GradeToolsSettings(
            levels: LevelsSettings(rgb: LevelsCurveSettings(blackPoint: 0.08,
                                                            whitePoint: 0.92,
                                                            gamma: 1.2)),
            selectiveColor: {
                var value = SelectiveColorSettings()
                value.red.cyan = 0.1
                return value
            }(),
            calibration: {
                var value = CalibrationSettings()
                value.red.hue = 0.1
                return value
            }()
        )
        let image = solidImage(linearRGB: (0.55, 0.12, 0.08),
                               extent: CGRect(x: 0, y: 0, width: 12, height: 12))
        let output = try Self.engine.process(image, settings: settings, lut: nil)
        XCTAssertEqual(output.report.colorTools?.stages,
                       ["levels", "selectiveColor", "calibration"])
    }

    func testGPUPipelineMatchesPureEvaluation() throws {
        let source = SIMD3<Double>(0.45, 0.14, 0.10)
        let levels = LevelsSettings(rgb: LevelsCurveSettings(blackPoint: 0.04,
                                                             whitePoint: 0.96,
                                                             gamma: 1.25))
        var selective = SelectiveColorSettings()
        selective.red.cyan = 0.18
        selective.red.black = 0.05
        var calibration = CalibrationSettings()
        calibration.red.hue = 0.2
        calibration.red.saturation = 0.15
        let settings = GradeToolsSettings(levels: levels,
                                          selectiveColor: selective,
                                          calibration: calibration)

        let pureLevels = LevelsEngine.evaluate(rgb: source, settings: levels)
        let pureSelective = SelectiveColorEngine.evaluate(rgb: pureLevels, settings: selective)
        let pure = CalibrationEngine.evaluate(rgb: pureSelective, settings: calibration)

        let image = solidImage(linearRGB: (source.x, source.y, source.z),
                               extent: CGRect(x: 0, y: 0, width: 8, height: 8))
        let output = try GradeToolsEngine.apply(settings, to: image)
        let rendered = try pixel(output, x: 4, y: 4)
        XCTAssertEqual(rendered[0], Float(pure.x), accuracy: 0.004)
        XCTAssertEqual(rendered[1], Float(pure.y), accuracy: 0.004)
        XCTAssertEqual(rendered[2], Float(pure.z), accuracy: 0.004)
    }

    // MARK: - Fixtures

    private func solidImage(linearRGB: (Double, Double, Double), extent: CGRect) -> CIImage {
        CIImage(color: CIColor(red: linearRGB.0, green: linearRGB.1, blue: linearRGB.2,
                               alpha: 1, colorSpace: Self.colorSpace)!)
            .cropped(to: extent)
    }

    private func pixel(_ image: CIImage, x: Int, y: Int) throws -> [Float] {
        var values = [Float](repeating: 0, count: 4)
        values.withUnsafeMutableBytes { buffer in
            Self.context.render(image, toBitmap: buffer.baseAddress!,
                                rowBytes: 4 * MemoryLayout<Float>.stride,
                                bounds: CGRect(x: x, y: y, width: 1, height: 1),
                                format: .RGBAf, colorSpace: Self.colorSpace)
        }
        return values
    }

    private func oklab(_ rgb: SIMD3<Double>) -> (L: Double, chroma: Double, hue: Double) {
        func root(_ value: Double) -> Double {
            copysign(pow(abs(value), 1.0 / 3.0), value)
        }
        let l = root(0.4122214708 * rgb.x + 0.5363325363 * rgb.y + 0.0514459929 * rgb.z)
        let m = root(0.2119034982 * rgb.x + 0.6806995451 * rgb.y + 0.1073969566 * rgb.z)
        let s = root(0.0883024619 * rgb.x + 0.2817188376 * rgb.y + 0.6299787005 * rgb.z)
        let lightness = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let b = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        var hue = atan2(b, a) * 180 / .pi
        if hue < 0 { hue += 360 }
        return (lightness, (a * a + b * b).squareRoot(), hue)
    }
}
