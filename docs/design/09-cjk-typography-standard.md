# Elsepage 中文/东亚移动端排版规范（CJK Typography Standard）

- **制定日期**：2026-12-14
- **适用范围**：Elsepage 全 App UI（书架 / 想法 / 我的 / 阅读器浮层与弹窗 / 读后反思 / 引导与设置）
- **权威参考**：
  1. W3C《中文排版需求》（CLREQ）— 行距、正文零字距、中西文呼吸间距、标点避头尾
  2. Apple Human Interface Guidelines（CJK Typography · PingFang SC / Hiragino）— 汉字字重克制、宽松行距、SwiftUI `.design(.serif)` 中文回退特性
  3. 日本デジタル庁デザインシステム（Digital Agency）& SmartHR Design System — 低跳跃率、留白优先、实用字号下限 ≥ 12pt
  4. Goodpatch / Mercari / note.com 日式 UI 实务 — 汉字灰度控制、避免多行加粗黑块、减少单卡汉字层级

---

## 核心原则（6 条铁律）

1. **纯净无衬线栈，杜绝假衬线混搭**
   - iOS 下 `.font(.system(..., design: .serif))` 仅对西文/数字生效（New York），简体中文静默回退为 `PingFang SC`，造成中西文混搭分裂。
   - 全 UI 统一采用原生系统无衬线栈（`PingFang SC` + `SF Pro`），以日式 MUJI / SmartHR 的清透气质呈现。
2. **松烟墨灰度与深色抗光晕**
   - 浅色主文本由 `#141413` 柔化为 **松烟炭墨 `#242320`**（与纯白卡对比度 ~15.3:1，远超 AAA 7:1 且消除刺眼硬对比）。
   - 深色主文本由 `#F4F4F4` 柔化为 **纯单色 `#E4E4E4`**（89.4% 白，严格满足 `r == g == b`），有效抑制 OLED 屏汉字光晕发胖（Halation）。
3. **多行汉字一律 `.regular`，消灭“黑块效应”**
   - 任何 ≥ 12 字的多行中文（想法摘要、问题、记忆、引文）强制使用 `.regular` 字重；页面大标题（`想法` / `我的`）降至 `.regular` 保持轻盈；仅短标题、激活 Tab、关键按钮使用 `.medium`。
4. **4 级清晰字阶 + 1.6x 黄金行高 + 正文零字距**
   - `cjkPageTitle`：`.title` / `.regular`（短标题允许微字距 `0.4–0.6pt`）
   - `cjkCardTitle`：`.callout` / `.medium`，`lineSpacing(6)`，`tracking(0)`（仅用于无副文本的极简标题）
   - `cjkCardLead`：`.callout` / `.regular`，`lineSpacing(7)`（≈ 1.6x 行高），`tracking(0)`
   - `cjkMeta`：`.caption` / `.regular`，`.monospacedDigit()`
5. **单卡低汉字层级**
   - 「我的 → 看法」列表卡片仅保留「状态微圆点 + 标题 + 数字日期」，正文沉淀至详情页，彻底消除单卡内多层汉字贴身打架。
   - 卡片内边距 `18pt`，卡片间距 `14pt`，用留白托住汉字密度。
6. **瑞士极简数字日期（减少重复「年月日」汉字）**
   - 视觉层使用 `2026 · 12`、`12.14`、`2026.12.14`（`ElsepageDateFormat.compactYearMonth` / `compactMonthDay` / `compactFullDate`），`VoiceOver` 的 `.accessibilityLabel` 仍朗读完整中文日期。
