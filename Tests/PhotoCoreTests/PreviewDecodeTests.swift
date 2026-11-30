import XCTest
import Foundation
import CoreGraphics
import CoreImage
import ImageIO
import UniformTypeIdentifiers
@testable import PhotoCore

/// P4-2: preview callers must receive a bounded proxy without changing the
/// full-resolution `load` contract used by export, native inspection and batch.
final class PreviewDecodeTests: XCTestCase {
    private static let context = CIContext(options: [.cacheIntermediates: false])
    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    func testPreviewLoadBoundsLongestSideAndAppliesOrientation() throws {
        let temp = try TestFiles.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }
        let url = temp.appendingPathComponent("oriented.tiff")
        try TestFiles.writeFixture(to: url, width: 8, height: 6, orientation: 6, type: .tiff)

        let loaded = try PhotoLoader.loadPreview(url: url, maxDimension: 4, lensCorrection: false)
        XCTAssertLessThanOrEqual(max(loaded.image.extent.width, loaded.image.extent.height), 4.001)
        XCTAssertLessThan(loaded.image.extent.width, loaded.image.extent.height,
                          "orientation 6 must turn the landscape source portrait")
        XCTAssertEqual((loaded.properties[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue, 1)
        XCTAssertEqual((loaded.properties[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue, 6,
                       "metadata must keep the full oriented width, not the proxy width")
        XCTAssertEqual((loaded.properties[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue, 8)
        XCTAssertFalse(loaded.report.inputWasRAW)
    }

    func testPreviewLoadRejectsMultiPageAndUnsupportedSources() throws {
        let temp = try TestFiles.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }
        let multipage = temp.appendingPathComponent("multipage.tiff")
        try TestFiles.writeMultiPageTIFF(to: multipage, frameCount: 2)
        XCTAssertThrowsError(try PhotoLoader.loadPreview(url: multipage, maxDimension: 100,
                                                         lensCorrection: false)) { error in
            guard case AtelierError.imageRead(let message) = error else {
                return XCTFail("expected imageRead, got \(error)")
            }
            XCTAssertTrue(message.contains("单页"), message)
        }

        let unsupported = temp.appendingPathComponent("photo.txt")
        try Data("not an image".utf8).write(to: unsupported)
        XCTAssertThrowsError(try PhotoLoader.loadPreview(url: unsupported, maxDimension: 100,
                                                         lensCorrection: false)) { error in
            guard case AtelierError.imageRead(let message) = error else {
                return XCTFail("expected imageRead, got \(error)")
            }
            XCTAssertTrue(message.contains("不支持"), message)
        }
    }

    func testPreviewLoadSmallSourceKeepsExactPixelsAndDimensions() throws {
        let temp = try TestFiles.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }
        let url = temp.appendingPathComponent("small.png")
        try TestFiles.writeFixture(to: url, width: 3, height: 2)

        let preview = try PhotoLoader.loadPreview(url: url, maxDimension: 100, lensCorrection: false)
        let full = try PhotoLoader.load(url: url, lensCorrection: false)
        XCTAssertEqual(preview.image.extent, full.image.extent)
        XCTAssertEqual(try renderedPixels(preview.image), try renderedPixels(full.image))
    }

    func testPreviewLoadDoesNotChangeFullLoad() throws {
        let temp = try TestFiles.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }
        let url = temp.appendingPathComponent("photo.png")
        try TestFiles.writeFixture(to: url, width: 8, height: 6)

        _ = try PhotoLoader.loadPreview(url: url, maxDimension: 4, lensCorrection: false)
        let full = try PhotoLoader.load(url: url, lensCorrection: false)
        XCTAssertEqual(full.image.extent.width, 8)
        XCTAssertEqual(full.image.extent.height, 6)
    }

    func testPreviewLoadKeepsLensCorrectionWarnings() throws {
        let temp = try TestFiles.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }
        let url = temp.appendingPathComponent("photo.png")
        try TestFiles.writeFixture(to: url, width: 8, height: 6)

        let loaded = try PhotoLoader.loadPreview(url: url, maxDimension: 4, lensCorrection: true)
        XCTAssertFalse(loaded.report.warnings.isEmpty,
                       "a source without usable lens metadata must keep its warning")
    }

    func testPreviewProxyStaysCloseToFullAffineDownscale() throws {
        let temp = try TestFiles.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }
        let url = temp.appendingPathComponent("gradient.png")
        try writeGradient(to: url, width: 600, height: 400)

        let preview = try PhotoLoader.loadPreview(url: url, maxDimension: 300, lensCorrection: false)
        let full = try PhotoLoader.load(url: url, lensCorrection: false)
        XCTAssertNotNil(preview.image.colorSpace, "preview proxy must keep a color-space tag")
        let scale = min(1, CGFloat(300) / max(full.image.extent.width, full.image.extent.height))
        let legacy = full.image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))

        let actual = try renderedRaster(preview.image)
        let expected = try renderedRaster(legacy)
        XCTAssertEqual(actual.width, expected.width)
        XCTAssertEqual(actual.height, expected.height)

        var total = 0.0
        var samples = 0
        for y in 0..<actual.height {
            for x in 0..<actual.width {
                let a = y * actual.bytesPerRow + x * 4
                let b = y * expected.bytesPerRow + x * 4
                for channel in 0..<3 {
                    total += abs(Double(actual.bytes[a + channel]) - Double(expected.bytes[b + channel]))
                    samples += 1
                }
            }
        }
        let meanDelta = total / Double(max(1, samples))
        XCTAssertLessThan(meanDelta, 5.0,
                          "preview proxy must stay visually close to the legacy downscale (mean Δ \(meanDelta))")
    }

    // MARK: - Helpers

    private func writeGradient(to url: URL, width: Int, height: Int) throws {
        guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                     bytesPerRow: 0, space: sRGB,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw AtelierError.imageWrite("无法创建渐变测试图")
        }
        for x in 0..<width {
            let fx = CGFloat(x) / CGFloat(max(1, width - 1))
            let color = CGColor(red: 0.08 + 0.84 * fx,
                                green: 0.15 + 0.65 * (1 - fx * 0.6),
                                blue: 0.25 + 0.35 * (1 - fx),
                                alpha: 1)
            bitmap.setFillColor(color)
            bitmap.fill(CGRect(x: x, y: 0, width: 1, height: height))
        }
        guard let image = bitmap.makeImage(),
              let destination = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw AtelierError.imageWrite("无法创建渐变测试图目标")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw AtelierError.imageWrite("无法写入渐变测试图")
        }
    }

    private func renderedPixels(_ image: CIImage) throws -> [UInt8] {
        let raster = try renderedRaster(image)
        return raster.bytes
    }

    private func renderedRaster(_ image: CIImage) throws -> (width: Int, height: Int,
                                                             bytesPerRow: Int, bytes: [UInt8]) {
        let extent = image.extent.integral
        guard let cgImage = Self.context.createCGImage(image, from: extent, format: .RGBA8,
                                                       colorSpace: sRGB, deferred: false),
              let data = cgImage.dataProvider?.data,
              let pointer = CFDataGetBytePtr(data) else {
            throw AtelierError.imageRead("测试栅格化失败")
        }
        return (cgImage.width, cgImage.height, cgImage.bytesPerRow,
                Array(UnsafeBufferPointer(start: pointer, count: CFDataGetLength(data))))
    }
}
