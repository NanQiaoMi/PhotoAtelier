import Foundation
import os

/// One captured pipeline stage timing.
///
/// Profiling is opt-in. When no profiler is supplied and `ATELIER_PROFILE` is not
/// enabled, `PhotoEngine.process` records nothing and the returned
/// `ProcessedPhoto.profile` stays `nil`; pixel output and recipe bytes are unaffected.
public struct ProcessingProfile: Equatable, Sendable {
    public struct Stage: Equatable, Sendable {
        public let name: String
        /// CPU wall time between `begin` and `end`. Core Image builds filter
        /// graphs lazily, so a stage that only composes filters can be near zero;
        /// stages that synchronize (Vision, area statistics, explicit renders)
        /// include that work. Use the preview first-frame/step timings or
        /// Instruments signposts for GPU execution cost.
        public let milliseconds: Double

        public init(name: String, milliseconds: Double) {
            self.name = name
            self.milliseconds = milliseconds
        }
    }

    /// Stages in the order they finished. Nested stages therefore appear before
    /// their enclosing stage; callers that need a flat map use `stageMilliseconds`.
    public let stages: [Stage]
    /// Wall time from profiler creation to `snapshot()`.
    public let totalMilliseconds: Double
    /// Opt-in event counts (Vision passes, mask generations, cache hits/misses,
    /// context creations, …). Empty when profiling is off, so they never reach a
    /// recipe or manifest and add no allocation to the normal path.
    public let counters: [String: Int]

    public init(stages: [Stage], totalMilliseconds: Double, counters: [String: Int] = [:]) {
        self.stages = stages
        self.totalMilliseconds = totalMilliseconds
        self.counters = counters
    }

    /// Count for `name`, or zero when the event never happened.
    public func counter(_ name: String) -> Int { counters[name] ?? 0 }

    /// Sum of repeated stage names, suitable for JSON/report output.
    public var stageMilliseconds: [String: Double] {
        var result: [String: Double] = [:]
        for stage in stages { result[stage.name, default: 0] += stage.milliseconds }
        return result
    }

    /// One-line summary for `os_log` output.
    public var summary: String {
        let stageText = stages
            .map { String(format: "%@=%.1fms", $0.name, $0.milliseconds) }
            .joined(separator: " ")
        let total = String(format: "total=%.1fms", totalMilliseconds)
        let stageSummary = stageText.isEmpty ? total : "\(total) \(stageText)"
        guard !counters.isEmpty else { return stageSummary }
        let counterText = counters
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: " ")
        return "\(stageSummary) counters[\(counterText)]"
    }
}

/// Opt-in stage timer used by the processing pipeline and the app's preview loop.
///
/// The counterpart is deliberately tiny: when profiling is off, `begin`/`end` are
/// never called because callers hold an optional profiler that is `nil`. When it is
/// on, each stage also emits an `os_signpost` interval for Instruments.
///
/// The recorded milliseconds are CPU intervals, not GPU kernel time. A Core Image
/// stage that only appends filters returns immediately; the real pixel work happens
/// when the caller renders the final image. This is still useful for finding CPU
/// orchestration and forced GPU→CPU sync points, but it is not a per-stage GPU
/// breakdown.
///
/// The profiler is not thread-safe; use one instance per `PhotoEngine.process`
/// call (the engine does this) or per preview work item (the app does this).
public final class ProcessingProfiler {
    public static let environmentVariable = "ATELIER_PROFILE"

    /// `ATELIER_PROFILE=1|true|yes` enables the default profiler.
    /// Cached at first access: the app's environment is fixed at launch, and this
    /// keeps the profiling-off path to a single branch per process/preview call.
    public static var isEnvironmentEnabled: Bool { environmentEnabled }

    private static let environmentEnabled: Bool = {
        let value = ProcessInfo.processInfo.environment[environmentVariable]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return value == "1" || value == "true" || value == "yes"
    }()

    public let isEnabled: Bool
    private let startedAt: UInt64
    private var starts: [String: UInt64] = [:]
    private var intervals: [String: OSSignpostID] = [:]
    private var stages: [ProcessingProfile.Stage] = []
    private var counters: [String: Int] = [:]
    private let signpostLog = OSLog(subsystem: "com.photoatelier.core", category: "pipeline")

    public init(enabled: Bool = ProcessingProfiler.isEnvironmentEnabled) {
        self.isEnabled = enabled
        self.startedAt = Measure.now()
    }

    /// Returns a profiler only when the environment variable asks for one.
    public static func optional() -> ProcessingProfiler? {
        isEnvironmentEnabled ? ProcessingProfiler(enabled: true) : nil
    }

    /// Starts a stage. Calling `begin` twice for the same live stage is ignored.
    public func begin(_ name: String) {
        guard isEnabled, starts[name] == nil else { return }
        starts[name] = Measure.now()
        let id = OSSignpostID(log: signpostLog)
        intervals[name] = id
        os_signpost(.begin, log: signpostLog, name: "PipelineStage", signpostID: id,
                    "%{public}@", name as NSString)
    }

    /// Ends a stage and records its wall time. Unknown or already-ended names are ignored.
    public func end(_ name: String) {
        guard isEnabled, let start = starts.removeValue(forKey: name) else { return }
        stages.append(ProcessingProfile.Stage(name: name,
                                               milliseconds: Measure.elapsed(since: start)))
        if let id = intervals.removeValue(forKey: name) {
            os_signpost(.end, log: signpostLog, name: "PipelineStage", signpostID: id,
                        "%{public}@", name as NSString)
        }
    }

    /// Records one opt-in event (Vision pass, mask generation, cache hit, …).
    /// No-op when profiling is off, so callers can stay branch-free in hot paths.
    public func count(_ name: String, by amount: Int = 1) {
        guard isEnabled, amount != 0 else { return }
        counters[name, default: 0] += amount
    }

    /// Captures the recorded stages and counters. `totalMilliseconds` starts at
    /// profiler creation.
    public func snapshot() -> ProcessingProfile {
        ProcessingProfile(stages: stages,
                          totalMilliseconds: isEnabled ? Measure.elapsed(since: startedAt) : 0,
                          counters: counters)
    }
}
