# Project State

## Project Reference

See: .planning/PROJECT.md (updated 2026-08-29)

**Core value:** 用户在读完书后愿意持续输出高质量 Reflection,并随时间累积成可回溯的个人思想档案
**Current focus:** v0.5 TestFlight 就绪 — Phase 1 信任基线

## Current Position

Phase: 6 of 11 (习惯打磨与偏差批量修)
Plan: Phase 6 执行中 (v0.5 最后一个 phase)
Status: In progress
Last activity: 2026-12-02 — Quick task 261202-w55 书架和网格连续纵向滚动，真机验收待用户

Progress: [█████░░░░░] 50% (10/22 plans)

Milestone: v0.5 TestFlight 就绪 (Phases 1-6)
Next milestone: v1.0 App Store 首发 (Phases 7-11)

## Performance Metrics

**Velocity:**
- Total plans completed: 0
- Average duration: -
- Total execution time: -

## Accumulated Context

### Decisions

Decisions are logged in PROJECT.md Key Decisions table.
Recent decisions affecting current work:

- [Init]: 首发两阶段 v0.5 → v1.0;软缺口纳入 Library/Today、Journal 用户编辑、小偏差批量修
- [Init]: 不做真流式,移除假开关;PRD 偏差写回 v0.3
- [Init]: Agent 只做开发+swift test;构建/真机/上架由用户手动;Bench 含 LLM 评审
- [Init]: 并发模型=每 phase 一个 worktree(gsd/phase-{N}-{slug}),main 为唯一集成区

### Pending Todos

None yet.

### Blockers/Concerns

None yet.

Phase: 11 of 11 (首发验收) — 代码侧完成
Plan: UAT 清单已交付 (docs/release/UAT-CHECKLIST.md); 剩余全部为用户真机验收项
Status: Awaiting user acceptance
Last activity: 2026-08-29 — Phase 9/10/11 代码侧完成; 评审基线 20.10/22; 317 ST + 26 XCT 全绿; 修复 Haptics.swift 工程遗漏并加防回归测试

Progress: [█████████▓] 95% (21/22 plans)

v0.5 用户待办 (真机): xcodebuild 构建并上 TestFlight → 验收清单见 .planning/UAT-v0.5.md (待补)

## Deferred Items

| Category | Item | Status | Deferred At |
|----------|------|--------|-------------|
| Feature | 真流式输出(SSE) | Out of Scope(首发) | Init |
| Feature | 模型列表拉取 | Out of Scope | Init |
| Feature | Today 历史回顾一句(P1) | v2 | Init |

## Session Continuity

Last session: 2026-08-29
Stopped at: v1.1 Personal Brain — Phase 12-19 全部完成,v1.1 代码收官(356 tests 全绿);待用户 xcodebuild + 真机验收(投影自动更新/继续想想/MyMind);v1.0 Phase 11 同样待用户验收
Resume file: .planning/phases/19-brain-observability/19-SUMMARY.md

### v1.1 Brain 里程碑进度

- [x] Phase 12: Brain Domain + Persistence(BrainCore 模块 / brainItems v21 迁移 / memories 回填 / 6 测试)
- [x] Phase 13: Brain UI(三分区 + 详情/编辑 + Memory 来源性质;App xcodebuild 编译验证待用户)
- [x] Phase 14: Evidence / Relation(brainItemEvidence/Relations + Reflection 删除清理 + 详情页来源区块)
- [ ] Phase 15: Persistent Embedding + BrainRetriever(下一步)
- [ ] Phase 16: Agent Bridge(BrainContextProvider → ContextCandidate → ContextAssembler)
- [ ] Phase 17: BrainProjectionService(LLM 提议,代码执行;attach > update > create)
- [ ] Phase 18: Revision / Evolution(brainItemRevisions 演化时间线)
- [ ] Phase 19: Evaluation / Observability

## Quick Tasks Completed

- 2026-12-17：3D 取书、右脊高清封面、把玩与可逆归架。提交 `aa7246b`、`9b1e566`。460 项包测试和 iOS SDK 类型检查通过，真机手势、光照与帧率待验。[执行记录](quick/261217-jep-shelf-pickup/SUMMARY.md)

- 2026-12-02：书架和全部书籍改为同一页的原生纵向滚动，短拖可停在中间，两个按钮滚向对应区段。提交 `4a71fa8`，444 项包测试与 iOS SDK 类型检查通过，UI 手势用例待运行。[执行记录](quick/261202-w55-stack-bookshelf-and-grid-in-one-vertical/261202-w55-SUMMARY.md)

