import CoreGraphics
import CoreImage
import Foundation

// MARK: - Shared color math

/// G-01「色阶 / 可选颜色 / 校准」共用的纯 Swift 数学。
///
/// 输入/输出均为扩展线性 sRGB，与 `PhotoEngine` 的工作空间一致。色阶在
/// 显示编码 sRGB 上工作，可选颜色与校准在 OKLab 上计算权重和色相，避免
/// 在线性空间直接旋转色相造成可感知的不均匀。
internal enum GradeToolMath {
    static func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
        min(max(value, low), high)
    }

    static func clamp(_ value: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(clamp(value.x, 0, 1), clamp(value.y, 0, 1), clamp(value.z, 0, 1))
    }

    /// 与 `ColorToolKernelMath.srgbFunctions` 完全一致的显示编码。
    static func srgbEncode(_ linear: Double) -> Double {
        let x = clamp(linear, 0, 1)
        return x <= 0.0031308 ? 12.92 * x : 1.055 * pow(x, 1 / 2.4) - 0.055
    }

    /// 与 `ColorToolKernelMath.srgbFunctions` 完全一致的显示解码。
    static func srgbDecode(_ encoded: Double) -> Double {
        let x = clamp(encoded, 0, 1)
        return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
    }

    static func smoothstep(_ edge0: Double, _ edge1: Double, _ value: Double) -> Double {
        guard edge1 > edge0 else { return value < edge0 ? 0 : 1 }
        let t = clamp((value - edge0) / (edge1 - edge0), 0, 1)
        return t * t * (3 - 2 * t)
    }

    /// Björn Ottosson OKLab 正向变换，与颜色工具内核矩阵一致。
    static func rgbToOKLab(_ value: SIMD3<Double>) -> SIMD3<Double> {
        let rgb = clamp(value)
        let l = 0.4122214708 * rgb.x + 0.5363325363 * rgb.y + 0.0514459929 * rgb.z
        let m = 0.2119034982 * rgb.x + 0.6806995451 * rgb.y + 0.1073969566 * rgb.z
        let s = 0.0883024619 * rgb.x + 0.2817188376 * rgb.y + 0.6299787005 * rgb.z
        let l3 = signedCubeRoot(l)
        let m3 = signedCubeRoot(m)
        let s3 = signedCubeRoot(s)
        return SIMD3(
            0.2104542553 * l3 + 0.7936177850 * m3 - 0.0040720468 * s3,
            1.9779984951 * l3 - 2.4285922050 * m3 + 0.4505937099 * s3,
            0.0259040371 * l3 + 0.7827717662 * m3 - 0.8086757660 * s3
        )
    }

    /// Björn Ottosson OKLab 逆向变换，与颜色工具内核矩阵一致。
    static func oklabToRGB(_ lab: SIMD3<Double>) -> SIMD3<Double> {
        let l = lab.x + 0.3963377774 * lab.y + 0.2158037573 * lab.z
        let m = lab.x - 0.1055613458 * lab.y - 0.0638541728 * lab.z
        let s = lab.x - 0.0894841775 * lab.y - 1.2914855480 * lab.z
        let l3 = l * l * l
        let m3 = m * m * m
        let s3 = s * s * s
        return SIMD3(
             4.0767416621 * l3 - 3.3077115913 * m3 + 0.2309699292 * s3,
            -1.2684380046 * l3 + 2.6097574011 * m3 - 0.3413193965 * s3,
            -0.0041960863 * l3 - 0.7034186147 * m3 + 1.7076147010 * s3
        )
    }

    static func signedCubeRoot(_ value: Double) -> Double {
        value < 0 ? -pow(-value, 1 / 3) : pow(value, 1 / 3)
    }

    static func hueDegrees(_ lab: SIMD3<Double>) -> Double {
        var hue = atan2(lab.z, lab.y) * 180 / .pi
        if hue < 0 { hue += 360 }
        return hue
    }
}

// MARK: - Levels

/// RGB 通道索引；`master` 对应 `LevelsSettings.rgb`。
public enum LevelsChannel: String, Codable, CaseIterable, Identifiable {
    case master, red, green, blue

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .master: return "主通道"
        case .red: return "红"
        case .green: return "绿"
        case .blue: return "蓝"
        }
    }
}

/// 单条色阶曲线的参数。
///
/// 输入是显示编码 sRGB 的 `0...1` 值。`blackPoint` 及以下钳制为 0，
/// `whitePoint` 及以上钳制为 1；中间区间先归一化，再按 `pow(x, 1 / gamma)`
/// 映射。`gamma > 1` 提亮中间调，`gamma < 1` 压暗中间调；固定 gamma 时
/// 曲线严格单调递增。中性值为 `0 / 1 / 1`。
public struct LevelsCurveSettings: Codable, Equatable {
    public var blackPoint: Double
    public var whitePoint: Double
    public var gamma: Double

