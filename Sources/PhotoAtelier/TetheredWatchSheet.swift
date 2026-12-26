import SwiftUI
import AppKit
import PhotoCore

struct TetheredWatchSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    init(model: AppModel) {
        self.model = model
    }

    var body: some View {
        if AtelierTheme.isWorkspace { workspaceBody } else { classicBody }
    }

    private var classicBody: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Header
            HStack(alignment: .center) {
                HStack(spacing: 10) {
                    Image(systemName: "camera.viewfinder")
                        .font(.atelier(.icon, weight: .light))
                        .foregroundColor(AtelierPalette.accent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("联机拍摄热文件夹监视")
                            .font(.atelier(.title, weight: .semibold))
                        Text("摄影棚联机实时导入 · 自动应用当前配方调色 · 即刻全屏预览")
                            .font(.atelier(.body))
                            .foregroundColor(AtelierPalette.muted)
                    }
                }
                Spacer()
                Button("完成") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }

            Divider().background(AtelierPalette.line)

            // Status Card
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("监视状态")
                        .font(.atelier(.heading, weight: .medium))
                    Spacer()
                    statusIndicator
                }

                HStack(spacing: 8) {
                    Image(systemName: "folder")
                        .foregroundColor(AtelierPalette.muted)
                        .font(.atelier(.heading))
                    if let folder = model.tetheredConfig.folderURL {
                        Text(folder.path)
                            .font(.atelier(.body, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    } else {
                        Text("尚未选择热文件夹")
                            .font(.atelier(.body))
                            .foregroundColor(AtelierPalette.muted)
                    }
                    Spacer()
                    Button("选择文件夹…") {
                        model.chooseTetheredFolder()
                    }
                    .font(.atelier(.body))

                    if let folder = model.tetheredConfig.folderURL, FileManager.default.fileExists(atPath: folder.path) {
                        Button("在访达中显示") {
                            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: folder.path)
                        }
                        .font(.atelier(.body))
                    }
                }
            }
            .padding(12)
            .background(AtelierPalette.well)
            .cornerRadius(AtelierRadius.medium)
            .overlay(RoundedRectangle(cornerRadius: AtelierRadius.medium).stroke(AtelierPalette.line, lineWidth: 1))

            // Settings
            VStack(alignment: .leading, spacing: 12) {
                Text("联机配置")
                    .font(.atelier(.heading, weight: .medium))

                Toggle(isOn: $model.tetheredConfig.autoSelectLatest) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("拍摄新照片后自动选中并全屏呈现")
                            .font(.atelier(.heading))
                        Text("快门按下后即时渲染当前画质与调色配方，方便摄影师与客户在大屏即时审片。")
                            .font(.atelier(.label))
                            .foregroundColor(AtelierPalette.muted)
                    }
                }
                .toggleStyle(.checkbox)

                Toggle(isOn: $model.tetheredConfig.includeSubfolders) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("监视子文件夹")
                            .font(.atelier(.heading))
                        Text("支持按拍摄日期或卡槽在热文件夹中自动建立子目录的相机联机软件。")
                            .font(.atelier(.label))
                            .foregroundColor(AtelierPalette.muted)
                    }
                }
                .toggleStyle(.checkbox)

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("文件写入平稳延时")
                            .font(.atelier(.heading))
                        Spacer()
                        Text(String(format: "%.1f 秒", model.tetheredConfig.fileStabilityDelay))
                            .font(.atelier(.body, design: .monospaced))
                            .foregroundColor(AtelierPalette.accent)
                    }
                    Slider(value: $model.tetheredConfig.fileStabilityDelay, in: 0.2...2.0, step: 0.1)
                    Text("相机联机工具写入高像素 RAW 文件时，保证文件尺寸完全稳定后再读取，避免损坏。")
                        .font(.atelier(.label))
                        .foregroundColor(AtelierPalette.muted)
                }
            }
            .padding(12)
            .background(AtelierPalette.well)
            .cornerRadius(AtelierRadius.medium)

            // Workflow Guide
            DisclosureGroup("联机拍摄工作流设置指引") {
                VStack(alignment: .leading, spacing: 6) {
                    guideRow(number: "1", title: "配置相机联机工具", text: "在 Sony Imaging Edge / Canon EOS Utility / Capture One / Nikon NX 中，将照片保存目录指定为本机某个固定文件夹。")
                    guideRow(number: "2", title: "启动热文件夹监视", text: "在本面板选择该文件夹并点击「开始监视」。")
                    guideRow(number: "3", title: "边拍边调实时监看", text: "按下快门后数秒内，照片将自动追加至左侧胶卷并加载当前色彩风格与精修配方。")
                }
                .padding(.top, 6)
            }
            .font(.atelier(.body))
            .foregroundColor(AtelierPalette.muted)

            Spacer()

            // Control Actions
            HStack(spacing: 12) {
                if model.tetheredState.isWatching {
                    Button("停止监视") {
                        model.stopTetheredWatch()
                    }
                    .buttonStyle(.bordered)
                    .font(.atelier(.heading))

                    Button("立即扫描") {
                        model.triggerTetheredScan()
                    }
                    .buttonStyle(.bordered)
                    .font(.atelier(.heading))
                } else {
                    Button {
                        model.startTetheredWatch()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "play.fill")
                            Text("开始监视")
                        }
                        .font(.atelier(.heading, weight: .semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .foregroundColor(AtelierPalette.background)
                        .background(model.tetheredConfig.folderURL == nil ? Color.gray : AtelierPalette.accent)
                        .cornerRadius(AtelierRadius.medium)
                    }
                    .buttonStyle(.plain)
                    .disabled(model.tetheredConfig.folderURL == nil)
                }

                Spacer()

                Button("关闭") {
                    dismiss()
                }
                .font(.atelier(.heading))
            }
        }
        .padding(20)
        .frame(minWidth: 520, maxWidth: 580, minHeight: 460)
        .background(AtelierPalette.background)
    }

    private var statusIndicator: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
            Text(statusText)
                .font(.atelier(.body, weight: .medium))
                .foregroundColor(statusColor)
        }
    }

    private var statusColor: Color {
        switch model.tetheredState {
        case .watching: return .green
        case .paused: return .yellow
        case .error: return .red
        case .idle: return AtelierPalette.muted
        }
    }

    private var statusText: String {
        switch model.tetheredState {
        case .watching: return "正在监视"
        case .paused: return "监视已暂停"
        case .error(let msg): return "错误：\(msg)"
        case .idle: return "未监视"
        }
    }

    private func guideRow(number: String, title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(number)
                .font(.atelier(.label, weight: .bold))
                .foregroundColor(AtelierPalette.accent)
                .frame(width: 14, height: 14)
                .background(AtelierPalette.accent.opacity(0.15))
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.atelier(.body, weight: .medium)).foregroundColor(AtelierPalette.ink)
                Text(text).font(.atelier(.label)).foregroundColor(AtelierPalette.muted).lineSpacing(3)
            }
        }
    }
}

