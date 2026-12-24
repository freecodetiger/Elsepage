# ReadLoop DEBUG 测试闭环 v1

## 状态与适用范围

截至 2026-09-12：**可用的最小业务闭环，已通过真机验证；完整框架尚未完成。** 本文是所有 Agent 使用、扩展和维护本框架的主文档。

| 能力 | 状态与验证界限 |
|---|---|
| DEBUG 自启动、无令牌 USB 连接 | 已在真机验证；脚本按调用恢复转发，非持续设备管理守护进程 |
| Reflection 保存与空白拒绝、请求幂等 | 已通过真实 Model + 内存 GRDB 的设备场景 |
| 性能数据直读 | 已用于多轮键盘/选区排查；原始手势仍由用户执行 |
| Agent、Journal、Memory/Brain 业务场景 | 未接入；现有单测不等于设备场景覆盖 |
| 数据库磁盘重启恢复 | 未覆盖；内存数据库重读不能证明磁盘耐久性 |
| 全链路因果观测 | 部分：动作关联和结果快照已有，缺通用事务、Provider、后台任务事件 |
| UI 像素采集 | `GET /screenshot` 可随时拍下 App 自身窗口；拍的是当前画面，不能自己切页面 |
| 语音文件重转写（已退役） | 2026-10-09 实验已结案（PRD §21.14 / §21.15），2026-12-23 移除 `GET /audio`、`POST /transcribe` 及 `debug_loop.py transcribe` |
| 3D 取书与归架 | 包测试检查轨迹、右脊、极限倾斜、中断归位、书签出带位置、连续性与重力回正。HTTP 不驱动 RealityKit 手势，设备检查见下方取书场景。 |
| UI 手势、真实帧率 | 未自动化，需真机手测/专用工具 |
| 书架的横滑与纵向滚动 | XCUITest 检查横滑选书、点击进入阅读、两个区段随短拖同距移动、反向返回和跳转按钮，待设备运行。真机检查停在中间时书架和网格按顺序相邻、从网格接着滚回书架、短快滑的系统惯性、减弱动态效果下的跳转，以及网格长按拖动。可用 `screenshot` 检查中间位置和左右书底接触影，滚动帧率需设备性能测量 |
| 自动构建、安装、CI、多设备管理、MCP | 未实现；构建安装仍按项目分工由用户完成 |

完成标准按场景计算：真实动作入口、独立环境、状态与数据库/依赖断言、明确异步终态、失败证据、设备验证缺一不可。当前不能标为“全项目 E2E 完整覆盖”。

## Agent 使用与维护流程

1. **开始业务开发/修复前**：检查 `/status` 能力与本文范围，确定受影响流程是否已有场景。当前运行命令为 `python3 Scripts/debug_loop.py status`；设备不可用时继续可执行的代码与单测工作，并标注设备验收待完成。
2. **修改已覆盖的 Reflection 链路**：运行 `swift test`；用户装好新版后执行 `python3 Scripts/debug_loop.py save`。记录运行时版本、runID、命令、结果及证据位置；`build` 当前通常为 `1`，不是源码提交标识，必须另行核对安装版本。
3. **新增业务流程**：评估并在同一变更中补动作注册、状态投影、独立 fixture、场景和失败断言。场景调用 UI 使用的真实 Model/Service；只有 fixture 准备可以直接创建初始数据。暂不能接入时，在本表/执行计划记录具体缺口和替代验证。
4. **修改服务、协议或脚本**：同时更新本接口契约和对应测试；不兼容协议变更升级 `protocolVersion` 并同步客户端，新增性能观测升级 `instrumentationVersion`。Mac 脚本测试命令为 `python3 -m unittest discover -s Scripts -p test_debug_loop.py`。HTTP 解析/生命周期的修改仍须专项验证，现有五个 Python 测试不覆盖设备端网络实现。
5. **完成验收**：断言同时检查页面模型与数据库/依赖结果；事件用 runID/actionID 关联，读取时检查截断。失败用例应能先 FAIL 后 PASS，避免以 HTTP 200/202 或单一 UI 状态替代业务成功。异步副作用各自等待终态，尤其 Brain 投影独立于 Agent 回复完成。
6. **更新交接**：同一变更同步本文能力表、场景说明、验证记录和 GSD 计划。`/tmp` 是临时目录，需要跨 Agent/机器保留的证据，去除个人数据与凭据后写入仓库或交付持久路径。区分包测试、执行器测试、设备业务场景和手测结果。

