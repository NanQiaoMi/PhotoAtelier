# P4 性能优化与 R9 人像自然度补全计划

**日期**：2026-11-29
**状态**：P4-0、P4-1、P4-2 代码已实现（P4-1 单遍参考图/风格架解耦/检测缓存；P4-2 预览低分辨率解码），本机类型检查与 harness 已跑通；P4-1 已随 PR #13 合并，待完整 Xcode 环境跑全量测试与真实样片/RAW 性能验收；其余阶段仍为方案
**基线**：`origin/main` `29d577c`（含 P4-0/P4-1，PR #13）+ P4-2 `462568c`（PR #14）；R8（PR #9，CI 实测 **820/820** 测试全绿，待合并）
**关联文档**：[AGENTS.md](../AGENTS.md)、[DECISIONS.md](DECISIONS.md)、[P2 人像自然度差距分析](p2-face-naturalness-gap-analysis.md)、[开发交接](development-handover.md)

---

## 0. 结论先行

1. **性能的主要矛盾不是单个 kernel 慢，而是重复劳动和调度**：编辑任意「局部蒙版之前」的参数时，预览会跑 **两遍完整管线**（参考图一遍 + 成品一遍），每遍还可能跑两次 Vision 人脸检测；同时 38 张风格缩图与预览**共用同一条串行队列**，并在每次预览后重新排队。先修这三处，预期交互延迟下降一半以上，且**不改变导出像素**。
2. **功能的主要缺口是 R2 定下的「光响应 D&B」只完成了一部分**：骨相、眼神光已经改为从照片采样光向与肤色，但鼻、下颌、外轮廓、眉、唇 3D、眼睑卧蚕、妆容高光/修容仍使用固定白或固定压暗模板。R9 复用已验证的方案补全，保持配方 v33 不变。
3. **先度量后优化**：当前没有阶段级耗时，benchmark 是 debug + 合成语料且无 CI 门槛。P4-0 先建立可重复基线，后续每一阶段用同一脚本验收，避免「感觉快了」。

---

## 1. 现状诊断

### 1.1 预览交互链路（代码路径）

```
参数变化
→ AppModel.requestPreview                       (Sources/PhotoAtelier/AppModel.swift:899)
→ 全分辨率解码 → 缩放 1500px → 烘焙 RGBAh       (AppModel.swift:935-946, PhotoIO.swift:29)
→ engine.maskReferenceImage 跑一遍完整 process  (AppModel.swift:971 → PhotoEngine.swift:1376)
→ engine.process 再跑一遍完整管线              (AppModel.swift:1007)
→ before/after 栅格化 + 直方图                  (AppModel.swift:1025-1028)
→ 38 张风格缩图在同一 previewQueue 上排队       (StylePreviewController.swift:82-160)
→ 后台分析（按 source key 去重）                (AppModel.swift:1118-1169)
```

### 1.2 性能问题清单

| # | 问题 | 证据 | 影响 | 优先级 |
|---|---|---|---|---|
| P1 | **预览双跑完整管线** | `requestPreview` 先 `maskReferenceImage`（内部调用 `process`），再调用 `process` 生成成品；`referenceSettings` 只剔除了 masks/creative/adaptive，任何基础影调或人像滑杆变化都会使缓存失效 | 编辑最常用的基础/人像参数时，所有阶段（含 Vision、蒙版、kernel）成本 ×2 | **P0** |
| P2 | **单遍内重复 Vision 人脸检测** | `applyLiquify` 在 `PhotoEngine.swift:2190` 检测一次；主流程在 `PhotoEngine.swift:542` 再检测一次 | 液化/美型与任何人像模块同时开启时，每遍 2 次检测；叠加双跑最多 4 次/预览 | **P0** |
| P3 | **风格架缩图每次预览后重渲染，且与预览共用串行队列** | `styleReference` 每次预览都是新 `CIImage`，`StylePreviewController.RequestKey` 用 `ObjectIdentifier(source)`，必然判定为新请求；`StylePreviewController(queue: previewQueue)` 在 `AppModel.swift:383` | 拖动滑杆时 38 张缩图反复取消/重排，并抢占预览队列；是「越拖越卡」的直接来源之一 | **P0** |
| P4 | **预览先全分辨率解码再缩到 1500px** | `PhotoLoader.load` 全量解码（RAW 固定 `scaleFactor = 1`、`isDraftModeEnabled = false`，`PhotoIO.swift:115-116`），随后才缩放到 1500 | 24MP/45MP/RAW 的首帧与切图延迟、内存峰值主要由解码决定 | **P0** |
| P5 | **按调用创建 `CIContext`** | `FacialBoneContourEngine.swift:293`（光响应采样，每脸每次）、`SkyEnhancement.swift:317`（天空占比）、`BokehDepthEngine.swift:154`（景深采样）、`PhotoIO.swift:302`（缩略图回退） | 上下文创建本身是毫秒级固定成本，多人脸/多模块时累积 | **P1** |
| P6 | **GPU→CPU 同步点密集** | 全库约 70 处 `context.render` / `CIArea*` / Vision 调用；多个模块在管线中途强制物化上游整张图 | 全模块开启时每次预览有数十次同步；具体大头需要 P4-0 实测 | **P1** |
| P7 | **批量并发固定为 4** | `ParallelBatch.defaultConcurrency = 4`，不区分 24MP 与 120MP | 大图峰值内存高，小图并发不足；无自适应 | **P1** |
| P8 | **没有阶段级耗时与 CI 性能门禁** | `ProcessingReport` 无耗时字段；`Scripts/benchmark.swift` 为 debug 合成语料，且只在人工执行 | 优化无法量化，回归无法拦截 | **P0** |

### 1.3 功能自然度缺口

