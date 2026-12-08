import Foundation

// MARK: - 输入

/// 参与「多图色彩统一」的一张照片的实测数据。
///
/// 全部字段来自 `PhotoAnalyzer` 的中性候选统计，而不是拍照猜色温：
/// - `exposureEVFromGray`：实测中位亮度相对 18% 灰的 EV 差（>0 偏亮）；
/// - `warmCast`：中性候选里的 R−B 相对差（>0 偏暖）；
/// - `greenCast`：中性候选里的 G 相对差（>0 偏绿）；
/// - `neutralSampleCount`：中性候选样本数，太少时不可作为统一依据。
public struct UnifiedColorSample: Equatable, Identifiable {
    public var id: String
    public var exposureEVFromGray: Double?
    public var warmCast: Double?
    public var greenCast: Double?
    public var neutralSampleCount: Int

    public init(id: String, exposureEVFromGray: Double?, warmCast: Double?,
                greenCast: Double?, neutralSampleCount: Int) {
        self.id = id
        self.exposureEVFromGray = exposureEVFromGray
        self.warmCast = warmCast
        self.greenCast = greenCast
        self.neutralSampleCount = neutralSampleCount
    }

    public init(id: String, metrics: PhotoAnalysisMetrics) {
        self.init(id: id,
                  exposureEVFromGray: metrics.medianExposureFrom18PercentGrayEV,
                  warmCast: metrics.neutralWarmCast,
                  greenCast: metrics.neutralGreenCast,
                  neutralSampleCount: metrics.neutralSampleCount)
    }

    /// 中性候选足够多且已有双通道读数，才允许参与统一。
    public var hasUsableNeutralCast: Bool {
        warmCast != nil && greenCast != nil
            && neutralSampleCount >= MultiPhotoColorUnifier.minimumNeutralSamples
    }
}

// MARK: - 输出

/// 一张照片相对参考照片的调整增量。**只描述增量**，不写配方、不改版本门禁：
/// 调用方拿到后自行决定是否应用、是否显示、是否入清单。
public struct UnifiedColorDelta: Codable, Equatable, Identifiable {
    public var id: String
    public var exposureEV: Double
    public var temperature: Double
    public var tint: Double
    /// `false` 表示这张照片没有可用读数（或缺参考），此时三个增量都为 0 并给出原因。
    public var applied: Bool
    public var reason: String?
    /// 被上限截断的通道名（`exposure` / `temperature` / `tint`）。
    public var clamped: [String]
}

/// 一次统一过程的结果，可直接进批次清单或 UI 报告。
public struct MultiPhotoColorUnification: Codable, Equatable {
    public var referenceID: String?
    public var deltas: [UnifiedColorDelta]
    public var summary: String

    public func delta(for id: String) -> UnifiedColorDelta? {
        deltas.first { $0.id == id }
    }
}

// MARK: - 统一器

/// 多图色彩统一（对照像素蛋糕「多图色彩统一 / AI 肤色统一」的本地可验证实现）。
///
/// 设计原则（与人像模块一致的「相对判据」）：
/// 1. **不做绝对色温推断**：只用「相对参考照片的中性候选偏差」，因此不需要知道光源类型；
/// 2. **有上限**：EV ±0.35、色温 ±0.25、色调 ±0.2（均为 `AdjustmentSettings` 归一单位），
///    避免把夜景强行拉成白天；
/// 3. **可解释**：每张照片要么有可用读数，要么明确写「中性候选不足 / 无读数」；
/// 4. **不改配方**：返回增量，由调用方叠加到该照片现有设置上（`apply`）。
public enum MultiPhotoColorUnifier {
    /// 曝光增量上限（EV）。超过这个幅度已不是「统一」，而是重新曝光。
    public static let maximumExposureDelta = 0.35
    /// 色温增量上限（归一滑杆单位）。
    public static let maximumTemperatureDelta = 0.25
    /// 色调增量上限（归一滑杆单位）。
    public static let maximumTintDelta = 0.20
    /// 中性候选偏暖量 → 色温滑杆的换算比例。工程默认值，见 `Scripts/probe_color_unification.swift` 的实测。
    public static let normalizedTemperaturePerWarmCast = 3.0
    /// 中性候选偏绿量 → 色调滑杆的换算比例。
    public static let normalizedTintPerGreenCast = 3.0
    /// 低于这个中性候选数就不作依据（与 `PhotoAnalyzer` 的可靠性口径一致）。
    public static let minimumNeutralSamples = 8