交互性能问题先用 `perf` 获取实际运行数据；HTTP 时间线不能提供调用栈，必要时分析用户录制的 Instruments trace。分别记录安装后首次、普通冷启动和重复操作，避免混用基线。

## 实现导航

| 文件 | 职责 |
|---|---|
| `App/AppModel.swift` | DEBUG 自动启动入口 |
| `App/Performance/DebugHTTPServer.swift` | 通用 loopback HTTP 传输、限制与生命周期 |
| `App/Performance/DebugLoop.swift` | 业务动作注册、会话隔离、快照、事件和窗口截图 |
| `Sources/Persistence/ReflectionTestEnvironment.swift` | 真实 GRDB 隔离环境 |
| `App/Reflection/SessionReflectionSheet.swift` | 场景调用的真实 Reflection Model |
| `Scripts/debug_loop.py` | Mac 连接、场景执行、断言和证据输出 |
| `Scripts/test_debug_loop.py` | 执行器裁决与连接管理测试 |
| `Tests/ReadLoopCoreTests/ReflectionTestEnvironmentTests.swift` | fixture、数据库与保存服务验证 |
| `App/Performance/Perf.swift` | 交互性能采集；诊断页与 HTTP 共用 |

## 已实现

- DEBUG App 启动自动开启 HTTP 服务，只监听设备 loopback `127.0.0.1:18765`；按用户要求无令牌认证。诊断页仍可手动停止/启动。
- Mac 脚本读取实际运行 App 的性能报告、构建/协议版本；执行 Reflection 保存场景并输出 JSON / JSONL 证据。
- 业务测试装配 `ReflectionTestEnvironment`：独立内存 GRDB、固定书籍与阅读会话，实例化产品使用的 `SessionReflectionModel`，调用其 `submit()`。不会连接用户数据库、书籍文件、Keychain 或真实 Provider。
- 验证模型 saved、数据库原文与 ID、讨论计数、相同动作 ID 重试不重复写入、空白输入拒绝。每个新场景重建隔离环境。

- `GET /screenshot` 用 `UIGraphicsImageRenderer` + `drawHierarchy` 渲染 App 自己的 key window，返回 base64 PNG。它只能**采集**当前画面，不能驱动界面：要拍某个状态，仍需用户先把 App 操作到那个状态。旧版本构建没有此路由，脚本会收到 404。

这不是点击/键盘/长按自动化。`GET /perf` 读取现有手测数据；`GET /events` 是业务动作事件，不是性能事件的增量接口。Agent/Journal/Brain 场景、正式 UI 当前模型的远程操作、自动构建安装不属于 v1。

## 自动连接

1. USB 连接并信任 iPhone，通过 Xcode Run 安装并启动最新 DEBUG App，保持前台。
2. 在仓库根目录运行：

```sh
python3 Scripts/debug_loop.py status
python3 Scripts/debug_loop.py perf
python3 Scripts/debug_loop.py perf-reset
python3 Scripts/debug_loop.py events --after 0
python3 Scripts/debug_loop.py save
python3 Scripts/debug_loop.py screenshot --scale 2
```

不需要开启开关或复制令牌。脚本发现本地端口未监听时，使用已安装的 `idevice_id` 和 `iproxy` 启动 USB 转发；转发后台保留供后续命令复用。多设备首次建转发可用 `--udid` 指定设备。已有转发会复用，要切换设备需先停止原转发进程。

Mac 工具已安装；其他机器首次使用运行 `brew install libimobiledevice`。脚本默认等待启动最多约 15 秒（单次网络请求另有 12 秒超时），可用 `--wait` 调整重试窗口。不自动重发业务动作。旧令牌构建返回 401 时，会明确提示安装新版本。

Xcode 覆盖安装并启动后服务自动恢复；仅安装而未启动、App 被终止或后台挂起时不能提供服务。脚本按调用恢复转发，不安装常驻监控或开机服务。结果默认写入 `/tmp/readloop-debug-runs/<UUID>/`。

