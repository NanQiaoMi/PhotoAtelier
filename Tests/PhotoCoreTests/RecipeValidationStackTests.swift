import XCTest
@testable import PhotoCore

/// Batch export validates recipes on a dispatch-queue thread, which has a 512 KB
/// stack. `Recipe.validateVersion()` once needed about 1.6 MB in unoptimized
/// builds and crashed there. A regression overflows the stack, so it shows up as
/// a crashed test process rather than a failed assertion.
final class RecipeValidationStackTests: XCTestCase {
    private static let dispatchThreadStackSize = 512 * 1024

    private final class ResultBox<T> { var value: Result<T, Error>? }

    /// Runs `body` on a thread whose stack is exactly as small as a dispatch worker's.
    private func onDispatchSizedStack<T>(_ body: @escaping () throws -> T) throws -> T {
        let box = ResultBox<T>()
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            box.value = Result { try body() }
            done.signal()
        }
        thread.stackSize = Self.dispatchThreadStackSize
        XCTAssertEqual(thread.stackSize, Self.dispatchThreadStackSize)
        thread.start()
        done.wait()
        return try XCTUnwrap(box.value).get()
    }

    private func populatedSettings() -> AdjustmentSettings {
        var settings = AdjustmentSettings()
        settings.noseReshape = NoseReshapeSettings(enabled: true, nose3DContour: 0.35)
        settings.liquify = FaceReshapeSettings(preset: .youthful)
        settings.masks = [LocalMask()]
        let profile = PersonPortraitProfile(
            eyebrowReshapeOverride: EyebrowReshapeSettings(enabled: true, browSymmetry: 0.35))
        settings.multiPerson = MultiPersonSettings(enabled: true,
                                                   demographicDefaults: [.femaleAdult: profile],
                                                   individualProfiles: [profile])
        return settings
    }

    private func populatedRecipe(version: Int) -> Recipe {
        var recipe = Recipe(adjustments: populatedSettings(),
                            automatic: AutomaticBatchRecipe(styleID: "balanced",
                                                            baseline: populatedSettings(),
                                                            referenceSettings: populatedSettings()))
        recipe.version = version
        return recipe
    }

    func testEverySupportedVersionValidatesOnDispatchSizedStack() throws {
        for version in 1...34 {
            var recipe = Recipe()
            recipe.version = version
            XCTAssertNoThrow(try onDispatchSizedStack { try recipe.validateVersion() },
                             "neutral v\(version) recipe must validate")
        }
    }

    func testPopulatedRecipeIsAcceptedAndRejectedOnDispatchSizedStack() throws {
        let current = populatedRecipe(version: 34)
        XCTAssertNoThrow(try onDispatchSizedStack { try current.validateVersion() })

        // Gates run newest first, so the v32 override is reported before the
        // v29 nose reshape, which in turn hides the v11 liquify settings.
        for (version, expected) in [(31, "配方版本 32"), (9, "配方版本 32")] {
            let outdated = populatedRecipe(version: version)
            XCTAssertThrowsError(try onDispatchSizedStack { try outdated.validateVersion() }) { error in
                XCTAssertTrue(error.localizedDescription.contains(expected), error.localizedDescription)
            }
        }
    }

    /// The master-version comparison preview asks for the required version on the
    /// preview queue. This overflowed 512 KB even in optimized builds.
    func testRequiredRecipeVersionFitsDispatchSizedStack() throws {
        let neutral = try onDispatchSizedStack {
            PhotoEngine.requiredRecipeVersion(adjustments: AdjustmentSettings(), automatic: nil)
        }
        XCTAssertEqual(neutral, 9)

        let recipe = populatedRecipe(version: 34)
        let populated = try onDispatchSizedStack {
            PhotoEngine.requiredRecipeVersion(adjustments: recipe.adjustments, automatic: recipe.automatic)
        }
        XCTAssertEqual(populated, 32)
        let automaticOnly = try onDispatchSizedStack {
            PhotoEngine.requiredRecipeVersion(adjustments: AdjustmentSettings(), automatic: recipe.automatic)
        }
        XCTAssertEqual(automaticOnly, 32)
    }

    /// The whole synchronous chain of a batch export: `run` → `validateRecipe` →
    /// `validateVersion`, followed by settings validation and manifest creation.
    func testBatchRunEntryFitsDispatchSizedStack() throws {
        let root = try TestFiles.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let input = root.appendingPathComponent("input", isDirectory: true)
        let output = root.appendingPathComponent("output", isDirectory: true)
        try FileManager.default.createDirectory(at: input, withIntermediateDirectories: true)

        let recipe = populatedRecipe(version: 34)
        let summary = try onDispatchSizedStack {
            try BatchProcessor().run(items: [], inputRoot: input, outputRoot: output,
                                     recipe: recipe, lut: nil,
                                     cancellation: CancellationToken()) { _ in }
        }
        XCTAssertEqual(summary.failed, 0)
        XCTAssertFalse(summary.cancelled)
    }
}
