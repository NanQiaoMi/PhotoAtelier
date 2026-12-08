import SwiftUI
import Foundation
import PhotoCore

/// Standalone export-template picker. It owns only template persistence; the
/// surrounding inspector remains responsible for its normal export controls.
struct ExportTemplatePanel: View {
    @Binding var settings: ExportSettings
    @StateObject private var model: ExportTemplatePanelModel

    init(settings: Binding<ExportSettings>,
         storageURL: URL = ExportTemplateStore.defaultStorageURL) {
        _settings = settings
        _model = StateObject(wrappedValue: ExportTemplatePanelModel(storageURL: storageURL))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("导出模板", systemImage: "square.stack.3d.up")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(AtelierPalette.accent)
                Spacer()
                Text("\(model.templates.count)/50")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(AtelierPalette.muted)
            }

            HStack(spacing: 9) {
                presetCard(
                    .quick,
                    icon: "bolt.fill",
                    subtitle: "JPEG · sRGB · 长边 2048"
                )
                presetCard(
                    .custom,
                    icon: "slider.horizontal.3",
                    subtitle: "使用当前输出设置"
                )
            }

            Text(currentSummary)
                .font(.system(size: 9))
                .foregroundColor(AtelierPalette.muted)
                .lineLimit(2)

            Rectangle().fill(AtelierPalette.line).frame(height: 1)

            Text("保存当前为模板")
                .font(.system(size: 10))
                .foregroundColor(AtelierPalette.muted)
            HStack(spacing: 8) {
                TextField("模板名称", text: $model.draftName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                Button("保存") {
                    model.saveCurrent(settings: settings)
                }
                .font(.system(size: 10))
                .buttonStyle(.borderedProminent)
                .tint(AtelierPalette.accent)
            }
            Text("名称 1...40 个字符；同名不区分大小写；最多 50 个。")
                .font(.system(size: 9))
                .foregroundColor(AtelierPalette.muted)

            if let error = model.errorMessage {
                Text(error)
                    .font(.system(size: 9))
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("我的模板")
                .font(.system(size: 10))
                .foregroundColor(AtelierPalette.muted)

            if model.templates.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Image(systemName: "tray")
                        .font(.system(size: 16, weight: .light))
                        .foregroundColor(AtelierPalette.muted.opacity(0.7))
                    Text("还没有保存的模板。调整当前输出设置后，为它起个名字保存。")
                        .font(.system(size: 9))
                        .foregroundColor(AtelierPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(11)
                .background(AtelierPalette.raised.opacity(0.55))
                .clipShape(RoundedRectangle(cornerRadius: 7))
            } else {
                VStack(spacing: 7) {
                    ForEach(model.templates) { template in
                        templateRow(template)
                    }
                }
            }
        }
        .onAppear {
            model.reload()
        }
    }

    private func presetCard(_ preset: ExportTemplatePreset,
                            icon: String,
                            subtitle: String) -> some View {
        let selected = preset == .quick ? quickIsActive : !quickIsActive
        return Button {
            switch preset {
            case .quick:
                model.applyQuick(to: $settings)
            case .custom:
                model.selectCustom()
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                    Text(preset.title)
                        .font(.system(size: 11, weight: .medium))
                    Spacer(minLength: 2)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 10))
                    }
                }
                Text(subtitle)
                    .font(.system(size: 8))
                    .foregroundColor(AtelierPalette.muted)
                    .lineLimit(2)
            }
            .foregroundColor(selected ? AtelierPalette.accent : .white.opacity(0.86))
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(selected ? AtelierPalette.accent.opacity(0.14) : AtelierPalette.raised)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(
                        selected ? AtelierPalette.accent.opacity(0.55) : AtelierPalette.line,
                        lineWidth: 1
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Derived from the current settings, so manually changing format/quality
    /// immediately drops the "quick" highlight instead of leaving it stale.
    private var quickIsActive: Bool {
        settings == ExportTemplatePreset.quick.resolvedSettings(using: settings)
    }

    private func templateRow(_ template: ExportTemplate) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(template.name)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.white.opacity(0.9))
                    .lineLimit(1)
                Text(templateSummary(template))
                    .font(.system(size: 8))
                    .foregroundColor(AtelierPalette.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button("应用") {
                model.apply(template, to: $settings)
            }
            .font(.system(size: 9))
            .buttonStyle(.plain)
            .foregroundColor(AtelierPalette.accent)

            Button {
                model.delete(template)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 9))
                    .foregroundColor(AtelierPalette.muted)
            }
            .buttonStyle(.plain)
            .help("删除模板")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(AtelierPalette.raised.opacity(0.75))
        .clipShape(RoundedRectangle(cornerRadius: 7))
    }

    private var currentSummary: String {
        var parts = [settings.format.title, settings.colorSpace.title]
        if settings.format == .jpeg || settings.format == .heic {
            parts.append("品质 \(Int((settings.jpegQuality * 100).rounded()))%")
        }
        if let resize = settings.resize {
            switch resize.mode {
            case .none:
                break
            case .longEdge:
                parts.append("长边 \(resize.longEdge)px")
            case .percent:
                parts.append("\(Int(resize.percent.rounded()))%")
            }
        }
        if settings.watermark != nil { parts.append("水印") }
        return "当前：" + parts.joined(separator: " · ")
    }

    private func templateSummary(_ template: ExportTemplate) -> String {
        var parts = [template.settings.format.title, template.settings.colorSpace.title]
        if let resize = template.settings.resize {
            switch resize.mode {
            case .none:
                break
            case .longEdge:
                parts.append("长边 \(resize.longEdge)px")
            case .percent:
                parts.append("\(Int(resize.percent.rounded()))%")
            }
        }
        if template.settings.watermark != nil { parts.append("水印") }
        return parts.joined(separator: " · ")
    }
}

/// Small synchronous persistence bridge for the panel. Export settings remain
/// owned by the caller through the `@Binding`.
final class ExportTemplatePanelModel: ObservableObject {
    @Published private(set) var templates: [ExportTemplate] = []
    @Published var draftName = ""
    @Published private(set) var errorMessage: String?

    private var store: ExportTemplateStore

    init(storageURL: URL = ExportTemplateStore.defaultStorageURL) {
        store = ExportTemplateStore(storageURL: storageURL)
    }

    func reload() {
        do {
            _ = try store.load()
            templates = store.templates
            errorMessage = nil
        } catch {
            errorMessage = message(for: error)
        }
    }

    func applyQuick(to settings: Binding<ExportSettings>) {
        settings.wrappedValue = ExportTemplatePreset.quick.resolvedSettings(
            using: settings.wrappedValue
        )
        errorMessage = nil
    }

    func selectCustom() {
        errorMessage = nil
    }

    func saveCurrent(settings: ExportSettings) {
        let template = ExportTemplate(name: draftName, settings: settings)
        do {
            try store.upsert(template)
            templates = store.templates
            draftName = ""
            errorMessage = nil
        } catch {
            errorMessage = message(for: error)
        }
    }

    func apply(_ template: ExportTemplate, to settings: Binding<ExportSettings>) {
        settings.wrappedValue = template.applied(to: settings.wrappedValue)
        errorMessage = nil
    }

    func delete(_ template: ExportTemplate) {
        do {
            try store.delete(id: template.id)
            templates = store.templates
            errorMessage = nil
        } catch {
            errorMessage = message(for: error)
        }
    }

    private func message(for error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
