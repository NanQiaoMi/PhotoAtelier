import PhotoCore
import SwiftUI

/// Choosing photos: large thumbnails, filters on the left, marks below.
struct CullWorkspace: View {
    let model: AppModel
    @ObservedObject var interface: InterfaceStore
    @ObservedObject var library: LibraryStore

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 200)
            Rectangle().fill(AtelierPalette.line).frame(width: 1)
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
                heading("文件夹")
                Text(library.inputRoot?.lastPathComponent ?? "尚未打开照片")
                    .font(.atelier(.body)).foregroundColor(AtelierPalette.inkSoft).lineLimit(2)
                CullFolderOptions(model: model, delivery: model.delivery)
                if !library.importIssues.isEmpty {
                    Button { model.reviewImportIssues() } label: {
                        Label("\(library.importIssues.count) 个项目未导入", systemImage: "exclamationmark.triangle")
                    }
                    .buttonStyle(.plain).font(.atelier(.label)).foregroundColor(AtelierPalette.attention)
                    .help(library.importIssues.joined(separator: "\n"))
                }
                heading("显示").padding(.top, 22)
                ForEach(PhotoCullFilter.allCases) { filter in
                    let isSelected = library.cullFilter == filter
                    Button { model.setCullFilter(filter) } label: {
                        HStack {
                            Text(filter.title)
                            Spacer()
                            Text("\(PhotoSelection.filtered(library.photos, filter: filter).count)")
                                .foregroundColor(AtelierPalette.muted).monospacedDigit()
                        }
                        .font(.atelier(.body)).padding(.horizontal, 10).frame(height: 28)
                        .background(RoundedRectangle(cornerRadius: AtelierRadius.medium)
                            .fill(isSelected ? AtelierPalette.raised : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }.background(AtelierPalette.panel)
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Text("\(model.visiblePhotos.count) 张").foregroundColor(AtelierPalette.muted).monospacedDigit()
            Spacer()
            if library.autoCullBusy {
                ProgressView(value: library.autoCullProgress).frame(width: 90)
                Button("取消自动挑图") { model.cancelAutoCull() }
            } else {
                Button("自动挑图") { model.runAutoCull() }
                    .disabled(library.photos.isEmpty || library.scanning || model.batchRunning)
                    .help("按清晰度、曝光和闭眼给出星级与废片建议；原片不变")
            }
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
            Image(systemName: "photo").font(.atelierIcon(.arrow)).foregroundColor(AtelierPalette.muted)
            Slider(value: $interface.tileWidth, in: 130...360).controlSize(.mini).frame(width: 90)
                .help("缩略图大小").accessibilityLabel("缩略图大小")
        }
        .font(.atelier(.label)).padding(.horizontal, 14).frame(height: 42)
    }

    @ViewBuilder private var photos: some View {
        if library.scanning {
            ProgressView("正在读取照片…").controlSize(.small)
        } else if library.photos.isEmpty {
            message("还没有照片", "打开一个文件夹，或把照片拖到这里。", "打开照片…") { model.chooseInput() }
        } else if model.visiblePhotos.isEmpty {
            message("没有符合条件的照片", "当前只显示“\(library.cullFilter.title)”。", "显示全部") {
                model.setCullFilter(.all)
            }
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: interface.tileWidth), spacing: 10)], spacing: 10) {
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
                    }.padding(.horizontal, 14).padding(.bottom, 14)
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
        .padding(.horizontal, 14).frame(height: 48).background(AtelierPalette.panel)
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.atelier(.caption)).foregroundColor(AtelierPalette.muted).padding(.bottom, 2)
    }

    private func message(_ title: String, _ detail: String, _ action: String,
                         perform: @escaping () -> Void) -> some View {
        VStack(spacing: 10) {
            Text(title).font(.atelier(.title, weight: .semibold))
            Text(detail).font(.atelier(.body)).foregroundColor(AtelierPalette.muted)
            Button(action, action: perform).padding(.top, 4)
        }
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
