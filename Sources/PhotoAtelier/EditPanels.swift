import PhotoCore
import SwiftUI

/// Light and colour of the whole photo, from the coarse to the fine.
struct LightPanel: View {
    @ObservedObject var model: AppModel
    private let defaults = AdjustmentSettings()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelSection("自动建议", startsOpen: true) {
                ProposalRow(model: model)
                DisclosureGroup("为什么这样建议") {
                    AnalysisPanel(model: model, editParameters: {})
                }
            }
            PanelSection("光线", isModified: lightIsModified, startsOpen: true, reset: resetLight) {
                AdjustmentSlider(title: "曝光", value: $model.adjustments.exposureEV, range: -4...4)
                AdjustmentSlider(title: "对比度", value: $model.adjustments.contrast, range: 0.5...1.5)
                AdjustmentSlider(title: "高光", value: zone(\.highlightsEV), range: -3...3)
                AdjustmentSlider(title: "阴影", value: zone(\.shadowsEV), range: -3...3)
                AdjustmentSlider(title: "中间调", value: zone(\.midtonesEV), range: -3...3)
                AdjustmentSlider(title: "白色", value: zone(\.whitesEV), range: -3...3)
                AdjustmentSlider(title: "黑色", value: zone(\.blacksEV), range: -3...3)
                // Recipes from before the five zones.
                if model.adjustments.highlights != 0 || model.adjustments.shadows != 0 {
                    AdjustmentSlider(title: "旧版高光", value: $model.adjustments.highlights, range: -1...1)
                    AdjustmentSlider(title: "旧版阴影", value: $model.adjustments.shadows, range: -1...1)
                }
                Toggle("自动曝光", isOn: $model.adjustments.autoExposure).toggleStyle(AtelierToggle(.switch))
                    .help("按中灰估计，最多调整 0.35 EV")
            }
            PanelSection("颜色", isModified: colorIsModified, startsOpen: true, reset: resetColor) {
                AdjustmentSlider(title: "冷暖", value: $model.adjustments.temperature, range: -1...1)
                AdjustmentSlider(title: "色调", value: $model.adjustments.tint, range: -1...1)
                AdjustmentSlider(title: "饱和度", value: $model.adjustments.saturation, range: 0...2)
                Toggle("自动白平衡", isOn: $model.adjustments.autoWhiteBalance).toggleStyle(AtelierToggle(.switch))
                    .help("画面里有中性灰的物体时才可靠")
            }
            ColorToolsPanel(model: model)
            PanelSection("镜头与几何", isModified: geometryIsModified) { BasicInspector(model: model, parts: [.lens]) }
        }
    }

    private func zone(_ path: WritableKeyPath<TonalCurveSettings, Double>) -> Binding<Double> {
        TonalCurvePanel(model: model).valueBinding(path)
    }

    private var lightIsModified: Bool {
        let now = model.adjustments
        return now.exposureEV != defaults.exposureEV || now.contrast != defaults.contrast || now.autoExposure
            || now.highlights != 0 || now.shadows != 0
            || (now.tonalCurve ?? TonalCurveSettings()) != TonalCurveSettings()
    }

    private var colorIsModified: Bool {
        let now = model.adjustments
        return now.temperature != defaults.temperature || now.tint != defaults.tint
            || now.saturation != defaults.saturation || now.autoWhiteBalance
    }

    private var geometryIsModified: Bool {
        let now = model.adjustments
        return now.lensCorrection != defaults.lensCorrection || now.autoStraighten != defaults.autoStraighten
            || now.rotationDegrees != 0 || now.verticalPerspective != 0 || now.horizontalPerspective != 0
    }

    private func resetLight() {
        var new = model.adjustments
        new.exposureEV = defaults.exposureEV; new.contrast = defaults.contrast
        new.autoExposure = defaults.autoExposure; new.highlights = 0; new.shadows = 0
        if new.tonalCurve != nil { new.tonalCurve = TonalCurveSettings() }
        model.adjustments = new
    }

    private func resetColor() {
        var new = model.adjustments
        new.temperature = defaults.temperature; new.tint = defaults.tint
        new.saturation = defaults.saturation; new.autoWhiteBalance = defaults.autoWhiteBalance
        model.adjustments = new
    }
}

/// The three automatic starting points, small enough to sit above the sliders.
private struct ProposalRow: View {
    @ObservedObject var model: AppModel

    var body: some View {
        // Every edit starts a new analysis; the sliders below must not move meanwhile.
        content.frame(maxWidth: .infinity, minHeight: 82, alignment: .leading)
    }

