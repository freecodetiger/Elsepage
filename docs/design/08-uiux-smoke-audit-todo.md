# Elsepage UI/UX 全面冒烟测试与整改清单（Todo List）

- **审计日期**：2026-12-14
- **基线版本**：`030e832`（iPhone 17 Pro · iOS 26.5 模拟器实机截图 + `App/` 全量源码审计）
- **基线评分**：**77.0 / 100**（详见下方分项记录）
- **目标**：按 **P0 → P1 → P2** 分批闭环，将整机视觉一致性、交互完整性与无障碍水准拉升至 **90+**。

---

## 基线评分快照

| 维度 | 满分 | 基线得分 | 主要扣分项 |
| --- | :---: | :---: | --- |
| 1. 视觉识别与色彩/材质秩序 | 15 | 12.5 | 深色破戒 `Color.blue`、设置/标注冷暖断层、浮层材质混用 |
| 2. 书架页（核心首屏） | 15 | 12.5 | 底部 `⇅/⌃` 与 `+` 玻璃钮重叠、入阅读器占位封面换色缩水 |
| 3. 想法与我的页（沉淀闭环） | 15 | 13.0 | 详情页导航范式分裂、冷启动闪白、我的页缺搜索、来源缺书封 |
| 4. 阅读器与读后反思 | 15 | 11.5 | 阅读器浮层/选区/问 AI 视觉滞后、草稿缺下拉收键盘、动效漏降级 |
| 5. 设置页与首次引导 | 10 | 6.5 | 对话身份预览失真、一级设置偏极客、引导页老旧且缺触控高度 |
| 6. 信息架构与导航一致性 | 10 | 7.0 | 非书架页底部 TabBar 左偏、「想法」跨 Tab 重名、Toast 撞顶栏 |
| 7. 交互微体验、动效与边界态 | 10 | 7.5 | 补写胶囊跨书错位、版画封面实时重绘、Toast 漏 Reduce Motion |
| 8. 无障碍、Dynamic Type 与设计系统债 | 10 | 6.5 | VoiceOver 吞掉「回看原文」、主标题固定像素、死组件与双轨 Token |
| **总分** | **100** | **77.0** | — |

---

## Batch P0 — 实测级 Bug、无障碍缺陷与深色破戒修复

- [x] **P0-1｜书架底部与悬浮 `+` 按钮重叠修复**
  - 文件：`App/Library/LibraryView.swift`
  - 动作：调大 `collapsedShelf` 底部间距（`148 → 184`），让静止首屏时 `expandedShelf` 的 `⇅ / ⌃` 彻底避让右下角悬浮 `+` Liquid Glass 按钮，并保持 `LibraryInteractionUITests` 的短拖可达约束。
- [x] **P0-2｜阅读器打开占位封面缩水与“变脸”修复**
  - 文件：`App/Reader/ReaderScreen.swift`
  - 动作：将 `readerOpeningPlaceholder` 封面 `seed` 统一为 `model.book.id.hashValue`（与书架/想法一致，彻底消除点开无封面书瞬间变色变版画），并将占位宽度调整至更连贯的 `168pt`。
- [x] **P0-3｜深色模式系统蓝色破戒修复**
  - 文件：`App/Settings/RAGManagementView.swift`
  - 动作：`case .extracting` 徽章颜色由硬编码 `Color.blue` 改为 `ElsepageColor.accent`（浅色黛蓝、深色纯白单色）。
- [x] **P0-4｜VoiceOver 吞掉「回看原文」按钮修复**
  - 文件：`App/MyMind/MyMindView.swift`
  - 动作：重构 `BrainEvidenceSection` 的无障碍容器，仅合并引文与书名/关系文本，将「回看原文」按钮暴露为独立可聚焦交互节点。
- [x] **P0-5｜主标题 Dynamic Type 缩放 + 44pt 触控底线修复**
  - 文件：`App/Thoughts/ThoughtsView.swift`、`App/MyMind/MyMindView.swift`、`App/Library/LibraryView.swift`、`App/Onboarding/OnboardingView.swift`
  - 动作：「想法」/「我的」大标题由固定 `size: 28` 改为 `.system(.title, design: .serif, weight: .medium)`；`pendingReflectionCapsule` 最小高度 `40 → 44`；引导页跳过按钮增加 `.frame(minHeight: 44)`。
- [x] **P0-6｜待补写胶囊跨书错位 & 「想法」冷启动闪白修复**
  - 文件：`App/Library/LibraryView.swift`、`App/Thoughts/ThoughtsView.swift`
  - 动作：仅在当前聚焦书籍正是待补写书籍时显示补写胶囊（`pendingBook.id == book.id`）；「想法」加载态保留顶部 `masthead`，仅在内容区展示轻加载指示。

---

## Batch P1 — 导航对称性、阅读器/反思体验统一与设置预览修正

- [x] **P1-1｜修复非书架页底部 TabBar 左偏不对称**
  - 文件：`App/AppShell.swift`
  - 动作：`NativeSplitTabBar` 与 `ElsepageMaterialTabBar` 在 `showsCompose == false` 时平滑收缩右侧 64pt 预留位并居中对称，消除「想法」与「我的」页底部右偏空洞。
- [x] **P1-2｜消除「想法 Tab」与「我的 → 想法」术语重名**
  - 文件：`App/MyMind/MyMindView.swift`
  - 动作：「我的」页第一分区标签由「想法」明确为「看法」（Tab 2「想法」= 单次阅读记录流；「我的 → 看法」= 跨书沉淀演化出的长期观点），并保持编辑弹窗与无障碍语义一致。