| 模块 | 现状 | 问题 | 目标 |
|---|---|---|---|
| `NoseReshapeEngine`（鼻部 3D） | `col += vec3(hl * 0.18)`、`col *= 1 - sh * 0.15`（`NoseReshapeEngine.swift:43-49`） | 固定加白/固定压暗，不随照片光向 | 采样受光肤色与阴影色，背光侧衰减 |
| `JawChinReshapeEngine`（下颌/下巴 3D） | `col += vec3(hl * 0.15)`（`JawChinReshapeEngine.swift:43`） | 同上 | 同上 |
| `FacialContourEngine`（外轮廓 3D） | 固定比例高光/阴影（`FacialContourEngine.swift:41-47`） | 同上 | 同上 |
| `EyebrowReshapeEngine`（眉骨 3D） | 固定高光/阴影 | 同上 | 同上 |
| `ExpressionEngine`（唇部 3D） | R8 已加 headroom 衰减，但仍是固定加白（`ExpressionEngine.swift:44`） | 不读唇部自身高光/光向 | 采样唇部受光色，按光向衰减 |
| `EyelidAegyoSalRefinement`（双眼皮/卧蚕） | 固定 `×0.42` 阴影、`×0.36` 阴影、固定 `0.14` 高光（`EyelidAegyoSalRefinement.swift:34-40,61-63`） | 不随肤色/光向 | 采样眼周肤色与阴影色 |
| `MakeupEngine`（妆容高光/修容） | 固定高光色 `(1.0,0.98,0.94)`、固定修容色 `(0.42,0.34,0.28)`（`MakeupEngine.swift:293-303,546`） | 妆感/贴纸感的主要来源之一 | 高光/修容改为照片自身受光/阴影色；口红/腮红等装饰色保留用户选择 |

**可复用资产**：`FacialBoneContourEngine.lightResponse`（`FacialBoneContourEngine.swift:271-380`）已经实现光向估计、受光肤色采样、阴影色比值；但它目前是 `private static`，且每次调用新建 `CIContext`。R9 第一步将其提取为共享服务。

---

## 2. 计划总览

| 阶段 | 内容 | 类型 | 依赖 | 预计 |
|---|---|---|---|---|
| **P4-0** | 阶段耗时、预览时间线、benchmark v6 基线 | 度量 | 无 | 2–3 天 |
| **P4-1** | 预览单遍管线 + 风格架队列/去抖 + Vision/蒙版缓存 | 性能 | P4-0 | 4–6 天 |
| **P4-2** | 预览专用低分辨率解码（JPEG/HEIC/RAW） | 性能 | P4-0 | 3–4 天 |
| **P4-3** | 共享分析上下文、GPU→CPU 同步治理（profile 驱动） | 性能 | P4-0/P4-1 | 3–5 天 |
| **P4-4** | 批量导出吞吐与内存（自适应并发） | 性能 | P4-0 | 3–4 天 |
| **P4-5** | Release benchmark + CI 性能门禁 | 度量 | P4-1…P4-4 | 2–3 天 |
| **R9-1** | 提取共享「面部光响应」服务（含 per-face 与共享 CIContext） | 功能 | 无 | 2–3 天 |
| **R9-2** | 剩余 7 个涂色模块接入光响应 D&B（分两组） | 功能 | R9-1 | 5–8 天 |
| **R9-3** | 实拍验收工具化（光向翻转/削顶/纹理/肤色指标 + 画廊） | 功能/验证 | R9-2 | 2–3 天 |

**排序原则**：先做 P4-0，再按「用户可感知程度」排序 P4-1 → P4-2 → P4-3/P4-4；R9 与 P4-3/P4-4 可由不同人并行（写文件不重叠）。

---

## 3. Track A：性能优化

### P4-0 性能度量基建（先做）

**目标**：让「快了多少」可复现、可回归。

**改动**：
1. 新增 `Sources/PhotoCore/ProcessingProfile.swift`：按阶段记录 `decode / basicTone / geometry / liquify / colorTools / repairBrush / faceDetection / faceMasks / portrait* / localMasks / lut / creative / output` 的毫秒数；仅在 `ATELIER_PROFILE=1` 时启用，关闭时零额外对象。
2. `PhotoEngine.process` 的每个 `working = ...` 阶段包一层计时；用 `os_signpost` 打点，便于 Instruments 对照。
3. `AppModel.requestPreview` 增加预览时间线日志：解码、参考图、内容选择、LUT 上下文、主管线、前后栅格化、直方图、区域建议、局部蒙版检查；`StylePreviewController` 另记风格架总耗时。只在环境变量开启时输出。
4. `Scripts/benchmark.swift` 升级到 `schemaVersion: 6`：
   - 增加 `previewSession`：1500px 首帧 + 模拟 10 次基础影调滑杆变化；人像配方因合成语料无真实人脸，留到真实样片验收；
   - 增加 `styleShelf`：38 张 240px 卡片（none + 37 个 LUT）总耗时；
   - 保留 24MP/45MP、JPEG/PNG/HEIC、并行批处理；
   - 输出每阶段耗时与 Peak RSS；支持 `-c release` 编译说明。
5. 产出一份可填写的基线表（本文 §5），把本机与 CI `macos-15` 的数字分开记录。

**验收**：
- 同一份 24MP JPEG 能输出阶段耗时 JSON（RAW 夹具待 P4-2 真实样片）；关闭 profiling 时输出像素与当前版本 **逐位一致**。
- benchmark 可重复运行，同一机器三次方差 < 10%（记录在报告里）。
- 不改任何业务输出；全量测试通过（P4-0 新增 5 项，基线 820 项，预期 825 项）。

> 本机 debug 实测方差远大于 10%（见 §5.2），「三次方差 < 10%」留待 P4-5 的 release + 固定 CI 机器重新验收。

**风险**：计时本身引入抖动 → 只在环境变量开启；`ProcessingProfile` 不进入配方/清单 JSON。

**实现记录（2026-11-29，分支 `perf/p4-0-instrumentation`）**：

