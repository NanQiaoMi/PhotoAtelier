import AppKit
import SwiftUI
import PhotoCore
import UniformTypeIdentifiers

private struct InspectorTab: Identifiable {
    let id: Int
    let title: String
    let icon: String
}

/// Two-row (4x2) inspector tab grid. Replaces the 8-segment segmented Picker,
/// whose intrinsic width (336pt) overflowed the 312pt inspector and clipped the
/// last tab ("证件照") at the window edge.
private struct InspectorTabBar: View {
    @Binding var selection: Int
    private static let tabs: [InspectorTab] = [
        .init(id: 0, title: "分析", icon: "chart.bar.xaxis"),
        .init(id: 1, title: "基础", icon: "slider.horizontal.3"),
        .init(id: 2, title: "局部", icon: "circle.dashed"),
        .init(id: 3, title: "人像", icon: "person.crop.circle"),
        .init(id: 4, title: "追色", icon: "eyedropper.halffull"),
        .init(id: 5, title: "导出", icon: "square.and.arrow.up"),
        .init(id: 6, title: "调色", icon: "circle.lefthalf.filled"),
        .init(id: 7, title: "证件照", icon: "person.text.rectangle")
    ]
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 4)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(Self.tabs) { tab in
                let isSelected = selection == tab.id
                Button { selection = tab.id } label: {
                    HStack(spacing: 4) {
                        Image(systemName: tab.icon).font(.atelier(.label, weight: .medium))
                        Text(tab.title).font(.atelier(.label, weight: .medium)).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity).frame(height: 28)
                    .foregroundColor(isSelected ? AtelierPalette.accent : AtelierPalette.muted)
                    .background(RoundedRectangle(cornerRadius: AtelierRadius.medium).fill(isSelected ? AtelierPalette.accent.opacity(0.16) : Color.clear))
                    .overlay(RoundedRectangle(cornerRadius: AtelierRadius.medium).stroke(isSelected ? AtelierPalette.accent.opacity(0.55) : Color.clear, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help(tab.title)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .disabled(false)
            }
        }
    }
}

struct ContentView: View {
    @ObservedObject var model: AppModel
    @State private var inspectorTab = 0
    @State private var compare = true
    @State private var split = 0.5
    /// Test/verification hook: `--initial-tab <0...7>` opens the inspector on a
    /// specific tab so layout screenshots do not depend on accessibility clicks.
    private static var defaultInspectorTab: Int {
        let args = CommandLine.arguments
        if let index = args.firstIndex(of: "--initial-tab"), args.count > index + 1,
           let value = Int(args[index + 1]) {
            return min(max(value, 0), 7)
        }
        return 0
    }

