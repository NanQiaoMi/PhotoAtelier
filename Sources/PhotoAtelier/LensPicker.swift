import SwiftUI
import PhotoCore

struct LensPicker: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    private var matches: [LensProfileSummary] {
        let all = LensCorrection.shared.profiles
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return Array(all.prefix(100)) }
        let terms = query.lowercased().split(whereSeparator: \.isWhitespace)
        return Array(all.filter { profile in
            let text = (profile.maker + " " + profile.name).lowercased()
            return terms.allSatisfy { text.contains($0) }
        }.prefix(150))
    }

    var body: some View {
        if AtelierTheme.isWorkspace { workspaceBody } else { classicBody }
    }

    private var classicBody: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("选择镜头配置").font(.atelier(.display, weight: .medium))
                    Text(LensCorrection.shared.availabilityDescription).font(.atelier(.label)).foregroundColor(AtelierPalette.muted)
                }
                Spacer()
                Button("完成") { dismiss() }
            }
            TextField("搜索品牌、镜头型号或焦段，例如 Canon 24-70", text: $query)
                .textFieldStyle(.roundedBorder)
            Button {
                model.adjustments.lensProfileID = nil
                dismiss()
            } label: {
                Label("自动识别 · 仅在拍摄信息可靠且配置唯一时应用", systemImage: "sparkle.magnifyingglass")
                    .font(.atelier(.body)).frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.bordered)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(matches) { profile in
                        Button {
                            model.adjustments.lensProfileID = profile.id
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(profile.name).font(.atelier(.body, weight: .medium))
                                    Text("\(profile.maker)  ·  标定裁切系数 \(String(format: "%.2f", profile.cropFactor))")
                                        .font(.atelier(.caption)).foregroundColor(AtelierPalette.muted)
                                }
                                Spacer()
                                if model.adjustments.lensProfileID == profile.id {
                                    Image(systemName: "checkmark.circle.fill").foregroundColor(AtelierPalette.accent)
                                }
                            }.padding(11).frame(maxWidth: .infinity, alignment: .leading)
                                .background(AtelierPalette.raised.opacity(0.65)).clipShape(RoundedRectangle(cornerRadius: AtelierRadius.medium))
                        }.buttonStyle(.plain)
                    }
                }
            }
            Text("列表显示前 \(matches.count) 项，可搜索缩小范围。配置应与镜头和相机传感器匹配；缺少拍摄信息时请在面板中填写实际焦距与裁切系数。")
                .font(.atelier(.label)).foregroundColor(AtelierPalette.muted).lineSpacing(5)
        }.padding(24).frame(width: 600, height: 570).background(AtelierPalette.panel).preferredColorScheme(.dark)
    }
}

// MARK: - New interface

extension LensPicker {
    private var workspaceBody: some View {
        SheetFrame(title: "选择镜头", size: CGSize(width: 560, height: 600)) {
            EmptyView()
        } content: {
            VStack(spacing: 10) {
                SearchField(prompt: "品牌、型号或焦段，例如 Canon 24-70", text: $query).padding(.horizontal, 20)
                ScrollView {
                    LazyVStack(spacing: 2) {
                        if query.isEmpty {
                            row("自动识别", "按照片里的拍摄信息匹配", id: nil)
                        }
                        ForEach(matches) { profile in
                            row(profile.name, "\(profile.maker)，裁切系数 \(String(format: "%.2f", profile.cropFactor))", id: profile.id)
                        }
                        if matches.isEmpty {
                            Text(query.isEmpty ? LensCorrection.shared.availabilityDescription : "没有找到这支镜头，试试只输入焦段。")
                                .statusText().padding(.top, 40)
                        } else if query.isEmpty {
                            Text("只列出前 \(matches.count) 支，搜索可以找到其他镜头。").statusText().padding(.vertical, 12)
                        }
                    }.padding(.horizontal, 12).padding(.bottom, 12)
                }
            }
        } actions: {
            Text("裁切系数要和相机一致").font(.atelier(.label)).foregroundColor(AtelierPalette.muted)
                .help(LensCorrection.shared.availabilityDescription)
            Spacer()
            Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
        }
    }

    private func row(_ title: String, _ detail: String, id: String?) -> some View {
        let isSelected = model.adjustments.lensProfileID == id
        return NavigationRow(isSelected: isSelected) {
            model.adjustments.lensProfileID = id
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).lineLimit(1)
                    Text(detail).font(.atelier(.caption)).foregroundColor(AtelierPalette.muted).lineLimit(1)
                }
                Spacer()
                if isSelected { Image(systemName: "checkmark").font(.atelierIcon(.small)).foregroundColor(AtelierPalette.accent) }
            }.padding(.vertical, 7)
        }
    }
}
