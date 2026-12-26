import AppKit
import PhotoCore
import SwiftUI

/// Light, colour, style strength and lens settings.
struct BasicInspector: View {
    enum Part { case light, style, lens }
    @ObservedObject var model: AppModel
    var parts: [Part] = [.light, .style, .lens]
    @State private var showLensPicker = false

    var body: some View {
        VStack(alignment: .leading, spacing: AtelierTheme.spacing(0)) {
            ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                if index > 0 { PanelSeparator(spacing: 20) }
                switch part {
                case .light: light
                case .style: style
                case .lens: lens
                }
            }
        }
        .sheet(isPresented: $showLensPicker) { LensPicker(model: model) }
    }

    @ViewBuilder private var light: some View {
        Group {
        PanelHeading(title: "光线与色彩", icon: "sun.max", size: .body, spacing: 17)
        Text("新照片保留拍摄曝光和白点；可先比较自动方案，再按意图微调。")
            .hintText(4).classicPadding(.bottom, 12)
        Toggle("自动曝光", isOn: $model.adjustments.autoExposure).toggleStyle(AtelierToggle(.switch)).controlSize(.mini).font(.atelier(.body)).classicPadding(.bottom, 13)
            .help("显式开启旧式中灰估计，最多 ±0.35 EV；此开关不经过三方案的渲染增量检查。")
        AdjustmentSlider(title: "曝光补偿", value: $model.adjustments.exposureEV, range: -4...4, suffix: " EV")
        TonalCurvePanel(model: model).classicPadding(.bottom, 14)
        if model.adjustments.tonalCurve == nil || model.adjustments.highlights != 0 || model.adjustments.shadows != 0 {
            DisclosureGroup("高光与阴影微调") {
                AdjustmentSlider(title: "高光微调", value: $model.adjustments.highlights, range: -1...1)
                AdjustmentSlider(title: "阴影微调", value: $model.adjustments.shadows, range: -1...1)
            }.font(.atelier(.label)).classicPadding(.bottom, 12)
        }
        AdjustmentSlider(title: "对比度", value: $model.adjustments.contrast, range: 0.5...1.5)
        }
        PanelSeparator(spacing: 20)
        Group {
        Toggle("自动白平衡", isOn: $model.adjustments.autoWhiteBalance).toggleStyle(AtelierToggle(.switch)).controlSize(.mini).font(.atelier(.body)).classicPadding(.bottom, 13)
            .help("仅在确认中性参照后开启；近灰物体或现场暖光不一定是白平衡错误。")
        AdjustmentSlider(title: "冷暖", value: $model.adjustments.temperature, range: -1...1)
        AdjustmentSlider(title: "色调", value: $model.adjustments.tint, range: -1...1)
        AdjustmentSlider(title: "饱和度", value: $model.adjustments.saturation, range: 0...2)
        }
    }

    @ViewBuilder private var style: some View {
        Group {
        PanelHeading(title: "风格适配", icon: "circle.hexagongrid", size: .body, spacing: 17)
        Text(model.selectedOption?.name ?? "原色").font(.atelier(.body, weight: .medium)).foregroundColor(AtelierPalette.link).classicPadding(.bottom, 13)
        if let recommended = model.selectedOption?.recommendedIntensity {
            Button("采用推荐强度 \(Int((recommended * 100).rounded()))%") { model.adoptRecommendedLUTIntensity() }
                .font(.atelier(.label)).classicPadding(.bottom, 10)
        }
        Group {
            AdjustmentSlider(title: "LUT 强度", value: $model.adjustments.lutIntensity, range: 0...1, percent: true)
            PanelPicker("LUT 色彩空间", selection: Binding(get: { model.adjustments.lutColorSpace },
                set: { model.setLUTColorSpace($0) }),
                        options: LUTColorSpace.allCases.map { ($0, $0.title) }).font(.atelier(.label)).classicPadding(.bottom, 12).disabled(model.selectedOption?.path == nil)
            if model.selectedOption?.path != nil, !model.lutSpaceConfirmed {
                Button("确认使用 \(model.adjustments.lutColorSpace.title)") { model.rememberLUTSpace() }
                    .font(.atelier(.label)).classicPadding(.bottom, 8)
            }
            Text("仅支持输入／输出相同的空间与曲线。作者未声明时，选择只是你的解释，不能证明契约正确。P3、sRGB、Rec.709 曲线需区分；Log / HDR / ACES 需先转换。")
                .hintText(4).classicPadding(.bottom, 16)
            AdjustmentSlider(title: "保留原始亮度", value: $model.adjustments.preserveLuminance, range: 0...1, percent: true)
            AdjustmentSlider(title: "肤色保护", value: $model.adjustments.protectSkin, range: 0...1, percent: true)
            AdjustmentSlider(title: "中性色保护", value: $model.adjustments.protectNeutrals, range: 0...1, percent: true)
            if model.adjustments.colorHarmony == nil && model.adjustments.lutColorSpace != .displayP3 {
                AdjustmentSlider(title: "旧版 sRGB 色域保护", value: $model.adjustments.gamutCompression, range: 0...1, percent: true)
            }
        }.disabled(model.selectedLUT == "none").opacity(model.selectedLUT == "none" ? 0.45 : 1)
        Text("保护是可调的色彩约束，无法判断所有风格是否适合每张照片。")
            .hintText(4)
        }
        AdaptiveLUTPanel(model: model)
        PanelSeparator(spacing: 20)
        Group {
            CreativeEffectsPanel(model: model)
            PanelSeparator(spacing: 20)
            ColorHarmonyPanel(model: model)
        }
    }

    @ViewBuilder private var lens: some View {
        Group {
        PanelHeading(title: "镜头与几何", icon: "viewfinder", size: .body, spacing: 17)
        Toggle("镜头畸变校正", isOn: $model.adjustments.lensCorrection).toggleStyle(AtelierToggle(.switch)).controlSize(.mini).font(.atelier(.body)).classicPadding(.bottom, 13)
        // Nothing below has an effect while the correction is off.
        if model.adjustments.lensCorrection || !AtelierTheme.isWorkspace {
            Group {
            Button { showLensPicker = true } label: {
                HStack {
                    Text(lensProfileName).font(.atelier(.label)).lineLimit(2)
                    Spacer(minLength: 3); Image(systemName: "magnifyingglass").font(.atelier(.label))
                }.padding(9).background(AtelierTheme.isWorkspace ? AtelierPalette.fillButton : AtelierPalette.raised).clipShape(RoundedRectangle(cornerRadius: AtelierRadius.medium))
            }.buttonStyle(.plain)
            HStack {
                Text("焦距 mm").font(.atelier(.caption)).foregroundColor(AtelierTheme.isWorkspace ? AtelierPalette.muted : nil)
                TextField("自动", value: $model.adjustments.lensFocalLength, format: .number)
                    .panelField().font(.atelier(.label))
                Text("裁切系数").font(.atelier(.caption)).foregroundColor(AtelierTheme.isWorkspace ? AtelierPalette.muted : nil)
                TextField("自动", value: $model.adjustments.lensCropFactor, format: .number)
                    .panelField().font(.atelier(.label))
            }.classicPadding(.top, 9)
            Text("0 表示读取拍摄信息。JPEG 可能已被机内校正，确认后再启用；无可靠配置会跳过。")
                .hintText(4).padding(.vertical, 11)
            }.disabled(!model.adjustments.lensCorrection)
        }
        Toggle("自动水平校正", isOn: $model.adjustments.autoStraighten).toggleStyle(AtelierToggle(.switch)).controlSize(.mini).font(.atelier(.body)).classicPadding(.bottom, 13)
        AdjustmentSlider(title: "手动旋转", value: $model.adjustments.rotationDegrees, range: -12...12, suffix: "°")
        AdjustmentSlider(title: "垂直透视", value: $model.adjustments.verticalPerspective, range: -0.3...0.3)
        AdjustmentSlider(title: "水平透视", value: $model.adjustments.horizontalPerspective, range: -0.3...0.3)
        Label(model.previewReport.lensCorrectionApplied ? "已校正：\(model.previewReport.lensProfile ?? "匹配镜头")" : "\(LensCorrection.shared.availabilityDescription)", systemImage: model.previewReport.lensCorrectionApplied ? "checkmark.circle" : "info.circle")
            .hintText(4)
        if !model.previewReport.warnings.isEmpty {
            VStack(alignment: .leading, spacing: AtelierTheme.spacing(7)) {
                ForEach(Array(model.previewReport.warnings.enumerated()), id: \.offset) { _, text in
                    Text(text).font(.atelier(.caption)).foregroundColor(AtelierPalette.attention.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
                }
            }.classicPadding(.top, 13)
        }
        }
    }

    private var lensProfileName: String {
        guard let id = model.adjustments.lensProfileID else { return AtelierTheme.isWorkspace ? "自动识别镜头" : "自动识别镜头 · EXIF" }
        return LensCorrection.shared.profiles.first(where: { $0.id == id }).map { $0.maker + " " + $0.name } ?? (AtelierTheme.isWorkspace ? "找不到这支镜头，请重新选择" : "配置不可用 · 重新选择")
    }
}
