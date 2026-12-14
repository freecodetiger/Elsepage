# Quick Task 261215 — Summary: Multi-Tier Wooden Library Bookcase Implementation

## Completed Milestones
1. **Milestone 1 — Core Layout Engine & Multi-Tier Wooden Bookcase**
   - `Sources/LibraryCore/BookcaseLayout.swift`: Added `BookSpineMetrics`, `BookSpineTextOrientation` (CJK upright vertical + punctuation mapping / clockwise 90° Latin), `BookcaseMoveResult`, and `BookcaseLayout` (thickness-based wrapping, bottom-row rightmost new-book placement, cross-row rightmost move with `.insufficientSpace` rejection, empty-row pruning, reconciliation).
   - `Tests/ReadLoopCoreTests/BookcaseLayoutTests.swift`: Added 6 unit tests covering bounds, determinism, CJK vertical orientation, thickness wrapping, bottom-row append, full-row rejection, empty-row pruning, and Codable round-trip.
   - `App/Library/BookcaseLayoutStore.swift`: Atomic JSON persistence (`bookcase-layout.json`) decoupled from `readloop.sqlite`.
   - `App/Library/ShelfWoodMaterials.swift`: Pale white ash / oak light palette + strict monochrome matte charcoal timber dark palette + pre-baked `ShelfWoodTextureCache`.
   - `App/Library/BookSpineView.swift`: `ShelfSpineTextureCache` GPU-baked upright vertical CJK / 90° Latin spines with WCAG AA ink contrast, last-read subtle pull-out cue, recessed empty slot, and locator indicator arrow.

2. **Milestone 2 — Cross-Row Manual Organization & Arrow-Guided Locate**
   - `App/Library/LibraryBookcaseView.swift`: Vertical multi-tier bookcase with wood side stiles, planks, matte L-shaped end bookends, long-press drag lift to any target tier's rightmost slot or bottom "新的一层", warning haptic + "这一层放不下" pill + spring bounce-back on full tiers, edge auto-scroll, and scroll-to-view + indicator arrow for newly imported and search-located books.
   - `App/Library/LibraryView.swift` & `App/Library/LibraryModel.swift`: Removed automatic sorting, retired old 2.5D roller (`LibraryShelfRow.swift`) and 3-column grid (`LibraryGridView.swift`), replaced search overlay with cover-anchored single-column results that locate books directly on the bookcase, and added accessible `MoveBookTierSheet`.

3. **Milestone 3 — Optical Depth-of-Field Pull-Out Focus & Chrome Fade**
   - `App/Library/FocusedBookOverlay.swift`: Pulls book out from its exact shelf slot into centered front-cover focus (reusing `ShelfCoverTextureCache` & `BookShadowSprites`), drives continuous `focusProgress` `[0, 1]` for 16pt viewport optical blur + `0.96` recede + chrome fade, supports tap-backdrop and interactive pull-down live-unblur return, `BookZoomNavigationTransition` to `ReaderScreen`, VoiceOver focus, and Reduce Motion fallback.
   - `App/AppShell.swift`: Wired `shelfFocusProgress` to smoothly fade `bottomBar` without changing `safeAreaInset` geometry.

## Verification
- `xcodegen generate`: Updated `ReadLoop.xcodeproj/project.pbxproj`.
- `swiftc -parse App/AppShell.swift App/Library/*.swift`: Passed with zero syntax errors.
- `swift test`: **451 tests passed** (29 XCTest including `XcodeProjectMembershipTests` + 422 Swift Testing, 0 failures).
- Xcode build, simulator, and physical iPhone 17 gesture/visual testing remain for manual verification per project Verification split.
