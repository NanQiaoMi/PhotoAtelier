import PhotoCore
import SwiftUI

/// Right-inspector “调色” tab for the P1 color tools.
///
/// The copy is deliberately explicit: curves/HSL/grading/lens effects are
/// heuristic color tools, not a commercial-grade color science suite. Curves are
/// applied in display-encoded sRGB; HSL and grading work in OKLab; the vignette
/// and chromatic aberration are display-scale approximations. Synthetic tests
/// only prove algorithmic contracts, not real-photo aesthetic quality.
///
/// Every edit goes through `AppModel.updateColorTools`/`updateLensEffects`, which
/// store the value in `AdjustmentSettings`; the existing
/// `onChange(adjustments) → requestPreview()` token mechanism therefore refreshes
/// the preview without blocking the main thread, and undo/redo keeps working.
struct ColorToolsPanel: View {
    @ObservedObject var model: AppModel

    @State private var curveChannel: CurveChannel = .luminance
    @State private var selectedCurvePoint: Int?
    @State private var hslBand: HSLBand = .red
    @State private var gradingZone = GradingZone.shadows
    @State private var levelsChannel: LevelsChannel = .master
    @State private var selectiveBand: SelectiveColorBand = .red
    @State private var calibrationPrimary: CalibrationPrimary = .red

    private enum CurveChannel: String, CaseIterable, Identifiable {
        case luminance, red, green, blue
        var id: String { rawValue }
        var title: String {
            switch self {
            case .luminance: return "亮度"
            case .red: return "红"
            case .green: return "绿"
            case .blue: return "蓝"
            }
        }
    }

    private var colorTools: ColorToolsSettings { model.adjustments.colorTools ?? ColorToolsSettings() }
    private var gradeTools: GradeToolsSettings { model.adjustments.gradeTools ?? GradeToolsSettings() }
    private var lensEffects: LensEffectsSettings { model.adjustments.lensEffects ?? LensEffectsSettings() }
    private var isActive: Bool { model.hasActiveColorTools || model.hasActiveGradeTools }
    private var activeRecipeLabel: String { model.hasActiveGradeTools ? "v34" : "v11" }

    var body: some View {
        if AtelierTheme.isWorkspace { workspaceBody } else { classicBody }
    }