    public init(blackPoint: Double = 0, whitePoint: Double = 1, gamma: Double = 1) {
        self.blackPoint = blackPoint
        self.whitePoint = whitePoint
        self.gamma = gamma
    }

    public var isNeutral: Bool {
        blackPoint == 0 && whitePoint == 1 && gamma == 1
    }

    public func validate() throws {
        try ColorToolValidation.require(blackPoint, within: 0...0.25, named: "色阶黑场")
        try ColorToolValidation.require(whitePoint, within: 0.75...1, named: "色阶白场")
        try ColorToolValidation.require(gamma, within: 0.2...5, named: "色阶 gamma")
        guard blackPoint < whitePoint else {
            throw AtelierError.invalidConfiguration("色阶黑场必须小于白场。")
        }
    }

    /// 对显示编码 sRGB 标量应用色阶；与 GPU 内核使用同一公式。
    public func evaluate(_ encodedValue: Double) -> Double {
        let x = GradeToolMath.clamp(encodedValue, 0, 1)
        let span = whitePoint - blackPoint
        guard span > 0, gamma > 0 else { return x }
        let normalized = GradeToolMath.clamp((x - blackPoint) / span, 0, 1)
        return GradeToolMath.clamp(pow(normalized, 1 / gamma), 0, 1)
    }
}

/// 主通道 + 单通道色阶。执行顺序固定为主通道后 R/G/B。
public struct LevelsSettings: Codable, Equatable {
    public var rgb: LevelsCurveSettings
    public var red: LevelsCurveSettings
    public var green: LevelsCurveSettings
    public var blue: LevelsCurveSettings

    public init(rgb: LevelsCurveSettings = LevelsCurveSettings(),
                red: LevelsCurveSettings = LevelsCurveSettings(),
                green: LevelsCurveSettings = LevelsCurveSettings(),
                blue: LevelsCurveSettings = LevelsCurveSettings()) {
        self.rgb = rgb
        self.red = red
        self.green = green
        self.blue = blue
    }

    public subscript(channel: LevelsChannel) -> LevelsCurveSettings {
        get {
            switch channel {
            case .master: return rgb
            case .red: return red
            case .green: return green
            case .blue: return blue
            }
        }
        set {
            switch channel {
            case .master: rgb = newValue
            case .red: red = newValue
            case .green: green = newValue
            case .blue: blue = newValue
            }
        }
    }

    public var allChannels: [(channel: LevelsChannel, curve: LevelsCurveSettings)] {
        LevelsChannel.allCases.map { ($0, self[$0]) }
    }

    public var isNeutral: Bool {
        allChannels.allSatisfy { $0.curve.isNeutral }
    }

    public func validate() throws {
        for entry in allChannels {
            do {
                try entry.curve.validate()
            } catch {
                throw AtelierError.invalidConfiguration(
                    "\(entry.channel.title)色阶无效：\(error.localizedDescription)")
            }
        }
    }
}

/// 色阶引擎。
///
/// 管线位置：颜色工具（曲线/HSL/分级）之后，可选颜色之前。中性设置返回
/// 输入 `CIImage` 对象本身，确保旧 v1–v33 路径逐位不变。
public enum LevelsEngine {
    private static let kernel = CIColorKernel(source: ColorToolKernelMath.srgbFunctions + """
    float applyLevelsScalar(float value, float black, float white, float gamma) {
        float x = clamp(value, 0.0, 1.0);
        float span = max(white - black, 0.000001);
        float normalized = clamp((x - black) / span, 0.0, 1.0);
        return clamp(pow(normalized, 1.0 / max(gamma, 0.000001)), 0.0, 1.0);
    }
    vec3 applyLevelsCurve(vec3 value, float black, float white, float gamma) {
        return vec3(applyLevelsScalar(value.r, black, white, gamma),
                    applyLevelsScalar(value.g, black, white, gamma),
                    applyLevelsScalar(value.b, black, white, gamma));
    }
    kernel vec4 applyLevels(__sample source,
                            float masterBlack, float masterWhite, float masterGamma,
                            float redBlack, float redWhite, float redGamma,
                            float greenBlack, float greenWhite, float greenGamma,
                            float blueBlack, float blueWhite, float blueGamma) {
        float alpha = clamp(source.a, 0.0, 1.0);
        if (alpha <= 0.000001) { return vec4(0.0); }
        vec3 linear = clamp(source.rgb / alpha, vec3(0.0), vec3(1.0));
        vec3 encoded = colorToolSRGBEncode(linear);
        encoded = applyLevelsCurve(encoded, masterBlack, masterWhite, masterGamma);
        encoded.r = applyLevelsScalar(encoded.r, redBlack, redWhite, redGamma);
        encoded.g = applyLevelsScalar(encoded.g, greenBlack, greenWhite, greenGamma);
        encoded.b = applyLevelsScalar(encoded.b, blueBlack, blueWhite, blueGamma);
        vec3 outputLinear = colorToolSRGBDecode(encoded);
        return vec4(outputLinear * alpha, alpha);
    }
    """)

