# Elsepage「私人书房」全应用重构设计规范（Private Study Redesign Spec）

- **文档版本**：v1.0
- **制定日期**：2026-12-16
- **适用范围**：除 3D 红木书柜本体外之全应用界面与设计底座——设计系统（`ElsepagePalette` / `ElsepageDesignTokens` / `StudyPaperGrain`）、全局壳层（`AppShell`）、想法页（`ThoughtsView`）、我的页与成就（`MyMindView` / `AchievementToast`）、读后反思（`SessionReflectionSheet`）、阅读器周边与划线（`ReaderScreen` / `AnnotationUI` / `ReadiumReaderView` / `ReaderHelpSheet`）、设置与首次引导（`SettingsView` 族 / `OnboardingView`）
- **上位规范与演进关系**：
  - [ReadLoop_PRD.md](../../ReadLoop_PRD.md)：严守 P1–P9（`Reflection Quality > Memory Quality > Reader Agent Quality > Habit Loop > Reader Feature Breadth`），不改动 `readloop.sqlite` 数据库结构，不引入后端依赖。
  - [10-library-bookcase-spec.md](./10-library-bookcase-spec.md)：3D 深红木私人书柜（Build 25）作为全站美学北极星与既定成品，本次重构旨在让全 App 其余页面与书柜彻底融为同一个物理与情绪世界。
  - **对 [09-cjk-typography-standard.md](./09-cjk-typography-standard.md) 的继承与升级**：
    - **完整继承**：1.6× 黄金行高、多行正文零字距、单层防疲劳卡片、低硬反差墨色、瑞士极简数字日期（`2026 · 12` / `12.14` / `2026.12.14`）、全量 WCAG 2.1 AA（≥ 4.5:1）对比度验证。
    - **正式升级**：以已内置的开源字体 **霞鹜文楷（`LXGWWenKaiLite-Regular`）** 与 **苹方 Regular** 构成「书信手账双字体体系」；以 **轻雅暖棉纸 + 书房松黛绿 + 夜读台灯暖炭深色** 取代旧代“冷钢蓝 `#234B5A` + 瑞士纯冷黑深色 `#0B0B0B`”。

---

## 1. 设计哲学与已对齐决策清单

### 1.1 核心意象：同一间私人书房，不同的视线落点

> **「淡雅温馨的私人书房，而不是冰冷的工具软件，也不是沉重的满屏木纹。」**
>
> 书架已经为你推开了一间私密、安静、带着红木与布面温度的私人书房。当你从书架切向「想法」「我的」或翻开一本书写下读后反思时，你不该跨出书房走进一座冷灰色的现代主义展厅，而应该只是**把视线从书柜移到书桌**：
>
> - **书架（Library）**：抬眼望向深红胡桃木书柜与亚麻布书脊；
> - **想法（Thoughts）**：低头翻开铺在书桌上的**编年读书手账纸页**；
> - **我的（MyMind）**：拉开书桌旁的**私人思想索引盒**与**藏书票画册**；
> - **读后反思（Reflection）**：合上书，在台灯下铺开一张**素笺信纸**落笔，「页外」如老友在书页边轻声写下批注；
> - **阅读器（Reader）**：在柔和暖棉纸或夜读暖炭光下静读，以低饱和矿物彩铅划下触动之句。

### 1.2 已对齐的 12 项核心设计决策（D1–D12）

| 编号 | 维度 | 已确认决策 |
| :---: | :--- | :--- |
| **D1** | **内页淡雅尺度** | **轻雅东方书房**：极浅暖棉纸底（`#F6F1E7`）+ 慷慨留白 + 细腻 `0.5pt` 暖褐细线，克制素雅、久看不腻。 |
| **D2** | **全站主强调色** | **书房松黛绿**（浅色 `#2E5947` / 深色 `#7EA994`），源自老图书馆绿玻璃台灯，与深红木书架天然互补，彻底取代冷钢蓝 `#234B5A`。 |
| **D3** | **深色模式氛围** | **夜读台灯模式**：极克制的暗炭胡桃底（`#151210`）+ 暖褐深纸卡（`#1E1A16`）+ 柔羊皮暖白字（`#E6E0D6`），护眼且抑制 OLED 汉字光晕。 |
| **D4** | **纸张物理肌理** | 全内页叠加 **2–3% 极轻微棉纸颗粒肌理**（预烘焙可平铺静态纹理，零每帧计算开销，近看有纸张触感）。 |
| **D5** | **字体分工体系** | **书信手账分层**：页面大标题、书名、引文、空态寄语、藏书票 + **「我自己写下的反思正文」**用 **霞鹜文楷**；AI「页外」回应、记忆/看法/问题条目、系统元数据与按钮用 **苹方 Regular（1.6× 行高）**。 |
| **D6** | **想法页空间形态** | **编年手账纸页**：整页为一张连续展开的淡暖棉纸，去除沉重独立卡片外框，以 `0.5pt` 暖褐横线、月份印记与左侧微缩真实书封锚定每条反思。 |
| **D7** | **我的页与成就** | **私人索引盒 + 藏书票**：保持单层防疲劳列表，以书房同源微色标轻度区分三类（看法=松黛绿 / 问题=赤陶褐 / 记忆=古铜金）；成就页重塑为淡雅 **藏书票（Ex Libris）** 压印画廊。 |
| **D8** | **读后反思与对话** | **书桌信笺 + 书页批注**：写反思为无边框温润素笺；往来对话告别聊天气泡，我的思考自然落纸（霞鹜文楷），「页外」回应以左侧 `2pt` 松黛绿细竖线 + 极轻纸底呈现（苹方 Regular）。 |
| **D9** | **阅读器改造边界** | **仅对齐阅读器周边与色板**：默认纸色/夜读色对齐书房棉纸与夜读暖炭，四色划线改为低饱和矿物彩铅色，选区浮层、标注页与「问 AI」统一素笺风；**不动 Readium EPUB 阅读正文字体**。 |
| **D10** | **全局玻璃底栏** | **统一原生 Liquid Glass + 单一松黛绿**：完全保留 iOS 26 原生玻璃自动取色，全站选中态与强调图标统一为书房松黛绿（浅色 `#2E5947` / 深色 `#7EA994`）。 |
| **D11** | **私密书房收口五件套** | ① 精修底部 Tab 图标气质；② 设置页与首次引导全量暖纸化（零冷灰旧风残留）；③ 霞鹜文楷温润空态短句 + 极简静默计数（零打卡/仪表盘焦虑）；④ 统一细腻纸书触觉反馈；⑤ 书架↔内页之间增加极轻柔的淡入过渡缓和明暗落差。 |
| **D12** | **实施推进方式** | 审阅确认本 Spec 后，跳过网页原型，按 **Phase 1 → Phase 4** 分批直接落地至代码并原地无损覆盖安装至 iPhone 17 真机逐阶段验收。 |