| 文件 | 改动 |
|---|---|
| `Sources/PhotoCore/ProcessingProfile.swift`（新增） | `ProcessingProfile`（阶段、总耗时、重名阶段求和、单行摘要）与 `ProcessingProfiler`；`ATELIER_PROFILE=1\|true\|yes` 启用，`os_signpost` 打点；关闭时调用方可持有 `nil`，零计时开销 |
| `Sources/PhotoCore/Models.swift` | `ProcessedPhoto.profile: ProcessingProfile?`，默认 `nil`，不进入配方/清单 JSON |
| `Sources/PhotoCore/PhotoEngine.swift` | `process` 增加可选 `profiler:`；26 个阶段 begin/end（analyze、basicTone、geometry、liquify、colorTools、lensEffects、repairBrush、faceDetection、faceMasks、portraitStages、referenceColor、bodyReshape、bodySkin、clothing、backdrop、certificate、pet、sky、bokeh、contentSelection、localDetails、localMasksBeforeLook、lut、localMasksAfterLook、creativeEffects、colorTreatment）；返回值附带 snapshot |
| `Sources/PhotoAtelier/AppModel.swift` | 预览时间线：decode、reference、contentSelection、lutContext、process、before/after render、histogram、regionalSuggestions、maskInspection；结束时用 `os_log` 输出 preview 与 engine 两段摘要 |
| `Sources/PhotoAtelier/StylePreviewController.swift` | 风格架请求计时（`style.shelf`），完成或最后一张失败时输出总耗时与卡片数 |
| `Scripts/benchmark.swift` | `schemaVersion: 6`；新增 `previewSession`（24MP/45MP JPEG，各一次 1500px 代理烘焙 + 首帧 + 10 次曝光/对比度步进，含阶段耗时）与 `styleShelf`（与原色卡合计 38 张 240px 卡片：none + 37 个内置/胶片 LUT）；保留原有阶段 |
| `Tests/PhotoCoreTests/ProcessingProfileTests.swift`（新增） | 关闭时零记录、仅记录已结束阶段、重名阶段求和、`ProcessedPhoto.profile` 默认 `nil`、真实 `PhotoEngine.process` 附带阶段 |

**与方案的偏差（如实记录）**：
- `previewSession` 目前只覆盖 24MP/45MP JPEG，**没有 RAW**：仓库只有合成 JPEG/PNG/HEIC 语料，没有可用 RAW 夹具；RAW 首帧需要真实样片，留到 P4-2 的真实样片验收。
- `previewSession` 的步进配方是基础影调（曝光/对比度），**未叠加人像 8 模块**：合成语料没有真实人脸，人像阶段的耗时用现有 `liquify`/`makeup` 合成地标阶段与真实样片验证，不在这里伪造。
- `styleShelf` 只测 `PhotoEngine.process` + 栅格化；`NSImage` 创建、SwiftUI 布局与 `StylePreviewController` 的队列调度不在其中（P4-1 解决队列后另测端到端）。
- 本机验证：`swiftc -typecheck` 已通过 PhotoCore、PhotoAtelier app 与 benchmark（exit 0）；测试文件用最小 XCTest stub 做类型检查（CommandLineTools 不含 XCTest），**未执行 `swift test`**。
- `swift build`/`swift test` 未执行：当前环境只有 CommandLineTools，`xcrun --show-sdk-platform-path` 失败；本机改用 `swiftc` 直接编译 PhotoCore/benchmark，schema 6 benchmark 已运行 4 次且均 `PASS`（run4 为预热分离，结果见 §5.2）。正式构建与全量测试仍需完整 Xcode / CI。

**复现命令**：

```bash
ATELIER_PROFILE=1 .build/debug/PhotoAtelier --open-folder "/path/to/photos" --initial-tab 1
log stream --predicate 'subsystem == "com.photoatelier.app" AND (category == "preview-timeline" OR category == "style-timeline")' --style compact
```

```bash
swift build -j 2
BIN="$(swift build --show-bin-path)"
swiftc -I "$BIN" -I "$BIN/CLensfunBridge.build" Scripts/benchmark.swift \
  "$BIN"/PhotoCore.build/*.o "$BIN"/CLensfunBridge.build/CLensfunBridge.c.o \
  -o artifacts/p4-0-verify/benchmark/benchmark
artifacts/p4-0-verify/benchmark/benchmark artifacts/p4-0-verify/benchmark/benchmark.json
```

---

### P4-1 预览单遍管线、风格架解耦与检测缓存

**目标**：消除预览路径上的重复工作，这是本轮最大的性能收益。

**改动 A：单遍管线返回参考图**
- `ProcessedPhoto` 增加 `referenceImage: CIImage`：定义为主管线在「局部蒙版 / LUT / 创意效果 / 输出色域」之前的工作图，语义与 `maskReferenceImage` 完全一致。
- `PhotoEngine.process` 在进入 `applyLocalMask` 前保存 `working` 作为 `referenceImage`；导出调用方忽略该字段，不产生额外渲染。
- `AppModel.requestPreview` 删除 `maskReferenceImage` 调用（`AppModel.swift:964-980`），直接使用 `output.referenceImage` 作为局部蒙版检查、风格架、区域建议的参考图。
- 新增像素回归测试：对一组覆盖基础影调/几何/液化/人像/色彩工具的配方，断言 `process(...).referenceImage` 与 `maskReferenceImage(...)` 渲染结果逐像素一致（容差 ≤ 1e-6）。
- 注意：`referenceSettings` 曾把 `masks/creativeEffects/adaptiveLUT` 置空并规范化部分 LUT 字段；单遍版本必须保持这些语义，否则局部蒙版测量会变化。

**改动 B：Vision 检测与蒙版缓存**
- 新增 `PreviewAnalysisCache`（仅预览使用，导出不传），按「source 身份 + 预览尺寸 + 检测前设置子集」缓存：
  - 液化检测：key 包含基础影调、几何、镜头校正（液化之前的阶段）；
  - 主检测：key 再包含液化、色彩工具、镜头效果、修复画笔；
  - 值：`[FaceLandmarkSet]`，可选 `[FaceSemanticMaskSet]`。
