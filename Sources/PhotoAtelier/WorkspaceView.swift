import AppKit
import PhotoCore
import SwiftUI

struct RootView: View {
    let model: AppModel
    @ObservedObject var interface: InterfaceStore

    var body: some View {
        if interface.usesWorkspaces {
            WorkspaceView(model: model, interface: interface)
        } else {
            ContentView(model: model)
        }
    }
}

/// The new interface: choose, edit and deliver, one task at a time (ADR-021).
struct WorkspaceView: View {
    let model: AppModel
    @ObservedObject var interface: InterfaceStore
    @State private var keys = WorkspaceKeyMonitor()

    var body: some View {
        VStack(spacing: 0) {
            WorkspaceTopBar(model: model, interface: interface, library: model.library, delivery: model.delivery)
            Group {
                switch interface.workspace {
                case .cull: CullWorkspace(model: model, interface: interface, library: model.library)
                case .edit: EditWorkspace(model: model, interface: interface, delivery: model.delivery)
                case .deliver: DeliverWorkspace(model: model, interface: interface, library: model.library,
                                                delivery: model.delivery)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .overlay(alignment: .bottom) { StatusToast(model: model).padding(.bottom, 100) }
        .ignoresSafeArea(.container, edges: .top)
        .background(AtelierPalette.background)
        .foregroundColor(AtelierPalette.ink)
        .tint(AtelierPalette.accent)
        .buttonStyle(FlatButtonStyle())
        .disclosureGroupStyle(FlatDisclosureStyle())
        .controlSize(.small)
        .modifier(EditorLifecycle(model: model, compare: $interface.compare, panel: interface.panel))
        .onAppear { keys.start(model: model) }
        .onDisappear { keys.stop() }
    }
}

private struct WorkspaceTopBar: View {
    let model: AppModel
    @ObservedObject var interface: InterfaceStore
    @ObservedObject var library: LibraryStore
    @ObservedObject var delivery: DeliveryStore
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                if let root = library.inputRoot {
                    Text(root.lastPathComponent).font(.atelier(.label, weight: .medium)).lineLimit(1).help(root.path)
                    Text("\(library.photos.count) 张").font(.atelier(.label)).foregroundColor(AtelierPalette.muted).fixedSize()
                } else {
                    Text("光屿").font(.atelier(.title, weight: .semibold, design: .serif))
                }
                Spacer(minLength: 0)
            }
            // Beside the window's own buttons.
            .padding(.leading, 68).frame(maxWidth: .infinity)
            HStack(spacing: 4) {
                ForEach(Workspace.allCases) { workspace in
                    let isSelected = interface.workspace == workspace
                    Button { interface.workspace = workspace } label: {
                        Text(workspace.title)
                            .font(.atelier(.heading, weight: isSelected ? .semibold : .regular))
                            .foregroundColor(isSelected ? AtelierPalette.ink : AtelierPalette.muted)
                            .frame(width: 60, height: 26)
                            .background {
                                if isSelected {
                                    RoundedRectangle(cornerRadius: AtelierRadius.large).fill(AtelierPalette.fillStrong)
                                        .matchedGeometryEffect(id: "pill", in: pill)
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }.animation(AtelierTheme.motion, value: interface.workspace)
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                if interface.workspace == .edit { HistoryButtons(model: model, editing: model.editing) }
                IconButton("folder", "打开照片…", isOn: false) { model.chooseInput() }.disabled(delivery.batchRunning)
                Menu {
                    Button("保存配方…") { model.saveRecipe() }
                    Button("载入配方…") { model.loadRecipe() }.disabled(delivery.batchRunning)
                    Button("导入 LUT…") { model.importLUT() }.disabled(delivery.batchRunning || model.lutLibraryBusy)
                    Divider()
                    Button(library.tetheredState.isWatching ? "联机拍摄（进行中）…" : "联机拍摄…") {
                        library.showTetheredSheet = true
                    }
                    Divider()
                    Button("返回旧界面") { interface.usesWorkspaces = false }
                } label: { Image(systemName: "ellipsis").foregroundColor(AtelierPalette.inkSoft) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).tint(AtelierPalette.inkSoft).frame(width: 28).help("更多")
                .accessibilityLabel("更多")
            }.frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 14).frame(height: 40).background(AtelierPalette.chrome).background(WindowButtonAlignment())
    }
}

/// Centres the window's own buttons in the top bar. An empty compact toolbar makes the
/// title bar as high as the bar. It is left out in full screen, where it would cover it.
private struct WindowButtonAlignment: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Anchor() }
    func updateNSView(_ view: NSView, context: Context) {}
    static func dismantleNSView(_ view: NSView, coordinator: ()) { (view as? Anchor)?.release() }

    private final class Anchor: NSView {
        private weak var owner: NSWindow?
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window !== owner else { return }
            release()
            owner = window
            if !window.styleMask.contains(.fullScreen) { Self.attach(to: window) }
            let center = NotificationCenter.default
            observers = [
                center.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main) {
                    ($0.object as? NSWindow)?.toolbar = nil
                },
                center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) {
                    if let window = $0.object as? NSWindow { Self.attach(to: window) }
                }
            ]
        }

        func release() {
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            owner?.toolbar = nil
            owner = nil
        }

        private static func attach(to window: NSWindow) {
            let toolbar = NSToolbar()
            toolbar.showsBaselineSeparator = false
            window.toolbar = toolbar
            window.toolbarStyle = .unifiedCompact
            window.titlebarSeparatorStyle = .none
        }
    }
}

