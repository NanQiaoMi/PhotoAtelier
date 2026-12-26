import Foundation
import CryptoKit

/// Persistent record of user attributes for a single photo in a folder catalog.
/// This data is stored strictly in Application Support and NEVER modifies the original photo file.
public struct PhotoAttributeRecord: Codable, Equatable {
    public var relativePath: String
    public var fileSize: Int64
    public var modificationTimestamp: TimeInterval
    public var rating: Int
    public var isRejected: Bool
    public var isFlagged: Bool
    public var colorLabel: PhotoColorLabel
    public var qualityReport: QualityReport?
    public var adjustments: AdjustmentSettings?
    public var lutIdentifier: String?
    public var virtualCopies: [VirtualCopy]
    public var updatedAt: Date

    public init(
        relativePath: String,
        fileSize: Int64,
        modificationTimestamp: TimeInterval,
        rating: Int = 0,
        isRejected: Bool = false,
        isFlagged: Bool = false,
        colorLabel: PhotoColorLabel = .none,
        qualityReport: QualityReport? = nil,
        adjustments: AdjustmentSettings? = nil,
        lutIdentifier: String? = nil,
        virtualCopies: [VirtualCopy] = [],
        updatedAt: Date = Date()
    ) {
        self.relativePath = relativePath
        self.fileSize = fileSize
        self.modificationTimestamp = modificationTimestamp
        self.rating = max(0, min(5, rating))
        self.isRejected = isRejected
        self.isFlagged = isFlagged
        self.colorLabel = colorLabel
        self.qualityReport = qualityReport
        self.adjustments = adjustments
        self.lutIdentifier = lutIdentifier
        self.virtualCopies = virtualCopies
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case relativePath, fileSize, modificationTimestamp, rating, isRejected
        case isFlagged, colorLabel
        case qualityReport, adjustments, lutIdentifier, virtualCopies, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        relativePath = try container.decode(String.self, forKey: .relativePath)
        fileSize = try container.decode(Int64.self, forKey: .fileSize)
        modificationTimestamp = try container.decode(TimeInterval.self, forKey: .modificationTimestamp)
        rating = try container.decodeIfPresent(Int.self, forKey: .rating) ?? 0
        isRejected = try container.decodeIfPresent(Bool.self, forKey: .isRejected) ?? false
        isFlagged = try container.decodeIfPresent(Bool.self, forKey: .isFlagged) ?? false
        // An unknown label must not make the whole catalog look corrupt.
        colorLabel = try container.decodeIfPresent(String.self, forKey: .colorLabel)
            .flatMap(PhotoColorLabel.init(rawValue:)) ?? .none
        qualityReport = try container.decodeIfPresent(QualityReport.self, forKey: .qualityReport)
        adjustments = try container.decodeIfPresent(AdjustmentSettings.self, forKey: .adjustments)
        lutIdentifier = try container.decodeIfPresent(String.self, forKey: .lutIdentifier)
        virtualCopies = try container.decodeIfPresent([VirtualCopy].self, forKey: .virtualCopies) ?? []
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }

    /// Checks if the cached record matches the current physical file attributes.
    public func matches(fileSize: Int64, modificationTimestamp: TimeInterval) -> Bool {
        return self.fileSize == fileSize && abs(self.modificationTimestamp - modificationTimestamp) < 0.001
    }

    /// Whether the record holds anything the user would miss.
    var hasUserEdits: Bool {
        rating != 0 || isRejected || isFlagged || colorLabel != .none
            || adjustments != nil || lutIdentifier != nil || !virtualCopies.isEmpty
    }
}

/// A serialized catalog representing all cached attributes for an imported folder.
public struct FolderCatalog: Codable, Equatable {
    public static let currentVersion = 3

    public var version: Int
    public var rootPath: String
    public var records: [String: PhotoAttributeRecord]
    public var updatedAt: Date

    public init(
        version: Int = currentVersion,
        rootPath: String,
        records: [String: PhotoAttributeRecord] = [:],
        updatedAt: Date = Date()
    ) {
        self.version = version
        self.rootPath = rootPath
        self.records = records
        self.updatedAt = updatedAt
    }
}

