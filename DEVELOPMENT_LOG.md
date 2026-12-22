# Dragonbone 长期开发日志

> 本文件用于跨模型、跨会话交接。接手时先读本文件，再对照 `git status`、当前代码和 Timeline；完成工作后在“最新进度”追加记录，不要覆盖历史，也不要把旧计划误当成已经实现。

## 最新进度 — 2026-12-22（build 34 基线；build 35 开发中）

### 当前工作区与基线

- 项目目录：`/root/workspace/dragonbone`。
- 当前分支：`main`；HEAD/`origin/main`：`8ac1a30`（`Add isolated sessions and refine model routes`）。
- Android Root 手动检查界面和固定只读 probe 已包含在 build 34 / HEAD；Root bridge 不接受 Dart 传入的命令或路径。只读审查未见任意 shell 通道；本地 Android JVM 测试因 SDK NDK license 未接受而无法启动，后续交由 CI 验证。Reviewer 指出的原生 bridge I/O 线程 join/字符串边界属于低风险待优化项。
- 当前本轮未提交源码仅涉及 `lib/home_panels.dart`、`lib/main.dart`、`test/home_panels_test.dart`、`test/model_selection_test.dart`、`test/widget_test.dart`；另有未跟踪 `DEVELOPMENT_LOG.md` 和 `.artifacts/`。
- `.artifacts/` 是未跟踪下载缓存，属本机产物，不要提交或随意清理。
- 当前最近已交付版本：`1.0.0-test.34.1`。APK 路径：`/sdcard/Download/DSH-Go/Dragonbone-1.0.0-test.34.1.apk`；build 34 本机包已核实包名/版本和固定签名，未安装，旧 APK 保留。build 35 仍待本轮提交推送后由 CI 生成。
- Android build 34 的 GitHub run `51069381225`，对应 HEAD `8ac1a30153fc2a6701834429f076592d485b1972`，状态 success。详情：https://github.com/waxf433/longu/actions/runs/51069381225。
- 固定分发证书 SHA-256：`613953e72be3caa5d247cd468dbc6ab3c216104b8b9fb7ca45de8a1b0a182762`。
- Android 包名：`com.longu.ll`。CI 还会验证包含 `INTERNET`、`MODIFY_AUDIO_SETTINGS`，并且**不能有** `RECORD_AUDIO`。
- Flutter SDK：`/root/workspace/.flutter-sdk-RMuRI7/flutter/bin/flutter`。

### 这轮目标与已实现进展

用户要求优化 Dragonbone：

1. 双侧抽屉动画不连贯，希望重写/整理旧代码，但外观和当前造型保持一致；同时改善全 App 流畅性，设备支持时最高运行到 120Hz。已把屏幕几何从布局副作用中抽成纯函数并扩展边界测试；宠物 UI 状态改为局部 ValueListenable 更新，避免常见宠物状态/计数更新触发整棵 HomeScreen（包括聊天）重建。保留 Flutter vsync spring，不凭 Widget test 宣称已实测 120Hz。
2. 右抽屉移除“新对话”；“我的模型”应成为**当前会话**的模型选择入口。历史会话切换模型后可以继续，不应清空或隔离丢失历史。HEAD 已实现会话隔离和快捷入口；本轮还补了“沿用上次/固定默认”两种新会话模型策略，固定默认只影响新会话，不改写旧会话绑定。
3. “对话详情”改成可折叠的会话列表；点击某个会话后，回到主聊天页并显示该会话。HEAD 已实现会话详情弹层/折叠摘要、会话跳转与独立新建；需继续审查运行中请求、保存失败及异步切换风险。
4. 在线模型页参照用户在 2026-12-22 提供的三张截图的视觉层级/卡片布局，但不照搬其中“官方”和“订阅”分区；继续使用 Dragonbone 自己的协议、渠道、密钥和模型配置，不加线上登录/订阅流程。已增加渠道/型号数量、默认模式切换，并将编辑页保存按钮固定在底部；其余四协议、读取/手动选择型号、连接检查、密钥单独存储流程保留。

### 已核查的代码事实

