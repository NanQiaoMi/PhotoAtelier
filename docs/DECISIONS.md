# PhotoAtelier 关键架构与工程决策记录（DECISIONS.md）

> 按 ADR（Architecture Decision Record）精简记录重要技术取舍与踩坑结论，防止后续迭代重复踩坑或推翻既有合理约束。

---

## ADR-001：GitHub Actions CI 采用 `macos-15`（Apple Silicon）+ Rosetta `arch -x86_64`

- **背景**：`Scripts/prepare_lensfun.py` 锁定提取 `x86_64` 架构的 Lensfun wheel，并在运行时校验 `platform.machine() == "x86_64"`。同时，GitHub Actions 提供的 `macos-15-intel` 无头虚拟机缺少完整 Metal GPU 支持，创建非软件渲染 `CIContext` 会触发 `IOAccelerator` 的 `IOAccelLogContextLeak` 崩溃及 NaN 区域检测异常；而 `macos-14` runner 配置在当前账号下已停用。
- **决策**：在 `.github/workflows/ci.yml` 中采用 `runs-on: macos-15`（Apple Silicon 具备完整 Paravirtualized Metal GPU），并通过 Rosetta `arch -x86_64` 显式调用系统自带的通用二进制 `/usr/bin/python3` 与 `/usr/bin/swift` 执行依赖准备、编译和全量测试；同时将 7 个测试类中非惰性的 `CIContext` / `PhotoEngine` 实例属性改为 `private static let` 惰性共享。
- **影响**：无需改动产品渲染代码或放宽测试条件，PR #6 实测稳定跑通 814/814 全量测试；需注意必须写全路径 `/usr/bin/python3`，避免命中仅含 `arm64` 切片的 Homebrew `python3`。

---

## ADR-002：人像精修全链路采用「照片自身相对判据」与「皮肤权重归一化模糊」

- **背景**：P3-E4 与 R1–R6 实拍人像评审发现，牙齿、眼白、虹膜清晰度、去油光与去头发等模块在欠曝或逆光真实照片上静默失效或反向破坏，原因均是用绝对亮度阈值（如 `L* > 60`、`lum > 0.70`）硬编码了单一影棚布光；同时普通盒式模糊会在脸缘把背景平均进来，形成亮/暗边缘光晕。
- **决策**：
  1. 肤色/毛孔/油光/牙齿/眼白/虹膜/头发分离全部改用相对于当前照片或当前人脸自身的统计量（分位点、中位亮度、实测纹理幅度中位数）作为门限与对比支点；
  2. 皮肤低频参考统一采用归一化卷积形式 `boxBlur(L · w) / boxBlur(w)`（`w` 为皮肤有效覆盖权重乘以非保护区权重），背景、发丝与五官不参与皮肤参考均值计算。
- **影响**：使人像模块行为随照片曝光、肤色与传感器噪点自适应迁移，且皮肤边界与保护区外保持零光晕、逐位不变。

---

## ADR-003：R7 祛瑕采用「双尺度 + 残差符号分离连通域 + 旋转不变二阶矩门控」

- **背景**：R6 实测表明原单尺度 `BlemishRemovalEngine`（低通半径 `~5 px`，面积上限 `pixelCount / 500`）对半径 `≥ 5 px` 的真实痘印与色斑消除率仅 0–9%；但简单放大半径与面积又会出现三个问题：暗斑与外围相反符号的低通正残差光晕环在 4-邻域下粘连导致整体超限、大斑点修补目标被自身拉暗残留灰坑、水平与斜向泪沟/法令纹/皱纹被误删。
- **决策**（PR #7，`Sources/PhotoCore/BlemishRemoval.swift`）：
  1. 保持精细尺度（`0.4%` 长边，最小 4 px）并新增中等尺度（`1.8%` 长边，最小 14 px），均采用皮肤权重归一化模糊；
  2. 按残差正负号（`-1` 暗斑 / `+1` 亮斑）分别做 4-邻域连通，杜绝与相反符号光晕环粘连；
  3. 中等尺度检测出斑点后，将其掩码从皮肤权重中剔除再重算干净低频基线，修补目标取干净基线并做 2 px 软边羽化；
  4. 对中等尺度以及精细尺度面积 `≥ 12 px` 的连通域计算二阶中心矩等效椭圆长短轴比 `sqrt(λ1 / λ2) <= 2.3`，在水平、垂直与任意斜角下统一拦截细长折痕，同时保持 `keepSpots` 跨尺度护痣。
