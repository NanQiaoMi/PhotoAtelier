import XCTest
import Foundation
@testable import PhotoCore

/// 肤质预设（哑光/缎面/水光）的数值契约：不改配方字段、程度可插值、可反查、可再编辑。
final class SkinTexturePresetTests: XCTestCase {
    func testZeroStrengthIsIdentity() {
        var settings = PortraitRefinementSettings()
        settings.skinSmoothing = 0.2
        settings.gloss = 0.7
        settings.texture = 0.9
        settings.structure = 0.1
        settings.dodgeBurn = 0.5
        for preset in SkinTexturePreset.allCases {
            XCTAssertEqual(SkinTexturePresets.apply(preset, strength: 0, to: settings), settings,
                           "\(preset.title) 在程度 0 时不得改变任何字段")
        }
    }

    func testFullStrengthReachesTarget() {
        let settings = PortraitRefinementSettings()
        for preset in SkinTexturePreset.allCases {
            let applied = SkinTexturePresets.apply(preset, strength: 1, to: settings)
            let target = preset.target
            XCTAssertEqual(applied.skinSmoothing, target.skinSmoothing, accuracy: 1e-12)
            XCTAssertEqual(applied.gloss, target.gloss, accuracy: 1e-12)
            XCTAssertEqual(applied.texture, target.texture, accuracy: 1e-12)
            XCTAssertEqual(applied.structure, target.structure, accuracy: 1e-12)
            XCTAssertEqual(applied.dodgeBurn, target.dodgeBurn, accuracy: 1e-12)
        }
    }

    func testHalfStrengthInterpolates() {
        var settings = PortraitRefinementSettings()
        settings.gloss = 0.0
        let applied = SkinTexturePresets.apply(.dewy, strength: 0.5, to: settings)
        XCTAssertEqual(applied.gloss, SkinTexturePreset.dewy.target.gloss * 0.5, accuracy: 1e-12)
    }

    func testMatteIsFlatterAndDewyIsGlossier() {
        // 相对关系比绝对值更稳：不依赖视觉标定也应当成立。
        let matte = SkinTexturePreset.matte.target
        let dewy = SkinTexturePreset.dewy.target
        XCTAssertGreaterThan(matte.skinSmoothing, dewy.skinSmoothing, "哑光磨皮更重")
        XCTAssertLessThan(matte.gloss, dewy.gloss, "哑光光泽更低")
        XCTAssertLessThan(matte.texture, dewy.texture, "哑光纹理更收敛")
    }

    func testAllTargetsStayInsideLegalRange() {
        for preset in SkinTexturePreset.allCases {
            let target = preset.target
            for (name, value) in [("smoothing", target.skinSmoothing), ("gloss", target.gloss),
                                  ("texture", target.texture), ("structure", target.structure),
                                  ("dodge", target.dodgeBurn)] {
                XCTAssertTrue((0...1).contains(value), "\(preset.title) 的 \(name)=\(value) 越界")
            }
        }
    }

    func testStrengthOutsideRangeIsClamped() {
        let settings = PortraitRefinementSettings()
        let negative = SkinTexturePresets.apply(.satin, strength: -3, to: settings)
        XCTAssertEqual(negative, settings, "负程度等价于不改变")
        let over = SkinTexturePresets.apply(.satin, strength: 4, to: settings)
        XCTAssertEqual(over.gloss, SkinTexturePreset.satin.target.gloss, accuracy: 1e-12,
                       "超过 1 的程度按 1 处理")
        let nan = SkinTexturePresets.apply(.satin, strength: .nan, to: settings)
        XCTAssertEqual(nan, settings, "非有限程度不能污染设置")
    }

    func testMatchFindsAppliedPreset() {
        let settings = PortraitRefinementSettings()
        for preset in SkinTexturePreset.allCases {
            let applied = SkinTexturePresets.apply(preset, strength: 1, to: settings)
            XCTAssertEqual(SkinTexturePresets.match(applied), preset,
                           "\(preset.title) 套用后应能被反查出来")
        }
    }

    func testMatchReturnsNilForCustomSettings() {
        var settings = PortraitRefinementSettings()
        settings.skinSmoothing = 0.95
        settings.gloss = 0.95
        settings.texture = 0.95
        settings.structure = 0.95
        settings.dodgeBurn = 0.95
        XCTAssertNil(SkinTexturePresets.match(settings), "远离所有预设时应报告「自定义」而不是硬套")
    }

    func testApplyDoesNotTouchOtherPortraitFields() {
        var settings = PortraitRefinementSettings()
        settings.blemishStrength = 0.4
        settings.keepSpots = true
        settings.teethWhiten = 0.3
        settings.hairGloss = 0.2
        let applied = SkinTexturePresets.apply(.matte, strength: 1, to: settings)
        XCTAssertEqual(applied.blemishStrength, 0.4)
        XCTAssertTrue(applied.keepSpots)
        XCTAssertEqual(applied.teethWhiten, 0.3)
        XCTAssertEqual(applied.hairGloss, 0.2)
    }

    func testAppliedSettingsValidate() throws {
        var settings = PortraitRefinementSettings()
        settings.skinSmoothing = 0.93
        for preset in SkinTexturePreset.allCases {
            let applied = SkinTexturePresets.apply(preset, strength: 0.7, to: settings)
            XCTAssertNoThrow(try PortraitRefinementEngine.validate(applied),
                             "预设结果必须通过引擎的区间校验")
        }
    }

    func testReapplyingSamePresetIsIdempotentAtFullStrength() {
        let once = SkinTexturePresets.apply(.dewy, strength: 1, to: PortraitRefinementSettings())
        let twice = SkinTexturePresets.apply(.dewy, strength: 1, to: once)
        XCTAssertEqual(once, twice)
    }

    func testMatchHonorsToleranceBoundary() {
        // 只让光泽偏离缎面目标 0.08，其余字段完全对齐。
        let target = SkinTexturePreset.satin.target
        var settings = PortraitRefinementSettings()
        settings.skinSmoothing = target.skinSmoothing
        settings.gloss = target.gloss + 0.08
        settings.texture = target.texture
        settings.structure = target.structure
        settings.dodgeBurn = target.dodgeBurn

        XCTAssertEqual(SkinTexturePresets.match(settings, tolerance: 0.09), .satin,
                       "容差略宽于偏差时应命中最近预设")
        XCTAssertNil(SkinTexturePresets.match(settings, tolerance: 0.07),
                     "容差略窄于偏差时应回落到「自定义」")
    }

    func testPresetTargetsAreDistinct() {
        let targets = SkinTexturePreset.allCases.map(\.target)
        for i in targets.indices {
            for j in targets.indices where j > i {
                XCTAssertNotEqual(targets[i], targets[j],
                                  "\(SkinTexturePreset.allCases[i].title) 与 \(SkinTexturePreset.allCases[j].title) 的目标值不应相同")
            }
        }
    }
}
