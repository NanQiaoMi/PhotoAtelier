import AppKit
import PhotoCore
import SwiftUI

/// The photo list with its filters. Used as a sidebar.
struct LibrarySidebar: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                SectionLabel(title: "照片资料库")
                Spacer(minLength: 4)
                ForEach(PhotoLibraryLayout.allCases) { layout in
                    Button {
                        model.libraryLayout = layout
                    } label: {
                        Image(systemName: layout == .list ? "list.bullet" : "square.grid.2x2")
                            .font(.atelier(.label, weight: .medium))
                            .frame(width: 20, height: 18)
                            .foregroundColor(model.libraryLayout == layout
                                             ? AtelierPalette.accent : AtelierPalette.muted)
                            .background(RoundedRectangle(cornerRadius: AtelierRadius.small)
                                .fill(model.libraryLayout == layout
                                      ? AtelierPalette.accent.opacity(0.14) : Color.clear))
                    }
                    .buttonStyle(.plain)
                    .help("切换到\(layout.title)视图")
                    .accessibilityLabel("\(layout.title)视图")
                }
                Text(String(format: "%02d", model.photos.count)).font(.atelier(.body, design: .monospaced))
                    .foregroundColor(AtelierPalette.muted)
            }.padding(.horizontal, 18).padding(.top, 23)
            cullingControls
            librarySortControls
            if let root = model.inputRoot {
                HStack(spacing: 6) {
                    Label(root.lastPathComponent, systemImage: "folder.fill")
                        .font(.atelier(.heading)).lineLimit(1).help(root.path)
                        .foregroundColor(AtelierPalette.ink)
                    if model.tetheredState.isWatching {
                        Circle().fill(Color.green).frame(width: 6, height: 6)
                        Text("联机").font(.atelier(.caption, weight: .bold)).foregroundColor(.green)
                    }
                }
                .padding(.horizontal, 18).padding(.top, 17)
            } else {
                HStack(spacing: 6) {
                    Text("尚未选择文件夹").font(.atelier(.body)).foregroundColor(AtelierPalette.muted)
                    if model.tetheredState.isWatching {
                        Circle().fill(Color.green).frame(width: 6, height: 6)
                        Text("联机中").font(.atelier(.caption, weight: .bold)).foregroundColor(.green)
                    }
                }
                .padding(.horizontal, 18).padding(.top, 17)
            }
            if !model.importIssues.isEmpty {
                Button { model.reviewImportIssues() } label: {
                    Label("\(model.importIssues.count) 个项目未导入", systemImage: "exclamationmark.triangle")
                        .font(.atelier(.label)).foregroundColor(AtelierPalette.attention)
                }.buttonStyle(.plain).padding(.horizontal, 18).padding(.top, 9)
                    .help(model.importIssues.joined(separator: "\n"))
            }
            Toggle("包含子文件夹", isOn: $model.exportSettings.recursive)
                .font(.atelier(.body)).toggleStyle(.checkbox).foregroundColor(AtelierPalette.muted)
                .disabled(model.batchRunning).padding(.horizontal, 18).padding(.top, 12).padding(.bottom, 18)
            Rectangle().fill(AtelierPalette.line).frame(height: 1)
            if model.scanning {
                Spacer(); ProgressView().controlSize(.small).frame(maxWidth: .infinity); Spacer()
            } else if model.photos.isEmpty {
                VStack(spacing: 13) {
                    Image(systemName: "photo.stack").font(.atelier(.icon, weight: .ultraLight))
                    Text("让照片在这里相遇")
                        .font(.atelier(.heading))
                    Text("JPEG · PNG · TIFF · HEIC · WebP\nAVIF · RAW · 也可拖入照片或文件夹")
                        .font(.atelier(.label)).multilineTextAlignment(.center).lineSpacing(5)
                }.foregroundColor(AtelierPalette.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.visiblePhotos.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "line.3.horizontal.decrease.circle").font(.atelier(.icon, weight: .ultraLight))
                    Text("当前筛选「\(model.cullFilter.title)」下没有照片").font(.atelier(.body))
                    Button("显示全部照片") { model.setCullFilter(.all) }
                        .font(.atelier(.label)).buttonStyle(.plain).foregroundColor(AtelierPalette.accent)
                }.foregroundColor(AtelierPalette.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                if model.libraryLayout == .list { libraryPhotoList } else { libraryPhotoGrid }
            }
            VStack(alignment: .leading, spacing: 8) {
                Label("本机处理 · 原片保护", systemImage: "lock.shield")
                    .font(.atelier(.label, weight: .medium)).foregroundColor(AtelierPalette.accent.opacity(0.85))
                Text("自动方案逐张分析后处理。\n支持保留个人微调与局部蒙版。")
                    .font(.atelier(.caption)).foregroundColor(AtelierPalette.muted).lineSpacing(5)
            }.padding(17).frame(maxWidth: .infinity, alignment: .leading).background(AtelierPalette.well)
        }.background(AtelierPalette.panel.opacity(0.5))
    }

    private var libraryPhotoList: some View {
        let items = model.visiblePhotos
        return ScrollView {
            LazyVStack(spacing: 5) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    PhotoRow(model: model, item: item, index: index)
                }
            }.padding(9)
        }
    }

    private var libraryPhotoGrid: some View {
        let items = model.visiblePhotos
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6),
                            count: model.gridColumnCount)
        return ScrollView {
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    PhotoCard(model: model, item: item, index: index)
                }
            }.padding(9)
        }
    }

    /// Sidebar culling filter + heuristic auto-cull trigger. Ratings/rejections
    /// are session-only state and never recipe data.
    private var cullingControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("筛选", selection: Binding(get: { model.cullFilter },
                                             set: { model.setCullFilter($0) })) {
                ForEach(PhotoCullFilter.allCases) { filter in
                    Text(filter.title).tag(filter)
                }
            }.pickerStyle(.segmented).labelsHidden().controlSize(.small)
                .help("按本地索引内的评级/废片/自动挑图建议筛选列表（不写配方，原片完全不变）")
            HStack(spacing: 8) {
                if model.autoCullBusy {
                    Button("取消自动挑图") { model.cancelAutoCull() }
                        .font(.atelier(.label)).buttonStyle(.plain)
                        .foregroundColor(AtelierPalette.accent)
                    ProgressView(value: model.autoCullProgress)
                        .progressViewStyle(.linear).frame(maxWidth: 84)
                } else {
                    Button("自动挑图") { model.runAutoCull() }
                        .font(.atelier(.label)).buttonStyle(.bordered)
                        .disabled(model.photos.isEmpty || model.scanning || model.batchRunning)
                        .help("启发式分析清晰度/曝光/闭眼并填入星级与废片建议；持久化至本地索引，原片完全不变。")
                }
                Spacer(minLength: 0)
            }
        }.padding(.horizontal, 18).padding(.top, 12).padding(.bottom, 2)
    }

    /// G-03 排序控件：六维排序键、升降序切换与网格列数。
    /// 修改排序只影响展示顺序，不改变当前选中照片或多选集合。
    private var librarySortControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Picker("排序", selection: $model.sortDimension) {
                    ForEach(PhotoSortDimension.allCases) { dimension in
                        Text(dimension.title).tag(dimension)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .controlSize(.small)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help("按当前维度排序资料库（会话状态，不写入配方）")

                Button {
                    model.sortAscending.toggle()
                } label: {
                    Image(systemName: model.sortAscending ? "arrow.up" : "arrow.down")
                        .font(.atelier(.label, weight: .semibold))
                        .frame(width: 22, height: 18)
                        .foregroundColor(AtelierPalette.accent)
                        .background(RoundedRectangle(cornerRadius: AtelierRadius.small)
                            .fill(AtelierPalette.accent.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .help(model.sortAscending ? "当前升序，点击切换为降序" : "当前降序，点击切换为升序")
            }
            if model.libraryLayout == .grid {
                Stepper(value: $model.gridColumnCount, in: 2...6) {
                    Text("网格 \(model.gridColumnCount) 列")
                        .font(.atelier(.caption))
                        .foregroundColor(AtelierPalette.muted)
                }
                .controlSize(.small)
            }
        }.padding(.horizontal, 18).padding(.top, 7)
    }
}

struct SectionLabel: View {
    let title: String
    var body: some View {
        Text(title).font(.atelier(.label, weight: .semibold)).tracking(1).foregroundColor(AtelierPalette.inkSoft)
    }
}

/// Preview-toolbar rating controls (keyboard shortcuts Option+1–5 / Option+X,
/// deliberately modified so plain digits/x still type into text fields).
struct RatingControls: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 4) {
            Rectangle().fill(AtelierPalette.line).frame(width: 1, height: 12)
            if model.selectedIDs.count > 1 {
                Text("\(model.selectedIDs.count)项")
                    .font(.atelier(.caption, weight: .semibold, design: .monospaced))
                    .foregroundColor(AtelierPalette.accent)
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(AtelierPalette.accent.opacity(0.15))
                    .clipShape(Capsule())

                Button {
                    model.showSelectiveSyncSheet = true
                } label: {
                    HStack(spacing: 2) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                        Text("同步")
                    }
                    .font(.atelier(.caption, weight: .semibold))
                    .foregroundColor(AtelierPalette.accent)
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(AtelierPalette.accent.opacity(0.15))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("选择性同步当前调整参数至已选的 \(model.selectedIDs.count) 张照片 (Shift+Cmd+S)")
            }
            ForEach(1...5, id: \.self) { star in
                Button {
                    model.rateSelectedPhoto(star)
                } label: {
                    Image(systemName: (model.selectedPhoto?.rating ?? 0) >= star ? "star.fill" : "star")
                        .font(.atelier(.caption))
                        .foregroundColor((model.selectedPhoto?.rating ?? 0) >= star
                                         ? .yellow.opacity(0.9) : AtelierPalette.muted)
                }.buttonStyle(.plain)
                    .keyboardShortcut(KeyEquivalent(Character("\(star)")), modifiers: [.option])
                    .disabled(model.selectedPhoto == nil && model.selectedIDs.isEmpty)
                    .help("\(star) 星（快捷键 Option+\(star)；持久化至本地索引，原片完全不变）")
            }
            Button {
                model.toggleSelectedRejection()
            } label: {
                Image(systemName: model.selectedPhoto?.isRejected == true
                      ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                    .font(.atelier(.caption))
                    .foregroundColor(model.selectedPhoto?.isRejected == true
                                     ? .red.opacity(0.9) : AtelierPalette.muted)
            }.buttonStyle(.plain)
                .keyboardShortcut("x", modifiers: [.option])
                .disabled(model.selectedPhoto == nil && model.selectedIDs.isEmpty)
                .help("切换废片标记（快捷键 Option+X；持久化至本地索引，导出可跳过废片）")
            Button {
                model.toggleSelectedPhotoFlags()
            } label: {
                Image(systemName: model.selectedPhotosAreFlagged ? "flag.fill" : "flag")
                    .font(.atelier(.caption))
                    .foregroundColor(model.selectedPhotosAreFlagged
                                     ? .orange.opacity(0.9) : AtelierPalette.muted)
            }.buttonStyle(.plain)
                .disabled(model.selectedPhoto == nil && model.selectedIDs.isEmpty)
                .help("切换旗标（保存在本机，不写入配方或原图）")
            Menu {
                Button("清除色标") {
                    model.setColorLabelForSelection(.none)
                }
                Divider()
                ForEach(PhotoColorLabel.allCases.filter { $0 != .none }) { label in
                    Button(PhotoMarks.menuTitle(label,
                                               current: model.selectedPhotosColorLabel)) {
                        model.setColorLabelForSelection(label)
                    }
                }
            } label: {
                HStack(spacing: 2) {
                    Circle()
                        .fill(model.selectedPhotosColorLabel == .none
                              ? AtelierPalette.muted.opacity(0.45)
                              : PhotoMarks.color(model.selectedPhotosColorLabel))
                        .frame(width: 5, height: 5)
                    Image(systemName: "tag")
                        .font(.atelier(.caption))
                }
                .foregroundColor(AtelierPalette.muted)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(model.selectedPhoto == nil && model.selectedIDs.isEmpty)
            .help("设置色标（保存在本机，不写入配方或原图）")
        }
    }
}

