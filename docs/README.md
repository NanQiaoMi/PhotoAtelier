# PhotoAtelier 文档索引（`docs/`）

> 本索引梳理 `docs/` 目录下的全部文档，明确区分**当前有效的架构决策、交接与核心规范**和**已完成的历史批次计划/交付说明（P0–P3）及早期算法快照**，避免新会话误将历史阶段计划当作待办需求。  
> 仓库全局入口与常用命令请优先查阅根目录 [`AGENTS.md`](../AGENTS.md) 与 [`README.md`](../README.md)。

---

## 1. 当前有效：架构决策、交接与核心规范

| 文档 | 说明 |
| --- | --- |
| [`DECISIONS.md`](DECISIONS.md) | 关键架构与工程决策记录（ADR） |
| [`development-handover.md`](development-handover.md) | 光屿 · Photo Atelier 开发交接文档（含最新批次与验证边界） |
| [`aesthetic-review-system.md`](aesthetic-review-system.md) | 真实照片审美验收体系规范（v1.0） |
| [`validation.md`](validation.md) | 本机实现与验证记录（macOS / Swift / Xcode 环境与范围） |
| [`lensfun-api.md`](lensfun-api.md) | Lensfun 0.3.4 C API 核查与接入合同 |
| [`lensfun-build.md`](lensfun-build.md) | Lensfun 本机依赖准备与离线 XML 数据库说明 |
| [`raw-engine-evaluation.md`](raw-engine-evaluation.md) | RAW 引擎评估：LibRaw 集成可行性评估报告 |
| [`inspector-layout.md`](inspector-layout.md) | 右侧检查器与 LUT 风格架布局优化设计 |
| [`native-inspection.md`](native-inspection.md) | 原尺寸局部检查设计与验收 |

---

## 2. 调研基线与差距分析（`docs/research/` 及专项分析）

| 文档 | 说明 |
| --- | --- |
| [`research/pixelcake-matrix.md`](research/pixelcake-matrix.md) | 像素蛋糕（PixelCake）能力矩阵竞品调研 |
| [`research/project-capabilities.md`](research/project-capabilities.md) | 光屿 PhotoAtelier 能力盘点（源码证据版） |
| [`pixelcake-gap-analysis.md`](pixelcake-gap-analysis.md) | 像素蛋糕差距分析与补齐路线 |
| [`p2-face-naturalness-gap-analysis.md`](p2-face-naturalness-gap-analysis.md) | P2 人像自然度差距分析与实拍复盘 |
| [`opensource-research.md`](opensource-research.md) | 开源色彩与 RAW 组件调研（技术选型资料） |

---

## 3. 历史演进：早期渲染管线与算法阶段快照

以下文档保留了早期算法迭代（配方 v1–v7 阶段）的验证快照，部分能力已被后续版本演进覆盖，仅作历史溯源：

| 文档 | 主题 |
| --- | --- |
| [`scene-adaptive.md`](scene-adaptive.md) | 按照片证据与用户意图处理（`f2d7cb0` 历史快照） |
| [`targeted-tones.md`](targeted-tones.md) | 亮度分区、可编辑局部建议与实拍复测 |
| [`local-guidance.md`](local-guidance.md) | 局部曝光建议：真实选区与通道余量 |
| [`masks.md`](masks.md) | 局部蒙版与整体协调（版本 2 快照） |
| [`color-harmony.md`](color-harmony.md) | 整体／局部颜色协调与 LUT 兼容 |
| [`automatic-safety.md`](automatic-safety.md) | 自动基础调整的保守约束与验证 |
| [`portrait-aware-refinement.md`](portrait-aware-refinement.md) | 人像局部采样与精修入口 |
| [`portrait-refinement.md`](portrait-refinement.md) | 人像、背景与局部纹理精修（v6 历史验收） |
| [`adaptive-detail.md`](adaptive-detail.md) | 逐图、逐选区的细节处理（v7） |
| [`adaptive-film-luts.md`](adaptive-film-luts.md) | 胶片风格与逐图 LUT 适配 |
| [`style-effects.md`](style-effects.md) | 风格库、质感滤镜与交互增量 |

---

## 4. 历史归档：P0–P3 批次实施计划与交付说明

以下各批次计划与 Release Notes 均已对应交付并沉淀至代码与测试中，作为历史迭代记录归档：

### P0 批次
- [`p0-implementation-plan.md`](p0-implementation-plan.md) / [`p0-release-notes.md`](p0-release-notes.md) — 导入 / 撤销 / 人像 / 追色 / 导出 / 质量工具

### P1 批次（P1 ~ P1-I）
- **P1**：[`p1-implementation-plan.md`](p1-implementation-plan.md) / [`p1-release-notes.md`](p1-release-notes.md)
- **P1-B**：[`p1b-implementation-plan.md`](p1b-implementation-plan.md) / [`p1b-release-notes.md`](p1b-release-notes.md)
- **P1-C**：[`p1c-implementation-plan.md`](p1c-implementation-plan.md) / [`p1c-release-notes.md`](p1c-release-notes.md)
- **P1-D**：[`p1d-implementation-plan.md`](p1d-implementation-plan.md) / [`p1d-release-notes.md`](p1d-release-notes.md)
- **P1-E**：[`p1e-implementation-plan.md`](p1e-implementation-plan.md) / [`p1e-release-notes.md`](p1e-release-notes.md)
- **P1-F**：[`p1f-implementation-plan.md`](p1f-implementation-plan.md) / [`p1f-release-notes.md`](p1f-release-notes.md)
- **P1-G**：[`p1g-implementation-plan.md`](p1g-implementation-plan.md) / [`p1g-release-notes.md`](p1g-release-notes.md)
- **P1-H**：[`p1h-implementation-plan.md`](p1h-implementation-plan.md) / [`p1h-release-notes.md`](p1h-release-notes.md)
- **P1-I**：[`p1i-implementation-plan.md`](p1i-implementation-plan.md) / [`p1i-release-notes.md`](p1i-release-notes.md)