    private var workspaceBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelSection("曲线", isModified: colorTools.curves != nil && colorTools.curves != ColorCurveSettings(),
                         reset: { model.updateColorTools { $0.curves = nil } }) { curveSection }
            PanelSection("分色调整", isModified: HSLBand.allCases.contains { !hslAdjustment($0).isNeutral },
                         reset: { model.updateColorTools { $0.hsl = nil } }) { hslSection }
            PanelSection("颜色分级", isModified: colorTools.grading != nil && colorTools.grading != ColorGradingSettings(),
                         reset: { model.updateColorTools { $0.grading = nil } }) { wheelsSection }
            PanelSection("色阶", isModified: LevelsChannel.allCases.contains { !levelsCurve($0).isNeutral },
                         reset: { model.updateGradeTools("gradeTools.levels") { $0.levels = nil } }) { levelsSection }
            PanelSection("可选颜色", isModified: SelectiveColorBand.allCases.contains { !selectiveAdjustment($0).isNeutral },
                         reset: { model.updateGradeTools("gradeTools.selectiveColor") { $0.selectiveColor = nil } }) {
                selectiveColorSection
            }
            PanelSection("三原色校准", isModified: CalibrationPrimary.allCases.contains { !calibrationAdjustment($0).isNeutral },
                         reset: { model.updateGradeTools("gradeTools.calibration") { $0.calibration = nil } }) {
                calibrationSection
            }
            PanelSection("暗角与色差", isModified: lensEffects != LensEffectsSettings(),
                         reset: { model.adjustments.lensEffects = nil }) { lensSection }
        }
        .onChange(of: curveChannel) { _ in selectedCurvePoint = nil }
    }

    private enum GradingZone: String, CaseIterable, Identifiable {
        case shadows, midtones, highlights, global
        var id: String { rawValue }
        var title: String {
            switch self {
            case .shadows: return "阴影"
            case .midtones: return "中间调"
            case .highlights: return "高光"
            case .global: return "全局"
            }
        }
        var path: WritableKeyPath<ColorGradingSettings, ColorGradingWheel> {
            switch self {
            case .shadows: return \.shadows
            case .midtones: return \.midtones
            case .highlights: return \.highlights
            case .global: return \.global
            }
        }
    }

    /// Wheels set hue and saturation together; the sliders below refine the chosen one.
    private var wheelsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ForEach(GradingZone.allCases) { zone in
                    VStack(spacing: 6) {
                        ColorWheel(hue: gradingBinding(zone.path, \.hueDegrees),
                                   saturation: gradingBinding(zone.path, \.saturation),
                                   onStart: { gradingZone = zone })
                        Text(zone.title).font(.atelier(.caption))
                            .foregroundColor(gradingZone == zone ? AtelierPalette.ink : AtelierPalette.muted)
                    }
                    .frame(maxWidth: .infinity).contentShape(Rectangle())
                    .onTapGesture { gradingZone = zone }
                }
            }.padding(.bottom, 4)
            AdjustmentSlider(title: "色相", value: gradingBinding(gradingZone.path, \.hueDegrees), range: 0...360, suffix: "°")
            AdjustmentSlider(title: "饱和度", value: gradingBinding(gradingZone.path, \.saturation), range: 0...1, percent: true)
            AdjustmentSlider(title: "亮度", value: gradingBinding(gradingZone.path, \.luminance), range: -1...1, percent: true)
            AdjustmentSlider(title: "平衡", value: Binding(
                get: { colorTools.grading?.balance ?? 0 },
                set: { value in
                    model.updateColorTools { tools in
                        var grading = tools.grading ?? ColorGradingSettings()
                        grading.balance = value
                        tools.grading = grading
                    }
                }), range: -1...1, percent: true)
        }
    }

    private var classicBody: some View {
        VStack(alignment: .leading, spacing: AtelierTheme.spacing(0)) {
            PanelTitle {
                Label("调色工具 · 色阶 / 可选颜色 / 校准", systemImage: "slider.horizontal.3")
                    .font(.atelier(.body, weight: .medium))
                    .foregroundColor(AtelierPalette.ink)
                    .classicPadding(.bottom, 10)
            }
            Text("曲线 / HSL 8 色相带 / 三色轮颜色分级 / 色阶 / 可选颜色 / 三原色校准 / 镜头暗角与横向色差。色阶在显示编码 sRGB 上应用，其余色彩工具在 OKLab 上工作；暗角与色差是显示尺度近似。这是启发式调色工具，不是商业级色彩科学；合成测试只验证算法契约，未做真实照片审美验收。")
                .hintText(4)
                .classicPadding(.bottom, 12)
            HStack(spacing: 8) {
                Circle()
                    .fill(isActive ? AtelierPalette.accent : AtelierPalette.muted.opacity(0.4))
                    .frame(width: 6, height: 6)
                Text(isActive ? "调色工具已生效（\(activeRecipeLabel) 配方）" : "全部中性：不改像素，旧配方路径")
                    .font(.atelier(.caption)).foregroundColor(AtelierPalette.muted)
                Spacer(minLength: 0)
                Button("归零") { model.resetAllColorTools() }
                    .font(.atelier(.label)).buttonStyle(.plain)
                    .foregroundColor(isActive ? AtelierPalette.link : AtelierPalette.muted)
                    .disabled(model.batchRunning || !isActive)
            }.classicPadding(.bottom, 14)

            VStack(alignment: .leading, spacing: AtelierTheme.spacing(0)) {
                curveSection
                PanelSeparator()
                hslSection
                PanelSeparator()
                gradingSection
                PanelSeparator()
                Group {
                    levelsSection
                    PanelSeparator()
                    selectiveColorSection
                    PanelSeparator()
                    calibrationSection
                    PanelSeparator()
                }
                lensSection
                PanelSeparator()
                Text("限制：曲线 2–16 个控制点、PCHIP 单调插值无过冲；HSL 8 带为均匀 OKLab 色相分区（±45° 余弦窗），低彩度像素受中性保护；分级按 OKLab 亮度分区并夹取色度/亮度偏移。色阶先主通道后 R/G/B，端点在显示 sRGB 上钳制；可选颜色用 OKLab 色相/彩度/明度权重做相对 CMYK 偏移；校准按线性 RGB 三原色影响力旋转色相并缩放彩度。暗角/色差为显示近似且有幅度上限。用工具栏「前后对比」查看差异。")
                    .hintText(4)
            }
        }
        .onChange(of: curveChannel) { _ in selectedCurvePoint = nil }
    }

    // MARK: - Curves

    private var curveSection: some View {
        VStack(alignment: .leading, spacing: AtelierTheme.spacing(0)) {
            PanelHeading(title: "曲线", icon: "chart.xyaxis.line")
            Text("选中通道后拖动控制点调整；点击曲线空白处添加控制点，2–16 个点，X 轴严格递增。亮度曲线在 RGB 通道曲线之后按 Rec.709 亮度缩放。")
                .hintText()
                .classicPadding(.bottom, 8)
            PanelPicker("曲线通道", selection: $curveChannel,
                        options: CurveChannel.allCases.map { ($0, $0.title) }, isSegmented: true).pickerStyle(.segmented).labelsHidden().classicPadding(.bottom, 8)
            CurveGraph(points: displayedCurvePoints,
                       lut: displayedCurveLUT,
                       selectedIndex: $selectedCurvePoint,
                       onMove: moveCurvePoint,
                       onAdd: addCurvePoint)
            HStack(spacing: 8) {
                Button("线性") { setCurvePoints(nil) }
                Button("柔和对比") {
                    setCurvePoints([CurveControlPoint(x: 0, y: 0),
                                    CurveControlPoint(x: 0.25, y: 0.22),
                                    CurveControlPoint(x: 0.5, y: 0.5),
                                    CurveControlPoint(x: 0.75, y: 0.78),
                                    CurveControlPoint(x: 1, y: 1)])
                }
                Button("S 曲线") {
                    setCurvePoints([CurveControlPoint(x: 0, y: 0),
                                    CurveControlPoint(x: 0.25, y: 0.18),
                                    CurveControlPoint(x: 0.75, y: 0.82),
                                    CurveControlPoint(x: 1, y: 1)])
                }
                Spacer(minLength: 0)
                Button("删除点") { deleteSelectedCurvePoint() }
                    .disabled(selectedCurvePoint == nil || displayedCurvePoints.count <= 2)
            }.font(.atelier(.caption)).buttonStyle(.plain).padding(.top, AtelierTheme.isWorkspace ? 6 : 0)
                .foregroundColor(AtelierPalette.link)
                .classicPadding(.top, 8)
        }
    }

    private var identityCurve: [CurveControlPoint] {
        [CurveControlPoint(x: 0, y: 0), CurveControlPoint(x: 1, y: 1)]
    }

    private var displayedCurvePoints: [CurveControlPoint] {
        curvePoints(for: curveChannel) ?? identityCurve
    }

    private var displayedCurveLUT: [Double] {
        (try? ColorCurveEngine.lookupTable(for: curvePoints(for: curveChannel)))
            ?? (0..<ColorCurveEngine.lookupTableSize).map {
                Double($0) / Double(ColorCurveEngine.lookupTableSize - 1)
            }
    }

    private func curvePoints(for channel: CurveChannel) -> [CurveControlPoint]? {
        let curves = colorTools.curves
        switch channel {
        case .luminance: return curves?.luminance
        case .red: return curves?.red
        case .green: return curves?.green
        case .blue: return curves?.blue
        }
    }

    private func setCurvePoints(_ points: [CurveControlPoint]?) {
        let normalized: [CurveControlPoint]? = {
            guard let points, !isIdentityCurve(points) else { return nil }
            return points.sorted { $0.x < $1.x }
        }()
        model.updateColorTools { tools in
            var curves = tools.curves ?? ColorCurveSettings()
            switch curveChannel {
            case .luminance: curves.luminance = normalized
            case .red: curves.red = normalized
            case .green: curves.green = normalized
            case .blue: curves.blue = normalized
            }
            tools.curves = curves
        }
    }

    private func isIdentityCurve(_ points: [CurveControlPoint]) -> Bool {
        points.count == 2
            && abs(points[0].x) < 1e-9 && abs(points[0].y) < 1e-9
            && abs(points[1].x - 1) < 1e-9 && abs(points[1].y - 1) < 1e-9
    }

    private func moveCurvePoint(_ index: Int, _ point: CGPoint) {
        var points = displayedCurvePoints
        guard points.indices.contains(index) else { return }
        let minimumX = index > 0 ? points[index - 1].x + 0.005 : 0
        let maximumX = index < points.count - 1 ? points[index + 1].x - 0.005 : 1
        let x = min(max(Double(point.x), minimumX), max(minimumX, maximumX))
        let y = min(max(Double(point.y), 0), 1)
        points[index] = CurveControlPoint(x: x, y: y)
        setCurvePoints(points)
    }

    private func addCurvePoint(_ point: CGPoint) {
        var points = displayedCurvePoints
        guard points.count < ColorCurveEngine.maximumControlPoints else { return }
        let x = min(max(Double(point.x), 0.001), 0.999)
        let y = min(max(Double(point.y), 0), 1)
        let candidate = CurveControlPoint(x: x, y: y)
        points.append(candidate)
        points.sort { $0.x < $1.x }
        guard let index = points.firstIndex(where: { $0.x == candidate.x && $0.y == candidate.y }) else { return }
        selectedCurvePoint = index
        setCurvePoints(points)
    }

    private func deleteSelectedCurvePoint() {
        guard let index = selectedCurvePoint else { return }
        var points = displayedCurvePoints
        guard points.count > 2, points.indices.contains(index) else { return }
        points.remove(at: index)
        selectedCurvePoint = nil
        setCurvePoints(points)
    }

    // MARK: - HSL

    private var hslSection: some View {
        VStack(alignment: .leading, spacing: AtelierTheme.spacing(0)) {
            PanelHeading(title: "HSL · 8 色相带", icon: "circle.hexagongrid")
            Text("色相带按 OKLab 色相角每 45° 分区（0°=红带中心），带间余弦平滑过渡；低彩度像素受中性保护。")
                .hintText()
                .classicPadding(.bottom, 8)
            HStack(spacing: 4) {
                ForEach(HSLBand.allCases, id: \.self) { band in
                    Button {
                        hslBand = band
                    } label: {
                        VStack(spacing: 3) {
                            Circle()
                                .fill(Color(hue: band.hueCenterDegrees / 360,
                                            saturation: 0.75, brightness: 0.95))
                                .frame(width: 12, height: 12)
                                .overlay {
                                    if !hslAdjustment(band).isNeutral {
                                        Circle().stroke(Color.white.opacity(0.9), lineWidth: 1)
                                    }
                                }
                            Text(bandTitle(band)).font(.atelier(.micro))
                                .foregroundColor(hslBand == band ? .white : AtelierPalette.muted)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(hslBand == band ? AtelierPalette.fill : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: AtelierRadius.small))
                    }.buttonStyle(.plain)
                }
            }.classicPadding(.bottom, 10)
            let adjustment = hslAdjustment(hslBand)
            AdjustmentSlider(title: "色相偏移",
                             value: hslBinding(\.hueShiftDegrees), range: -180...180,
                             suffix: "°")
            AdjustmentSlider(title: "饱和度", value: hslBinding(\.saturation),
                             range: -1...1, percent: true)
            AdjustmentSlider(title: "亮度", value: hslBinding(\.luminance),
                             range: -1...1, percent: true)
            HStack {
                Spacer()
                Button("重置本带") { setHSLBand(HSLBandAdjustment()) }
                    .font(.atelier(.caption)).buttonStyle(.plain)
                    .foregroundColor(adjustment.isNeutral ? AtelierPalette.muted : AtelierPalette.link)
                    .disabled(adjustment.isNeutral)
            }
        }
    }

    private func bandTitle(_ band: HSLBand) -> String {
        switch band {
        case .red: return "红"
        case .orange: return "橙"
        case .yellow: return "黄"
        case .green: return "绿"
        case .cyan: return "青"
        case .blue: return "蓝"
        case .purple: return "紫"
        case .magenta: return "洋红"
        }
    }

    private func hslAdjustment(_ band: HSLBand) -> HSLBandAdjustment {
        colorTools.hsl?[band] ?? HSLBandAdjustment()
    }

    private func setHSLBand(_ adjustment: HSLBandAdjustment) {
        model.updateColorTools { tools in
            var hsl = tools.hsl ?? HSLSettings()
            hsl[hslBand] = adjustment
            tools.hsl = hsl
        }
    }

    private func hslBinding(_ keyPath: WritableKeyPath<HSLBandAdjustment, Double>) -> Binding<Double> {
        Binding(get: { hslAdjustment(hslBand)[keyPath: keyPath] },
                set: { newValue in
                    var adjustment = hslAdjustment(hslBand)
                    adjustment[keyPath: keyPath] = newValue
                    setHSLBand(adjustment)
                })
    }

    // MARK: - Grading

    private var gradingSection: some View {
        VStack(alignment: .leading, spacing: AtelierTheme.spacing(0)) {
            PanelHeading(title: "颜色分级 · 三色轮", icon: "circle.grid.2x2")
            Text("按 OKLab 亮度在阴影/中间调/高光之间平滑分配色轮权重；balance 移动三个亮度枢轴。端点受保护，色度与亮度偏移有限幅。")
                .hintText()
                .classicPadding(.bottom, 10)
            gradingWheel("阴影", keyPath: \.shadows)
            gradingWheel("中间调", keyPath: \.midtones)
            gradingWheel("高光", keyPath: \.highlights)
            gradingWheel("全局", keyPath: \.global)
            AdjustmentSlider(title: "平衡",
                             value: Binding(get: { colorTools.grading?.balance ?? 0 },
                                            set: { value in
                                                model.updateColorTools { tools in
                                                    var grading = tools.grading ?? ColorGradingSettings()
                                                    grading.balance = value
                                                    tools.grading = grading
                                                }
                                            }),
                             range: -1...1, percent: true)
        }
    }

    private func gradingWheel(_ title: String,
                              keyPath: WritableKeyPath<ColorGradingSettings, ColorGradingWheel>) -> some View {
        let wheel = gradingWheelValue(keyPath)
        return VStack(alignment: .leading, spacing: AtelierTheme.spacing(0)) {
            HStack(spacing: 7) {
                Circle()
                    .fill(Color(hue: wheel.hueDegrees / 360,
                                saturation: wheel.saturation, brightness: 0.92))
                    .frame(width: 12, height: 12)
                    .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 0.5))
                Text(title).font(.atelier(.label)).foregroundColor(AtelierPalette.inkSoft)
                Spacer()
                Text(wheel.isNeutral ? "中性" : String(format: "%.0f° · %.0f%%",
                                                       wheel.hueDegrees, wheel.saturation * 100))
                    .font(.atelier(.micro, design: .monospaced))
                    .foregroundColor(AtelierPalette.muted)
            }.classicPadding(.bottom, 4)
            AdjustmentSlider(title: "色相",
                             value: gradingBinding(keyPath, \.hueDegrees), range: 0...360,
                             suffix: "°")
            AdjustmentSlider(title: "饱和度",
                             value: gradingBinding(keyPath, \.saturation), range: 0...1,
                             percent: true)
            AdjustmentSlider(title: "亮度",
                             value: gradingBinding(keyPath, \.luminance), range: -1...1,
                             percent: true)
        }
    }

    private func gradingWheelValue(_ keyPath: WritableKeyPath<ColorGradingSettings, ColorGradingWheel>)
        -> ColorGradingWheel {
        (colorTools.grading ?? ColorGradingSettings())[keyPath: keyPath]
    }

    private func gradingBinding(_ wheelKeyPath: WritableKeyPath<ColorGradingSettings, ColorGradingWheel>,
                                _ valueKeyPath: WritableKeyPath<ColorGradingWheel, Double>) -> Binding<Double> {
        Binding(get: { gradingWheelValue(wheelKeyPath)[keyPath: valueKeyPath] },
                set: { value in
                    model.updateColorTools { tools in
                        var grading = tools.grading ?? ColorGradingSettings()
                        var wheel = grading[keyPath: wheelKeyPath]
                        wheel[keyPath: valueKeyPath] = value
                        grading[keyPath: wheelKeyPath] = wheel
                        tools.grading = grading
                    }
                })
    }

    // MARK: - Levels

    private var levelsSection: some View {
        VStack(alignment: .leading, spacing: AtelierTheme.spacing(0)) {
            PanelHeading(title: "色阶", icon: "slider.vertical.3")
            Text("先在显示编码 sRGB 上应用主通道，再依次应用红/绿/蓝单通道。黑场及以下为 0，白场及以上为 1；gamma 大于 1 提亮中间调，小于 1 压暗中间调。")
                .hintText()
                .classicPadding(.bottom, 8)
            PanelPicker("色阶通道", selection: $levelsChannel,
                        options: LevelsChannel.allCases.map { ($0, $0.title) }, isSegmented: true).pickerStyle(.segmented).labelsHidden().classicPadding(.bottom, 9)

            let curve = levelsCurve(levelsChannel)
            AdjustmentSlider(title: "黑场", value: levelsBinding(\.blackPoint),
                             range: 0...0.25, neutral: 0, percent: true, signed: false)
            AdjustmentSlider(title: "白场", value: levelsBinding(\.whitePoint),
                             range: 0.75...1, neutral: 1, percent: true, signed: false)
            AdjustmentSlider(title: "Gamma", value: levelsBinding(\.gamma),
                             range: 0.2...5, neutral: 1, suffix: "×", signed: false)
            HStack {
                Spacer()
                Button("重置本通道") { model.resetLevelsChannel(levelsChannel) }
                    .font(.atelier(.caption)).buttonStyle(.plain)
                    .foregroundColor(curve.isNeutral ? AtelierPalette.muted : AtelierPalette.link)
                    .disabled(model.batchRunning || curve.isNeutral)
            }
        }
    }

    private func levelsCurve(_ channel: LevelsChannel) -> LevelsCurveSettings {
        (gradeTools.levels ?? LevelsSettings())[channel]
    }

    private func levelsBinding(_ keyPath: WritableKeyPath<LevelsCurveSettings, Double>) -> Binding<Double> {
        Binding(get: { levelsCurve(levelsChannel)[keyPath: keyPath] },
                set: { value in
                    let channel = levelsChannel
                    model.updateGradeTools("gradeTools.levels.\(channel.rawValue)") { tools in
                        var levels = tools.levels ?? LevelsSettings()
                        var curve = levels[channel]
                        curve[keyPath: keyPath] = value
                        levels[channel] = curve
                        tools.levels = levels
                    }
                })
    }

    // MARK: - Selective color

    private var selectiveColorSection: some View {
        VStack(alignment: .leading, spacing: AtelierTheme.spacing(0)) {
            PanelHeading(title: "可选颜色 · 9 色带", icon: "circle.hexagongrid.fill")
            Text("彩色带按 OKLab 色相距离选取，白/中性/黑按明度并只作用于低彩度像素；因此中性像素不会被彩色带误伤。CMYK 为相对调整：负值收回当前油墨，正值继续增加。")
                .hintText()
                .classicPadding(.bottom, 8)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3),
                      spacing: 4) {
                ForEach(SelectiveColorBand.allCases) { band in
                    let adjustment = selectiveAdjustment(band)
                    Button {
                        selectiveBand = band
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(selectiveBandColor(band))
                                .frame(width: 10, height: 10)
                                .overlay(Circle().stroke(Color.white.opacity(0.22), lineWidth: 0.5))
                            Text(band.title).font(.atelier(.caption))
                                .foregroundColor(selectiveBand == band ? .white : AtelierPalette.muted)
                            Spacer(minLength: 0)
                            if !adjustment.isNeutral {
                                Circle().fill(AtelierPalette.accent).frame(width: 4, height: 4)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 6)
                        .background(selectiveBand == band ? AtelierPalette.fill : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: AtelierRadius.small))
                    }.buttonStyle(.plain)
                }
            }.classicPadding(.bottom, 10)

            let adjustment = selectiveAdjustment(selectiveBand)
            AdjustmentSlider(title: "青色", value: selectiveBinding(\.cyan),
                             range: -1...1, neutral: 0, percent: true, signed: false)
            AdjustmentSlider(title: "洋红", value: selectiveBinding(\.magenta),
                             range: -1...1, neutral: 0, percent: true, signed: false)
            AdjustmentSlider(title: "黄色", value: selectiveBinding(\.yellow),
                             range: -1...1, neutral: 0, percent: true, signed: false)
            AdjustmentSlider(title: "黑色", value: selectiveBinding(\.black),
                             range: -1...1, neutral: 0, percent: true, signed: false)
            HStack {
                Spacer()
                Button("重置本带") { model.resetSelectiveColorBand(selectiveBand) }
                    .font(.atelier(.caption)).buttonStyle(.plain)
                    .foregroundColor(adjustment.isNeutral ? AtelierPalette.muted : AtelierPalette.link)
                    .disabled(model.batchRunning || adjustment.isNeutral)
            }
        }
    }

    private func selectiveAdjustment(_ band: SelectiveColorBand) -> SelectiveColorAdjustment {
        (gradeTools.selectiveColor ?? SelectiveColorSettings())[band]
    }

    private func selectiveBinding(
        _ keyPath: WritableKeyPath<SelectiveColorAdjustment, Double>
    ) -> Binding<Double> {
        Binding(get: { selectiveAdjustment(selectiveBand)[keyPath: keyPath] },
                set: { value in
                    let band = selectiveBand
                    model.updateGradeTools("gradeTools.selectiveColor.\(band.rawValue)") { tools in
                        var selective = tools.selectiveColor ?? SelectiveColorSettings()
                        var adjustment = selective[band]
                        adjustment[keyPath: keyPath] = value
                        selective[band] = adjustment
                        tools.selectiveColor = selective
                    }
                })
    }

    private func selectiveBandColor(_ band: SelectiveColorBand) -> Color {
        switch band {
        case .red: return .red
        case .yellow: return .yellow
        case .green: return .green
        case .cyan: return .cyan
        case .blue: return .blue
        case .magenta: return Color(red: 1, green: 0.22, blue: 0.78)
        case .white: return .white
        case .neutral: return Color(white: 0.5)
        case .black: return Color(white: 0.06)
        }
    }

    // MARK: - Calibration

    private var calibrationSection: some View {
        VStack(alignment: .leading, spacing: AtelierTheme.spacing(0)) {
            PanelHeading(title: "校准 · 三原色", icon: "camera.filters")
            Text("按线性 RGB 的正通道占比计算三原色影响力。色相在 OKLab 中旋转，正值方向为红→黄、绿→青、蓝→洋红；饱和度缩放 OKLab 彩度，-100% 可移除该原色贡献。")
                .hintText()
                .classicPadding(.bottom, 8)
            PanelPicker("校准原色", selection: $calibrationPrimary,
                        options: CalibrationPrimary.allCases.map { ($0, $0.title) }, isSegmented: true).pickerStyle(.segmented).labelsHidden().classicPadding(.bottom, 9)

            let adjustment = calibrationAdjustment(calibrationPrimary)
            AdjustmentSlider(title: "色相", value: calibrationBinding(\.hue),
                             range: -1...1, neutral: 0, percent: true, signed: false)
            AdjustmentSlider(title: "饱和度", value: calibrationBinding(\.saturation),
                             range: -1...1, neutral: 0, percent: true, signed: false)
            Text("当前方向：\(calibrationPrimary.positiveHueDescription)")
                .font(.atelier(.micro)).foregroundColor(AtelierPalette.muted)
                .classicPadding(.bottom, 6)
            HStack {
                Spacer()
                Button("重置本原色") { model.resetCalibrationPrimary(calibrationPrimary) }
                    .font(.atelier(.caption)).buttonStyle(.plain)
                    .foregroundColor(adjustment.isNeutral ? AtelierPalette.muted : AtelierPalette.link)
                    .disabled(model.batchRunning || adjustment.isNeutral)
            }
        }
    }

    private func calibrationAdjustment(_ primary: CalibrationPrimary) -> CalibrationPrimaryAdjustment {
        (gradeTools.calibration ?? CalibrationSettings())[primary]
    }

    private func calibrationBinding(
        _ keyPath: WritableKeyPath<CalibrationPrimaryAdjustment, Double>
    ) -> Binding<Double> {
        Binding(get: { calibrationAdjustment(calibrationPrimary)[keyPath: keyPath] },
                set: { value in
                    let primary = calibrationPrimary
                    model.updateGradeTools("gradeTools.calibration.\(primary.rawValue)") { tools in
                        var calibration = tools.calibration ?? CalibrationSettings()
                        var adjustment = calibration[primary]
                        adjustment[keyPath: keyPath] = value
                        calibration[primary] = adjustment
                        tools.calibration = calibration
                    }
                })
    }

    // MARK: - Lens effects

    private var lensSection: some View {
        VStack(alignment: .leading, spacing: AtelierTheme.spacing(0)) {
            PanelHeading(title: "镜头效果 · 暗角 / 色差", icon: "camera.aperture")
            Text("暗角是径向增益（正值压暗角落、负值提亮，中心不变）；横向色差只沿径向移动红/蓝通道，绿通道与几何不变。两者都是显示近似，不是物理镜头标定。")
                .hintText()
                .classicPadding(.bottom, 10)
            AdjustmentSlider(title: "暗角强度", value: lensBinding(\.vignetteAmount),
                             range: -1...1, percent: true)
            AdjustmentSlider(title: "暗角中点", value: lensBinding(\.vignetteMidpoint),
                             range: 0...1, neutral: AtelierTheme.neutral(LensEffectsSettings().vignetteMidpoint), percent: true)
            AdjustmentSlider(title: "暗角羽化", value: lensBinding(\.vignetteFeather),
                             range: 0...1, neutral: AtelierTheme.neutral(LensEffectsSettings().vignetteFeather), percent: true)
            AdjustmentSlider(title: "暗角圆度", value: lensBinding(\.vignetteRoundness),
                             range: 0...1, neutral: AtelierTheme.neutral(LensEffectsSettings().vignetteRoundness), percent: true)
            AdjustmentSlider(title: "红色差", value: lensBinding(\.chromaticAberrationRed),
                             range: -1...1, percent: true)
            AdjustmentSlider(title: "蓝色差", value: lensBinding(\.chromaticAberrationBlue),
                             range: -1...1, percent: true)
        }
    }

    private func lensBinding(_ keyPath: WritableKeyPath<LensEffectsSettings, Double>) -> Binding<Double> {
        Binding(get: { lensEffects[keyPath: keyPath] },
                set: { value in
                    model.updateLensEffects { effects in
                        effects[keyPath: keyPath] = value
                    }
                })
    }

    // MARK: - Shared chrome
}