- `PhotoEngine.process` 增加可选 `analysisCache` 参数；`applyLiquify` 与主检测都先查缓存再调用 Vision。缓存命中时直接复用，保证与同设置下重新检测的结果一致（Vision 对同一输入是确定性的）。
- 缓存生命周期：AppModel 按照片持有，切图/换源/镜头设置变化时清空；只缓存几何地标，不缓存像素；内存上限为一张照片的检测结果。
- 说明：**不跨设置复用**——只要影响检测输入的任何字段变化，key 就变化，避免预览与导出不一致。

**改动 C：风格架与预览队列解耦**
- `StylePreviewController` 改用独立串行队列（utility QoS），不再与 `previewQueue` 共用。
- 请求去抖：预览结束后延迟 0.6–0.8s 再请求风格缩图；拖动过程中只保留旧缩图，不取消/清空已有卡片。
- 仅在风格架/追色页可见时请求；`PresetShelfView` 增加 onAppear/onDisappear 可见性通知，AppModel 据此跳过不可见时的请求。
- `RequestKey` 不再直接用 `ObjectIdentifier(source)`：改用显式的 `styleBaseToken`（照片 ID + 影响 LUT 前图像的设置版本），避免「每次预览都必然新请求」。
- 风格缩图渲染仍逐张入队，但队列独立；如后续仍慢，再评估 2 路并发。

**验收**：
- 人像配方（8 个模块开启）在 1500px 预览上：p50 延迟相对 P4-0 基线 **下降 ≥ 40%**，p95 **下降 ≥ 35%**。
- 一次滑杆拖动过程中：Vision 检测次数 ≤ 1（本照片首次），风格缩图重渲染次数 = 0（松手空闲后才刷新）。
- `process(...).referenceImage` 与旧 `maskReferenceImage` 像素一致；导出文件逐位不变。
- 新增单测：参考图等价性、缓存命中/失效、风格请求去抖；全量测试全绿。

**风险**：
- 参考图语义偏差会影响局部蒙版 → 用像素等价测试兜底。
- 缓存 key 漏字段 → 预览与导出一致性测试 + 只在预览启用。
- 风格缩图短暂陈旧 → 明确「空闲后刷新」的产品语义，并在 UI 上保留旧缩图而非空白。

**实现记录（2026-11-29，分支 `perf/p4-1-preview-pipeline`）**：

| 文件 | 改动 |
|---|---|
| `Sources/PhotoCore/Models.swift` | `ProcessedPhoto.referenceImage`（默认等于 `image`）与 `lutSemanticContext`；两者均为 ephemeral，不进入配方/清单 JSON |
| `Sources/PhotoCore/PhotoEngine.swift` | 在 `localMaskReference = working` 处保存 `referenceImage`；可选 `analysisCache` 参数；液化检测与主检测先查缓存再调 Vision；`process` 返回 LUT 语义上下文供下次预览复用 |
| `Sources/PhotoCore/PreviewAnalysisCache.swift`（新增） | 预览专用地标缓存；`liquifyKey` 只含基础影调 + 几何，`primaryKey` 再加液化/调色工具/镜头效果/修复画笔；makeup/multiPerson 只取布尔值（影响检测人脸上限）；只存 `FaceLandmarkSet`，不存像素/蒙版 |
| `Sources/PhotoAtelier/AppModel.swift` | 删除 `maskReferenceImage` 第二遍调用，改用 `output.referenceImage`；参考图/内容选区/区域建议缓存沿用 source+lens+version key；LUT 语义上下文改由引擎回传；预览源变化时清空检测缓存；风格架独立 utility 队列、0.6s 空闲去抖、`styleBaseToken` 与可见性门控 |
| `Sources/PhotoAtelier/StylePreviewController.swift` | 请求 key 改用稳定 `baseToken`（无 token 的旧调用仍按 source 去重）；新请求只取消旧 token，不清空已有缩图；新增 `preserveExistingImages` 保留直接调用方的旧语义 |
| `Sources/PhotoAtelier/PresetShelfView.swift` | 按展开/收起与出现/消失上报可见性 |
| `Sources/PhotoAtelier/StyleBrowserView.swift` | 全屏风格库出现/消失上报可见性 |
| `Tests/PhotoCoreTests/PreviewReferenceEquivalenceTests.swift`（新增） | 3 组配方（全局/局部蒙版+LUT+创意效果/语义蒙版）断言 `process(...).referenceImage` 与 `maskReferenceImage(...)` 逐像素一致（≤1e-6），并覆盖默认 `referenceImage == image` |
| `Tests/PhotoCoreTests/PreviewAnalysisCacheTests.swift`（新增） | 命中/跨 scope 隔离/重置/空结果缓存；portrait 强度不失效、基础影调/几何/调色/镜头/液化失效；makeup/multiPerson 只按布尔值失效 |

**本机验证（CommandLineTools，无完整 Xcode）**：
- `swiftc -typecheck`：PhotoCore、PhotoAtelier app、benchmark 均 `exit 0`；两个新增测试文件用 XCTest stub 做类型检查 `exit 0`。
- 独立 harness 实测 3 组配方：`referenceImage` 与 `maskReferenceImage` 的 `maxDelta` 均为 **0.0**（extent 64×48）；缓存 harness 也确认主检测/液化检测结果写入、portrait 强度不失效、影调变化失效。
- **未执行 `swift test`**：本机只有 CommandLineTools，不含 XCTest；正式全量测试与 `swift build` 仍需完整 Xcode / CI。

**与方案的偏差（如实记录）**：
- 三块改动（1a/1b/1c）落在同一分支/提交序列，便于一次验证；计划 §7 原本拆成 3 个 PR。
- `referenceImage` 由完整 settings 的单遍管线产生，而不是重跑 `referenceSettings`。两者在参考点之前消费的字段集合相同，已用像素等价测试覆盖；`maskReferenceImage` 保留为兼容 API/测试基线。
- P4-1c 只缓存几何地标，不缓存 `FaceSemanticMaskSet`：语义蒙版每次由缓存地标重新生成，避免保留像素图；代价是蒙版生成仍会执行，但 Vision 检测不再重复。
- 风格架请求由 AppModel 统一加 0.6s 去抖；控制器内原有 0.15s 启动延迟保留，合计约 0.75s。直接调用 `StylePreviewController` 的 smoke/测试路径不受去抖影响。
- **性能验收尚未完成**：本机没有真实人像样片与可运行 app，无法测「人像 8 模块 p50/p95 下降 ≥40%/35%」与「拖动中 Vision ≤1 次」的端到端数字；需要在完整 Xcode + 真实样片上用 `ATELIER_PROFILE=1` 时间线复测。`Scripts/benchmark.swift` 的 `previewSession` 不经过 AppModel 双跑路径，不能直接证明本次收益。

