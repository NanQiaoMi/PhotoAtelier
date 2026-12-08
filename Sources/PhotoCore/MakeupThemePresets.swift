import Foundation

// MARK: - Theme presets

/// A named combination of the existing `MakeupSettings` controls.
///
/// Themes are a UI-side macro: they never add recipe fields and never change the
/// recipe version gate. Applying one merely writes the strengths and colours that
/// the manual sliders already expose, so old recipes remain pixel-compatible.
public enum MakeupThemePreset: String, Codable, CaseIterable, Identifiable {
    case natural
    case commute
    case retroHK
    case evening

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .natural: return "清透裸妆"
        case .commute: return "日常通勤"
        case .retroHK: return "复古港风"
        case .evening: return "夜宴"
        }
    }

    public var summary: String {
        switch self {
        case .natural:
            return "柔雾裸粉唇与轻扫腮红，保留原生肤感。"
        case .commute:
            return "低饱和玫瑰唇与利落眉形，干净有精神。"
        case .retroHK:
            return "浓郁红唇与深色眼线，九十年代胶片气场。"
        case .evening:
            return "梅子色唇与烟熏眼影，适合低光晚宴与派对照。"
        }
    }

    public var settings: MakeupSettings {
        switch self {
        case .natural:
            return MakeupSettings(
                lipColor: SRGBColor(red: 0.86, green: 0.52, blue: 0.52),
                lipIntensity: 0.32,
                browColor: SRGBColor(red: 0.36, green: 0.28, blue: 0.22),
                browDensity: 0.30,
                cheekColor: SRGBColor(red: 0.95, green: 0.66, blue: 0.62),
                cheekIntensity: 0.24,
                cheekRadius: 0.62,
                eyeshadowColor: SRGBColor(red: 0.72, green: 0.58, blue: 0.52),
                eyeshadowIntensity: 0.18,
                eyelinerColor: SRGBColor(red: 0.20, green: 0.16, blue: 0.14),
                eyelinerIntensity: 0.20,
                eyelashIntensity: 0.18,
                irisColor: SRGBColor(red: 0.44, green: 0.33, blue: 0.24),
                irisIntensity: 0.10,
                catchlightIntensity: 0.30,
                highlightIntensity: 0.28,
                contourIntensity: 0.16)
        case .commute:
            return MakeupSettings(
                lipColor: SRGBColor(red: 0.80, green: 0.38, blue: 0.40),
                lipIntensity: 0.52,
                browColor: SRGBColor(red: 0.26, green: 0.20, blue: 0.16),
                browDensity: 0.52,
                cheekColor: SRGBColor(red: 0.91, green: 0.55, blue: 0.52),
                cheekIntensity: 0.38,
                cheekRadius: 0.55,
                eyeshadowColor: SRGBColor(red: 0.58, green: 0.44, blue: 0.42),
                eyeshadowIntensity: 0.34,
                eyelinerColor: SRGBColor(red: 0.14, green: 0.12, blue: 0.11),
                eyelinerIntensity: 0.42,
                eyelashIntensity: 0.32,
                irisColor: SRGBColor(red: 0.38, green: 0.28, blue: 0.20),
                irisIntensity: 0.16,
                catchlightIntensity: 0.40,
                highlightIntensity: 0.38,
                contourIntensity: 0.30)
        case .retroHK:
            return MakeupSettings(
                lipColor: SRGBColor(red: 0.66, green: 0.12, blue: 0.18),
                lipIntensity: 0.78,
                browColor: SRGBColor(red: 0.17, green: 0.12, blue: 0.10),
                browDensity: 0.74,
                cheekColor: SRGBColor(red: 0.83, green: 0.42, blue: 0.36),
                cheekIntensity: 0.50,
                cheekRadius: 0.48,
                eyeshadowColor: SRGBColor(red: 0.52, green: 0.28, blue: 0.24),
                eyeshadowIntensity: 0.58,
                eyelinerColor: SRGBColor(red: 0.08, green: 0.06, blue: 0.06),
                eyelinerIntensity: 0.68,
                eyelashIntensity: 0.62,
                irisColor: SRGBColor(red: 0.33, green: 0.21, blue: 0.13),
                irisIntensity: 0.26,
                catchlightIntensity: 0.52,
                highlightIntensity: 0.45,
                contourIntensity: 0.55)
        case .evening:
            return MakeupSettings(
                lipColor: SRGBColor(red: 0.52, green: 0.10, blue: 0.24),
                lipIntensity: 0.82,
                browColor: SRGBColor(red: 0.14, green: 0.11, blue: 0.12),
                browDensity: 0.66,
                cheekColor: SRGBColor(red: 0.78, green: 0.32, blue: 0.42),
                cheekIntensity: 0.48,
                cheekRadius: 0.42,
                eyeshadowColor: SRGBColor(red: 0.38, green: 0.23, blue: 0.38),
                eyeshadowIntensity: 0.68,
                eyelinerColor: SRGBColor(red: 0.05, green: 0.04, blue: 0.06),
                eyelinerIntensity: 0.80,
                eyelashIntensity: 0.72,
                irisColor: SRGBColor(red: 0.30, green: 0.18, blue: 0.16),
                irisIntensity: 0.32,
                catchlightIntensity: 0.66,
                highlightIntensity: 0.58,
                contourIntensity: 0.64)
        }
    }
}

