import AppKit
import SwiftUI
import PhotoCore

/// Selection, evidence and adjustments stay separate so the user can first
/// check the affected pixels, then judge the result without the overlay.
struct MaskInspector: View {
    @ObservedObject var model: AppModel

    var body: some View {
        if AtelierTheme.isWorkspace { workspaceBody } else { classicBody }
    }

    private var workspaceBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelSection("新建选区", startsOpen: true) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    newMask("人物", "person") { model.addContentMask(.people) }
                    newMask("背景", "person.and.background.dotted") { model.addContentMask(.background) }
                    newMask("面部皮肤", "face.smiling") { model.addContentMask(.faceSkin) }
                    newMask("画笔", "paintbrush.pointed") { draw(.brush) }
                    newMask("径向", "circle.dashed") { draw(.radial) }
                    newMask("线性", "square.split.1x2") { draw(.linear) }
                    newMask("亮度", "sun.max") { draw(.luminance) }
                    newMask("颜色", "eyedropper") { draw(.color) }
                    newMask("整图细节", "sparkles") { model.addAdaptiveDetailMask() }
                }
                HStack {
                    Menu("常用起点") {
                        ForEach(LocalMaskPreset.allCases, id: \.self) { preset in
                            Button(preset.title) { model.addMaskPreset(preset) }
                        }
                    }.menuStyle(.borderlessButton).tint(AtelierPalette.inkSoft).fixedSize()
                    Spacer()
                    Button("人像精修") { model.addPortraitRefinement() }.disabled(!model.canAddPortraitRefinement)
                        .help("按检测到的面部皮肤建立选区，并设好轻度精修参数")
                }.padding(.top, 2)
                if model.drawingMask { drawingBar }
            }
            if model.adjustments.masks.isEmpty {
                Text("选一种方式圈出要调整的区域。").statusText().padding(.vertical, 14)
            } else {
                PanelSection("选区 \(model.adjustments.masks.count)/16", startsOpen: true) {
                    maskList
                    if let mask = model.selectedLocalMask {
                        TextField("名称", text: maskName(mask)).textFieldStyle(.roundedBorder).controlSize(.regular)
                            .font(.atelier(.label))
                        Toggle("启用", isOn: binding(mask, \.enabled)).toggleStyle(AtelierToggle(.switch))
                    }
                    Toggle("显示覆盖范围", isOn: $model.showMaskCoverage).toggleStyle(AtelierToggle(.checkbox))
                    if model.showMaskCoverage {
                        AdjustmentSlider(title: "不透明度", value: $model.maskOverlayOpacity, range: 0.1...0.85, percent: true, marksChange: false)
                    }
                    Toggle("显示轮廓", isOn: $model.showMaskOverlay).toggleStyle(AtelierToggle(.checkbox))
                }
            }
            if let mask = model.selectedLocalMask {
                PanelSection("光线与颜色", startsOpen: true, reset: { model.resetSelectedMaskAdjustments() }) {
                    AdjustmentSlider(title: "整体强度", value: binding(mask, \.opacity), range: 0...1, neutral: AtelierTheme.neutral(1), percent: true)
                    lightControls(mask)
                    AdjustmentSlider(title: "饱和度", value: binding(mask, \.saturation), range: 0...2)
                    AdjustmentSlider(title: "冷暖", value: binding(mask, \.warmth), range: -1...1)
                    AdjustmentSlider(title: "色调", value: binding(mask, \.tint), range: -1...1)
                    regionalAdvice
                }
                PanelSection("修整范围") {
                    HStack(spacing: 6) {
                        refine("加选", .add)
                        refine("减选", .subtract)
                        refine("交集", .intersect)
                    }
                    if model.drawingMask { drawingBar }
                    selectionContent(mask)
                }
                PanelSection("纹理与肤色") { detailControls(mask) }
                PanelSection("叠加方式") { harmonyContent(mask) }
                HStack(spacing: 6) {
                    Button("复制") { model.duplicateSelectedMask() }.disabled(model.adjustments.masks.count >= 16)
                    Button { model.moveSelectedMask(by: -1) } label: { Image(systemName: "arrow.up") }
                        .disabled(model.activeMaskIndex == 0).help("提前叠加顺序")
                    Button { model.moveSelectedMask(by: 1) } label: { Image(systemName: "arrow.down") }
                        .disabled(model.activeMaskIndex == model.adjustments.masks.count - 1).help("延后叠加顺序")
                    Spacer()
                    Button("删除") { model.deleteSelectedMask() }.foregroundColor(AtelierPalette.danger)
                }.padding(.vertical, 14)
            }
        }
    }

    private var cannotAdd: Bool {
        model.batchRunning || model.scanning || model.selectedPhoto == nil || model.adjustments.masks.count >= 16
    }

    private func newMask(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.atelierIcon(.large, weight: .light)).frame(height: 18)
                Text(title).font(.atelier(.caption))
            }
            .foregroundColor(AtelierPalette.inkSoft).frame(maxWidth: .infinity, minHeight: 52)
            .background(RoundedRectangle(cornerRadius: AtelierRadius.medium).fill(AtelierPalette.fill))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(cannotAdd).opacity(cannotAdd ? 0.4 : 1)
    }

    private func draw(_ kind: MaskKind) {
        model.cancelMaskInteraction()
        model.maskKind = kind; model.maskDrawMode = .new
        // The views react to both changes by ending a drawing; start after them.
        DispatchQueue.main.async { model.beginMaskDrawing() }
    }

    private func refine(_ title: String, _ mode: MaskDrawMode) -> some View {
        Button(title) {
            model.cancelMaskInteraction()
            if model.maskKind == .luminance || model.maskKind == .color { model.maskKind = .brush }
            model.maskDrawMode = mode
            DispatchQueue.main.async { model.beginMaskDrawing() }
        }
    }

    private var drawingBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.maskKind == .brush {
                AdjustmentSlider(title: "笔刷大小", value: $model.brushRadius, range: 0.005...0.4, percent: true, marksChange: false)
                AdjustmentSlider(title: "柔边", value: $model.brushFeather, range: 0...1, percent: true, marksChange: false)
            }
            HStack {
                Text("在照片上拖动").statusText()
                Spacer()
                Button("完成") { model.beginMaskDrawing() }.buttonStyle(FlatButtonStyle(isProminent: true))
            }
        }.padding(10).background(RoundedRectangle(cornerRadius: AtelierRadius.medium).fill(AtelierPalette.well))
    }

    @ViewBuilder private var regionalAdvice: some View {
        if let inspection = model.maskInspection {
            HStack {
                Text(String(format: "覆盖 %.1f%%", inspection.coverage * 100)).statusText().help(inspection.summary)
                Spacer()
                if inspection.lightGuidance?.hasSuggestion == true, inspection.coverage > 0.005 {
                    Button("采用曝光建议") { model.applyMaskSuggestion() }.disabled(model.previewBusy || model.batchRunning)
                }
            }
        }
    }

    private var classicBody: some View {
        VStack(alignment: .leading, spacing: AtelierTheme.spacing(16)) {
            creationTools
            contentTools
            coverageTools
            maskList
            if let mask = model.selectedLocalMask {
                selectedHeader(mask)
                selectionControls(mask)
                regionalEvidence
                detailControls(mask)
                lightControls(mask)
                colorControls(mask)
                harmonyControls(mask)
                managementControls(mask)
            } else {
                Text("先建立选区，再检查覆盖范围。可以用画笔补选、减去不需要的部分，或按亮度和颜色进一步限定。")
                    .font(.atelier(.label)).foregroundColor(AtelierPalette.muted).lineSpacing(5)
            }
            Text("人物、背景与面部候选逐张重新检测；手绘修边仍按相对位置同步，不跟踪主体。亮度和颜色范围逐张重算，局部参数用于整批。")
                .hintText(5)
        }
    }

    private var contentTools: some View {
        VStack(alignment: .leading, spacing: AtelierTheme.spacing(10)) {
            PanelTitle {
                Label("人像与背景", systemImage: "person.crop.rectangle")
                    .font(.atelier(.body, weight: .medium))
            }
            HStack {
                Button("人物选区") { model.addContentMask(.people) }
                    .disabled(model.batchRunning || model.scanning || model.selectedPhoto == nil
                              || model.adjustments.masks.count >= 16)
                Button("背景选区") { model.addContentMask(.background) }
                    .disabled(model.batchRunning || model.scanning || model.selectedPhoto == nil
                              || model.adjustments.masks.count >= 16)
            }
            Button("面部皮肤候选") { model.addContentMask(.faceSkin) }
                .disabled(model.batchRunning || model.scanning || model.selectedPhoto == nil
                          || model.adjustments.masks.count >= 16)
            Button { model.addPortraitRefinement() } label: {
                Label("智能人像精修", systemImage: "sparkles")
                    .font(.atelier(.body, weight: .semibold))
                    .frame(maxWidth: .infinity).padding(.vertical, 8)
            }.panelButtonStyle(prominent: true).disabled(!model.canAddPortraitRefinement)
            Button("整图细节适配") { model.addAdaptiveDetailMask() }
                .disabled(model.batchRunning || model.scanning || model.selectedPhoto == nil
                          || model.adjustments.masks.count >= 16)
            Text("本机检测，每张重新定位；先用面部候选检查覆盖，再调节光色或细节。面部依据关键点和颜色，眼眉嘴会避让，仍需修边。智能精修优先复用当前安全候选，按每张照片实际覆盖测量。")
                .hintText(4)
            if let report = model.previewReport.contentSelection {
                Text("人物：\(selectionStatus(report.personStatus)) · 面部：\(selectionStatus(report.faceStatus)) · 检测脸数 \(report.faceCount)")
                    .font(.atelier(.caption)).foregroundColor(AtelierPalette.link)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(Array(report.warnings.enumerated()), id: \.offset) { _, warning in
                    Text(warning).font(.atelier(.caption)).foregroundColor(AtelierPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }.font(.atelier(.label))
    }

    private func selectionStatus(_ status: String) -> String {
        switch status {
        case "available": return "已生成候选"
        case "noDetection": return "未找到可靠区域"
        case "unavailable": return "本图未能检测"
        default: return "未请求"
        }
    }

    private func detailControls(_ mask: LocalMask) -> some View {
        VStack(alignment: .leading, spacing: AtelierTheme.spacing(10)) {
            PanelTitle {
                Label("纹理与肤色细修", systemImage: "slider.horizontal.3")
                    .font(.atelier(.body, weight: .medium))
            }
            AdaptiveDetailControls(model: model, mask: mask)
            DisclosureGroup("手动细节参数") {
                VStack(alignment: .leading, spacing: AtelierTheme.spacing(10)) {
                    Button("轻度精修起点") { model.applyNaturalDetailStartingPoint() }
                        .disabled(model.previewBusy || model.scanning || (model.maskInspection?.coverage ?? 0) <= 0.0005)
                    AdjustmentSlider(title: "光影平整", value: detailBinding(mask, \.smoothing), range: 0...1, percent: true)
                    AdjustmentSlider(title: "细纹理保留", value: detailBinding(mask, \.textureRetention), range: 0...1, percent: true)
                    AdjustmentSlider(title: "邻域色彩均匀", value: detailBinding(mask, \.toneUniformity), range: 0...1, percent: true)
                    AdjustmentSlider(title: "噪点减弱", value: detailBinding(mask, \.noiseReduction), range: 0...1, percent: true)
                    AdjustmentSlider(title: "真实纹理增强", value: detailBinding(mask, \.detailRecovery), range: 0...1, percent: true)
                }.disabled(mask.detailAdaptation != nil)
            }
            Text("只作用于当前覆盖；平整中尺度明暗，保留细节，不设统一肤色或美白目标。请放大检查，无法判断痘痣与需要保留的特征。")
                .hintText(4)
            if mask.contentSelection != nil && !mask.components.isEmpty {
                Text("手绘修边按固定位置用于整批，构图不同请逐张复核。")
                    .font(.atelier(.caption)).foregroundColor(AtelierPalette.link)
            }
        }.font(.atelier(.label)).padding(.vertical, 8)
    }

    private func detailBinding(_ mask: LocalMask, _ path: WritableKeyPath<LocalDetailSettings, Double>) -> Binding<Double> {
        Binding(get: {
            let detail = model.adjustments.masks.first { $0.id == mask.id }?.detail ?? LocalDetailSettings()
            return detail[keyPath: path]
        }, set: { value in
            update(mask.id) {
                var detail = $0.detail ?? LocalDetailSettings()
                detail[keyPath: path] = value
                $0.detail = detail
            }
        })
    }

    private var creationTools: some View {
        VStack(alignment: .leading, spacing: AtelierTheme.spacing(12)) {
            PanelTitle {
                Label("选中需要调整的区域", systemImage: "circle.dotted")
                    .font(.atelier(.body, weight: .medium))
            }
            Menu {
                ForEach(LocalMaskPreset.allCases, id: \.self) { preset in
                    Button(preset.title) { model.addMaskPreset(preset) }
                }
            } label: { Label("快速起点", systemImage: "sparkles") }
                .font(.atelier(.body)).disabled(model.afterImage == nil || model.adjustments.masks.count >= 16)
            PanelPicker("选区工具", selection: $model.maskKind,
                        options: MaskKind.allCases.map { ($0, $0.title) }).font(.atelier(.label))
            PanelPicker("绘制操作", selection: $model.maskDrawMode,
                        options: MaskDrawMode.allCases.map { ($0, $0.title) }, isSegmented: true).pickerStyle(.segmented).labelsHidden()
            if model.maskKind == .brush {
                AdjustmentSlider(title: "笔刷半径", value: $model.brushRadius, range: 0.005...0.4, percent: true, marksChange: false)
                AdjustmentSlider(title: "笔刷柔边", value: $model.brushFeather, range: 0...1, percent: true, marksChange: false)
            }
            Button { model.beginMaskDrawing() } label: {
                Label(drawingTitle, systemImage: model.drawingMask ? "checkmark" : "plus.circle")
                    .font(.atelier(.body)).frame(maxWidth: .infinity).padding(.vertical, 9)
                    .background(AtelierPalette.raised).cornerRadius(AtelierRadius.medium)
            }.buttonStyle(.plain).disabled(model.afterImage == nil ||
                (model.maskDrawMode == .new && model.adjustments.masks.count >= 16) ||
                (model.maskDrawMode != .new && model.selectedLocalMask == nil))
            if model.drawingMask {
                Text("拖动绘制；画笔也可单击点涂。加选、减选和交集可连续绘制多笔，完成后再次点击上方按钮。")
                    .font(.atelier(.caption)).foregroundColor(AtelierPalette.link).lineSpacing(4)
            }
        }
    }

    private var drawingTitle: String {
        if model.drawingMask { return "完成修边" }
        if model.maskDrawMode == .new && (model.maskKind == .luminance || model.maskKind == .color) {
            return "建立\(model.maskKind.title)选区"
        }
        return model.maskDrawMode == .new ? "在照片上新建选区" : "在选中蒙版中\(model.maskDrawMode.title)"
    }

    private var coverageTools: some View {
        VStack(alignment: .leading, spacing: AtelierTheme.spacing(9)) {
            Toggle("显示实际覆盖区域", isOn: $model.showMaskCoverage)
            Toggle("显示形状轮廓", isOn: $model.showMaskOverlay)
            if model.showMaskCoverage {
                AdjustmentSlider(title: "覆盖显示透明度", value: $model.maskOverlayOpacity, range: 0.1...0.85, percent: true, marksChange: false)
                Text("粉色表示实际调整权重，包含羽化、范围限制与修边。检查效果时关闭覆盖。")
                    .hintText(4)
            }
        }.toggleStyle(AtelierToggle(.checkbox)).font(.atelier(.label))
    }

    private var maskList: some View {
        VStack(alignment: .leading, spacing: AtelierTheme.spacing(5)) {
            PanelTitle {
                HStack {
                    Text("局部蒙版").font(.atelier(.label, weight: .semibold))
                    Spacer()
                    Text("\(model.adjustments.masks.count) / 16")
                        .font(.atelier(.caption, design: .monospaced)).foregroundColor(AtelierPalette.muted)
                }
            }
            ForEach(model.adjustments.masks) { mask in
                Button {
                    model.cancelMaskInteraction()
                    model.selectedMask = mask.id
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: mask.enabled ? "circle.lefthalf.filled" : "circle.dashed")
                        VStack(alignment: .leading, spacing: 3) {
                            Text(mask.name).lineLimit(1)
                            Text("\(mask.contentSelection?.title ?? mask.kind.title) · \(Int(mask.opacity * 100))%\(mask.enabled ? "" : " · 已停用")")
                                .font(.atelier(.caption)).foregroundColor(AtelierPalette.muted)
                        }
                        Spacer()
                        if model.selectedMask == mask.id { Image(systemName: "checkmark").foregroundColor(AtelierPalette.accent) }
                    }.font(.atelier(.label)).padding(9).frame(maxWidth: .infinity, alignment: .leading)
                        .background(model.selectedMask == mask.id ? AtelierPalette.raised : .clear).cornerRadius(AtelierRadius.medium)
                }.buttonStyle(.plain)
            }
        }
    }

    private func selectedHeader(_ mask: LocalMask) -> some View {
        VStack(alignment: .leading, spacing: AtelierTheme.spacing(11)) {
            Divider()
            TextField("蒙版名称", text: maskName(mask)).textFieldStyle(.roundedBorder).font(.atelier(.body))
            Toggle("启用此蒙版", isOn: binding(mask, \.enabled)).toggleStyle(AtelierToggle(.switch)).controlSize(.mini)
                .font(.atelier(.label))
            AdjustmentSlider(title: "整体强度", value: binding(mask, \.opacity), range: 0...1, neutral: AtelierTheme.neutral(1), percent: true)
        }
    }

    private func maskName(_ mask: LocalMask) -> Binding<String> {
        Binding(get: { model.adjustments.masks.first { $0.id == mask.id }?.name ?? mask.name },
                set: { text in update(mask.id) { $0.name = String(text.prefix(256)) } })
    }

    private func selectionControls(_ mask: LocalMask) -> some View {
        DisclosureGroup("选区与边缘") { selectionContent(mask) }.font(.atelier(.body, weight: .medium))
    }

    private func selectionContent(_ mask: LocalMask) -> some View {
        VStack(alignment: .leading, spacing: AtelierTheme.spacing(10)) {
            Toggle(mask.kind == .luminance || mask.kind == .color ? "反选范围与修边结果" : "反转基础选区与修边结果",
                   isOn: binding(mask, \.inverted))
            if let target = mask.contentSelection {
                Text("内容依据：\(target.title)。检测失败时反选仍为空，不会误选全图。背景可单独创建；人物不按身份区分。")
                    .hintText()
            }
            if mask.kind == .radial || mask.kind == .linear {
                Toggle("编辑形状控制点", isOn: $model.maskEditMode)
                    .onChange(of: model.maskEditMode) { editing in
                        if editing { model.drawingMask = false; model.pickingMaskColor = false }
                    }
                Text(mask.kind == .radial ? "拖动中心移动选区，拖动末端改变范围；修边笔迹保持原位。" : "拖动起点或终点调整渐变；修边笔迹保持原位。")
                    .hintText()
            }
            if mask.kind != .luminance && mask.kind != .color {
                AdjustmentSlider(title: "基础选区羽化", value: binding(mask, \.feather), range: 0...1, percent: true, marksChange: false)
            }
            if mask.kind == .brush {
                AdjustmentSlider(title: "基础笔迹半径", value: binding(mask, \.radius), range: 0.005...0.4, percent: true, marksChange: false)
            }
            if !mask.components.isEmpty {
                Text("修边按下列顺序作用，再与范围限制取交集。")
                    .hintText()
                ForEach(Array(mask.components.enumerated()), id: \.element.id) { index, component in
                    HStack {
                        Text("\(index + 1). \(component.operation.title) · \(component.kind.title)").font(.atelier(.caption))
                        Spacer()
                        Button { model.removeMaskComponent(component.id) } label: { Image(systemName: "xmark") }
                            .buttonStyle(.plain).help("移除此修边步骤")
                    }
                }
                Button("撤回最后一步修边") { model.removeMaskComponent() }.font(.atelier(.label))
            }
            luminanceControls(mask)
            rangeColorControls(mask)
        }.classicPadding(.top, 11).toggleStyle(AtelierToggle(.checkbox)).font(.atelier(.label))
    }

    private func luminanceControls(_ mask: LocalMask) -> some View {
        VStack(alignment: .leading, spacing: AtelierTheme.spacing(8)) {
            if mask.kind == .luminance {
                Text(AtelierTheme.isWorkspace ? "亮度范围" : "按亮度选择 · 与几何修边取交集").font(.atelier(.label))
            } else {
                Toggle("进一步限定亮度", isOn: binding(mask, \.restrictLuminance))
            }
            if mask.kind == .luminance || mask.restrictLuminance {
                AdjustmentSlider(title: "亮度下限", value: luminanceBinding(mask, lower: true), range: 0...1, percent: true)
                AdjustmentSlider(title: "亮度上限", value: luminanceBinding(mask, lower: false), range: 0...1, neutral: AtelierTheme.neutral(1), percent: true)
                AdjustmentSlider(title: "亮度范围柔化", value: binding(mask, \.rangeSoftness), range: 0...0.5, percent: true, marksChange: false)
            }
        }
    }

    private func rangeColorControls(_ mask: LocalMask) -> some View {
        VStack(alignment: .leading, spacing: AtelierTheme.spacing(8)) {
            if mask.kind == .color {
                Text("按取样颜色选择 · 与几何修边取交集").font(.atelier(.label))
            } else {
                Toggle("进一步限定颜色", isOn: binding(mask, \.restrictColor))
            }
            if mask.kind == .color || mask.restrictColor {
                ColorPicker("颜色中心", selection: colorBinding(mask), supportsOpacity: false)
                Button {
                    model.cancelMaskInteraction(); model.pickingMaskColor = true
                } label: {
                    Label(model.pickingMaskColor ? "点击照片取样…" : "从照片取样", systemImage: "eyedropper")
                }.disabled(model.previewBusy)
                AdjustmentSlider(title: "颜色容差", value: binding(mask, \.colorTolerance), range: 0.01...1, percent: true, marksChange: false)
                AdjustmentSlider(title: "颜色边界柔化", value: binding(mask, \.colorSoftness), range: 0...0.5, percent: true, marksChange: false)
                Text("取样依据全局校正后的原色，选区不随 LUT 风格变化。")
                    .hintText(4)
            }
        }
    }

    private var regionalEvidence: some View {
        VStack(alignment: .leading, spacing: AtelierTheme.spacing(9)) {
            Text("区域实测与建议").font(.atelier(.body, weight: .medium))
            if let inspection = model.maskInspection {
                HStack {
                    Text(String(format: "有效覆盖 %.1f%%", inspection.coverage * 100))
                    Spacer()
                    Text(String(format: "中位亮度 %.3f", inspection.medianLuminance))
                }.font(.atelier(.caption, design: .monospaced)).foregroundColor(AtelierPalette.muted)
                Text(inspection.summary).font(.atelier(.label)).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                if let guidance = inspection.lightGuidance {
                    Text(String(format: "选区线性 P05 / P50 / P95：%.3f / %.3f / %.3f；P99 最大 RGB 通道 %.3f。",
                                guidance.selectedP05Linear, guidance.selectedMedianLinear,
                                guidance.selectedP95Linear, guidance.selectedP99MaxChannel))
                        .hintText()
                        .fixedSize(horizontal: false, vertical: true)
                    Text("建议基于最长边 384 的选区样本；覆盖内新增越界为曝光混合估计，不包含后续蒙版或 LUT。")
                        .hintText()
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button("采用区域曝光建议") { model.applyMaskSuggestion() }
                    .font(.atelier(.label)).disabled(model.previewBusy || model.batchRunning || model.scanning
                        || model.selectedPhoto == nil || inspection.coverage <= 0.005
                        || inspection.lightGuidance?.hasSuggestion != true
                        || (model.automaticRecipe != nil && (model.analysisBusy || model.analysis == nil || model.analysisError != nil)))
            } else {
                Text(model.previewBusy ? "正在测量有效选区…" : "调整选区后显示实测结果。")
                    .font(.atelier(.label)).foregroundColor(AtelierPalette.muted)
            }
        }.padding(11).frame(maxWidth: .infinity, alignment: .leading)
            .background(AtelierPalette.raised.opacity(0.65)).cornerRadius(AtelierRadius.medium)
    }

    private func lightControls(_ mask: LocalMask) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            PanelTitle {
                Text("局部光线").font(.atelier(.body, weight: .medium)).classicPadding(.bottom, 8)
            }
            AdjustmentSlider(title: "曝光", value: binding(mask, \.exposureEV), range: -3...3, suffix: " EV")
            AdjustmentSlider(title: "高光", value: binding(mask, \.highlights), range: -1...1)
            AdjustmentSlider(title: "阴影", value: binding(mask, \.shadows), range: -1...1)
            AdjustmentSlider(title: "对比度", value: binding(mask, \.contrast), range: 0.5...1.5)
            AdjustmentSlider(title: "锐化", value: binding(mask, \.sharpness), range: 0...1, percent: true)
        }
    }

    private func colorControls(_ mask: LocalMask) -> some View {
        DisclosureGroup("局部颜色") {
            VStack(spacing: 4) {
                AdjustmentSlider(title: "饱和度", value: binding(mask, \.saturation), range: 0...2)
                AdjustmentSlider(title: "冷暖", value: binding(mask, \.warmth), range: -1...1)
                AdjustmentSlider(title: "绿 ↔ 洋红", value: binding(mask, \.tint), range: -1...1)
            }.classicPadding(.top, 12)
        }.font(.atelier(.body, weight: .medium))
    }

    private func harmonyControls(_ mask: LocalMask) -> some View {
        DisclosureGroup("与整体协调") { harmonyContent(mask) }.font(.atelier(.body, weight: .medium))
    }

    private func harmonyContent(_ mask: LocalMask) -> some View {
        VStack(alignment: .leading, spacing: AtelierTheme.spacing(5)) {
            PanelPicker("作用顺序", selection: binding(mask, \.stage),
                        options: [(MaskStage.beforeLook, "全局风格之前"), (MaskStage.afterLook, "全局风格之后")]).font(.atelier(.label))
            Text(mask.stage == .beforeLook
                 ? "局部校正后共同经过 LUT 和风格保护，适合统一整张照片的色调。"
                 : "在 LUT 之后进行局部收尾。旧配方保留此顺序，可自行切换并比较。")
                .hintText(4).classicPadding(.bottom, 8)
            AdjustmentSlider(title: "高光保护", value: binding(mask, \.highlightProtection), range: 0...1, percent: true, marksChange: false)
            AdjustmentSlider(title: "色彩保护", value: binding(mask, \.colorProtection), range: 0...1, percent: true, marksChange: false)
            Text("保护用于减轻局部提亮造成的高光溢出和过强色度。多个蒙版在各自作用阶段内按列表顺序叠加，可用强度和启用开关比较。")
                .hintText(4)
            PanelTitle {
                Text(model.adjustments.colorHarmony?.enabled == true
                     ? "已启用整体协调：所有局部与滤镜叠加后，再限制突兀色彩；可到“基础”比较和调整保护强度。"
                     : "整体协调保护未启用；如叠加后颜色过强，可在“基础”开启。")
                    .font(.atelier(.caption)).foregroundColor(AtelierPalette.link).lineSpacing(4)
            }
        }.classicPadding(.top, 11)
    }

    private func managementControls(_ mask: LocalMask) -> some View {
        VStack(alignment: .leading, spacing: AtelierTheme.spacing(12)) {
            HStack {
                Button("复制") { model.duplicateSelectedMask() }.disabled(model.adjustments.masks.count >= 16)
                Spacer()
                Button { model.moveSelectedMask(by: -1) } label: { Image(systemName: "arrow.up") }
                    .disabled(model.activeMaskIndex == 0).help("提前叠加顺序")
                Button { model.moveSelectedMask(by: 1) } label: { Image(systemName: "arrow.down") }
                    .disabled(model.activeMaskIndex == model.adjustments.masks.count - 1).help("延后叠加顺序")
            }
            Button("重置此蒙版的调整参数") { model.resetSelectedMaskAdjustments() }
            Button("删除此蒙版", role: .destructive) { model.deleteSelectedMask() }
        }.font(.atelier(.label)).classicPadding(.top, 4)
    }

    private func binding<T>(_ mask: LocalMask, _ keyPath: WritableKeyPath<LocalMask, T>) -> Binding<T> {
        Binding(get: { model.adjustments.masks.first { $0.id == mask.id }?[keyPath: keyPath] ?? mask[keyPath: keyPath] },
                set: { value in update(mask.id) { $0[keyPath: keyPath] = value } })
    }

    private func update(_ id: UUID, _ change: (inout LocalMask) -> Void) {
        guard !model.batchRunning, let index = model.adjustments.masks.firstIndex(where: { $0.id == id }) else { return }
        change(&model.adjustments.masks[index])
    }

    private func luminanceBinding(_ mask: LocalMask, lower: Bool) -> Binding<Double> {
        Binding(get: {
            let current = model.adjustments.masks.first { $0.id == mask.id } ?? mask
            return lower ? current.luminanceMin : current.luminanceMax
        }, set: { value in
            update(mask.id) { current in
                if lower { current.luminanceMin = min(value, current.luminanceMax) }
                else { current.luminanceMax = max(value, current.luminanceMin) }
            }
        })
    }

    private func colorBinding(_ mask: LocalMask) -> Binding<Color> {
        Binding(get: {
            let value = model.adjustments.masks.first { $0.id == mask.id }?.color ?? mask.color
            return Color(.sRGB, red: value.red, green: value.green, blue: value.blue)
        }, set: { value in
            guard let color = NSColor(value).usingColorSpace(.sRGB) else { return }
            update(mask.id) {
                $0.color = MaskColor(red: min(1, max(0, Double(color.redComponent))),
                                    green: min(1, max(0, Double(color.greenComponent))),
                                    blue: min(1, max(0, Double(color.blueComponent))))
            }
        })
    }
}