### 1.3 不可违背的工程与体验红线

1. **绝不在文字密集页铺木纹或重阴影**：木材质仅属于 3D 书柜；所有文字界面以轻雅纸面与留白为主，确保长时阅读与写作零疲劳。
2. **零数据破坏与零模拟器依赖**：严禁改动 `readloop.sqlite` schema，真机安装必须原地覆盖并核验数据库完整；全流程不使用 iOS 模拟器。
3. **120Hz 性能守恒**：纸纹肌理必须一次性预烘焙为 `256×256pt` 静态 `UIImage` 平铺纹理，严禁在 `ScrollView` 内使用实时逐帧 `Canvas` 噪点或大半径 `.blur`。
4. **WCAG 2.1 AA 对比度数学保证**：所有正文字色与强调色在画布、素笺、柔和阅读纸、12% 淡色徽章底上必须实测 **≥ 4.5:1**，由 `AccessibilitySupportTests` 强制门禁。

---

## 2. 色彩与纸面材质系统（Private Study Palette & Surface）

### 2.1 全站语义色板（已通过 WCAG 2.1 数学验算）

所有色值统一定义于 [AccessibilitySupport.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/Sources/AppInfrastructure/AccessibilitySupport.swift) 的 `ElsepagePalette`，经由 `ElsepageColor`（[ElsepageDesignTokens.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/DesignSystem/ElsepageDesignTokens.swift)）向全 App 暴露。

| 语义 Token | 用途 | 浅色「轻雅东方书房」 | 深色「夜读台灯」 | 实测对比度（浅 / 深，对 `background`） |
| :--- | :--- | :--- | :--- | :--- |
| `background` | 主画布（暖棉纸 / 暗炭胡桃） | `#F6F1E7` | `#151210` | — |
| `surface` | 素笺卡片、表单分组、弹窗底 | `#FAF7F0` | `#1E1A16` | — |
| `surfaceSecondary` | 嵌套浅底、页外批注底、输入框轻底 | `#EDE6D8` | `#27221D` | — |
| `border` | `0.5pt` 暖褐细线、手账横线、藏书票框 | `#DDD3C2` | `#38312A` | — |
| `contentPrimary` | 主文字（松烟暖墨 / 柔羊皮暖白） | `#27231E` | `#E6E0D6` | **13.87:1** / **14.21:1** (AAA) |
| `contentSecondary` | 次级正文、批注正文、说明文字 | `#5D554A` | `#ADA395` | **6.51:1** / **7.50:1** (AA+) |
| `contentTertiary` | 极简数字日期、占位提示、静默计数 | `#685F53` | `#978D7F` | **5.57:1** / **5.71:1** (AA+) |
| `brand` / `interactive` | **书房松黛绿 / 夜灯玉松绿**（主强调色） | `#2E5947` | `#7EA994` | **7.08:1** / **7.10:1** (AAA) |
| `accentSoft` | 松黛绿极淡底色（选中徽章、轻提示底） | `#E5EDE7` | `#222C27` | `interactive` 其上 **6.68:1** / **5.48:1** |
| `onInteractive` | 实心松黛绿按钮上的文字/图标 | `#FAF7F0` | `#151210` | 对 `interactive` **7.45:1** / **7.10:1** |
| `success` | 已连接、已保存、正向状态（松叶绿） | `#2A6242` | `#74B58D` | ≥ 6.4:1 / ≥ 7.8:1 |
| `warning` | 轻提醒、待确认（琥珀茶褐） | `#8A5618` | `#D9A758` | ≥ 5.8:1 / ≥ 8.1:1 |
| `danger` | 删除、录音中、失败（朱砂印泥红） | `#A63A2B` | `#E07A68` | ≥ 5.6:1 / ≥ 6.1:1 |
| `readerSepia` | 阅读器「柔和」主题纸底 | `#F3EBDC` | `#211C17` | 主字其上 ≥ 13.0:1 / ≥ 12.1:1 |

#### 新增：私人索引盒三分区书房微色标（源自 3D 书脊 12 色系）

| 语义 Token | 归属分区 | 浅色 | 深色 | 对比度（对 `background`） |
| :--- | :--- | :--- | :--- | :--- |
| `facetThought` | 我的 → **看法**（松黛绿） | `#2E5947` | `#7EA994` | **7.08:1** / **7.10:1** |
| `facetQuestion` | 我的 → **问题**（赤陶赭石） | `#9E4B35` | `#D2866F` | **5.35:1** / **6.06:1** |
| `facetMemory` | 我的 → **记忆**（古铜琥珀） | `#8A6428` | `#CBA463` | **4.74:1** / **7.73:1** |