---

### P4-2 预览专用低分辨率解码

**目标**：把 24MP/45MP/RAW 的首帧与切图成本从「全量解码」降到预览所需。

**改动**：
1. 新增 `PhotoLoader.loadPreview(url:maxDimension:lensCorrection:...)`：
   - 非 RAW：优先 `CGImageSourceCreateThumbnailAtIndex`（`CreateThumbnailFromImageAlways` + `WithTransform` + `MaxPixelSize`），保留 ICC/方向；失败回退到现有 `load` + 缩放。
   - RAW：`CIRAWFilter.scaleFactor = min(1, maxDimension / nativeLongestEdge)`；是否启用 `isDraftModeEnabled` 需先做画质对比（先只开 scaleFactor，draft 作为可选实验项）。
   - 镜头校正仍在缩放后的图像上执行；Lensfun 参数与分辨率无关，但需验证边缘裁切。
2. `AppModel.requestPreview` 使用 `loadPreview`；导出、原尺寸检查、批量仍走 `load` 全分辨率路径。
3. 预览缓存 key 增加 `maxDimension`，避免与全量解码缓存混用。
4. 报告/日志标注「预览为代理图」；不写入配方。

**验收**：
- 24MP JPEG 首帧相对 P4-0 **下降 ≥ 50%**；45MP/RAW 首帧 **下降 ≥ 40%**。
- 13 张真实样片上，预览代理与「全量解码后缩到 1500px」的 CIEDE2000 平均 ΔE < 1.5、最大 ΔE < 3（只记录，不要求逐位一致）。
- 导出文件与原图哈希、尺寸、色彩空间不变；原尺寸检查仍为 1:1 全分辨率。
- 新增测试：预览尺寸上限、方向/ICC、Lensfun 裁切、导出路径不受影响。

**风险**：
- 某些 HEIC/多图格式的缩略图策略不同 → 回退路径必须覆盖。
- RAW `scaleFactor` 与去马赛克/降噪在不同 macOS 版本可能有差异 → 只影响预览，导出保持全量；在 DECISIONS 里记录预览质量边界。

**实现记录（2026-11-30，分支 `perf/p4-2-preview-decode`，叠在 P4-1 上）**：

| 文件 | 改动 |
|---|---|
| `Sources/PhotoCore/PhotoIO.swift` | 新增 `loadPreview(url:maxDimension:lensCorrection:...)`：非 RAW 源大于预览尺寸时走 ImageIO `CGImageSourceCreateThumbnailAtIndex`（`FromImageAlways` + `WithTransform` + `MaxPixelSize`），失败回退 `load` + 缩放；RAW 走 `CIRAWFilter.scaleFactor = min(1, maxDimension / nativeLongestEdge)`，仍保留完整解码色彩设置；镜头校正在代理图上执行；`properties` 保留全尺寸方向/像素尺寸并把方向归一到 1；RAW analysis 增加 `previewScaleFactor` / `previewMaxDimension` |
| `Sources/PhotoAtelier/AppModel.swift` | 新增 `previewMaxDimension = 1500`；预览解码改调 `loadPreview`；预览缓存 key 增加 `maxDimension`；profile 日志标注 `proxy 1500px` |
| `Tests/PhotoCoreTests/PreviewDecodeTests.swift`（新增） | 长边上限与方向/全尺寸元数据、单页与格式拒绝、小图保持精确像素、`load` 全分辨率路径不受影响、镜头警告保留、代理图与旧路径缩放的画质均值差 |

**本机验证（CommandLineTools，无完整 Xcode）**：
- `swiftc -typecheck`：PhotoCore、PhotoAtelier app、benchmark、`PreviewDecodeTests`（XCTest stub）均 `exit 0`。
- 独立 harness（`-O`，Intel i7-8750H，合成 24MP/45MP JPEG，3 次中位数）：
  - 24MP：旧路径约 137–152ms，新路径约 141–167ms，约 **-3% ~ -10%**（在噪声范围内，**未达到 ≥50% 目标**）。
  - 45MP：旧路径约 620–633ms，新路径约 258–275ms，约 **+57% ~ +59%**（达到 ≥40% 目标）。
  - 画质：1200×800 JPEG → 600px，8-bit sRGB 平均通道差 **1.235/255**，最大 8，p95 像素差 3；8×6 + orientation 6 + max 4 → 3×4，元数据 6×8、orientation 1；多页 TIFF 与 `.txt` 均被拒绝。
- **未执行**：`swift test`（CommandLineTools 无 XCTest）、真实 13 张样片的 CIEDE2000、RAW 画质对比、Apple Silicon CI 计时。

**与方案的偏差（如实记录）**：
- 尝试过 `CGImageSourceCreateImageAtIndex` + `kCGImageSourceSubsampleFactor`（2/4/8）：单独解码更快，但包进 `CIImage` + 栅格化后在本机 24MP 端到端反而更慢，已回退到 thumbnail 路径。
- **24MP 未达到「首帧下降 ≥50%」**：本机旧路径的 `CIImage(contentsOf:)` 已按最终渲染尺寸做缩放感知解码，并非全量解码；P4-2 的收益集中在 45MP/RAW。是否调整 24MP 验收阈值，需要真实样片与 Apple Silicon 数据后拍板。
- 小图（源长边 ≤ maxDimension）直接走 `load`，不经过缩略图，避免无意义的有损重采样。
- P4-2 分支叠在 P4-1 分支上（PR #13 未合并），预览路径有代码依赖；正式 PR 待 #13 合并后再定目标分支。

