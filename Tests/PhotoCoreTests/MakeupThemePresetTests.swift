import Foundation
import XCTest
@testable import PhotoCore

/// Pure value tests for the make-up theme macros. No photos, GPU or network are
/// involved: the themes only write existing `MakeupSettings` fields.
final class MakeupThemePresetTests: XCTestCase {
    func testThemesAreNonNeutralValidAndDistinct() {
        let presets = MakeupThemePreset.allCases
        XCTAssertEqual(presets.count, 4)

        for preset in presets {
            let settings = preset.settings
            XCTAssertFalse(settings.isNeutral, "\(preset.rawValue) must be non-neutral")
            XCTAssertNoThrow(try settings.validated())
            XCTAssertFalse(preset.title.isEmpty)
            XCTAssertFalse(preset.summary.isEmpty)
            XCTAssertEqual(preset.id, preset.rawValue)
        }

        for firstIndex in presets.indices {
            for secondIndex in presets.indices where secondIndex > firstIndex {
                let first = presets[firstIndex]
                let second = presets[secondIndex]
                XCTAssertNotEqual(first.settings, second.settings)
                XCTAssertGreaterThan(maximumDifference(first.settings, second.settings), 0.08,
                                     "\(first.rawValue) and \(second.rawValue) must be visually distinct")
            }
        }
    }

    func testInterpolationEndpointsReturnExactCopiesAndClampStrength() {
        let source = MakeupSettings(
            lipIntensity: 0.17,
            browDensity: 0.23,
            cheekIntensity: 0.31,
            cheekRadius: 0.47,
            eyeshadowIntensity: 0.12,
            eyelinerIntensity: 0.21,
            eyelashIntensity: 0.33,
            irisIntensity: 0.14,
            catchlightIntensity: 0.26,
            highlightIntensity: 0.19,
            contourIntensity: 0.27)

        for preset in MakeupThemePreset.allCases {
            XCTAssertEqual(MakeupThemeMath.interpolated(from: source,
                                                        to: preset.settings,
                                                        strength: 0),
                           source)
            XCTAssertEqual(MakeupThemeMath.interpolated(from: source,
                                                        to: preset.settings,
                                                        strength: 1),
                           preset.settings)
            XCTAssertEqual(MakeupThemeMath.interpolated(from: source,
                                                        to: preset.settings,
                                                        strength: -2.5),
                           source)
            XCTAssertEqual(MakeupThemeMath.interpolated(from: source,
                                                        to: preset.settings,
                                                        strength: 2.5),
                           preset.settings)
        }
    }

    func testHalfStrengthInterpolatesEveryNumericFieldAndColorChannel() {
        let from = MakeupSettings(
            lipColor: SRGBColor(red: 0.10, green: 0.20, blue: 0.30),
            lipIntensity: 0.20,
            browColor: SRGBColor(red: 0.20, green: 0.30, blue: 0.40),
            browDensity: 0.10,
            cheekColor: SRGBColor(red: 0.30, green: 0.40, blue: 0.50),
            cheekIntensity: 0.30,
            cheekRadius: 0.40,
            eyeshadowColor: SRGBColor(red: 0.40, green: 0.50, blue: 0.60),
            eyeshadowIntensity: 0.10,
            eyelinerColor: SRGBColor(red: 0.10, green: 0.20, blue: 0.30),
            eyelinerIntensity: 0.20,
            eyelashIntensity: 0.30,
            irisColor: SRGBColor(red: 0.20, green: 0.30, blue: 0.40),
            irisIntensity: 0.40,
            catchlightIntensity: 0.10,
            highlightIntensity: 0.50,
            contourIntensity: 0.20)
        let to = MakeupSettings(
            lipColor: SRGBColor(red: 0.30, green: 0.40, blue: 0.50),
            lipIntensity: 0.60,
            browColor: SRGBColor(red: 0.40, green: 0.50, blue: 0.60),
            browDensity: 0.50,
            cheekColor: SRGBColor(red: 0.50, green: 0.60, blue: 0.70),
            cheekIntensity: 0.70,
            cheekRadius: 0.80,
            eyeshadowColor: SRGBColor(red: 0.60, green: 0.70, blue: 0.80),
            eyeshadowIntensity: 0.50,
            eyelinerColor: SRGBColor(red: 0.30, green: 0.40, blue: 0.50),
            eyelinerIntensity: 0.60,
            eyelashIntensity: 0.70,
            irisColor: SRGBColor(red: 0.40, green: 0.50, blue: 0.60),
            irisIntensity: 0.80,
            catchlightIntensity: 0.50,
            highlightIntensity: 0.90,
            contourIntensity: 0.60)
        let expected = MakeupSettings(
            lipColor: SRGBColor(red: 0.20, green: 0.30, blue: 0.40),
            lipIntensity: 0.40,
            browColor: SRGBColor(red: 0.30, green: 0.40, blue: 0.50),
            browDensity: 0.30,
            cheekColor: SRGBColor(red: 0.40, green: 0.50, blue: 0.60),
            cheekIntensity: 0.50,
            cheekRadius: 0.60,
            eyeshadowColor: SRGBColor(red: 0.50, green: 0.60, blue: 0.70),
            eyeshadowIntensity: 0.30,
            eyelinerColor: SRGBColor(red: 0.20, green: 0.30, blue: 0.40),
            eyelinerIntensity: 0.40,
            eyelashIntensity: 0.50,
            irisColor: SRGBColor(red: 0.30, green: 0.40, blue: 0.50),
            irisIntensity: 0.60,
            catchlightIntensity: 0.30,
            highlightIntensity: 0.70,
            contourIntensity: 0.40)

        assertSettingsEqual(MakeupThemeMath.interpolated(from: from, to: to, strength: 0.5),
                            expected)
    }