/// A symbol that acts or switches. The name is in the tooltip.
struct IconButton: View {
    let icon: String
    let name: String
    let isOn: Bool
    let size: AtelierIconSize
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    init(_ icon: String, _ name: String, isOn: Bool, size: AtelierIconSize = .medium, action: @escaping () -> Void) {
        self.icon = icon; self.name = name; self.isOn = isOn; self.size = size; self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.atelierIcon(size))
                .foregroundColor(isOn ? AtelierPalette.accent : hovering && isEnabled ? AtelierPalette.ink : AtelierPalette.inkSoft)
                .frame(width: size == .small ? 22 : 28, height: size == .small ? 22 : 26)
                .background(RoundedRectangle(cornerRadius: AtelierRadius.medium)
                    .fill(hovering && isEnabled ? AtelierPalette.fill : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).opacity(isEnabled ? 1 : 0.35).onHover { hovering = $0 }
        .help(name).accessibilityLabel(name).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct HistoryButtons: View {
    let model: AppModel
    @ObservedObject var editing: EditingStore
    @State private var showsHistory = false

    var body: some View {
        IconButton("arrow.uturn.backward", "撤销\(editing.undoTitle ?? "") ⌘Z", isOn: false) { model.undo() }
            .disabled(!model.canUndo || model.batchRunning)
        IconButton("arrow.uturn.forward", "重做\(editing.redoTitle ?? "") ⇧⌘Z", isOn: false) { model.redo() }
            .disabled(!model.canRedo || model.batchRunning)
        IconButton("clock.arrow.circlepath", "历史记录", isOn: false) { showsHistory = true }
            .disabled(model.historyEntries.isEmpty || model.batchRunning)
            .popover(isPresented: $showsHistory, arrowEdge: .bottom) {
                HistoryPopoverView(model: model, isPresented: $showsHistory)
            }
    }
}

/// Stars, flag, colour label and reject for the selected photos.
struct MarkControls: View {
    let model: AppModel
    @ObservedObject var library: LibraryStore
    var showsLabels = true

    var body: some View {
        let photo = model.selectedPhoto
        HStack(spacing: showsLabels ? 18 : 10) {
            HStack(spacing: 3) {
                ForEach(1...5, id: \.self) { star in
                    let isOn = (photo?.rating ?? 0) >= star
                    Button { model.rateSelectedPhoto(photo?.rating == star ? 0 : star) } label: {
                        Image(systemName: isOn ? "star.fill" : "star").font(.atelierIcon(showsLabels ? .medium : .small))
                            .foregroundColor(isOn ? .yellow.opacity(0.9) : AtelierPalette.faint)
                            .frame(width: showsLabels ? 20 : 15, height: 24).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("\(star) 星（按 \(star)）").accessibilityLabel("\(star) 星")
                }
            }
            HStack(spacing: 2) {
                mark("flag", "旗标（按 P）", isOn: model.selectedPhotosAreFlagged, color: AtelierPalette.attention) {
                    model.toggleSelectedPhotoFlags()
                }
                mark("xmark.circle", "废片（按 X）", isOn: photo?.isRejected == true, color: AtelierPalette.danger) {
                    model.toggleSelectedRejection()
                }
            }
            if showsLabels {
                HStack(spacing: 4) {
                    ForEach(PhotoColorLabel.allCases.filter { $0 != .none }) { label in
                        let isOn = model.selectedPhotosColorLabel == label
                        Button { model.setColorLabelForSelection(isOn ? .none : label) } label: {
                            Circle().fill(PhotoMarks.color(label).opacity(isOn ? 1 : 0.55)).frame(width: 11, height: 11)
                                .padding(3).overlay(Circle().strokeBorder(isOn ? .white : .clear, lineWidth: 1.5))
                                .frame(width: 20, height: 24).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).help("\(label.title)色标").accessibilityLabel("\(label.title)色标")
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }
            }
        }.disabled(photo == nil).opacity(photo == nil ? 0.4 : 1)
    }

    private func mark(_ icon: String, _ name: String, isOn: Bool, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: isOn ? icon + ".fill" : icon).font(.atelierIcon(showsLabels ? .medium : .small))
                .foregroundColor(isOn ? color : AtelierPalette.faint)
                .frame(width: showsLabels ? 26 : 20, height: 24).contentShape(Rectangle())
        }.buttonStyle(.plain).help(name).accessibilityLabel(name).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The latest message for a few seconds, instead of a permanent bar.
private struct StatusToast: View {
    @ObservedObject var model: AppModel
    @State private var shown: String?
    @State private var hide: DispatchWorkItem?

    var body: some View {
        Group {
            if let shown {
                Text(shown).font(.atelier(.label)).lineLimit(2).multilineTextAlignment(.center)
                    .padding(.horizontal, 14).padding(.vertical, 8).frame(maxWidth: 460)
                    .background(RoundedRectangle(cornerRadius: AtelierRadius.large).fill(AtelierPalette.raised))
                    .shadow(color: .black.opacity(0.35), radius: 8, y: 2).fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .onChange(of: model.status) { message in
            hide?.cancel()
            withAnimation(.easeOut(duration: 0.15)) { shown = message }
            let work = DispatchWorkItem { withAnimation(.easeIn(duration: 0.25)) { shown = nil } }
            hide = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
        }
    }
}

/// One photo in the grid or the filmstrip. Shows the whole frame, never a crop.
struct PhotoTile: View {
    let item: PhotoItem
    let image: NSImage?
    let isPrimary: Bool
    let isSelected: Bool
    var note: String?
    var showsMarks = true
    /// In the filmstrip the photo being edited stands out and the others recede.
    var recedes = false
    let load: () -> Void
    @State private var hovering = false

    var body: some View {
        RoundedRectangle(cornerRadius: AtelierRadius.small).fill(AtelierPalette.well)
            .aspectRatio(1.5, contentMode: .fit)
            .overlay {
                if let image {
                    Image(nsImage: image).resizable().scaledToFit().opacity(item.isRejected ? 0.35 : 1)
                } else {
                    Image(systemName: "photo").foregroundColor(AtelierPalette.muted)
                }
            }
            .overlay(alignment: .bottomLeading) { marks }
            .clipShape(RoundedRectangle(cornerRadius: AtelierRadius.small))
            .opacity(recedes && !isPrimary && !isSelected && !hovering ? 0.55 : 1)
            .selectionRing(isPrimary ? AtelierPalette.selection : isSelected ? AtelierPalette.selectionSoft : nil)
            .onHover { hovering = $0 }
            .contentShape(Rectangle())
            .onAppear(perform: load)
            // The thumbnail cache is emptied when it is full.
            .onChange(of: image == nil) { missing in if missing { load() } }
            .help(item.relativePath)
            .accessibilityElement()
            .accessibilityLabel(accessibilityText)
            .accessibilityAddTraits(isPrimary || isSelected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder private var marks: some View {
        if showsMarks, item.isFlagged || item.isRejected || item.rating > 0 || item.colorLabel != .none || note != nil {
            HStack(spacing: 5) {
                if item.isFlagged { Image(systemName: "flag.fill").foregroundColor(AtelierPalette.attention) }
                if item.colorLabel != .none {
                    Circle().fill(PhotoMarks.color(item.colorLabel)).frame(width: 8, height: 8)
                }
                if item.rating > 0 { Text("★\(item.rating)").foregroundColor(.yellow) }
                if item.isRejected { Text("废片").foregroundColor(.white) }
                if let note { Text(note).foregroundColor(.white).lineLimit(1) }
            }
            .font(.atelier(.caption, weight: .medium))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(AtelierPalette.scrim).clipShape(RoundedRectangle(cornerRadius: AtelierRadius.small))
            .padding(4)
        }
    }

    private var accessibilityText: String {
        var parts = [item.url.lastPathComponent]
        if item.rating > 0 { parts.append("\(item.rating) 星") }
        if item.isFlagged { parts.append("有旗标") }
        if item.colorLabel != .none { parts.append("\(item.colorLabel.title)色标") }
        if item.isRejected { parts.append("废片") }
        if let note { parts.append(note) }
        return parts.joined(separator: "，")
    }
}

/// The photos in one row, so another one can be chosen while editing.
struct Filmstrip: View {
    let model: AppModel
    @ObservedObject var library: LibraryStore

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 11) {
                    ForEach(model.visiblePhotos) { item in
                        PhotoTile(item: item, image: library.thumbnails[item.id],
                                  isPrimary: library.selectedID == item.id,
                                  isSelected: library.selectedIDs.contains(item.id),
                                  recedes: true, load: { model.loadThumbnail(item) })
                            .onTapGesture { model.handlePhotoClick(item) }
                            .contextMenu { PhotoMarkMenu(model: model, item: item) }
                            .id(item.id)
                    }
                }.padding(.horizontal, 18).padding(.vertical, 12)
            }
            .onAppear { proxy.scrollTo(library.selectedID, anchor: .center) }
            .onChange(of: library.selectedID) { proxy.scrollTo($0) }
        }
        .frame(height: 84).background(AtelierPalette.chrome)
    }
}

/// The photos as a list with their versions, in place of the filmstrip.
struct PhotoList: View {
    let model: AppModel
    @ObservedObject var library: LibraryStore

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(model.visiblePhotos) { item in row(item).id(item.id) }
                }.padding(8)
            }
            .onAppear { proxy.scrollTo(library.selectedID, anchor: .center) }
            .onChange(of: library.selectedID) { proxy.scrollTo($0) }
        }.background(AtelierPalette.chrome)
    }

