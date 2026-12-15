import AppInfrastructure
import Foundation
import SwiftUI

enum ElsepageTheme {
    enum Motion {
        static let quick = Animation.easeInOut(duration: 0.18)

        /// One-off key-moment animation (PRD §10.3: 阅读完成 / Reflection 完成 /
        /// 看法沉淀 / Memory 更新 / Streak 延续 / Achievement / 引用回跳). Always
        /// brief and quiet; under Reduce Motion it is suppressed entirely
        /// (nil = no animation). Reading content itself never animates (P1).
        static func moment(_ reduceMotion: Bool) -> Animation? {
            reduceMotion ? nil : .snappy(duration: 0.3)
        }
    }
}


extension AnyTransition {
    /// The matching quiet transition for `ElsepageTheme.Motion.moment`; under
    /// Reduce Motion the swap is instant.
    static func moment(_ reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .identity : .opacity
    }
}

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
