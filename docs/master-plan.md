# 光屿 Photo Atelier · 总目标与像素蛋糕（PixCake 10.1）对照路线

**日期**：2026-12-01（Asia/Shanghai）
**基线**：`main` @ `40af295`（R10-1 FaceLocalFrame）+ 本 PR（M3）
**竞品口径**：像素蛋糕桌面版 **10.1**（2026-11-09 更新日志）官方站点/知识库一手抓取，证据等级 A/B/C/D 见 §2.4 说明
**本项目口径**：源码 + 测试 + 本轮真实运行过的探针（`Scripts/probe_*.swift`），未跑到的项如实标注

> **状态**：P4-2/P4-3/P4-4 与 G-02 首片已在独立分支/PR 中完成，尚未合入 `main`；本 PR 仅含 M3（G-01/G-03/G-07），相关章节保留为路线与验收记录。

---

## 0. 一句话结论

**光屿不需要变成「像素蛋糕的复制品」，需要变成「离线也能交付 80% 商业精修」的本工作站。**
本轮与其再堆滑杆，不如把**用户能感知的两件事**先做实：

1. **预览解码入口统一且可核对**（P4-2：先把「缩略图直解」这条看似更快的路径**实测证伪**——本机多数夹具慢（最多约 2.1×）、无任何夹具更快，于是默认仍走逐位等价的全解码路径，但把入口、代理尺寸、来源标记与等价性测试全部固化下来）；
2. **批量稳定性**（P4-4：并发窗口从「固定 4」改为**按像素预算自适应**，45MP/120MP 不再按 24MP 的窗口硬顶，实际窗口写进清单）。

这两项都不改配方、不改版本门禁（v33）、不改导出像素，属于「可量化、可回滚、可复现」的优化；它们把后续追功能的成本降下来。

---

## 1. 产品目标（本轮定义，作为所有排期的上游）

### 1.1 定位

| 维度 | 目标 | 反面（明确不做） |
|---|---|---|
| 形态 | macOS 原生单机工作站，**离线优先**，无账号、无联网、无计费 | 云空间/团队账号/按张计费/ERP |
| 用户 | 独立摄影师、小型工作室、需要处理客片但不能外传的人 | 影楼全流程 B 端平台 |
| 差异点 | **色彩可解释**（LUT 合同/域外保护/色域映射）、**批量安全**（原子写入/不覆盖/逐张清单）、**可验证**（测试+探针+证据分级） | 「AI 一键商业大片」营销式承诺 |
| 成功标准 | 一次导入 200 张 → 评级筛图 → 人像精修 → 追色 → 批量导出交付页，**全程离线、全程可回退、每步有报告** | 功能数量对齐 |
| 边界 | 生成式 AI、视频、排版/相册/云协作**不做**；用「导出通用格式交给专业工具」替代 | — |

### 1.2 三个不可让步的工程底线

1. **配方前后兼容**：v1–v33 旧配方像素不变；新增能力默认中性、需要显式开启。
2. **导出可信**：不覆盖、原子安装、坏图隔离、逐张 JSON 清单、原图哈希不变。
3. **结论必须有证据**：没跑过的验证不许写「通过」；探针/测试/日志三选一，且注明环境（Intel 本机 / CI Apple Silicon）。

---

## 2. 能力对照矩阵（像素蛋糕 10.1 vs 光屿）

判定图例：**✅ 已覆盖**（有源码 + 测试/探针证据）｜**🟡 部分**（有基础但缺关键子项）｜**🔴 缺口**｜**⛔ 不做**（战略上放弃，附替代策略）

### 2.1 图库与选片