- **影响**：零配方字段与版本号改动（保持 v33），旧配方行为兼容；CI 实测 817/817 全绿，半径 6–11 px 大痘印显著消除且水平/45° 斜向折痕与大号暗痣完整保留。

---

## ADR-004：`TonalCurve` 延伸高光段以精确乘法 `* 0.0625` 替代除法 `/ x7`

- **背景**：`TonalCurveEngine` 内核其他除法均已使用 `refinedReciprocal` 规避 Core Image 软件 JIT 近似倒数指令（约 12–13 bit 精度、`~1.22e-4` 误差），但高光延伸段 `x >= x7`（`x7 = 16.0`）遗留了裸除法 `output4567.w / x7`，在 macOS 15 软件渲染器上触发了 `TonalCurveTests.testSoftwareAndMetalContextsRenderCurveWithinFloatTolerance`（`1e-5` 容差）失败。
- **决策**（PR #6，`Sources/PhotoCore/TonalCurve.swift`）：改为 `x * (output4567.w * 0.0625)`，`1 / 16.0` 在 IEEE 754 中精确表示，零近似误差。
- **影响**：不放宽任何精度断言即可实现 CPU 软件渲染与 Metal 渲染跨后端严格一致。

---

## ADR-005：RAW 解码采用 `CIRAWFilter` 主路径 + `LibRaw 0.21.5` 动态链接回退

- **背景**：`CIRAWFilter` 拥有 Apple 官方 demosaic 与相机色彩标定，但旧 macOS 上缺失新型号相机支持；macOS 13 deployment target 亦无法使用仅 macOS 27 才提供的系统 CoreML 降噪（`decoderVersion = .version9`）。
- **决策**（`docs/raw-engine-evaluation.md`）：保持 `CIRAWFilter` 为主解码器，仅在失败时回退到随包动态链接的 `LibRaw 0.21.5`（LGPL-2.1，跟随 Lensfun 分发合规模式），并在 `analysis.decoder` 中如实标注 `"LibRaw"`；CoreML 降噪本期不做。
- **阻塞**：待获取 1–3 张真机 RAW 样片或确认目标相机型号后解锁实施。

---

## ADR-006：预览采用单遍参考图 + 仅地标的检测缓存，导出路径不参与

- **背景**：P4-0 基线确认预览在参数变化时会先跑 `maskReferenceImage`、再跑完整 `process`，两遍管线各自可能触发 Vision 人脸检测；同时 38 张风格缩图与预览共用同一条串行队列。直接对导出管线做缓存会带来「预览/导出不一致」与旧配方像素风险。
- **决策**（P4-1，`perf/p4-1-preview-pipeline`）：
  1. `ProcessedPhoto.referenceImage` 固定为 `applyLocalMask` 之前的工作图，语义与 `maskReferenceImage` 相同；预览复用它做蒙版检查、区域建议、风格缩图，导出忽略该字段。`maskReferenceImage` 保留为兼容 API 与像素基线。
  2. `PreviewAnalysisCache` 只在预览调用方传入。缓存值仅为 `FaceLandmarkSet`（不存像素、不存语义蒙版）；`liquifyKey` 只覆盖基础影调/几何，`primaryKey` 再覆盖液化/调色工具/镜头效果/修复画笔，makeup/multiPerson 只取影响检测人脸上限的布尔值。
  3. 缓存生命周期由 AppModel 按照片持有，`cacheKey`（路径 + 镜头设置 + 修改时间 + 文件大小）变化时清空；导出与批量不传缓存，始终重新检测。
  4. 风格架使用独立 utility 串行队列；预览结束后 0.6s 空闲才请求缩图，且只有风格架展开或风格库打开时才请求。新请求保留旧缩图直到替换图到达；`baseToken` 只在参考图像素变化时推进。
