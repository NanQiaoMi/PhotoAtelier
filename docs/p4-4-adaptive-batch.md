# P4-4：按像素预算自适应批量并发

> 分支：`feat/p4-4-adaptive-batch`　范围：批量导出的并发窗口选择与清单证据链。
> 不涉及配方版本门禁（v1–v34）与任何像素处理语义。

---

## 1. 动机

批量导出此前使用固定并发（默认 4）。对 24 MP 级别照片，`24 MP × 4 = 96 MP`
的解码工作集尚可接受；但面对 45 MP、60 MP 或 120 MP 输入时，同一窗口会把
峰值内存推到不可控区间。反过来，把并发永久调低又会牺牲小图的吞吐。

同时，UI 的 `maxConcurrency` 只是请求值，实际生效窗口没有可靠的落盘记录，
导致一次批量结束后无法解释“为什么只跑了 2 路”或“清单里的 4 是否真实”。

P4-4 的目标是：

1. 以**解码像素预算**而不是固定张数决定窗口；
2. 保持 24 MP 批量的历史行为不变（默认仍为 4 路）；
3. 在批次清单与 `BatchSummary` 中记录可核对的请求值、生效值与判定依据。

---

## 2. 策略

实现位于 `Sources/PhotoCore/ParallelBatch.swift`：

- `defaultPixelBudget = 96_000_000`（96 MP）：正好等于历史默认
  `24 MP × 4` 的工作集，因此 24 MP 批量不会因本策略改变并发；
- `minimumWorkerPixels = 8_000_000`（8 MP）：调用方传入无效预算时的下限；
- `adaptiveConcurrency(pixelCounts:requested:pixelBudget:)`：
  - 请求值先夹到 `1...8`；
  - **只按批次内最大一张已知尺寸**计算窗口，保证任意时刻窗口内解码像素
    不超过预算；
  - 未知尺寸（`0` 或负数）不参与判定；全部未知时保留请求值，不猜测；
  - 结果永不低于 1、永不高于请求值；
- `concurrencySummary(...)`：生成清单中的人类可读证据行。

`Sources/PhotoCore/BatchProcessor.swift` 在批次启动前：

1. 用 `PhotoLoader.probeContainerPixelCount(url:)` 探测前 200 项的容器尺寸（只读元数据，
   不解码像素，避免批次启动退化为文件系统遍历）；
2. 计算自适应窗口，并用它替代 `ParallelBatch.effectiveConcurrency(maxConcurrency)`；
3. 把 `concurrencySummary` 追加到 `manifest.exportSummary`；
4. 在返回的 `BatchSummary.effectiveConcurrency` 中回报实际窗口。

`PhotoLoader.probeContainerPixelCount` 位于 `Sources/PhotoCore/PhotoPixelProbe.swift`：
仅通过 ImageIO 读取容器内的 `PixelWidth` / `PixelHeight`，读取失败或尺寸非法
时返回 `nil`。该文件独立于 P4-2 的预览解码改动，避免两个 PR 在
`PhotoIO.swift` 上产生耦合；名称也与 P4-2 的 `probePixelCount` 区分，两个 PR
以任意顺序合入都不会出现重复声明。

---

## 3. 证据链字段

一次批量运行可通过以下字段复核并发决策：

| 字段 | 位置 | 含义 |
| --- | --- | --- |
| `effectiveConcurrency` | `BatchSummary` | 本次实际使用的窗口 |
| `exportSummary[]` 中的 `concurrency=...` | 批次清单 JSON | 请求值、生效值、预算、最大项、已知尺寸数量 |

清单行示例：

```text
concurrency=requested 4 → effective 2 (pixel budget 96MP, largest item 45.0MP, known sizes 2/2)
```

`BatchSummary` 的兼容解码规则：旧 JSON 没有 `effectiveConcurrency` 字段时回退
到 `ParallelBatch.defaultConcurrency`（4），与旧版本固定窗口的实际行为一致。
`Sources/PhotoCore/Models.swift` 仅新增该字段与解码回退，不触碰 v1–v34
配方版本门禁或像素语义。

探针报告 `build/p4-4-verify/batch-concurrency.json` 记录：