| 能力（PixCake） | 光屿现状 | 判定 | 证据/备注 |
|---|---|---|---|
| 项目化管理 + 回收站 30 天 | 目录级图库（`PhotoLibraryIndex.FolderCatalog`），无项目/回收站 | 🔴 | 目录即项目；回收站需要「只读索引 + 软删除」两件事，成本中 |
| 网格视图、每行张数可调、全效果/原图切换 | 列表 + 单图 + 前后对比 + 原尺寸检查 | 🟡 | 缺网格多选视图 |
| 星级/旗标/色标 + 快捷键 | 星级、废片、旗标、色标（均写入目录索引）、筛选（`cullFilter`） | 🟡 | 旗标/色标尚无快捷键与筛选 |
| 多条件筛选 + 六维排序 | 按评级/废片/挑图建议筛选；排序固定路径序 | 🟡 | 排序维度需补 |
| 虚拟副本（同源聚合、Cmd+'） | `VirtualCopy` + `VirtualCopyExportMode` | ✅ | 已有导出语义 |
| AI 挑图（10 场景模板、闭眼/欠曝/过曝/模糊/重复、敏感度） | `QualityAnalysis` + `BurstGrouping`（dHash 分组）+ 会话挑选 | 🟡 | 缺「场景模板/敏感度/人物属性条件」 |
| 传输列表 / 导出任务列表 | 批量事件流 + 单批次进度 | 🟡 | 无跨批次任务历史 |

### 2.2 人像精修（最大价值区）

| 能力（PixCake） | 光屿现状 | 判定 | 证据 |
|---|---|---|---|
| 祛斑祛痘（祛痘/祛斑/质感保留子滑杆）、祛痣（护痣模式） | `BlemishRemoval`：双尺度 + 残差符号连通 + 二阶矩折痕门控，`keepSpots` | ✅ | ADR-003 |
| 去油光/黑眼圈/眼袋/唇纹/颈纹/双下巴 | `FacialZonalRefinement`（分区）+ `BodySkinRefinement` | 🟡 | 需逐项对照滑块粒度 |
| 7 类面部祛纹（抬头/川字/眼周/鼻背/法令/脸颊/木偶/嘴周） | 分区祛纹引擎已有分区概念 | 🟡 | 缺「左右分开」 |
| 磨皮四式（中性灰平整/立体、质感、高低频、水润） | `SkinSmoothingEngine`（去高频 + 边缘保护 + 归一化模糊）+ `FrequencySeparation` | ✅ | 有测试；缺「水润/哑光/缎面/水光」预设枚举 |
| 肤质预设 + 光泽/纹理/清晰三滑杆 | 结构/纹理/dodgeBurn/磨皮滑杆 | 🟡 | 缺预设组合 |
| 肤色：透亮/美白/红润/8 色/色温色调/多人统一/脸身统一 | `PortraitRefinement` 多人肤色统一（以最亮脸为参考）+ 肤色模块 | 🟡 | 缺「肤色选择 8 色」与全身统一吸管 |
| 妆容（眉/眼/唇/腮红/修容/主题库/局部减淡） | `MakeupEngine`：唇/眼影/腮红/眉/眼线/睫毛/美瞳/高光/修容 | 🟡 | 无「主题妆容库 + 素材数量」；减淡需补局部 |
| 牙齿（美白/排齐/露龈/修复）、眼白/红血丝/眼神光 | `EyeTeethRefinement` + `EyeCatchlightPattern` | ✅ | 有图案枚举与相对判据 |
| 手部美化（中性灰/祛青筋/手型） | `BodySkinRefinement` 含手部 | 🟡 | 手型（几何）未做 |
| 身体祛瑕疵/妊娠纹/纹身蒙版/儿童变体 | 身体皮肤精修基础 | 🟡 | 纹身蒙版需新功能 |
| 表情管理（完美表情、露齿笑分档、嘴角） | `ExpressionEngine`（微表情 + 唇 3D） | 🟡 | 缺「多脸替换式完美表情」（需生成式，⛔） |

### 2.3 美型 / 液化 / 身体