### P2 批次（P2-A ~ P2-Z）
- **P2-A**：[`p2a-implementation-plan.md`](p2a-implementation-plan.md) / [`p2a-release-notes.md`](p2a-release-notes.md)
- **P2-B**：[`p2b-implementation-plan.md`](p2b-implementation-plan.md) / [`p2b-release-notes.md`](p2b-release-notes.md)
- **P2-C**：[`p2c-implementation-plan.md`](p2c-implementation-plan.md) / [`p2c-release-notes.md`](p2c-release-notes.md)
- **P2-D**：[`p2d-implementation-plan.md`](p2d-implementation-plan.md) / [`p2d-release-notes.md`](p2d-release-notes.md)
- **P2-E**：[`p2e-implementation-plan.md`](p2e-implementation-plan.md) / [`p2e-release-notes.md`](p2e-release-notes.md)
- **P2-F**：[`p2f-implementation-plan.md`](p2f-implementation-plan.md) / [`p2f-release-notes.md`](p2f-release-notes.md)
- **P2-G**：[`p2g-implementation-plan.md`](p2g-implementation-plan.md) / [`p2g-release-notes.md`](p2g-release-notes.md)
- **P2-H**：[`p2h-implementation-plan.md`](p2h-implementation-plan.md) / [`p2h-release-notes.md`](p2h-release-notes.md)
- **P2-I**：[`p2i-implementation-plan.md`](p2i-implementation-plan.md) / [`p2i-release-notes.md`](p2i-release-notes.md)
- **P2-J**：[`p2j-implementation-plan.md`](p2j-implementation-plan.md) / [`p2j-release-notes.md`](p2j-release-notes.md)
- **P2-K**：[`p2k-implementation-plan.md`](p2k-implementation-plan.md) / [`p2k-release-notes.md`](p2k-release-notes.md)
- **P2-L**：[`p2l-implementation-plan.md`](p2l-implementation-plan.md) / [`p2l-release-notes.md`](p2l-release-notes.md)
- **P2-M**：[`p2m-implementation-plan.md`](p2m-implementation-plan.md) / [`p2m-release-notes.md`](p2m-release-notes.md)
- **P2-N**：[`p2n-implementation-plan.md`](p2n-implementation-plan.md) / [`p2n-release-notes.md`](p2n-release-notes.md)
- **P2-O**：[`p2o-implementation-plan.md`](p2o-implementation-plan.md) / [`p2o-release-notes.md`](p2o-release-notes.md)
- **P2-P**：[`p2p-implementation-plan.md`](p2p-implementation-plan.md) / [`p2p-release-notes.md`](p2p-release-notes.md)
- **P2-Q**：[`p2q-implementation-plan.md`](p2q-implementation-plan.md) / [`p2q-release-notes.md`](p2q-release-notes.md)
- **P2-R**：[`p2r-implementation-plan.md`](p2r-implementation-plan.md) / [`p2r-release-notes.md`](p2r-release-notes.md)
- **P2-S**：[`p2s-implementation-plan.md`](p2s-implementation-plan.md) / [`p2s-release-notes.md`](p2s-release-notes.md)
- **P2-T**：[`p2t-implementation-plan.md`](p2t-implementation-plan.md) / [`p2t-release-notes.md`](p2t-release-notes.md)
- **P2-U**：[`p2u-implementation-plan.md`](p2u-implementation-plan.md) / [`p2u-release-notes.md`](p2u-release-notes.md)
- **P2-V**：[`p2v-implementation-plan.md`](p2v-implementation-plan.md) / [`p2v-release-notes.md`](p2v-release-notes.md)
- **P2-W**：[`p2w-implementation-plan.md`](p2w-implementation-plan.md) / [`p2w-release-notes.md`](p2w-release-notes.md)
- **P2-X**：[`p2x-implementation-plan.md`](p2x-implementation-plan.md) / [`p2x-release-notes.md`](p2x-release-notes.md)
- **P2-Y**：[`p2y-implementation-plan.md`](p2y-implementation-plan.md) / [`p2y-release-notes.md`](p2y-release-notes.md)
- **P2-Z**：[`p2z-implementation-plan.md`](p2z-implementation-plan.md) / [`p2z-release-notes.md`](p2z-release-notes.md)

### P3 批次
- [`p3-release-notes.md`](p3-release-notes.md) — P3-A/B/C + 风格扩展批次交付说明
- [`p3d-implementation-plan.md`](p3d-implementation-plan.md) — P3-D: P2 全模块真实照片审美回归计划
- [`p3e-real-photo-optimization-plan.md`](p3e-real-photo-optimization-plan.md) — P3-E: 真实照片处理质量优化计划
- [`p3e-summary-report.md`](p3e-summary-report.md) — P3-E 总结报告（13 张真实样片）
