import Foundation

/// 肤质预设（对照像素蛋糕「哑光 / 缎面 / 水光 + 光泽度/纹理度/清晰度」那一组）。
///
/// 这里**不新增配方字段**：预设只是把已有的四个滑杆（磨皮 `skinSmoothing`、
/// 光泽 `gloss`、纹理 `texture`、立体感 `structure`）与光影平整 `dodgeBurn`
/// 组合成一组目标值，再按「程度」从当前值向目标值插值。
///
/// 为什么这样设计：
/// 1. 版本门禁不动（保持 v33）：预设是 UI 宏，写入的是已存在的字段；
/// 2. 可解释：每个预设都能列成一行数字，用户改完还能看出「这是哑光」；
/// 3. 可逆：程度 0 = 不改变，程度 1 = 完全采用预设目标；
/// 4. 可再次编辑：套用后各滑杆仍是独立可调的普通滑杆。
public enum SkinTexturePreset: String, Codable, CaseIterable, Identifiable, Sendable {
    /// 哑光：平、少反光、纹理收敛，适合证件照与棚拍平面感。
    case matte
    /// 缎面：柔和的整体光泽，保留部分纹理，通用的商业人像质感。
    case satin
    /// 水光：高光泽、纹理更清晰，适合清新、日系、自然光人像。
    case dewy

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .matte: return "哑光"
        case .satin: return "缎面"
        case .dewy: return "水光"
        }
    }

    public var summary: String {
        switch self {
        case .matte: return "平整为主、压低光泽、纹理收敛；证件照与平面棚拍更稳。"
        case .satin: return "均匀柔光、保留纹理；通用商业人像的中间档。"
        case .dewy: return "抬光泽、留纹理、略提立体；自然光与清新风格。"
        }
    }

    /// 程度 1.0 时的目标值。工程默认值，未做真实客片视觉标定（见 docs/g-07）。
    public var target: SkinTextureTarget {
        switch self {
        case .matte:
            return SkinTextureTarget(skinSmoothing: 0.55, gloss: 0.10, texture: 0.30,
                                     structure: 0.15, dodgeBurn: 0.35)
        case .satin:
            return SkinTextureTarget(skinSmoothing: 0.40, gloss: 0.45, texture: 0.45,
                                     structure: 0.30, dodgeBurn: 0.20)
        case .dewy:
            return SkinTextureTarget(skinSmoothing: 0.30, gloss: 0.75, texture: 0.55,
                                     structure: 0.40, dodgeBurn: 0.10)
        }
    }
}

/// 一组肤质目标值，全部落在 `PortraitRefinementSettings` 的 0...1 合法区间。
public struct SkinTextureTarget: Codable, Equatable, Sendable {
    public var skinSmoothing: Double
    public var gloss: Double
    public var texture: Double
    public var structure: Double
    public var dodgeBurn: Double

    public init(skinSmoothing: Double, gloss: Double, texture: Double,
                structure: Double, dodgeBurn: Double) {
        self.skinSmoothing = skinSmoothing
        self.gloss = gloss
        self.texture = texture
        self.structure = structure
        self.dodgeBurn = dodgeBurn
    }

    public var clamped: SkinTextureTarget {
        SkinTextureTarget(skinSmoothing: Self.clamp(skinSmoothing), gloss: Self.clamp(gloss),
                          texture: Self.clamp(texture), structure: Self.clamp(structure),
                          dodgeBurn: Self.clamp(dodgeBurn))
    }

    private static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(1, max(0, value))
    }
}

/// 预设的套用与反查。
public enum SkinTexturePresets {
    /// 把预设按 `strength`（0...1）插值进现有设置：`current → current + (target − current) × strength`。
    ///
    /// - 程度 0：原样返回（不产生任何变化）；
    /// - 程度 1：完全采用预设目标；
    /// - 中间值：保留用户已有倾向的过渡。
    public static func apply(_ preset: SkinTexturePreset, strength: Double, to settings: PortraitRefinementSettings) -> PortraitRefinementSettings {
        let amount = strength.isFinite ? min(1, max(0, strength)) : 0
        guard amount > 0 else { return settings }
        let target = preset.target.clamped
        var updated = settings
        updated.skinSmoothing = blend(settings.skinSmoothing, target.skinSmoothing, amount)
        updated.gloss = blend(settings.gloss, target.gloss, amount)
        updated.texture = blend(settings.texture, target.texture, amount)
        updated.structure = blend(settings.structure, target.structure, amount)
        updated.dodgeBurn = blend(settings.dodgeBurn, target.dodgeBurn, amount)
        return updated
    }

    /// 反查：当前设置最接近哪个预设（用于 UI 高亮）。超出容差返回 nil，表示「自定义」。
    public static func match(_ settings: PortraitRefinementSettings,
                             tolerance: Double = 0.08) -> SkinTexturePreset? {
        let limit = max(0, tolerance.isFinite ? tolerance : 0.08)
        var best: (preset: SkinTexturePreset, distance: Double)?
        for preset in SkinTexturePreset.allCases {
            let target = preset.target
            let distance = [
                abs(settings.skinSmoothing - target.skinSmoothing),
                abs(settings.gloss - target.gloss),
                abs(settings.texture - target.texture),
                abs(settings.structure - target.structure),
                abs(settings.dodgeBurn - target.dodgeBurn)
            ].max() ?? .infinity
            guard distance <= limit else { continue }
            if best == nil || distance < best!.distance {
                best = (preset, distance)
            }
        }
        return best?.preset
    }

    private static func blend(_ current: Double, _ target: Double, _ amount: Double) -> Double {
        let base = current.isFinite ? min(1, max(0, current)) : 0
        return min(1, max(0, base + (target - base) * amount))
    }
}