---

### P4-3 共享分析上下文与 GPU→CPU 同步治理（profile 驱动）

**目标**：按 P4-0 的实测数据治理前十名同步点，不凭直觉重写。

**改动**：
1. 先把已知的按调用 `CIContext` 改为共享静态上下文（注意工作色彩空间）：
   - `FacialBoneContourEngine.lightResponse`（`FacialBoneContourEngine.swift:293`）
   - `SkyEnhancement.measureSkyFraction`（`SkyEnhancement.swift:317`）
   - `BokehDepthEngine.sampleDepthRadii`（`BokehDepthEngine.swift:154`）
   - `PhotoIO.thumbnail` 回退（`PhotoIO.swift:302`）
2. 审计覆盖率/证据类测量：把「只需判断是否有覆盖/是否过阈值」的检查改为在 256–512px 代理上渲染；保持报告 note 的真实性，阈值重新标定。
3. 对同一蒙版的多处覆盖率检查合并为一次；在单遍管线内复用已渲染的统计结果。
4. 仅在 profile 证明需要时，考虑在阶段边界物化 `working`（避免后续多个 CPU 测量重复渲染上游图）。

**验收**：
- P4-0 基线中前 5 个同步热点总耗时下降 ≥ 50%，预览总延迟再降 ≥ 10%。
- 报告中的 applied/note 不出现新的「说谎」；现有像素断言、蒙版覆盖率测试全绿。
- 不改变导出像素。

**风险**：代理分辨率改变覆盖率判定 → 逐模块标定并保留全分辨率回退开关；必要时只对预览使用代理。

---

### P4-4 批量导出吞吐与内存

**目标**：在峰值内存不升高的前提下提高批量吞吐。

**改动**：
1. `ParallelBatch` 支持按像素量自适应并发：≤24MP 维持 4；24–45MP 降到 2–3；>45MP 降到 1–2；可由用户设置覆盖。
2. `BatchProcessor` 每个条目使用 `autoreleasepool`；解码与处理尽量流水化（下一张解码与当前张渲染重叠），但受内存预算约束。
3. 复用同一 `CIContext` 与已测量的分析结果；批内逐张配方不同，不跨图复用蒙版。
4. 在 benchmark 中记录 20 张 24MP 批量吞吐与 Peak RSS。

**验收**：
- 24MP × 20 张批量导出吞吐相对基线 **+20%**；Peak RSS 不高于基线 +5%。
- 120MP 单张在并发 1 下不 OOM、不崩溃；取消按钮仍即时生效。
- 导出清单（manifest）与像素输出不变。

---

### P4-5 Release benchmark 与 CI 性能门禁

**目标**：把性能变成可持续的工程指标。

**改动**：
1. `make bench` / `Scripts/benchmark.swift` 支持 release 构建，输出 schema v6 JSON。
2. CI 先以 **record-only** 方式上传 benchmark 产物（避免噪声导致误红）；连续 3 次基线稳定后，再对「预览 p50、24MP 批量吞吐、Peak RSS」设宽松阈值。
3. 在 `docs/development-handover.md` 增加「性能基线」小节与复现命令。

**验收**：
- 任意 PR 可一键产出性能 JSON；数值与本机/CI 机器分别记录。
- 性能回归超过阈值时 CI 给出可见警告（先 warning，后 blocking）。

---

## 4. Track B：R9 人像自然度补全

### R9-1 提取共享「面部光响应」服务

**改动**：
1. 新增 `Sources/PhotoCore/FacialLightResponse.swift`，从 `FacialBoneContourEngine` 提取：
   - `LightResponse`（光向、受光肤色、阴影色比值）；
   - `lightResponse(for face: FaceLandmarkSet, in image: CIImage) -> LightResponse`，支持逐脸；
   - 使用共享静态 `CIContext`，不再每次新建。
2. `FacialBoneContourEngine` 改为调用共享服务，行为保持不变（像素回归）。
3. 新增单测：
   - 光从左/右照，采样到的光向符号相反、高光/阴影色互换；
   - 中性/无人脸时回退中性值；
   - 多脸时每张脸独立，不互相污染；
   - 同一输入多次调用结果确定。

**验收**：骨相模块输出与改动前逐像素一致；新服务单测全绿。

---

### R9-2 剩余涂色模块接入光响应 D&B

分两组，避免一次改太多文件：

**Group A（几何/轮廓类）**：`NoseReshapeEngine`、`JawChinReshapeEngine`、`FacialContourEngine`、`EyebrowReshapeEngine`
- 高光：不再 `col += white * k`，改为向「照片自身受光肤色」提亮，按像素余量 `(1 - min(col, 1))` 衰减，并按光向在背光侧衰减。
- 阴影：不再固定乘 `0.85/0.88`，改为乘「照片阴影肤色 / 受光肤色」的逐通道比值；背光侧权重降低。
- 引导蒙版仍提供位置先验，只改变颜色响应。

**Group B（唇/眼睑/妆容）**：`ExpressionEngine.lip3D`、`EyelidAegyoSalRefinement`、`MakeupEngine` 的高光/修容
- 唇部高光：采样唇部自身受光色或邻近皮肤高光色；保留 R8 的 headroom 逻辑。
- 眼睑/卧蚕：固定 `×0.42/×0.36` 改为照片自身阴影比值；高光改为受光肤色。
- 妆容高光/修容：固定 `(1.0,0.98,0.94)` / `(0.42,0.34,0.28)` 改为照片自身受光/阴影色；口红、腮红、眼影等装饰色保持用户选择（它们是妆容语义，不是光影）。

**每模块必须新增的测试**：
1. **光向翻转一致性**：同一张脸，光从左 vs 右，高光/阴影的作用侧必须跟着变；
2. **无削顶**：引导区外 HDR 高光（>1.0）逐位不变；引导区内也不把 >1.0 压到 1.0；
3. **零权重恒等**：滑杆为 0 时逐位不变；
4. **相对判据**：欠曝/过曝/深肤色合成脸上仍能采样到有效光向与肤色；
5. **报告诚实**：无有效人脸/蒙版为空时不声称 applied。

