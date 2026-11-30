import Foundation
import CoreGraphics
import CoreImage
import PhotoCore

// 「多图色彩统一」验证探针：用三张带不同偏色/曝光的合成图，证明
// 1) 参考选择可解释；2) 增量有上限并如实标注截断；3) 统一后**实测**偏色与曝光的离散度下降。
//
// 运行：
//   swiftc -I <module dir> Scripts/probe_color_unification.swift -o /tmp/probe_color_unification \
//     -L <dir> -lPhotoCore
//   /tmp/probe_color_unification artifacts/m3-verify/color-unification.json

struct Check {
    let name: String
    let passed: Bool
    let detail: String
}

enum ProbeError: Error, CustomStringConvertible {
    case failed(String)
    var description: String {
        switch self { case .failed(let text): return text }
    }
}

let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "color-unification.json"
let outputURL = URL(fileURLWithPath: outputPath)

var checks: [Check] = []
func record(_ name: String, _ passed: Bool, _ detail: String) {
    checks.append(Check(name: name, passed: passed, detail: detail))
    print("\(passed ? "PASS" : "FAIL")  \(name) — \(detail)")
}

func unwrap<T>(_ value: T?, _ message: String) throws -> T {
    guard let value else { throw ProbeError.failed(message) }
    return value
}

let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

/// 合成一张「中灰场景 + 灰色色卡」：色卡提供中性候选，整体偏色由通道偏置控制。
func makeImage(label: String, base: CGFloat, warmBias: CGFloat, greenBias: CGFloat) throws -> CIImage {
    let width = 480, height = 360
    guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                 bytesPerRow: 0, space: srgb,
                                 bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
        throw ProbeError.failed("\(label) 位图创建失败")
    }
    bitmap.setFillColor(CGColor(colorSpace: srgb,
                                components: [base + warmBias, base + greenBias, base - warmBias, 1])!)
    bitmap.fill(CGRect(x: 0, y: 0, width: width, height: height))
    // 四档灰卡：给分析器足够的中性候选（低饱和像素）
    for step in 0..<4 {
        let value = base * (0.6 + CGFloat(step) * 0.25)
        bitmap.setFillColor(CGColor(colorSpace: srgb,
                                    components: [value + warmBias, value + greenBias, value - warmBias, 1])!)
        bitmap.fill(CGRect(x: 40 + step * 100, y: 40, width: 80, height: 80))
    }
    guard let image = bitmap.makeImage() else { throw ProbeError.failed("\(label) 栅格化失败") }
    return CIImage(cgImage: image)
}

struct Subject {
    let id: String
    let image: CIImage
    var metrics: PhotoAnalysisMetrics?
}

let analyzer = PhotoAnalyzer()
let engine = PhotoEngine()

var subjects: [Subject] = [
    Subject(id: "neutral-500", image: try makeImage(label: "neutral", base: 0.5,
                                                    warmBias: 0, greenBias: 0)),
    Subject(id: "warm-dark", image: try makeImage(label: "warm", base: 0.44,
                                                  warmBias: 0.008, greenBias: 0)),
    Subject(id: "cool-green-bright", image: try makeImage(label: "cool", base: 0.58,
                                                         warmBias: -0.008, greenBias: 0.008))
]

for index in subjects.indices {
    let analysis = try analyzer.analyze(image: subjects[index].image, properties: [:])
    subjects[index].metrics = analysis.metrics
    let metrics = analysis.metrics
    print(String(format: "测量 %@：EV(gray)=%.3f warm=%.4f green=%.4f neutral=%d",
                 subjects[index].id, metrics.medianExposureFrom18PercentGrayEV,
                 metrics.neutralWarmCast ?? .nan, metrics.neutralGreenCast ?? .nan,
                 metrics.neutralSampleCount))
}

let samples = try subjects.map { subject in
    UnifiedColorSample(id: subject.id, metrics: try unwrap(subject.metrics, "\(subject.id) 缺少测量"))
}
record("analysis.neutralSamples", samples.allSatisfy(\.hasUsableNeutralCast),
       "三张合成图都应提供足够中性候选：\(samples.map { "\($0.id)=\($0.neutralSampleCount)" }.joined(separator: ", "))")

let unification = MultiPhotoColorUnifier.unify(samples: samples, referenceID: "neutral-500")
record("unify.reference", unification.referenceID == "neutral-500",
       "显式参考应被采用，实际 \(unification.referenceID ?? "nil")")
