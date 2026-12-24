import Foundation

/// Debounces catalog writes and lets callers force the pending ones to disk.
/// Each folder root has its own pending snapshot, which is only discarded once it
/// has been written. Switching folders therefore never drops a save, not even one
/// that failed, and never writes it to the wrong catalog.
public final class CatalogSaveCoordinator {
    public struct Outcome {
        public let root: URL
        /// `.success(url)` carries the backup of a corrupt catalog, if there was one.
        public let result: Result<URL?, Error>
    }

    private struct Job {
        let id: UUID
        let root: URL
        let photos: [PhotoItem]
    }

    private let index: PhotoLibraryIndex
    private let delay: TimeInterval
    /// All disk access happens here, one write at a time.
    private let queue = DispatchQueue(label: "PhotoAtelier.catalog-save", qos: .utility)
    /// Guards `pending` only and is never held during disk access, so `schedule`
    /// and `pendingPhotos` do not wait for a running save.
    private let lock = NSLock()
    /// Unsaved snapshots, oldest first, at most one per root.
    private var pending: [Job] = []
    private let onOutcome: (Outcome) -> Void

    /// `onOutcome` runs on the save queue for debounced saves only; `flush`
    /// returns its outcomes directly.
    public init(index: PhotoLibraryIndex, delay: TimeInterval = 0.35,
                onOutcome: @escaping (Outcome) -> Void = { _ in }) {
        self.index = index
        self.delay = delay
        self.onOutcome = onOutcome
    }

    /// Replaces the pending snapshot of the same root; other roots are unaffected.
    public func schedule(photos: [PhotoItem], root: URL) {
        let job = Job(id: UUID(), root: root.standardizedFileURL, photos: photos)
        locked {
            pending.removeAll { $0.root == job.root }
            pending.append(job)
        }
        queue.asyncAfter(deadline: .now() + delay) { [self] in
            // A newer snapshot has its own timer. Otherwise write everything that is
            // pending, which also retries earlier failures of other folders.
            guard locked({ pending.contains { $0.id == job.id } }) else { return }
            writePending().forEach(onOutcome)
        }
    }

    /// The snapshot of `root` that is not on disk yet, including one being written
    /// right now. Read this before reading the catalog: if it is nil, the catalog
    /// on disk is already up to date.
    public func pendingPhotos(forRoot root: URL) -> [PhotoItem]? {
        let root = root.standardizedFileURL
        return locked { pending.first { $0.root == root }?.photos }
    }

    /// Writes all pending saves now and waits for them. Returns one outcome per
    /// folder; empty if nothing was pending. Blocks on disk access.
    @discardableResult
    public func flush() -> [Outcome] {
        queue.sync { writePending() }
    }

    private func writePending() -> [Outcome] {
        locked { pending }.map { job in
            let result = Result { try index.mergeAndSave(photos: job.photos, forRoot: job.root) }
            // A failed save stays pending for a retry, and so does a snapshot that
            // was scheduled while this one was being written.
            if case .success = result { locked { pending.removeAll { $0.id == job.id } } }
            return Outcome(root: job.root, result: result)
        }
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body()
    }
}
