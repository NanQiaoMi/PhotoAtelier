import XCTest
import Foundation
@testable import PhotoCore

final class ExportTemplateTests: XCTestCase {
    private var temporaryDirectories: [URL] = []

    override func tearDown() {
        for directory in temporaryDirectories {
            try? FileManager.default.removeItem(at: directory)
        }
        temporaryDirectories = []
        super.tearDown()
    }

    func testQuickPresetHasExactShareReadyFields() {
        var current = ExportSettings()
        current.recursive = true
        current.format = .png
        current.colorSpace = .displayP3
        current.jpegQuality = 0.4
        current.suffix = "_other"
        current.stripMetadata = false
        current.resize = ExportResizeSettings(mode: .percent, longEdge: 900, percent: 50)
        current.fileNameTemplate = "{name}-{index}"
        current.watermark = WatermarkSettings(text: "WM")
        current.watermarkDualVersion = true
        current.deliveryPage = DeliverySettings()

        let settings = ExportTemplatePreset.quick.resolvedSettings(using: current)

        XCTAssertEqual(settings.format, .jpeg)
        XCTAssertEqual(settings.colorSpace, .sRGB)
        XCTAssertEqual(settings.jpegQuality, 0.90, accuracy: 1e-12)
        XCTAssertTrue(settings.recursive, "目录扫描行为不属于模板或预设")
        XCTAssertEqual(settings.suffix, "_graded")
        XCTAssertTrue(settings.stripMetadata)
        XCTAssertEqual(settings.resize?.mode, .longEdge)
        XCTAssertEqual(settings.resize?.longEdge, 2048)
        XCTAssertEqual(settings.resize?.percent, 100)
        XCTAssertNil(settings.fileNameTemplate)
        XCTAssertNil(settings.watermark)
        XCTAssertNil(settings.watermarkDualVersion)
        XCTAssertNil(settings.deliveryPage)
        XCTAssertEqual(ExportTemplatePreset.quick.title, "快速导出")
        XCTAssertEqual(ExportTemplatePreset.custom.title, "自定")
    }

    func testTemplateCodableRoundTrip() throws {
        var settings = sampleSettings()
        settings.watermark = WatermarkSettings(text: "光屿", opacity: 0.55)
        settings.watermarkDualVersion = true
        settings.deliveryPage = DeliverySettings()
        let template = ExportTemplate(
            name: "旅行交付",
            settings: settings,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )

        let data = try JSONEncoder().encode(template)
        let decoded = try JSONDecoder().decode(ExportTemplate.self, from: data)

        XCTAssertEqual(decoded, template)
        XCTAssertEqual(decoded.id, template.id)
        XCTAssertEqual(decoded.settings.watermark?.text, "光屿")
    }

    func testAppliedCopiesExportFieldsAndPreservesTargetRecursive() {
        var templateSettings = sampleSettings()
        templateSettings.format = .heic
        templateSettings.colorSpace = .displayP3
        templateSettings.jpegQuality = 0.72
        templateSettings.suffix = "_client"
        templateSettings.stripMetadata = false
        templateSettings.resize = ExportResizeSettings(mode: .percent, longEdge: 2048, percent: 75)
        templateSettings.fileNameTemplate = "{name}{suffix}-{index}"
        templateSettings.watermark = WatermarkSettings(text: "客户样片", opacity: 0.6)
        templateSettings.watermarkDualVersion = true
        templateSettings.deliveryPage = DeliverySettings()
        templateSettings.recursive = false

        let template = ExportTemplate(name: "客户", settings: templateSettings)
        var target = sampleSettings()
        target.recursive = true
        target.format = .tiff
        target.suffix = "_target"
        target.watermark = nil
        target.deliveryPage = nil

        let applied = template.applied(to: target)

        XCTAssertEqual(applied.format, .heic)
        XCTAssertEqual(applied.colorSpace, .displayP3)
        XCTAssertEqual(applied.jpegQuality, 0.72, accuracy: 1e-12)
        XCTAssertEqual(applied.suffix, "_client")
        XCTAssertFalse(applied.stripMetadata)
        XCTAssertEqual(applied.resize?.mode, .percent)
        XCTAssertEqual(applied.resize?.percent, 75)
        XCTAssertEqual(applied.fileNameTemplate, "{name}{suffix}-{index}")
        XCTAssertEqual(applied.watermark?.text, "客户样片")
        XCTAssertEqual(applied.watermarkDualVersion, true)
        XCTAssertNotNil(applied.deliveryPage)
        XCTAssertTrue(applied.recursive, "必须保留目标目录扫描行为")
        XCTAssertEqual(target.applying(template: template), applied)
    }

    func testNameValidationRejectsEmptyLongAndCaseInsensitiveDuplicates() throws {
        var store = try makeStore()
        let valid = ExportTemplate(name: "Wedding", settings: sampleSettings())

        assertInvalidConfiguration {
            _ = try store.upsert(ExportTemplate(name: "   ", settings: sampleSettings()))
        }
        assertInvalidConfiguration {
            _ = try store.upsert(
                ExportTemplate(name: String(repeating: "长", count: 41), settings: sampleSettings())
            )
        }

        try store.upsert(valid)
        XCTAssertEqual(store.templates.count, 1)
        XCTAssertEqual(store.templates.first?.name, "Wedding")

        assertInvalidConfiguration {
            _ = try store.upsert(
                ExportTemplate(name: " wedding ", settings: sampleSettings())
            )
        }

        var renamed = valid
        renamed.name = "  wedding  "
        try store.upsert(renamed)
        XCTAssertEqual(store.templates.count, 1)
        XCTAssertEqual(store.templates.first?.name, "wedding")
    }

