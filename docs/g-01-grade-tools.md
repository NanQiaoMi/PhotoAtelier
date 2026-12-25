# G-01 色阶 / 可选颜色 / 校准（三原色）

## 1. 范围

本阶段新增配方 v34 能力：

- 色阶 Levels：主通道与 R/G/B 单通道黑场、白场、gamma。
- 可选颜色 Selective Color：红/黄/绿/青/蓝/洋红/白/中性/黑九色带，每带独立
  青/洋红/黄/黑相对调整。
- 校准 Calibration：红/绿/蓝三原色色相与饱和度。

实现文件：

- `Sources/PhotoCore/GradeTools.swift`：模型、纯函数与 CIKernel。
- `Sources/PhotoCore/Models.swift`：`AdjustmentSettings.gradeTools` 与 v34 门禁。
- `Sources/PhotoCore/PhotoEngine.swift`：参数校验、管线与报告。
- `Sources/PhotoAtelier/GradeToolsSupport.swift`：`AppModel` 编辑入口。
- `Sources/PhotoAtelier/ColorToolsPanel.swift`：三段 UI。
- `Tests/PhotoCoreTests/GradeToolsTests.swift`：算法与兼容性测试。

## 2. 数据模型

```swift
LevelsCurveSettings {
    blackPoint: 0...0.25 = 0
    whitePoint: 0.75...1 = 1
    gamma: 0.2...5 = 1
}

LevelsSettings { rgb, red, green, blue }

SelectiveColorAdjustment { cyan, magenta, yellow, black } // 各 -1...1
SelectiveColorSettings   { 九个色带 }

CalibrationPrimaryAdjustment { hue, saturation } // 各 -1...1
CalibrationSettings { red, green, blue }

GradeToolsSettings {
    levels?
    selectiveColor?
    calibration?
}
```

`GradeToolsSettings.isNeutral` 在三个字段缺失或全部中性时为 true；
`requiresVersion34` 即 `!isNeutral`。每个子设置均提供 `validate()`，拒绝
NaN、无穷值、越界值、黑场不小于白场等非法输入。

## 3. 管线与兼容性

管线顺序：

```text
basic tone
→ colorTools (curves / HSL / grading)
→ levels
→ selective color
→ calibration
→ lens effects
→ repair brush
→ portrait ...
```

兼容规则：

- `AdjustmentSettings.gradeTools` 为可选字段，旧 v1–v33 JSON 缺失时解码为
  `nil`。
- 非中性 `gradeTools` 在 `Recipe.validateVersion()` 中要求 `version >= 34`；
  `automatic.baseline` 与 `automatic.referenceSettings` 同样检查。
- `PhotoEngine.requiredRecipeVersion` 在任一作用域存在非中性 grade tools 时
  返回 34。
- 中性或缺失的 grade tools 不进入管线；聚合引擎直接返回输入 `CIImage`
  对象，保证旧像素路径逐位不变。
- 报告沿用 `ColorToolsReport.stages`，按顺序追加 `levels`、
  `selectiveColor`、`calibration`，不新增必填 JSON 字段，因此旧报告仍可解码。

## 4. 公式

### 4.1 色阶

色阶在显示编码 sRGB 上工作。主通道先应用，再依次应用 R/G/B：

\[
n = \operatorname{clamp}\left(\frac{x - black}{white - black}, 0, 1\right)
\]

\[
out = n^{1/gamma}
\]

`blackPoint` 及以下钳制为 0，`whitePoint` 及以上钳制为 1；固定 gamma 时
函数严格单调递增。之后解码回扩展线性 sRGB。GPU 内核与
`LevelsEngine.evaluate` 使用相同顺序和公式。

### 4.2 可选颜色

像素先在线性工作空间转换到 OKLab，再计算九个色带权重：

- 六个彩色带以 sRGB 原色/间色在 OKLab 中的实测色相角为中心：
  红 29.23°、黄 109.77°、绿 142.50°、青 194.77°、蓝 264.05°、
  洋红 328.36°。每个色带使用 ±60° 余弦窗，再乘彩度门控并在彩色带之间
  归一化。