    func testInterpolationClampsOutOfRangeRadiiIntensitiesAndColors() {
        var low = MakeupSettings(cheekRadius: 0.05)
        low.lipColor = SRGBColor(red: -0.2, green: 0.5, blue: 1.2)
        low.lipIntensity = 1.4
        low.eyelinerIntensity = -0.3

        var high = MakeupSettings(cheekRadius: 1.6)
        high.lipColor = SRGBColor(red: 1.2, green: 0.5, blue: -0.2)
        high.lipIntensity = -0.8
        high.eyelinerIntensity = 1.7

        let atStart = MakeupThemeMath.interpolated(from: low, to: high, strength: 0)
        XCTAssertEqual(atStart.cheekRadius, 0.2, accuracy: 1e-12)
        XCTAssertEqual(atStart.lipIntensity, 1.0, accuracy: 1e-12)
        XCTAssertEqual(atStart.eyelinerIntensity, 0.0, accuracy: 1e-12)
        XCTAssertEqual(atStart.lipColor.red, 0.0, accuracy: 1e-12)
        XCTAssertEqual(atStart.lipColor.blue, 1.0, accuracy: 1e-12)

        let atEnd = MakeupThemeMath.interpolated(from: low, to: high, strength: 1)
        XCTAssertEqual(atEnd.cheekRadius, 1.0, accuracy: 1e-12)
        XCTAssertEqual(atEnd.lipIntensity, 0.0, accuracy: 1e-12)
        XCTAssertEqual(atEnd.eyelinerIntensity, 1.0, accuracy: 1e-12)
        XCTAssertEqual(atEnd.lipColor.red, 1.0, accuracy: 1e-12)
        XCTAssertEqual(atEnd.lipColor.blue, 0.0, accuracy: 1e-12)

        let tinyRadius = MakeupSettings(cheekRadius: 0.05)
        let smallRadius = MakeupSettings(cheekRadius: 0.15)
        XCTAssertEqual(MakeupThemeMath.interpolated(from: tinyRadius,
                                                    to: smallRadius,
                                                    strength: 0.5).cheekRadius,
                       0.2, accuracy: 1e-12)

        var hotLow = MakeupSettings(lipIntensity: 1.2)
        var hotHigh = MakeupSettings(lipIntensity: 1.4)
        XCTAssertEqual(MakeupThemeMath.interpolated(from: hotLow,
                                                    to: hotHigh,
                                                    strength: 0.5).lipIntensity,
                       1.0, accuracy: 1e-12)
        hotLow.lipIntensity = -0.4
        hotHigh.lipIntensity = -0.2
        XCTAssertEqual(MakeupThemeMath.interpolated(from: hotLow,
                                                    to: hotHigh,
                                                    strength: 0.5).lipIntensity,
                       0.0, accuracy: 1e-12)
    }

    func testMatchRoundTripToleranceBoundaryAndNoMatch() {
        for preset in MakeupThemePreset.allCases {
            XCTAssertEqual(MakeupThemeMath.match(settings: preset.settings), preset)
            XCTAssertEqual(MakeupThemeMath.match(settings: preset.settings, tolerance: 0), preset)
        }

        var insideTolerance = MakeupThemePreset.natural.settings
        insideTolerance.lipIntensity += 0.079
        XCTAssertEqual(MakeupThemeMath.match(settings: insideTolerance, tolerance: 0.08), .natural)

        var outsideTolerance = MakeupThemePreset.natural.settings
        outsideTolerance.lipIntensity += 0.081
        XCTAssertNil(MakeupThemeMath.match(settings: outsideTolerance, tolerance: 0.08))

        let midpoint = MakeupThemeMath.interpolated(from: MakeupThemePreset.retroHK.settings,
                                                    to: MakeupThemePreset.evening.settings,
                                                    strength: 0.5)
        XCTAssertNil(MakeupThemeMath.match(settings: midpoint, tolerance: 0.08),
                     "A tie between two themes must stay labelled custom")

        XCTAssertNil(MakeupThemeMath.match(settings: MakeupSettings()))
        XCTAssertNil(MakeupThemeMath.match(settings: MakeupSettings(lipIntensity: 0.5),
                                          tolerance: 0.01))
    }