record("unify.appliedAll", unification.deltas.allSatisfy(\.applied),
       "三张都有可用读数的照片都应参与")
print("报告：\(unification.summary)")

// 应用增量并实测「统一后」的离散度
func spread(_ values: [Double]) -> Double {
    guard let low = values.min(), let high = values.max() else { return 0 }
    return high - low
}

let beforeExposure = try subjects.map { try unwrap($0.metrics, "缺少测量").medianExposureFrom18PercentGrayEV }
let beforeWarm = try subjects.map { try unwrap(try unwrap($0.metrics, "缺少测量").neutralWarmCast, "缺少暖偏") }
let beforeGreen = try subjects.map { try unwrap(try unwrap($0.metrics, "缺少测量").neutralGreenCast, "缺少绿偏") }

var afterExposure: [Double] = []
var afterWarm: [Double] = []
var afterGreen: [Double] = []
for subject in subjects {
    let delta = try unwrap(unification.delta(for: subject.id), "\(subject.id) 缺少增量")
    let settings = MultiPhotoColorUnifier.apply(delta, to: AdjustmentSettings())
    let processed = try engine.process(subject.image, settings: settings, lut: nil)
    let analysis = try analyzer.analyze(image: processed.image, properties: [:])
    let metrics = analysis.metrics
    afterExposure.append(metrics.medianExposureFrom18PercentGrayEV)
    afterWarm.append(try unwrap(metrics.neutralWarmCast, "\(subject.id) 处理后缺少暖偏"))
    afterGreen.append(try unwrap(metrics.neutralGreenCast, "\(subject.id) 处理后缺少绿偏"))
}

record("unify.exposureSpread", spread(afterExposure) < spread(beforeExposure),
       String(format: "EV 极差 %.3f → %.3f", spread(beforeExposure), spread(afterExposure)))
record("unify.warmSpread", spread(afterWarm) < spread(beforeWarm),
       String(format: "暖偏极差 %.4f → %.4f", spread(beforeWarm), spread(afterWarm)))
record("unify.greenSpread", spread(afterGreen) < spread(beforeGreen),
       String(format: "绿偏极差 %.4f → %.4f", spread(beforeGreen), spread(afterGreen)))
record("unify.capsRespected",
       unification.deltas.allSatisfy {
           abs($0.exposureEV) <= MultiPhotoColorUnifier.maximumExposureDelta + 1e-9
            && abs($0.temperature) <= MultiPhotoColorUnifier.maximumTemperatureDelta + 1e-9
            && abs($0.tint) <= MultiPhotoColorUnifier.maximumTintDelta + 1e-9
       },
       "所有增量必须落在上限内")

let json: [String: Any] = [
    "schemaVersion": 1,
    "generatedAt": ISO8601DateFormatter().string(from: Date()),
    "referenceID": unification.referenceID ?? "",
    "summary": unification.summary,
    "samples": samples.map { sample -> [String: Any] in
        let exposure: Double = sample.exposureEVFromGray ?? 0
        let warm: Double = sample.warmCast ?? 0
        let green: Double = sample.greenCast ?? 0
        return ["id": sample.id, "exposureEV": exposure, "warmCast": warm,
                "greenCast": green, "neutralSamples": sample.neutralSampleCount]
    },
    "deltas": unification.deltas.map {
        ["id": $0.id, "exposureEV": $0.exposureEV, "temperature": $0.temperature,
         "tint": $0.tint, "applied": $0.applied, "clamped": $0.clamped,
         "reason": $0.reason ?? ""]
    },
    "spread": [
        "exposureBefore": spread(beforeExposure), "exposureAfter": spread(afterExposure),
        "warmBefore": spread(beforeWarm), "warmAfter": spread(afterWarm),
        "greenBefore": spread(beforeGreen), "greenAfter": spread(afterGreen)
    ],
    "checks": checks.map { ["name": $0.name, "passed": $0.passed, "detail": $0.detail] },
    "failures": checks.filter { !$0.passed }.map(\.name)
]

try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(),
                                        withIntermediateDirectories: true)
try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]).write(to: outputURL)

print("")
print("报告：\(outputURL.path)")
print("通过 \(checks.filter(\.passed).count)/\(checks.count) 项")
if let worst = checks.first(where: { !$0.passed }) {
    print("首个失败：\(worst.name) — \(worst.detail)")
    exit(1)
}
exit(0)
