import PhotoCore
import SwiftUI

/// Editing one photo: canvas in the middle, tools and their settings on the right.
struct EditWorkspace: View {
    let model: AppModel
    @ObservedObject var interface: InterfaceStore
    @ObservedObject var delivery: DeliveryStore
    @State private var split = 0.5

    var body: some View {
        HStack(spacing: 0) {
            if interface.showsSidebar {
                PhotoList(model: model, library: model.library).frame(width: 208)
            }
            VStack(spacing: 0) {
                EditToolbar(model: model, interface: interface, library: model.library, previewing: model.previewing)
                PhotoCanvas(model: model, compare: interface.compare, split: $split,
                            showsMasks: interface.tool == .local)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if interface.tool == .style {
                    StyleStrip(model: model, previews: model.stylePreviews)
                } else if !interface.showsSidebar {
                    Filmstrip(model: model, library: model.library)
                }
            }.frame(minWidth: 0, maxWidth: .infinity).clipped()
            tools
            VStack(spacing: 0) {
                VStack(spacing: 10) {
                    DraggableHistogram(model: model).frame(height: 76)
                    HStack {
                        Text(interface.tool.title).font(.atelier(.title, weight: .semibold))
                        Spacer()
                        Button("全部重置") { model.resetAdjustments() }.disabled(delivery.batchRunning)
                            .buttonStyle(FlatButtonStyle(isQuiet: true)).padding(.trailing, -8)
                            .help("清除这张照片的全部调整，可以撤销")
                    }
                }.padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 4)
                ScrollView {
                    panel.padding(.horizontal, 16).padding(.bottom, 32).frame(maxWidth: .infinity, alignment: .leading)
                }
                // A new tool starts at its top.
                .id(interface.tool)
                // Rows fade out under the title instead of being cut through.
                .overlay(alignment: .top) {
                    LinearGradient(colors: [AtelierPalette.panel, AtelierPalette.panel.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 10).allowsHitTesting(false)
                }
                .disabled(delivery.batchRunning)
            }.frame(width: 316).background(AtelierPalette.panel)
        }
    }

    private var tools: some View {
        VStack(spacing: 2) {
            ForEach(EditTool.allCases) { tool in
                ToolButton(tool: tool, isSelected: interface.tool == tool) { interface.tool = tool }
            }
            Spacer()
        }.padding(.top, 10).frame(width: 68).background(AtelierPalette.chrome)
    }

    @ViewBuilder private var panel: some View {
        switch interface.tool {
        case .light: LightPanel(model: model)
        case .style: StylePanel(model: model)
        case .local: MaskInspector(model: model)
        case .portrait: PortraitRetouchPanel(model: model)
        case .scene: PortraitRetouchPanel(model: model, scope: .scene)
        case .repair: PortraitRetouchPanel(model: model, scope: .repair)
        }
    }
}

private struct ToolButton: View {
    let tool: EditTool
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: tool.icon).font(.atelierIcon(.large)).frame(height: 20)
                Text(tool.title).font(.atelier(.caption, weight: isSelected ? .medium : .regular))
            }
            .foregroundColor(isSelected ? AtelierPalette.ink : hovering ? AtelierPalette.inkSoft : AtelierPalette.muted)
            .frame(width: 58, height: 54)
            .background(RoundedRectangle(cornerRadius: AtelierRadius.large)
                .fill(isSelected ? AtelierPalette.fillStrong : hovering ? AtelierPalette.fill : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.accessibilityLabel(tool.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct EditToolbar: View {
    let model: AppModel
    @ObservedObject var interface: InterfaceStore
    @ObservedObject var library: LibraryStore
    @ObservedObject var previewing: PreviewStore

    var body: some View {
        // The marks give way first; they stay available by key and context menu.
        ViewThatFits(in: .horizontal) {
            row(showsMarks: true)
            row(showsMarks: false)
        }.padding(.horizontal, 14).frame(height: 42)
    }

    private func row(showsMarks: Bool) -> some View {
        HStack(spacing: 14) {
            IconButton("sidebar.left", interface.showsSidebar ? "隐藏照片列表" : "显示照片列表",
                       isOn: interface.showsSidebar) { interface.showsSidebar.toggle() }
            Text(model.selectedPhoto?.url.lastPathComponent ?? "未选照片")
                .font(.atelier(.label)).foregroundColor(AtelierPalette.inkSoft).lineLimit(1).truncationMode(.middle)
                .frame(minWidth: 30, idealWidth: 110).layoutPriority(-1)
            versions
            if previewing.previewBusy { ProgressView().controlSize(.mini) }
            Spacer(minLength: 0)
            if showsMarks {
                MarkControls(model: model, library: library, showsLabels: false)
                Rectangle().fill(AtelierPalette.line).frame(width: 1, height: 16)
            }
            comparison
        }
    }

    @ViewBuilder private var versions: some View {
        if model.selectedPhoto != nil { VersionMenu(model: model) }
    }

    @ViewBuilder private var comparison: some View {
        let hasPhoto = previewing.afterImage != nil
        HStack(spacing: 4) {
            if interface.compare {
                IconButton("rectangle.split.2x1", "左右并排", isOn: previewing.comparisonLayout == .sideBySide) {
                    previewing.comparisonLayout = previewing.comparisonLayout == .sideBySide ? .split : .sideBySide
                }
                if model.selectedPhoto?.activeCopyID != nil {
                    IconButton("square.on.square", "和主版本对比", isOn: previewing.comparisonMode == .master) {
                        previewing.comparisonMode = previewing.comparisonMode == .master ? .original : .master
                        model.requestPreview(immediate: true)
                    }
                }
            }
            IconButton("rectangle.lefthalf.inset.filled", "前后对比 ⌘\\（按住 \\ 只看原片）", isOn: interface.compare) {
                interface.compare.toggle()
            }
            IconButton("1.magnifyingglass", "原尺寸检查", isOn: false) { model.openNativeInspection() }
                .disabled(previewing.previewBusy)
        }.disabled(!hasPhoto)
    }
}