/// Minimal draggable curve editor: grid, identity diagonal, PCHIP curve and its
/// control points. Dragging a point moves it (X stays strictly increasing);
/// dragging empty space adds a point on release.
private struct CurveGraph: View {
    let points: [CurveControlPoint]
    let lut: [Double]
    @Binding var selectedIndex: Int?
    let onMove: (Int, CGPoint) -> Void
    let onAdd: (CGPoint) -> Void

    @State private var dragIndex: Int?
    @State private var pendingAdd: CGPoint?

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            Canvas { context, canvasSize in
                var grid = Path()
                for fraction in [0.25, 0.5, 0.75] {
                    let x = canvasSize.width * CGFloat(fraction)
                    let y = canvasSize.height * CGFloat(fraction)
                    grid.move(to: CGPoint(x: x, y: 0))
                    grid.addLine(to: CGPoint(x: x, y: canvasSize.height))
                    grid.move(to: CGPoint(x: 0, y: y))
                    grid.addLine(to: CGPoint(x: canvasSize.width, y: y))
                }
                context.stroke(grid, with: .color(.white.opacity(0.06)), lineWidth: 0.6)

                var diagonal = Path()
                diagonal.move(to: CGPoint(x: 0, y: canvasSize.height))
                diagonal.addLine(to: CGPoint(x: canvasSize.width, y: 0))
                context.stroke(diagonal, with: .color(.white.opacity(0.12)),
                               style: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))