**兼容性说明**：
- 不改配方字段、不新增版本号（保持 v33）；与 R3/R4/R7 相同，属于**行为修正**，旧配方中这些滑杆非零时像素会变化。
- 若用户要求「旧配方像素绝对不变」，则需新增 v34 门禁并保留旧模板路径；两种方案的成本差异见 §9 待确认问题。

**验收**：
- 每个模块的上述 5 类测试全绿；
- 13 张真实样片 × 相关管线重跑，画廊人工评审通过；
- 引导区外逐位不变；引导区内高光不削顶；
- 全量测试 ≥ 820 项全绿。

---

### R9-3 实拍验收工具化

**改动**：
1. 扩展 `Scripts/evaluate_aesthetic.swift`（或新增探针）：对 13 张样片输出每个模块的客观指标：
   - 高光削顶像素数（引导区外/内）；
   - 皮肤高频纹理保留率；
   - 脸部色度标准差变化（肤色统一）；
   - 光向翻转时的作用侧一致性；
   - 蒙版外最大 |Δ|。
2. 生成 `artifacts/r9-verify/index.html` 画廊 + JSON manifest。
3. 在 `docs/p2-face-naturalness-gap-analysis.md` 增加 R9 小节，记录实测数字与人工评审结论。

**验收**：探针一键运行；指标与人工评审记录归档；不把自动指标冒充审美结论。

---

## 5. 验收标准

### 5.1 性能（相对 P4-0 基线；具体数字以基线实测为准）

| 指标 | 目标 |
|---|---|
| 1500px 预览 p50（人像 8 模块配方） | 下降 ≥ 40% |
| 1500px 预览 p95 | 下降 ≥ 35% |
| 每次预览的 Vision 检测次数 | ≤ 1（首次），拖动中 0 |
| 拖动过程中风格缩图重渲染 | 0（空闲后才刷新） |
| 24MP JPEG 首帧预览 | 下降 ≥ 50% |
| 45MP / RAW 首帧预览 | 下降 ≥ 40% |
| 24MP × 20 张批量导出吞吐 | +20%，Peak RSS ≤ 基线 +5% |
| 导出像素 | 与当前版本逐位一致（性能改动不进入导出路径） |

> 数字在 P4-0 后回填；本机（Intel x86_64）与 CI（Apple Silicon `macos-15`）分开记录，不混用。

### 5.2 P4-0 基线记录（本机已回填）

本机实测日期 2026-11-29，Intel Core i7-8750H，debug WMO 对象，12 张合成语料；报告在 `artifacts/p4-0-verify/benchmark*/benchmark.json`（gitignored）。表中为本机三次运行值；运行 1 的 `styleShelf` 只有 37 张卡片（当时尚未计入 none），不参与 38 卡对比。

| 指标 | 本机 run1 / run2 / run3 | 中位数 | CI（Apple Silicon `macos-15`） |
|---|---|---|---|
| `previewFirstFrame` 24MP JPEG（ms，含解码） | 271.0 / 249.9 / 160.5 | 249.9 | 待测 |
| `previewFirstFrame` 45MP JPEG（ms，含解码） | 774.4 / 1219.8 / 489.7 | 774.4 | 待测 |
| `previewSession` 24MP 首帧（ms，不含解码/烘焙） | 58.2 / 63.5 / 43.4 | 58.2 | 待测 |
| `previewSession` 24MP 步进中位（ms） | 52.3 / 58.6 / 44.3 | 52.3 | 待测 |
| `previewSession` 45MP 首帧（ms） | 86.1 / 53.7 / 20.0 | 53.7 | 待测 |
| `previewSession` 45MP 步进中位（ms） | 42.2 / 61.8 / 44.4 | 44.4 | 待测 |
| `styleShelf` 38 卡总耗时（ms，不含预热） | run2 13844.4 / run3 7261.0 / run4 11387.9 | 11387.9 | 待测 |
| `styleShelf` 单卡中位（ms） | run2 384.1 / run3 144.8 / run4 313.9 | 313.9 | 待测 |
| Peak RSS（MB） | 6716.5 / 7762.3 / 7627.3（run4 7817.2） | 7627.3 | 待测 |
| 全量测试 | 未执行 | — | 待 CI |

- run4（预热分离）：`styleShelf` 预热仅 3.3ms（跨进程热缓存），38 卡计时 11387.9ms；`previewSession` 24MP 首帧/步进 22.0 / 19.7ms，45MP 34.8 / 28.1ms；Peak RSS 7817.2MB。
- 运行 1 的 `styleShelf` 为 37 卡（未含 none），不参与 38 卡统计；其预览数据仍列入上表。

**方差结论（重要）**：本机 debug 运行远未达到计划中的「三次方差 < 10%」——`previewFirstFrame` 24MP 160–271ms、`previewSession` 阶段总耗时 1.3–2.6s、`styleShelf` 38 卡 7.3–13.8s，重阶段 `makeup` 197–468s。原因是 debug 对象、共享 Intel 机器、Core Image 缓存/热状态和 6.7–7.8GB 峰值内存。**P4-0 数字只能作为方向性基线；P4-5 必须用 release + 固定 CI 机器，并以三次中位数/区间判定，不能拿本机单次数字设硬门槛。**

**如何解读**：`profile.stageMilliseconds` 是 `PhotoEngine.process` 内部的 CPU 间隔，不是 GPU kernel 时间。Core Image 惰性构图，本机 `previewSession` 的阶段总和只有 0.6–1.8ms，而首帧/步进是 20–86ms；真正的像素工作发生在最终栅格化。P4-0 的性能基线以首帧、步进中位数、`styleShelf` 总耗时和 Peak RSS 为准；阶段数据用于定位 Vision/强制同步点（这些阶段会明显大于 0），不能当作 GPU 分解。需要 GPU 细节时看 `os_signpost` 的 Instruments 时间线。

