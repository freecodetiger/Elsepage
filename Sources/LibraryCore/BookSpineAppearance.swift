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

/// 12-swatch curated heritage spine color system (+ `.automatic` cover-matched mode),
/// calibrated for deep reddish-brown mahogany cabinetry with zero mid-tone contrast dead zones.
/// Every concrete swatch achieves WCAG AAA (>= 7.2:1) title legibility.
public enum BookSpineColorPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic
    // Light archival papers (2)
    case warmIvory
    case rawLinen
    // Bright muted colors with dark Sumi ink (2)
    case warmOchre
    case dustyRose
    // Deep muted heritage colors with crisp cream / antique gold ink (6)
    case terracotta
    case dustyBurgundy
    case mossSage
    case celadonTeal
    case slateIndigo
    case plumSlate
    // Deep charcoal & ink neutrals (2)
    case charcoalUmber
    case sumiInkBlack

    public var id: String { rawValue }

    /// The 12 concrete curated heritage swatches (excluding `.automatic`).
    public static let allConcreteSwatches: [BookSpineColorPreset] = [
        .warmIvory,
        .rawLinen,
        .warmOchre,
        .dustyRose,
        .terracotta,
        .dustyBurgundy,
        .mossSage,
        .celadonTeal,
        .slateIndigo,
        .plumSlate,
        .charcoalUmber,
        .sumiInkBlack,
    ]

    public var displayName: String {
        switch self {
        case .automatic:     "默认"
        case .warmIvory:     "暖象牙"
        case .rawLinen:      "原色亚麻"
        case .warmOchre:     "复古赭石"
        case .dustyRose:     "烟粉蔷薇"
        case .terracotta:    "赤陶砖红"
        case .dustyBurgundy: "梅子酒红"
        case .mossSage:      "苔藓松绿"
        case .celadonTeal:   "青瓷松石"
        case .slateIndigo:   "深海黛蓝"
        case .plumSlate:     "暮色紫灰"
        case .charcoalUmber: "烟灰炭褐"
        case .sumiInkBlack:  "松烟墨黑"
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

// MARK: - Calibrated 12-Swatch Color Specification & WCAG Legibility Contract

/// Platform-independent sRGB triple in `[0, 1]` with WCAG 2.1 luminance & contrast helpers.
public struct BookSpineRGB: Equatable, Hashable, Sendable {
    public let r: Double
    public let g: Double
    public let b: Double

    public init(r: Double, g: Double, b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    /// Relative luminance per WCAG 2.1.
    public var relativeLuminance: Double {
        func linearize(_ c: Double) -> Double {
            c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b)
    }

    /// WCAG 2.1 contrast ratio against `other` (`1.0...21.0`).
    public func contrastRatio(against other: BookSpineRGB) -> Double {
        let l1 = relativeLuminance
        let l2 = other.relativeLuminance
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }
}

/// Authoritative color & ink contract for each of the 12 curated heritage swatches.
public struct BookSpineSwatchSpec: Equatable, Sendable {
    /// Deep sumi ink `#171513` for light & mid-bright archival swatches.
    public static let sumiInk = BookSpineRGB(r: 0.090, g: 0.082, b: 0.075)
    /// Crisp archival cream `#F7F4EC` for deep heritage swatches.
    public static let creamInk = BookSpineRGB(r: 0.969, g: 0.957, b: 0.925)
    /// High-contrast matte antique gold `#F0DEAF`, strictly restricted to the 4 ultra-dark swatches.
    public static let antiqueGoldInk = BookSpineRGB(r: 0.941, g: 0.871, b: 0.686)

    public let preset: BookSpineColorPreset
    public let base: BookSpineRGB
    public let primaryInk: BookSpineRGB
    /// Optional high-contrast antique gold ink, non-nil ONLY on the 4 ultra-dark swatches
    /// (`dustyBurgundy`, `slateIndigo`, `charcoalUmber`, `sumiInkBlack`) where contrast >= 8.5:1.
    public let goldInk: BookSpineRGB?
    public let isLightSurface: Bool

    /// Resolves the guaranteed high-contrast title ink for a given bookbinding style.
    public func resolvedInk(for binding: BookSpineBindingStyle) -> BookSpineRGB {
        if let goldInk, binding == .classicFrame || binding == .clothRaisedBands {
            return goldInk
        }
        return primaryInk
    }

    /// Returns the calibrated swatch specification for any concrete preset.
    public static func spec(for preset: BookSpineColorPreset) -> BookSpineSwatchSpec {
        switch preset {
        case .warmIvory:
            BookSpineSwatchSpec(
                preset: .warmIvory,
                base: BookSpineRGB(r: 0.910, g: 0.878, b: 0.820),
                primaryInk: sumiInk,
                goldInk: nil,
                isLightSurface: true
            )
        case .rawLinen, .automatic:
            BookSpineSwatchSpec(
                preset: .rawLinen,
                base: BookSpineRGB(r: 0.831, g: 0.780, b: 0.702),
                primaryInk: sumiInk,
                goldInk: nil,
                isLightSurface: true
            )
        case .warmOchre:
            BookSpineSwatchSpec(
                preset: .warmOchre,
                base: BookSpineRGB(r: 0.769, g: 0.631, b: 0.400),
                primaryInk: sumiInk,
                goldInk: nil,
                isLightSurface: true
            )
        case .dustyRose:
            BookSpineSwatchSpec(
                preset: .dustyRose,
                base: BookSpineRGB(r: 0.780, g: 0.631, b: 0.600),
                primaryInk: sumiInk,
                goldInk: nil,
                isLightSurface: true
            )
        case .terracotta:
            BookSpineSwatchSpec(
                preset: .terracotta,
                base: BookSpineRGB(r: 0.522, g: 0.231, b: 0.169),
                primaryInk: creamInk,
                goldInk: nil,
                isLightSurface: false
            )
        case .dustyBurgundy:
            BookSpineSwatchSpec(
                preset: .dustyBurgundy,
                base: BookSpineRGB(r: 0.388, g: 0.149, b: 0.188),
                primaryInk: creamInk,
                goldInk: antiqueGoldInk,
                isLightSurface: false
            )
        case .mossSage:
            BookSpineSwatchSpec(
                preset: .mossSage,
                base: BookSpineRGB(r: 0.212, g: 0.302, b: 0.231),
                primaryInk: creamInk,
                goldInk: nil,
                isLightSurface: false
            )
        case .celadonTeal:
            BookSpineSwatchSpec(
                preset: .celadonTeal,
                base: BookSpineRGB(r: 0.169, g: 0.310, b: 0.329),
                primaryInk: creamInk,
                goldInk: nil,
                isLightSurface: false
            )
        case .slateIndigo:
            BookSpineSwatchSpec(
                preset: .slateIndigo,
                base: BookSpineRGB(r: 0.141, g: 0.220, b: 0.310),
                primaryInk: creamInk,
                goldInk: antiqueGoldInk,
                isLightSurface: false
            )
        case .plumSlate:
            BookSpineSwatchSpec(
                preset: .plumSlate,
                base: BookSpineRGB(r: 0.278, g: 0.220, b: 0.329),
                primaryInk: creamInk,
                goldInk: nil,
                isLightSurface: false
            )
        case .charcoalUmber:
            BookSpineSwatchSpec(
                preset: .charcoalUmber,
                base: BookSpineRGB(r: 0.239, g: 0.220, b: 0.200),
                primaryInk: creamInk,
                goldInk: antiqueGoldInk,
                isLightSurface: false
            )
        case .sumiInkBlack:
            BookSpineSwatchSpec(
                preset: .sumiInkBlack,
                base: BookSpineRGB(r: 0.141, g: 0.149, b: 0.169),
                primaryInk: creamInk,
                goldInk: antiqueGoldInk,
                isLightSurface: false
            )
        }
    }
}

// MARK: - Cover Visual Subject → 12-Swatch Classifier

/// Classifies real EPUB cover artwork into one of the 12 curated heritage spine swatches.
/// Prioritizes chromatic visual subjects (illustrations, title blocks, bands — even on
/// predominantly white covers) so the bookcase reflects each book's real cover identity
/// without becoming a wall of beige or breaking the study palette with neon hues.
public enum BookSpineColorClassifier {
    public struct CoverColorSummary: Equatable, Sendable {
        /// Fraction `[0, 1]` of sampled cover pixels carrying noticeable chroma.
        public let chromaticCoverage: Double
        /// Circular weighted mean hue in `[0, 360)` of the winning chromatic cluster.
        public let dominantHueDegrees: Double
        /// Weighted mean saturation `[0, 1]` of the winning chromatic cluster.
        public let dominantSaturation: Double
        /// Weighted mean brightness `[0, 1]` of the winning chromatic cluster.
        public let dominantBrightness: Double
        /// Mean brightness `[0, 1]` across all valid cover pixels (used for achromatic covers).
        public let neutralMeanBrightness: Double
        /// Mean `(r - b)` warmth across all valid cover pixels (distinguishes crisp ivory vs kraft linen).
        public let neutralWarmth: Double

        public init(
            chromaticCoverage: Double,
            dominantHueDegrees: Double,
            dominantSaturation: Double,
            dominantBrightness: Double,
            neutralMeanBrightness: Double,
            neutralWarmth: Double
        ) {
            self.chromaticCoverage = chromaticCoverage
            self.dominantHueDegrees = dominantHueDegrees
            self.dominantSaturation = dominantSaturation
            self.dominantBrightness = dominantBrightness
            self.neutralMeanBrightness = neutralMeanBrightness
            self.neutralWarmth = neutralWarmth
        }
    }

    /// Classifies an RGBA8 (non-premultiplied or premultiplied sRGB) cover thumbnail
    /// into one of the 12 curated heritage swatches.
    public static func classifyRGBA(pixels: [UInt8], width: Int, height: Int) -> BookSpineColorPreset? {
        guard width > 0, height > 0, pixels.count >= width * height * 4 else { return nil }

        // Trim 1-pixel outer margin on larger thumbnails to ignore scanner borders.
        let xStart = width >= 8 ? 1 : 0
        let xEnd = width >= 8 ? width - 1 : width
        let yStart = height >= 8 ? 1 : 0
        let yEnd = height >= 8 ? height - 1 : height

        let binCount = 12
        var binWeight = [Double](repeating: 0, count: binCount)
        var binSin = [Double](repeating: 0, count: binCount)
        var binCos = [Double](repeating: 0, count: binCount)
        var binSat = [Double](repeating: 0, count: binCount)
        var binVal = [Double](repeating: 0, count: binCount)

        var validPixels = 0
        var chromaticPixels = 0
        var neutralBrightSum = 0.0
        var neutralWarmthSum = 0.0

        for y in yStart..<yEnd {
            for x in xStart..<xEnd {
                let idx = (y * width + x) * 4
                let alpha = Double(pixels[idx + 3]) / 255.0
                guard alpha >= 0.25 else { continue }
                validPixels += 1

                let r = min(1.0, Double(pixels[idx]) / 255.0 / alpha)
                let g = min(1.0, Double(pixels[idx + 1]) / 255.0 / alpha)
                let b = min(1.0, Double(pixels[idx + 2]) / 255.0 / alpha)

                let maxC = max(r, max(g, b))
                let minC = min(r, min(g, b))
                let delta = maxC - minC
                let sat = maxC > 0 ? delta / maxC : 0
                let val = maxC

                neutralBrightSum += val
                neutralWarmthSum += (r - b)

                // Count meaningful colored pixels (vivid title blocks, illustrations, color grounds).
                if sat >= 0.18 && val >= 0.12 && !(val > 0.95 && sat < 0.24) {
                    chromaticPixels += 1
                    var hueDeg: Double = 0
                    if delta > 0 {
                        if maxC == r {
                            hueDeg = ((g - b) / delta).truncatingRemainder(dividingBy: 6) * 60
                            if hueDeg < 0 { hueDeg += 360 }
                        } else if maxC == g {
                            hueDeg = (((b - r) / delta) + 2) * 60
                        } else {
                            hueDeg = (((r - g) / delta) + 4) * 60
                        }
                    }
                    let bin = min(binCount - 1, max(0, Int(hueDeg / 30.0) % binCount))
                    let w = sat * (0.35 + 0.65 * min(1.0, val * 1.35))
                    let rad = hueDeg * .pi / 180.0
                    binWeight[bin] += w
                    binSin[bin] += sin(rad) * w
                    binCos[bin] += cos(rad) * w
                    binSat[bin] += sat * w
                    binVal[bin] += val * w
                }
            }
        }

        guard validPixels > 0 else { return nil }

        // Find the peak hue cluster using smooth 3-bin circular neighborhood energy
        // so colors straddling 0°/360° (red) or 180° (teal) stay rock-solid.
        var bestBin = 0
        var bestScore = -1.0
        for i in 0..<binCount {
            let prev = (i + binCount - 1) % binCount
            let next = (i + 1) % binCount
            let score = binWeight[i] + 0.45 * binWeight[prev] + 0.45 * binWeight[next]
            if score > bestScore {
                bestScore = score
                bestBin = i
            }
        }

        let prevBin = (bestBin + binCount - 1) % binCount
        let nextBin = (bestBin + 1) % binCount
        let clusterWeight = binWeight[bestBin] + 0.5 * binWeight[prevBin] + 0.5 * binWeight[nextBin]

        let dominantHue: Double
        let dominantSat: Double
        let dominantVal: Double
        if clusterWeight > 0.0001 {
            let sumSin = binSin[bestBin] + 0.5 * binSin[prevBin] + 0.5 * binSin[nextBin]
            let sumCos = binCos[bestBin] + 0.5 * binCos[prevBin] + 0.5 * binCos[nextBin]
            var deg = atan2(sumSin, sumCos) * 180.0 / .pi
            if deg < 0 { deg += 360 }
            dominantHue = deg
            dominantSat = (binSat[bestBin] + 0.5 * binSat[prevBin] + 0.5 * binSat[nextBin]) / clusterWeight
            dominantVal = (binVal[bestBin] + 0.5 * binVal[prevBin] + 0.5 * binVal[nextBin]) / clusterWeight
        } else {
            dominantHue = 0
            dominantSat = 0
            dominantVal = neutralBrightSum / Double(validPixels)
        }

        let summary = CoverColorSummary(
            chromaticCoverage: Double(chromaticPixels) / Double(validPixels),
            dominantHueDegrees: dominantHue,
            dominantSaturation: dominantSat,
            dominantBrightness: dominantVal,
            neutralMeanBrightness: neutralBrightSum / Double(validPixels),
            neutralWarmth: neutralWarmthSum / Double(validPixels)
        )
        return classify(summary: summary)
    }

    /// Maps an extracted `CoverColorSummary` deterministically into one of the 12 curated swatches.
    public static func classify(summary: CoverColorSummary) -> BookSpineColorPreset {
        // Chromatic-subject priority: >= 6% colored area maps into the 8 heritage color hues
        // so white-background books with colored titles/illustrations mirror their real cover.
        if summary.chromaticCoverage >= 0.06 && summary.dominantSaturation >= 0.18 {
            let h = summary.dominantHueDegrees.truncatingRemainder(dividingBy: 360)
            let hue = h < 0 ? h + 360 : h
            let s = summary.dominantSaturation
            let v = summary.dominantBrightness

            // Red / rose / crimson (340°..360° & 0°..14°)
            if hue >= 340 || hue < 14 {
                if v > 0.72 && s < 0.55 { return .dustyRose }
                if hue >= 5 && hue < 14 && v > 0.55 { return .terracotta }
                return .dustyBurgundy
            }
            // Orange / rust / dark brown (14°..34°)
            if hue < 34 {
                if v < 0.34 { return .charcoalUmber }
                return .terracotta
            }
            // Warm yellow / gold / amber / mustard (34°..66°)
            if hue < 66 {
                if v < 0.32 { return .charcoalUmber }
                return .warmOchre
            }
            // Yellow-green / olive / forest green (66°..158°)
            if hue < 158 {
                return .mossSage
            }
            // Cyan / teal / celadon / turquoise (158°..198°)
            if hue < 198 {
                return .celadonTeal
            }
            // Sky blue / cobalt / navy / indigo (198°..252°)
            if hue < 252 {
                return .slateIndigo
            }
            // Violet / lavender / plum (252°..312°)
            if hue < 312 {
                return .plumSlate
            }
            // Magenta / rose-pink (312°..340°)
            if v > 0.68 { return .dustyRose }
            return .dustyBurgundy
        }

        // Truly minimalist white, cream, kraft, silver-grey, or dark monochrome cover.
        if summary.neutralMeanBrightness >= 0.80 {
            return summary.neutralWarmth > 0.08 ? .rawLinen : .warmIvory
        }
        if summary.neutralMeanBrightness >= 0.45 {
            return .rawLinen
        }
        if summary.neutralMeanBrightness >= 0.22 {
            return .charcoalUmber
        }
        return .sumiInkBlack
    }

    /// Balanced deterministic fallback across all 12 swatches for books without cover artwork.
    public static func fallbackPreset(for bookID: BookID) -> BookSpineColorPreset {
        let all = BookSpineColorPreset.allConcreteSwatches
        let idx = Int(bookID.rawValue.uuid.0) % all.count
        return all[idx]
    }
}