                if lut.count >= 2 {
                    var curve = Path()
                    for (index, value) in lut.enumerated() {
                        let x = CGFloat(Double(index) / Double(lut.count - 1)) * canvasSize.width
                        let y = CGFloat(1 - min(max(value, 0), 1)) * canvasSize.height
                        if index == 0 { curve.move(to: CGPoint(x: x, y: y)) }
                        else { curve.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    context.stroke(curve, with: .color(AtelierPalette.accent.opacity(0.9)),
                                   lineWidth: 1.4)
                }

                for (index, point) in points.enumerated() {
                    let center = CGPoint(x: CGFloat(point.x) * canvasSize.width,
                                         y: CGFloat(1 - point.y) * canvasSize.height)
                    let radius: CGFloat = index == selectedIndex ? 4.5 : 3.5
                    let rect = CGRect(x: center.x - radius, y: center.y - radius,
                                      width: radius * 2, height: radius * 2)
                    context.fill(Path(ellipseIn: rect),
                                 with: .color(index == selectedIndex ? .white : AtelierPalette.accent))
                }
            }
            .background(AtelierPalette.well)
            .clipShape(RoundedRectangle(cornerRadius: AtelierRadius.medium))
            .overlay(RoundedRectangle(cornerRadius: AtelierRadius.medium)
                .stroke(AtelierPalette.line, lineWidth: 1))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let normalized = normalizedPoint(value.location, in: size)
                        if let index = dragIndex {
                            onMove(index, normalized)
                            return
                        }
                        if let nearest = nearestPoint(to: value.location, in: size) {
                            dragIndex = nearest
                            selectedIndex = nearest
                            onMove(nearest, normalized)
                        } else {
                            pendingAdd = normalized
                        }
                    }
                    .onEnded { _ in
                        if dragIndex == nil, let pending = pendingAdd {
                            onAdd(pending)
                        }
                        dragIndex = nil
                        pendingAdd = nil
                    }
            )
        }
        .frame(height: 150)
    }

    private func normalizedPoint(_ location: CGPoint, in size: CGSize) -> CGPoint {
        guard size.width > 0, size.height > 0 else { return CGPoint(x: 0.5, y: 0.5) }
        return CGPoint(x: min(max(location.x / size.width, 0), 1),
                       y: min(max(1 - location.y / size.height, 0), 1))
    }

    private func nearestPoint(to location: CGPoint, in size: CGSize) -> Int? {
        var best: (index: Int, distance: CGFloat)?
        for (index, point) in points.enumerated() {
            let center = CGPoint(x: CGFloat(point.x) * size.width,
                                 y: CGFloat(1 - point.y) * size.height)
            let dx = center.x - location.x
            let dy = center.y - location.y
            let distance = (dx * dx + dy * dy).squareRoot()
            if distance <= 14, best == nil || distance < best!.distance {
                best = (index, distance)
            }
        }
        return best?.index
    }
}