- 2026-12-02：书架与网格随纵向手势过渡，按松手速度和距离完成或取消切换，网格仅在顶部允许下拉收拢。提交 `6e78eb8`，444 项包测试与 iOS SDK 类型检查通过，新增 UI 手势用例待运行。[执行记录](quick/261202-ut0-make-bookshelf-expand-and-collapse-follo/261202-ut0-SUMMARY.md)

- 2026-12-02：书底边与接触影共享透视坐标，左右半转样本通过本机渲染检查。提交 `700a833`，444 项包测试与 iOS SDK 类型检查通过。[执行记录](quick/261202-tll-align-bookshelf-contact-shadows-with-pro/261202-tll-SUMMARY.md)

- 2026-12-02：书架使用系统滚动预测并调整书封、页芯与独立方向性投影。提交 `581fe96` 和 `d69c6ba`，444 项包测试与 iOS SDK 类型检查通过。[执行记录](quick/261202-mhp-refine-bookshelf-momentum-materials-and-/261202-mhp-SUMMARY.md)

- 2026-12-02：限制折叠态顶部留白，切换书架模式时从顶部重新建立纵向滚动位置。提交 `1ba98e7`，444 项包测试与 iOS SDK 类型检查通过。[执行记录](quick/261202-m3s-fix-collapsed-bookshelf-vertical-layout-/261202-m3s-SUMMARY.md)

- 2026-12-02：折叠书架支持左右滑动、逐本吸附、跟手转向及返回保留选中书。提交 `4072a59`，444 项包测试通过，书架视图与新增 UI 用例通过 iOS SDK 类型检查。[执行记录](quick/261202-l4m-add-horizontal-browsing-to-the-collapsed/261202-l4m-SUMMARY.md)

- 2026-12-02：折叠书架改为中央封面与左右外转书脊，逐本绘制短投影，保留展开网格与阅读入口。提交 `9e80974`，416 项 Swift Testing 和 28 项 XCTest 通过，真机待验收。[执行记录](quick/261202-jir-implement-the-bookshelf-perspective-and-/261202-jir-SUMMARY.md)

- 2026-10-22：README 与贡献入口更新完成（`.planning/quick/261022-ks4-refresh-readme-and-add-a-contributor-gui/261022-ks4-SUMMARY.md`）；按当前代码整理英文主页，新增中文 `CONTRIBUTING.md` 并接入开发指南，说明分支/PR、验证职责与 GPL-3.0 贡献许可。63 处本地链接/锚点、配置版本和测试目标说明校验通过；许可证与业务/构建输入未变，未运行 Swift/Xcode 验收。

- 2026-10-22：按用户选择采用未经修改的 GPL-3.0（`GPL-3.0-only`），根目录 `LICENSE` 与 SPDX 标准文本逐字节一致，无额外例外或限制；README 添加版权与许可说明，开发入口同步更新。记录见 `.planning/quick/261022-koj-adopt-the-unmodified-gpl-3-0-license-and/261022-koj-SUMMARY.md`；仅许可证与文档变更，未运行 Swift/Xcode 验收。

- 2026-10-22：协作前仓库清理完成（`.planning/quick/261022-k3q-audit-repository-hygiene-for-collaborato/261022-k3q-SUMMARY.md`）；删除重复 Logo、约 4.74 GiB 被忽略的构建缓存和 4 个 Finder 元数据文件，归拢品牌素材/旧原型，新增开发入口与文件审计报告。6 个迁移文件内容不变、18 个 AppIcon 引用和 30 个文档本地链接检查通过；无业务/构建输入变更，未运行 Swift 或 Xcode 验收。

