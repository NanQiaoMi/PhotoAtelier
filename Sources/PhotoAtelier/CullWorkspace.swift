import PhotoCore
import SwiftUI

/// Choosing photos: large thumbnails, filters on the left, marks below.
struct CullWorkspace: View {
    let model: AppModel
    @ObservedObject var interface: InterfaceStore
    @ObservedObject var library: LibraryStore
    @State private var sizing = false

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 200)
            VStack(spacing: 0) {
                toolbar
                photos.frame(maxWidth: .infinity, maxHeight: .infinity)
                marksBar
            }
        }
    }

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(PhotoCullFilter.allCases) { filter in
                    NavigationRow(isSelected: library.cullFilter == filter) { model.setCullFilter(filter) } label: {
                        HStack {
                            Text(filter.title)
                            Spacer()
                            Text("\(PhotoSelection.filtered(library.photos, filter: filter).count)")
                                .foregroundColor(AtelierPalette.muted).monospacedDigit()
                        }
                    }
                }
                Rectangle().fill(AtelierPalette.line).frame(height: 1).padding(.horizontal, 10).padding(.vertical, 10)
                VStack(alignment: .leading, spacing: 4) {
                    CullFolderOptions(model: model, delivery: model.delivery)
                    if !library.importIssues.isEmpty {
                        Button { model.reviewImportIssues() } label: {
                            Label("\(library.importIssues.count) 个项目未导入", systemImage: "exclamationmark.triangle")
                        }
                        .buttonStyle(.plain).font(.atelier(.label)).foregroundColor(AtelierPalette.attention)
                        .help(library.importIssues.joined(separator: "\n"))
                    }
                }.padding(.horizontal, 10)
            }.padding(.horizontal, 10).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
        }.background(AtelierPalette.chrome)
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 2) {
                Menu(library.sortDimension.title) {
                    Picker("排序", selection: $library.sortDimension) {
                        ForEach(PhotoSortDimension.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.inline).labelsHidden()
                }.menuStyle(.borderlessButton).tint(AtelierPalette.ink).fixedSize().accessibilityLabel("排序")
                IconButton(library.sortAscending ? "arrow.up" : "arrow.down",
                           library.sortAscending ? "升序，点击改为降序" : "降序，点击改为升序", isOn: false) {
                    library.sortAscending.toggle()
                }
            }
            Spacer()
            if library.autoCullBusy {
                ProgressView(value: library.autoCullProgress).frame(width: 90)
                Button("取消自动挑图") { model.cancelAutoCull() }
            } else {
                Button("自动挑图") { model.runAutoCull() }
                    .disabled(library.photos.isEmpty || library.scanning || model.batchRunning)
                    .help("按清晰度、曝光和闭眼给出星级与废片建议；原片不变")
            }
            Image(systemName: "photo").font(.atelierIcon(.arrow)).foregroundColor(AtelierPalette.muted)
            SliderTrack(value: Binding(get: { Double(interface.tileWidth) }, set: { interface.tileWidth = $0 }),
                        range: 130...360, isActive: sizing).frame(width: 90, height: 26).onHover { sizing = $0 }
                .help("缩略图大小").accessibilityElement().accessibilityLabel("缩略图大小")
                .accessibilityAdjustableAction { direction in
                    interface.tileWidth = min(360, max(130, interface.tileWidth + (direction == .increment ? 30 : -30)))
                }
        }
        .font(.atelier(.label)).padding(.horizontal, 18).frame(height: 42)
    }

    @ViewBuilder private var photos: some View {
        if library.scanning {
            ProgressView("正在读取照片…").controlSize(.small)
        } else if library.photos.isEmpty {
            EmptyMessage(showsName: true, title: "打开照片，开始挑选", detail: "选择一个文件夹，或把照片拖到这里。原片不会被改动。",
                         action: "打开照片…") { model.chooseInput() }
        } else if model.visiblePhotos.isEmpty {
            EmptyMessage(title: "没有符合条件的照片", detail: "当前只显示“\(library.cullFilter.title)”。", action: "显示全部") {
                model.setCullFilter(.all)
            }
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: interface.tileWidth), spacing: 14)], spacing: 14) {
                        ForEach(model.visiblePhotos) { item in
                            PhotoTile(item: item, image: library.thumbnails[item.id],
                                      isPrimary: library.selectedID == item.id,
                                      isSelected: library.selectedIDs.contains(item.id),
                                      load: { model.loadThumbnail(item) })
                                // Both at once: a click must not wait for a second one.
                                .onTapGesture { model.handlePhotoClick(item) }
                                .simultaneousGesture(TapGesture(count: 2).onEnded { interface.workspace = .edit })
                                .contextMenu { PhotoMarkMenu(model: model, item: item) }
                                .id(item.id)
                        }
                    }.padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 18)
                }
                .onAppear { proxy.scrollTo(library.selectedID) }
                .onChange(of: library.selectedID) { proxy.scrollTo($0) }
            }
        }
    }

    private var marksBar: some View {
        HStack(spacing: 14) {
            Text(library.selectedIDs.count > 1 ? "已选 \(library.selectedIDs.count) 张"
                 : model.selectedPhoto?.url.lastPathComponent ?? "未选照片")
                .font(.atelier(.label)).foregroundColor(AtelierPalette.inkSoft).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            MarkControls(model: model, library: library)
            HStack(spacing: 8) {
                if library.selectedIDs.count > 1 { Button("同步调整…") { model.showSelectiveSyncSheet = true } }
                Button("修这张") { interface.workspace = .edit }
                    .buttonStyle(FlatButtonStyle(isProminent: true)).disabled(library.selectedID == nil)
            }.frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 18).frame(height: 48).background(AtelierPalette.chrome)
    }

}

private struct CullFolderOptions: View {
    let model: AppModel
    @ObservedObject var delivery: DeliveryStore

    var body: some View {
        Toggle("包含子文件夹", isOn: $delivery.exportSettings.recursive)
            .toggleStyle(AtelierToggle(.checkbox)).disabled(delivery.batchRunning)
    }
}