// MARK: - Interpolation and matching

/// Pure helpers used by the theme UI. They only operate on existing
/// `MakeupSettings` values; no recipe storage or version gate is touched.
public enum MakeupThemeMath {
    public static func interpolated(from: MakeupSettings,
                                    to: MakeupSettings,
                                    strength: Double) -> MakeupSettings {
        let t = clampUnit(strength)
        if t == 0 { return sanitized(from) }
        if t == 1 { return sanitized(to) }
        return MakeupSettings(
            lipColor: lerpColor(from.lipColor, to.lipColor, t),
            lipIntensity: lerpUnit(from.lipIntensity, to.lipIntensity, t),
            browColor: lerpColor(from.browColor, to.browColor, t),
            browDensity: lerpUnit(from.browDensity, to.browDensity, t),
            cheekColor: lerpColor(from.cheekColor, to.cheekColor, t),
            cheekIntensity: lerpUnit(from.cheekIntensity, to.cheekIntensity, t),
            cheekRadius: clampRadius(lerp(from.cheekRadius, to.cheekRadius, t)),
            eyeshadowColor: lerpColor(from.eyeshadowColor, to.eyeshadowColor, t),
            eyeshadowIntensity: lerpUnit(from.eyeshadowIntensity, to.eyeshadowIntensity, t),
            eyelinerColor: lerpColor(from.eyelinerColor, to.eyelinerColor, t),
            eyelinerIntensity: lerpUnit(from.eyelinerIntensity, to.eyelinerIntensity, t),
            eyelashIntensity: lerpUnit(from.eyelashIntensity, to.eyelashIntensity, t),
            irisColor: lerpColor(from.irisColor, to.irisColor, t),
            irisIntensity: lerpUnit(from.irisIntensity, to.irisIntensity, t),
            catchlightIntensity: lerpUnit(from.catchlightIntensity, to.catchlightIntensity, t),
            highlightIntensity: lerpUnit(from.highlightIntensity, to.highlightIntensity, t),
            contourIntensity: lerpUnit(from.contourIntensity, to.contourIntensity, t))
    }

    /// Returns the nearest preset whose largest strength/colour-channel difference
    /// is within `tolerance` (inclusive). A tie between two themes is treated as
    /// ambiguous and returns `nil`, so a mid-way blend is not mislabelled.
    public static func match(settings: MakeupSettings,
                             tolerance: Double = 0.08) -> MakeupThemePreset? {
        guard tolerance.isFinite, tolerance >= 0 else { return nil }
        let candidates = MakeupThemePreset.allCases.compactMap {
            preset -> (preset: MakeupThemePreset, difference: Double)? in
            let difference = maximumDifference(settings, preset.settings)
            return difference <= tolerance ? (preset, difference) : nil
        }.sorted { $0.difference < $1.difference }

        guard let best = candidates.first else { return nil }
        if candidates.count > 1,
           abs(candidates[1].difference - best.difference) < 1e-9 {
            return nil
        }
        return best.preset
    }

