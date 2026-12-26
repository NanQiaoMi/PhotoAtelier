import AppKit
import PhotoCore
import SwiftUI
import UniformTypeIdentifiers

/// The tool panels, numbered as in `--initial-tab`.
enum InspectorPanel: Int {
    case analysis, basic, local, portrait, reference, export, color, idPhoto
    /// Only in the new interface.
    case scene, repair
}

/// Behaviour every window layout needs: rendering after an edit, leaving a brush when
/// its panel closes, dropped files, alerts and sheets.
struct EditorLifecycle: ViewModifier {
    @ObservedObject var model: AppModel
    @Binding var compare: Bool
    /// The panel on screen, if any.
    let panel: InspectorPanel?
    @State private var dropTargeted = false

    func body(content: Content) -> some View {
        content
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $dropTargeted) { providers in
            importDroppedProviders(providers)
            return true
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(AtelierPalette.accent, style: StrokeStyle(lineWidth: 2, dash: [9, 6]))
                    .padding(10)
                    .allowsHitTesting(false)
            }
        }
        .onChange(of: model.adjustments) { _ in
            // One drag = one commit at stroke end; dragging never re-renders.
            if !model.liquifyStrokeInProgress && !model.repairStrokeInProgress {
                model.requestPreview()
            }
        }
        .onChange(of: model.selectedLUT) { _ in model.requestPreview() }
        .onChange(of: model.exportSettings.recursive) { _ in model.reloadFolder() }
        .onChange(of: model.exportSettings.colorSpace) { _ in model.requestPreview() }
        .onChange(of: model.selectedMask) { _ in model.maskSelectionChanged() }
        .onChange(of: model.showMaskCoverage) { showing in
            if showing { compare = false }
            model.requestPreview()
        }
        .onChange(of: model.maskInteractionActive) { active in if active { compare = false } }
        .onChange(of: model.liquifyBrushActive) { active in
            if active { compare = false; model.cancelMaskInteraction() }
        }
        .onChange(of: model.repairBrushActive) { active in
            if active { compare = false; model.cancelMaskInteraction() }
        }
        .onChange(of: model.maskDrawMode) { _ in model.drawingMask = false; model.maskEditMode = false }
        .onChange(of: model.maskKind) { kind in
            if kind == .luminance || kind == .color { model.drawingMask = false }
        }
        .onChange(of: panel) { panel in
            if panel != .local { model.cancelMaskInteraction(); model.showMaskCoverage = false }
            if panel != .portrait {
                model.cancelLiquifyStroke()
                model.liquifyBrushActive = false
            }
            if panel != .portrait && panel != .repair {
                model.cancelRepairStroke()
                model.repairBrushActive = false
            }
            if panel == .portrait { model.requestPortraitDetection(force: false) }
        }
        .onChange(of: model.selectedID) { _ in
            if panel == .portrait { model.requestPortraitDetection(force: false) }
        }
        .alert("操作未完成", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("知道了", role: .cancel) { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
        .sheet(isPresented: $model.showStyleBrowser) { StyleBrowserView(model: model, previews: model.stylePreviews, managesRequests: false) }
        .sheet(isPresented: $model.showNativeInspection, onDismiss: {
            if !model.showNativeInspection { model.nativeInspection.cancel() }
        }) {
            NativeInspectionView(model: model, controller: model.nativeInspection)
        }
        .sheet(isPresented: $model.showTetheredSheet) {
            TetheredWatchSheet(model: model)
        }
        .sheet(isPresented: $model.showSelectiveSyncSheet) {
            SelectiveSyncSheet(model: model)
        }
        .alert("重命名虚拟副本", isPresented: $model.showRenameCopyAlert) {
            TextField("副本名称", text: $model.renameCopyNewName)
            Button("确定") {
                model.confirmRenameActiveVirtualCopy()
            }
            Button("取消", role: .cancel) {}
        }
    }

    /// Resolves Finder drops (files and/or folders) into local file URLs. A drop
    /// without any readable file URL is reported to the model instead of being
    /// swallowed. Loading is asynchronous per provider; the model merges the
    /// result once, so a multi-item drop never interleaves library transitions.
    private func importDroppedProviders(_ providers: [NSItemProvider]) {
        guard !providers.isEmpty else { return }
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []
        var unreadable = 0
        for provider in providers {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                var url: URL?
                if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else if let value = item as? URL {
                    url = value
                }
                lock.lock()
                if let resolved = url, resolved.isFileURL { urls.append(resolved) } else { unreadable += 1 }
                lock.unlock()
                group.leave()
            }
        }
        group.notify(queue: .main) {
            // Mixed drops must keep the per-provider failures inside the import
            // result; reporting them first would be cleared by importSelection.
            var issues: [String] = []
            if unreadable > 0 { issues.append("\(unreadable) 个拖放项目无法读取为本地文件") }
            if !urls.isEmpty {
                model.importSelection(urls, extraIssues: issues)
            } else if !issues.isEmpty {
                model.reportImportFailure(issues.joined(separator: "\n"))
            }
        }
    }
}
