import Foundation

/// A soft-deleted library entry. The original file is never moved or removed;
/// only its relative path and deletion date are recorded in the folder catalog.
public struct TrashRecord: Codable, Equatable {
    public var relativePath: String
    public var deletedAt: Date

    public init(relativePath: String, deletedAt: Date = Date()) {
        self.relativePath = relativePath
        self.deletedAt = deletedAt
    }
}

/// Shared retention rules for the 30-day library trash.
public enum TrashRetention {
    public static let retentionDays = 30
    public static let retentionInterval: TimeInterval = TimeInterval(retentionDays) * 24 * 60 * 60

    public static func expiresAt(deletedAt: Date) -> Date {
        deletedAt.addingTimeInterval(retentionInterval)
    }

    /// Exactly 30 days after deletion the entry is expired.
    public static func isExpired(deletedAt: Date, now: Date) -> Bool {
        now >= expiresAt(deletedAt: deletedAt)
    }

    /// Whole days left before expiry, rounded up and clamped to zero.
    public static func remainingDays(deletedAt: Date, now: Date) -> Int {
        let seconds = expiresAt(deletedAt: deletedAt).timeIntervalSince(now)
        guard seconds > 0 else { return 0 }
        return Int(ceil(seconds / (24 * 60 * 60)))
    }
}

/// Durable record of all soft-deleted paths for one folder catalog.
public struct TrashBin: Codable, Equatable {
    /// Keyed by the photo's path relative to the catalog root.
    public var records: [String: TrashRecord]
    /// Paths whose retention window ended or were explicitly cleared. They stay
    /// hidden from the library but are no longer shown in the trash UI; the
    /// original files are still untouched.
    public var purgedPaths: Set<String>

    public init(records: [String: TrashRecord] = [:], purgedPaths: Set<String> = []) {
        self.records = records
        self.purgedPaths = purgedPaths
    }

    private enum CodingKeys: String, CodingKey {
        case records, purgedPaths
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        records = try container.decodeIfPresent([String: TrashRecord].self, forKey: .records) ?? [:]
        // Catalogs written before the purge tombstone existed decode as empty.
        purgedPaths = try container.decodeIfPresent(Set<String>.self, forKey: .purgedPaths) ?? []
    }

    /// Soft-deletes the given paths. Re-moving an already trashed path refreshes
    /// its deletion date so the 30-day window restarts.
    public mutating func moveToTrash(relativePaths: [String], at date: Date = Date()) {
        for path in relativePaths where !path.isEmpty {
            records[path] = TrashRecord(relativePath: path, deletedAt: date)
            purgedPaths.remove(path)
        }
    }

    /// Restores paths to visibility. Unknown paths are a no-op.
    public mutating func restore(relativePaths: [String]) {
        for path in relativePaths {
            records.removeValue(forKey: path)
            purgedPaths.remove(path)
        }
    }

    /// Removes expired records and returns their keys in deterministic sorted order.
    @discardableResult
    public mutating func purgeExpired(now: Date = Date()) -> [String] {
        var expired: [String] = []
        for (path, record) in records where TrashRetention.isExpired(deletedAt: record.deletedAt, now: now) {
            expired.append(path)
        }
        expired.sort()
        for path in expired {
            records.removeValue(forKey: path)
            purgedPaths.insert(path)
        }
        return expired
    }

    /// Clears every soft-delete record while keeping those paths hidden from the
    /// library. Original files are untouched.
    public mutating func empty() {
        purgedPaths.formUnion(records.keys)
        records.removeAll()
    }

    /// All trashed paths in stable sorted order.
    public var trashedPaths: [String] {
        records.keys.sorted()
    }

    /// Every path hidden from the library: active trash entries plus purged
    /// tombstones. Original files are untouched in both cases.
    public var hiddenPaths: Set<String> {
        Set(records.keys).union(purgedPaths)
    }

    public func record(for relativePath: String) -> TrashRecord? {
        records[relativePath]
    }
}

/// Lightweight project metadata for a folder-backed project. No database
/// migration: the folder itself remains the project, and only the catalog
/// stores an optional editable display name.
public struct ProjectRecord: Codable, Equatable {
    public var rootPath: String
    public var displayName: String
    public var lastOpenedAt: Date

    public init(rootPath: String, displayName: String, lastOpenedAt: Date = Date()) {
        self.rootPath = rootPath
        self.lastOpenedAt = lastOpenedAt
        self.displayName = Self.resolvedDisplayName(displayName, rootPath: rootPath)
    }

    private enum CodingKeys: String, CodingKey {
        case rootPath, displayName, lastOpenedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rootPath = try container.decode(String.self, forKey: .rootPath)
        let rawName = try container.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        self.rootPath = rootPath
        self.displayName = Self.resolvedDisplayName(rawName, rootPath: rootPath)
        self.lastOpenedAt = try container.decodeIfPresent(Date.self, forKey: .lastOpenedAt) ?? Date()
    }

    /// Display name with an empty/whitespace name replaced by the root folder name.
    public var resolvedDisplayName: String {
        Self.resolvedDisplayName(displayName, rootPath: rootPath)
    }

    public static func resolvedDisplayName(_ name: String, rootPath: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let component = URL(fileURLWithPath: rootPath, isDirectory: true).lastPathComponent
        return component.isEmpty ? rootPath : component
    }
}
