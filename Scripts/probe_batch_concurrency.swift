import Foundation
import CoreGraphics
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import PhotoCore

// P4-4 验证探针：批量并发的像素预算策略、元数据尺寸探针，以及真实批处理清单里
// 记录的实际并发。
//
// 运行：
//   swiftc -I <PhotoCore.swiftmodule dir> Scripts/probe_batch_concurrency.swift \
//     -L <dir> -lPhotoCore -o /tmp/probe_batch_concurrency
//   /tmp/probe_batch_concurrency artifacts/p4-4-verify/batch-concurrency.json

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

let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "batch-concurrency.json"
let outputURL = URL(fileURLWithPath: outputPath)
let root = outputURL.deletingLastPathComponent()
    .appendingPathComponent("batch-concurrency-fixtures", isDirectory: true)
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

var checks: [Check] = []
func record(_ name: String, _ passed: Bool, _ detail: String) {
    checks.append(Check(name: name, passed: passed, detail: detail))
    print("\(passed ? "PASS" : "FAIL")  \(name) — \(detail)")
}

func budget(_ megapixels: Int) -> Int { megapixels * 1_000_000 }

// MARK: - 1. 策略表

struct Scenario {
    let label: String
    let pixels: [Int]
    let requested: Int
    let budget: Int
    let expected: Int
}

let scenarios: [Scenario] = [
    Scenario(label: "24MP×20 @4 → unchanged", pixels: Array(repeating: budget(24), count: 20),
             requested: 4, budget: ParallelBatch.defaultPixelBudget, expected: 4),
    Scenario(label: "45MP×5 @4 → 2", pixels: Array(repeating: budget(45), count: 5),
             requested: 4, budget: ParallelBatch.defaultPixelBudget, expected: 2),
    Scenario(label: "60MP×3 @4 → 1", pixels: Array(repeating: budget(60), count: 3),
             requested: 4, budget: ParallelBatch.defaultPixelBudget, expected: 1),
    Scenario(label: "120MP @8 → 1", pixels: [budget(120)], requested: 8,
             budget: ParallelBatch.defaultPixelBudget, expected: 1),
    Scenario(label: "6MP×40 @8 → 8", pixels: Array(repeating: budget(6), count: 40),
             requested: 8, budget: ParallelBatch.defaultPixelBudget, expected: 8),
    Scenario(label: "mixed 6MP + one 45MP @4 → 2",
             pixels: Array(repeating: budget(6), count: 30) + [budget(45)],
             requested: 4, budget: ParallelBatch.defaultPixelBudget, expected: 2),
    Scenario(label: "unknown sizes @6 → 6", pixels: [0, 0, 0], requested: 6,
             budget: ParallelBatch.defaultPixelBudget, expected: 6),
    Scenario(label: "unknown + 45MP @4 → 2", pixels: [0, budget(45)], requested: 4,
             budget: ParallelBatch.defaultPixelBudget, expected: 2),
    Scenario(label: "request above range clamps", pixels: [budget(6)], requested: 99,
             budget: ParallelBatch.defaultPixelBudget, expected: 8),
    Scenario(label: "request below range clamps", pixels: [budget(6)], requested: -3,
             budget: ParallelBatch.defaultPixelBudget, expected: 1),
    Scenario(label: "nonsense budget floors at 1 worker", pixels: [budget(120)], requested: 8,
             budget: 1, expected: 1)
]

var scenarioRows: [[String: Any]] = []
for scenario in scenarios {
    let actual = ParallelBatch.adaptiveConcurrency(pixelCounts: scenario.pixels,
                                                   requested: scenario.requested,
                                                   pixelBudget: scenario.budget)
    record("policy.\(scenario.label)", actual == scenario.expected,
           "expected \(scenario.expected), got \(actual)")
    scenarioRows.append([
        "label": scenario.label,
        "items": scenario.pixels.count,
        "requested": scenario.requested,
        "budget": scenario.budget,
        "expected": scenario.expected,
        "actual": actual
    ])
}

// 汇总串必须记录判定依据（清单里给人看的那一行）。
let summary = ParallelBatch.concurrencySummary(requested: 4, effective: 2,
                                               pixelCounts: [budget(45), budget(24)])
record("summary.recordsNumbers",
       summary.contains("requested 4") && summary.contains("effective 2")
        && summary.contains("45.0MP") && summary.contains("known sizes 2/2"),
       summary)

