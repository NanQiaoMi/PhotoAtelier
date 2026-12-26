# P4-5 性能基线：record-only benchmark 与后续门禁

**状态**：第一阶段（record-only）已接入；**尚未**对任何 PR 设时间阈值。

## 1. 目的

把性能从「本机手测」变成可复现、可归档的工程指标，同时避免在噪声未标定前
用假阈值误红。P4-5 分三阶段推进：

| 阶段 | 门禁强度 | 触发方式 | 当前状态 |
| --- | --- | --- | --- |
| 1. record-only | 不阻塞 | 手动 `workflow_dispatch`（PR 触发仅编译/链接校验） | **已接入** |
| 2. warning | 注释告警 | 指定标签的 PR | 未启用 |
| 3. blocking | 阻塞合并 | 指定标签的 PR | 未启用 |

进入阶段 2 的前置条件（来自 `docs/p4-performance-and-feature-plan.md`）：
同一 runner 类别上连续 3 次基线稳定，且噪声预算已记录在本文档。

## 2. 运行方式

```bash
# 本地（默认 release，产物在 artifacts/benchmark/）
make bench

# 显式参数：配置 / JSON 输出 / 工作目录
bash Scripts/run_benchmark.sh release artifacts/benchmark/benchmark.json artifacts/benchmark/work
```

CI：Actions → **Benchmark** → Run workflow，选择 `release`（默认）或 `debug`，
`mode` 选 `full`（默认）或 `build-only`。产物 `benchmark-<run_id>` 保留 30 天。
修改 benchmark 入口文件（workflow 自身、`Scripts/benchmark.swift`、
`Scripts/run_benchmark.sh`、`Makefile`）的 PR 会自动跑一次 **build-only**
（编译并链接 benchmark，不执行管线）；该检查**不是**必需检查，不阻塞合并。

### 2.1 托管 runner 的显存边界

完整管线在 GitHub 托管 `macos-15`（x86_64/Rosetta，Apple Paravirtual GPU）上
会耗尽显存：run `48123424921`（2026-12-08）在 batch export 阶段持续报
`kIOGPUCommandBufferCallbackErrorOutOfMemory`，随后进程
`Segmentation fault: 11`。同一轮里模块解析、`swift build` 与 benchmark 链接均正常。

因此：

- PR 自动检查只做 build-only，验证入口能编译/链接；
- **full** 运行必须手动 dispatch 到显存足够的 Mac（本地或自托管 runner），
  不要把 45MP 全管线当作共享 runner 的稳定性门禁；
- 如果以后要在托管 runner 上跑 full，需要先降低语料上限/并发或改用 CPU
  渲染，并把口径变化单独记录，不能与本文档的基线混用。

`Scripts/run_benchmark.sh` 会：

1. `swift build -c <config> -j 2`；
2. 用 SwiftPM 产物对象编译 `Scripts/benchmark.swift`；
3. 运行 benchmark 并写出 JSON（`BENCHMARK_BUILD_ONLY=1` 时在编译/链接后停止）。

benchmark 自身会对内部一致性（导出文件数、配方往返、像素等价等）返回
`PASS`/`FAIL`；**它不会因耗时超过某个值而失败**。

## 3. 指标口径

关注三项，均取自 benchmark JSON：

- **预览 p50**：`previewSession` 中 24MP/45MP 代理烘焙 + 首帧 + 步进的耗时分布；
- **24MP 批量吞吐**：`parallelBatch` / 批量导出阶段的 succeeded 与耗时；
- **Peak RSS**：进程级峰值（包含合成语料生成，见脚本头部边界说明）。

**边界**（不要过度解读）：

- 语料是脚本生成的合成图，不是真实客片；数值是管线成本，不是审美验收。
- 本机（Intel + CommandLineTools debug）与 CI（Apple Silicon + release）不可直接比较，
  基线必须按「机器类别 + 配置」分别记录。
- `previewSession` 不含 SwiftUI/AppKit 绘制与 UI 线程成本。

## 4. 基线记录

每次手动运行后，把以下字段追加到本节（JSON 同时作为 artifact 归档）：

| 日期 | 机器/配置 | 预览 p50 (ms) | 24MP 批量 (ms) | Peak RSS (MB) | run_id |
| --- | --- | --- | --- | --- | --- |
| 待首次手动 full 运行后填写 | 内存足够的 Mac / release | — | — | — | — |

在拿到至少一次手动 full + release 运行前，本文档不写任何具体数字，也不宣称性能达标。
托管 `macos-15` 的 full 运行会因显存不足失败，见 2.1。

## 5. 与其它 P4 项的关系

- P4-0 提供 `ProcessingProfile` 与 benchmark schema v6；
- P4-2/P4-3/P4-4 分别改变预览解码、`CIContext` 复用与批量并发；
- P4-5 只负责「把上述变化放进可重复的度量与归档流程」，不改任何像素路径。

新增性能相关改动时，请在 PR 描述里附一次 `make bench` 的 JSON 摘要或 CI artifact 链接。
