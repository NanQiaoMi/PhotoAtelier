import AppKit
import PhotoCore
import SwiftUI

/// Starts the batch export and shows its progress.
struct BatchBar: View {
    @ObservedObject var model: AppModel
    var onStart: () -> Void = {}

    private var summary: String {
        guard !model.photos.isEmpty else { return "准备好你的下一组作品" }
        let count = model.photos.filter {
            PhotoSelection.shouldExport($0, options: model.exportSelectionOptions)
        }.count
        let photos = count == model.photos.count ? "全部 \(count) 张照片" : "其中 \(count) 张照片"
        return model.automaticRecipe == nil ? "将当前配方应用于\(photos)" : "逐张分析并处理\(photos)"
    }

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(AtelierPalette.line).frame(height: 1)
            HStack(spacing: 16) {
                if model.batchRunning {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(model.currentFile).font(.atelier(.label)).lineLimit(1)
                        ProgressView(value: model.progress).progressViewStyle(.linear).frame(maxWidth: 210)
                    }
                    Text("\(model.processed) / \(model.photos.count)").font(.atelier(.label, design: .monospaced)).foregroundColor(AtelierPalette.muted)
                    Spacer()
                    Button("安全取消") { model.cancelBatch() }.font(.atelier(.body)).buttonStyle(.bordered)
                } else {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(summary)
                            .font(.atelier(.body, weight: .medium))
                        Text("\(model.exportSettings.format.title)  ·  \(model.exportSettings.colorSpace.title)  ·  独立目录导出")
                            .font(.atelier(.caption)).foregroundColor(AtelierPalette.muted)
                        if model.skipped > 0 {
                            Text("上次跳过 \(model.skipped) 张（废片/未评级，见批次清单）")
                                .font(.atelier(.caption)).foregroundColor(AtelierPalette.attention)
                        }
                    }
                    Spacer(minLength: 4)
                    Button { onStart(); model.startBatch() } label: {
                        HStack(spacing: 8) {
                            Text("批量导出"); Image(systemName: "arrow.up.right")
                        }.font(.atelier(.heading, weight: .semibold)).padding(.horizontal, 19).padding(.vertical, 12)
                            .foregroundColor(AtelierPalette.background).background(AtelierPalette.accent)
                            .clipShape(RoundedRectangle(cornerRadius: AtelierRadius.medium))
                    }.buttonStyle(.plain).disabled(model.photos.isEmpty || model.previewBusy || model.scanning || model.lutLibraryBusy || (model.automaticRecipe != nil && model.analysisBusy))
                }
            }.padding(.horizontal, 22).frame(height: 77)
        }.background(AtelierPalette.panel)
    }
}

struct StatusBar: View {
    @ObservedObject var model: AppModel
    @State private var showLog = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: model.batchRunning ? "circle.dotted" : "circle.fill").font(.atelier(.micro)).foregroundColor(AtelierPalette.accent)
            Text(model.status).font(.atelier(.caption)).foregroundColor(AtelierPalette.muted).lineLimit(1)
            Spacer()
            if !model.batchMessages.isEmpty {
                Button("查看记录") { showLog = true }.buttonStyle(.plain).font(.atelier(.caption)).foregroundColor(AtelierPalette.accent)
            }
            if model.outputRoot != nil {
                Button { model.revealOutput() } label: { Image(systemName: "folder") }.buttonStyle(.plain).foregroundColor(AtelierPalette.muted)
            }
            Text("LOCAL ONLY").font(.atelier(.micro, design: .monospaced)).tracking(1).foregroundColor(AtelierPalette.muted)
        }.padding(.horizontal, 18).frame(height: 29).background(AtelierPalette.well)
            .sheet(isPresented: $showLog) { logSheet }
    }

    private var logSheet: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("批量处理记录").font(.atelier(.title))
                Spacer(); Button("完成") { showLog = false }
            }
            ScrollView {
                Text(model.batchMessages.joined(separator: "\n\n"))
                    .font(.atelier(.body, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
        }.padding(24).frame(width: 650, height: 470)
    }
}
