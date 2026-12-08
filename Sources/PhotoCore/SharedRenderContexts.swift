import CoreImage
import CoreGraphics
import Foundation

/// 模块内共享的 `CIContext`。
///
/// 背景（P4-3）：`CIContext` 的创建是毫秒级固定成本（Metal 设备查询 + 内置 kernel 编译），
/// 而若干「测量型」函数（天空占比、景深采样、缩略图回退）此前每次调用都新建一个。
/// 在全模块开启人像/天空/景深的情况下，这些一次性成本会在每帧预览上重复出现。
///
/// 设计约束：
/// 1. **颜色空间必须显式**：测量类上下文一律固定工作/输出空间，绝不依赖「当前设备默认」，
///    否则同一份代码在不同机器上会得到不同的测量结果；
/// 2. **`cacheIntermediates = false`**：这些上下文只做小尺寸一次性读取，缓存只会占内存；
/// 3. **线程安全**：`CIContext` 本身支持并发渲染，共享是安全的；但为免读者误以为「共享 = 单线程」，
///    这里统一用 `let` 常量 + 不变配置；
/// 4. **可核对**：每次通过本文件创建上下文都会累加 `sharedContextCreationCount`，
///    探针用它证明「调用 N 次，创建 0 次」。
public enum PhotoRenderContexts {
    /// 线性 sRGB（extended linear sRGB）工作空间 + RGBAf 输出：用于亮度/色彩测量。
    public static let linearRGBAf = make([
        .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
        .outputColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
        .workingFormat: CIFormat.RGBAf,
        .cacheIntermediates: false
    ])

    /// 不做色彩管理的上下文：用于读取 `CIImage` 自带的标量（如深度图），
    /// 任何空间转换都会改变数值本身。
    public static let unmanagedNoColor = make([
        .workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false
    ])

    /// 默认工作空间 + 关闭中间缓存：用于「缩略图回退」这类一次性小渲染。
    public static let defaultNoCache = make([.cacheIntermediates: false])

    /// 通过本文件创建的共享上下文数量。测试与探针用它核对「没有按调用新建」。
    public static var sharedContextCreationCount: Int {
        lock.lock(); defer { lock.unlock() }
        return count
    }

    private static let lock = NSLock()
    private static var count = 0

    private static func make(_ options: [CIContextOption: Any]) -> CIContext {
        lock.lock(); count += 1; lock.unlock()
        return CIContext(options: options)
    }
}