- 彩度门控从 OKLab chroma 0.015 开始，到 0.06 完全打开；低彩度像素不受
  彩色带影响。
- 白/中性/黑使用 OKLab 明度三段权重，并乘低彩度门控。因此中性像素只会
  响应这三个中性色带，不会被红/绿/蓝等彩色带误伤。

应用方式为相对 CMYK：

1. 从显示编码 sRGB 推导当前 `C/M/Y/K`。
2. 将每个色带的调整量乘权重后累加：`C' = C + Σ(w × ΔC)`，其余通道同理。
3. 四个通道钳制到 `0...1`，由 `R=(1-C)(1-K)` 等公式转回 sRGB，再解码到线性。

彩色带权重允许相邻色相平滑重叠；中性带与彩色带由彩度门控分隔。

### 4.3 校准

对每个像素：

\[
influence = \frac{\max(rgb, 0)}{\sum \max(rgb, 0)}
\]

\[
hueShift = influence_r h_r + influence_g h_g + influence_b h_b
\]

\[
saturationScale = \max(0, 1 + influence_r s_r + influence_g s_g + influence_b s_b)
\]

色相调整满量程为 ±30°，在 OKLab 色相角上旋转；彩度按
`saturationScale` 缩放并限制到 0.45。色相正方向为红→黄、绿→青、
蓝→洋红。中性灰彩度为 0，因此色相与饱和度调整不会改变中性像素。

该实现是“按 RGB 原色贡献加权的 OKLab 校准”，不是完整的 3×3 相机原色
矩阵标定；对真实照片的结果需要后续视觉验收。

## 5. UI

`ColorToolsPanel` 新增：

- 色阶：主通道/R/G/B Picker，黑场、白场、gamma 三个滑杆，本通道归零。
- 可选颜色：九色带选择网格，青/洋红/黄/黑滑杆，本带归零。
- 校准：红/绿/蓝 Picker，色相/饱和度滑杆，本原色归零。

编辑通过 `GradeToolsSupport.swift` 的 `updateGradeTools` /
`resetGradeTools` / 分项重置方法写入 `performUndoableEdit`，同一滑杆拖动
按 key 合并为一次撤销；`batchRunning` 时拒绝修改，按钮同步禁用。若修改后
整体回到中性，`updateGradeTools` 会把 `adjustments.gradeTools` 折叠为
`nil`，避免中性 v34 字段污染旧配方 payload。

批量同步与复制粘贴（`AdjustmentSyncOptions`）把色阶、可选颜色、三原色校准作为
三个独立选项，在除“清空”外的快捷模板中默认勾选。源照片未设置某项时，会清除目标
照片的该项；结果整体中性时折叠为 `nil`。

## 6. 验证

本机（仅有 CommandLineTools）已执行以下静态验证，均为 `exit 0`：

```bash
SDK=$(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX*.sdk | tail -1)
swiftc -typecheck -sdk "$SDK" -target x86_64-apple-macos13.0 \
  -I /tmp/pa_tc -I .dependencies/lensfun/include Sources/PhotoCore/*.swift

swiftc -typecheck -sdk "$SDK" -target x86_64-apple-macos13.0 \
  -I /tmp/pa_build34 -I /tmp/pa_tc -I .dependencies/lensfun/include \
  Sources/PhotoAtelier/*.swift
```

`GradeToolsTests` 覆盖：

- 中性对象恒等与独立子引擎恒等。
- 色阶端点钳制、gamma 单调、主通道优先与非法值。
- 可选颜色单带方向、彩色带隔离、中性保护与越界。
- 校准三原色色相方向、饱和度单调、中性保护与越界。
- JSON 往返、旧配方缺字段解码、v33 拒绝/v34 接受、
  `requiredRecipeVersion == 34`。
- 管线报告 stage 顺序，以及 GPU 管线与纯函数结果一致性。

本机仅有 CommandLineTools 时不执行 `swift test`；最终以远端 macOS CI 的
XCTest 结果为准。
