import XCTest
import Foundation
import CoreGraphics
import CoreImage
@testable import PhotoCore

/// P4-3：共享 `CIContext` 的行为契约。
///
/// 这些测试不去「测性能」，而是锁住三件更容易退化的东西：
/// 1. 上下文真的是共享的（多次访问同一实例、创建计数不增长）；
/// 2. 共享没有改变颜色空间语义（线性上下文渲染的中灰仍是线性 0.21x）；
/// 3. 依赖共享上下文的测量函数（天空占比）结果不变。
final class SharedRenderContextTests: XCTestCase {
    private static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

    func testSharedContextsStayIdenticalAcrossCalls() {
        let first = PhotoRenderContexts.linearRGBAf
        let second = PhotoRenderContexts.linearRGBAf
        XCTAssertTrue(first === second, "共享上下文必须是同一个实例")
        XCTAssertTrue(PhotoRenderContexts.unmanagedNoColor === PhotoRenderContexts.unmanagedNoColor)
        XCTAssertTrue(PhotoRenderContexts.defaultNoCache === PhotoRenderContexts.defaultNoCache)
    }

    func testCreationCounterDoesNotGrowWithUse() {
        // Touch every shared context first so lazy initialisation is complete.
        _ = PhotoRenderContexts.linearRGBAf
        _ = PhotoRenderContexts.unmanagedNoColor
        _ = PhotoRenderContexts.defaultNoCache
        let baseline = PhotoRenderContexts.sharedContextCreationCount
        for _ in 0..<50 {
            _ = PhotoRenderContexts.linearRGBAf
            _ = PhotoRenderContexts.unmanagedNoColor
            _ = PhotoRenderContexts.defaultNoCache
        }
        XCTAssertEqual(PhotoRenderContexts.sharedContextCreationCount, baseline,
                       "重复使用不得再创建上下文（P4-3 的核心约束）")
    }

    func testLinearContextKeepsLinearValues() throws {
        // Mid grey in sRGB is 0.5, which is ~0.2140 in linear light. If the shared
        // context silently switched colour spaces, this number would move to 0.5.
        let image = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1,
                                           colorSpace: Self.srgb)!)
            .cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8))
        var bitmap = [Float](repeating: 0, count: 8 * 8 * 4)
        let bounds = CGRect(x: 0, y: 0, width: 8, height: 8)
        bitmap.withUnsafeMutableBytes { raw in
            PhotoRenderContexts.linearRGBAf.render(
                image, toBitmap: raw.baseAddress!, rowBytes: 8 * 4 * MemoryLayout<Float>.stride,
                bounds: bounds, format: .RGBAf,
                colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        }
        XCTAssertEqual(Double(bitmap[0]), 0.2140, accuracy: 0.004)
    }

    func testSkyFractionMeasurementStillWorksOnSharedContext() throws {
        // Top half = bright blue sky, bottom half = dark ground.
        let width = 128, height = 128
        guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                     bytesPerRow: 0, space: Self.srgb,
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            return XCTFail("无法创建合成图")
        }
        // CGContext 的 y 轴向上：天空（画面顶部）在 y ∈ [h/2, h]。
        bitmap.setFillColor(CGColor(colorSpace: Self.srgb, components: [0.72, 0.84, 1.0, 1])!)
        bitmap.fill(CGRect(x: 0, y: height / 2, width: width, height: height / 2))
        bitmap.setFillColor(CGColor(colorSpace: Self.srgb, components: [0.12, 0.1, 0.08, 1])!)
        bitmap.fill(CGRect(x: 0, y: 0, width: width, height: height / 2))
        let image = CIImage(cgImage: try XCTUnwrap(bitmap.makeImage()))

        let before = PhotoRenderContexts.sharedContextCreationCount
        var fractions: [Double] = []
        for _ in 0..<10 {
            fractions.append(SkyEnhancementEngine.measureSkyFraction(image: image, horizonNormY: 0.5))
        }
        XCTAssertEqual(PhotoRenderContexts.sharedContextCreationCount, before,
                       "测量 10 次不得创建新上下文")
        let first = try XCTUnwrap(fractions.first)
        XCTAssertGreaterThan(first, 0.9, "上半天应为天空：\(first)")
        for value in fractions {
            XCTAssertEqual(value, first, accuracy: 1e-9, "同一输入必须给出同一测量值")
        }
    }

    func testSkyFractionIgnoresPixelsBelowHorizon() throws {
        let width = 64, height = 64
        guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                     bytesPerRow: 0, space: Self.srgb,
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            return XCTFail("无法创建合成图")
        }
        // CGContext 的 y 轴向上：画面底部（y ∈ [0, h/2]）填成天空色，
        // 上半部（y ∈ [h/2, h]）填成深色；地平线放在中间。
        // 统计只覆盖地平线以上的上半部，因此天空占比必须接近 0——
        // 若实现误把地平线以下也计入，结果会明显大于阈值。
        bitmap.setFillColor(CGColor(colorSpace: Self.srgb, components: [0.72, 0.84, 1.0, 1])!)
        bitmap.fill(CGRect(x: 0, y: 0, width: width, height: height / 2))
        bitmap.setFillColor(CGColor(colorSpace: Self.srgb, components: [0.12, 0.1, 0.08, 1])!)
        bitmap.fill(CGRect(x: 0, y: height / 2, width: width, height: height / 2))
        let image = CIImage(cgImage: try XCTUnwrap(bitmap.makeImage()))
        let fraction = SkyEnhancementEngine.measureSkyFraction(image: image, horizonNormY: 0.5)
        XCTAssertLessThan(fraction, 0.06, "地平线以下的像素不得计入天空占比：\(fraction)")
    }
}
