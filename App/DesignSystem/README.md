# Design System

This directory owns the app's domain-independent semantic tokens and reusable
SwiftUI components. Feature views consume these tokens instead of introducing
repeated raw visual constants.

## Start here

- `ElsepageDesignTokens.swift` — semantic colors, type, spacing, radius,
  border/elevation, motion, and control states.
- `StudyPaperSurface.swift` — pre-baked cotton-paper grain tile and
  `.studyPaperCanvas()` surface modifier for Private Study screens.
- `ElsepageComponents.swift` — shared icon button, book cover, search field,
  and floating glass helpers.
- `ElsepageTheme.swift` — `Color.elsepage*` palette bridge from
  `ElsepagePalette`. Motion tokens live in `ElsepageMotion` (`ElsepageDesignTokens.swift`).

## Rules

- Prefer system `NavigationStack`, `TabView`, `Sheet`, `Button`, `TextField`,
  `List`, and `ContentUnavailableView`. Do not reimplement them.
- Use semantic colors and `Font.TextStyle` only. No fixed font sizes or raw RGB
  values in feature views.
- Keep rows transparent; cards belong to grouped containers, not every row.
- Respect Reduce Motion through `ElsepageMotion` helpers.
- New UI should use the new tokens/components. Existing pages migrate per
  `docs/design/04-migration-guidelines.md`.

## Tests

`Tests/DesignSystemTests` contains token tests and `ImageRenderer` snapshots
(Light/Dark). See `docs/design/04-design-system-guide.md` for the record-mode
flow.
