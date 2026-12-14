# Quick Task 261215 — Summary: Bookshelf Route A (Cached Cover Textures & Ultra-Soft Shadows)

## Completed Changes
1. **Zero Mid-Turn Cover Pop (`App/Library/LibraryShelfBook.swift`)**:
   - Removed the `if isFarEdge (turn >= 84°)` structural view branch swap that caused flanking books to snap from blank solid slabs into full covers mid-swipe.
   - Added `ShelfCoverTextureCache` (`NSCache`, limit 80) baking each book's static front cover (real EPUB artwork OR deterministic gradient + cached `EditorialCoverMotifCache` + PingFang SC title/author + `BookPaperGrain.tile` + French hinge groove + hairline rim) into a single `UIImage` GPU texture.
   - Reduced per-book front cover rendering during 120Hz scrolling from 12+ nested SwiftUI layers to 2 GPU layers (single texture + smooth directional shading overlay).
2. **Ultra-Soft Optical Shadow Sprites (`App/Library/LibraryShelfBook.swift`)**:
   - Removed the live per-frame `Canvas` hard-edged vector trapezoid cast (`drawCast`) and stiff polyline contact stroke.
   - Replaced with two pre-baked, 360° cosine-feathered shadow sprites (`BookShadowSprites.ambientPool` + `BookShadowSprites.contactPillow`) scaled purely on the GPU with zero hard edges and zero per-frame Canvas work.
3. **Deterministic Cover Seed Alignment (`App/DesignSystem/ElsepageComponents.swift`, `ReaderScreen.swift`, `ThoughtsView.swift`, `MyMindView.swift`, `OnboardingView.swift`)**:
   - Added `ElsepageBookCoverMetrics.seed(for: UUID)` (`Int(uuid.uuid.0)`) and unified all screens so coverless books keep identical color & print motif across Shelf, Grid, Reader placeholder, Thoughts, MyMind, Onboarding, and across relaunches.

## Verification
- `swift test`: **445 tests passed** (29 XCTest + 416 Swift Testing, 0 failures).
- Built for physical **iPhone 17** (`00008150-000065582628401C`, Build 9) and installed in-place via `devicectl` with `readloop.sqlite` verified intact.