无认证服务只能通过设备 loopback/USB 访问；能访问 Mac 转发端口的本地进程可读取性能报告和触发隔离环境测试。不得改为 LAN 监听。Release 不装配此服务。

## 接口契约

| 方法/路径 | 行为 |
|---|---|
| GET /status | protocolVersion、instrumentationVersion、build、runID、busy、listenerState、listenerRestarts、能力列表 |
| GET /perf | 当前 App 的性能报告文本 |
| POST /perf/reset | 清空内存性能采样与事件 |
| GET /screenshot?scale=1\|2\|3 | App 自身窗口的 PNG（base64，`scale` 默认 2，sRGB 8-bit）。拍的是 App 窗口，不含状态栏等系统合成层；scale 超出 1–3 返回 400 |
| POST /session `{}` | 重建独立测试环境；操作执行期间返回 409 |
| GET /snapshot | 测试模型与数据库真值；执行中/读取期间状态变化返回 409 |
| POST /actions | `{id: UUID, name: "reflection.submit", text: string}`；202 表示接收，不表示业务完成 |
| GET /actions/{id} | running / completed / rejected；相同 ID 不重复执行，不同内容重用 ID 返回 409 |
| GET /events?after=N | 带 runID、actionID、递增 seq 的事件；检查 firstSequence 判断有无截断 |

新 session 清空动作及事件，runID 改变；事件最多保留 1000 条，动作最多 100 个。HTTP 最大正文 64KB，连接最多 8 个，单连接读取超时 10 秒（完整请求收到后取消读取超时，避免误杀截图等慢请求）。一请求一连接，不支持 chunked。操作与模型修改在 MainActor，业务异步数据库保持原实现。`NWListener` 开启端口复用，非手动停止时在返回前台或活跃态后自动仅重建传输层（保留 `Perf` 与测试会话/事件）。

`reflection.save.returned` 表示真实模型保存方法成功返回，不能单独冒充数据库事务探针；脚本额外从 GRDB 重读证明数据持久化。内存数据库能验证事务与重读，不能证明 App 重启后磁盘恢复。

## 验证证据与边界

