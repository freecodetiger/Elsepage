import CoreGraphics
import Foundation

/// WCAG 2.1 contrast math plus the Elsepage theme palette as pure data (A11Y-03).
///
/// The palette lives here — not only in the App target — so unit tests can
/// assert AA contrast per theme over the exact values the SwiftUI tokens use,
/// and the two can never drift apart. `App/DesignSystem/ElsepageTheme.swift`
/// builds its dynamic `UIColor`s directly from `ElsepagePalette`.
public struct PaletteRGB: Equatable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = min(max(red, 0), 1)
        self.green = min(max(green, 0), 1)
        self.blue = min(max(blue, 0), 1)
    }

    public init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }

    /// WCAG 2.1 relative luminance.
    public var relativeLuminance: Double {
        func linearize(_ channel: Double) -> Double {
            channel <= 0.03928 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(red) + 0.7152 * linearize(green) + 0.0722 * linearize(blue)
    }
}

public enum WCAGContrast {
    /// WCAG AA for normal-size text (< 18pt regular / < 14pt bold).
    public static let bodyTextMinimum: Double = 4.5
    /// WCAG AA for large text (≥ 18pt regular / ≥ 14pt bold) and UI components.
    public static let largeTextOrUIMinimum: Double = 3.0

    public static func ratio(_ a: PaletteRGB, _ b: PaletteRGB) -> Double {
        let la = a.relativeLuminance, lb = b.relativeLuminance
        let (lighter, darker) = la >= lb ? (la, lb) : (lb, la)
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// Alpha-composites `top` over an opaque `base` (straight alpha), used to
    /// model translucent token backgrounds such as badge fills over a surface.
    public static func blend(_ top: PaletteRGB, alpha: Double, over base: PaletteRGB) -> PaletteRGB {
        let a = min(max(alpha, 0), 1)
        return PaletteRGB(
            red: top.red * a + base.red * (1 - a),
            green: top.green * a + base.green * (1 - a),
            blue: top.blue * a + base.blue * (1 - a)
        )
    }
}

/// The Elsepage theme palette (light + dark), mirrored 1:1 by
/// `App/DesignSystem/ElsepageTheme.swift`.
///
/// Semantic roles are intentionally separate even when light/dark values happen
/// to be equal. Product color, interaction color and status color must be able
/// to evolve independently without changing call sites.
public enum ElsepagePalette {
    public struct ThemePair: Sendable {
        public let light: PaletteRGB
        public let dark: PaletteRGB

        public init(light: PaletteRGB, dark: PaletteRGB) {
            self.light = light
            self.dark = dark
        }

        public func resolve(dark: Bool) -> PaletteRGB { dark ? self.dark : self.light }
    }

    /// Page background (Light: warm cotton paper #F6F1E7; Dark: night-reading charcoal #151210).
    public static let background = ThemePair(
        light: PaletteRGB(hex: 0xF6F1E7),
        dark: PaletteRGB(hex: 0x151210)
    )

    /// Card, form and navigation surface (ivory stationery).
    public static let surface = ThemePair(
        light: PaletteRGB(hex: 0xFAF7F0),
        dark: PaletteRGB(hex: 0x1E1A16)
    )

    /// Secondary card and response surfaces nested inside the primary surface.
    public static let surfaceSecondary = ThemePair(
        light: PaletteRGB(hex: 0xEDE6D8),
        dark: PaletteRGB(hex: 0x27221D)
    )

    /// Hairlines and outlines.
    public static let border = ThemePair(
        light: PaletteRGB(hex: 0xDDD3C2),
        dark: PaletteRGB(hex: 0x38312A)
    )

    /// Primary reading and UI text (Light: warm pine-soot ink #27231E; Dark: parchment #E6E0D6).
    public static let contentPrimary = ThemePair(
        light: PaletteRGB(hex: 0x27231E),
        dark: PaletteRGB(hex: 0xE6E0D6)
    )