    init(model: AppModel, initialTab: Int = ContentView.defaultInspectorTab, initialCompare: Bool = true) {
        self.model = model
        self._inspectorTab = State(initialValue: initialTab)
        self._compare = State(initialValue: initialCompare)
    }
    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(AtelierPalette.line).frame(height: 1)
            HStack(spacing: 0) {
                LibrarySidebar(model: model).frame(width: 222)
                Rectangle().fill(AtelierPalette.line).frame(width: 1)
                VStack(spacing: 0) {
                    PreviewToolbar(model: model, compare: $compare)
                    PhotoCanvas(model: model, compare: compare, split: $split)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if inspectorTab == 0 { AnalysisProposalShelf(model: model) }
                    else { PresetShelfView(model: model, previews: model.stylePreviews) }
                    BatchBar(model: model, onStart: { inspectorTab = 5 })
                }.frame(maxWidth: .infinity)
                Rectangle().fill(AtelierPalette.line).frame(width: 1)
                inspector.frame(width: 312)
            }
            StatusBar(model: model)
        }
        .background(AtelierPalette.background)
        .tint(AtelierPalette.accent)
        .modifier(EditorLifecycle(model: model, compare: $compare, panel: InspectorPanel(rawValue: inspectorTab)))
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "camera.aperture")
                .font(.atelier(.icon, weight: .light)).foregroundColor(AtelierPalette.accent)
            VStack(alignment: .leading, spacing: 3) {
                Text("光屿").font(.atelier(.display, weight: .semibold, design: .serif))
                Text("PHOTO ATELIER").font(.atelier(.micro, weight: .medium)).tracking(3).foregroundColor(AtelierPalette.muted)
            }
            Text("每一张，都恰到好处。")
                .font(.atelier(.heading)).foregroundColor(AtelierPalette.muted).padding(.leading, 23)
            Spacer()
            toolButton("保存配方", icon: "square.and.arrow.down") { model.saveRecipe() }
            toolButton("载入配方", icon: "slider.horizontal.3") { model.loadRecipe() }.disabled(model.batchRunning)
            toolButton("风格库", icon: "square.grid.2x2") { model.showStyleBrowser = true }
            toolButton("导入 LUT", icon: "plus") { model.importLUT() }.disabled(model.batchRunning || model.lutLibraryBusy)
            Button {
                model.showTetheredSheet = true
            } label: {
                HStack(spacing: 5) {
                    if model.tetheredState.isWatching {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 6, height: 6)
                    }
                    Image(systemName: "camera.viewfinder")
                    Text(model.tetheredState.isWatching ? "联机中" : "联机拍摄")
                }
                .font(.atelier(.body))
                .foregroundColor(model.tetheredState.isWatching ? AtelierPalette.accent : AtelierPalette.inkSoft)
            }
            .buttonStyle(.plain)
            .help("摄影棚联机拍摄热文件夹实时监视与自动调色")
            Button(action: { model.chooseInput() }) {
                Label("打开照片", systemImage: "photo.on.rectangle").font(.atelier(.heading, weight: .semibold))
                    .padding(.horizontal, 15).padding(.vertical, 10)
                    .foregroundColor(AtelierPalette.background).background(AtelierPalette.accent)
                    .clipShape(RoundedRectangle(cornerRadius: AtelierRadius.medium))
            }.buttonStyle(.plain).disabled(model.batchRunning)
                .help("打开单张/多张照片或文件夹；也可直接拖放到窗口")
        }
        .padding(.horizontal, 24).padding(.top, 17).padding(.bottom, 17)
        .background(AtelierPalette.panel)
    }

    // MARK: - Inspector & Panels

    private var inspector: some View {
        VStack(spacing: 0) {
            HStack {
                SectionLabel(title: "调色面板")
                Spacer()
                Button("重置") { model.resetAdjustments() }.buttonStyle(.plain)
                    .font(.atelier(.label)).foregroundColor(AtelierPalette.muted)
            }.padding(.horizontal, 20).padding(.top, 23)
            HistogramView(bins: model.histogram).frame(height: 57).padding(.horizontal, 20).padding(.top, 18)
            HStack {
                Text("阴影"); Spacer(); Text("中间调"); Spacer(); Text("高光")
            }.font(.atelier(.micro, design: .monospaced)).foregroundColor(AtelierPalette.muted)
                .padding(.horizontal, 20).padding(.top, 5)
            InspectorTabBar(selection: $inspectorTab)
                .padding(.horizontal, 17).padding(.vertical, 14)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if inspectorTab == 0 {
                        AnalysisPanel(model: model, editParameters: { inspectorTab = 1 })
                        RegionalSuggestionsPanel(model: model, editLocals: { inspectorTab = 2 }).padding(.top, 20)
                    }
                    else if inspectorTab == 1 { BasicInspector(model: model) }
                    else if inspectorTab == 2 { MaskInspector(model: model) }
                    else if inspectorTab == 3 { PortraitRetouchPanel(model: model) }
                    else if inspectorTab == 4 { ReferenceColorPanel(model: model) }
                    else if inspectorTab == 6 { ColorToolsPanel(model: model) }
                    else if inspectorTab == 7 { IDPhotoPanel(model: model) }
                    else { ExportInspector(model: model) }
                }.padding(.horizontal, 20).padding(.bottom, 24)
            }.disabled(model.batchRunning)
        }.background(AtelierPalette.panel)
    }

    private func toolButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: icon).font(.atelier(.body)).foregroundColor(AtelierPalette.inkSoft) }.buttonStyle(.plain)
    }

}