- `swift test`：349 Swift Testing + 26 XCTest 通过。新测试验证真实 GRDB 保存、来源证据、幂等重试、环境隔离和空白拒绝。
- `python3 -m unittest discover -s Scripts -p test_debug_loop.py`：9 个执行器/连接管理测试通过，包含“页面成功但数据库文本错误”必须 FAIL、“HTTP 200 但载荷不是真 PNG”必须 FAIL、`perf-reset` / `events` CLI 路由验证，以及 `wait_ready` 透出 `iproxy` stderr 错误诊断。
- `xcodegen generate` 已完成；它只生成工程，不是构建。
- 2026-09-12：用户构建安装后，已在 iPhone 上运行 `save` 并 PASS；无令牌自启动版本也通过，protocolVersion=1、instrumentationVersion=5。保存、重试与空白拒绝的原始结果见 [设备验收证据](testing/debug-loop/2026-09-12-device-save.json)。后续 instrumentationVersion=6 已连接并读取性能数据；版本 7 增加文本缓存统计；版本 8 通过 `/perf` 暴露 annotation 点击坐标、hit rect 和冲突命中事件；版本 9 新增 3D 书架点击聚焦/归架的 120Hz `CADisplayLink` 帧率爆发探针（`avgFPS / minFPS / firstGap / p50 / p95 / max / miss120 / miss60 / blurUpdates / syncs`）及分阶段主线程耗时桶（`shelfTapRaycast / shelfFocusCoverBake / shelfFocusBlurSetup / shelfFocusBlurUpdate / shelfFocusSync`）。当前版本 10 增加三个 Tab 的切换探针：每次点底部 Tab 记录 `tab.tap` / `tab.switch from=… to=…`，并在 0.65s 窗口内启动 `fps.burst.done tab.<tab>` 帧率报告（含 `firstGap / p95 / max / miss120 / miss60 / syncs`）；同时记录 `tab.appear/disappear <tab>`、`*.reload.begin/end/skip`、`bookcase.makeUIView/dismantle/attach/teardown/rebuild/host.attachWindow/host.detachWindow` 事件，以及三个 Tab 的 reload 耗时桶；新增 `POST /perf/reset` 清空采样与事件后再复测。这些数据不自动构成未来代码改动的回归通过。
- 2026-11-16：新增 DEBUG 启动参数 `-seed-library`：通过真实导入管线把 `Resources/DebugBooks/` 里的 5 本样例 EPUB 加进书架（已有 ≥3 本时跳过），用于多书场景与拖拽换位回归。另一个参数 `-fake-provider [slow|failure]` 注入确定性 AI 客户端，见下条。
- 2026-11-16：新增 `Tests/ReadLoopUITests`（XCUITest，独立于本 HTTP 框架）：5 条无障碍审计（`hitRegion` / `sufficientElementDescription` 阻断，`contrast` / `textClipped` / `dynamicType` 只报告）+ 2 条性能基线（冷启动 1.508 s、点书→chrome 2.242 s，各 3 次）+ 3 条 AI 链路用例（流式/停止、失败/重试、引用）。AI 用例通过 DEBUG 启动参数 `-fake-provider [slow|failure]` 注入确定性 `ModelClientFactory`（`App/Debug/FakeModelProvider.swift`），不写 Key、不出网；它验证的是 App 侧链路，不证明真实 Provider 的网络/鉴权行为。它不替代真机 VoiceOver 走查，也不驱动本框架的场景。`DesignSystemTests` 快照已迁移到 `swift-snapshot-testing` 1.19.7；`swift test` 411 通过。iOS 模拟器下 `ReadLoopCoreTests` 有 14 条 Swift Testing 断言失败（同一批用例在 macOS `swift test` 通过），待单独排查。
- 2026-10-07：`/screenshot` 已在 iPhone 17 / iOS 26.6 真机验证。scale=2 输出 804×1748、8-bit RGB、约 363KB PNG，内容是 App 书架的真实画面。此改动**未升级** `protocolVersion`（新增路由向后兼容）也未升级 `instrumentationVersion`（不是性能观测）；旧构建请求该路由返回 404。截图含用户真实书库，属个人数据，按第 6 条只留本机路径不进仓库。

### 2026-12-18 连续织带

DEBUG status 返回观测版本 10。swift test 通过 431 项 Swift Testing 和 30 项 XCTest。连续织带测试替换旧版两项分段测试，覆盖进度 0%、49%、100%、带身响应和回正。设备待验：层板交界连续、顶部从纸页翻出，横向转书时检查带身及尾端摆动、接触与穿插。HTTP 无手势能力。

### 2026-12-18 垂带与封面信息

DEBUG status 返回观测版本 10。swift test 通过 432 项 Swift Testing 和 30 项 XCTest。检查 30/60/120 Hz 横向移动后的惯性方向、静止回正和减弱动态效果。待设备检查抽离层板后垂带伸直、倾斜书时尾端下垂、归架折回与接缝。横竖屏和大字号下检查书名、作者、进度、阅读与待写反思入口，检查背景轻点归架。

### 2026-12-18 固定书架与最近阅读书签

`python3 Scripts/debug_loop.py status` 返回协议 1、观测版本 10，无手势自动化。`swift test` 通过 431 项 Swift Testing 和 30 项 XCTest。新增测试在 121 个取书时点、三种横向倾角检查垂带局部横向投影大于 2.5 毫米，不覆盖遮挡、材质或真实像素。

待真机复测。分别点击边角和中央的书，观察取出、半途取消、归架时木框相对屏幕的位置和边缘裁切。对最近阅读的书检查封面静止及左右拨动时丝带是否连续、分叉是否清晰，归架后检查书脊文字。横屏及减弱动态效果各复测一次。

### 2026-12-17 书架取书、把玩与归架

本次只修改展示与交互，未增加数据库动作。现有 DEBUG 场景无法制造触摸、读取实体姿态或断言实际屏幕像素。旧横滑书架 UI 用例不覆盖此场景。