    @ViewBuilder private var content: some View {
        if let proposals = model.analysis?.proposals {
            HStack(alignment: .top, spacing: 6) {
                ForEach(proposals) { proposal in
                    let isSelected = model.automaticRecipe?.styleID == proposal.id
                    Button { model.applyProposal(proposal.id) } label: {
                        VStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: AtelierRadius.small).fill(AtelierPalette.well)
                                .aspectRatio(1.5, contentMode: .fit)
                                .overlay {
                                    if let image = model.proposalPreviews[proposal.id] {
                                        Image(nsImage: image).resizable().scaledToFill()
                                    } else {
                                        ProgressView().controlSize(.mini)
                                    }
                                }
                                .clipShape(RoundedRectangle(cornerRadius: AtelierRadius.small))
                                .overlay(RoundedRectangle(cornerRadius: AtelierRadius.small)
                                    .strokeBorder(isSelected ? AtelierPalette.accent : .clear, lineWidth: 2))
                            Text(proposal.title).font(.atelier(.caption)).lineLimit(1)
                                .foregroundColor(isSelected ? AtelierPalette.ink : AtelierPalette.muted)
                        }
                    }
                    .buttonStyle(.plain).help(proposal.rationale)
                    .disabled(model.batchRunning || model.analysisBusy)
                    .accessibilityLabel("采用建议：\(proposal.title)")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        } else {
            HStack(spacing: 8) {
                if model.analysisBusy { ProgressView().controlSize(.mini) }
                Text(model.analysisBusy ? "正在分析照片…" : model.analysisError ?? "打开照片后给出三种调整起点。").statusText()
            }
        }
    }
}

/// Everything that gives the photo a look. The styles themselves are below the canvas.
struct StylePanel: View {
    @ObservedObject var model: AppModel
    private let defaults = AdjustmentSettings()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelSection("风格强度", isModified: model.selectedLUT != "none", startsOpen: true,
                         reset: { model.selectLUT("none") }) {
                HStack {
                    Text(model.selectedOption?.name ?? "原色").font(.atelier(.label, weight: .medium))
                    Spacer()
                    if let recommended = model.selectedOption?.recommendedIntensity,
                       abs(recommended - model.adjustments.lutIntensity) > 0.03 {
                        Button("推荐 \(Int((recommended * 100).rounded()))%") { model.adoptRecommendedLUTIntensity() }
                    }
                }.frame(minHeight: 26)
                Group {
                    AdjustmentSlider(title: "强度", value: $model.adjustments.lutIntensity, range: 0...1, neutral: defaults.lutIntensity, percent: true)
                    AdjustmentSlider(title: "保留亮度", value: $model.adjustments.preserveLuminance, range: 0...1, neutral: defaults.preserveLuminance, percent: true)
                    AdjustmentSlider(title: "保护肤色", value: $model.adjustments.protectSkin, range: 0...1, neutral: defaults.protectSkin, percent: true)
                    AdjustmentSlider(title: "保护中性色", value: $model.adjustments.protectNeutrals, range: 0...1, neutral: defaults.protectNeutrals, percent: true)
                    if model.adjustments.colorHarmony == nil && model.adjustments.lutColorSpace != .displayP3 {
                        AdjustmentSlider(title: "色域保护", value: $model.adjustments.gamutCompression, range: 0...1, neutral: defaults.gamutCompression, percent: true)
                    }
                }.disabled(model.selectedLUT == "none")
                if model.selectedOption?.path != nil {
                    ChoiceRow(title: "色彩空间", selection: Binding(get: { model.adjustments.lutColorSpace },
                                                                set: { model.setLUTColorSpace($0) }),
                              options: LUTColorSpace.allCases.map { ($0, $0.title) })
                    if !model.lutSpaceConfirmed {
                        Text("请按 LUT 作者的说明选择色彩空间，再确认。").statusText()
                        Button("确认使用 \(model.adjustments.lutColorSpace.title)") { model.rememberLUTSpace() }
                    }
                }
            }
            PanelSection("质感", isModified: !(model.adjustments.creativeEffects?.isNeutral ?? true), startsOpen: true,
                         reset: { model.adjustments.creativeEffects = nil }) { CreativeEffectsPanel(model: model) }
            PanelSection("模仿参考图", isModified: model.adjustments.referenceColor != nil,
                         reset: { model.clearReferenceColor() }) { ReferenceColorPanel(model: model) }
            PanelSection("按照片自动适配", isModified: model.adjustments.adaptiveLUT?.enabled == true) {
                AdaptiveLUTPanel(model: model)
            }
            PanelSection("防止颜色过重", isModified: model.adjustments.colorHarmony != defaults.colorHarmony) {
                ColorHarmonyPanel(model: model)
            }
        }
    }
}