    public static func validate(_ settings: LevelsSettings) throws {
        try settings.validate()
    }

    /// 对显示编码 sRGB 应用主通道后单通道色阶；供单测与内核共享同一顺序。
    public static func evaluate(encodedRGB: SIMD3<Double>,
                                settings: LevelsSettings) -> SIMD3<Double> {
        let master = settings.rgb
        let r = master.evaluate(encodedRGB.x)
        let g = master.evaluate(encodedRGB.y)
        let b = master.evaluate(encodedRGB.z)
        return SIMD3(settings.red.evaluate(r),
                     settings.green.evaluate(g),
                     settings.blue.evaluate(b))
    }

    /// 对扩展线性 sRGB 求值，与 GPU 输入语义一致。
    public static func evaluate(rgb: SIMD3<Double>,
                                settings: LevelsSettings) -> SIMD3<Double> {
        let encoded = SIMD3(GradeToolMath.srgbEncode(rgb.x),
                            GradeToolMath.srgbEncode(rgb.y),
                            GradeToolMath.srgbEncode(rgb.z))
        let result = evaluate(encodedRGB: encoded, settings: settings)
        return SIMD3(GradeToolMath.srgbDecode(result.x),
                     GradeToolMath.srgbDecode(result.y),
                     GradeToolMath.srgbDecode(result.z))
    }

    public static func apply(_ settings: LevelsSettings,
                             to image: CIImage,
                             cancellation: CancellationToken? = nil) throws -> CIImage {
        try validate(settings)
        guard !settings.isNeutral else { return image }
        let extent = try ColorToolValidation.validExtent(of: image)
        try cancellation?.check()
        guard let kernel else {
            throw AtelierError.invalidConfiguration("Core Image 色阶 kernel 编译失败。")
        }
        var arguments: [Any] = [image]
        for channel in LevelsChannel.allCases {
            let curve = settings[channel]
            arguments.append(NSNumber(value: curve.blackPoint))
            arguments.append(NSNumber(value: curve.whitePoint))
            arguments.append(NSNumber(value: curve.gamma))
        }
        guard let output = kernel.apply(extent: extent, arguments: arguments) else {
            throw AtelierError.invalidConfiguration("Core Image 色阶 kernel 无法生成输出。")
        }
        return output.cropped(to: extent)
    }
}

// MARK: - Selective Color

/// 可选颜色的九个目标色带。
public enum SelectiveColorBand: String, Codable, CaseIterable, Identifiable {
    case red, yellow, green, cyan, blue, magenta, white, neutral, black

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .red: return "红"
        case .yellow: return "黄"
        case .green: return "绿"
        case .cyan: return "青"
        case .blue: return "蓝"
        case .magenta: return "洋红"
        case .white: return "白"
        case .neutral: return "中性"
        case .black: return "黑"
        }
    }

    public var isChromatic: Bool {
        switch self {
        case .red, .yellow, .green, .cyan, .blue, .magenta: return true
        case .white, .neutral, .black: return false
        }
    }
}

/// 单个色带的相对 CMYK 调整，每项范围 `-1...1`。
///
/// 调整量叠加在像素当前 CMYK 值上，而不是替换为绝对值；因此负值可以
/// 收回已存在的油墨量，正值继续增加。数值定义在显示编码 sRGB 推导出的
/// CMYK 上，输出再解码回线性工作空间。
public struct SelectiveColorAdjustment: Codable, Equatable {
    public var cyan: Double
    public var magenta: Double
    public var yellow: Double
    public var black: Double

    public init(cyan: Double = 0, magenta: Double = 0,
                yellow: Double = 0, black: Double = 0) {
        self.cyan = cyan
        self.magenta = magenta
        self.yellow = yellow
        self.black = black
    }

    public var isNeutral: Bool {
        cyan == 0 && magenta == 0 && yellow == 0 && black == 0
    }

    public func validate(named name: String) throws {
        try ColorToolValidation.require(cyan, within: -1...1, named: "\(name)青色")
        try ColorToolValidation.require(magenta, within: -1...1, named: "\(name)洋红")
        try ColorToolValidation.require(yellow, within: -1...1, named: "\(name)黄色")
        try ColorToolValidation.require(black, within: -1...1, named: "\(name)黑色")
    }
}

