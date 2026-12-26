import AppKit
import PhotoCore
import SwiftUI
import UniformTypeIdentifiers

/// Export settings, watermark and the client page.
struct ExportInspector: View {
    @ObservedObject var model: AppModel

    var body: some View {
        if AtelierTheme.isWorkspace { workspaceBody } else { classicBody }
    }

    private var workspaceBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelSection("保存到", startsOpen: true) {
                Button { model.chooseOutput() } label: {
                    HStack {
                        Image(systemName: "folder")
                        Text(model.outputRoot?.lastPathComponent ?? "选择文件夹…").truncationMode(.middle)
                        Spacer(minLength: 0)
                    }
                }.help(model.outputRoot?.path ?? "需要和原图所在的文件夹分开")
            }
            PanelSection("格式与尺寸", startsOpen: true) {
                ChoiceRow(title: "格式", selection: $model.exportSettings.format,
                          options: ExportFormat.allCases.map { ($0, $0.title) })
                ChoiceRow(title: "色彩空间", selection: $model.exportSettings.colorSpace,
                          options: OutputColorSpace.allCases.map { ($0, $0.title) })
                if model.exportSettings.format == .jpeg || model.exportSettings.format == .heic {
                    AdjustmentSlider(title: "品质", value: $model.exportSettings.jpegQuality, range: 0.5...1,
                                     neutral: ExportSettings().jpegQuality, percent: true)
                }
                ChoiceRow(title: "尺寸", selection: resizeMode, options: ExportResizeMode.allCases.map { ($0, $0.title) })
                resizeDetail
            }
            PanelSection("筛选", startsOpen: true) { selectionOptionsSection }
            PanelSection("文件名") {
                HStack {
                    Text("后缀").frame(width: 48, alignment: .leading)
                    TextField("_graded", text: $model.exportSettings.suffix)
                }
                HStack {
                    Text("模板").frame(width: 48, alignment: .leading)
                    TextField("留空 = 原名 + 后缀", text: fileNameTemplate)
                }.help("可用 {name} 原名、{suffix} 后缀、{index} 序号")
            }
            PanelSection("水印", isModified: model.exportSettings.watermark != nil) { watermarkSection }
            PanelSection("客户交付页", isModified: model.exportSettings.deliveryPage != nil) { deliveryPageSection }
            PanelSection("更多") {
                Toggle("移除位置与相机信息", isOn: $model.exportSettings.stripMetadata)
                    .toggleStyle(AtelierToggle(.checkbox))
                HStack {
                    Text("同时处理").font(.atelier(.label)).foregroundColor(AtelierPalette.inkSoft)
                    Spacer()
                    Stepper("\(model.batchConcurrency) 张", value: $model.batchConcurrency, in: 1...8)
                        .font(.atelier(.label)).disabled(model.batchRunning)
                }.help("越多越快，也更占内存")
            }
            if model.lastManifest != nil || model.lastDeliveryPage != nil {
                HStack(spacing: 6) {
                    if let manifest = model.lastManifest {
                        Button("查看处理报告") { NSWorkspace.shared.activateFileViewerSelecting([manifest]) }
                    }
                    if let page = model.lastDeliveryPage {
                        Button("查看交付页") { NSWorkspace.shared.activateFileViewerSelecting([page]) }
                    }
                }.padding(.top, 14)
            }
        }
        .font(.atelier(.label)).textFieldStyle(.roundedBorder)
    }

    private var resizeMode: Binding<ExportResizeMode> {
        Binding(get: { model.exportSettings.resize?.mode ?? .none },
                set: { mode in
                    var resize = model.exportSettings.resize ?? ExportResizeSettings()
                    resize.mode = mode
                    model.exportSettings.resize = mode == .none ? nil : resize
                })
    }

    private var fileNameTemplate: Binding<String> {
        Binding(get: { model.exportSettings.fileNameTemplate ?? "" },
                set: { model.exportSettings.fileNameTemplate = $0.isEmpty ? nil : $0 })
    }

    @ViewBuilder private var resizeDetail: some View {
        if let resize = model.exportSettings.resize, resize.mode == .longEdge {
            HStack {
                Text("长边像素").font(.atelier(.body))
                TextField("4096", value: Binding(
                    get: { resize.longEdge },
                    set: { model.exportSettings.resize?.longEdge = min(32_768, max(16, $0)) }),
                    format: .number).textFieldStyle(.roundedBorder).font(.atelier(.body))
            }
        } else if let resize = model.exportSettings.resize, resize.mode == .percent {
            AdjustmentSlider(title: "尺寸百分比", value: Binding(
                get: { resize.percent },
                set: { model.exportSettings.resize?.percent = min(400, max(1, $0)) }),
                              range: 1...400, percent: true)
        }
    }

    private var classicBody: some View {
        VStack(alignment: .leading, spacing: AtelierTheme.spacing(15)) {
            Group {
            PanelHeading(title: "为作品选择出口", icon: "square.and.arrow.up", size: .body, spacing: 17)
            Text("输出位置").font(.atelier(.label)).foregroundColor(AtelierPalette.muted)
            Button { model.chooseOutput() } label: {
                HStack {
                    Image(systemName: "folder")
                    Text(model.outputRoot?.lastPathComponent ?? "选择导出文件夹").lineLimit(1)
                    Spacer(); Image(systemName: "chevron.right").font(.atelier(.caption))
                }.font(.atelier(.body)).padding(11).background(AtelierPalette.raised).clipShape(RoundedRectangle(cornerRadius: AtelierRadius.medium))
            }.buttonStyle(.plain).help(model.outputRoot?.path ?? "输出必须与原图目录分开")
            PanelPicker("格式", selection: $model.exportSettings.format,
                        options: ExportFormat.allCases.map { ($0, $0.title) }).font(.atelier(.body))
            PanelPicker("输出色彩", selection: $model.exportSettings.colorSpace,
                        options: OutputColorSpace.allCases.map { ($0, $0.title) }).font(.atelier(.body))
            if model.exportSettings.format == .jpeg || model.exportSettings.format == .heic {
                AdjustmentSlider(title: "有损品质", value: $model.exportSettings.jpegQuality, range: 0.5...1, percent: true)
            }
            PanelPicker("输出尺寸", selection: resizeMode,
                        options: ExportResizeMode.allCases.map { ($0, $0.title) }).font(.atelier(.body))
            resizeDetail
            }
            HStack {
                Text("批量并发").font(.atelier(.body))
                Spacer()
                Stepper(value: $model.batchConcurrency, in: 1...8) {
                    Text("\(model.batchConcurrency) 张并行").font(.atelier(.body))
                }.controlSize(.mini).disabled(model.batchRunning)
            }
            Text("1 = 串行（最省内存），4 = 默认，8 = 最快但更占内存；取消在每张照片完成后生效，已完成的照片保留。")
                .hintText(4)
            Group {
            HStack {
                Text("文件名后缀").font(.atelier(.body))
                TextField("_graded", text: $model.exportSettings.suffix).textFieldStyle(.roundedBorder).font(.atelier(.body))
            }
            HStack {
                Text("文件名模板").font(.atelier(.body))
                TextField("留空＝原名+后缀", text: fileNameTemplate)
                    .textFieldStyle(.roundedBorder).font(.atelier(.body))
            }
            Text("模板占位符：{name} 原名、{suffix} 后缀、{index} 序号；缩放/模板/HEIC 需要配方 v10；水印需要配方 v11；客户交付页需要配方 v12。")
                .hintText(4)
            Group {
                watermarkSection
                deliveryPageSection
                selectionOptionsSection
            }
            Toggle("移除位置与相机隐私信息", isOn: $model.exportSettings.stripMetadata)
                .toggleStyle(AtelierToggle(.checkbox)).font(.atelier(.label))
            Text("始终写入正确的输出色彩配置和方向。关闭隐私清理后，可保留原片中的部分拍摄参数。")
                .hintText(5)
            PanelSeparator(spacing: 20)
            VStack(alignment: .leading, spacing: AtelierTheme.spacing(12)) {
                safetyRow("不覆盖原片或现有导出文件", icon: "checkmark.shield")
                safetyRow("单张失败，继续处理其他照片", icon: "arrow.triangle.branch")
                safetyRow("生成配方快照与逐张处理报告", icon: "doc.text")
                safetyRow("支持随时安全取消", icon: "pause.circle")
            }
            if let delivery = model.lastDeliveryPage {
                Button("在 Finder 查看客户交付页") { NSWorkspace.shared.activateFileViewerSelecting([delivery]) }
                    .font(.atelier(.body))
            }
            if let manifest = model.lastManifest {
                Button("在 Finder 查看处理报告") { NSWorkspace.shared.activateFileViewerSelecting([manifest]) }
                    .font(.atelier(.body)).classicPadding(.top, 8)
            }
            }
        }
    }

    /// Exit-panel customer delivery page settings. The page itself is generated
    /// by `DeliveryGalleryWriter` (static HTML + relative thumbnails/previews +
    /// optional contact-sheet PDF); this section only edits the settings and
    /// triggers the one-off export action for the selected photo.
    private var deliveryPageSection: some View {
        VStack(alignment: .leading, spacing: AtelierTheme.spacing(9)) {
            Toggle("导出客户交付页（HTML + 接触表 PDF）", isOn: Binding(
                get: { model.exportSettings.deliveryPage != nil },
                set: { enabled in
                    model.exportSettings.deliveryPage = enabled ? DeliverySettings() : nil
                }))
                .toggleStyle(AtelierToggle(.checkbox)).font(.atelier(.body))
            if let delivery = model.exportSettings.deliveryPage {
                Group {
                    PanelPicker("配色风格", selection: Binding(
                        get: { delivery.theme },
                        set: { model.exportSettings.deliveryPage?.theme = $0 }),
                        options: DeliveryTheme.allCases.map { ($0, $0.title) }).font(.atelier(.body))
                    HStack {
                        Text("标题").font(.atelier(.body))
                        TextField("客户交付", text: Binding(
                            get: { delivery.title },
                            set: { model.exportSettings.deliveryPage?.title = $0 }))
                            .textFieldStyle(.roundedBorder).font(.atelier(.body))
                    }
                    HStack {
                        Text("副标题").font(.atelier(.body))
                        TextField("可选（如：2026 春季写真）", text: Binding(
                            get: { delivery.subtitle ?? "" },
                            set: { model.exportSettings.deliveryPage?.subtitle = $0.isEmpty ? nil : $0 }))
                            .textFieldStyle(.roundedBorder).font(.atelier(.body))
                    }
                    HStack {
                        Text("摄影师/机构").font(.atelier(.body))
                        TextField("可选署名（如：Studio Atelier）", text: Binding(
                            get: { delivery.photographer ?? "" },
                            set: { model.exportSettings.deliveryPage?.photographer = $0.isEmpty ? nil : $0 }))
                            .textFieldStyle(.roundedBorder).font(.atelier(.body))
                    }
                    Stepper("缩略图列数：\(delivery.columnCount)", value: Binding(
                        get: { delivery.columnCount },
                        set: { model.exportSettings.deliveryPage?.columnCount = min(8, max(1, $0)) }),
                        in: 1...8).font(.atelier(.body))
                    PanelPicker("缩略图长边", selection: Binding(
                        get: { delivery.thumbnailMaxDimension },
                        set: { value in
                            guard let current = model.exportSettings.deliveryPage else { return }
                            model.exportSettings.deliveryPage?.thumbnailMaxDimension = value
                            model.exportSettings.deliveryPage?.previewMaxDimension = max(current.previewMaxDimension, value)
                        }),
                        options: [(480, "480 px"), (640, "640 px"), (960, "960 px"), (1440, "1440 px")]).font(.atelier(.body))
                }
                Group {
                    Toggle("设首张为顶部精选封面大图", isOn: Binding(
                        get: { delivery.coverPhotoIndex != nil },
                        set: { enabled in
                            model.exportSettings.deliveryPage?.coverPhotoIndex = enabled ? 0 : nil
                        }))
                        .toggleStyle(AtelierToggle(.checkbox)).font(.atelier(.label))
                    Toggle("离线隐私审计报告 (privacy-audit.json)", isOn: Binding(
                        get: { delivery.includePrivacyAudit },
                        set: { model.exportSettings.deliveryPage?.includePrivacyAudit = $0 }))
                        .toggleStyle(AtelierToggle(.checkbox)).font(.atelier(.label))
                    Toggle("生成接触表 PDF", isOn: Binding(
                        get: { delivery.includeContactSheet },
                        set: { model.exportSettings.deliveryPage?.includeContactSheet = $0 }))
                        .toggleStyle(AtelierToggle(.checkbox)).font(.atelier(.label))
                    Toggle("预览图含水印提示", isOn: Binding(
                        get: { delivery.watermarkedPreviews },
                        set: { model.exportSettings.deliveryPage?.watermarkedPreviews = $0 }))
                        .toggleStyle(AtelierToggle(.checkbox)).font(.atelier(.label))
                }
                Group {
                    let canExportDelivery = !model.batchRunning && !model.deliveryPageBusy && (model.selectedPhoto != nil || !model.selectedIDs.isEmpty)
                    let exportTitle: String = {
                        if model.deliveryPageBusy { return "正在生成客户交付页…" }
                        if model.selectedIDs.count > 1 {
                            return "导出客户交付页（已选 \(model.selectedIDs.count) 张照片）…"
                        } else {
                            return "导出客户交付页（当前照片）…"
                        }
                    }()
                    Button(exportTitle) {
                        model.exportDeliveryPage()
                    }
                    .panelButtonStyle()
                    .font(.atelier(.label))
                    .disabled(!canExportDelivery)

                    Text("生成独立文件夹（不覆盖既有交付页）：index.html 内嵌样式、只用相对路径缩略图/预览图，无外链/无网络请求；图片重新编码并剥离 GPS/相机序列号等元数据；接触表 PDF 为 A4 网格。")
                        .hintText(4)
                }
                if let deliveryURL = model.lastDeliveryPage {
                    VStack(alignment: .leading, spacing: AtelierTheme.spacing(6)) {
                        HStack {
                            Text("局域网客户预览服务")
                                .font(.atelier(.body, weight: .semibold))
                            Spacer()
                            Circle()
                                .fill(model.deliveryServerRunning ? Color.green : Color.gray)
                                .frame(width: 8, height: 8)
                            Text(model.deliveryServerRunning ? "运行中" : "已停止")
                                .font(.atelier(.label))
                                .foregroundColor(model.deliveryServerRunning ? .green : AtelierPalette.muted)
                        }
                        if model.deliveryServerRunning {
                            if let local = model.deliveryServerLocalURL {
                                HStack {
                                    Text("本机:").font(.atelier(.label)).foregroundColor(AtelierPalette.muted)
                                    Text(local).font(.atelier(.label)).textSelection(.enabled)
                                    Button("打开") {
                                        if let u = URL(string: local) { NSWorkspace.shared.open(u) }
                                    }.font(.atelier(.caption))
                                }
                            }
                            if let lan = model.deliveryServerLANURL {
                                HStack {
                                    Text("手机:").font(.atelier(.label)).foregroundColor(AtelierPalette.muted)
                                    Text(lan).font(.atelier(.label)).textSelection(.enabled)
                                }
                            }
                        }
                        HStack(spacing: 8) {
                            Button(model.deliveryServerRunning ? "停止服务" : "启动本地预览服务") {
                                model.toggleDeliveryServer()
                            }
                            .panelButtonStyle()
                            .font(.atelier(.label))

                            Button("在 Finder 中显示") {
                                NSWorkspace.shared.activateFileViewerSelecting([deliveryURL])
                            }
                            .font(.atelier(.label))
                        }
                    }
                    .padding(8)
                    .background(AtelierPalette.well)
                    .cornerRadius(AtelierRadius.medium)
                }
            }
        }
    }

    /// Session culling selection for the next batch run. These options are NOT
    /// part of `ExportSettings`/`Recipe`. Ratings and rejection marks are kept in the
    /// folder catalog, and the manifest records skipped photos per entry.
    private var selectionOptionsSection: some View {
        VStack(alignment: .leading, spacing: AtelierTheme.spacing(9)) {
            PanelTitle {
                Text("挑图筛选（筛选选项仅本次会话有效）")
                    .font(.atelier(.label)).foregroundColor(AtelierPalette.muted)
            }
            Toggle("跳过废片", isOn: Binding(
                get: { model.exportSelectionOptions.skipRejectedPhotos },
                set: { model.exportSelectionOptions.skipRejectedPhotos = $0 }))
                .toggleStyle(AtelierToggle(.checkbox)).font(.atelier(.label))
            Toggle("跳过未评级照片", isOn: Binding(
                get: { model.exportSelectionOptions.skipUnselectedPhotos },
                set: { model.exportSelectionOptions.skipUnselectedPhotos = $0 }))
                .toggleStyle(AtelierToggle(.checkbox)).font(.atelier(.label))
            Text("评级与废片标记会随照片文件夹自动保存在本机，不写入配方或原图；跳过的照片在批次清单里记为 skipped 且不计失败。")
                .hintText(4)
        }
    }

    /// Exit-panel watermark editor. The renderer is export-only, so edits do not
    /// touch the preview: they are applied by `PhotoExporter` after resize and
    /// before encoding (and by the batch dual-version switch).
    private var watermarkSection: some View {
        VStack(alignment: .leading, spacing: AtelierTheme.spacing(9)) {
            Toggle("添加水印", isOn: Binding(
                get: { model.exportSettings.watermark != nil },
                set: { enabled in
                    model.exportSettings.watermark = enabled ? WatermarkSettings(text: "光屿 PHOTO") : nil
                    if !enabled { model.exportSettings.watermarkDualVersion = nil }
                }))
                .toggleStyle(AtelierToggle(.checkbox)).font(.atelier(.body))
            if let watermark = model.exportSettings.watermark {
                PanelPicker("水印类型", selection: Binding(
                    get: { watermark.kind },
                    set: { model.exportSettings.watermark?.kind = $0 }),
                        options: [(WatermarkSettings.Kind.text, "文字"), (WatermarkSettings.Kind.image, "图片")]).font(.atelier(.body))
                if watermark.kind == .text {
                    HStack {
                        Text("水印文字").font(.atelier(.body))
                        TextField("光屿 PHOTO", text: Binding(
                            get: { watermark.text },
                            set: { model.exportSettings.watermark?.text = $0 }))
                            .textFieldStyle(.roundedBorder).font(.atelier(.body))
                    }
                } else {
                    HStack(spacing: 8) {
                        Text("水印图片").font(.atelier(.body))
                        Button(watermark.imagePath.map { ($0 as NSString).lastPathComponent } ?? "选择本地图片…") {
                            chooseWatermarkImage()
                        }.panelButtonStyle().font(.atelier(.label))
                        if watermark.imagePath != nil {
                            Button("清除") { model.exportSettings.watermark?.imagePath = nil }
                                .buttonStyle(.plain).font(.atelier(.label))
                                .foregroundColor(AtelierPalette.link)
                        }
                    }
                }
                PanelPicker("水印位置", selection: Binding(
                    get: { watermark.anchor },
                    set: { model.exportSettings.watermark?.anchor = $0 }),
                        options: WatermarkAnchor.allCases.map { ($0, watermarkAnchorTitle($0)) }).font(.atelier(.body))
                AdjustmentSlider(title: "水印透明度",
                                 value: Binding(get: { watermark.opacity },
                                                set: { model.exportSettings.watermark?.opacity = min(1, max(0, $0)) }),
                                 range: 0...1, percent: true)
                AdjustmentSlider(title: "水印缩放",
                                 value: Binding(get: { watermark.scale },
                                                set: { model.exportSettings.watermark?.scale = min(20, max(0.02, $0)) }),
                                 range: 0.2...4, percent: true)
                AdjustmentSlider(title: "水印旋转",
                                 value: Binding(get: { watermark.rotationDegrees },
                                                set: { model.exportSettings.watermark?.rotationDegrees = min(180, max(-180, $0)) }),
                                 range: -45...45, suffix: "°")
                Toggle("同时导出无水印版本", isOn: Binding(
                    get: { model.exportSettings.watermarkDualVersion == true },
                    set: { model.exportSettings.watermarkDualVersion = $0 ? true : nil }))
                    .toggleStyle(AtelierToggle(.checkbox)).font(.atelier(.label))
                Text("水印只写入导出文件，不改变原图；旋转或超大字号时水印会自适应缩小以免被裁切。图片水印引用本地文件，缺失时导出会逐项明确报错。双版本会给每张照片额外输出一份 _nowatermark 副本。")
                    .hintText(4)
            }
        }
    }

    private func chooseWatermarkImage() {
        let panel = NSOpenPanel()
        panel.title = "选择水印图片（仅本地文件）"
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "使用图片"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.exportSettings.watermark?.imagePath = url.path
    }

    private func watermarkAnchorTitle(_ anchor: WatermarkAnchor) -> String {
        switch anchor {
        case .topLeft: return "左上"
        case .topCenter: return "上中"
        case .topRight: return "右上"
        case .centerLeft: return "左中"
        case .center: return "居中"
        case .centerRight: return "右中"
        case .bottomLeft: return "左下"
        case .bottomCenter: return "下中"
        case .bottomRight: return "右下"
        }
    }

    private func safetyRow(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon).font(.atelier(.label)).foregroundColor(AtelierPalette.muted)
    }
}
