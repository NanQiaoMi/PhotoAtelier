import Foundation
import CoreGraphics
import CoreImage
@testable import PhotoCore

// P4-3 验证探针：共享 CIContext 的收益与不变量。
//
// 证明三件事：
// 1. 单次 `CIContext` 创建确实是毫秒级固定成本（这是被移除的开销）；
// 2. 依赖它的测量函数（天空占比）调用 N 次，共享上下文创建计数 **不增长**；
// 3. 共享后测量结果仍正确、可重复（合成天空图的上半区）。
//
// 运行（需要 -enable-testing 编译的 PhotoCore 模块）：
//   swiftc -I <module dir> -I <modulemap dir> Scripts/probe_context_reuse.swift \
//     -L <dir> -lPhotoCore -o /tmp/probe_context_reuse
//   /tmp/probe_context_reuse artifacts/p4-3-verify/context-reuse.json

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

let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "context-reuse.json"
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

func median(_ values: [Double]) -> Double {
    let sorted = values.sorted()
    guard !sorted.isEmpty else { return 0 }
    return sorted[sorted.count / 2]
}

let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!

// MARK: - 1. 创建成本（被移除的开销）

var creationMilliseconds: [Double] = []
var scratch: [CIContext] = []
for _ in 0..<12 {
    let start = DispatchTime.now().uptimeNanoseconds
    let context = CIContext(options: [
        .workingColorSpace: linear, .outputColorSpace: linear,
        .workingFormat: CIFormat.RGBAf, .cacheIntermediates: false
    ])
    let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    creationMilliseconds.append(elapsed)
    scratch.append(context)   // keep alive so ARC cannot elide construction
}
let creationMedian = median(creationMilliseconds)
record("context.creationCost", creationMedian > 0.05,
       String(format: "单次 CIContext 创建中位 %.2fms（%d 次采样）", creationMedian, creationMilliseconds.count))
_ = scratch.count

// MARK: - 2. 合成天空图（上半天蓝，下半天暗）

let width = 256, height = 256
guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                             bytesPerRow: 0, space: srgb,
                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
    throw ProbeError.failed("无法创建合成天空图")
}
// CGContext 的 y 轴向上：y ∈ [h/2, h] 才是「画面顶部」，也就是天空所在。
bitmap.setFillColor(CGColor(colorSpace: srgb, components: [0.72, 0.84, 1.0, 1])!)
bitmap.fill(CGRect(x: 0, y: height / 2, width: width, height: height / 2))
bitmap.setFillColor(CGColor(colorSpace: srgb, components: [0.12, 0.1, 0.08, 1])!)
bitmap.fill(CGRect(x: 0, y: 0, width: width, height: height / 2))
let skyImage = CIImage(cgImage: try unwrap(bitmap.makeImage(), "合成图栅格化失败"))

// MARK: - 3. 调用 N 次，创建计数不得增长

/// 改造前的实现（每次调用新建 CIContext），用于同一台机器上的 A/B 对照。
func legacyMeasureSkyFraction(image: CIImage, horizonNormY: Double) -> Double {
    let extent = image.extent
    guard extent.width > 0, extent.height > 0 else { return 0 }
    let scale = 64.0 / max(extent.width, extent.height)
    let w = max(1, Int((extent.width * scale).rounded()))
    let h = max(1, Int((extent.height * scale).rounded()))
    let small = image
        .transformed(by: CGAffineTransform(scaleX: Double(w) / extent.width, y: Double(h) / extent.height))
        .cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
    var bitmap = [Float](repeating: 0, count: w * h * 4)
    let context = CIContext(options: [
        .workingColorSpace: linear, .outputColorSpace: linear,
        .workingFormat: CIFormat.RGBAf, .cacheIntermediates: false
    ])
    context.render(small, toBitmap: &bitmap, rowBytes: w * 16,
                   bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBAf, colorSpace: linear)
    let horizonRow = max(0, min(h, Int((1.0 - horizonNormY) * Double(h))))
    var sky = 0, total = 0
    for row in 0..<horizonRow {
        for col in 0..<w {
            let offset = (row * w + col) * 4
            let r = bitmap[offset], g = bitmap[offset + 1], b = bitmap[offset + 2]
            let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
            if luminance > 0.85 || (luminance > 0.45 && b - r > 0.02) { sky += 1 }
            total += 1
        }
    }
    return total > 0 ? Double(sky) / Double(total) : 0
}

// 预热两条路径（首次调用包含 kernel 编译，不计入中位）
_ = SkyEnhancementEngine.measureSkyFraction(image: skyImage, horizonNormY: 0.5)
_ = legacyMeasureSkyFraction(image: skyImage, horizonNormY: 0.5)

let baseline = PhotoRenderContexts.sharedContextCreationCount
var fractions: [Double] = []
var callMilliseconds: [Double] = []
for _ in 0..<60 {
    let start = DispatchTime.now().uptimeNanoseconds
    fractions.append(SkyEnhancementEngine.measureSkyFraction(image: skyImage, horizonNormY: 0.5))
    callMilliseconds.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
}
let after = PhotoRenderContexts.sharedContextCreationCount

var legacyMilliseconds: [Double] = []
var legacyFractions: [Double] = []
for _ in 0..<60 {
    let start = DispatchTime.now().uptimeNanoseconds
    legacyFractions.append(legacyMeasureSkyFraction(image: skyImage, horizonNormY: 0.5))
    legacyMilliseconds.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
}
record("context.noPerCallCreation", after == baseline,
       "100 次测量后创建计数 \(baseline) → \(after)")
record("context.deterministic", Set(fractions).count == 1,
       "同一输入 100 次测量应得到同一结果，实际不同值 \(Set(fractions).count) 个")
let firstFraction = try unwrap(fractions.first, "没有测量结果")
record("sky.fraction", firstFraction > 0.9,
       String(format: "上半天为天空，实测占比 %.3f", firstFraction))

let perCall = median(callMilliseconds)
let legacyPerCall = median(legacyMilliseconds)
record("context.perCallCost", perCall < legacyPerCall,
       String(format: "同机 A/B：共享 %.2fms vs 每次新建 %.2fms/次", perCall, legacyPerCall))
record("context.sameResultAsLegacy",
       Set(fractions) == Set(legacyFractions),
       "共享上下文不得改变测量值（shared=\(Set(fractions)) legacy=\(Set(legacyFractions))）")

// MARK: - 报告

let json: [String: Any] = [
    "schemaVersion": 1,
    "generatedAt": ISO8601DateFormatter().string(from: Date()),
    "contextCreation": [
        "samples": creationMilliseconds.count,
        "medianMilliseconds": creationMedian,
        "minimumMilliseconds": creationMilliseconds.min() ?? 0,
        "maximumMilliseconds": creationMilliseconds.max() ?? 0
    ],
    "skyMeasurement": [
        "iterations": fractions.count,
        "medianMilliseconds": perCall,
        "fraction": firstFraction,
        "sharedContextCreationsBefore": baseline,
        "sharedContextCreationsAfter": after,
        "legacyPerCallMilliseconds": legacyPerCall,
        "legacyFraction": legacyFractions.first ?? 0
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