> **约束**：三色仅用于极克制的 **5pt 微圆点、2pt 细竖线、极淡徽章与藏书票印记**，绝不铺满整张大卡片背景，保持界面淡雅清透。

### 2.2 阅读器低饱和矿物彩铅划线色板

替换 [AnnotationUI.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/Reader/AnnotationUI.swift) 与 [ReadiumReaderView.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/Reader/ReadiumReaderView.swift) 中原有的刺眼系统荧光色（`.systemGreen` / `.systemBlue` / `.systemPink`），保持 `HighlightColor` 枚举与数据库存储完全兼容：

| `HighlightColor` | 书房矿物意象 | 工具栏色点（不透明） | 正文高亮叠加色（半透明） |
| :--- | :--- | :--- | :--- |
| `.yellow` | 暖琥珀铅（原「黄色」） | `#C89B42` | `rgba(200, 155, 66, 0.26)` |
| `.green` | 松黛绿铅（原「绿色」） | `#4E8568` | `rgba(78, 133, 104, 0.25)` |
| `.blue` | 青灰黛蓝（原「蓝色」） | `#547892` | `rgba(84, 120, 146, 0.24)` |
| `.pink` | 淡赤陶粉（原「粉色」） | `#C07368` | `rgba(192, 115, 104, 0.25)` |

### 2.3 预烘焙棉纸颗粒肌理（`StudyPaperGrain`）

- **视觉目标**：像在日光下轻抚一页日本越前和纸或微纹棉纸——**远看纯净留白，近看有细腻纤维呼吸**，绝不显脏或干扰小字辨认。
- **工程规格**（新增于 `App/DesignSystem/StudyPaperSurface.swift`）：
  - 启动后按需一次性在内存生成 `256×256px` 无缝可平铺单色微纤维噪点图（确定性伪随机种子 + 极柔和双线性模糊模拟纸浆纤维，避免刺眼像素点），缓存为静态 `UIImage`（内存占用 `< 256 KB`）。
  - 封装统一修饰符 `.studyPaperCanvas()`：
    - 底层铺 `ElsepageColor.canvas`（浅色 `#F6F1E7` / 深色 `#151210`）；
    - 上层叠加 `Image(uiImage: StudyPaperGrain.tile).resizable(resizingMode: .tile)`：
      - 浅色模式：`.blendMode(.multiply)` + `.opacity(0.028)`（约 2.8%）；
      - 深色模式：`.blendMode(.screen)` + `.opacity(0.022)`（约 2.2%）；
    - 自动监听 `@Environment(\.accessibilityReduceTransparency)` 与高对比度设置：开启时降级为纯色画布，零干扰；
    - 全程 `.allowsHitTesting(false)` 且 `.ignoresSafeArea()`。

### 2.4 设计系统收口（消除三轨并行工程债）

在 Phase 1 同步清理以下历史包袱，形成唯一事实源：
1. 删除 0 生产引用的 [ElsepageDesignComponents.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/DesignSystem/ElsepageDesignComponents.swift)。
2. 将零散引用 `ElsepageTheme.Spacing / Radius / Typography / Shadow` 的视图全部收口到 `ElsepageColor` / `ElsepageFont` / `ElsepageSpacing` / `ElsepageRadius` / `ElsepageMotion`（保留 `ElsepageTheme.swift` 仅作为 `Color.elsepage*` 桥接层或并入 `ElsepageDesignTokens.swift`）。
3. 更新 [AccessibilitySupportTests.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/Tests/ReadLoopCoreTests/AccessibilitySupportTests.swift)：将旧 `testDarkChromeTokensStayMonochromeAndLightBrandIsIndigo` 替换为 `testStudyPaletteWarmthAndPineAccentInvariants`（校验浅色暖棉纸 `r > g > b`、深色夜读暖炭低饱和 `r >= g >= b`、主强调色为绿系 `g > r && g >= b`），并**保留全部既有 WCAG AA 对比度断言**且新增三分区微色标 AA 断言。

---

## 3. 双字体排印体系（书信手账分层）

### 3.1 核心原则：手写归属感 × 印刷批注感

利用已随包内置的 `LXGWWenKaiLite-Regular.ttf`（PostScript 名：`LXGWWenKaiLite-Regular`），在全 App 中建立清晰的语义分工：

- **霞鹜文楷（手写与文气）**：代表**「书」与「我自己的笔迹」**——让用户每次看到自己写过的反思、翻过的书名、安静的页眉和空态寄语时，都能感受到一种只属于私人书房的温润归属感。
- **苹方 Regular（印刷与冷静）**：代表**「页外的批注」与「系统秩序」**——AI 的长段回应、提炼出的看法/问题/记忆条目、设置与按钮全部保持苹方 Regular + 1.6× 黄金行高，保证高密度阅读时眼球极度放松。

### 3.2 字体 Token 规范（全量支持 Dynamic Type）

所有霞鹜文楷 Token 必须使用 `Font.custom("LXGWWenKaiLite-Regular", size:, relativeTo:)`，确保系统调大字号时与苹方同步缩放，不出现倒挂：

