---
phase: quick-261217-jep
plan: "01"
type: execute
wave: 1
depends_on: []
files_modified: [App/Library/BookSpine3DAssets.swift, App/Library/LibraryModel.swift, App/Library/LibraryShelfBook.swift, App/Library/LibraryView.swift, App/Library/FocusedBookOverlay.swift, App/Library/Bookcase3DSceneView.swift, Sources/LibraryCore/ShelfPickupMotion.swift, Tests/ReadLoopCoreTests/ShelfPickupMotionTests.swift, docs/DEBUG-LOOP.md]
autonomous: true
requirements: [LIB-01]
must_haves:
  truths: [取放全程同一实体, 右脊正字, 高清封面, 原位归架]
  artifacts: [Bookcase3DSceneView.swift, FocusedBookOverlay.swift, BookSpine3DAssets.swift]
  key_links: [SwiftUI 手势驱动 RealityKit 实体, EPUB 封面贴入封板]
---
<objective>实现用户确认的实体取书体验，保留 LIB-01 阅读信息与现有阅读入口。</objective>
<context>@AGENTS.md @docs/DEBUG-LOOP.md @ReadLoop_PRD.md。临时任务以对话方案为准，无独立阶段研究或决策。三项并行，按书籍 ID 共享封面、焦点目标矩形、拖动量及归位完成信号。</context>
<tasks>
<task type="auto">
<name>近景模型和封面</name>
<files>App/Library/BookSpine3DAssets.swift, App/Library/LibraryModel.swift, App/Library/LibraryShelfBook.swift</files>
<action>保留自定义书脊，完善装订槽、纸张、封板、书签和材质。按需异步读取高清 EPUB 封面，限制缓存，生成缺图封面，贴到右脊对应的正面。</action>
<verify><automated>git diff --check</automated></verify>
<done>封面方向正确，低清和无图均可展示，过期结果不会串书。</done>
</task>
<task type="auto">
<name>交互与阅读入口</name>
<files>App/Library/LibraryView.swift, App/Library/FocusedBookOverlay.swift</files>
<action>移除二维替身，提供透明命中区、元数据、阅读及定制入口。支持把玩回弹、下拉取消或归位、轻触背景、中断和辅助功能。</action>
<verify><automated>git diff --check</automated></verify>
<done>焦点交互隔离书架拖排，归架完成释放状态。</done>
</task>
<task type="auto" tdd="true">
<name>可逆三维轨迹与验证</name>
<files>App/Library/Bookcase3DSceneView.swift, Sources/LibraryCore/ShelfPickupMotion.swift, Tests/ReadLoopCoreTests/ShelfPickupMotionTests.swift, docs/DEBUG-LOOP.md</files>
<behavior>验证端点、抽离后转动、右脊方向、边界书位和反向连续性。</behavior>
<action>按相机和书尺寸计算握持点弧线及多轴旋转，约 0.9 秒。同步接触影、灯光、背景失焦、书签、微视差与触感，尊重减少动态效果。记录设备覆盖缺口。</action>
<verify><automated>swift test</automated></verify>
<done>原实体可逆归位，全部包测试通过，设备验收单独记录。</done>
</task>
</tasks>
<threat_model>本地 EPUB 图像可能耗尽内存，限制解码尺寸与缓存。封面和设备截图留在本机。</threat_model>
<verification>运行 python3 Scripts/debug_loop.py status 和 perf。用户负责构建与真机操作，检查四角、厚薄书、快速取消、清晰度和 60/120Hz 帧时。</verification>
<success_criteria>同一本书从书架到手中保持立体，能打开阅读、把玩及准确归位。</success_criteria>
<output>同目录 SUMMARY.md</output>