/// 九色带可选颜色设置。
public struct SelectiveColorSettings: Codable, Equatable {
    public var red = SelectiveColorAdjustment()
    public var yellow = SelectiveColorAdjustment()
    public var green = SelectiveColorAdjustment()
    public var cyan = SelectiveColorAdjustment()
    public var blue = SelectiveColorAdjustment()
    public var magenta = SelectiveColorAdjustment()
    public var white = SelectiveColorAdjustment()
    public var neutral = SelectiveColorAdjustment()
    public var black = SelectiveColorAdjustment()

    public init() {}

    public subscript(band: SelectiveColorBand) -> SelectiveColorAdjustment {
        get {
            switch band {
            case .red: return red
            case .yellow: return yellow
            case .green: return green
            case .cyan: return cyan
            case .blue: return blue
            case .magenta: return magenta
            case .white: return white
            case .neutral: return neutral
            case .black: return black
            }
        }
        set {
            switch band {
            case .red: red = newValue
            case .yellow: yellow = newValue
            case .green: green = newValue
            case .cyan: cyan = newValue
            case .blue: blue = newValue
            case .magenta: magenta = newValue
            case .white: white = newValue
            case .neutral: neutral = newValue
            case .black: black = newValue
            }
        }
    }

    public var allBands: [(band: SelectiveColorBand, adjustment: SelectiveColorAdjustment)] {
        SelectiveColorBand.allCases.map { ($0, self[$0]) }
    }

    public var isNeutral: Bool {
        allBands.allSatisfy { $0.adjustment.isNeutral }
    }

    public func validate() throws {
        for entry in allBands {
            do {
                try entry.adjustment.validate(named: "\(entry.band.title)色带")
            } catch {
                throw AtelierError.invalidConfiguration(
                    "可选颜色 \(entry.band.title)色带无效：\(error.localizedDescription)")
            }
        }
    }
}

/// 可选颜色引擎。
///
/// 权重的语义：
/// - 六个彩色带按 OKLab 色相距离使用 ±60° 余弦窗，再乘彩度门控并归一化。
/// - 白/中性/黑按 OKLab 明度分区，并乘“低彩度”门控；彩色像素不会落入这
///   三个色带，中性像素也不会被彩色带误伤。
/// - 每个色带的 CMYK 调整是相对量，叠加在当前 CMYK 上后钳制到 `0...1`。
public enum SelectiveColorEngine {
    public static let chromaThreshold = 0.015
    public static let chromaFullWeight = 0.06
    public static let hueWindowDegrees = 60.0

    /// OKLab 中 sRGB 原色/间色的实测色相中心。
    public static let hueCenters: [SelectiveColorBand: Double] = [
        .red: 29.2338851923,
        .yellow: 109.7692320765,
        .green: 142.4953388878,
        .cyan: 194.7689479320,
        .blue: 264.0520206381,
        .magenta: 328.3634179235
    ]