| Token（`ElsepageFont`） | 字体家族 | 基准字号 / 相对样式 | 行距 (`lineSpacing`) | 字距 (`tracking`) | 使用场景 |
| :--- | :--- | :--- | :---: | :---: | :--- |
| `studyPageTitle` | 霞鹜文楷 | `28pt` (`.title`) | `4pt` | `0.8pt` | 「想法」「我的」页眉大标题、引导页主标题 |
| `studySectionTitle` | 霞鹜文楷 | `20pt` (`.title3`) | `5pt` | `0.4pt` | 书籍分组标题、详情页主标题、藏书票画廊主标 |
| `studyBookTitle` | 霞鹜文楷 | `15pt` (`.subheadline`) | `4pt` | `0.2pt` | 手账条目书名、反思页顶栏书名、证据引用书名 |
| `studyUserReflection` | 霞鹜文楷 | `16.5pt` (`.body`) | `8pt` (≈1.65×) | `0pt` | **反思编辑器落笔正文、手账列表摘录、详情页「我写的」正文** |
| `studyQuote` | 霞鹜文楷 | `15pt` (`.callout`) | `7pt` (≈1.6×) | `0pt` | 原文摘录、高亮引用段落 |
| `studyEmptyWhisper` | 霞鹜文楷 | `17pt` (`.callout`) | `8pt` | `0.5pt` | 全站空态留白寄语 |
| `studyExLibrisTitle` | 霞鹜文楷 | `15pt` (`.subheadline`) | `4pt` | `0.6pt` | 藏书票标题与铭文 |
| `studyAssistantBody` | 苹方 Regular | `.callout` (`16pt`) | `7pt` (≈1.6×) | `0pt` | **AI「页外」批注回应、问 AI 解答、长期记忆内容** |
| `studyIndexTitle` | 苹方 Regular / Medium | `.callout` (`16pt`) | `6pt` | `0pt` | 我的 → 看法/问题单层标题（微降重至 `.regular` 或轻 `.medium`） |
| `studyMeta` | 苹方 Regular + `monospacedDigit` | `.caption` (`12pt`) | `3pt` | `0.2pt` | 瑞士数字日期（`2026 · 12` / `12.14`）、静默计数（`12 札`）、页码进度 |
| `studyControl` | 苹方 Medium | `.subheadline` (`15pt`) | — | `0pt` | 按钮、Tab 切换、设置行标题 |

> **CLREQ 硬规则复核**：所有多行中文正文（无论霞鹜文楷或苹方）**严格零字距（`tracking = 0`）**，行高锁定 `1.6×–1.65×`；仅单行大标题与藏书票铭文允许 `0.4–0.8pt` 微呼吸字距。

---

## 4. 全局壳层、导航与私密仪式感（`AppShell` & `Haptics`）

### 4.1 底部原生 Liquid Glass TabBar（[AppShell.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/AppShell.swift)）

- **材质策略**：完全保留 iOS 26 原生 `UITabBar` Liquid Glass 自动取色机制，不叠加额外染色层，确保系统级 120Hz 透镜动效与原生质感。
- **色彩统一**：全局 `.tint(.elsepageInteractive)` 与 `UITabBar` 选中态自动切换为 **书房松黛绿**（浅色 `#2E5947` / 深色 `#7EA994`），彻底消除红木书架底部当前的冷钢蓝色割裂。
- **底部 Tab 图标精修**：告别偏科技/泛用软件感的灯泡图标，三个 Tab 统一为安静统一的纸书与书房语言：

| Tab | 名称 | 现行图标 | 重构新图标（未选 / 选中） | 意象说明 |
| :--- | :--- | :--- | :--- | :--- |
| `.library` | 书架 | `books.vertical` | `books.vertical` / `books.vertical.fill` | 保持经典书柜书脊意象 |
| `.mind` | 想法 | `lightbulb` | `book.pages` / `book.pages.fill` | 摊开的读书手账纸页，彻底摆脱科技感灯泡 |
| `.myMind` | 我的 | `person.crop.circle` | `tray.full` / `tray.full.fill` *(或备选 `archivebox` / `person.crop.circle`)* | 书桌旁的个人思想索引盒（审阅时如更偏爱保留人像可一键切回 `person.crop.circle`） |

### 4.2 书架 ↔ 暖棉纸内页的柔和淡入过渡

- **问题**：书架是深邃的红木暗景，而浅色模式下的「想法」「我的」是明亮的暖棉纸，原生 `TabView` 瞬切存在明显的亮度阶跃。
- **方案**：在 `AppShell` 中为 Tab 切换增加极轻柔的 **Cross-Fade 亮度缓冲过渡**（`duration = 0.22s`，`.easeInOut`），让深红木与暖棉纸之间像视线从书柜柔和低垂到书桌，绝不做夸张位移或缩放；系统开启 `accessibilityReduceMotion` 时自动降级为瞬切。

### 4.3 统一细腻的「纸书触觉」词汇表（[Haptics.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/DesignSystem/Haptics.swift)）

严守 PRD §10.4 封闭触觉原则（普通翻页与阅读永不震动），在现有方法基础上统一调柔触觉力度，贴合“合上笔记本 / 落印”的温和手感：
- `bookPulled()` / `cardExpanded()` / `tabSwitched()`：`UIImpactFeedbackGenerator(style: .soft, intensity: 0.65)`（取代偏硬的 `.light`，更像触碰厚棉纸）。
- `reflectionSaved()`：轻柔 `.success` 通知震动（如合上日记本）。
- `exLibrisStamped()`（藏书票成就解锁）：轻微 `.soft` + `0.08s` 后 `.success`，模拟纸面压印触感。
- `recordingPress()`：保持 `.medium` 清晰确认感；`annotationDeleted()` 保持 `.rigid` 警示区分。

---

## 5. 逐页面详细重构规格

### 5.1 书架壳层收口（[LibraryView.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/Library/LibraryView.swift)）

