import AppInfrastructure
import Foundation
import SwiftUI

extension ShapeStyle where Self == Color {
    /// Theme tokens are built from `ElsepagePalette` (Sources/AppInfrastructure)
    /// so the WCAG contrast audited in unit tests is the exact palette the UI
    /// renders (A11Y-03).
    static var elsepageBackground: Color {
        color(from: ElsepagePalette.background)
    }

    static var elsepageSurface: Color {
        color(from: ElsepagePalette.surface)
    }

    static var elsepageSurfaceSecondary: Color {
        color(from: ElsepagePalette.surfaceSecondary)
    }

    static var elsepageBorder: Color {
        color(from: ElsepagePalette.border)
    }

    static var elsepageTextPrimary: Color {
        color(from: ElsepagePalette.contentPrimary)
    }

    static var elsepageTextSecondary: Color {
        color(from: ElsepagePalette.contentSecondary)
    }

    static var elsepageTextTertiary: Color {
        color(from: ElsepagePalette.contentTertiary)
    }

    static var elsepageBrand: Color {
        color(from: ElsepagePalette.brand)
    }

    static var elsepageInteractive: Color {
        color(from: ElsepagePalette.interactive)
    }

    static var elsepageAccentSoft: Color {
        color(from: ElsepagePalette.accentSoft)
    }

    static var elsepageOnInteractive: Color {
        color(from: ElsepagePalette.onInteractive)
    }

    static var elsepageSuccess: Color {
        color(from: ElsepagePalette.success)
    }

    static var elsepageWarning: Color {
        color(from: ElsepagePalette.warning)
    }

    static var elsepageDanger: Color {
        color(from: ElsepagePalette.danger)
    }

    static var elsepageReaderSepia: Color {
        color(from: ElsepagePalette.readerSepia)
    }

    static var elsepageFacetThought: Color {
        color(from: ElsepagePalette.facetThought)
    }

    static var elsepageFacetQuestion: Color {
        color(from: ElsepagePalette.facetQuestion)
    }

    static var elsepageFacetMemory: Color {
        color(from: ElsepagePalette.facetMemory)
    }

    private static func color(from pair: ElsepagePalette.ThemePair) -> Color {
        Color(light: UIColor(red: pair.light.red, green: pair.light.green, blue: pair.light.blue, alpha: 1),
              dark: UIColor(red: pair.dark.red, green: pair.dark.green, blue: pair.dark.blue, alpha: 1))
    }
}

private extension Color {
    init(light: UIColor, dark: UIColor) {
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }
}