- 2026-09-12：DEBUG 测试闭环 v1（.planning/quick/debug-loop/SUMMARY.md），包测试与执行器测试通过；App/USB 真机验收待用户，见 docs/DEBUG-LOOP.md。
- 2026-09-12：Phase 1 A 文本测量/富文本缓存代码落地（.planning/quick/phase1-text-cache/SUMMARY.md）；包测试通过，App target 与真机命中率对照待验收。
- 2026-09-12：Phase 2 B 流式输出去抖合并代码落地（.planning/quick/260912-gut-b-reflectionconversationmodel-textdelta-/SUMMARY.md）；包测试通过，App target 与真机刷新次数/视觉等价待用户安装验收。
- 2026-09-12：Phase 3 C 阅读器打开管线代码落地并完成真机性能采样（.planning/quick/260912-i4j-c-reader-resume-position-preferences-pub/SUMMARY.md）；复开缓存命中，性能证据见 docs/testing/interaction-perf/2026-09-12-reader-reopen.json，视觉语义待确认。
- 2026-09-12：Phase 5 E-P2 冷启动数据库迁移移出主 actor（.planning/quick/260912-je1-e-p2-appdatabase-appmodel-start-local-fi/SUMMARY.md）；AppDatabase.openOffMain 与 AppModel 启动接缝已落地，353 个包测试全绿，真机启动体感待验收。
- 2026-09-13：客户端交互性能闭环真机验收通过（`.planning/quick/260913-interaction-perf-acceptance/SUMMARY.md`）；A/C/D/E-P2 通过，B 因当前 Provider 非流式延至 v2 SSE；证据见 `docs/testing/interaction-perf/2026-09-13-interaction-acceptance.json`。
- 2026-09-13：Voice Reflection 交付水准代码完成（`.planning/quick/260913-voice-delivery/SUMMARY.md`）；365 tests 全绿，真机权限/录音/播放/删除/强杀验收待用户，清单见 `docs/testing/voice/2026-09-13-delivery-checklist.md`。
- 2026-09-13：Anti-Spoiler CARC 实现完成（`.planning/quick/260913-anti-spoiler-carc/SUMMARY.md`）；373 tests 全绿，Spec 见 `docs/ANTI_SPOILER_SPEC.md`。
- 2026-09-13：Reader Help 临时选句答疑 Spec 完成（`.planning/quick/260913-reader-help-spec/SUMMARY.md`）；文档见 `docs/READER_HELP_SPEC.md`。
- 2026-09-13：Reader Help 临时选句答疑代码完成（`.planning/quick/260913-reader-help-delivery/SUMMARY.md`）；382 tests 全绿，真机验收见 `docs/testing/reader-help/2026-09-13-delivery-checklist.md`。
- 2026-09-13：Reader Help 关闭语义与回答边界修正完成（`.planning/quick/260913-reader-help-dismissal-and-grounding/SUMMARY.md`）；下滑不丢失、X 完全丢弃、Prompt v2 允许现实背景回答，未引入 WebSearch。
- 2026-09-13：Reader Help Citation 返回体验修复完成（`.planning/quick/260913-reader-help-citation-return/SUMMARY.md`）；原文来源标签替代 E1，跳转时保留回答与 thread。
- 2026-09-13：Agent Markdown v3 渲染完成（`.planning/quick/260913-agent-markdown-v3/SUMMARY.md`）；标题/列表/引用/代码块可渲染，Reader Help Prompt v3 支持更长结构化回答。
- 2026-09-13：选区工具栏“聊聊”删除完成（`.planning/quick/260913-remove-reader-reflect-action/SUMMARY.md`）；保留笔记、问和复制入口。
- 2026-09-13：Reader Help 保存笔记反馈完成（`.planning/quick/260913-reader-help-note-feedback/SUMMARY.md`、`.planning/quick/260913-reader-help-note-decoration/SUMMARY.md`）；保存后正文显示 note underline，并可点击打开。
- 2026-09-13：Note 重叠命中与预览/编辑双态完成（`.planning/quick/260913-note-overlap-and-preview/SUMMARY.md`）；重叠时提供“笔记 / 高亮”选择器，Note editor 默认 Markdown 预览。
- 2026-09-13：Note / Highlight 冲突选择器完成（`.planning/quick/260913-annotation-conflict-picker/SUMMARY.md`）；仅真实重叠时二次选择笔记或高亮。
- 2026-09-13：Annotation Model Refactor Spec 完成（`.planning/quick/260913-annotation-model-spec/SUMMARY.md`）；Range 成为唯一身份，Highlight/Note 完全解耦，Note 允许交叉并追加数组，旧交叉高亮保留较新者。
- 2026-09-13：Annotation Model Refactor 落地完成（`.planning/quick/260913-annotation-model-refactor/SUMMARY.md`）；v28 迁移、TextAnnotation 聚合、NoteEntry 数组和冲突 selector 已实现，387 tests 全绿。
- 2026-09-13：Readium Selection Range Bridge 完成（`.planning/quick/260913-readium-range-bridge/SUMMARY.md`）；通过 evaluateJavaScript 获取真实 start/end，388 tests 全绿。
- 2026-09-13：Annotation 点击坐标冲突消歧完成（`.planning/quick/260913-annotation-overlap-hit-fix/SUMMARY.md`）；按 decoration clickableElements 的 hit rect 判定，且菜单锚定实际点击点，只有点击点同时命中 Note 和 Highlight 才显示选择器。
- 2026-09-13：UI 语言与信息架构重构完成（`.planning/quick/260913-ui-language-and-ia/SUMMARY.md`）；锁定“页外 / 今天 / 书架 / 想法 / 我的”和阅读记录/看法/问题/记忆语义，应用壳层改为中性黑白 token，拆分交互色与状态色，重构想法/我的页层级；Spec 见 `docs/UI_LANGUAGE_AND_IA_SPEC.md`，swift test 全绿（388 Swift Testing + XCTest 0 failures），Xcode/真机视觉验收待用户。
- 2026-09-14：想法页减法 HTML 原型完成（`.planning/quick/260914-thoughts-html-prototype/SUMMARY.md`）；交付 `docs/prototypes/thoughts-redesign.html`，删除档案入口，覆盖固定概要、扫读/展开、明暗预览与中文日期；已完成 Chrome 实渲染，待用户审阅视觉方向。
- 2026-09-14：想法页 UI 重构 Spec 完成（`.planning/quick/260914-thoughts-ui-redesign-spec/SUMMARY.md`）；新增 `docs/THOUGHTS_UI_REDESIGN_SPEC.md`，锁定删除档案入口/状态/筛选、自动 AI 回应、首次两输入生成不可变概要、玻璃仅用于导航浮层、卡片只留书名中文日期与概要；旧 UI 规范已同步指向新 spec。
- 2026-09-14：想法页 UI 重构代码落地（`.planning/quick/260914-thoughts-ui-implementation/SUMMARY.md`）；新增 v29 不可变概要、自动首次回应与后台补齐，删除档案入口/筛选/状态/手动回应，卡片收敛为书名+中文日期+概要，点击进入独立记录世界，详情隐藏系统标题栏并保留左上角玻璃悬浮返回，含概要、用户/AI inline 头像署名正文、每条回应的轻量依据脚注、这次留下和对话输入；391 包测试全绿，Xcode 真机验收待用户。
- 2026-09-14：对话身份设置完成（`.planning/quick/260914-conversation-identity-settings/SUMMARY.md`）；设置新增用户名/AI名称、头像符号选择、实时预览和恢复默认，偏好通过 AppStorage 即时作用于对话消息；391 包测试全绿。
- 2026-09-14：删除 Today 独立 Tab（`.planning/quick/260914-remove-today-tab/SUMMARY.md`）；主导航改为书架/想法/我的，默认进入书架；补写 Reflection 降为书架顶部 Next Action，连续阅读/连续思考迁入我的；391 包测试全绿。
- 2026-09-14：书架第一轮重构落地（`.planning/quick/260914-bookshelf-first-pass/SUMMARY.md`）；当前阅读桌面、彩色书脊书架、书脊/封面切换、按压缩放与抽出动画已实现；Today 已从主导航移除，补写动作附着当前书，Streak 迁入我的；391 包测试全绿。
- 2026-09-14：书架桌面视觉与比例修正完成（`.planning/quick/260914-wgk-bookshelf-desk-polish/SUMMARY.md`）；当前书不再在桌面和书架重复出现，封面与书脊统一为同一对象高度，圆角卡片改为浅桌面承托，补写入口收成封面便签；391 包测试全绿，Xcode 真机视觉验收待用户。
- 2026-09-14：书架桌面动作层级修正完成（`.planning/quick/260914-wjk-bookshelf-action-parity/SUMMARY.md`）；移除封面补写便签，将“补写想法”与“继续阅读”改为同级同样式操作，并在窄宽度下自动纵向排列；391 包测试全绿，Xcode 真机视觉验收待用户。
- 2026-09-14：书架打开阅读器连续过渡完成（`.planning/quick/260914-wlx-zoom-transition/SUMMARY.md`）；当前封面/书脊/封面模式接入 iOS 18 原生 zoom transition，移除书脊 140ms 固定等待，Reader 准备态改为封面占位并交叉淡入正文，Reduce Motion 回退保留；391 包测试全绿，Xcode 真机转场验收待用户。
- 2026-09-14：书架阅读桌面固定排布完成（`.planning/quick/260914-wpb-fixed-reading-desk/SUMMARY.md`）；书籍舞台、标题/作者/进度槽位和动作位置不再随书名长度变化，普通字号动作等宽，设备宽度与 Accessibility 字号才触发确定性回退；391 包测试全绿，Xcode 真机视觉验收待用户。
- 2026-09-14：书架封面抽象书签删除完成（`.planning/quick/260914-wqp-remove-cover-bookmark/SUMMARY.md`）；移除封面右侧仅露出一点的进度 Capsule，进度只保留信息区进度条与百分比，并清理 Spec 中旧便签/书签语义；391 包测试全绿，Xcode 真机视觉验收待用户。
- 2026-09-14：书架现代拟物重构完成（`.planning/quick/260914-wt4-prd-spec/SUMMARY.md`）；PRD/Spec 改为允许低对比现代家具感材质，阅读区使用铺满宽度的程序化胡桃木桌面，书封增加页芯与接触阴影，书脊模式改为每排共享木质承托板并支持 6–1 列宽度回退；391 包测试全绿，Xcode 真机材质与对比度验收待用户。
- 2026-09-14：书架木质拟物撤回完成（`.planning/quick/260914-wxe-revert-wood/SUMMARY.md`）；恢复低噪中性书架，删除木质桌面/承托板和书本页芯、底板与额外投影，桌面书本外框与封面统一为 100×150pt，保留固定几何、同级操作与 zoom transition；391 包测试全绿，Xcode 真机视觉验收待用户。
- 2026-09-14：Reader 返回书架封面闪烁修复完成（`.planning/quick/260914-x0a-reader/SUMMARY.md`）；根因是封面外部阴影不属于 matched transition source frame，源视图与 Reader 占位改为共享 100×150pt 无阴影几何并显式裁切 zoom snapshot；391 包测试全绿，Xcode 真机返回动画验收待用户。
- 2026-09-14：书架 zoom transition 阴影一致性修复完成（`.planning/quick/260914-x2m-zoom-transition/SUMMARY.md`）；恢复封面层次，将封面尺寸、圆角与阴影参数集中管理，并同步写入当前封面/书脊/封面模式的 matched transition configuration；391 包测试全绿，Xcode 真机开合动画验收待用户。
- 2026-09-14：想法页编辑式 HTML 原型完成（`.planning/quick/260914-x71-html/SUMMARY.md`）；新增 `docs/prototypes/thoughts-editorial.html`，去掉重复卡片/数量/箭头，改为月份分组与细分隔线的编辑式记录流，搜索默认收起，支持时间/书籍分组和明暗预览；HTML/JS 静态检查通过，最终视觉审阅待用户。
- 2026-09-14：想法页搜索入口调整完成（`.planning/quick/260914-xa0-ui/SUMMARY.md`）；移除标题下方常驻搜索框，改用右上角系统工具栏搜索按钮，点击后展开，其他卡片/分组/详情保持不变；391 包测试全绿，Xcode 真机位置验收待用户。
- 2026-09-14：想法页显式搜索按钮完成（`.planning/quick/260914-xbg-thoughts-search-button/SUMMARY.md`）；右上角固定加入 magnifyingglass 按钮，与更多菜单并列，点击后展开 searchable 抽屉，卡片/分组/详情不变；391 包测试全绿，Xcode 真机按钮位置验收待用户。
- 2026-09-15：想法页自定义搜索抽屉完成（`.planning/quick/260915-00w-thoughts-search-drawer/SUMMARY.md`）；移除系统 searchable 和常驻搜索条，右上角按钮触发从右侧展开的玻璃胶囊搜索框，关闭清空搜索；391 包测试全绿，Xcode 真机展开效果验收待用户。
- 2026-09-15：想法页搜索改为系统 toolbar morphing（`.planning/quick/260915-037-toolbar-morphing/SUMMARY.md`）；删除内容区 safeAreaInset 搜索抽屉，使用 searchable(placement:.toolbar) 让搜索按钮向左展开并保留右侧更多按钮；391 包测试全绿，Xcode 真机展开方向验收待用户。
- 2026-09-15：想法页自定义 toolbar 伸缩搜索完成（`.planning/quick/260915-04v-toolbar/SUMMARY.md`）；移除系统 searchable，搜索按钮与更多菜单置于同一 trailing group，搜索控件从 44pt 按钮向左增长为输入框，更多按钮位置不变；391 包测试全绿，Xcode 真机动效验收待用户。
- 2026-09-15：想法页搜索改造全部撤回（`.planning/quick/260915-05n-revert-thoughts-search/SUMMARY.md`）；`ThoughtsView` 与想法 Spec 已恢复到搜索实验前的 `2d1f1c4` 状态，系统常驻搜索行为恢复，台账保留；391 包测试全绿。
- 2026-12-13：UI 视觉重塑（极致瑞士极简 × 深海黛蓝）定调落地（`.planning/quick/261213-ui-redesign-swiss-indigo/261213-SUMMARY.md`）；已 fast-forward 合并 `design/bookshelf-perspective`（`fb9e273`），更新 `ElsepagePalette` 与 Design Tokens（浅色暖灰 `#F6F5F2` + 黛蓝 `#234B5A`，深色纯原生单色），重构书架焦点瑞士信息卡/精密刻度尺与读后反思划线激发/结构化回应模块；`swift test` 445 项全绿（29 XCTest + 416 Swift Testing），Xcode/真机视觉与手势验收待用户。
- 2026-12-13：书架去卡片极简重构与 3D 书本真实材质/光学阴影升级（`.planning/quick/261213-shelf-minimal-realism/261213-SUMMARY.md`）；移除焦点大卡片与网格顶部重复当前书横条，改为无框瑞士排版 + 全量 3 列书库；新增缓存式 `64×64` 纸布微颗粒、精装压槽、暖米页芯、圆脊光影及三层暖褐灰接地阴影与羽化书间 AO；`swift test` 445 项全绿，iPhone 17 Pro (iOS 26.5) 模拟器构建安装并完成明/暗双模式视觉验收。
- 2026-12-13：书架画廊化重构与 3D 书轮 120Hz 性能优化（`.planning/quick/261213-gallery-shelf-120fps/261213-SUMMARY.md`）；预烘焙软阴影/羽化 AO 与标准 Alpha 纸纹消除每帧离屏 `.blur`/`.overlay`/`.mask`，封面锁宽改 GPU `.scaleEffect` 并增远端书脊 LOD；放大焦点封面至 210pt、新增 4 套出版物几何版画封面、焦点区减至轻字重书名 + 极简箭头、3 列网格升级纯封面画廊；`swift test` 445 项全绿，iPhone 17 Pro 模拟器明/暗双模式验收通过。
- 2026-12-14：「想法」与「我的」两页瑞士极简 × Liquid Glass 重构完成（`.planning/quick/261214-thoughts-mymind-ui-redesign/261214-SUMMARY.md`）；沉淀共享悬浮 Liquid Glass 顶角控件，`ThoughtsView` 改为书籍封面锚定编辑流 + 悬浮搜索/分组，`MyMindView` 改为三等分瑞士细线分区切换 + 三分区差异化卡片（圆点置信度/竖线问题卡/2 列成就画廊）及详情页统一；`swift test` 445 项全绿，iPhone 17 Pro 模拟器明/暗双模式视觉验收通过。
- 2026-12-14：将「清除全部记忆」从「我的」页彻底移除并深藏至设置二级子页（`.planning/quick/261214-hide-clear-memories-in-settings/261214-SUMMARY.md`）；归入 `设置 → 数据与导出 → 高级数据清理`（与删书、全量重置同置），配两段式确认与最终弹窗；`swift test` 445 项全绿，模拟器验收通过。
- 2026-12-14：全 App UI/UX 冒烟测评与 P0/P1/P2 三批整改闭环（`docs/design/08-uiux-smoke-audit-todo.md`、`.planning/quick/261214-uiux-audit-remediation/261214-SUMMARY.md`）；完成书架底部避让/阅读器占位封面对齐/深色去蓝/VoiceOver 修复/底栏居中对称/看法语义去重/阅读器与问AI及引导设置全面暖纸瑞士化/版画封面纹理缓存与死代码清理；`swift test` 445 项全绿，iPhone 17 Pro 模拟器三页复验通过。
- 2026-12-14：中日东亚移动端防视觉疲劳排版重塑（`docs/design/09-cjk-typography-standard.md`、`.planning/quick/261214-cjk-typography-refinement/261214-SUMMARY.md`）；按 W3C CLREQ、Apple HIG CJK、日本 Digital Agency/SmartHR 基准柔化松烟墨/抗光晕单色灰度，消除全站 14 处 iOS 假衬线混搭统一纯净苹方+SF Pro，多行中文全降 `.regular` + 1.6x 行高 + 零字距 + 18pt 卡边距，推行 `2026 · 12`/`12.14` 瑞士数字日期与单层「看法」卡；`swift test` 445 项全绿，模拟器明暗双色视觉复验通过。
- 2026-12-15：书架 3D 滚轮路线 A 质感与 120Hz 渲染落地（`.planning/quick/261215-shelf-route-a-textures-soft-shadows/261215-SUMMARY.md`）；移除 `isFarEdge` 84° 硬切分支，引入 `ShelfCoverTextureCache` 预烘焙单张封面纹理消除滚入文字突变；以双层 360° 羽化阴影贴图替换矢量梯形与硬边接触线实现 0 Canvas 每帧渲染；全仓统一跨启动稳定的封面 `seed`；`swift test` 445 项全绿，已原地无损覆盖安装至 iPhone 17 真机（Build 9）。
- 2026-12-15：完成多层仿真木书柜设计规范起草（`docs/design/10-library-bookcase-spec.md`、`.planning/quick/261215-library-bookcase-spec/261215-SUMMARY.md`）；确立多层有限宽轻木书柜（浅色白蜡木/深色纯单色炭木）、按真实厚度决定每层容量、书架位置持久化与纯手动跨层移至最右（满层轻震提示弹回原位、移除自动排序）、新导入落最底层最右及搜索定位均带滚动视野与箭头指示、抽出聚焦时原位留空槽+多层书柜光学景深虚化+跟手下拉合焦归位。
- 2026-12-15：多层仿真木书柜全量落地实现（`.planning/quick/261215-library-bookcase-implementation/261215-SUMMARY.md`）；新增 `BookcaseLayout` 物理排布引擎与 6 项单测、`BookcaseLayoutStore` 持久化、`ShelfWoodMaterials` 轻木/炭木双色纹理、`BookSpineView` 直立竖排中文书脊、`LibraryBookcaseView` 跨层拖拽/满层轻震拒放/搜索与新书箭头定位、`FocusedBookOverlay` 光学浅景深抽出与跟手下拉合焦归位及 `AppShell` 底栏淡出联动；退役旧 2.5D 滚轮与 3 列网格；`xcodegen` 同步工程并通过 `swift test` 全部 451 项测试（Xcode 构建与 iPhone 17 真机手测待用户验收）。
- 2026-12-15：RealityKit PBR 3D 温馨藏书阁 Step 1 最小可行性验证落地（`.planning/quick/261215-realitykit-pbr-bookcase-step1/261215-SUMMARY.md`）；新增 `BookcasePBRTextures`（原橡木/暖胡桃 Albedo+Normal+Roughness、烘焙书格 AO、纸布微法线、书房 IBL 环境光）、`BookSpine3DAssets`（真实 3D 圆弧书脊+飘口+内凹米白页芯+头布+6 套出版物装帧+重力垂落 3D 丝带书签+拉丝黄铜书挡）、`Bookcase3DSceneView`（non-AR `ARView` + 透明原生 `UIScrollView` 1:1 相机滚动同步 + 实时斜阳阴影 + 射线点击与 3D 空槽）并接入 `LibraryView`；`swift test` 451 项全绿，`generic/platform=iOS` Debug Build 11 零警告编译通过，待连接 iPhone 17 安装实机视觉验收。
- 2026-12-15：3D 藏书阁 Build 16 精修与书脊自定义落地；打包开源「霞鹜文楷 Lite」（`Resources/Fonts/LXGWWenKaiLite-Regular.ttf`，SIL OFL 1.1）并整合系统多字体（宋体/苹方/圆体），新增 `BookSpineAppearance` 模型与独立 JSON 持久化、30% 浅纸 + 70% 馆藏低饱和色板（苔藓绿/深海黛蓝/复古赭石/赤陶砖红/梅子酒红/烟灰炭褐 + 封面取色协调）、不删括号后缀的自适应竖排书名排版、木板 2mm 3D 倒角与内侧壁软影过渡，以及聚焦态/搜索长按呼出的实时「书脊外观」自定义面板（含一键恢复默认）；`swift test` 452 项全绿，已原地无损覆盖安装至 iPhone 17 真机（Build 16）。
- 2026-12-15：3D 藏书阁 Build 17–19 稳定性与 12 档馆藏色号系统落地；修复 CoreText 字体预取在 Swift 6 下的 `@MainActor` 后台断言崩溃（Build 17）、将 4 个大掠射角书格内壁切至 `UnlitMaterial(applyPostProcessToneMap: true)` 彻底根除 Fresnel 蒙灰（Build 18）；上线 12 档精校馆藏色号（2 浅纸 + 2 明彩 + 6 深彩 + 2 深炭，全组合 WCAG AAA ≥ 7.2:1 且仅极深 4 档允许高对比哑金）、`BookSpineColorClassifier` 彩色主体优先封面聚类归类器与 `bookcase-cover-colors.json` 首帧缓存、霞鹜文楷/宋体活字微压印补笔及自定义面板「随封面」色号提示；`swift test` 455 项全绿，已原地无损覆盖安装至 iPhone 17 真机（Build 19）。
- 2026-12-15：3D 藏书阁 Step 1 视觉与质感收官（Build 20，提交 `59091c4`）；修复 `UIImage.draw(in:)` 覆盖正片叠底亚麻纹 Bug 并补齐 `LibraryView → Bookcase3DSceneView` 全量 `@Observable` 快照刷新链路；`swift test` 455 项全绿，iPhone 17 真机实拍截图逐本核验通过并获用户验收，正式进入 Step 2 规划。
- 2026-12-15：3D 藏书阁 Step 2 实体交互闭环落地（Build 21）；新增 `BookcaseDragMath` 3D 跨层命中与边缘自动滚屏纯数学模块及单测；在 `Bookcase3DSceneView` 实现 0.28s 长按 3D 拾起（前移 48mm 悬空微倾 + 120Hz 指尖跟随）、目标层最右 3D 暖金幽灵落位虚影、满层首次轻震警告与「第 X 层放不下」磨砂胶囊提示、满层拖拽自动展开底部新空层、`CADisplayLink` 上下边缘平滑自动滚屏、松手 3D 滑入落定/弹回原位及高对比古铜暖象牙定位箭标呼吸动画；彻底移除旧 2D `LibraryBookcaseView` / `BookSpineView` 并精简 `ShelfWoodMaterials`；`swift test` 456 项全绿，已原地无损覆盖安装至 iPhone 17 真机（Build 21）。
- 2026-12-15：3D 藏书阁安全区对齐、按钮原地渐变与 120Hz 性能优化（Build 22–25，提交 `000b466` / `6f74b38` / `682ecdf` / `b3d372d`）；修复外层 `GeometryReader.ignoresSafeArea()` 归零安全区导致的搜索首卡重叠与 `···` 钮撞状态栏，将右上角「设置」与「三个点」合入同一 `44×44` 玻璃槽原地交叉渐变；接入 `instrumentationVersion=9` 120Hz `CADisplayLink` 帧率爆发探针实测定位 60Hz 锁帧与 GPU 变半径模糊互搏，落地 `CADisableMinimumFrameDurationOnPhone=true`、预热固定半径 `PersistentFocusBlurBackdrop`、预烘焙 `coverFloatShadow` 悬浮影及 `hasLoaded` 冷启动空态防闪现与暖纸高对比度；`swift test` 456 项 + `test_debug_loop.py` 26 项全绿，已原地无损覆盖安装至 iPhone 17（Build 25）。
- 2026-12-16：Private Study「私人书房」全应用重构 Phase 1–4 落地（`docs/design/11-private-study-redesign-spec.md`）；升级暖棉纸/松黛绿/夜读台灯色板与三分区微色标、预烘焙 256×256 纸纹与 `.studyPaperCanvas()`、霞鹜文楷 × 苹方双字体 Token；想法页改连续手账纸页、我的页改索引盒与 Ex Libris 藏书票画廊、读后反思改书桌信笺与左侧松黛绿页外批注、阅读器周边与矿物彩铅划线对齐、设置族与首次引导全量暖纸化；删除 `ElsepageDesignComponents` 死代码并收口旧 `ElsepageTheme` Token；`swift test` 427 项全绿，Xcode 构建与 iPhone 17 真机明暗视觉验收待用户。