3D 深红木书柜本体、12 色书脊、120Hz 聚焦景深与拖拽移层（Build 25）**全部保持不变**，仅做以下三处与全站书房的无缝对齐：
1. **全局控件色收口**：顶部搜索/设置/返回/菜单玻璃钮与底栏选中态自动承接松黛绿。
2. **空书架状态（`emptyLibrary`）**：铺设 `.studyPaperCanvas()` 暖棉纸，文案使用 `ElsepageFont.studyEmptyWhisper`（霞鹜文楷）：“书架还空着，先请一本书进来。”，下方单枚松黛绿「导入一本书」按钮。
3. **搜索结果覆层**：背景铺设 `.studyPaperCanvas()`，搜索结果书名采用 `studyBookTitle`（霞鹜文楷），列表分隔线采用 `0.5pt` 暖褐细线。

---

### 5.2 「想法」页 — 编年手账纸页（[ThoughtsView.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/Thoughts/ThoughtsView.swift)）

#### 核心变革：从“白卡片流”变为“连续展开的编年读书手账”

```text
┌───────────────────────────────────────────────┐  ← 全屏 .studyPaperCanvas() 暖棉纸 + 2.8% 纸纹
│  [🔍]                             [📅]  [⚙]  │  ← 原生 Liquid Glass 顶角圆钮
│                                               │
│  想法                                  12 札  │  ← 霞鹜文楷 28pt + 右侧极淡松烟静默计数
│  ───────────────────────────────────────────  │  ← 0.5pt 暖褐横线（#DDD3C2）
│                                               │
│  2026 · 12                                    │  ← 极简数字月份印记（12pt monospacedDigit）
│                                               │
│  ┌────┐  穷查理宝典（珍藏版）          12.14  │  ← 左侧 34×48pt 真实微缩书封（带纸边细影）
│  │封面│  反向思考不是悲观，而是把所有会失败   │  ← 霞鹜文楷 16.5pt（lineSpacing 8）最多 3 行
│  │    │  的路径先标出来，剩下的路就变得格外   │
│  └────┘  安静……                               │
│          │ 页外有批注                         │  ← 2pt 松黛绿极细短竖线 + 12pt 淡墨提示
│  ···········································  │  ← 0.5pt 极轻暖褐内分隔线（左侧缩进对齐文字）
│                                               │
│  ┌────┐  纳瓦尔宝典                    12.11  │
│  │封面│  把时间从出租变成复利，前提是先敢于   │
│  └────┘  在没有即时掌声的下午独自思考。       │
│  ───────────────────────────────────────────  │
└───────────────────────────────────────────────┘
```

#### 细节规范
- **去盒化（No Heavy Card Boxes）**：时间线与按书分组两种视图均不再把每条反思关在独立白卡片里，而是让文字直接落在连续暖棉纸页面上，靠 **充足上下留白（条目 `padding(.vertical, 20)`）+ 极细 `0.5pt` 暖褐横线** 建立从容的手账秩序。
- **书封锚点**：左侧 `34×48pt` 圆角 `3pt` 真实书封（无封面书同步使用全站统一的 `ElsepageBookCover` 确定性色系），带 `0.5pt` 极淡边线与 `y: 2, radius: 4, opacity: 0.12` 柔和实体纸影。
- **书信双字体对比**：书名与反思摘录用 **霞鹜文楷**；日期（`12.14`）、章节、页外批注状态用 **苹方 Regular**，一眼区分「我写的」与「索引元信息」。
- **按书分组模式**：每本书以一个疏朗的「书封章头（`42×60pt` 书封 + 霞鹜文楷书名 + 极淡 `3 札`）」起笔，下方以细线依次串起该书的编年札记。
- **详情页（`ThoughtRecordDetailView`）**：
  - 同样采用 `.studyPaperCanvas()` 整张信纸展开；
  - 顶部为精致的**书本引子条**（微缩书封 + 霞鹜文楷书名 + `2026.12.14` + 轻点可「回看原文」）；
  - 我的反思正文用 **霞鹜文楷 `16.5pt` / `lineSpacing(8)`** 畅快铺展；
  - 「页外」的回应及后续追问，复用与 `SessionReflectionSheet` 完全一致的 **「书页批注样式」**（左侧 `2pt` 松黛绿细竖线 + `surfaceSecondary` 极轻纸底 + 苹方 Regular 1.6×），支持继续对话。

---

### 5.3 「我的」页 — 私人索引盒 + 藏书票画廊（[MyMindView.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/MyMind/MyMindView.swift)）

#### 5.3.1 主界面布局（保持单层防疲劳，注入书房索引盒质感）

```text
┌───────────────────────────────────────────────┐  ← 全屏 .studyPaperCanvas()
│  [🔍]                             [🔖]  [⚙]  │  ← 成就入口：rosette / seal 图标 + 松黛绿微点
│                                               │
│  我的                                  18 条  │  ← 霞鹜文楷 28pt + 静默计数
│                                               │
│    看法 · 6       问题 · 4       记忆 · 8     │  ← 三等分书签式细线 Tab，激活态下方 1.5pt
│  ════════════──────────────────────────────── │    松黛绿指示线（matchedGeometryEffect）
│                                               │
│  ●  真正的自由来自降低欲望阈值          12.14 │  ← 【看法】5pt 松黛绿微点 + 单层清晰标题 + 日期
│  ···········································  │    （正文收进详情，严格防视觉疲劳）
│  ●  复利需要极长的安静忍耐期            12.09 │
│  ───────────────────────────────────────────  │
└───────────────────────────────────────────────┘
```

