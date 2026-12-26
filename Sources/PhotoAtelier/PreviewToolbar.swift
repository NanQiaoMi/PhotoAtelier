import AppKit
import PhotoCore
import SwiftUI

struct HistoryPopoverView: View {
    @ObservedObject var model: AppModel
    @Binding var isPresented: Bool

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("编辑历史记录", systemImage: "clock.arrow.circlepath")
                    .font(.atelier(.body, weight: .semibold))
                    .foregroundColor(AtelierPalette.ink)
                Spacer()
                Text("\(model.historyEntries.count) 步")
                    .font(.atelier(.caption, design: .monospaced))
                    .foregroundColor(AtelierPalette.muted)
            }
            .padding(.horizontal, 10)
            .padding(.top, 10)

            Divider().background(AtelierPalette.line)

            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(model.historyEntries.enumerated().reversed()), id: \.offset) { index, entry in
                        let isCurrent = index == model.currentHistoryIndex
                        Button {
                            model.jumpToHistory(at: index)
                            isPresented = false
                        } label: {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(isCurrent ? AtelierPalette.accent : Color.clear)
                                    .frame(width: 5, height: 5)
                                Text("#\(index)")
                                    .font(.atelier(.caption, design: .monospaced))
                                    .foregroundColor(AtelierPalette.muted)
                                Text(entry.title)
                                    .font(.atelier(.label, weight: isCurrent ? .semibold : .regular))
                                    .foregroundColor(isCurrent ? AtelierPalette.accent : AtelierPalette.ink)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text(Self.timeFormatter.string(from: entry.timestamp))
                                    .font(.atelier(.micro, design: .monospaced))
                                    .foregroundColor(AtelierPalette.muted)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(isCurrent ? AtelierPalette.accent.opacity(0.12) : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: AtelierRadius.small))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 6)
            }
            .frame(maxHeight: 260)

            Divider().background(AtelierPalette.line)

            Text("点击任意步骤可直接跳转状态 · 原片完全不变")
                .font(.atelier(.caption))
                .foregroundColor(AtelierPalette.muted)
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
        }
        .frame(width: 250)
        .background(AtelierPalette.panel)
    }
}

struct PreviewToolbar: View {
    @ObservedObject var model: AppModel
    @Binding var compare: Bool

    var body: some View {
        HStack(spacing: 12) {
            Group {
                Circle().fill(model.selectedPhoto == nil ? AtelierPalette.muted : AtelierPalette.accent).frame(width: 5, height: 5)
                Text(model.selectedPhoto?.url.lastPathComponent ?? "照片工作台")
                    .font(.atelier(.body, weight: .medium)).lineLimit(1)

                VersionMenu(model: model)
            }

            Spacer(minLength: 0)
            if model.previewBusy { ProgressView().controlSize(.mini) }
            HistoryControls(model: model)
            CompareControls(model: model, compare: $compare)
            RatingControls(model: model)
            Text("适合窗口").font(.atelier(.caption)).foregroundColor(AtelierPalette.muted)
        }.padding(.horizontal, 22).frame(height: 47)
    }
}

/// Switches between the photo and its virtual copies.
struct VersionMenu: View {
    @ObservedObject var model: AppModel

    var body: some View {
        if let photo = model.selectedPhoto {
            Menu {
                Button(photo.activeCopyID == nil ? "✓ 主版本 (原图)" : "主版本 (原图)") {
                    model.selectVirtualCopy(nil)
                }
                if !photo.virtualCopies.isEmpty {
                    Divider()
                    ForEach(photo.virtualCopies) { copy in
                        Button(photo.activeCopyID == copy.id ? "✓ \(copy.name)" : copy.name) {
                            model.selectVirtualCopy(copy.id)
                        }
                    }
                }
                Divider()
                Button("新建虚拟副本 (⌘N)") {
                    model.createVirtualCopy()
                }
                if let activeID = photo.activeCopyID {
                    Button("复制当前副本为新版本") {
                        _ = model.duplicateVirtualCopy(activeID)
                    }
                    Button("重命名当前副本…") {
                        model.promptRenameActiveVirtualCopy()
                    }
                    Button("删除当前虚拟副本", role: .destructive) {
                        model.deleteVirtualCopy(activeID)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "square.fill.on.square.fill")
                        .font(.atelier(.caption))
                    Text(photo.activeCopy?.name ?? "主版本")
                        .font(.atelier(.label, weight: .medium))
                    Image(systemName: "chevron.down")
                        .font(.atelier(.micro))
                }
                .foregroundColor(AtelierTheme.isWorkspace ? AtelierPalette.inkSoft
                                 : photo.activeCopyID != nil ? .cyan : AtelierPalette.accent)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(photo.activeCopyID != nil ? Color.cyan.opacity(0.15) : AtelierPalette.raised)
                .clipShape(Capsule())
            }
            .menuStyle(.borderlessButton)
            .tint(AtelierTheme.isWorkspace ? AtelierPalette.inkSoft : AtelierPalette.accent)
            .fixedSize()
        }
    }
}

struct HistoryControls: View {
    @ObservedObject var model: AppModel
    @State private var showHistoryPopover = false