    private static let kernel = CIColorKernel(source: ColorToolKernelMath.oklabFunctions
        + ColorToolKernelMath.srgbFunctions + """
    float selectiveHueDistance(float first, float second) {
        float distance = abs(first - second);
        return min(distance, 360.0 - distance);
    }
    float selectiveHueWeight(float hue, float center) {
        float distance = selectiveHueDistance(hue, center);
        if (distance >= 60.0) { return 0.0; }
        return 0.5 + 0.5 * cos((distance / 60.0) * 3.14159265358979323846);
    }
    kernel vec4 applySelectiveColor(__sample source,
                                    float redC, float redM, float redY, float redK,
                                    float yellowC, float yellowM, float yellowY, float yellowK,
                                    float greenC, float greenM, float greenY, float greenK,
                                    float cyanC, float cyanM, float cyanY, float cyanK,
                                    float blueC, float blueM, float blueY, float blueK,
                                    float magentaC, float magentaM, float magentaY, float magentaK,
                                    float whiteC, float whiteM, float whiteY, float whiteK,
                                    float neutralC, float neutralM, float neutralY, float neutralK,
                                    float blackC, float blackM, float blackY, float blackK) {
        float alpha = clamp(source.a, 0.0, 1.0);
        if (alpha <= 0.000001) { return vec4(0.0); }
        vec3 linear = clamp(source.rgb / alpha, vec3(0.0), vec3(1.0));
        vec3 lab = rgbToOKLab(linear);
        float chroma = length(lab.yz);
        float hue = atan(lab.z, lab.y) * 57.29577951308232;
        if (hue < 0.0) { hue += 360.0; }

        float chromaGate = smoothstep(0.015, 0.06, chroma);
        float redWeight = selectiveHueWeight(hue,  29.2338851923) * chromaGate;
        float yellowWeight = selectiveHueWeight(hue, 109.7692320765) * chromaGate;
        float greenWeight = selectiveHueWeight(hue, 142.4953388878) * chromaGate;
        float cyanWeight = selectiveHueWeight(hue, 194.7689479320) * chromaGate;
        float blueWeight = selectiveHueWeight(hue, 264.0520206381) * chromaGate;
        float magentaWeight = selectiveHueWeight(hue, 328.3634179235) * chromaGate;
        float chromaticSum = redWeight + yellowWeight + greenWeight
                           + cyanWeight + blueWeight + magentaWeight;
        if (chromaticSum > 0.000001) {
            redWeight /= chromaticSum;
            yellowWeight /= chromaticSum;
            greenWeight /= chromaticSum;
            cyanWeight /= chromaticSum;
            blueWeight /= chromaticSum;
            magentaWeight /= chromaticSum;
        } else {
            redWeight = 0.0; yellowWeight = 0.0; greenWeight = 0.0;
            cyanWeight = 0.0; blueWeight = 0.0; magentaWeight = 0.0;
        }

        float neutralGate = 1.0 - chromaGate;
        float lowWeight = 1.0 - smoothstep(0.12, 0.40, lab.x);
        float highWeight = smoothstep(0.60, 0.88, lab.x);
        float midWeight = max(0.0, 1.0 - lowWeight - highWeight);
        float whiteWeight = highWeight * neutralGate;
        float neutralWeight = midWeight * neutralGate;
        float blackWeight = lowWeight * neutralGate;

        float deltaC = redWeight * redC + yellowWeight * yellowC + greenWeight * greenC
                     + cyanWeight * cyanC + blueWeight * blueC + magentaWeight * magentaC
                     + whiteWeight * whiteC + neutralWeight * neutralC + blackWeight * blackC;
        float deltaM = redWeight * redM + yellowWeight * yellowM + greenWeight * greenM
                     + cyanWeight * cyanM + blueWeight * blueM + magentaWeight * magentaM
                     + whiteWeight * whiteM + neutralWeight * neutralM + blackWeight * blackM;
        float deltaY = redWeight * redY + yellowWeight * yellowY + greenWeight * greenY
                     + cyanWeight * cyanY + blueWeight * blueY + magentaWeight * magentaY
                     + whiteWeight * whiteY + neutralWeight * neutralY + blackWeight * blackY;
        float deltaK = redWeight * redK + yellowWeight * yellowK + greenWeight * greenK
                     + cyanWeight * cyanK + blueWeight * blueK + magentaWeight * magentaK
                     + whiteWeight * whiteK + neutralWeight * neutralK + blackWeight * blackK;

        vec3 encoded = colorToolSRGBEncode(linear);
        float k = 1.0 - max(max(encoded.r, encoded.g), encoded.b);
        float inverseK = max(1.0 - k, 0.000001);
        float c = clamp((1.0 - encoded.r - k) / inverseK, 0.0, 1.0);
        float m = clamp((1.0 - encoded.g - k) / inverseK, 0.0, 1.0);
        float y = clamp((1.0 - encoded.b - k) / inverseK, 0.0, 1.0);
        c = clamp(c + deltaC, 0.0, 1.0);
        m = clamp(m + deltaM, 0.0, 1.0);
        y = clamp(y + deltaY, 0.0, 1.0);
        k = clamp(k + deltaK, 0.0, 1.0);
        vec3 adjusted = vec3((1.0 - c) * (1.0 - k),
                             (1.0 - m) * (1.0 - k),
                             (1.0 - y) * (1.0 - k));
        vec3 outputLinear = colorToolSRGBDecode(adjusted);
        return vec4(outputLinear * alpha, alpha);
    }
    """)

    public static func validate(_ settings: SelectiveColorSettings) throws {
        try settings.validate()
    }