#### 5.3.2 三分区差异化克制表达（同源微色标，绝不花哨）
1. **看法（Thoughts / Views）**：
   - 保持已验证最耐看的**单层结构**（状态微点 + 标题 + 极简数字日期）；
   - 状态微点采用 **松黛绿 `#2E5947` / `#7EA994`**（按置信度以实心点 / 半实心圈 / 空心细圈表达，零彩色药丸标签）；条目之间以 `0.5pt` 暖褐细线分隔，落在连续暖棉纸上（或极轻象牙素笺点击态）。
2. **问题（Questions）**：
   - 左侧一道 **`2pt` 赤陶赭石（`#9E4B35` / `#D2866F`）细竖线**，代表“悬而未决、等待继续追问的思考”；
   - 问题正文用苹方 Regular `15.5pt`（`lineSpacing(7)`），下方一行极淡数字日期与关联书名（霞鹜文楷）。
3. **记忆（Memories）**：
   - 左侧极克制的 **古铜琥珀（`#8A6428` / `#CBA463`）小菱形/短横印记**；
   - 记忆陈述用苹方 Regular `15pt`（`lineSpacing(6)`）；点击展开时以柔和 `surface`（象牙素笺）承托关联原文证据与「回看原文」独立可访问按钮（严守 VoiceOver 不吞按钮规范）；已归档记忆收拢于底部素雅折叠区。

#### 5.3.3 详情页与证据卡片
- 看法/问题详情页以 `.studyPaperCanvas()` 承托，顶部大标题采用霞鹜文楷 `20pt`，陈述与演变历程采用苹方 Regular 1.6×，原文引用段落以 **霞鹜文楷引文 + 左侧微缩书封 + 暖褐细边框** 呈现，保留一键「继续探讨」与「回看原文」。

#### 5.3.4 成就页重塑：藏书票画廊（Ex Libris Gallery）
- 标题：「藏书票」（副标极淡英文 `EX LIBRIS` 或纯中文静默计数 `已收藏 4 / 12 枚`）。
- 2 列画廊网格，每枚藏书票是一张纵横比约 `3:4` 的**象牙素笺纸牌（`#FAF7F0` / `#1E1A16`）**：
  - 内部嵌套 **双层古典藏书票细框**（外框 `0.5pt` 暖褐线，内缩 `4pt` 再画一层 `0.5pt` 极淡内框）；
  - 中央为松黛绿或古铜色的淡雅线性图标印记；
  - 下方为 **霞鹜文楷藏书票题名** + 极简获得日期（`2026.12.14`）；
  - 未解锁藏书票以极淡暖褐虚线框 + 铅笔灰度留白呈现，优雅克制、毫无游戏化促活压迫感。
- **成就解锁 Toast（[AchievementToast.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/Achievement/AchievementToast.swift)）**：同步换装为暖棉纸玻璃微章，左侧一枚微型双框藏书票小印 + 霞鹜文楷题名，严格遵守 `reduceMotion` 降级与顶栏 44pt 避让。

---

### 5.4 「读后反思 & 与页外对话」— 书桌信笺 + 书页批注（[SessionReflectionSheet.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/Reflection/SessionReflectionSheet.swift)）

这是 PRD P9 的最高优先级核心场景，必须做到**打开就不想匆忙关掉、落笔极其安心**：

```text
┌───────────────────────────────────────────────┐  ← 全屏 .studyPaperCanvas() 暖棉纸
│  [取消]                                 [保存]│  ← 顶部极简导航（保存为松黛绿文字或轻胶囊）
│                                               │
│  ┌──┐ 穷查理宝典（珍藏版） · 刚读完第 3 讲    │  ← 轻盈书本引子条（微缩书封 + 霞鹜文楷）
│  └──┘ ──────────────────────────────────────  │
│                                               │
│  （我落下的反思 — 霞鹜文楷 16.5pt）            │  ← 无厚重输入框盒子！直接落在素笺纸面上
│  这一章里芒格讲多元思维模型，其实最打动我的   │    占位提示用极淡霞鹜文楷：
│  不是“要懂很多学科”，而是承认单一视角天然     │    “合上书的这一刻，脑海里留下了什么？”
│  带着盲区……                                   │
│                                               │
│  ┌─────────────────────────────────────────┐  │  ← 【页外批注】告别聊天软件气泡！
│  ┃ 页外                                    │  │    左侧 2pt 松黛绿实心细竖线 +
│  ┃ 你抓住了一个很关键的反转：很多人把多元  │  │    surfaceSecondary 极轻暖底（圆角 10pt）
│  ┃ 模型当成知识炫耀，而你看到的是谦卑。    │  │    正文用苹方 Regular 16pt / 行高 1.6×
│  ┃ 在你之前读《纳瓦尔宝典》时，也曾提到…   │  │
│  └─────────────────────────────────────────┘  │
│                                               │
│  （继续写下一句 — 霞鹜文楷，自然左对齐落纸）  │  ← 连续书信流，零 IM 气泡、零左右弹跳
│                                               │
│  ┌─────────────────────────────────────────┐  │  ← 底部轻量素笺输入条 + 长按录音钮（朱砂红
│  │ 继续写下你的想法…            [🎙]  [↑]  │  │    录音脉冲态）+ 松黛绿发送钮
│  └─────────────────────────────────────────┘  │
└───────────────────────────────────────────────┘
```

#### 关键体验细节
- **彻底去 IM 化**：不再把反思对话渲染成微信/ChatGPT 式的左右彩色气泡；整条线程像一页**我与书房挚友的往来信笺**：
  - **我的每一段发言**：直接铺在暖棉纸上（**霞鹜文楷 `16.5pt` / `lineSpacing(8)`**），上方仅需极淡的身份落款（用户自定义名，默认「我」，单轮初稿时甚至隐藏落款以保持纯净）；
  - **页外的每一段回应**：缩进后以 **左侧 `2pt` 松黛绿细竖线 + `surfaceSecondary` 极轻纸底 + 苹方 Regular 1.6×** 呈现，内嵌的关联记忆/原文引文卡片采用象牙素笺 + 霞鹜文楷引文 + 可点击「回看原文」。