    /// 选参考：显式指定优先；否则取中性候选最多的样本（并列时按 id 稳定排序）。
    public static func referenceSample(in samples: [UnifiedColorSample],
                                       referenceID: String? = nil) -> UnifiedColorSample? {
        if let referenceID, let explicit = samples.first(where: { $0.id == referenceID }) {
            return explicit
        }
        let usable = samples.filter(\.hasUsableNeutralCast)
        let pool = usable.isEmpty ? samples : usable
        return pool.min { lhs, rhs in
            lhs.neutralSampleCount == rhs.neutralSampleCount
                ? lhs.id < rhs.id
                : lhs.neutralSampleCount > rhs.neutralSampleCount
        }
    }

    /// 计算每张照片相对参考的增量。参考照片自身的增量为 0（`applied == true`）。
    public static func unify(samples: [UnifiedColorSample],
                             referenceID: String? = nil) -> MultiPhotoColorUnification {
        guard !samples.isEmpty else {
            return MultiPhotoColorUnification(referenceID: nil, deltas: [],
                                              summary: "没有可统一的照片。")
        }
        let reference = referenceSample(in: samples, referenceID: referenceID)
        guard let reference, let refWarm = reference.warmCast, let refGreen = reference.greenCast,
              reference.hasUsableNeutralCast else {
            return MultiPhotoColorUnification(
                referenceID: reference?.id,
                deltas: samples.map {
                    UnifiedColorDelta(id: $0.id, exposureEV: 0, temperature: 0, tint: 0,
                                      applied: false,
                                      reason: "参考照片没有可用中性读数（样本 \($0.neutralSampleCount)），未做统一。",
                                      clamped: [])
                },
                summary: "参考照片缺少可靠中性读数，按原样保留全部照片。")
        }

        var deltas: [UnifiedColorDelta] = []
        var skipped = 0
        for sample in samples {
            if sample.id == reference.id {
                deltas.append(UnifiedColorDelta(id: sample.id, exposureEV: 0, temperature: 0, tint: 0,
                                                applied: true, reason: "参考照片", clamped: []))
                continue
            }
            guard sample.hasUsableNeutralCast, let warm = sample.warmCast, let green = sample.greenCast else {
                skipped += 1
                deltas.append(UnifiedColorDelta(
                    id: sample.id, exposureEV: 0, temperature: 0, tint: 0, applied: false,
                    reason: "中性候选不足（\(sample.neutralSampleCount) < \(minimumNeutralSamples)），未参与统一。",
                    clamped: []))
                continue
            }
            var clamped: [String] = []
            // 比参考更亮 → 压回去；比参考更暖 → 降色温（滑杆正方向为暖）。
            var exposure = 0.0
            if let value = sample.exposureEVFromGray, let refValue = reference.exposureEVFromGray {
                exposure = refValue - value
                if abs(exposure) > maximumExposureDelta {
                    exposure = exposure > 0 ? maximumExposureDelta : -maximumExposureDelta
                    clamped.append("exposure")
                }
            }
            var temperature = -(warm - refWarm) * normalizedTemperaturePerWarmCast
            if abs(temperature) > maximumTemperatureDelta {
                temperature = temperature > 0 ? maximumTemperatureDelta : -maximumTemperatureDelta
                clamped.append("temperature")
            }
            var tint = -(green - refGreen) * normalizedTintPerGreenCast
            if abs(tint) > maximumTintDelta {
                tint = tint > 0 ? maximumTintDelta : -maximumTintDelta
                clamped.append("tint")
            }
            deltas.append(UnifiedColorDelta(id: sample.id, exposureEV: exposure,
                                            temperature: temperature, tint: tint,
                                            applied: true, reason: nil, clamped: clamped))
        }

        let appliedCount = deltas.filter(\.applied).count
        let summary = String(
            format: "参考「%@」：已统一 %d/%d 张，跳过 %d 张（中性候选不足）；上限 EV±%.2f / 色温±%.2f / 色调±%.2f；截断 %d 次。",
            reference.id, appliedCount, samples.count, skipped,
            maximumExposureDelta, maximumTemperatureDelta, maximumTintDelta,
            deltas.reduce(0) { $0 + $1.clamped.count })
        return MultiPhotoColorUnification(referenceID: reference.id, deltas: deltas, summary: summary)
    }

    /// 把增量叠加到照片现有设置上（并把色温/色调夹回滑杆合法范围）。
    public static func apply(_ delta: UnifiedColorDelta, to settings: AdjustmentSettings) -> AdjustmentSettings {
        guard delta.applied else { return settings }
        var updated = settings
        updated.exposureEV += delta.exposureEV
        updated.temperature = clamp(updated.temperature + delta.temperature)
        updated.tint = clamp(updated.tint + delta.tint)
        return updated
    }

    private static func clamp(_ value: Double) -> Double {
        min(1, max(-1, value))
    }
}
