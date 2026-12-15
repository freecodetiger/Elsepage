import Foundation

/// User-customizable physical book shape/proportion preset on the wooden bookcase.
public enum BookSpineShapePreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic
    case pocket
    case standard
    case folio

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .automatic: "默认"
        case .pocket: "轻薄文库"
        case .standard: "标准精装"
        case .folio: "厚重大开"
        }
    }

    public var fixedWidth: Double? {
        switch self {
        case .automatic: nil
        case .pocket: 29.0
        case .standard: 34.5
        case .folio: 40.5
        }
    }

    public var fixedHeight: Double? {
        switch self {
        case .automatic: nil
        case .pocket: 168.0
        case .standard: 182.0
        case .folio: 196.0
        }
    }
}

/// User-customizable bookbinding dress for the spine.
public enum BookSpineBindingStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic
    case linenPaper
    case slimObi
    case clothRaisedBands
    case topAccentBand
    case classicFrame
    case warmSand

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .automatic: "默认"
        case .linenPaper: "亚麻纸脊"
        case .slimObi: "纤巧腰封"
        case .clothRaisedBands: "凸筋精装"
        case .topAccentBand: "精致顶带"
        case .classicFrame: "线框典藏"
        case .warmSand: "暖砂平装"
        }
    }
}

/// User-customizable spine color swatch harmonized for a dark reddish-brown mahogany bookcase.
public enum BookSpineColorPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic
    case warmIvory
    case rawLinen
    case mossSage
    case slateIndigo
    case warmOchre
    case terracotta
    case dustyBurgundy
    case charcoalUmber

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .automatic: "默认"
        case .warmIvory: "暖象牙"
        case .rawLinen: "原色亚麻"
        case .mossSage: "苔藓绿"
        case .slateIndigo: "深海黛蓝"
        case .warmOchre: "复古赭石"
        case .terracotta: "赤陶砖红"
        case .dustyBurgundy: "梅子酒红"
        case .charcoalUmber: "烟灰炭褐"
        }
    }
}

/// User-customizable spine typography family (bundles open-source LXGW WenKai alongside system fonts).
public enum BookSpineFontPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic
    case wenkai
    case songti
    case pingfang
    case rounded

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .automatic: "默认"
        case .wenkai: "霞鹜文楷"
        case .songti: "雅致宋体"
        case .pingfang: "清透黑体"
        case .rounded: "柔和圆体"
        }
    }
}

/// Per-book physical appearance overrides stored independently from core reading data.
public struct BookSpineAppearance: Equatable, Codable, Hashable, Sendable {
    public var shape: BookSpineShapePreset
    public var binding: BookSpineBindingStyle
    public var color: BookSpineColorPreset
    public var font: BookSpineFontPreset

    public init(
        shape: BookSpineShapePreset = .automatic,
        binding: BookSpineBindingStyle = .automatic,
        color: BookSpineColorPreset = .automatic,
        font: BookSpineFontPreset = .automatic
    ) {
        self.shape = shape
        self.binding = binding
        self.color = color
        self.font = font
    }

    public static let `default` = BookSpineAppearance()

    public var isDefault: Bool {
        shape == .automatic && binding == .automatic && color == .automatic && font == .automatic
    }
}
