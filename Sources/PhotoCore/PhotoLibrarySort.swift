import Foundation

/// 资料库会话内的排序维度。六项均只依赖 `PhotoItem` 的会话态属性，
/// 不写入配方，也不改变任何版本门禁。
public enum PhotoSortDimension: String, CaseIterable, Identifiable, Hashable {
    case filePath
    case rating
    case rejection
    case qualityRecommendation
    case colorLabel
    case flag

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .filePath: return "文件路径"
        case .rating: return "星级"
        case .rejection: return "废片标记"
        case .qualityRecommendation: return "质量建议"
        case .colorLabel: return "色标"
        case .flag: return "旗标"
        }
    }
}

/// 资料库展示布局。仅影响会话内 UI，不进入配方或本地索引。
public enum PhotoLibraryLayout: String, CaseIterable, Identifiable, Hashable {
    case list
    case grid

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .list: return "列表"
        case .grid: return "网格"
        }
    }
}

/// 七色色标加“无”。`sortRank` 固定为 无 → 红 → 橙 → 黄 → 绿 → 蓝 → 紫 → 灰，
/// 让排序结果不依赖 UI 展示顺序或字典遍历顺序。
public enum PhotoColorLabel: String, Codable, CaseIterable, Identifiable, Hashable {
    case none
    case red
    case orange
    case yellow
    case green
    case blue
    case purple
    case gray

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .none: return "无"
        case .red: return "红色"
        case .orange: return "橙色"
        case .yellow: return "黄色"
        case .green: return "绿色"
        case .blue: return "蓝色"
        case .purple: return "紫色"
        case .gray: return "灰色"
        }
    }

    public var sortRank: Int {
        switch self {
        case .none: return 0
        case .red: return 1
        case .orange: return 2
        case .yellow: return 3
        case .green: return 4
        case .blue: return 5
        case .purple: return 6
        case .gray: return 7
        }
    }
}

/// 纯排序器。`colorLabel` 与 `isFlagged` 由调用方按 `PhotoItem.id` 注入，
/// 因为这两项是 App 会话态，不属于 `PhotoItem` 本身。
///
/// 升序语义：
/// - 文件路径：`relativePath` 的本地化标准比较升序。
/// - 星级：0…5 升序。
/// - 废片：未标记 0 在前，废片 1 在后。
/// - 质量建议：未分析 0 → 建议淘汰 1 → 待复核 2 → 推荐保留 3。
/// - 色标：无 0 → 红 1 → 橙 2 → 黄 3 → 绿 4 → 蓝 5 → 紫 6 → 灰 7。
/// - 旗标：未标记 0 在前，已标记 1 在后。
///
/// 所有相等键都以输入原索引打破平局，因此升/降序都不会打乱同键照片的相对顺序。
public enum PhotoLibrarySorter {
    public static func sorted(_ items: [PhotoItem],
                              by dimension: PhotoSortDimension,
                              ascending: Bool,
                              colorLabel: (String) -> PhotoColorLabel,
                              isFlagged: (String) -> Bool) -> [PhotoItem] {
        var indexed = items.enumerated().map { offset, item in
            (offset: offset, item: item)
        }
        indexed.sort { lhs, rhs in
            let order = compare(lhs.item, rhs.item,
                                by: dimension,
                                colorLabel: colorLabel,
                                isFlagged: isFlagged)
            if order == 0 {
                return lhs.offset < rhs.offset
            }
            return ascending ? order < 0 : order > 0
        }
        return indexed.map(\.item)
    }

    private static func compare(_ lhs: PhotoItem,
                                _ rhs: PhotoItem,
                                by dimension: PhotoSortDimension,
                                colorLabel: (String) -> PhotoColorLabel,
                                isFlagged: (String) -> Bool) -> Int {
        switch dimension {
        case .filePath:
            switch lhs.relativePath.localizedStandardCompare(rhs.relativePath) {
            case .orderedAscending: return -1
            case .orderedDescending: return 1
            case .orderedSame: return 0
            }
        case .rating:
            return compare(lhs.rating, rhs.rating)
        case .rejection:
            return compare(booleanRank(lhs.isRejected), booleanRank(rhs.isRejected))
        case .qualityRecommendation:
            return compare(qualityRank(lhs.qualityRecommendation),
                           qualityRank(rhs.qualityRecommendation))
        case .colorLabel:
            return compare(colorLabel(lhs.id).sortRank, colorLabel(rhs.id).sortRank)
        case .flag:
            return compare(booleanRank(isFlagged(lhs.id)), booleanRank(isFlagged(rhs.id)))
        }
    }

    private static func compare<T: Comparable>(_ lhs: T, _ rhs: T) -> Int {
        if lhs < rhs { return -1 }
        if lhs > rhs { return 1 }
        return 0
    }

    private static func booleanRank(_ value: Bool) -> Int {
        value ? 1 : 0
    }

    private static func qualityRank(_ recommendation: QualityRecommendation?) -> Int {
        guard let recommendation = recommendation else { return 0 }
        switch recommendation {
        case .reject: return 1
        case .review: return 2
        case .keep: return 3
        }
    }
}