- 双侧抽屉仍使用 Flutter vsync 的 spring/Transform/RepaintBoundary；本轮将 inset/宽度/位移算式整理为 `PanelGeometry` 纯函数，继续使用原外观与物理手势，不强行重写为另一种动画。测试补充不对称安全区位移与 `disableAnimations` 即时收拢；尚未覆盖完整慢拖/快甩/旋转尺寸矩阵。仅凭 widget test 不能证明物理设备达到 120Hz，应记录 profile 模式 frame timing/DevTools build 与 raster 时间；120Hz 单帧预算约 8.33ms。
- Android build 34 已在 `MainActivity.onCreate` 对 Android 11+ 请求 `preferredRefreshRate=120f`；这是系统提示，设备无高刷/系统不采纳时会按实际显示模式运行，不能宣称任何设备恒定 120fps。桌宠自身已有 15–120Hz pacer。
- 首页宠物状态/计数/忙状态不再调用 `HomeScreen.setState`；由局部 `_petRevision` `ValueListenableBuilder` 更新宠物卡和通话头像，避免日常宠物变化让聊天与抽屉父层跟着 rebuild。模型改变仍由 HomeScreen setState（低频路径）。
- 抽屉测试在先前手势测试基础上增加纯几何与系统禁用动画用例。下一步可补 fling/取消/旋转测试，且需要真机 profile frame timing 来佐证帧率。
- 会话历史：HEAD 新增 `lib/chat_session_store.dart`，以 `chat.sessions.v2` 存放最多 50 个独立会话，包含 ID、标题、消息、模型渠道 ID/型号和更新时间；首次读取可迁移旧 `chat.history.v1`。`lib/main.dart` 已接入会话创建/切换/草稿暂存、模型绑定和会话详情展示。测试新增 `test/chat_session_store_test.dart`，并扩展 `test/chat_screen_test.dart`、`test/home_panels_test.dart` 等。注意检查 50 会话/2MiB 总量上限行为、迁移失败保留旧键、删除/清空语义和异步操作。
- 会话并发风险仍需重点复核：创建/切换会话时会停止当前生成并推进 epoch；需确认旧请求迟到的 chunk 或持久化不污染新会话，且失败时当前消息与草稿确实保留。`ChatSessionStore` 当前列有 create/save/select 和旧数据迁移；检查是否具备用户实际需要的会话删除/归档（当前快速检索只看到清空单会话流程，未确认有删除会话 API）。
- 模型：`ModelProfileStore` 管渠道；`ModelProfile` 含渠道 ID 与模型名，同名模型仍按渠道区分。HEAD 已将当前会话的 profileId/model 写进会话；发送时按该绑定解析渠道并按 profile ID 取安全存储 Key。需检查模型配置删除/改名后的失效提示，以及没绑定模型时迁移到当前默认模型的行为。
- 现有 Android 悬浮桌宠目标帧率已支持 15–120Hz，并按显示器 refresh rate 限制；见 `PetFramePacer.kt`、`FloatingPetService.kt`、`PetAppearanceStore.kt`。这不是 Flutter 主界面抽屉的刷新率保证。新增任何 Flutter 帧率配置前先确认 Flutter/Android 平台允许的窗口策略，不能声称超出设备刷新率或系统策略。
- build 35 的在线模型页调整在 `lib/main.dart`：统计渠道/型号数、新会话默认模式 segmented control、“固定默认”写入独立偏好、编辑页固定底部保存。没有加入官方目录/账号授权/订阅 UI；没有加入截图中的可选 request headers，因为当前模型协议/资料 schema 尚无安全、完整的数据流支持。

### 最近验证基线

在 `89d9f5b` 交付前，曾通过：

- `flutter analyze`（无问题）
- `flutter test --no-pub -r expanded`（174 项通过）
- `flutter build web`
- `git diff --check`
- GitHub Android CI run `50977309247`（成功；签名、包名、权限均验证）

build 34 之前的 `flutter analyze`、174 项测试、Web 构建与 CI 记录仍是历史基线。当前改动已通过 `flutter analyze`，全量 Flutter suite 200 项通过，`flutter build web` 成功，`git diff --check` 通过；定向 drawer/session/model tests 也通过。尝试本机 `android/./gradlew :app:testDebugUnitTest` 失败于 SDK 环境：NDK `28.2.13676358` license 未接受；未尝试在本机变更/接受 SDK license，需用 CI 结果验证 native tests。build 35 尚未生成。

### 本轮任务跟踪

- Goal：`goal-1e3cbe8c-54e3-4ba8-b75e-4b405dfa46b8`。
- Timeline tree：`tree-8d3ae123567c7769`（“抽屉与会话流畅优化”）。任务：`inspect`、`drawer`、`sessions`、`performance`、`verify`，另有 `handoff-log`。
- 抽屉只读审查已收到：动画主体仍为 vsync spring + Transform/RepaintBoundary；建议量测外围重建和布局开销，补边界手势/尺寸测试，不把现状误报成 120Hz 已实测。
- 会话只读审查后的实现已进入 build 34 / HEAD `8ac1a30`，日志已依据代码更新；会话迁移、会话模型绑定、详情展开和点击切换有实现及测试。
- `home_panels.dart` 当前快捷列表为“对话详情”和“我的模型：当前会话…”，未见快捷列表里的“新对话”；顶栏仍保留独立的新对话按钮，用于创建独立会话。
- Root 设置在 build 34 中已经是 tracked baseline；只读 review 结论见上文。当前抽屉/模型设置工作区改动尚未提交；日志自身也未提交。

## 接手后的推荐顺序

1. `git status --short --branch`，确认 `.artifacts/` 仍只是本机缓存；读本日志及 Timeline 当前状态。
2. 完成会话主路径的异步边界复核；用户未要求会话删除时不擅自扩展行为。
3. 继续抽屉 fling/取消/旋转尺寸测试；性能分析不以 pump 动画冒充真机 120Hz 记录。
4. 检查 current model settings UI 在窄屏/大字号下的可用性；四协议和安全密钥流程保持原状，禁止添加“官方/订阅”。
5. Root feature 已在 build 34；保留固定 native command，不要增加可从 Dart 注入的 shell/path。
6. 运行 `dart format`、`flutter analyze`、完整 Flutter suite、`flutter build web`、`git diff --check`；推动 CI Android variant 构建并核对签名/版本/权限后交付新 APK。不安装新包，不清理旧版和 `.artifacts/` 缓存。

## 后续日志格式

追加新条目时至少写清：日期、涉及 commit/branch、改动文件/行为、测试与构建结果、未解决风险、接手下一步。事实与计划分开，测试命令需保留真实通过/失败结果。