- `swift test` 通过 430 项 Swift Testing 和 30 项 XCTest。新增 `ShelfPickupMotionTests.swift` 检查九个起点、层板净空、右脊与封面法线、拖动极值及 30/60/120 Hz 下多时点中断。采样频率不代表设备帧率。
- `python3 Scripts/debug_loop.py status` 连接超时，`python3 Scripts/debug_loop.py perf` 连接重置。本轮没有真机基线、截图或手势验收结果。
- 用户安装并启动新 DEBUG 版后，在四角和中间各选厚薄书，含有书签、高清封面、缺图三种情况。确认先离开层板再转动，右脊可见、字向正确、封面锐利、周围书架虚化。检查左右拨动、短拖回弹、长拖归位、抽到一半点背景取消、换层与修改装帧、打开阅读后返回、有待写反思时保留焦点。归位后检查原槽、接触影、书签、滚动及长按拖排。横竖屏、深色和减弱动态效果各复测。
- 分安装首次、冷启动、连续取放三组，在操作后运行 `python3 Scripts/debug_loop.py perf`，记录 `shelf.focus.open`（1.05 秒）与 `shelf.focus.dismiss`（1 秒）的 firstGap、p95、max、miss60、miss120 和 syncs。旧版封面烘焙与 SwiftUI 模糊耗时桶已不代表新路径。可在停稳时用 `screenshot` 辅助检查，若无法捕获 Metal 内容，以用户设备录屏为准。

## 后续扩展

### 外部模拟器快检（不属于 v1 业务场景）