// MARK: - 2. 元数据尺寸探针

let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

func writeJPEG(_ url: URL, width: Int, height: Int) throws {
    guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                 bytesPerRow: 0, space: srgb,
                                 bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
          let destination = CGImageDestinationCreateWithURL(url as CFURL,
                                                            UTType.jpeg.identifier as CFString, 1, nil)
    else { throw ProbeError.failed("无法创建 \(url.lastPathComponent)") }
    bitmap.setFillColor(CGColor(red: 0.45, green: 0.52, blue: 0.6, alpha: 1))
    bitmap.fill(CGRect(x: 0, y: 0, width: width, height: height))
    bitmap.setFillColor(CGColor(red: 0.85, green: 0.8, blue: 0.7, alpha: 1))
    bitmap.fill(CGRect(x: 0, y: 0, width: width / 4, height: height / 4))
    guard let image = bitmap.makeImage() else { throw ProbeError.failed("位图失败") }
    CGImageDestinationAddImage(destination, image, [
        kCGImageDestinationLossyCompressionQuality as String: 0.9
    ] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { throw ProbeError.failed("写入失败") }
}

let probeCases: [(name: String, width: Int, height: Int)] = [
    ("probe-6mp.jpg", 3_000, 2_000),
    ("probe-12mp.jpg", 4_000, 3_000)
]
var probeRows: [[String: Any]] = []
for item in probeCases {
    let url = root.appendingPathComponent(item.name)
    try writeJPEG(url, width: item.width, height: item.height)
    let expected = item.width * item.height
    let actual = PhotoLoader.probeContainerPixelCount(url: url)
    record("probe.\(item.name)", actual == expected, "expected \(expected), got \(actual.map(String.init) ?? "nil")")
    probeRows.append(["file": item.name, "expected": expected, "actual": actual ?? -1])
}
record("probe.missingFile", PhotoLoader.probeContainerPixelCount(url: root.appendingPathComponent("nope.jpg")) == nil,
       "a missing file must report unknown, not zero")

// MARK: - 3. 真实批处理：清单记录实际并发

let input = root.appendingPathComponent("input", isDirectory: true)
let output = root.appendingPathComponent("output", isDirectory: true)
try? FileManager.default.removeItem(at: output)
try FileManager.default.createDirectory(at: input, withIntermediateDirectories: true)
for index in 0..<4 {
    try writeJPEG(input.appendingPathComponent("shot-\(index).jpg"), width: 1_200, height: 800)
}

var batchRow: [String: Any] = [:]
do {
    let items = try PhotoLoader.scan(folder: input, recursive: false)
    record("batch.scanned", items.count == 4, "scanned \(items.count) items")
    let summary = try BatchProcessor().run(items: items, inputRoot: input, outputRoot: output,
                                           recipe: Recipe(), lut: nil,
                                           cancellation: CancellationToken(), onEvent: { _ in })
    record("batch.succeeded", summary.succeeded == 4, "succeeded \(summary.succeeded), failed \(summary.failed)")
    record("batch.effectiveConcurrency", summary.effectiveConcurrency == 4,
           "tiny stills stay at the requested 4, got \(summary.effectiveConcurrency)")

    let manifestURL = try {
        guard let url = summary.manifestURL else {
            throw ProbeError.failed("清单 URL 缺失")
        }
        return url
    }()
    let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any]
    let exportSummary = (raw?["exportSummary"] as? [String]) ?? []
    let concurrencyLine = exportSummary.first { $0.contains("concurrency=") } ?? ""
    record("batch.manifestRecordsConcurrency",
           concurrencyLine.contains("concurrency=requested 4 → effective 4"),
           concurrencyLine.isEmpty ? "清单里没有并发记录" : concurrencyLine)
    batchRow = [
        "succeeded": summary.succeeded,
        "failed": summary.failed,
        "effectiveConcurrency": summary.effectiveConcurrency,
        "manifestConcurrencyLine": concurrencyLine,
        "manifestPath": manifestURL.lastPathComponent
    ]
} catch {
    record("batch.run", false, "\(error)")
}

// MARK: - 报告

let json: [String: Any] = [
    "schemaVersion": 1,
    "generatedAt": ISO8601DateFormatter().string(from: Date()),
    "defaultPixelBudget": ParallelBatch.defaultPixelBudget,
    "scenarios": scenarioRows,
    "probeCases": probeRows,
    "batch": batchRow,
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