    /// 返回九个色带的权重；输入为扩展线性 sRGB，与 GPU 内核一致。
    public static func bandWeights(rgb: SIMD3<Double>) -> [SelectiveColorBand: Double] {
        let linear = GradeToolMath.clamp(rgb)
        let lab = GradeToolMath.rgbToOKLab(linear)
        let chroma = (lab.y * lab.y + lab.z * lab.z).squareRoot()
        let hue = GradeToolMath.hueDegrees(lab)
        let chromaGate = GradeToolMath.smoothstep(chromaThreshold, chromaFullWeight, chroma)

        var weights: [SelectiveColorBand: Double] = [:]
        for band in SelectiveColorBand.allCases where band.isChromatic {
            let center = hueCenters[band] ?? 0
            var distance = abs(hue - center)
            distance = min(distance, 360 - distance)
            let hueWeight = distance >= hueWindowDegrees
                ? 0
                : 0.5 + 0.5 * cos((distance / hueWindowDegrees) * .pi)
            weights[band] = max(0, hueWeight) * chromaGate
        }
        let chromaticSum = SelectiveColorBand.allCases
            .filter(\.isChromatic)
            .reduce(0.0) { $0 + (weights[$1] ?? 0) }
        if chromaticSum > 1e-6 {
            for band in SelectiveColorBand.allCases where band.isChromatic {
                weights[band] = (weights[band] ?? 0) / chromaticSum
            }
        } else {
            for band in SelectiveColorBand.allCases where band.isChromatic {
                weights[band] = 0
            }
        }

        let neutralGate = 1 - chromaGate
        let low = 1 - GradeToolMath.smoothstep(0.12, 0.40, lab.x)
        let high = GradeToolMath.smoothstep(0.60, 0.88, lab.x)
        let mid = max(0, 1 - low - high)
        weights[.white] = high * neutralGate
        weights[.neutral] = mid * neutralGate
        weights[.black] = low * neutralGate
        return weights
    }

    /// 对扩展线性 sRGB 求值；与 `applySelectiveColor` 内核使用同一组公式。
    public static func evaluate(rgb: SIMD3<Double>,
                                settings: SelectiveColorSettings) -> SIMD3<Double> {
        let linear = GradeToolMath.clamp(rgb)
        let weights = bandWeights(rgb: linear)
        let encoded = SIMD3(GradeToolMath.srgbEncode(linear.x),
                            GradeToolMath.srgbEncode(linear.y),
                            GradeToolMath.srgbEncode(linear.z))

        var deltaC = 0.0
        var deltaM = 0.0
        var deltaY = 0.0
        var deltaK = 0.0
        for band in SelectiveColorBand.allCases {
            let weight = weights[band] ?? 0
            guard weight != 0 else { continue }
            let adjustment = settings[band]
            deltaC += weight * adjustment.cyan
            deltaM += weight * adjustment.magenta
            deltaY += weight * adjustment.yellow
            deltaK += weight * adjustment.black
        }

        let maximum = max(encoded.x, max(encoded.y, encoded.z))
        let k = 1 - maximum
        let inverseK = max(1 - k, 1e-6)
        let c = GradeToolMath.clamp((1 - encoded.x - k) / inverseK, 0, 1)
        let m = GradeToolMath.clamp((1 - encoded.y - k) / inverseK, 0, 1)
        let y = GradeToolMath.clamp((1 - encoded.z - k) / inverseK, 0, 1)
        let adjustedC = GradeToolMath.clamp(c + deltaC, 0, 1)
        let adjustedM = GradeToolMath.clamp(m + deltaM, 0, 1)
        let adjustedY = GradeToolMath.clamp(y + deltaY, 0, 1)
        let adjustedK = GradeToolMath.clamp(k + deltaK, 0, 1)
        let adjusted = SIMD3((1 - adjustedC) * (1 - adjustedK),
                             (1 - adjustedM) * (1 - adjustedK),
                             (1 - adjustedY) * (1 - adjustedK))
        return SIMD3(GradeToolMath.srgbDecode(adjusted.x),
                     GradeToolMath.srgbDecode(adjusted.y),
                     GradeToolMath.srgbDecode(adjusted.z))
    }

    public static func apply(_ settings: SelectiveColorSettings,
                             to image: CIImage,
                             cancellation: CancellationToken? = nil) throws -> CIImage {
        try validate(settings)
        guard !settings.isNeutral else { return image }
        let extent = try ColorToolValidation.validExtent(of: image)
        try cancellation?.check()
        guard let kernel else {
            throw AtelierError.invalidConfiguration("Core Image 可选颜色 kernel 编译失败。")
        }
        var arguments: [Any] = [image]
        for entry in settings.allBands {
            arguments.append(NSNumber(value: entry.adjustment.cyan))
            arguments.append(NSNumber(value: entry.adjustment.magenta))
            arguments.append(NSNumber(value: entry.adjustment.yellow))
            arguments.append(NSNumber(value: entry.adjustment.black))
        }
        guard let output = kernel.apply(extent: extent, arguments: arguments) else {
            throw AtelierError.invalidConfiguration("Core Image 可选颜色 kernel 无法生成输出。")
        }
        return output.cropped(to: extent)
    }
}

// MARK: - Calibration

/// 三原色校准通道。
public enum CalibrationPrimary: String, Codable, CaseIterable, Identifiable {
    case red, green, blue

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .red: return "红"
        case .green: return "绿"
        case .blue: return "蓝"
        }
    }

    /// 正值色相旋转方向：红→黄、绿→青、蓝→洋红。
    public var positiveHueDescription: String {
        switch self {
        case .red: return "红 → 黄"
        case .green: return "绿 → 青"
        case .blue: return "蓝 → 洋红"
        }
    }
}