/// Sidebar row with culling badges: star rating, waste mark and the heuristic
/// quality recommendation.
struct PhotoRow: View {
    @ObservedObject var model: AppModel
    let item: PhotoItem
    let index: Int

    var body: some View {
        let isPrimary = model.selectedID == item.id
        let isSelected = model.selectedIDs.contains(item.id) || isPrimary
        return Button {
            model.handlePhotoClick(item)
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: AtelierRadius.small).fill(Color.black.opacity(0.3))
                    if let image = model.thumbnails[item.id] {
                        Image(nsImage: image).resizable().scaledToFill()
                            .frame(width: 47, height: 47).clipped()
                    } else {
                        Image(systemName: "photo").foregroundColor(AtelierPalette.muted)
                    }
                }.frame(width: 47, height: 47).clipShape(RoundedRectangle(cornerRadius: AtelierRadius.small))
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Text(item.url.deletingPathExtension().lastPathComponent)
                            .font(.atelier(.body, weight: .medium)).lineLimit(1)
                        if item.colorLabel != .none {
                            Circle()
                                .fill(PhotoMarks.color(item.colorLabel))
                                .frame(width: 6, height: 6)
                                .help("色标：\(item.colorLabel.title)")
                        }
                        if item.isFlagged {
                            Image(systemName: "flag.fill")
                                .font(.atelier(.micro, weight: .semibold))
                                .foregroundColor(AtelierPalette.attention)
                                .help("已添加旗标")
                        }
                        if item.isRejected {
                            Text("废片")
                                .font(.atelier(.micro, weight: .bold))
                                .foregroundColor(AtelierPalette.danger)
                                .padding(.horizontal, 4).padding(.vertical, 1)
                                .background(Color.red.opacity(0.16))
                                .clipShape(Capsule())
                        }
                    }
                    HStack(spacing: 5) {
                        Text(PhotoMarks.stars(item.rating))
                            .font(.atelier(.micro, design: .monospaced))
                            .foregroundColor(item.rating > 0 ? .yellow.opacity(0.9)
                                             : AtelierPalette.muted.opacity(0.45))
                        if let recommendation = item.qualityRecommendation {
                            Text(recommendation.title)
                                .font(.atelier(.micro))
                                .foregroundColor(PhotoMarks.qualityColor(recommendation))
                        }
                        Text("\(String(format: "%02d", index + 1)) · \(item.url.pathExtension.uppercased())")
                            .font(.atelier(.micro, design: .monospaced))
                            .foregroundColor(AtelierPalette.muted)
                    }
                    if !item.virtualCopies.isEmpty {
                        HStack(spacing: 3) {
                            Button {
                                model.selectVirtualCopy(nil, for: item.id)
                            } label: {
                                Text("主")
                                    .font(.atelier(.micro, weight: item.activeCopyID == nil ? .bold : .regular))
                                    .foregroundColor(item.activeCopyID == nil ? .white : AtelierPalette.muted)
                                    .padding(.horizontal, 4).padding(.vertical, 1)
                                    .background(item.activeCopyID == nil ? AtelierPalette.accent.opacity(0.4) : AtelierPalette.raised)
                                    .clipShape(RoundedRectangle(cornerRadius: AtelierRadius.small))
                            }.buttonStyle(.plain)

                            ForEach(item.virtualCopies) { copy in
                                Button {
                                    model.selectVirtualCopy(copy.id, for: item.id)
                                } label: {
                                    Text(copy.name)
                                        .font(.atelier(.micro, weight: item.activeCopyID == copy.id ? .bold : .regular))
                                        .foregroundColor(item.activeCopyID == copy.id ? .white : AtelierPalette.muted)
                                        .lineLimit(1)
                                        .padding(.horizontal, 4).padding(.vertical, 1)
                                        .background(item.activeCopyID == copy.id ? Color.cyan.opacity(0.4) : AtelierPalette.raised)
                                        .clipShape(RoundedRectangle(cornerRadius: AtelierRadius.small))
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
                if isPrimary {
                    Circle().fill(AtelierPalette.accent).frame(width: 5, height: 5)
                } else if isSelected {
                    Circle().strokeBorder(AtelierPalette.accent, lineWidth: 1.5).frame(width: 5, height: 5)
                }
            }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
                .background(isSelected ? AtelierPalette.raised : .clear)
                .clipShape(RoundedRectangle(cornerRadius: AtelierRadius.medium))
        }.buttonStyle(.plain).onAppear { model.loadThumbnail(item) }
        .contextMenu {
            PhotoMarkMenu(model: model, item: item)
            Divider()
            Button("新建虚拟副本 (⌘N)") {
                model.createVirtualCopy(for: item.id)
            }
            if !item.virtualCopies.isEmpty {
                Menu("切换版本 (\(item.activeCopy?.name ?? "主版本"))") {
                    Button(item.activeCopyID == nil ? "✓ 主版本 (原图)" : "主版本 (原图)") {
                        model.selectVirtualCopy(nil, for: item.id)
                    }
                    Divider()
                    ForEach(item.virtualCopies) { copy in
                        Button(item.activeCopyID == copy.id ? "✓ \(copy.name)" : copy.name) {
                            model.selectVirtualCopy(copy.id, for: item.id)
                        }
                    }
                }
            }
            if let activeID = item.activeCopyID {
                Button("复制当前副本为新版本") {
                    model.duplicateVirtualCopy(activeID, for: item.id)
                }
                Button("重命名当前副本…") {
                    model.promptRenameActiveVirtualCopy(for: item.id)
                }
                Button("删除当前虚拟副本", role: .destructive) {
                    model.deleteVirtualCopy(activeID, for: item.id)
                }
            }

            Divider()

            Button("复制调整参数 (Cmd+Shift+C)") {
                model.copyAdjustments()
            }
            Button("粘贴调整参数 (Cmd+Shift+V)") {
                model.pasteAdjustments()
            }
            .disabled(model.copiedAdjustments == nil)

            if model.selectedIDs.count > 1 {
                Divider()
                Button("选择性同步到已选 \(model.selectedIDs.count) 张照片… (Shift+Cmd+S)") {
                    model.showSelectiveSyncSheet = true
                }
            }
        }
    }
}