    func testTemplateLimitRejectsFiftyFirstTemplate() throws {
        var store = try makeStore()
        let templates = (0..<50).map {
            ExportTemplate(name: "模板 \($0)", settings: sampleSettings())
        }
        try store.save(templates)
        XCTAssertEqual(store.templates.count, 50)

        assertInvalidConfiguration {
            _ = try store.upsert(
                ExportTemplate(name: "第 51 个", settings: sampleSettings())
            )
        }
        assertInvalidConfiguration {
            try store.save(
                templates + [ExportTemplate(name: "第 51 个", settings: sampleSettings())]
            )
        }
        XCTAssertEqual(store.templates.count, 50)
    }

    func testSettingsBoundaryValidation() throws {
        let invalidSettings: [(String, (inout ExportSettings) -> Void)] = [
            ("jpeg low", { $0.jpegQuality = -0.01 }),
            ("jpeg high", { $0.jpegQuality = 1.01 }),
            ("long edge low", { $0.resize = ExportResizeSettings(mode: .longEdge, longEdge: 15) }),
            ("long edge high", { $0.resize = ExportResizeSettings(mode: .longEdge, longEdge: 32_769) }),
            ("percent low", { $0.resize = ExportResizeSettings(mode: .percent, percent: 0.99) }),
            ("percent high", { $0.resize = ExportResizeSettings(mode: .percent, percent: 400.01) }),
            ("watermark low", { $0.watermark = WatermarkSettings(text: "WM", opacity: -0.01) }),
            ("watermark high", { $0.watermark = WatermarkSettings(text: "WM", opacity: 1.01) }),
            ("suffix slash", { $0.suffix = "_bad/name" }),
            ("suffix long", { $0.suffix = String(repeating: "s", count: 81) }),
            ("file name template empty", { $0.fileNameTemplate = "" }),
            ("file name template token", { $0.fileNameTemplate = "{name}-{date}" }),
            ("watermark empty text", { $0.watermark = WatermarkSettings(text: "   ") }),
            ("delivery empty title", {
                var delivery = DeliverySettings()
                delivery.title = "   "
                $0.deliveryPage = delivery
            })
        ]

        for (label, mutate) in invalidSettings {
            var store = try makeStore()
            var settings = sampleSettings()
            mutate(&settings)
            assertInvalidConfiguration(label) {
                _ = try store.upsert(ExportTemplate(name: label, settings: settings))
            }
        }

        var boundaryStore = try makeStore()
        var boundary = sampleSettings()
        boundary.jpegQuality = 0
        boundary.resize = ExportResizeSettings(mode: .longEdge, longEdge: 16, percent: 1)
        boundary.watermark = WatermarkSettings(text: "WM", opacity: 0)
        try boundaryStore.save([ExportTemplate(name: "下界", settings: boundary)])

        boundary.jpegQuality = 1
        boundary.resize = ExportResizeSettings(mode: .percent, longEdge: 32_768, percent: 400)
        boundary.watermark = WatermarkSettings(text: "WM", opacity: 1)
        try boundaryStore.save([ExportTemplate(name: "上界", settings: boundary)])
    }

    func testStoreSaveLoadUpsertAndDelete() throws {
        let directory = try makeTemporaryDirectory()
        let url = directory.appendingPathComponent("templates.json")
        var store = ExportTemplateStore(storageURL: url)
        let first = ExportTemplate(name: "网页", settings: sampleSettings())

        try store.save([first])
        XCTAssertEqual(store.templates, [first])

        var loaded = ExportTemplateStore(storageURL: url)
        XCTAssertEqual(try loaded.load(), [first])

        var updated = first
        updated.name = "网页精选"
        updated.settings.format = .png
        try loaded.upsert(updated)
        XCTAssertEqual(loaded.templates.count, 1)
        XCTAssertEqual(loaded.templates.first?.id, first.id)
        XCTAssertEqual(loaded.templates.first?.name, "网页精选")
        XCTAssertEqual(loaded.templates.first?.settings.format, .png)

        try loaded.delete(id: first.id)
        XCTAssertTrue(loaded.templates.isEmpty)

        var reloaded = ExportTemplateStore(storageURL: url)
        XCTAssertEqual(try reloaded.load(), [])
    }

    func testJSONIsDecodableAndContainsNoStoragePathOrPhotoPayload() throws {
        let directory = try makeTemporaryDirectory()
        let url = directory.appendingPathComponent("export-templates.json")
        var store = ExportTemplateStore(storageURL: url)
        let template = ExportTemplate(name: "客户交付", settings: sampleSettings())
        try store.save([template])

        let data = try Data(contentsOf: url)
        let decoded = try JSONDecoder().decode([ExportTemplate].self, from: data)
        XCTAssertEqual(decoded, [template])

        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertFalse(json.contains(directory.path))
        XCTAssertFalse(json.lowercased().contains("base64"))
        XCTAssertFalse(json.lowercased().contains(".jpg"))
    }

    private func sampleSettings() -> ExportSettings {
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

    private func makeStore() throws -> ExportTemplateStore {
        let directory = try makeTemporaryDirectory()
        return ExportTemplateStore(storageURL: directory.appendingPathComponent("templates.json"))
    }

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoAtelier-ExportTemplates-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        temporaryDirectories.append(url)
        return url
    }

    private func assertInvalidConfiguration(_ label: String = "",
                                            file: StaticString = #filePath,
                                            line: UInt = #line,
                                            _ expression: () throws -> Void) {
        do {
            try expression()
            XCTFail("Expected invalidConfiguration\(label.isEmpty ? "" : " for \(label)")",
                    file: file, line: line)
        } catch AtelierError.invalidConfiguration {
            return
        } catch {
            XCTFail("Expected invalidConfiguration, got \(error)", file: file, line: line)
        }
    }
}