    func testCodableRoundTripUsesRawValue() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        let data = try encoder.encode(MakeupThemePreset.retroHK)
        XCTAssertEqual(String(data: data, encoding: .utf8), "\"retroHK\"")
        XCTAssertEqual(try decoder.decode(MakeupThemePreset.self, from: data), .retroHK)

        let all = MakeupThemePreset.allCases
        let allData = try encoder.encode(all)
        XCTAssertEqual(try decoder.decode([MakeupThemePreset].self, from: allData), all)
    }

    func testDefaultMakeupSettingsDoesNotMatchAnyTheme() {
        let neutral = MakeupSettings()
        XCTAssertTrue(neutral.isNeutral)
        XCTAssertNil(MakeupThemeMath.match(settings: neutral))

        for preset in MakeupThemePreset.allCases {
            XCTAssertNotEqual(neutral, preset.settings)
            XCTAssertGreaterThan(maximumDifference(neutral, preset.settings), 0.08)
        }
    }

    // MARK: - Helpers

    private func maximumDifference(_ lhs: MakeupSettings,
                                   _ rhs: MakeupSettings) -> Double {
        let numeric = [
            abs(lhs.lipIntensity - rhs.lipIntensity),
            abs(lhs.browDensity - rhs.browDensity),
            abs(lhs.cheekIntensity - rhs.cheekIntensity),
            abs(lhs.cheekRadius - rhs.cheekRadius),
            abs(lhs.eyeshadowIntensity - rhs.eyeshadowIntensity),
            abs(lhs.eyelinerIntensity - rhs.eyelinerIntensity),
            abs(lhs.eyelashIntensity - rhs.eyelashIntensity),
            abs(lhs.irisIntensity - rhs.irisIntensity),
            abs(lhs.catchlightIntensity - rhs.catchlightIntensity),
            abs(lhs.highlightIntensity - rhs.highlightIntensity),
            abs(lhs.contourIntensity - rhs.contourIntensity)
        ]
        let colors = [
            channelDifference(lhs.lipColor, rhs.lipColor),
            channelDifference(lhs.browColor, rhs.browColor),
            channelDifference(lhs.cheekColor, rhs.cheekColor),
            channelDifference(lhs.eyeshadowColor, rhs.eyeshadowColor),
            channelDifference(lhs.eyelinerColor, rhs.eyelinerColor),
            channelDifference(lhs.irisColor, rhs.irisColor)
        ]
        return max(numeric.max() ?? 0, colors.max() ?? 0)
    }

    private func channelDifference(_ lhs: SRGBColor, _ rhs: SRGBColor) -> Double {
        max(abs(lhs.red - rhs.red), abs(lhs.green - rhs.green), abs(lhs.blue - rhs.blue))
    }

    private func assertSettingsEqual(_ actual: MakeupSettings,
                                     _ expected: MakeupSettings,
                                     accuracy: Double = 1e-12,
                                     file: StaticString = #filePath,
                                     line: UInt = #line) {
        assertColorEqual(actual.lipColor, expected.lipColor, accuracy: accuracy, file: file, line: line)
        assertColorEqual(actual.browColor, expected.browColor, accuracy: accuracy, file: file, line: line)
        assertColorEqual(actual.cheekColor, expected.cheekColor, accuracy: accuracy, file: file, line: line)
        assertColorEqual(actual.eyeshadowColor, expected.eyeshadowColor, accuracy: accuracy, file: file, line: line)
        assertColorEqual(actual.eyelinerColor, expected.eyelinerColor, accuracy: accuracy, file: file, line: line)
        assertColorEqual(actual.irisColor, expected.irisColor, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.lipIntensity, expected.lipIntensity, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.browDensity, expected.browDensity, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.cheekIntensity, expected.cheekIntensity, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.cheekRadius, expected.cheekRadius, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.eyeshadowIntensity, expected.eyeshadowIntensity, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.eyelinerIntensity, expected.eyelinerIntensity, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.eyelashIntensity, expected.eyelashIntensity, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.irisIntensity, expected.irisIntensity, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.catchlightIntensity, expected.catchlightIntensity, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.highlightIntensity, expected.highlightIntensity, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.contourIntensity, expected.contourIntensity, accuracy: accuracy, file: file, line: line)
    }

    private func assertColorEqual(_ actual: SRGBColor,
                                  _ expected: SRGBColor,
                                  accuracy: Double,
                                  file: StaticString,
                                  line: UInt) {
        XCTAssertEqual(actual.red, expected.red, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.green, expected.green, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(actual.blue, expected.blue, accuracy: accuracy, file: file, line: line)
    }
}