| 能力 | 光屿现状 | 判定 |
|---|---|---|
| 7 脸型预设 + 全套轮廓滑杆 | `FaceReshape` + `FacialContourEngine` + `JawChinReshapeEngine` + `NoseReshapeEngine` + `EyebrowReshapeEngine` + `EyeShapeEngine` | 🟡（滑杆齐、预设组合缺） |
| AI 面部流畅 / 颌面矫正 / 3D 塑颜 / 面部提拉 | 骨相光影 `FacialBoneContourEngine` + 面部光响应 | 🟡（提拉/3D 位移缺） |
| 全身美型（瘦身/增高/天鹅颈/直角肩/腰腿…） | `BodyReshapeEngine`（3D 骨骼点 + 姿态） | ✅（子项需对照） |
| 手动液化 9 工具（变形/重建/平滑/旋转/褶皱/膨胀/左推/冻结/解冻） | `LiquifyWarp` + 笔刷几何 | 🟡（重建/冻结/解冻缺） |
| **AI 液化背景修复**（10.1 新增） | 液化有边界保护，无独立「背景线修复」开关 | 🔴 |
| 对称液化（证件照） | 证件照模块有对称辅助 | 🟡 |

### 2.4 背景 / 证件照 / 天空 / 布景

| 能力 | 光屿现状 | 判定 |
|---|---|---|
| 纯色背景祛穿帮/祛瑕疵/光影均匀/祛色彩断层 | `BackdropRefinement`（含穿帮、褶皱、断层色带） | ✅ / 🟡（背景布祛褶皱 10.1 单独滑杆缺） |
| 证件照换背景（推荐色/RGB/HEX/吸管/素材）+ 边缘 + 阴影 + 排版印刷 | `CertificatePhotoSettings` + `IDPhotoLayout`（尺寸/DPI/纸张） | ✅（抠像模式「自然/标准」预设缺） |
| 换天空（素材 + 位置/角度/色温/虚化/人景映射/水面反射） | `SkyEnhancement`（天空检测 + 五种预设 + 大气重打光） | 🟡（素材库与水面反射缺） |
| AI 布景 / 场景增强 / 背景扩图 | `BackgroundReplacement`（合成替换） | 🟡（生成式部分 ⛔，本地合成已做） |
| 换衣 / 衣服祛皱 / 边缘平整 / 裙子蓬松 | `ClothingRefinement` | 🟡（AI 衣物精修 ⛔） |

### 2.5 调色 / RAW / 预设

| 能力 | 光屿现状 | 判定 |
|---|---|---|
| 影调全套（曝光/对比/高光/阴影/白/黑/纹理/清晰/祛雾/鲜艳度/饱和度） | `AdjustmentSettings` + `TonalCurve`（五区 EV）+ 局部细节 | 🟡（祛雾/鲜艳度独立滑杆缺） |
| 曲线（RGB/亮度/单通道/参数曲线/吸管） | `ColorCurves`（RGB + 亮度 + 单通道 + S 曲线） | ✅ |
| HSL 8 色相 | `HSLSettings`（8 带 × 色相/饱和/亮度） | ✅ |
| 颜色分级三色轮 | `ColorGradingSettings` | ✅ |
| **色阶（levels）** / **可选颜色（9 色 CMYK）** / **校准（三原色）** | 均无 | 🔴（性价比高，见 §3 M3） |
| 配置文件（4 内置 + .xmp 导入）、透视矫正（引导线）、镜头暗角/色差 | 镜头暗角/色差 `LensEffects` ✅；透视/配置文件 🔴 | 🟡 |
| 颗粒/光晕 | `CreativeEffects` | ✅ |
| RAW：系统 `CIRAWFilter`、16bit 线性工作空间、RAW 原格式导出 | `decodeRAW`（全分辨率、关闭重复处理、baseline 保留） | ✅（自研引擎 ⛔） |
| **AI 降噪**（RAW 专属、标准/强力/自动） | 主动关闭 decoder 降噪，无 AI 降噪 | 🔴（需 CoreML 模型，评估中） |
| 滤镜/LUT（70+ 分类） | 18 LUT + 原色、`.cube` 严格校验、5 输入空间、逐图适配 | 🟡（数量少、质量体系更强） |
| AI 追色（样片库/推荐/局部/双模型/2.0 生成式） | `ReferenceColorMatch`（OKLab 统计匹配 + 局部 + 强度） | 🟡（无样片库与生成式） |
| AI 色彩风格（15 风格 + 程度 0–200） | 内置风格 + 逐图适配 | 🟡 |
| 多图色彩统一（以当前图为参考） | 无跨图 WB 统一 | 🔴（本地可行，M3） |

