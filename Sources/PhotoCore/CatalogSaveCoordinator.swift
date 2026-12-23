import Foundation

/// Debounces catalog writes and lets callers force the pending one to disk.
/// Every request carries its own folder root and photo snapshot, so switching
/// folders can neither drop a pending save nor write it to the wrong catalog.
/// Call `schedule` and `flush` from one thread (the main thread in the app).
public final class CatalogSaveCoordinator {
    public struct Outcome {
        public let root: URL
        /// `.success(url)` carries the backup of a corrupt catalog, if there was one.
        public let result: Result<URL?, Error>
    }

    private let index: PhotoLibraryIndex
    private let delay: TimeInterval
    private let queue = DispatchQueue(label: "PhotoAtelier.catalog-save", qos: .utility)
    /// Only accessed on `queue`.
    private var pending: (id: UUID, root: URL, photos: [PhotoItem])?
    private let onOutcome: (Outcome) -> Void

    /// `onOutcome` runs on the save queue for debounced saves only; `flush`
    /// returns its outcome directly.
    public init(index: PhotoLibraryIndex, delay: TimeInterval = 0.35,
                onOutcome: @escaping (Outcome) -> Void = { _ in }) {
        self.index = index
        self.delay = delay
        self.onOutcome = onOutcome
    }

    public func schedule(photos: [PhotoItem], root: URL) {
        let id = UUID()
        queue.async { [self] in
            // Same folder: the newer snapshot supersedes. Other folder: write first.
            if let previous = pending, previous.root.standardizedFileURL != root.standardizedFileURL,
               let outcome = writePending() {
                onOutcome(outcome)
            }
            pending = (id, root, photos)
        }
        queue.asyncAfter(deadline: .now() + delay) { [self] in
            guard pending?.id == id, let outcome = writePending() else { return }
            onOutcome(outcome)
        }
    }

    /// Writes the pending save now and waits for it. Returns nil if nothing was pending.
    @discardableResult
    public func flush() -> Outcome? {
        queue.sync { writePending() }
    }

    private func writePending() -> Outcome? {
        guard let job = pending else { return nil }
        let result = Result { try index.mergeAndSave(photos: job.photos, forRoot: job.root) }
        // A failed save stays pending so that a later flush can retry it.
        if case .success = result { pending = nil }
        return Outcome(root: job.root, result: result)
    }
}