    private func row(_ item: PhotoItem) -> some View {
        let isSelected = library.selectedIDs.contains(item.id)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                PhotoTile(item: item, image: library.thumbnails[item.id], isPrimary: false, isSelected: false,
                          showsMarks: false, load: { model.loadThumbnail(item) }).frame(width: 60)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.url.deletingPathExtension().lastPathComponent)
                        .foregroundColor(isSelected ? AtelierPalette.ink : AtelierPalette.inkSoft)
                        .lineLimit(1).truncationMode(.middle)
                    HStack(spacing: 5) {
                        if item.rating > 0 { Text("★\(item.rating)").foregroundColor(.yellow.opacity(0.9)) }
                        if item.isFlagged { Image(systemName: "flag.fill").foregroundColor(AtelierPalette.attention) }
                        if item.colorLabel != .none {
                            Circle().fill(PhotoMarks.color(item.colorLabel)).frame(width: 7, height: 7)
                        }
                        if item.isRejected { Text("废片").foregroundColor(AtelierPalette.muted) }
                    }.font(.atelier(.caption)).frame(height: 13)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .onTapGesture { model.handlePhotoClick(item) }
            .contextMenu { PhotoMarkMenu(model: model, item: item) }
            if !item.virtualCopies.isEmpty && library.selectedID == item.id {
                version("主版本", isActive: item.activeCopyID == nil) { model.selectVirtualCopy(nil) }
                ForEach(item.virtualCopies) { copy in
                    version(copy.name, isActive: item.activeCopyID == copy.id) { model.selectVirtualCopy(copy.id) }
                }
            }
        }
        .font(.atelier(.label)).padding(6)
        .background(RoundedRectangle(cornerRadius: AtelierRadius.large).fill(isSelected ? AtelierPalette.fillButton : .clear))
    }

    private func version(_ name: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Circle().fill(isActive ? AtelierPalette.accent : .clear).frame(width: 5, height: 5)
                Text(name).foregroundColor(isActive ? AtelierPalette.ink : AtelierPalette.muted).lineLimit(1)
                Spacer(minLength: 0)
            }.padding(.leading, 59).frame(height: 22).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(isActive ? .isSelected : [])
    }
}
