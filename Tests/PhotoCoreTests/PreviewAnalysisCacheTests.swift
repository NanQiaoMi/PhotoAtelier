import CoreImage
import XCTest
@testable import PhotoCore

final class PreviewAnalysisCacheTests: XCTestCase {
    func testCacheReturnsStoredFacesForMatchingScopeAndKey() {
        let cache = PreviewAnalysisCache()
        var settings = AdjustmentSettings()
        settings.exposureEV = 0.4
        let key = PreviewAnalysisCache.primaryKey(settings)
        let face = FaceLandmarkSet(
            boundingBox: CGRect(x: 0.2, y: 0.2, width: 0.3, height: 0.3),
            confidence: 0.97)
        cache.store([face], for: .primary, key: key)

        XCTAssertEqual(cache.faces(for: .primary, key: key), [face])
        XCTAssertNil(cache.faces(for: .liquify, key: key),
                     "scopes must not leak into one another")
        XCTAssertNil(cache.faces(for: .primary, key: PreviewAnalysisCache.primaryKey(AdjustmentSettings())))

        cache.reset()
        XCTAssertNil(cache.faces(for: .primary, key: key))
    }

    func testEmptyDetectionIsCachedToo() {
        let cache = PreviewAnalysisCache()
        let key = PreviewAnalysisCache.primaryKey(AdjustmentSettings())
        cache.store([], for: .primary, key: key)
        XCTAssertEqual(cache.faces(for: .primary, key: key), [])
    }

    func testPrimaryKeyIgnoresPortraitStrengthButTracksDetectionInputs() {
        let base = AdjustmentSettings()
        let baseKey = PreviewAnalysisCache.primaryKey(base)

        var portrait = base
        portrait.portrait = PortraitRefinementSettings(skinSmoothing: 0.8)
        XCTAssertEqual(PreviewAnalysisCache.primaryKey(portrait), baseKey,
                       "portrait runs after detection and must not cold-start Vision")

        var tone = base
        tone.exposureEV = 0.3
        XCTAssertNotEqual(PreviewAnalysisCache.primaryKey(tone), baseKey)

        var geometry = base
        geometry.rotationDegrees = 4
        XCTAssertNotEqual(PreviewAnalysisCache.primaryKey(geometry), baseKey)

        var colorTools = base
        var curves = ColorCurveSettings()
        curves.luminance = [CurveControlPoint(x: 0, y: 0),
                            CurveControlPoint(x: 0.5, y: 0.6),
                            CurveControlPoint(x: 1, y: 1)]
        colorTools.colorTools = ColorToolsSettings(curves: curves)
        XCTAssertNotEqual(PreviewAnalysisCache.primaryKey(colorTools), baseKey)
        XCTAssertEqual(PreviewAnalysisCache.liquifyKey(colorTools),
                       PreviewAnalysisCache.liquifyKey(base),
                       "color tools run after the liquify detector")

        var lens = base
        lens.lensEffects = LensEffectsSettings(vignetteAmount: 0.4)
        XCTAssertNotEqual(PreviewAnalysisCache.primaryKey(lens), baseKey)
        XCTAssertEqual(PreviewAnalysisCache.liquifyKey(lens),
                       PreviewAnalysisCache.liquifyKey(base))

        var liquify = base
        liquify.liquify = FaceReshapeSettings(
            parameters: FaceReshapeParameters(slimFace: 0.7))
        XCTAssertNotEqual(PreviewAnalysisCache.primaryKey(liquify), baseKey)
        XCTAssertEqual(PreviewAnalysisCache.liquifyKey(liquify),
                       PreviewAnalysisCache.liquifyKey(base),
                       "changing the reshape itself does not change the face detector input")
    }

    func testPrimaryKeyTracksMakeupAndMultiPersonOnlyAsBooleans() {
        let base = AdjustmentSettings()
        let baseKey = PreviewAnalysisCache.primaryKey(base)

        var lightMakeup = base
        lightMakeup.makeup = MakeupSettings(lipIntensity: 0.2)
        var strongMakeup = base
        strongMakeup.makeup = MakeupSettings(lipIntensity: 0.9)
        XCTAssertNotEqual(PreviewAnalysisCache.primaryKey(lightMakeup), baseKey,
                          "make-up raises the detector face limit")
        XCTAssertEqual(PreviewAnalysisCache.primaryKey(lightMakeup),
                       PreviewAnalysisCache.primaryKey(strongMakeup),
                       "make-up strength does not change the detector input")

        var multi = base
        multi.multiPerson = MultiPersonSettings(enabled: true, unifySkinTone: 0.5)
        XCTAssertNotEqual(PreviewAnalysisCache.primaryKey(multi), baseKey)
        var strongerMulti = base
        strongerMulti.multiPerson = MultiPersonSettings(enabled: true, unifySkinTone: 0.9)
        XCTAssertEqual(PreviewAnalysisCache.primaryKey(multi),
                       PreviewAnalysisCache.primaryKey(strongerMulti),
                       "multi-person strength does not change the detector input")
    }
}