/// 单个原色的色相与饱和度校准；中性值为 `0 / 0`。
public struct CalibrationPrimaryAdjustment: Codable, Equatable {
    public var hue: Double
    public var saturation: Double

    public init(hue: Double = 0, saturation: Double = 0) {
        self.hue = hue
        self.saturation = saturation
    }

    public var isNeutral: Bool { hue == 0 && saturation == 0 }

    public func validate(named name: String) throws {
        try ColorToolValidation.require(hue, within: -1...1, named: "\(name)原色色相")
        try ColorToolValidation.require(saturation, within: -1...1, named: "\(name)原色饱和度")
    }
}

/// 红/绿/蓝三原色校准设置。
public struct CalibrationSettings: Codable, Equatable {
    public var red = CalibrationPrimaryAdjustment()
    public var green = CalibrationPrimaryAdjustment()
    public var blue = CalibrationPrimaryAdjustment()

    public init() {}

    public subscript(primary: CalibrationPrimary) -> CalibrationPrimaryAdjustment {
        get {
            switch primary {
            case .red: return red
            case .green: return green
            case .blue: return blue
            }
        }
        set {
            switch primary {
            case .red: red = newValue
            case .green: green = newValue
            case .blue: blue = newValue
            }
        }
    }

    public var allPrimaries: [(primary: CalibrationPrimary, adjustment: CalibrationPrimaryAdjustment)] {
        CalibrationPrimary.allCases.map { ($0, self[$0]) }
    }

    public var isNeutral: Bool {
        allPrimaries.allSatisfy { $0.adjustment.isNeutral }
    }

    public func validate() throws {
        for entry in allPrimaries {
            do {
                try entry.adjustment.validate(named: entry.primary.title)
            } catch {
                throw AtelierError.invalidConfiguration(
                    "\(entry.primary.title)原色校准无效：\(error.localizedDescription)")
            }
        }
    }
}

/// 三原色校准引擎。
///
/// 每个像素按线性 RGB 的正通道占比得到红/绿/蓝三原色影响力；色相调整以
/// ±30° 为满量程，在该像素的 OKLab 色相上叠加加权旋转；饱和度调整以
/// `1 + Σ(滑块 × 影响力)` 缩放 OKLab 彩度。中性灰的彩度为 0，因此色相
/// 旋转与彩度缩放都不会改变像素。
public enum CalibrationEngine {
    public static let hueRotationRangeDegrees = 30.0
    public static let maximumChroma = 0.45

    private static let kernel = CIColorKernel(source: ColorToolKernelMath.oklabFunctions + """
    kernel vec4 applyCalibration(__sample source,
                                 float redHue, float redSaturation,
                                 float greenHue, float greenSaturation,
                                 float blueHue, float blueSaturation) {
        float alpha = clamp(source.a, 0.0, 1.0);
        if (alpha <= 0.000001) { return vec4(0.0); }
        vec3 linear = clamp(source.rgb / alpha, vec3(0.0), vec3(1.0));
        vec3 lab = rgbToOKLab(linear);
        float chroma = length(lab.yz);
        vec3 positive = max(linear, vec3(0.0));
        float channelSum = positive.r + positive.g + positive.b;
        vec3 influence = channelSum > 0.000001
            ? positive / channelSum
            : vec3(1.0 / 3.0);
        float hueShift = influence.r * redHue
                       + influence.g * greenHue
                       + influence.b * blueHue;
        float saturationScale = max(0.0, 1.0
            + influence.r * redSaturation
            + influence.g * greenSaturation
            + influence.b * blueSaturation);
        float radians = atan(lab.z, lab.y)
                      + hueShift * 30.0 * 0.017453292519943295;
        float targetChroma = min(chroma * saturationScale, 0.45);
        vec2 targetAB = vec2(cos(radians), sin(radians)) * targetChroma;
        vec3 outputLinear = clamp(oklabToRGB(vec3(lab.x, targetAB)),
                                  vec3(0.0), vec3(1.0));
        return vec4(outputLinear * alpha, alpha);
    }
    """)

    public static func validate(_ settings: CalibrationSettings) throws {
        try settings.validate()
    }