/// Grid card.
struct PhotoCard: View {
    @ObservedObject var model: AppModel
    let item: PhotoItem
    let index: Int

    var body: some View {
        let isPrimary = model.selectedID == item.id
        let isSelected = model.selectedIDs.contains(item.id) || isPrimary
        let name = item.url.deletingPathExtension().lastPathComponent
        return Button {
            model.handlePhotoClick(item)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                RoundedRectangle(cornerRadius: AtelierRadius.small)
                    .fill(Color.black.opacity(0.32))
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        if let image = model.thumbnails[item.id] {
                            Image(nsImage: image).resizable().scaledToFill()
                        } else {
                            Image(systemName: "photo")
                                .font(.atelier(.title, weight: .ultraLight))
                                .foregroundColor(AtelierPalette.muted)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: AtelierRadius.small))
                    .overlay(alignment: .topTrailing) {
                        HStack(spacing: 3) {
                            if item.isFlagged {
                                Image(systemName: "flag.fill")
                                    .font(.atelier(.micro, weight: .bold))
                                    .foregroundColor(AtelierPalette.attention)
                            }
                            if item.isRejected {
                                Text("废")
                                    .font(.atelier(.micro, weight: .bold))
                                    .foregroundColor(AtelierPalette.danger)
                                    .padding(.horizontal, 2)
                                    .background(Color.red.opacity(0.2))
                                    .clipShape(Capsule())
                            }
                        }.padding(3)
                    }
                    .overlay {
                        if isSelected {
                            RoundedRectangle(cornerRadius: AtelierRadius.small)
                                .strokeBorder(AtelierPalette.accent,
                                              lineWidth: isPrimary ? 2 : 1.2)
                        }
                    }
                Text(name)
                    .font(.atelier(.caption, weight: .medium))
                    .lineLimit(1)
                    .foregroundColor(AtelierPalette.ink)
                HStack(spacing: 3) {
                    Text(item.rating > 0 ? "★\(item.rating)" : "☆")
                        .font(.atelier(.micro, design: .monospaced))
                        .foregroundColor(item.rating > 0
                                         ? .yellow.opacity(0.9) : AtelierPalette.muted.opacity(0.5))
                    Spacer(minLength: 0)
                    if item.colorLabel != .none {
                        Circle()
                            .fill(PhotoMarks.color(item.colorLabel))
                            .frame(width: 6, height: 6)
                    }
                    if item.isFlagged {
                        Image(systemName: "flag.fill")
                            .font(.atelier(.micro, weight: .semibold))
                            .foregroundColor(AtelierPalette.attention)
                    }
                }
            }
            .padding(5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? AtelierPalette.raised : AtelierPalette.well)
            .clipShape(RoundedRectangle(cornerRadius: AtelierRadius.medium))
        }
        .buttonStyle(.plain)
        .onAppear { model.loadThumbnail(item) }
        .contextMenu { PhotoMarkMenu(model: model, item: item) }
        .help(item.relativePath)
        .accessibilityLabel("第 \(index + 1) 张，\(name)")
    }
}