2026-11-14：T3 Device / agent-device 的实际打开、截图、控件树、书架搜索输入/关闭、App重启后读取已通过；首次运行器冷构建曾超过90秒请求等待。该外部工具不是本HTTP框架的UI自动化实现，也不替代正式Reflection/Brain/语音验收。详细证据与限制见 [设计研究运行验证恢复](design/00-runtime-verification.md#5-gsd-补装与设备交互恢复第二轮)。

已有设备工具返回的本线程绝对命令、并通过该命令 open App 后，可用 `python3 Scripts/device_snapshot.py --agent-device '<返回的绝对命令>' --debug` 做只读快检：snapshot默认15秒，daemon startup局部预算10秒，本地调用总等待30秒并预留约1秒清理；超时返回124、不自动重试、不停止共享daemon。脚本只保证本地调用退出，远端请求取消未验证。它不发现/接管设备、不构建/安装App、不注入数据，也不修改本框架的协议或观测版本。不同agent-device命令的timeout语义不同，不能将快检上限外推为所有手势的统一上限。

### 2026-12-23 HTTP 服务自愈与瘦身

- 定位到锁屏/切后台后 `NWListener` 失效不会自动恢复（`Connection refused`）。在 `DebugHTTPServer` 启用 `allowLocalEndpointReuse`、区分 `.ready/.waiting/.failed` 状态、补 `503` 文案，并在收到完整请求后取消 10s 读取超时。
- 在 `DebugLoop` 监听 `willEnterForegroundNotification` / `didBecomeActiveNotification` 自动仅重建传输层（保留 `Perf` 与隔离会话），并在 `/status` 暴露 `listenerState` 与 `listenerRestarts`。
- 移除已结案的 `GET /audio`、`POST /transcribe` 与 `debug_loop.py transcribe` 逻辑，请求体上限从 8MB 收回 64KB；同步移除 `Perf.swift` 中已废弃的 `shelfFocusCoverBake`、`shelfFocusBlurSetup`、`shelfFocusBlurUpdate` 与 `blurUpdateCount`。新增 `debug_loop.py perf-reset`、`events` 子命令，并记录/透出 `iproxy` stderr 方便区分“App 未监听”与 USB 转发故障。
- 本服务定位收敛为轻量真机观测（`/status`、`/perf`、`/perf/reset`、`/events`）、窗口截图（`/screenshot`）及最小 Reflection 保存冒烟；不再计划扩建 Agent/Journal/Brain/CI/MCP HTTP 框架（业务逻辑由 `swift test` 与 `-fake-provider` XCUITest 覆盖）。`Sources/SpeechCore/FileTranscriptionService.swift` 暂未删除。

2026-12-18 书脊一致性复核。swift test 通过 432 项 Swift Testing 和 30 项 XCTest，覆盖三种厚度、三种进度下垂带与标题净距和取书转角。待设备检查边角书、横屏、极限拨动时的书名可读性与归架对齐。

右脊开合场景：swift test 检查贴面高度，HTTP 无手势驱动。真机待核对右翻、进度厚度、首屏渐显和合书后手持状态。

### 2026-12-24 v0.5 阶段 1：退出零拦截、零抽屉语音聆听与 6 档刻度抽屉

- 协议与观测版本未变（`protocolVersion=1`、`instrumentationVersion=10`）。HTTP 框架不驱动麦克风、键盘与抽屉手势；未改 DB schema（多锚点复用既有 `reflectionEvidence` 的 `.bookLocator` 行）。
- `swift test` 通过 **440 项 Swift Testing（16 个套件）与 30 项 XCTest**（新增 `AmbientReflectionCoreTests.swift`：驻留去抖与 Top-4 合并封顶、划线锚点晋升、6 档抽屉及键盘态 `30%–40% → 10% → 0%` 比例与 SE 钳制、跨档迟滞判定、本地草稿隔离/清空、有序多锚点落库、`AudioLevelMeter` dB 映射与非对称平滑）。
- 已知缺口与待真机验收（用户通过 Xcode 构建安装后逐项核对）：
  1. **退出零拦截**：阅读器点 `×` 立即回书架（无模态表单、无放弃确认框），未保存草稿自动保存在本机，书架底部轻提示显示「继续《…》未完的想法」。
  2. **零抽屉语音聆听态**：底部栏点「说说」后顶部玻璃悬浮栏隐藏、无录音胶囊；食指滚动/翻页/补划线 100% 穿透；底缘/左下右下松黛绿微光随真实麦克风 RMS 起伏；底部仅保留取消/「说完这段」/切键盘、1 行左端渐隐字幕回声及 `2pt` 发丝进度线；沉默停顿 5–10 秒不被抢断；超过 1 分钟连续语音测试自动分段续接是否自然。
  3. **6 档机械刻度抽屉**：点「说完这段」立即升起抽屉先显示原话，AI 后台原地润色后淡入替换且右上角可一键切回「看原话」；上下拖动经过 `收起 / 35% / 55% / 75% / 90% / 100%` 时对比 `UISelectionFeedbackGenerator`「滴答」手感是否足够清脆（必要时再调为低强度 `.rigid`）；分页与滚动模式下拖动抽屉不闪页不重排。
  4. **键盘态多档与 Citation 联动**：点击输入框弹起键盘后上方仍保留 ~30%–40% 原文可滚，继续上拉可停在留 10%（`peek90`）和留 0%（`full100`）；点锚点 chip 或「页外」回应中的 Citation 自动收起抽屉露出原文；端上识别模型缺失时直接落入抽屉展示可行动提示、不阻塞文字输入。

### 2026-12-24 v0.5 阶段 2：「想法」大一统收口与极简去胶囊化视觉收敛

- 协议、观测版本与 DB schema 未变；历史存量 `NoteEntry` 数据完整保留并在书内「痕迹」列表兼容展示/编辑（标注「旧笔记」），不静默删除。
- 改动范围：划线菜单与选中工具栏统一将新建入口从「笔记」收敛为「想法」；「问 AI」原「存为笔记」升级为「收进想法」（真实写入 `Reflection` 并刷新书内痕迹与想法 Tab）；书内「标注」升级为统一「痕迹」列表（想法 + 高亮 + 旧笔记，发丝分割线平面排版，点击想法直接打开 6 档抽屉并跳回主锚点）；`ReaderReflectionOverlay` 移除多余小圆角胶囊、圆形底色与重阴影，收敛为中性纸墨 + 单一 `accent` 强调色与 `4 / 8 / 12 / 16pt` 栅格。
- 待真机核对：选句点「想法」直入零抽屉语音；高亮菜单点「想法」（无旧笔记进语音，有旧笔记打开旧笔记）；「问 AI」点「收进想法」后在书内「痕迹」与底部「想法」Tab 均可见；统一视觉下无多余胶囊/色彩过载，间距齐整。
- 2026-12-24 真机验收与收口迭代（`张鹏程的iPhone` / `iPhone 17` / `iOS 27.0`）：用户确认通过以下终态体验：
  - 抽屉无键盘时纸面背景直抵屏幕物理底边与圆角切口，无透字；下拉超过阈值（或收起条轻划 / 点 `×`）1:1 滑出屏幕关闭，空草稿清理、非空草稿静默保存。
  - 聆听态底部改为 100% 实色纸面底座 + `44pt` 上缘羽化 + 4 条互相缠绕的 `Canvas` 丝线波纹（`AnimatableVoiceWave`，松黛绿 + 淡墨色），并补齐 `.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)` 贴底锚定。
  - 聆听条与抽屉精简为纯图标极简排版（聆听态：`× / 波纹 / ⌨`；抽屉底栏：`trash` + `↗ 42%` + `mic` + `arrow.up`），移除多余小号中文、字数与二级菜单；同步修复 `beginVoiceTake` / 自动续接中 `voiceTextBeforeTake` 在切换原话前读取导致误拼 AI 优化版前缀的 bug。
  - 补修「问 AI → 收进想法」来源分离（新增 `HelpThoughtSubmissionService`）：根 `Reflection.originalText` 仅存选中原文与用户提问，AI 回答按 `source: .agentGenerated` 写入 `reflectionMessages`（单测验证 `ReaderAgent.respond(to:)` 直接短路复用既有回复、不重复调模型、不误投 `Brain` 记忆）；`swift test` 终态通过 **441 项 Swift Testing（16 个套件）与 30 项 XCTest**。

底部丝带替代贴面书签。swift test 检查出带页、层板边缘和悬垂连续性。真机待检查摆动、开合与归架。

归架与正文渐显：perf 连接超时，待真机核对 shelf.focus.dismiss 慢帧、不同主题首屏与返回。

手持书：DEBUG 记录取书与归架超过 25 ms 的显示回调间隔，不代表 GPU 呈现帧率。真机待测双轴、边角、进度区和归架接回。

开合纸色：真机待核对浅色、深色、暖色及阅读中切换主题后退出。检查封面前后亮度和纸色是否反复变化。

书架上下延展：真机待验证首末层快速回弹、拖书临时层及横竖屏，确认没有露出柜体外沿。

### 2026-12-23 阅读期暂停后台 3D 书架

修复 `caa64f4` 引入的 `.overlay` 阅读器遮挡期间后台 3D 书架继续空转的问题：阅读器打开期间（`readerSelection != nil`）分离 `ARView`（记录 `bookcase.arview.pause` / `bookcase.arview.detachSuperview`）、停用 `pickupLink` 与 `CMMotionManager`、关闭 `PickupDepthFocus` 后处理，并缓存 `paper` / `turnedPaper` / `pickupDetails` / `frontBoard` 实体引用以减少开合动画期间的树查找。未升级 `protocolVersion` 或 `instrumentationVersion`。

待真机复测：从 3D 书架正常点开书籍（含最近阅读带丝带书籍）并快速上下/左右滚动，对比从搜索或其它 Tab 打开是否一致流畅；点击关闭确认合书动画、书脊归位、景深模糊和丝带恢复正常；阅读中旋转屏幕或切换深浅/纸色后返回书架确认对齐正常。

### 2026-12-23 书架回弹去二次阻尼与 120Hz 锁相

- 移除 `syncCameraToScrollOffset()` 中叠在 `UIScrollView` 原生橡皮筋之外的二次压缩公式，恢复 1:1 透传 `contentOffset.y`。
- 通过临时 `SceneEvents.Update` + `scrollViewDidScroll` 探针在 iPhone 17 / iOS 27.0 抓到高速回弹期 `10.1ms / 23.2ms`（`3:1` 衰减锯齿，`maxOffPres=27.33pt`）；锁 60Hz `CADisplayLink` 未能消除，而改用滚动/回弹期短命 `120Hz` `CADisplayLink`（静止 3 帧或结束滚动即销毁，暂停/退出即停）后，两次实测均稳在 `p50=16.7ms / p95=17.0~17.1ms`、`maxOffPres=9.67~11.00pt`，位移单调递减；探针已移除。
