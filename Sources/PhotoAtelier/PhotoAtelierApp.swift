import SwiftUI
import AppKit
import Combine

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var terminationPending = false
    private var batchObserver: AnyCancellable?
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        batchObserver = AppModel.shared.delivery.$batchRunning.removeDuplicates().sink { [weak self] running in
            if !running { self?.finishTerminationIfNeeded() }
        }
        // Test/verification hook: open a folder on launch without driving the
        // NSOpenPanel through accessibility automation. Only active when the
        // explicit `--open-folder <path>` argument is passed.
        if let index = CommandLine.arguments.firstIndex(of: "--open-folder"),
           CommandLine.arguments.count > index + 1 {
            let path = CommandLine.arguments[index + 1]
            let url = URL(fileURLWithPath: path, isDirectory: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                AppModel.shared.loadFolder(url)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard AppModel.shared.batchRunning else { return confirmCatalogSaved() }
        let alert = NSAlert()
        alert.messageText = "批量处理仍在进行"
        alert.informativeText = "退出会停止尚未完成的照片，已导出的照片会保留。"
        alert.addButton(withTitle: "继续处理"); alert.addButton(withTitle: "停止并退出")
        if alert.runModal() == .alertSecondButtonReturn {
            // The modal run loop can deliver batch completion before this choice.
            // With no work left, no further publisher event will finish a deferred quit.
            guard AppModel.shared.batchRunning else { return confirmCatalogSaved() }
            terminationPending = true
            AppModel.shared.cancelBatch()
            return .terminateLater
        }
        return .terminateCancel
    }

    func finishTerminationIfNeeded() {
        guard terminationPending else { return }
        terminationPending = false
        NSApp.reply(toApplicationShouldTerminate: confirmCatalogSaved() == .terminateNow)
    }

    /// Edits are debounced; write the last ones before quitting, and let the user
    /// stay in the app if that fails.
    private func confirmCatalogSaved() -> NSApplication.TerminateReply {
        guard let error = AppModel.shared.flushCatalog() else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "最近的评级与调整尚未保存"
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "返回应用"); alert.addButton(withTitle: "放弃并退出")
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }
}

@main
struct PhotoAtelierApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared
    var body: some Scene {
        WindowGroup("光屿 · Photo Atelier") {
            RootView(model: model, interface: model.interface)
                .preferredColorScheme(.dark)
                .frame(minWidth: 1120, minHeight: 740)
                .onAppear { SmokeHarness.startIfRequested(model: model) }
        }
        .defaultSize(width: 1400, height: 900)
        .windowStyle(.hiddenTitleBar)
        .commands {
            WorkspaceCommands(model: model, interface: model.interface)
            CommandGroup(replacing: .undoRedo) {
                Button("撤销\(model.undoTitle ?? "")") { model.undo() }
                    .keyboardShortcut("z", modifiers: [.command])
                    .disabled(!model.canUndo || model.batchRunning)
                Button("重做\(model.redoTitle ?? "")") { model.redo() }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(!model.canRedo || model.batchRunning)
            }
            CommandGroup(after: .pasteboard) {
                Button("复制调整参数") { model.copyAdjustments() }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                    .disabled(model.selectedPhoto == nil || model.batchRunning)
                Button("粘贴调整参数") { model.pasteAdjustments() }
                    .keyboardShortcut("v", modifiers: [.command, .shift])
                    .disabled(model.copiedAdjustments == nil || model.selectedPhoto == nil || model.batchRunning)
                Button("选择性同步…") { model.showSelectiveSyncSheet = true }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(model.selectedIDs.count <= 1 || model.batchRunning)
            }
            CommandGroup(replacing: .newItem) {
                Button("新建虚拟副本") { model.createVirtualCopy() }
                    .keyboardShortcut("n", modifiers: [.command])
                    .disabled(model.selectedPhoto == nil || model.batchRunning)
                Button("打开照片…") { model.chooseInput() }.keyboardShortcut("o")
                    .disabled(model.batchRunning)
                Button("导入 LUT…") { model.importLUT() }.keyboardShortcut("l", modifiers: [.command, .shift])
                    .disabled(model.batchRunning || model.lutLibraryBusy)
                Divider()
                Button("保存配方…") { model.saveRecipe() }.keyboardShortcut("s")
                Button("载入配方…") { model.loadRecipe() }.keyboardShortcut("o", modifiers: [.command, .shift])
                    .disabled(model.batchRunning)
            }
        }
    }
}