/// Angle is the hue, distance from the centre the saturation.
private struct ColorWheel: View {
    @Binding var hue: Double
    @Binding var saturation: Double
    let onStart: () -> Void

    var body: some View {
        GeometryReader { geometry in
            let radius = min(geometry.size.width, geometry.size.height) / 2
            let angle = hue * .pi / 180
            ZStack {
                Circle().fill(AngularGradient(colors: stride(from: 0.0, through: 360, by: 30).map {
                    Color(hue: $0 / 360, saturation: 0.75, brightness: 0.85)
                }, center: .center))
                Circle().fill(RadialGradient(colors: [AtelierPalette.raised, AtelierPalette.raised.opacity(0)],
                                             center: .center, startRadius: 0, endRadius: radius))
                Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                Circle().strokeBorder(.white, lineWidth: 1.5).background(Circle().fill(.black.opacity(0.25)))
                    .frame(width: 9, height: 9)
                    .offset(x: cos(angle) * saturation * (radius - 5), y: sin(angle) * saturation * (radius - 5))
            }
            .frame(width: radius * 2, height: radius * 2)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                onStart()
                let x = drag.location.x - radius, y = drag.location.y - radius
                let distance = (x * x + y * y).squareRoot()
                // Close to the centre means no tint; keep the hue for the next move.
                saturation = distance < 3 ? 0 : min(1, Double(distance / max(1, radius - 5)))
                if distance >= 3 {
                    let degrees = Double(atan2(y, x)) * 180 / .pi
                    hue = degrees < 0 ? degrees + 360 : degrees
                }
            })
        }
        .aspectRatio(1, contentMode: .fit).frame(maxWidth: 62)
        .help("拖动选择颜色和浓度，拖回中心取消").accessibilityHidden(true)
    }
}