### 2.6 批量 / 导出 / 交付

| 能力 | 光屿现状 | 判定 |
|---|---|---|
| 批量同步（勾选功能组） | `AdjustmentSync` + `SelectiveSyncSheet` | ✅ |
| 导出：格式/品质/缩放/重命名/水印双版本/HEIC | `ExportSettings` + `WatermarkRenderer` + `ExportResizeSettings` | ✅ |
| 导出三档（快速/自定/排版印刷）+ 模板保存 | 自定导出 + 证件照排版；无「导出模板」 | 🟡 |
| 客户选片/交付（二维码/小程序/付费下载） | `DeliveryGallery`（离线 HTML + PDF 接触表 + 隐私剥离）+ `DeliveryServer`（局域网） | ✅（云与计费 ⛔） |
| 联机拍摄（有线/无线/FTP、9 品牌、实时参数） | `TetheredWatchManager`（热文件夹）+ `TetheredWatchSheet` | 🟡（相机 SDK ⛔） |
| **批量自适应并发** | 本轮 P4-4 落地：像素预算 96MP + 清单记录实际窗口 | ✅ **本轮新增** |

### 2.7 平台 / 体验

| 能力 | 光屿现状 | 判定 |
|---|---|---|
| 六端（Win/macOS/鸿蒙/iPad/iPhone/Android） | macOS 13+，universal（x86_64 + arm64） | 🟡（其余端 ⛔） |
| GPU 加速 / 0 延迟预览 | Core Image + 单遍预览管线 + 检测缓存 | 🟡（本轮 P4-2 再降解码成本） |
| 撤销/重做 + 历史面板 | `UndoHistory`（命令栈） | ✅ |
| 参考视图 + 图钉 | `ReferencePinStorage` + `ComparisonMode` | ✅ |
| 快捷键体系 / 全局搜索 / 自定义工具栏 | 少量快捷键；无搜索/自定义工具栏 | 🟡 |
| 长按滑杆临时对比（10.1） | 有前后对比，无「长按单滑杆临时隐藏」 | 🟡 |
| Agent / 对话式修图 / 工作流（PixCake 近两年主线） | ⛔ 不追（与离线定位冲突） | ⛔ |

### 2.8 PixCake 近两年主线（判断依据）

按官方 9.2 / 10.1 更新日志（B 级）与官网资讯，其增量集中在四条线：

1. **创意 AIGC 工具箱化**（第三方工具包 + 创意点数计费）；
2. **Agent 化**（像素助手：自然语言 + 任务卡片 + 后台生成）；
3. **影楼交付闭环**（抠像模式、排版印刷模板、扫码选片、ERP）；
4. **工作流/协同**（云项目三种原图策略、自动化工作流内测、OpenClaw）。

→ 这四条都不在光屿目标内（§1.1 反面清单）。**唯一值得抄的是它的「交互细节」**：长按小眼睛临时对比、左右联动锁、分组批量联动、网格张数滑杆。这些成本低、感知强，列入 M5。

---

## 3. 缺口清单与优先级

评分：价值（对目标用户）/ 可行性（本地、无生成模型）/ 差异化（是否形成光屿卖点），各 1–5。

