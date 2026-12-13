# Quick Task 261214 — Summary: Hide Clear All Memories Deep Inside Settings

## Completed Changes
1. **Removed exposed destructive action from `MyMindView`** (`App/MyMind/MyMindView.swift`):
   - Removed the red `"清除全部记忆"` button, `showsClearAll` state, and confirmation dialog from `memoriesFacet`.
2. **Moved bulk memory deletion into `DataSettingsModel`** (`App/Settings/DataSettingsModel.swift`, `App/AppModel.swift`):
   - Added `brain` dependency, `clearAllMemories()`, and `onMemoriesCleared` callback wired to `myMind?.reload()`.
3. **Tucked irreversible cleanup actions deep into Settings** (`App/Settings/SettingsView.swift`):
   - Softened `"数据与导出"` status subtitle on Settings root (`备份与本地存储`, muted) instead of advertising `"清除本地数据"`.
   - Added a quiet bottom `NavigationLink("高级数据清理")` inside `DataSettingsView` leading to `AdvancedDataCleanupView` (`设置 → 数据与导出 → 高级数据清理`), housing `"清除全部记忆"` (with two-stage confirmation + final alert), `"删除书籍与索引"`, and `"清除所有本地数据"`.

## Verification
- `swift test`: **445 tests passed** (29 XCTest + 416 Swift Testing, 0 failures).
- `xcodebuild` Debug build succeeded; verified clean `我的 → 记忆` simulator screenshot (`sim-mymind-memories-clean.png`).
