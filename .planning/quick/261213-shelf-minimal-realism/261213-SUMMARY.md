---
type: quick
date: 2026-12-13
status: complete
---

# 书架去卡片极简重构与 3D 书本真实材质/光学阴影升级

## 完成内容
- **3D 书本真实材质与三层光学阴影（`App/Library/LibraryShelfBook.swift`、`App/DesignSystem/ElsepageComponents.swift`）**：
  - 新增静态缓存 `BookPaperGrain`（`64×64` 离屏 CoreGraphics 生成的平铺布面/纸张微颗粒），以 `.overlay` 叠加到封面、书脊与 3 列网格封面上，零滚动开销保持 120Hz 流畅度。
  - 封面新增精装书槽（French groove 暗沟 + 亮棱）、暖米多页层叠切口（含硬壳出檐缩进与内侧压影）、左上 35° 主光丝绒高光与顶部高光边。
  - 书脊新增圆柱弧面高光、顶光/底桌面遮蔽衰减、头布细边提示及烫印微凹书脊字。
  - 落地阴影升级为三层光学结构（浅色采用微暖深褐灰，深色纯黑中性）：宽散射环境池（`blur 10.5`）+ 随旋转实时变形的中距定向投射影（`blur 3.8`）+ 高浓度紧贴底边的接触 AO（`blur 1.0`），并加入上下羽化的书脊间侧向 AO。
- **书架去卡片极致减法（`App/Library/LibraryView.swift`）**：
  - 移除 3D 书轮下方白底大卡片与全部藏书网格顶部的重复 `expandedCurrentRow` 横条。
  - 焦点书详情回归无框瑞士排版（衬线书名、作者·章节、细进度尺 + 等宽百分比，仅在存在待补记反思时呈现柔和胶囊入口），下滑直接进入全量 3 列「全部藏书」网格；首屏留白微调使底部玻璃 TabBar 后方彻底清爽无文字重叠。

## 验证证据
- `swift test`：445 项全部通过（29 XCTest + 416 Swift Testing，0 失败）。
- `xcodebuild`（iPhone 17 Pro / iOS 26.5 Simulator Debug）：`** BUILD SUCCEEDED **`。
- 已安装至 iPhone 17 Pro 模拟器并完成 7 本样例书实机渲染自查（浅色与深色双模式截屏确认材质、阴影、排版与无障碍结构正常）。