    private static func maximumDifference(_ lhs: MakeupSettings,
                                          _ rhs: MakeupSettings) -> Double {
        let numericDifferences = [
            abs(lhs.lipIntensity - rhs.lipIntensity),
            abs(lhs.browDensity - rhs.browDensity),
            abs(lhs.cheekIntensity - rhs.cheekIntensity),
            abs(lhs.cheekRadius - rhs.cheekRadius),
            abs(lhs.eyeshadowIntensity - rhs.eyeshadowIntensity),
            abs(lhs.eyelinerIntensity - rhs.eyelinerIntensity),
            abs(lhs.eyelashIntensity - rhs.eyelashIntensity),
            abs(lhs.irisIntensity - rhs.irisIntensity),
            abs(lhs.catchlightIntensity - rhs.catchlightIntensity),
            abs(lhs.highlightIntensity - rhs.highlightIntensity),
            abs(lhs.contourIntensity - rhs.contourIntensity)
        ]
        let colorDifferences = [
            maximumChannelDifference(lhs.lipColor, rhs.lipColor),
            maximumChannelDifference(lhs.browColor, rhs.browColor),
            maximumChannelDifference(lhs.cheekColor, rhs.cheekColor),
            maximumChannelDifference(lhs.eyeshadowColor, rhs.eyeshadowColor),
            maximumChannelDifference(lhs.eyelinerColor, rhs.eyelinerColor),
            maximumChannelDifference(lhs.irisColor, rhs.irisColor)
        ]
        return max(numericDifferences.max() ?? 0, colorDifferences.max() ?? 0)
    }

    private static func maximumChannelDifference(_ lhs: SRGBColor,
                                                 _ rhs: SRGBColor) -> Double {
        max(abs(lhs.red - rhs.red), abs(lhs.green - rhs.green), abs(lhs.blue - rhs.blue))
    }

    private static func sanitized(_ settings: MakeupSettings) -> MakeupSettings {
        MakeupSettings(
            lipColor: clampColor(settings.lipColor),
            lipIntensity: clampUnit(settings.lipIntensity),
            browColor: clampColor(settings.browColor),
            browDensity: clampUnit(settings.browDensity),
            cheekColor: clampColor(settings.cheekColor),
            cheekIntensity: clampUnit(settings.cheekIntensity),
            cheekRadius: clampRadius(settings.cheekRadius),
            eyeshadowColor: clampColor(settings.eyeshadowColor),
            eyeshadowIntensity: clampUnit(settings.eyeshadowIntensity),
            eyelinerColor: clampColor(settings.eyelinerColor),
            eyelinerIntensity: clampUnit(settings.eyelinerIntensity),
            eyelashIntensity: clampUnit(settings.eyelashIntensity),
            irisColor: clampColor(settings.irisColor),
            irisIntensity: clampUnit(settings.irisIntensity),
            catchlightIntensity: clampUnit(settings.catchlightIntensity),
            highlightIntensity: clampUnit(settings.highlightIntensity),
            contourIntensity: clampUnit(settings.contourIntensity))
    }

    private static func lerp(_ from: Double, _ to: Double, _ t: Double) -> Double {
        guard from.isFinite, to.isFinite else { return 0 }
        return from + (to - from) * t
    }

    private static func lerpUnit(_ from: Double, _ to: Double, _ t: Double) -> Double {
        clampUnit(lerp(from, to, t))
    }

    private static func lerpColor(_ from: SRGBColor,
                                  _ to: SRGBColor,
                                  _ t: Double) -> SRGBColor {
        SRGBColor(red: lerpUnit(from.red, to.red, t),
                  green: lerpUnit(from.green, to.green, t),
                  blue: lerpUnit(from.blue, to.blue, t))
    }

    private static func clampUnit(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(1, max(0, value))
    }

    private static func clampRadius(_ value: Double) -> Double {
        guard value.isFinite else { return 0.5 }
        return min(1.0, max(0.2, value))
    }

    private static func clampColor(_ color: SRGBColor) -> SRGBColor {
        SRGBColor(red: clampUnit(color.red),
                  green: clampUnit(color.green),
                  blue: clampUnit(color.blue))
    }
}