- **录音与键盘体验**：保留既有的下拉收键盘、语音波形录制与草稿保护逻辑；录音激活色使用温润 **朱砂印泥红 `#A63A2B` / `#E07A68`**，取代刺眼纯红。
- **发送中 / 思考态**：以一句极轻的霞鹜文楷微提示（如“页外正在翻阅你的笔记…”）配缓慢呼吸的松黛绿微点，克制安静。

---

### 5.5 阅读器周边与矿物色板对齐（[ReaderScreen.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/Reader/ReaderScreen.swift) / [AnnotationUI.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/Reader/AnnotationUI.swift) / [ReadiumReaderView.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/Reader/ReadiumReaderView.swift) / [ReaderHelpSheet.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/Reader/ReaderHelpSheet.swift)）

> **严格边界**：按决策 D9，**完全不动 Readium EPUB 正文字体设置与排版引擎**，只对齐周边色板、划线与浮层质感。

1. **阅读器主题色板对齐**：
   - `ReaderAppearanceSheet` 中的「柔和」主题色块绑定更新后的 `ElsepageColor.readerSepia`（`#F3EBDC`），与书房暖棉纸一脉相承；「深色」主题色块与周边 Sheet 背景绑定夜读台灯暖炭 `#151210`；
   - `ReaderAppearanceSheet` 表单背景使用 `.studyPaperCanvas()` + 象牙素笺分组，滑块与选中态为松黛绿。
2. **矿物彩铅四色划线**：
   - 同步替换 `AnnotationUI.swift`（工具栏色点 & 标注列表左竖线）与 `ReadiumReaderView.swift`（EPUB 正文高亮覆盖层）的四色为 §2.2 矿物彩铅色。
3. **阅读器周边浮层统一**：
   - **选区工具栏与高亮菜单**（`AnnotationUI`）：维持 `elsepageFloatingGlass`，内部图标色调统一为松烟暖墨 / 柔羊皮暖白，四色圆点换矿物彩铅色；
   - **标注与目录 Sheet**（`ReaderScreen`）：暖棉纸背景 + 象牙素笺条目 + 霞鹜文楷原文引文 + 苹方笔记与章节页码；
   - **「问 AI」面板**（`ReaderHelpSheet`）：复刻与反思页一致的**「霞鹜文楷原文摘录 + 左侧松黛绿细竖线页外批注」**语言，让读者在书内问 AI 与读后反思之间零风格跳变。

---

### 5.6 设置页与首次引导全量暖纸化（[SettingsView.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/Settings/SettingsView.swift) 族 / [OnboardingView.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/Onboarding/OnboardingView.swift)）

1. **设置页及其全部二级子页**（`SettingsView`、`ChatProviderView`、`ConversationIdentitySettingsView`、`AdvancedRetrievalSettingsView`、`RAGManagementView`、`DataSettingsView`）：
   - 全部应用 `.studyPaperCanvas()`（暖棉纸 + 微纸纹）与象牙素笺分组底（`.listRowBackground(ElsepageColor.surface)`），彻底消除 iOS 默认 `.insetGrouped` 列表在浅色下的系统冷白/冷灰残留；
   - 图标、Toggle 开关、保存按钮与链接统一承接 **书房松黛绿**；
   - **`ConversationIdentitySettingsView` 实时预览**：同步升级为全新**「霞鹜文楷落纸 + 左侧松黛绿竖线页外批注」**预览样式，确保所见即所得。
2. **首次引导页（`OnboardingView`）**：
   - 三步流程保持简洁，视觉全面切至「推开私人书房」：
     - 暖棉纸底 + 2.8% 微纸纹；
     - 顶部步骤点与主操作钮统一为松黛绿；
     - 主标题与欢迎语使用 **霞鹜文楷**（`studyPageTitle`），正本说明使用苹方 Regular 1.6×；
     - 表单与导入书封展示卡采用象牙素笺 + `0.5pt` 暖褐细线。

---

### 5.7 空态与页眉文气规范（零说教、零焦虑）

全站所有空态统一采用 **霞鹜文楷主寄语（`studyEmptyWhisper`）+ 极简苹方辅助提示（可选）**，彻底摒弃打卡激励、进度焦虑和软件味提示：

| 场景 | 霞鹜文楷主寄语 | 极轻辅助引导（苹方 13pt `textTertiary`） |
| :--- | :--- | :--- |
| **书架空态** | 书架还空着，先请一本书进来。 | 支持导入本地 EPUB 电子书（附松黛绿「导入书籍」钮） |
| **想法空态** | 尚无手账落笔。 | 读完一段后合上书，把留在心里的那句话记在这里。 |
| **我的 → 看法空态** | 看法会在反复阅读中慢慢长出来。 | 每次读后反思，页外会帮你把散落的灵感收拢成章。 |
| **我的 → 问题空态** | 此刻还没有悬而未决的问题。 | 那些一时没有答案的追问，会安静留在这里等你重逢。 |
| **我的 → 记忆空态** | 书房还没有记下关于你的偏好与脉络。 | 随着对话累积，长期记忆会自动沉淀，并随时由你修订。 |
| **搜索无结果** | 书房里暂未翻到与「{query}」相关的痕迹。 | 换一个词，或回书架慢慢翻找。 |

---

## 6. 分阶段实施路线图与验收门禁

