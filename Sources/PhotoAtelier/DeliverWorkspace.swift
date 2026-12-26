import PhotoCore
import SwiftUI

/// Handing photos over: what will be exported in the middle, how on the right.
struct DeliverWorkspace: View {
    let model: AppModel
    @ObservedObject var interface: InterfaceStore
    @ObservedObject var library: LibraryStore
    @ObservedObject var delivery: DeliveryStore
    @State private var split = 0.5

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 160)
            Rectangle().fill(AtelierPalette.line).frame(width: 1)
            VStack(spacing: 0) {
                if interface.deliveryPage == .export {
                    exportList.frame(maxWidth: .infinity, maxHeight: .infinity)
                    ExportBar(model: model, delivery: delivery, library: library)
                } else {
                    PhotoCanvas(model: model, compare: false, split: $split, showsMasks: false)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    Filmstrip(model: model, library: library)
                }
            }
            Rectangle().fill(AtelierPalette.line).frame(width: 1)
            ScrollView {
                Group {
                    if interface.deliveryPage == .export { ExportInspector(model: model) }
                    else { IDPhotoPanel(model: model) }
                }.padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 32)
            }
            .id(interface.deliveryPage)
            .disabled(delivery.batchRunning).frame(width: 316).background(AtelierPalette.panel)
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(DeliveryPage.allCases) { page in
                let isSelected = interface.deliveryPage == page
                Button { interface.deliveryPage = page } label: {
                    Label(page.title, systemImage: page.icon).font(.atelier(.body))
                        .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: AtelierRadius.medium)
                            .fill(isSelected ? AtelierPalette.raised : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(isSelected ? .isSelected : [])
            }
            Spacer()
        }.padding(12).background(AtelierPalette.panel)
    }

    @ViewBuilder private var exportList: some View {
        if library.photos.isEmpty {
            Text("还没有照片。打开照片后，这里会列出要导出的内容。")
                .font(.atelier(.body)).foregroundColor(AtelierPalette.muted)
        } else {
            // The batch covers the whole folder, whatever the filter shows.
            let options = delivery.exportSelectionOptions
            let included = library.photos.filter { PhotoSelection.shouldExport($0, options: options) }
            let skipped = library.photos.count - included.count
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("将导出 \(included.count) 张").font(.atelier(.heading, weight: .semibold))
                    if skipped > 0 {
                        Text("跳过 \(skipped) 张").font(.atelier(.body)).foregroundColor(AtelierPalette.muted)
                    }
                }.padding(.horizontal, 14).frame(height: 44)
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], spacing: 8) {
                        ForEach(library.photos) { item in
                            let isIncluded = PhotoSelection.shouldExport(item, options: options)
                            PhotoTile(item: item, image: library.thumbnails[item.id],
                                      isPrimary: library.selectedID == item.id,
                                      isSelected: library.selectedIDs.contains(item.id),
                                      note: isIncluded ? nil : "跳过",
                                      load: { model.loadThumbnail(item) })
                                .opacity(isIncluded ? 1 : 0.55)
                                .onTapGesture { model.handlePhotoClick(item) }
                                .contextMenu { PhotoMarkMenu(model: model, item: item) }
                        }
                    }.padding(.horizontal, 14).padding(.bottom, 14)
                }
            }
        }
    }
}

/// Starts the export and shows how far it is.
private struct ExportBar: View {
    let model: AppModel
    @ObservedObject var delivery: DeliveryStore
    @ObservedObject var library: LibraryStore
    @State private var showsLog = false

    private var canStart: Bool {
        !library.photos.isEmpty && !model.previewBusy && !library.scanning && !model.lutLibraryBusy
            && !(model.automaticRecipe != nil && model.analysisBusy)
    }

    var body: some View {
        HStack(spacing: 12) {
            if delivery.batchRunning {
                ProgressView(value: model.progress).frame(width: 180)
                Text("\(delivery.processed) / \(library.photos.count)　\(delivery.currentFile)")
                    .font(.atelier(.label)).foregroundColor(AtelierPalette.muted).monospacedDigit().lineLimit(1)
                Spacer()
                Button("停止") { model.cancelBatch() }.help("已完成的照片会保留")
            } else {
                Text(delivery.lastManifest == nil ? delivery.outputRoot.map { "保存到 \($0.lastPathComponent)" } ?? "开始时会先选择保存位置"
                     : "上次：成功 \(delivery.succeeded)，跳过 \(delivery.skipped)，失败 \(delivery.failed)")
                    .font(.atelier(.label)).foregroundColor(delivery.failed > 0 ? AtelierPalette.attention : AtelierPalette.muted)
                    .lineLimit(1)
                if !delivery.batchMessages.isEmpty { Button("记录") { showsLog = true } }
                Spacer()
                Button("导出") { model.startBatch() }
                    .buttonStyle(FlatButtonStyle(isProminent: true)).disabled(!canStart)
            }
        }
        .padding(.horizontal, 14).frame(height: 48).background(AtelierPalette.panel)
        .popover(isPresented: $showsLog) {
            ScrollView {
                Text(delivery.batchMessages.joined(separator: "\n\n")).font(.atelier(.label)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }.frame(width: 460, height: 320)
        }
    }
}