| 编号 | 缺口 | 价值 | 可行 | 差异 | 结论 |
|---|---|---|---|---|---|
| P4-2 | 预览解码入口/代理（缩略图分支实测更慢，默认不选） | 3 | 5 | 2 | ✅ **本轮已做**（附证伪结论） |
| P4-4 | 批量固定 4 并发 | 4 | 5 | 2 | ✅ **本轮已做** |
| P4-3 | 共享 CIContext + GPU→CPU 同步治理 | 3 | 4 | 2 | M2（靠 profile 驱动，不猜） |
| P4-5 | release benchmark + CI 记录门槛 | 3 | 4 | 3 | M2 |
| R9-3 | 实拍指标工具化（画廊 + JSON） | 4 | 4 | 4 | M2 |
| G-01 | 色阶 + 可选颜色 + 校准（三原色） | 4 | 5 | 2 | ✅ **本轮已做**（配方 v34） |
| G-02 | 多图色彩统一（参考图 → 批量 WB/亮度） | 4 | 4 | 3 | M3（**引擎首片已完成**） |
| G-03 | 网格视图 + 排序维度 + 色标/旗标 | 4 | 5 | 1 | ✅ 已做（色标/旗标持久化见 ADR-018） |
| G-04 | 回收站（软删除 + 30 天）与项目化 | 3 | 3 | 1 | M4 |
| G-05 | 导出模板保存 + 快速/自定两档 | 3 | 5 | 1 | M4 |
| G-06 | 液化背景线修复（AI 液化背景修复的本地近似） | 3 | 3 | 2 | M4 |
| G-07 | 肤质预设（哑光/缎面/水光）+ 光泽/纹理/清晰 | 4 | 5 | 2 | ✅ **本轮已做**（不改门禁） |
| G-08 | 主题妆容库（组合预设）+ 妆容局部减淡 | 3 | 4 | 2 | M5 |
| G-09 | 左右联动锁 / 分组批量联动 / 长按对比 | 4 | 5 | 1 | M5 |
| G-10 | AI 降噪（CoreML 模型） | 3 | 1 | 2 | 观察（许可与体积） |
| G-11 | 自研 RAW / 生成式 / 云 / 六端 / 排版视频 | 2 | 1 | 1 | ⛔ |

---

## 4. 里程碑（每项都有可核对验收）

### M1 —— 地基提速（本轮）
- **P4-2 预览解码入口**：`PhotoLoader.loadPreview`（代理长边 1500，`PreviewDecodeStrategy` 三档，ICC/方向归一，`previewProxyKey` 记录来源）；RAW 走 `CIRAWFilter.scaleFactor`。
  - 验收：`Scripts/probe_preview_decode.swift` **50/50 PASS** —— 尺寸/方向/ICC/`automatic` 与旧路径逐位等价（Δ≤1e-9）/`.thumbnail` 像素等价（mean Δ≤0.0013）/范围外参数被拒/`load` 不带代理标记。
  - **证伪记录**：缩略图直解在本机（Intel/macOS 13）没有任何夹具更快（12MP 级慢约 2×），因此默认解析为 `.fullDownscale`（ADR-008）。
- **P4-4 批量自适应并发**：`ParallelBatch.adaptiveConcurrency`（像素预算 96MP，按最大张定窗口）+ `PhotoLoader.probePixelCount` + 清单 `concurrency=requested x → effective y`。
  - 验收：`Scripts/probe_batch_concurrency.swift` 全项 PASS；`BatchSummary.effectiveConcurrency` 与清单一致；旧 JSON 缺字段时回退 4。

### M2 —— 可测量（2 周）
- P4-3：共享 `CIContext`（`FacialBoneContourEngine`/`SkyEnhancement`/`BokehDepthEngine`/`PhotoIO.thumbnail`），profile 驱动的同步治理。
- P4-5：release benchmark + CI record-only，稳定 3 次后对「预览 p50 / 24MP 吞吐 / Peak RSS」设宽松阈值。
- R9-3：实拍指标探针（削顶/纹理保留/肤色标准差/光向翻转一致性）+ 画廊 HTML。