/// The styles, each rendered on the current photo.
struct StyleStrip: View {
    @ObservedObject var model: AppModel
    @ObservedObject var previews: StylePreviewController
    @State private var group = "all"

    private var groups: [(value: String, title: String)] {
        var all = [("all", "全部")]
        let named: [(LUTPresetGroup, String)] = [(.camera, "相机"), (.portrait, "人像"), (.cinematic, "电影"),
                                                 (.natural, "自然"), (.landscape, "风光"), (.monochrome, "黑白")]
        for (group, title) in named where model.lutOptions.contains(where: { $0.group == group }) {
            all.append((group.rawValue, title))
        }
        if model.lutOptions.contains(where: { $0.path != nil }) { all.append(("custom", "导入")) }
        return all
    }

    private var options: [LUTOption] {
        switch group {
        case "all": return model.lutOptions
        case "custom": return model.lutOptions.filter { $0.path != nil }
        default: return model.lutOptions.filter { $0.group?.rawValue == group }
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                SegmentBar(options: groups, selection: $group).fixedSize()
                Spacer()
                if previews.busy { ProgressView().controlSize(.mini) }
                Button("对比全部") { model.showStyleBrowser = true }
            }.padding(.horizontal, 14)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 8) { ForEach(options) { card($0).id($0.id) } }.padding(.horizontal, 14)
                }
                .onAppear { proxy.scrollTo(model.selectedLUT, anchor: .center) }
            }
        }
        .padding(.vertical, 10).frame(height: 134).background(AtelierPalette.panel)
        .onAppear { model.setStyleShelfVisible(true); model.requestStylePreviewsIfNeeded() }
        .onDisappear { model.setStyleShelfVisible(false) }
        .onChange(of: model.styleReference) { _ in model.requestStylePreviewsIfNeeded() }
    }

    private func card(_ option: LUTOption) -> some View {
        let isSelected = model.selectedLUT == option.id
        return Button { model.selectLUT(option.id) } label: {
            VStack(spacing: 5) {
                RoundedRectangle(cornerRadius: AtelierRadius.small).fill(AtelierPalette.well)
                    .frame(width: 96, height: 62)
                    .overlay {
                        if let image = previews.images[option.id] { Image(nsImage: image).resizable().scaledToFill() }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: AtelierRadius.small))
                    .overlay(RoundedRectangle(cornerRadius: AtelierRadius.small)
                        .strokeBorder(isSelected ? AtelierPalette.accent : .clear, lineWidth: 2))
                Text(option.name).font(.atelier(.caption)).lineLimit(1).frame(width: 96)
                    .foregroundColor(isSelected ? AtelierPalette.ink : AtelierPalette.muted)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(model.batchRunning).help(option.detail)
        .accessibilityLabel(option.name).accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Drag left or right on a third of the histogram to change that part of the photo.
struct DraggableHistogram: View {
    @ObservedObject var model: AppModel
    @State private var start: Double?
    @State private var active: Int?

    private static let names = ["阴影", "曝光", "高光"]

    var body: some View {
        HistogramView(bins: model.histogram)
            .overlay {
                HStack(spacing: 0) {
                    ForEach(0..<3, id: \.self) { index in
                        ZStack(alignment: .top) {
                            Color.white.opacity(active == index ? 0.07 : 0.001)
                            if active == index {
                                Text("\(Self.names[index]) \(String(format: "%+.2f", value(index).wrappedValue))")
                                    .font(.atelier(.caption)).monospacedDigit().padding(.top, 5)
                            }
                        }
                        .contentShape(Rectangle())
                        .onHover { inside in if start == nil { active = inside ? index : nil } }
                        .gesture(DragGesture(minimumDistance: 2).onChanged { drag in
                            let from = start ?? value(index).wrappedValue
                            start = from; active = index
                            value(index).wrappedValue = min(3, max(-3, from + Double(drag.translation.width) / 60))
                        }.onEnded { _ in start = nil; active = nil })
                        .help("左右拖动调整\(Self.names[index])").accessibilityHidden(true)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: AtelierRadius.medium))
            .allowsHitTesting(model.afterImage != nil && !model.batchRunning)
    }

    private func value(_ index: Int) -> Binding<Double> {
        switch index {
        case 0: return TonalCurvePanel(model: model).valueBinding(\.shadowsEV)
        case 1: return $model.adjustments.exposureEV
        default: return TonalCurvePanel(model: model).valueBinding(\.highlightsEV)
        }
    }
}