- `defaultPixelBudget`：当前预算常量；
- `scenarios[]`：每个策略场景的 `requested` / `expected` / `actual`；
- `probeCases[]`：尺寸探针的期望与实际像素数；
- `batch`：真实批次的成功数、生效并发与清单并发行；
- `checks[]` / `failures[]`：逐项 PASS/FAIL 与失败项列表。

---

## 4. 测试清单

`Tests/PhotoCoreTests/AdaptiveBatchConcurrencyTests.swift`（11 项）：

1. `testTwentyFourMegapixelBatchKeepsDefaultFour`
2. `testLargeStillsReduceTheWindow`
3. `testWindowFollowsTheLargestItemNotTheAverage`
4. `testSmallImagesUseTheFullRequestedWindow`
5. `testUnknownSizesFallBackToTheRequestedWindow`
6. `testNeverBelowOneAndNeverAboveTheRequest`
7. `testNonsenseBudgetIsFloored`
8. `testSummaryRecordsTheNumbersBehindTheDecision`
9. `testBatchManifestRecordsEffectiveConcurrency`
10. `testBatchSummaryDecodesLegacyJSONWithoutConcurrency`
11. `testBatchSummaryRoundTripsConcurrency`

`Scripts/probe_batch_concurrency.swift`（19 项检查）覆盖：

- 11 个策略场景（24/45/60/120 MP、混合尺寸、未知尺寸、请求值上下夹取、
  无效预算下限）；
- 汇总串必须包含判定依据；
- JPEG 容器尺寸探针与缺失文件返回 `nil`；
- 真实 4 图批次的成功数、`BatchSummary.effectiveConcurrency` 与清单并发行。

---

## 5. 本机验证结果（2026-12-08）

本机仅有 CommandLineTools、无 XCTest，因此全量 XCTest 交由 CI 执行。已完成：

```bash
# PhotoCore 模块编译
swiftc -emit-module -emit-module-path build/PhotoCore.swiftmodule \
  -module-name PhotoCore -enable-testing -sdk "$SDK" \
  -target x86_64-apple-macos13.0 -I tc -I .dependencies/lensfun/include \
  Sources/PhotoCore/*.swift
# → PASS（仅既有 Core Image 弃用告警）

# 新增测试文件语法解析
swiftc -parse -sdk "$SDK" -target x86_64-apple-macos13.0 \
  Tests/PhotoCoreTests/AdaptiveBatchConcurrencyTests.swift
# → PASS

# 空白/补丁完整性
git diff --check
# → PASS
```

探针实际运行结果（x86_64，经 Rosetta）：

```text
通过 19/19 项
PASS  policy.24MP×20 @4 → unchanged — expected 4, got 4
PASS  policy.45MP×5 @4 → 2 — expected 2, got 2
PASS  policy.60MP×3 @4 → 1 — expected 1, got 1
PASS  policy.120MP @8 → 1 — expected 1, got 1
PASS  policy.6MP×40 @8 → 8 — expected 8, got 8
PASS  policy.mixed 6MP + one 45MP @4 → 2 — expected 2, got 2
PASS  policy.unknown sizes @6 → 6 — expected 6, got 6
PASS  policy.unknown + 45MP @4 → 2 — expected 2, got 2
PASS  summary.recordsNumbers — ... largest item 45.0MP, known sizes 2/2
PASS  probe.probe-6mp.jpg — expected 6000000, got 6000000
PASS  probe.probe-12mp.jpg — expected 12000000, got 12000000
PASS  probe.missingFile — a missing file must report unknown, not zero
PASS  batch.succeeded — succeeded 4, failed 0
PASS  batch.effectiveConcurrency — tiny stills stay at the requested 4, got 4
PASS  batch.manifestRecordsConcurrency — requested 4 → effective 4
```

（其余 4 项策略场景亦为 PASS，完整输出见探针报告。）

---

## 6. 兼容性与剩余风险

- v1–v34 配方与像素输出不变；`Models.swift` 只新增 `BatchSummary` 兼容字段。
- 24 MP 批量默认仍为 4 路；只有单张超过约 24 MP 时窗口才会下降。
- 尺寸探测只覆盖批次前 200 项；超出部分不参与预算判定，避免病态目录拖慢启动。
- 尺寸只读容器元数据；RAW 容器若无法给出有效尺寸则按未知处理，保守地保留请求窗口。
- 本机未执行全量 XCTest，需以远端 `CI/macOS Build & Test` 为准。
