import CoreImage
import XCTest
@testable import PhotoCore

final class ProcessingProfileTests: XCTestCase {
    func testDisabledProfilerRecordsNothing() {
        let profiler = ProcessingProfiler(enabled: false)
        profiler.begin("basicTone")
        profiler.end("basicTone")
        let profile = profiler.snapshot()
        XCTAssertTrue(profile.stages.isEmpty)
        XCTAssertEqual(profile.totalMilliseconds, 0)
    }

    func testProfilerRecordsFinishedStagesOnly() {
        let profiler = ProcessingProfiler(enabled: true)
        profiler.begin("analyze")
        profiler.begin("basicTone")
        profiler.end("analyze")
        let profile = profiler.snapshot()
        XCTAssertEqual(profile.stages.map(\.name), ["analyze"])
        XCTAssertGreaterThanOrEqual(profile.totalMilliseconds, profile.stages[0].milliseconds)
    }

    func testDuplicateStageNamesSum() {
        let profile = ProcessingProfile(
            stages: [
                .init(name: "faceDetection", milliseconds: 2),
                .init(name: "faceDetection", milliseconds: 3),
                .init(name: "lut", milliseconds: 4),
            ],
            totalMilliseconds: 20)
        XCTAssertEqual(profile.stageMilliseconds["faceDetection"] ?? -1, 5)
        XCTAssertEqual(profile.stageMilliseconds["lut"] ?? -1, 4)
        XCTAssertTrue(profile.summary.hasPrefix("total="))
        XCTAssertTrue(profile.summary.contains("faceDetection="))
        XCTAssertTrue(profile.summary.contains("lut="))
    }

    func testDisabledProfilerCountsNothing() {
        let profiler = ProcessingProfiler(enabled: false)
        profiler.count("visionDetections")
        profiler.count("semanticMaskGenerations", by: 4)
        let profile = profiler.snapshot()
        XCTAssertTrue(profile.counters.isEmpty)
        XCTAssertEqual(profile.counter("visionDetections"), 0)
    }

    func testProfilerCountersAccumulateAndSummarize() {
        let profiler = ProcessingProfiler(enabled: true)
        profiler.count("visionDetections")
        profiler.count("visionDetections")
        profiler.count("semanticMaskGenerations", by: 3)
        let profile = profiler.snapshot()
        XCTAssertEqual(profile.counter("visionDetections"), 2)
        XCTAssertEqual(profile.counter("semanticMaskGenerations"), 3)
        XCTAssertEqual(profile.counters["cache.primary.hit"], nil)
        XCTAssertTrue(profile.summary.contains("counters["))
        XCTAssertTrue(profile.summary.contains("visionDetections=2"))
    }

    func testProcessedPhotoProfileDefaultsToNil() {
        let image = CIImage(color: CIColor.black).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8))
        let photo = ProcessedPhoto(image: image, report: ProcessingReport())
        XCTAssertNil(photo.profile)
    }

    func testEngineAttachesProfileWhenProfilerIsProvided() throws {
        let engine = PhotoEngine()
        let source = CIImage(color: CIColor(red: 0.4, green: 0.5, blue: 0.6))
            .cropped(to: CGRect(x: 0, y: 0, width: 16, height: 16))
        let output = try engine.process(source, settings: AdjustmentSettings(), lut: nil,
                                        profiler: ProcessingProfiler(enabled: true))
        let profile = try XCTUnwrap(output.profile)
        XCTAssertTrue(profile.stages.contains { $0.name == "basicTone" })
        XCTAssertGreaterThan(profile.totalMilliseconds, 0)
    }
}