- **影响**：拖动人像/妆容/表情等检测之后的滑杆时，重复帧只复用首次检测；只有影调、几何、液化、调色工具、镜头效果或修复画笔等检测输入变化时才重新检测。风格缩图不再抢占预览队列，也不再在拖动过程中反复取消/重排。参考图、缓存与 LUT 语义上下文均为 ephemeral，不进入配方/清单 JSON；导出像素路径不变。

---

> 注：ADR-007–012 由尚未合入的 P4/M3 分支占用；本 PR 沿用同一序列，避免合并时重号。

## ADR-013：回收站采用「目录索引软删除 + 过期墓碑」，原图始终只读

- **背景**：G-04 需要 30 天可恢复的回收站，但工程红线禁止移动/删除用户原图；若过期只删记录，重扫会让照片重新出现。
- **决策**：
  1. `FolderCatalog` 增加可选 `trash` / `project`；旧 `version=3` JSON 缺字段解码为 `nil`，不改原子写。
  2. `TrashBin.records` 保存活动软删除项；`purgedPaths` 保存过期或“清空”后的墓碑。`hiddenPaths = records ∪ purgedPaths` 驱动资料库过滤。
  3. 30 天边界为 `now >= deletedAt + 30d`；过期与清空只改索引，不触碰原图。恢复会同时移除记录与墓碑。
  4. 轻项目化只增加“目录即项目 + 可编辑显示名”，不改磁盘目录名。
  5. 打开回收站或恢复前先执行过期清理；已过期项转墓碑并拒绝恢复，避免长时间会话绕过 30 天规则。
- **影响**：旧目录索引兼容；配方、像素与导出路径不变。**未验证**：30 天自动清理在真实长时间会话中的 UI 表现。

---

## ADR-014：导出模板是应用级 JSON，不进入配方

- **背景**：G-05 需要可保存/重放的导出配置，但导出模板属于工具偏好，不应改变照片配方或像素。
- **决策**：
  1. `ExportTemplate` 存入 `Application Support/PhotoAtelier/export-templates.json`，原子写、最多 50 个、名称 1...40 字符且大小写不敏感去重。
  2. 快速档固定 JPEG/sRGB/0.90/长边 2048/去隐私元数据；自定义档快照当前 `ExportSettings`。
  3. 应用模板时复制导出字段，但保留目标 `recursive`；模板不写入 Recipe，不改变版本门禁。
  4. 保存前复用 `WatermarkSettings` / `DeliverySettings` 校验以及后缀、文件名模板规则，避免“模板保存成功、导出才失败”。图片水印的本地路径属于用户配置，可能随模板持久化，但不包含照片像素或照片自身的路径。
- **影响**：导出模板可独立回滚；旧配方像素与导出路径不变。

---

## ADR-015：妆容主题是 UI 宏，不新增配方字段

- **背景**：G-08 需要组合妆容预设，但现有 `MakeupSettings` 已覆盖全部滑杆，新增字段会无谓抬高版本门禁。
- **决策**：
  1. `MakeupThemePreset` 仅提供目标 `MakeupSettings`；`MakeupThemeMath` 负责逐项插值与反查。
  2. 套用通过 `performUndoableEdit` + `updateMakeup` 一次完成，保留多人分人路由，可一步撤销。
  3. 0% 精确保留当前值，100% 精确等于主题；不新增字段、不改 v33 门禁。
- **影响**：主题可独立调整或整体撤销；旧配方像素不变。**未验证**：真实客片的主题审美标定。