本重构严格分 **4 个独立可验证的 Phase** 顺序推进；每个 Phase 完成后均执行 `swift test` 全绿 → **iPhone 17 真机原地无损覆盖安装（核验 `readloop.sqlite` 94.1 MB 完整）** → 真机视觉复验，确认稳健后再进入下一 Phase。

### Phase 1｜书房设计底座与全局壳层（约 1 次真机安装验收）
- **改动范围**：
  - [AccessibilitySupport.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/Sources/AppInfrastructure/AccessibilitySupport.swift)：升级 `ElsepagePalette` 为轻雅暖棉纸 + 书房松黛绿 + 夜读台灯暖炭 + 三分区书房微色标。
  - [AccessibilitySupportTests.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/Tests/ReadLoopCoreTests/AccessibilitySupportTests.swift)：更新书房色板不变量断言 + 扩展三分区微色标 WCAG AA 覆盖。
  - 新增 `App/DesignSystem/StudyPaperSurface.swift`：预烘焙 `256×256` 可平铺棉纸颗粒肌理 `StudyPaperGrain` 与 `.studyPaperCanvas()` 修饰符（同步运行 `xcodegen generate` 纳入工程）。
  - [ElsepageDesignTokens.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/DesignSystem/ElsepageDesignTokens.swift) & [ElsepageTheme.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/DesignSystem/ElsepageTheme.swift)：新增完整 `LXGWWenKaiLite-Regular` × 苹方双字体 Token；移除死文件 `ElsepageDesignComponents.swift`。
  - [Haptics.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/DesignSystem/Haptics.swift)：统一纸书轻柔触觉强度，新增 `tabSwitched()` / `exLibrisStamped()`。
  - [AppShell.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/AppShell.swift)：底栏松黛绿 tint、精修底部 Tab 图标（`book.pages` 等）、书架↔内页 `0.22s` 柔和淡入过渡。
  - [LibraryView.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/Library/LibraryView.swift)：空书架与搜索覆层接入 `.studyPaperCanvas()` 与霞鹜文楷文气（3D 书柜本体零改动）。
- **验收标准**：`swift test` 全绿（含 `XcodeProjectMembershipTests` 与全部 WCAG AA 测试）；真机打开书架可见底栏由冷蓝变为温润松黛绿，切页明暗柔和过渡。

### Phase 2｜「想法」编年手账纸页 & 「我的」私人索引盒与藏书票
- **改动范围**：
  - [ThoughtsView.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/Thoughts/ThoughtsView.swift)：去卡片盒化改造为连续暖棉纸编年手账（`0.5pt` 暖褐横线 + 微缩书封 + 霞鹜文楷摘录 + 静默计数 `N 札`），详情页统一为书桌信笺 + 左侧松黛绿批注。
  - [MyMindView.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/MyMind/MyMindView.swift)：暖棉纸画布、三等分书签细线 Tab、三分区书房微色标（松黛绿/赤陶褐/古铜金）、藏书票（Ex Libris）双框压印画廊、霞鹜文楷空态短句（保持 VoiceOver「回看原文」独立焦点）。
  - [AchievementToast.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/Achievement/AchievementToast.swift)：藏书票小印玻璃横幅 + `exLibrisStamped()` 触觉。
- **验收标准**：`swift test` 全绿；真机明/暗双色实测「想法」编年手账、「我的」三分区与藏书票画廊，核验 120Hz 滚动流畅度与长文零黑块疲劳感。

### Phase 3｜「读后反思」书桌信笺与书页批注 & 「阅读器」周边与矿物色板
- **改动范围**：
  - [SessionReflectionSheet.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/Reflection/SessionReflectionSheet.swift)：无框素笺落笔（霞鹜文楷）、彻底去气泡化为「落纸正文 + 左侧松黛绿竖线页外批注」书信流、朱砂红录音态、柔和书本引子条。
  - [AnnotationUI.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/Reader/AnnotationUI.swift) & [ReadiumReaderView.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/Reader/ReadiumReaderView.swift)：替换四色划线为低饱和矿物彩铅色（不动 EPUB 正文字体）。
  - [ReaderScreen.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/Reader/ReaderScreen.swift) & [ReaderHelpSheet.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/Reader/ReaderHelpSheet.swift)：阅读设置柔和/深色主题色板对齐、标注与目录 Sheet 暖纸化、「问 AI」面板统一霞鹜文楷引文 + 松黛绿批注风格。
- **验收标准**：`swift test` 全绿；真机完整走通「书架抽书 → 阅读矿物划线 → 问 AI → 读后反思写字/语音与页外对话 → 沉淀到想法与我的」全链路体验。

### Phase 4｜「设置」与「首次引导」全量收口 + 全应用视觉终检
- **改动范围**：
  - [SettingsView.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/Settings/SettingsView.swift)、[ConversationIdentitySettingsView.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/Settings/ConversationIdentitySettingsView.swift)、[RAGManagementView.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/Settings/RAGManagementView.swift)：全部页面与子列表统一 `.studyPaperCanvas()` + 象牙素笺分组底；对话身份预览同步为真实「霞鹜文楷 + 左侧松黛绿批注」效果。
  - [OnboardingView.swift](file:///Users/zpc/orca/workspaces/elsepage/spirula/App/Onboarding/OnboardingView.swift)：暖棉纸与霞鹜文楷三步引导焕新。
  - 全仓清理残余 `ElsepageTheme.*` 旧引用与硬编码色值，更新 `docs/design/README.md` 与 `.planning/STATE.md`。
- **验收标准**：`swift test` 全绿 + `test_debug_loop.py` 全绿；iPhone 17 真机明/暗双色全页面走查，零冷灰旧风残留，数据库完好无损。