// MARK: - New interface

extension TetheredWatchSheet {
    private var workspaceBody: some View {
        SheetFrame(title: "联机拍摄", size: CGSize(width: 520, height: 430)) {
            Circle().fill(model.tetheredState.isWatching ? AtelierPalette.accent : AtelierPalette.track).frame(width: 7, height: 7)
            Text(shortStatus).font(.atelier(.label)).foregroundColor(AtelierPalette.muted).lineLimit(1)
        } content: {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    Text("让相机软件把新照片存进一个文件夹，光屿会自动导入并套用当前调整。")
                        .font(.atelier(.body)).foregroundColor(AtelierPalette.inkSoft)
                        .fixedSize(horizontal: false, vertical: true).padding(.bottom, 10)
                    Button { model.chooseTetheredFolder() } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "folder")
                            Text(model.tetheredConfig.folderURL?.lastPathComponent ?? "选择相机存照片的文件夹…")
                            Spacer(minLength: 0)
                        }
                    }.help(model.tetheredConfig.folderURL?.path ?? "").padding(.bottom, 10)
                    if case .error(let message) = model.tetheredState {
                        Text(message).font(.atelier(.label)).foregroundColor(AtelierPalette.attention)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Toggle("自动显示最新一张", isOn: $model.tetheredConfig.autoSelectLatest)
                    Toggle("包含子文件夹", isOn: $model.tetheredConfig.includeSubfolders)
                    LineSlider(title: "等待写完", value: $model.tetheredConfig.fileStabilityDelay, range: 0.2...2, neutral: nil,
                               text: String(format: "%.1f 秒", model.tetheredConfig.fileStabilityDelay), isModified: false)
                        .help("照片写入停下多久后才读取；RAW 文件大或读卡慢时可以调长")
                    DisclosureGroup("相机软件怎么设置") {
                        Text("在 Imaging Edge、EOS Utility、NX Tether 或 Capture One 里，把照片的保存位置改成上面选的文件夹，再点“开始”。")
                            .statusText()
                    }.padding(.top, 6)
                }
                .toggleStyle(AtelierToggle(.checkbox)).padding(.horizontal, 20).padding(.bottom, 20)
            }
        } actions: {
            if model.tetheredState.isWatching {
                Button("立即检查") { model.triggerTetheredScan() }.buttonStyle(FlatButtonStyle(isQuiet: true))
            }
            Spacer()
            Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            if model.tetheredState.isWatching {
                Button("停止") { model.stopTetheredWatch() }
            } else {
                Button("开始") { model.startTetheredWatch() }
                    .buttonStyle(FlatButtonStyle(isProminent: true)).keyboardShortcut(.defaultAction)
                    .disabled(model.tetheredConfig.folderURL == nil)
            }
        }
    }

    private var shortStatus: String {
        switch model.tetheredState {
        case .watching: return "正在等新照片"
        case .paused: return "已暂停"
        case .error: return "出了问题"
        case .idle: return "未开始"
        }
    }
}
