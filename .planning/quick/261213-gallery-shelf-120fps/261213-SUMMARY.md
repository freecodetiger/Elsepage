---
type: quick
date: 2026-12-13
status: complete
---

# 书架画廊化重构（低汉字密度 × 高图像占比）与 3D 书轮 120Hz 性能优化

## 完成内容
- **3D 书轮 120Hz 零离屏模糊渲染管线（`App/Library/LibraryShelfBook.swift`、`App/Library/LibraryShelfRow.swift`）**：
  - 新增 `BookShadowSprites`（启动一次离屏预烘焙 `96×48` 柔边环境池与 `16×64` 上下羽化书间 AO），彻底移除每帧 ~30 次实时 `.blur()` 与 `.mask` 离屏合成。
  - `BookPaperGrain` 升级为预乘标准 Alpha 颗粒贴图，移除 `.blendMode(.overlay)` 离屏合成。
  - `LibraryShelfRow` 锁定封面布局宽度，改用 GPU `.scaleEffect(scale, anchor: .bottom)` 实现景深缩放，滑动过程 0 文本重排。
  - 远端侧立书脊（`turn >= 84°`）启用 LOD 快路径，跳过封面内部 6 层装饰叠加；书脊增加出版物装帧双细线并柔化小字对比度。
- **高图像占比 × 低汉字密度画廊书架（`App/DesignSystem/ElsepageComponents.swift`、`App/Library/LibraryView.swift`、`App/Library/LibraryGridView.swift`）**：
  - 无封面 EPUB 升级为 4 套现代出版物几何版画装帧（同心弧 / 瑞士黄金分割块 / 经典拱门 / 极简圆盘腰封），提升无图场景的图形辨识度。
  - 放大 3D 焦点封面至 `210pt`；焦点区仅保留轻字重（`.medium`）+ 微字距（`tracking(1.0)`）的单行书名，读过时以细进度尺 + 纯数字 `%` 呈现，未开始直接留白；底部下拉引导改为无文字极简 `chevron.compact.down` 图标（保留 `"全部书籍"` 无障碍标签）。
  - 3 列藏书网格升级为纯封面画廊（标准字号下彻底移除每本书下方 3 行书名/作者小字，仅留封面与 2pt 进度线；Accessibility 大字号保留可读标题）。

## 验证证据
- `swift test`：445 项全部通过（29 XCTest + 416 Swift Testing，0 失败）。
- `xcodebuild`（iPhone 17 Pro / iOS 26.5 Simulator Debug）：`** BUILD SUCCEEDED **`。
- 已安装至 iPhone 17 Pro 模拟器并完成明/暗双模式实图核验。
