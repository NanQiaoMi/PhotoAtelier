import AppKit
import PhotoCore
import SwiftUI

/// Menu commands of the new interface.
struct WorkspaceCommands: Commands {
    let model: AppModel
    @ObservedObject var interface: InterfaceStore
    @AppStorage(HintModifier.key) private var showsHints = false

    var body: some Commands {
        CommandMenu("工作区") {
            ForEach(Array(Workspace.allCases.enumerated()), id: \.element) { index, workspace in
                Button(workspace.title) { interface.workspace = workspace }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                    .disabled(!interface.usesWorkspaces)
            }
            Divider()
            Button(interface.showsSidebar ? "隐藏照片列表" : "显示照片列表") { interface.showsSidebar.toggle() }
                .keyboardShortcut("s", modifiers: [.command, .option])
                .disabled(!interface.usesWorkspaces || interface.workspace != .edit)
            Button(interface.compare ? "关闭前后对比" : "前后对比") { interface.compare.toggle() }
                .keyboardShortcut("\\", modifiers: .command)
                .disabled(!interface.usesWorkspaces || interface.workspace != .edit)
            Divider()
            Toggle("显示操作说明", isOn: $showsHints).disabled(!interface.usesWorkspaces)
            Toggle("使用新界面（预览）", isOn: $interface.usesWorkspaces)
        }
    }
}

/// Single keys for marking photos, without a modifier.
enum WorkspaceShortcut: Equatable {
    case rate(Int), flag, reject, label(PhotoColorLabel), step(Int), showOriginal

    init?(characters: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        guard modifiers.isDisjoint(with: [.command, .option, .control]) else { return nil }
        switch keyCode {
        case 123: self = .step(-1); return
        case 124: self = .step(1); return
        default: break
        }
        switch characters.lowercased() {
        case "0", "1", "2", "3", "4", "5": self = .rate(Int(characters) ?? 0)
        case "6": self = .label(.red)
        case "7": self = .label(.yellow)
        case "8": self = .label(.green)
        case "9": self = .label(.blue)
        case "p": self = .flag
        case "x": self = .reject
        case "\\": self = .showOriginal
        default: return nil
        }
    }

    func perform(on model: AppModel) {
        switch self {
        case .rate(let stars): model.rateSelectedPhoto(stars)
        case .flag: model.toggleSelectedPhotoFlags()
        case .reject: model.toggleSelectedRejection()
        case .label(let label):
            model.setColorLabelForSelection(model.selectedPhotosColorLabel == label ? .none : label)
        case .step(let offset): model.selectAdjacentPhoto(by: offset)
        case .showOriginal: model.holdOriginalActive = true
        }
    }
}

/// Reads single keys while the main window is in front. Menu shortcuts cannot be used
/// for them: they would also fire while the user types in a text field.
final class WorkspaceKeyMonitor {
    private var monitor: Any?

    func start(model: AppModel) {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak model] event in
            guard let model, Self.handle(event, model: model) else { return event }
            return nil
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    deinit { stop() }

    private static func handle(_ event: NSEvent, model: AppModel) -> Bool {
        if selectsAll(event, model: model) { return true }
        guard let shortcut = WorkspaceShortcut(characters: event.charactersIgnoringModifiers ?? "",
                                               keyCode: event.keyCode, modifiers: event.modifierFlags) else { return false }
        if event.type == .keyUp {
            if shortcut == .showOriginal, model.holdOriginalActive { model.holdOriginalActive = false }
            return false
        }
        let workspace = model.interface.workspace
        guard let window = event.window, window.attachedSheet == nil, !window.isSheet, !(window is NSPanel),
              accepts(window.firstResponder), workspace != .deliver,
              shortcut != .showOriginal || workspace == .edit else { return false }
        // Holding a key must not switch a mark on and off.
        if !event.isARepeat || shortcut == .step(1) || shortcut == .step(-1) { shortcut.perform(on: model) }
        return true
    }

    /// Command-A marks the photos on screen; the Edit menu's own item only knows text.
    private static func selectsAll(_ event: NSEvent, model: AppModel) -> Bool {
        guard event.type == .keyDown, event.charactersIgnoringModifiers == "a",
              event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
              model.interface.workspace == .cull, let window = event.window, window.attachedSheet == nil,
              !window.isSheet, !(window is NSPanel), accepts(window.firstResponder) else { return false }
        model.selectedIDs = Set(model.visiblePhotos.map(\.id))
        return true
    }

    /// Text fields and focused controls keep their own keys.
    static func accepts(_ responder: NSResponder?) -> Bool {
        !(responder is NSText) && !(responder is NSControl)
    }
}