- [x] **P1-3｜统一阅读器浮层、选区工具栏、问 AI 与标注列表视觉**
  - 文件：`App/Reader/ReaderScreen.swift`、`App/Reader/AnnotationUI.swift`、`App/Reader/ReaderHelpSheet.swift`、`App/Reflection/SessionReflectionSheet.swift`
  - 动作：
    - 柔和主题色块改为 `Color.elsepageReaderSepia`，阅读器显隐动画适配 `reduceMotion`；
    - `SelectionToolbar` 升级 `elsepageFloatingGlass` 兼容 Reduce Transparency；
    - `ReaderHelpSheet` 引用卡与操作区升级瑞士卡片（`ElsepageColor.surface` + `0.5pt` hairline + `ElsepageColor.accentSoft` + 左侧 `2.5pt` 强调条）；
    - `ReaderAnnotationsSheet` 升级暖纸画布与瑞士卡片排版；
    - `SessionReflectionSheet` 草稿页 `ScrollView` 增加 `.scrollDismissesKeyboard(.interactively)`。
- [x] **P1-4｜修复「对话身份」设置预览与真实界面不符**
  - 文件：`App/Settings/ConversationIdentitySettingsView.swift`
  - 动作：预览区改用与 `ReflectionConversationView` 一致的瑞士白色用户卡 + `surfaceSecondary` 2.5pt 顶条 AI 回应卡。
- [x] **P1-5｜成就 Toast 顶角悬浮避让、玻璃材质统一与 Reduce Motion 修复**
  - 文件：`App/Achievement/AchievementToast.swift`
  - 动作：增加顶部避让间距避免遮挡 44pt 悬浮圆钮；升级 `elsepageFloatingGlass` + `ElsepageColor.accentSoft` 图标底；外层转场与动画适配 `reduceMotion`。
- [x] **P1-6｜「我的」页检索能力与来源书封视觉锚点**
  - 文件：`App/MyMind/MyMindView.swift`、`App/AppShell.swift`
  - 动作：为 `MyMindView` 透传书封查询与加载回调，在记忆来源与详情证据卡附带缩略书封锚点，并在顶角提供轻量悬浮搜索（支持按内容检索看法 / 问题 / 记忆）。

---

## Batch P2 — 引导页 & 设置页焕新、封面性能缓存与设计系统收口

- [x] **P2-1｜重构首次引导页（瑞士极简 + 书封仪式感）**
  - 文件：`App/Onboarding/OnboardingView.swift`
  - 动作：返回钮换用 `ElsepageFloatingGlassButton`，表单卡统一 `14pt` 圆角 + `0.5pt` hairline，全部动画适配 `reduceMotion`，第 3 步 `firstRead` 展示刚导入书籍的精致书封预览。
- [x] **P2-2｜设置页信息架构降噪与暖纸画布统一**
  - 文件：`App/Settings/SettingsView.swift`、`App/Settings/RAGManagementView.swift`、`App/Settings/ConversationIdentitySettingsView.swift`
  - 动作：将 `Embedding`、`Reranker`、`每本书的检索进度`、`路由诊断` 收敛至「高级与检索」二级页，让设置首页聚焦「AI 聊天模型 / 反思与表达 / 高级与检索 / 数据与隐私」；全设置表单统一暖纸画布（`.scrollContentBackground(.hidden)` + `ElsepageColor.canvas`）。
- [x] **P2-3｜书架搜索空态统一 & 几何版画封面静态缓存**
  - 文件：`App/Library/LibraryView.swift`、`App/DesignSystem/ElsepageComponents.swift`
  - 动作：将书架搜索空态统一为极简编辑风；将 `ElsepageBookCover.editorialPrintMotif` 按 `(variant, width)` 缓存为静态 `UIImage` 图层，进一步降低滚动重绘开销。
- [x] **P2-4｜清理设计系统死代码**
  - 文件：`App/DesignSystem/ElsepageComponents.swift`
  - 动作：移除 0 调用的废弃组件 `ElsepageRootHeader` / `HeaderGlass`，避免新旧顶栏规范混用。

---

## 变更与复评记录

- **Batch P0（`107a3e7`）**：完成书架底部避让 `+` 按钮、阅读器占位封面 `seed`/宽度对齐、深色模式 `Color.blue` 清除、VoiceOver 拆分「回看原文」、主标题 Dynamic Type 与 44pt 触控修复、补写胶囊聚焦限定及「想法」加载态保留标题；`swift test` 445 项全绿。
- **Batch P1（`4eda24b`）**：完成非书架页底部 TabBar 居中对称、`看法` vs `想法` 语义去重、阅读器浮层/选区玻璃/问 AI/标注瑞士卡片与草稿下滑收键盘统一、「对话身份」预览对齐、成就 Toast 顶角避让与玻璃/Reduce Motion 升级、以及「我的」页悬浮搜索与来源书封锚点；`swift test` 445 项全绿。
- **Batch P2（当前提交）**：完成首次引导页瑞士焕新与书封仪式感、设置页二级收拢（`高级与检索`）与全设置暖纸画布统一、书架搜索空态统一与 `EditorialCoverMotifCache` 静态纹理缓存、移除 0 调用死代码 `ElsepageRootHeader`/`HeaderGlass`，并修正 `ElsepageSplitBarHost` 初始居中约束；`swift test` 445 项全绿，`xcodebuild` Debug 构建与 iPhone 17 Pro 模拟器三页实机截图复验通过。
- **复评预估**：**92.5 / 100**（剩余可选优化仅剩全仓历史 `ElsepageTheme` 全面迁至 `ElsepageColor`/`ElsepageSpacing` 单轨收敛与 `BrainThoughtDetailView`/`BrainQuestionDetailView` 详情顶栏是否进一步去导航栏化）。
