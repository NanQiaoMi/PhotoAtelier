import Foundation

/// A named, app-level export configuration. Templates are intentionally stored
/// outside recipes so applying one never changes a recipe version or its pixels.
public struct ExportTemplate: Codable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var createdAt: Date
    public var settings: ExportSettings

    public init(id: UUID = UUID(),
                name: String,
                settings: ExportSettings,
                createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.settings = settings
    }

    /// Applies every export field from the template while preserving the
    /// destination's recursive folder-scan flag, which is not template state.
    public func applied(to target: ExportSettings) -> ExportSettings {
        var result = settings
        result.recursive = target.recursive
        return result
    }

    /// Validates and trims the name. `against` is used for case-insensitive
    /// duplicate detection; the template with the same `id` is ignored.
    public func validate(against existingTemplates: [ExportTemplate] = []) throws {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...40).contains(trimmedName.count) else {
            throw AtelierError.invalidConfiguration("模板名称需为 1...40 个字符（忽略首尾空白）。")
        }

        for other in existingTemplates where other.id != id {
            let otherName = other.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if otherName.caseInsensitiveCompare(trimmedName) == .orderedSame {
                throw AtelierError.invalidConfiguration("已存在同名导出模板：\(trimmedName)。")
            }
        }

        guard settings.jpegQuality.isFinite, (0...1).contains(settings.jpegQuality) else {
            throw AtelierError.invalidConfiguration("JPEG 品质必须在 0...1 之间。")
        }
        guard settings.suffix.count <= 80,
              !settings.suffix.contains("/"),
              !settings.suffix.contains("\\"),
              !settings.suffix.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              }) else {
            throw AtelierError.invalidConfiguration("导出后缀包含无效字符或过长。")
        }

        if let resize = settings.resize {
            guard (16...32_768).contains(resize.longEdge) else {
                throw AtelierError.invalidConfiguration("导出长边必须在 16...32768 像素之间。")
            }
            guard resize.percent.isFinite, (1...400).contains(resize.percent) else {
                throw AtelierError.invalidConfiguration("导出尺寸百分比必须在 1...400 之间。")
            }
        }

        if let template = settings.fileNameTemplate {
            try Self.validateFileNameTemplate(template)
        }

        if let watermark = settings.watermark {
            try watermark.validate()
        }

        if let delivery = settings.deliveryPage {
            try delivery.validate()
        }
    }

    private static func validateFileNameTemplate(_ template: String) throws {
        guard !template.isEmpty, template.count <= 120 else {
            throw AtelierError.invalidConfiguration("文件名模板不能为空，且不能超过 120 个字符。")
        }
        guard !template.contains("/"), !template.contains("\\") else {
            throw AtelierError.invalidConfiguration("文件名模板不能包含路径分隔符。")
        }
        guard !template.unicodeScalars.contains(where: {
            CharacterSet.controlCharacters.contains($0)
        }) else {
            throw AtelierError.invalidConfiguration("文件名模板包含控制字符。")
        }
        var remaining = template
        for token in ["{name}", "{suffix}", "{index}"] {
            remaining = remaining.replacingOccurrences(of: token, with: "")
        }
        guard !remaining.contains("{"), !remaining.contains("}") else {
            throw AtelierError.invalidConfiguration(
                "文件名模板只支持 {name}、{suffix}、{index} 占位符。"
            )
        }
    }
}

public enum ExportTemplatePreset: String, Codable, CaseIterable {
    case quick
    case custom

    public var title: String {
        switch self {
        case .quick: return "快速导出"
        case .custom: return "自定"
        }
    }

    /// JPEG delivery settings for fast sharing. `recursive` is deliberately
    /// neutral here; callers preserve the destination's folder-scan behavior.
    public static var quickSettings: ExportSettings {
        var settings = ExportSettings()
        settings.format = .jpeg
        settings.colorSpace = .sRGB
        settings.jpegQuality = 0.90
        settings.recursive = false
        settings.suffix = "_graded"
        settings.stripMetadata = true
        settings.resize = ExportResizeSettings(mode: .longEdge, longEdge: 2048, percent: 100)
        settings.fileNameTemplate = nil
        settings.watermark = nil
        settings.watermarkDualVersion = nil
        settings.deliveryPage = nil
        return settings
    }