/// Manages offline, non-destructive persistence of photo ratings, rejection status, flags, colour labels,
/// and AI quality reports in ~/Library/Application Support/PhotoAtelier/catalogs/.
public final class PhotoLibraryIndex {
    public let storageDirectory: URL
    /// Serialises merges and moving corrupt catalogs aside.
    private let catalogLock = NSRecursiveLock()

    /// Default storage location in Application Support.
    public static var defaultStorageDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("PhotoAtelier/catalogs", isDirectory: true)
    }

    public init(storageDirectory: URL? = nil) {
        self.storageDirectory = storageDirectory ?? Self.defaultStorageDirectory
    }

    /// Computes the unique persistent catalog file URL for a given folder root.
    public func catalogURL(forRoot root: URL) -> URL {
        let standardized = root.standardizedFileURL.path
        let hash = SHA256.hash(data: Data(standardized.utf8))
        let hashString = hash.compactMap { String(format: "%02x", $0) }.prefix(16).joined()
        let folderName = root.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "folder"
        let filename = "catalog-\(folderName)-\(hashString).json"
        return storageDirectory.appendingPathComponent(filename, isDirectory: false)
    }

    /// Loads the catalog for a given root URL. Returns an empty catalog if none exists or if decoding fails.
    public func loadCatalog(forRoot root: URL) -> FolderCatalog {
        let fileURL = catalogURL(forRoot: root)
        guard let data = try? Data(contentsOf: fileURL) else {
            return FolderCatalog(rootPath: root.standardizedFileURL.path)
        }
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(FolderCatalog.self, from: data)
        } catch {
            return FolderCatalog(rootPath: root.standardizedFileURL.path)
        }
    }

    /// Loads the catalog for a read-modify-write cycle. A missing file is a normal
    /// empty catalog. An undecodable file is moved aside first so the next save can
    /// never destroy it. Throws when the file exists but cannot be read or preserved;
    /// callers must not save in that case.
    public func loadCatalogPreservingCorruption(
        forRoot root: URL
    ) throws -> (catalog: FolderCatalog, corruptBackup: URL?) {
        let fileURL = catalogURL(forRoot: root)
        // Healthy catalogs are read without the lock, so this never waits for a save.
        if let catalog = try decodeCatalog(at: fileURL, root: root) { return (catalog, nil) }
        catalogLock.lock(); defer { catalogLock.unlock() }
        // A save may have set the corrupt file aside in the meantime; check again so
        // that its healthy replacement is not moved away.
        if let catalog = try decodeCatalog(at: fileURL, root: root) { return (catalog, nil) }
        let backup = fileURL.deletingPathExtension()
            .appendingPathExtension("corrupt-\(UUID().uuidString).json")
        try FileManager.default.moveItem(at: fileURL, to: backup)
        return (FolderCatalog(rootPath: root.standardizedFileURL.path), backup)
    }

    /// Empty for a missing file, nil for an undecodable one; throws if unreadable.
    private func decodeCatalog(at fileURL: URL, root: URL) throws -> FolderCatalog? {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return FolderCatalog(rootPath: root.standardizedFileURL.path)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(FolderCatalog.self, from: data)
    }

    /// Fills the photos from their saved records. Records belong to the path: a file
    /// that another app has changed keeps its marks and edits, because leaving them
    /// out would let the next save replace them with empty values. Only the quality
    /// report describes the old pixels and is dropped.
    /// Returns how many photos with saved edits have changed files.
    public static func restore(_ photos: inout [PhotoItem], from catalog: FolderCatalog, root: URL) -> Int {
        var changedFiles = 0
        for i in photos.indices {
            guard let record = catalog.records[relativePath(of: photos[i].url, relativeTo: root)] else { continue }
            photos[i].rating = record.rating
            photos[i].isRejected = record.isRejected
            photos[i].isFlagged = record.isFlagged
            photos[i].colorLabel = record.colorLabel
            photos[i].qualityReport = record.qualityReport
            photos[i].adjustments = record.adjustments
            photos[i].lutIdentifier = record.lutIdentifier
            photos[i].virtualCopies = record.virtualCopies
            // An unreachable file (for example an unplugged drive) is not a changed one.
            if let file = fileAttributes(for: photos[i].url),
               !record.matches(fileSize: file.size, modificationTimestamp: file.mtime) {
                photos[i].qualityReport = nil
                if record.hasUserEdits { changedFiles += 1 }
            }
        }
        return changedFiles
    }

    /// Merges the photos' current attributes into the latest catalog on disk.
    /// Returns the backup location when a corrupt catalog had to be set aside.
    @discardableResult
    public func mergeAndSave(photos: [PhotoItem], forRoot root: URL) throws -> URL? {
        catalogLock.lock(); defer { catalogLock.unlock() }
        let loaded = try loadCatalogPreservingCorruption(forRoot: root)
        var catalog = loaded.catalog
        for photo in photos {
            updateRecord(in: &catalog, for: photo.url, relativeTo: root) { rec in
                rec.rating = photo.rating
                rec.isRejected = photo.isRejected
                rec.isFlagged = photo.isFlagged
                rec.colorLabel = photo.colorLabel
                rec.qualityReport = photo.qualityReport
                rec.adjustments = photo.adjustments
                rec.lutIdentifier = photo.lutIdentifier
                rec.virtualCopies = photo.virtualCopies
            }
        }
        try saveCatalog(catalog, forRoot: root)
        return loaded.corruptBackup
    }

    /// Atomically persists the catalog to disk.
    public func saveCatalog(_ catalog: FolderCatalog, forRoot root: URL) throws {
        let fileURL = catalogURL(forRoot: root)
        let parentDir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(catalog)
        try data.write(to: fileURL, options: [.atomic])
    }

    /// Helper to extract relative path from root.
    public static func relativePath(of fileURL: URL, relativeTo root: URL) -> String {
        let rootPath = root.standardizedFileURL.path
        let filePath = fileURL.standardizedFileURL.path
        if filePath.hasPrefix(rootPath) {
            let remainder = filePath.dropFirst(rootPath.count)
            return remainder.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        return fileURL.lastPathComponent
    }

    /// Retrieves file attributes safely without touching file contents.
    public static func fileAttributes(for fileURL: URL) -> (size: Int64, mtime: TimeInterval)? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let size = attrs[.size] as? NSNumber,
              let modDate = attrs[.modificationDate] as? Date else {
            return nil
        }
        return (size.int64Value, modDate.timeIntervalSince1970)
    }

    /// Updates or inserts a record for a specific photo URL.
    public func updateRecord(
        in catalog: inout FolderCatalog,
        for fileURL: URL,
        relativeTo root: URL,
        mutation: (inout PhotoAttributeRecord) -> Void
    ) {
        let relPath = Self.relativePath(of: fileURL, relativeTo: root)
        let attributes = Self.fileAttributes(for: fileURL)

        var record = catalog.records[relPath] ?? PhotoAttributeRecord(
            relativePath: relPath,
            fileSize: attributes?.size ?? 0,
            modificationTimestamp: attributes?.mtime ?? 0
        )
        // Keep the known identity while the file is unreachable (for example an
        // unplugged drive); zeroing it would orphan the edits on the next open.
        if let attributes {
            record.fileSize = attributes.size
            record.modificationTimestamp = attributes.mtime
        }
        mutation(&record)
        record.updatedAt = Date()
        catalog.records[relPath] = record
        catalog.updatedAt = Date()
    }

    /// Batch updates records for multiple photo URLs.
    public func batchUpdateRecords(
        in catalog: inout FolderCatalog,
        for fileURLs: [URL],
        relativeTo root: URL,
        mutation: (inout PhotoAttributeRecord) -> Void
    ) {
        for fileURL in fileURLs {
            updateRecord(in: &catalog, for: fileURL, relativeTo: root, mutation: mutation)
        }
    }

    /// Removes records for files that no longer exist in the specified file list.
    public func pruneMissingFiles(
        in catalog: inout FolderCatalog,
        existingURLs: [URL],
        relativeTo root: URL
    ) {
        let validRelativePaths = Set(existingURLs.map { Self.relativePath(of: $0, relativeTo: root) })
        catalog.records = catalog.records.filter { validRelativePaths.contains($0.key) }
        catalog.updatedAt = Date()
    }
}