    var body: some View {
        Group {
            Button { model.undo() } label: {
                Label("撤销", systemImage: "arrow.uturn.backward")
                    .font(.atelier(.label))
                    .foregroundColor(model.canUndo ? AtelierPalette.accent : AtelierPalette.muted)
            }.buttonStyle(.plain).disabled(!model.canUndo || model.batchRunning).help("撤销\(model.undoTitle ?? "") ⌘Z")
            Button { model.redo() } label: {
                Label("重做", systemImage: "arrow.uturn.forward")
                    .font(.atelier(.label))
                    .foregroundColor(model.canRedo ? AtelierPalette.accent : AtelierPalette.muted)
            }.buttonStyle(.plain).disabled(!model.canRedo || model.batchRunning).help("重做\(model.redoTitle ?? "") ⇧⌘Z")
            Button { showHistoryPopover.toggle() } label: {
                Label("历史", systemImage: "clock.arrow.circlepath")
                    .font(.atelier(.label))
                    .foregroundColor(model.historyEntries.count > 1 ? AtelierPalette.accent : AtelierPalette.muted)
            }.buttonStyle(.plain)
                .disabled(model.historyEntries.isEmpty || model.batchRunning)
                .help("查看与跳转历史记录")
                .popover(isPresented: $showHistoryPopover, arrowEdge: .bottom) {
                    HistoryPopoverView(model: model, isPresented: $showHistoryPopover)
                }
        }
    }
}

/// Native-size inspection and before/after comparison.
struct CompareControls: View {
    @ObservedObject var model: AppModel
    @Binding var compare: Bool
    /// Shows symbols without text, and leaves the face tools to the bar below the canvas.
    var compact = false

    var body: some View {
        Group {
            Button { model.openNativeInspection() } label: {
                CompactLabel(title: "原尺寸检查", icon: "viewfinder", compact: compact)
                    .font(.atelier(.label)).foregroundColor(AtelierPalette.accent)
            }.buttonStyle(.plain)
                .disabled(model.afterImage == nil || model.previewBusy || model.analysisBusy || model.scanning || model.batchRunning)
            Group {
                Button { compare.toggle() } label: {
                    CompactLabel(title: compare ? model.comparisonLayout.rawValue : "对比",
                                 icon: model.comparisonLayout == .sideBySide ? "rectangle.split.2x1.fill" : "rectangle.lefthalf.inset.filled",
                                 compact: compact)
                        .font(.atelier(.label)).foregroundColor(compare ? AtelierPalette.accent : AtelierPalette.muted)
                }.buttonStyle(.plain).disabled(model.afterImage == nil || model.maskInteractionActive)
                .help("开启/关闭对比视图")

                if compare {
                    Picker("", selection: $model.comparisonLayout) {
                        ForEach(ComparisonLayout.allCases) { layout in
                            Text(layout.rawValue).tag(layout)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 88)
                    .help("切换对比呈现形式：分屏拖拽 或 左右同步并排")
                }

                Button {
                    model.holdOriginalActive.toggle()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: model.holdOriginalActive ? "eye.fill" : "eye")
                        if !compact { Text("按住看原图") }
                    }
                    .font(.atelier(.label, weight: model.holdOriginalActive ? .semibold : .regular))
                    .foregroundColor(model.holdOriginalActive ? AtelierPalette.accent : AtelierPalette.muted)
                }
                .buttonStyle(.plain)
                .disabled(model.afterImage == nil)
                .help("按住不放可临时查看整张原片，松开立即还原；也可单击切换")
                .simultaneousGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            if !model.holdOriginalActive { model.holdOriginalActive = true }
                        }
                        .onEnded { _ in
                            if model.holdOriginalActive { model.holdOriginalActive = false }
                        }
                )

                if !compact, model.portraitFaceStatus.detectedFaceCount > 0 {
                    Button {
                        model.focusOnFaceEvent += 1
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "face.dashed")
                            Text("面部特写")
                        }
                        .font(.atelier(.label, weight: .medium))
                        .foregroundColor(AtelierPalette.accent)
                    }
                    .buttonStyle(.plain)
                    .help("智能缩放并平移居中至面部（再次点击返回适合窗口）")

                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            model.showFaceLandmarksHUD.toggle()
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: model.showFaceLandmarksHUD ? "viewfinder.circle.fill" : "viewfinder.circle")
                            Text("五官定位")
                        }
                        .font(.atelier(.label, weight: model.showFaceLandmarksHUD ? .semibold : .regular))
                        .foregroundColor(model.showFaceLandmarksHUD ? AtelierPalette.accent : AtelierPalette.muted)
                    }
                    .buttonStyle(.plain)
                    .help("在画布上高亮显示 Vision 算法识别出的五官关键点与轮廓")
                }

                if model.selectedPhoto?.activeCopyID != nil && compare {
                    Picker("", selection: $model.comparisonMode) {
                        Text("比对原片").tag(ComparisonMode.original)
                        Text("比对主版本").tag(ComparisonMode.master)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 140)
                    .onChange(of: model.comparisonMode) { _ in
                        model.requestPreview(immediate: true)
                    }
                }
            }
        }
    }
}

private struct CompactLabel: View {
    let title: String
    let icon: String
    let compact: Bool

    var body: some View {
        if compact { Image(systemName: icon).accessibilityLabel(title).help(title) } else { Label(title, systemImage: icon) }
    }
}