    /// Returns the preset's export settings. The quick preset preserves the
    /// target's recursive flag; the custom preset returns the current settings.
    public func resolvedSettings(using current: ExportSettings) -> ExportSettings {
        switch self {
        case .quick:
            var settings = Self.quickSettings
            settings.recursive = current.recursive
            return settings
        case .custom:
            return current
        }
    }
}

public extension ExportSettings {
    func applying(template: ExportTemplate) -> ExportSettings {
        template.applied(to: self)
    }
}

/// JSON-backed, app-level template storage. A missing file is an empty store;
/// successful loads and saves also update the in-memory `templates` snapshot.
public struct ExportTemplateStore {
    public static var defaultStorageURL: URL {
        let fileManager = FileManager.default
        let root = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return root
            .appendingPathComponent("PhotoAtelier", isDirectory: true)
            .appendingPathComponent("export-templates.json", isDirectory: false)
    }

    public let storageURL: URL
    public private(set) var templates: [ExportTemplate] = []

    public init(storageURL: URL = ExportTemplateStore.defaultStorageURL) {
        self.storageURL = storageURL
    }

    @discardableResult
    public mutating func load() throws -> [ExportTemplate] {
        guard FileManager.default.fileExists(atPath: storageURL.path) else {
            templates = []
            return templates
        }

        do {
            let data = try Data(contentsOf: storageURL)
            let decoded = try JSONDecoder().decode([ExportTemplate].self, from: data)
            let normalized = try Self.validatedTemplates(decoded)
            templates = normalized
            return templates
        } catch let error as AtelierError {
            throw error
        } catch {
            throw AtelierError.invalidConfiguration(
                "无法读取导出模板：\(error.localizedDescription)"
            )
        }
    }

    /// Saves the supplied list as one atomic replacement and validates the whole
    /// collection before touching the existing file.
    public mutating func save(_ templates: [ExportTemplate]) throws {
        let normalized = try Self.validatedTemplates(templates)
        try write(normalized)
        self.templates = normalized
    }

    @discardableResult
    public mutating func save() throws -> [ExportTemplate] {
        try save(templates)
        return templates
    }

    /// Replaces the template with the same id, or appends it. Disk state is
    /// reloaded first so a fresh store never overwrites existing templates.
    @discardableResult
    public mutating func upsert(_ template: ExportTemplate) throws -> [ExportTemplate] {
        _ = try load()

        var candidate = template
        candidate.name = candidate.name.trimmingCharacters(in: .whitespacesAndNewlines)
        try candidate.validate(against: templates)

        var updated = templates
        if let index = updated.firstIndex(where: { $0.id == candidate.id }) {
            updated[index] = candidate
        } else {
            updated.append(candidate)
        }
        try save(updated)
        return templates
    }

    @discardableResult
    public mutating func delete(id: UUID) throws -> [ExportTemplate] {
        _ = try load()
        let updated = templates.filter { $0.id != id }
        try save(updated)
        return templates
    }

    private func write(_ templates: [ExportTemplate]) throws {
        do {
            let directory = storageURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(templates)
            try data.write(to: storageURL, options: .atomic)
        } catch let error as AtelierError {
            throw error
        } catch {
            throw AtelierError.invalidConfiguration(
                "无法保存导出模板：\(error.localizedDescription)"
            )
        }
    }

    private static func validatedTemplates(_ templates: [ExportTemplate]) throws -> [ExportTemplate] {
        guard templates.count <= 50 else {
            throw AtelierError.invalidConfiguration("最多只能保存 50 个导出模板。")
        }

        for template in templates {
            try template.validate(against: templates)
        }

        return templates.map { template in
            var normalized = template
            normalized.name = normalized.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return normalized
        }
    }
}