### M3 —— 调色与选片补齐（3 周）
- G-01 色阶/可选颜色/校准（**本轮已交付**，配方 v34，见 [g-01-grade-tools.md](g-01-grade-tools.md)）；G-02 多图色彩统一（**本轮已落首片**，见下）；G-03 网格视图/排序/色标旗标（**本轮已交付**）；G-07 肤质预设（**本轮已交付**）。
- **G-02 首片（本轮）**：`MultiPhotoColorUnifier` —— 只做「相对参考照片的中性候选偏差」，输出每张的 EV/色温/色调**增量**（EV ±0.35、色温 ±0.25、色调 ±0.20 上限），中性候选不足时明确跳过并写原因；不改配方结构、不动版本门禁。
  - 验收：`Scripts/probe_color_unification.swift` **7/7 PASS**，实测 EV 极差 0.885→0.185、暖偏 0.131→0.032、绿偏 0.030→0.017；`MultiPhotoColorUnificationTests` 13 项覆盖参考选择/截断/跳过/幂等/JSON 往返。细节见 [g-02-multi-photo-color-unification.md](g-02-multi-photo-color-unification.md)。
  - 未做：UI 面板与批次入口（M3 后续），以及真实客片的视觉标定（换算是工程默认值，需要人眼评审）。
- 验收：每项有数值单测（曲线单调、色阶端点、可选颜色相对/绝对差异方向、统一后跨图 WB 差异下降）+ 旧配方像素不变。

### M4 —— 工作流（3 周）
- G-04 回收站与轻项目化；G-05 导出模板；G-06 液化背景线修复。
- 验收：软删除可恢复、原图只读；模板 JSON 可重放；背景线偏移有阈值指标。

### M5 —— 交互感知（1–2 周）
- G-08 妆容组合预设 + 减淡；G-09 联动锁/分组联动/长按临时对比。
- 验收：UI 冒烟脚本扩 3 条路径；参数可复现（配方 JSON 往返）。

### M6 —— 发布（持续）
- universal 打包 + `verify_app.py` + 公证（可选）；release notes 与 `docs/DECISIONS.md` 同步。

---

## 5. 本轮已落地（可复现）

| 文件 | 改动 |
|---|---|
| `Sources/PhotoCore/PhotoIO.swift` | 新增 `previewProxyMaxDimension/previewProxyRange/previewProxyKey`、`PreviewDecodeStrategy`、`loadPreview(url:maxDimension:strategy:lensCorrection:...)`、`probePixelCount(url:)`、`thumbnailImage(source:maxDimension:)`；抽出共享收尾 `finish(...)`；`decodeRAW(url:properties:maxDimension:)` 支持代理 `scaleFactor` 并在 analysis 记录 `previewProxyScaleFactor` |
| `Sources/PhotoCore/ParallelBatch.swift` | 新增 `defaultPixelBudget`、`minimumWorkerPixels`、`adaptiveConcurrency(pixelCounts:requested:pixelBudget:)`、`concurrencySummary(...)` |
| `Sources/PhotoCore/BatchProcessor.swift` | 批处理启动前探测像素（上限 200 项）→ 自适应窗口；清单 `exportSummary` 记录判定依据；`BatchSummary.effectiveConcurrency` 回填实际值 |
| `Sources/PhotoCore/Models.swift` | `BatchSummary.effectiveConcurrency`（Codable 向后兼容，缺字段回退 4） |
| `Sources/PhotoAtelier/AppModel.swift` | 预览改用 `loadPreview`（缓存键加入代理尺寸），删除「全解码后缩放」路径 |
| `Tests/PhotoCoreTests/PreviewDecodeTests.swift` | 13 项：尺寸/不放大/方向/ICC/默认逐位等价/缩略图等价/范围/多页/标记/探针 |
| `Tests/PhotoCoreTests/AdaptiveBatchConcurrencyTests.swift` | 11 项：策略表/边界/汇总串/清单记录/旧 JSON 兼容 |
| `Scripts/probe_preview_decode.swift` / `probe_batch_concurrency.swift` | 可执行验证探针（无 Xcode 环境下的替代证据链） |