### 5.3 功能 / 画质

- 7 个模块全部改为照片采样光响应，固定白/固定暗模板清零（`grep` 可验证）。
- 每个模块 5 类测试（光向翻转、无削顶、零权重恒等、相对判据、报告诚实）全绿。
- 13 张真实样片画廊人工评审通过；不出现「高光被压到 1.0」「背光侧反而更亮」「贴纸高光」。
- 配方保持 v33；不新增字段、不调整管线顺序。

### 5.4 工程门禁

- `swift build -j 2`、`make check` 全绿（≥ 820 项）。
- 新增性能测试/benchmark 可重复运行；CI 先 record-only，稳定后再加阈值。
- `bash Scripts/build_app.sh` 与 `verify_app.py` 通过（打包路径未受影响）。
- 文档同步：本计划、`docs/DECISIONS.md`（预览代理/缓存边界）、`docs/development-handover.md`（性能基线与新命令）。

---

## 6. 风险与回滚

| 风险 | 影响 | 缓解 |
|---|---|---|
| 参考图语义偏差 | 局部蒙版预览错位/不一致 | 像素等价测试；单遍参考图只在预览启用；导出路径不变 |
| 检测缓存 key 漏字段 | 预览与导出一致性 | key 覆盖检测前全部设置；切图/换镜头清空；导出不传缓存 |
| 预览代理色彩差异 | 用户看到的预览与导出略有差异 | 平均 ΔE < 1.5、最大 < 3 的门槛；只影响预览；UI/文档标注代理 |
| 风格缩图短暂陈旧 | 用户以为风格没更新 | 保留旧图 + 空闲刷新；不空白闪烁 |
| 代理分辨率改变覆盖率 | 报告 note 与蒙版判定变化 | 逐模块标定；保留全分辨率回退 |
| R9 改变旧配方像素 | 与「旧配方兼容」预期冲突 | 明确按 R3/R4/R7 的行为修正处理；release notes 记录；如需绝对兼容则加 v34 门禁 |
| 性能数字受机器/负载影响 | 验收争议 | 固定语料、三次取中位、本机/CI 分开记录；相对基线比较 |

**回滚**：每个阶段独立分支/PR，性能改动只影响预览路径的可用开关（如 `previewProxy`）；R9 按模块组回滚。

---

## 7. 执行顺序与 PR 拆分

**前置**：合并 R8（PR #9）到 `main`，避免 `ExpressionEngine.swift` 冲突。

| 波次 | PR | 内容 | 可并行 |
|---|---|---|---|
| W0 | `perf/p4-0-instrumentation` | P4-0 度量与 benchmark v6 | 否 |
| W1 | `perf/p4-1a-single-pass-preview` | 单遍参考图 + 像素等价测试 | 与 W1b、R9-1 并行 |
| W1 | `perf/p4-1b-style-preview-decoupling` | 风格架独立队列 + 去抖 + 可见性 | 与 W1a、R9-1 并行 |
| W2 | `perf/p4-1c-face-analysis-cache` | Vision/蒙版缓存 | 否（依赖 W1a） |
| W2 | `perf/p4-2-preview-decode` | 预览低分辨率解码 | 与 W2b 并行 |
| W2 | `feat/r9-1-shared-light-response` | 共享光响应服务 | 与 P4-2 并行 |
| W3 | `perf/p4-3-sync-audit` | profile 驱动的同步治理 | 与 R9-2A 并行 |
| W3 | `feat/r9-2a-geometry-light-response` | 鼻/下颌/外轮廓/眉 | 与 P4-3 并行 |
| W4 | `feat/r9-2b-lip-eye-makeup-light-response` | 唇 3D/眼睑/妆容高光修容 | 否（与 R9-2A 文件不重叠，可并行） |
| W4 | `perf/p4-4-batch-memory` | 自适应并发与内存 | 与 R9-2B 并行 |
| W5 | `feat/r9-3-real-photo-harness` | 实拍指标与画廊 | 否 |
| W5 | `perf/p4-5-benchmark-gate` | release benchmark + CI 记录 | 否 |

> 实现记录：P4-1a/1b/1c 三块已在 `perf/p4-1-preview-pipeline` 合并落地（单遍参考图 + 风格架解耦 + 检测缓存），便于一次做像素/缓存/队列验证；后续如需缩小评审面，可按文件边界拆成三个 PR。
>
> P4-2 已在 `perf/p4-2-preview-decode` 实现并创建 PR #14；PR #13 合并后，PR #14 的 base 改为 `main`。
>
> 每个 PR 仍按项目纪律：定向测试 → 全量 `make check` → 包校验（如涉及打包）→ 更新 release notes。

---

## 8. 非目标（本计划不做）

- RAW 引擎自研 / LibRaw 回退实施（仍缺真机 RAW 样片，见 `docs/raw-engine-evaluation.md`）。
- AI 降噪、生成式 AI、云协作/多端、排版/视频。
- 新配方字段或版本升级（R9 走行为修正；若必须升版，单独评审 v34）。
- 全面重写 Core Image 管线为 Metal compute；本轮以调度、缓存、解码、同步为主，重写留给有 profile 证据的下一轮。

---

## 9. 待确认问题（需要拍板）

1. **性能优先级**：是否同意「预览交互延迟优先于批量吞吐」？若是，P4-1/P4-2 先于 P4-4。
2. **R9 范围**：7 个模块全做，还是先做用户最容易看到的鼻/下颌/妆容高光？
3. **旧配方像素**：R9 按 R3/R4/R7 的「行为修正」处理（旧配方像素会变），还是新增 v34 门禁保留旧路径（成本约 +3–5 天）？
4. **RAW 预览**：是否接受 `scaleFactor` 代理（不改颜色处理）作为第一版？`isDraftModeEnabled` 是否只作为拖动中的快速档？
5. **验收机器**：13 张真实样片与本机 Intel 环境是否仍可用？CI 的 Apple Silicon 性能数字是否作为主基线？
