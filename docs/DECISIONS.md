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

## ADR-011：色阶 / 可选颜色 / 三原色校准作为可选的 v34 配方组

- **背景**：像素蛋糕对照矩阵中「色阶（levels）/ 可选颜色（9 色 CMYK）/ 校准（三原色）」是性价比最高的一组调色缺口；但新增字段必须保证 v1–v33 旧配方像素不变，且不能用「静默降级」把非中性参数塞进旧版本。
- **决策**（`Sources/PhotoCore/GradeTools.swift` + `Models.swift` + `PhotoEngine.swift`）：
  1. 新增 `AdjustmentSettings.gradeTools: GradeToolsSettings?`，内含可选 `levels` / `selectiveColor` / `calibration`；旧 JSON 缺失时解码为 `nil`，中性组也不会抬高配方版本。
  2. 管线位置固定在现有 `colorTools`（曲线/HSL/分级）之后、`lensEffects` 之前：`levels → selectiveColor → calibration`；每个子引擎在非中性时才创建滤镜，中性聚合直接返回原 `CIImage` 对象。
  3. `Recipe.validateVersion()` 支持 `1...34`，非中性 `gradeTools`（含 `automatic.baseline` / `automatic.referenceSettings`）在 `<34` 时抛错；`PhotoEngine.requiredRecipeVersion` 在任一作用域非中性时返回 34。
  4. 色阶在显示编码 sRGB 上先主通道后 R/G/B；可选颜色用 OKLab 色相/彩度/明度权重做相对 CMYK 偏移；校准按线性 RGB 正通道占比旋转 OKLab 色相并缩放彩度。纯 Swift 求值与 CIKernel 使用同一公式，便于无 Xcode 环境做数值契约验证。
- **影响**：v1–v33 旧配方像素路径不变；v34 保存时自动升级；报告复用 `ColorToolsReport.stages` 追加 `levels` / `selectiveColor` / `calibration`，不新增必填 JSON 字段。**未验证**：真实客片的审美标定；本机只能做 typecheck + 合成像素探针，`swift test` 与 GUI 仍交 CI/完整 Xcode。

---

## ADR-012：G-03 色标/旗标/排序与 G-07 肤质预设保持「会话态 / UI 宏」

- **背景**：像素蛋糕的网格视图、六维排序、色标/旗标与肤质预设（哑光/缎面/水光）感知强、实现成本低；但它们不应污染配方结构与版本门禁，也不应把个人筛选习惯写进原片或交付清单。
- **决策**：
  1. G-03 的 `PhotoColorLabel` / `photoFlags` / 排序维度 / 网格列数全部是 `AppModel` 会话态，按 `PhotoItem.id` 保存；切换资料库时清空，不写入配方、本地索引或磁盘。
  2. 纯排序逻辑放在 `PhotoLibrarySorter`，六维键与升降序语义由单测锁定；相等键用输入索引稳定打破平局，过滤后排序不修改源数组。
  3. G-07 的 `SkinTexturePreset` 只是把已有 `skinSmoothing` / `gloss` / `texture` / `structure` / `dodgeBurn` 五个滑杆按程度插值，属于 UI 宏；不新增配方字段、不改 v33 门禁，套用后仍可逐项微调并 ⌘Z 撤销。
- **影响**：这三项能力可独立回滚，不改变旧配方像素；色标/旗标不持久化是刻意取舍，避免在未完成本地索引迁移前引入新的磁盘契约。**未验证**：网格在极窄侧栏（6 列）下的视觉密度、真实客片的肤质预设审美标定。

---

## ADR-016：目录索引按文件夹保留未写入快照，绝不静默覆盖或丢弃

- **背景**：评级、调整与虚拟副本保存在目录索引 JSON 中。旧实现用单个延迟任务写盘，退出或换文件夹时会丢掉最后的修改；索引损坏时会被空记录覆盖；编辑虚拟副本会写进主版本。
- **决策**（PR #30）：
  1. **保存**：`CatalogSaveCoordinator` 为每个文件夹保留至多一份未写入快照，防抖 0.35 s 后在后台串行写盘；写盘经 `mergeAndSave` 合并到磁盘上的最新索引。
  2. **重试**：快照只有写入成功后才移除。失败的快照不受切换文件夹影响，在下一次任意保存或退出时重试。
  3. **重新载入**：先取未写入快照，再读磁盘索引，并以快照为准叠加；主线程不等待写盘。只有退出时调用会阻塞的 `flush()`，失败则由用户决定返回应用或放弃。
  4. **损坏恢复**：无法解码的索引先改名为 `*.corrupt-<UUID>.json` 再新建，并告知用户位置；存在但无法读取时，暂停写入该文件夹。
  5. **版本归属**：调整与 LUT 只写入当前激活的版本。离开主版本前，若其尚无存储的调整，则固化它正在显示的文件夹配方，绝不使用副本的调整。
- **影响**：索引格式与配方版本不变，无需迁移。未写入快照只在内存中，应用崩溃时仍可能丢失最近一次防抖窗口内或持续保存失败的修改。

---

## ADR-017：撤销记录按照片版本分开，跨照片操作可在紧接其后时整批撤销

- **背景**：旧实现全库共用一条撤销记录。切换照片或虚拟副本后按 ⌘Z，会把上一张的旧参数套到当前版本并自动保存；批量同步只能恢复当前照片，误删的虚拟副本无法找回。
- **决策**（`VersionedUndoHistory`）：
  1. **归属**：每个主版本与虚拟副本各有一条 `UndoHistory`，撤销、重做与历史面板只作用于屏幕上的版本。
  2. **整批撤销**：批量同步、新建与删除副本额外记为一次 `LibraryEdit`。只有在操作时所在的版本上、且之后没有其他编辑、撤销或重做时，才能整体撤销或重做；此后每张同步过的照片仍可单独撤销自己的那一步。菜单与工具栏显示下一步会撤销什么，便于区分单步与整批。
  3. **继承配方**：整批撤销会恢复「未单独调整」状态（`adjustments == nil`），照片继续跟随文件夹配方。
  4. **未记录的变化**：自动分析等不经编辑改变参数时，下一次编辑前先补记当时状态，撤销回到用户看到的画面。
  5. **全局状态**：自动方案与场景意图由所有照片共用，只有被撤销的那一步改过它们时才恢复；在其他照片上改动后，本照片的旧记录会先改用新值，再记录下一次编辑。
- **影响**：只存在于本次会话，换文件夹时清空；不改变配方、索引格式或像素输出。全部记录合计上限 5000 步（约 40 MB），超出时先忘记最久未编辑的版本。