**复现命令**

```bash
# 1) 模块化编译 PhotoCore（本机只有 CommandLineTools 时的替代构建）
SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX13.3.sdk
clang -c Sources/CLensfunBridge/CLensfunBridge.c -I Sources/CLensfunBridge/include \
  -I .dependencies/lensfun/include -isysroot $SDK -target x86_64-apple-macos13.0 \
  -o /tmp/pa_build/CLensfunBridge.o
swiftc -sdk $SDK -target x86_64-apple-macos13.0 -I /tmp/pa_tc -I .dependencies/lensfun/include \
  -emit-library -emit-module -module-name PhotoCore -emit-module-path /tmp/pa_build/PhotoCore.swiftmodule \
  -o /tmp/pa_build/libPhotoCore.dylib /tmp/pa_build/CLensfunBridge.o \
  .dependencies/lensfun/lib/liblensfun.0.3.4.dylib \
  -Xlinker -rpath -Xlinker "$PWD/.dependencies/lensfun/lib" Sources/PhotoCore/*.swift

# 2) 探针
swiftc -I /tmp/pa_build -L /tmp/pa_build -lPhotoCore Scripts/probe_preview_decode.swift \
  -o /tmp/probe_preview_decode -Xlinker -rpath -Xlinker "$PWD/.dependencies/lensfun/lib"
/tmp/probe_preview_decode artifacts/p4-2-verify/preview-decode.json

# 3) 完整环境（有 Xcode 时才是权威门禁）
swift build -j 2 && swift test -j 2
```

---

## 6. 验证纪律（本机无 Xcode 的诚实替代）

1. **能跑才算数**：本机只有 CommandLineTools（`xcrun --show-sdk-platform-path` 失败，SwiftPM 不可用、无 XCTest），因此：
   - `swiftc -typecheck` 全模块通过 = 类型层证据；
   - `Scripts/probe_*.swift` 真实执行 + JSON = 行为层证据；
   - `swift test` 的 817+ 项必须由 CI/完整 Xcode 执行，**本机不宣称通过**。
2. **探针也是代码**：探针要断言（PASS/FAIL）与退出码，不是打印日志让人肉眼判断。
3. **性能结论分机器记账**：本机 Intel 与 CI Apple Silicon 分开记录，只看相对变化，不拿单次数字当承诺。
4. **不为了让测试变绿而放宽断言**（AGENTS.md 红线）。

---

## 7. 风险与开放问题

| 风险 | 影响 | 缓解 |
|---|---|---|
| 缩略图解码的 resampling 与全解码不同 | 预览与导出细节略有差异 | 只影响预览；探针记录 mean/peak Δ；导出走 `load` |
| HEIC/多图容器缩略图策略差异 | 某些格式回退到全解码 | `loadPreview` 保留 `fullDownscale` 回退路径并在标记里记录 `decode` |
| 像素预算按「最大张」定窗口 | 混合批次可能比理论更保守 | 保守是刻意的（防 OOM）；汇总串写清依据，后续可改分位数策略 |
| 探针依赖本机 ImageIO 行为 | probe 结果与环境相关 | 探针输出含环境信息与 fixture 尺寸，可对比 |
| 待拍板 | ①是否接受「预览代理」作为默认（不提供关闭开关）；②M3 是否先做色阶/可选颜色还是多图统一；③AI 降噪是否引入 CoreML 模型（体积/许可） | 影响 M2–M3 排期 |

---

*本文为「目标 + 对照 + 排期 + 本轮证据」的单一入口；实现细节以代码与 `docs/DECISIONS.md` 为准，像素蛋糕侧事实以官方 10.1 文档为准并按 A/B/C/D 标注，未做客户端实测。*
