# P4-3：测量类 `CIContext` 共享化

> 本文记录 P4-3 的资源复用优化、零行为变化依据与本机探针结论。原实现来自提交 `7a903e7`，
> 本次以独立 PR 落地，仅保留源码、测试、探针与 ADR，不包含已不存在的 `docs/p4-2-p4-4-release-notes.md`。

## 1. 动机

`CIContext` 的创建是毫秒级固定成本（Metal 设备查询 + 内置 kernel 编译）。以下三处「测量型」代码
原本每次调用都新建一个 `CIContext`，在天空/景深/人像模块同时开启时会随预览帧重复支付：

| 调用点 | 触发频率 |
| --- | --- |
| `SkyEnhancementEngine.measureSkyFraction` | 每帧预览 / 天空面板悬停时的天空占比测量 |
| `BokehDepthEngine.sampleDepthRadii` | 每次景深合成时采样近/远景深半径 |
| `PhotoLoader.thumbnail` 的 Core Image 回退路径 | 每次 ImageIO 缩略图失败后的回退渲染 |

## 2. 改动

新增 `Sources/PhotoCore/SharedRenderContexts.swift`，提供三个具名共享上下文：

| 名称 | 配置 | 使用点 |
| --- | --- | --- |
| `linearRGBAf` | `workingColorSpace`/`outputColorSpace` = extended linear sRGB，`workingFormat` = `RGBAf`，`cacheIntermediates = false` | `SkyEnhancementEngine.measureSkyFraction` |
| `unmanagedNoColor` | `workingColorSpace`/`outputColorSpace` = `NSNull`，`cacheIntermediates = false` | `BokehDepthEngine.sampleDepthRadii` |
| `defaultNoCache` | 默认工作空间，`cacheIntermediates = false` | `PhotoLoader.thumbnail` 回退路径 |

同时提供 `sharedContextCreationCount`：仅在通过本文件创建上下文时累加，供测试与探针核对
「调用 N 次，创建计数不增长」。它不参与任何渲染或测量公式。

## 3. 零行为变化依据

三处替换都只把「每次调用新建的局部 `CIContext`」换成「进程内共享的同一实例」，传入的
`CIContextOption` 与 `render`/`createCGImage` 参数完全不变：

1. `measureSkyFraction` 原先用 `guard let colorSpace = CGColorSpace(name: .extendedLinearSRGB)`
   构造同名色彩空间；`linearRGBAf` 使用完全相同的 `extendedLinearSRGB` 与 `RGBAf` 配置，
   渲染调用仍显式传入 `format: .RGBAf, colorSpace: colorSpace`。
2. `sampleDepthRadii` 原先的 `[.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false]`
   与 `unmanagedNoColor` 逐项一致，`colorSpace: nil` 的标量读取方式不变。
3. `thumbnail` 回退路径原先的 `[.cacheIntermediates: false]` 与 `defaultNoCache` 一致，
   `createCGImage(_:from:)` 的参数不变。

未改动任何渲染公式、阈值、`Models.swift` 配方版本门禁或既有测试断言。`CIContext` 本身支持并发渲染，
共享同一实例是安全的；上下文配置全为 `let` 常量，不存在运行时改配置的路径。

## 4. 探针证据

`Scripts/probe_context_reuse.swift` 在本机实跑（Intel x86_64 / macOS 13 SDK / Swift 5.8.1 /
CommandLineTools debug 动态库），结果 **6/6 PASS**：

```
PASS  context.creationCost — 单次 CIContext 创建中位 0.78ms（12 次采样）
PASS  context.noPerCallCreation — 60 次测量后创建计数 1 → 1
PASS  context.deterministic — 同一输入 60 次测量应得到同一结果，实际不同值 1 个
PASS  sky.fraction — 上半天为天空，实测占比 1.000
PASS  context.perCallCost — 同机 A/B：共享 7.11ms vs 每次新建 27.85ms/次
PASS  context.sameResultAsLegacy — 共享上下文不得改变测量值（shared=[1.0] legacy=[1.0]）
```

说明：

- 探针固定循环 60 次；脚本内打印文案仍写着「100 次」，以实际循环次数与 JSON 中的 `iterations: 60` 为准；
- 创建成本最大值为 112ms 的首次冷启动离群点，中位数 0.78ms 更能代表稳定态；
- A/B 的绝对耗时受本机负载影响，但同一进程内共享路径稳定快于每次新建，且测量值逐位一致。

## 5. 测试

新增 `Tests/PhotoCoreTests/SharedRenderContextTests.swift`（5 项）：

1. 三个共享上下文的多次访问返回同一实例；
2. 重复使用 50 次不增加创建计数；
3. 线性上下文渲染 sRGB 中灰仍得到线性 `0.2140`；
4. 合成天空图测量 > 0.9，且 10 次测量创建计数不变、结果可重复；
5. 地平线以下像素不计入天空占比。

本机只有 CommandLineTools、没有 XCTest/Xcode.app，因此未运行全量 XCTest；已完成的本地验证为
`PhotoCore` 全模块 `swiftc -emit-module` 编译通过、上述测试文件 `swiftc -parse` 通过、
`git diff --check` 通过，并由探针实跑验证行为不变量。全量测试交由远端 CI 执行。

## 6. 兼容性与风险

- main 上三处调用点的现状与提交父版本一致，替换点无上下文漂移；`PhotoIO.thumbnail` 的回退段未受
  P4-2 对 `loadPreview` 的改动影响。
- `PhotoRenderContexts` 的静态上下文一经首次访问即常驻，属预期内存开销（3 个小上下文）。
- ADR 编号沿用原提交的 `ADR-010`（`docs/DECISIONS.md` 末尾追加），避免与在途 PR 争用 007–009。
- 未验证 Apple Silicon / release 构建上的绝对收益；本 PR 的目标是去除重复创建，而非承诺固定百分比。