    /// 对扩展线性 sRGB 求值；与 GPU 内核使用同一组公式。
    public static func evaluate(rgb: SIMD3<Double>,
                                settings: CalibrationSettings) -> SIMD3<Double> {
        let linear = GradeToolMath.clamp(rgb)
        let lab = GradeToolMath.rgbToOKLab(linear)
        let chroma = (lab.y * lab.y + lab.z * lab.z).squareRoot()

        let positive = SIMD3(max(linear.x, 0), max(linear.y, 0), max(linear.z, 0))
        let channelSum = positive.x + positive.y + positive.z
        let influence = channelSum > 1e-6
            ? positive / channelSum
            : SIMD3(repeating: 1.0 / 3.0)

        let hueShift = influence.x * settings.red.hue
            + influence.y * settings.green.hue
            + influence.z * settings.blue.hue
        let saturationScale = max(0, 1
            + influence.x * settings.red.saturation
            + influence.y * settings.green.saturation
            + influence.z * settings.blue.saturation)

        let radians = atan2(lab.z, lab.y) + hueShift * hueRotationRangeDegrees * .pi / 180
        let targetChroma = min(chroma * saturationScale, maximumChroma)
        let target = SIMD3(lab.x, cos(radians) * targetChroma, sin(radians) * targetChroma)
        let output = GradeToolMath.oklabToRGB(target)
        return GradeToolMath.clamp(output)
    }

    public static func apply(_ settings: CalibrationSettings,
                             to image: CIImage,
                             cancellation: CancellationToken? = nil) throws -> CIImage {
        try validate(settings)
        guard !settings.isNeutral else { return image }
        let extent = try ColorToolValidation.validExtent(of: image)
        try cancellation?.check()
        guard let kernel else {
            throw AtelierError.invalidConfiguration("Core Image 校准 kernel 编译失败。")
        }
        var arguments: [Any] = [image]
        for entry in settings.allPrimaries {
            arguments.append(NSNumber(value: entry.adjustment.hue))
            arguments.append(NSNumber(value: entry.adjustment.saturation))
        }
        guard let output = kernel.apply(extent: extent, arguments: arguments) else {
            throw AtelierError.invalidConfiguration("Core Image 校准 kernel 无法生成输出。")
        }
        return output.cropped(to: extent)
    }
}

// MARK: - Aggregate

/// v34 聚合工具：色阶 → 可选颜色 → 校准。
///
/// 三个字段均可选；缺失或全部中性时，聚合设置不改变像素，也不会抬高配方
/// 版本。该值由 `AdjustmentSettings.gradeTools` 持有，并同时接受自动分析
/// 的 baseline / referenceSettings 版本门禁检查。
public struct GradeToolsSettings: Codable, Equatable {
    public var levels: LevelsSettings?
    public var selectiveColor: SelectiveColorSettings?
    public var calibration: CalibrationSettings?

    public init(levels: LevelsSettings? = nil,
                selectiveColor: SelectiveColorSettings? = nil,
                calibration: CalibrationSettings? = nil) {
        self.levels = levels
        self.selectiveColor = selectiveColor
        self.calibration = calibration
    }

    public var isNeutral: Bool {
        (levels?.isNeutral ?? true)
            && (selectiveColor?.isNeutral ?? true)
            && (calibration?.isNeutral ?? true)
    }

    public var requiresVersion34: Bool { !isNeutral }

    public func validate() throws {
        if let levels { try levels.validate() }
        if let selectiveColor { try selectiveColor.validate() }
        if let calibration { try calibration.validate() }
    }
}

/// 按固定顺序运行 v34 色阶/可选颜色/校准。
///
/// 管线位置：basic tone → colorTools → **levels → selective color →
/// calibration** → lens effects → repair brush → portrait → …。中性聚合直接
/// 返回输入对象；每个子引擎也在中性时返回输入对象。
public enum GradeToolsEngine {
    public static func appliedStageNames(for settings: GradeToolsSettings) -> [String] {
        var stages: [String] = []
        if let levels = settings.levels, !levels.isNeutral { stages.append("levels") }
        if let selective = settings.selectiveColor, !selective.isNeutral {
            stages.append("selectiveColor")
        }
        if let calibration = settings.calibration, !calibration.isNeutral {
            stages.append("calibration")
        }
        return stages
    }

    public static func apply(_ settings: GradeToolsSettings,
                             to image: CIImage,
                             cancellation: CancellationToken? = nil) throws -> CIImage {
        try settings.validate()
        guard !settings.isNeutral else { return image }
        var output = image
        if let levels = settings.levels, !levels.isNeutral {
            output = try LevelsEngine.apply(levels, to: output, cancellation: cancellation)
        }
        if let selective = settings.selectiveColor, !selective.isNeutral {
            output = try SelectiveColorEngine.apply(selective, to: output,
                                                    cancellation: cancellation)
        }
        if let calibration = settings.calibration, !calibration.isNeutral {
            output = try CalibrationEngine.apply(calibration, to: output,
                                                 cancellation: cancellation)
        }
        return output
    }
}