    /// Secondary text and metadata.
    public static let contentSecondary = ThemePair(
        light: PaletteRGB(hex: 0x5D554A),
        dark: PaletteRGB(hex: 0xADA395)
    )

    /// Tertiary text and placeholders (AA >= 4.5:1 on background, surface, and sepia).
    public static let contentTertiary = ThemePair(
        light: PaletteRGB(hex: 0x685F53),
        dark: PaletteRGB(hex: 0x978D7F)
    )

    /// Product identity and emphasis (Light: study pine green #2E5947; Dark: jade pine #7EA994).
    public static let brand = ThemePair(
        light: PaletteRGB(hex: 0x2E5947),
        dark: PaletteRGB(hex: 0x7EA994)
    )

    /// Interactive controls, links and primary buttons.
    public static let interactive = ThemePair(
        light: PaletteRGB(hex: 0x2E5947),
        dark: PaletteRGB(hex: 0x7EA994)
    )

    /// Soft tinted surface for subtle callout bands, linked memories, and pending prompts.
    public static let accentSoft = ThemePair(
        light: PaletteRGB(hex: 0xE5EDE7),
        dark: PaletteRGB(hex: 0x222C27)
    )

    /// Content drawn on an interactive fill.
    public static let onInteractive = ThemePair(
        light: PaletteRGB(hex: 0xFAF7F0),
        dark: PaletteRGB(hex: 0x151210)
    )

    /// Completed, connected and ready states.
    public static let success = ThemePair(
        light: PaletteRGB(hex: 0x2A6242),
        dark: PaletteRGB(hex: 0x74B58D)
    )

    /// Attention needed, but not a failure.
    public static let warning = ThemePair(
        light: PaletteRGB(hex: 0x8A5618),
        dark: PaletteRGB(hex: 0xD9A758)
    )

    /// Destructive action, recording and failure.
    public static let danger = ThemePair(
        light: PaletteRGB(hex: 0xA63A2B),
        dark: PaletteRGB(hex: 0xE07A68)
    )

    /// Reader sepia theme background (reader chrome sits on it).
    public static let readerSepia = ThemePair(
        light: PaletteRGB(hex: 0xF3EBDC),
        dark: PaletteRGB(hex: 0x211C17)
    )

    /// Private index box facet markers (My Mind: views / questions / memories).
    public static let facetThought = ThemePair(
        light: PaletteRGB(hex: 0x2E5947),
        dark: PaletteRGB(hex: 0x7EA994)
    )
    public static let facetQuestion = ThemePair(
        light: PaletteRGB(hex: 0x9E4B35),
        dark: PaletteRGB(hex: 0xD2866F)
    )
    public static let facetMemory = ThemePair(
        light: PaletteRGB(hex: 0x8A6428),
        dark: PaletteRGB(hex: 0xCBA463)
    )
}

/// Platform accessibility baselines shared by App code (A11Y-03).
public enum AccessibilityMetrics {
    /// Apple HIG minimum tap target (44×44pt).
    public static let minimumTapTargetSide: CGFloat = 44
    /// Badge/tint fill opacity over surfaces; asserted ≥ AA in tests with the
    /// accent color composited at this alpha.
    public static let badgeTintAlpha: Double = 0.12
}

/// Testable VoiceOver label builders (A11Y-02). The library card label keeps
/// the Phase 2 reading order — title, author, stats — and now includes the
/// progress percent so the progress bar (hidden by the card's element
/// flattening) is still announced.
public enum LibraryBookAccessibility {
    public static func label(
        title: String,
        author: String?,
        statsLine: String?,
        progress: Double?
    ) -> String {
        var parts: [String] = [title, (author?.isEmpty ?? true) ? "未知作者" : author!]
        if let statsLine, !statsLine.isEmpty { parts.append(statsLine) }
        if let progress {
            let percent = Int((progress * 100).rounded())
            parts.append("阅读进度 \(percent)%")
        }
        return parts.joined(separator: "，")
    }
}