/// Marks a photo from its context menu.
struct PhotoMarkMenu: View {
    @ObservedObject var model: AppModel
    let item: PhotoItem

    var body: some View {
        Menu("色标") {
            ForEach(PhotoColorLabel.allCases) { label in
                Button(PhotoMarks.menuTitle(label,
                                           current: item.colorLabel)) {
                    model.setPhotoColorLabel(label, for: item.id)
                }
            }
        }
        Button(item.isFlagged ? "取消旗标" : "添加旗标") {
            model.togglePhotoFlag(for: item.id)
        }
        Menu("评级") {
            Button("清除星级") {
                model.ratePhoto(0, for: item.id)
            }
            Divider()
            ForEach(1...5, id: \.self) { star in
                Button((item.rating == star ? "✓ " : "") + "\(star) 星") {
                    model.ratePhoto(star, for: item.id)
                }
            }
        }
        Button(item.isRejected ? "取消废片标记" : "标记为废片") {
            model.toggleRejection(for: item.id)
        }
    }
}

enum PhotoMarks {
    static func menuTitle(_ label: PhotoColorLabel,
                                     current: PhotoColorLabel) -> String {
        let check = label == current ? "✓ " : ""
        return label == .none ? check + "清除色标" : check + "● " + label.title
    }

    static func color(_ label: PhotoColorLabel) -> Color {
        switch label {
        case .none: return AtelierPalette.muted
        case .red: return .red
        case .orange: return .orange
        case .yellow: return .yellow
        case .green: return .green
        case .blue: return .blue
        case .purple: return .purple
        case .gray: return .gray
        }
    }

    static func stars(_ rating: Int) -> String {
        String(repeating: "★", count: rating) + String(repeating: "☆", count: max(0, 5 - rating))
    }

    static func qualityColor(_ recommendation: QualityRecommendation) -> Color {
        switch recommendation {
        case .keep: return AtelierPalette.accent
        case .review: return .orange.opacity(0.9)
        case .reject: return .red.opacity(0.9)
        }
    }
}
