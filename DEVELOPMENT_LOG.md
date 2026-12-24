# Dragonbone 长期开发日志

## 最新进度 — 2026-12-25（品牌、宠物视觉与扩展入口本地完成）

- 恢复旧版像素龙骨图标和启动资源：移除 Android 26+ 覆盖原图标的矢量派生，补齐启动画面和 Android 31+ 主题，首屏及空聊天重新显示龙骨品牌，默认桌宠仍为大肥鱼。
- 大肥鱼动作改为 10 类、209 帧（约 1.35MB），保留旧 203 帧来源像素与 CC BY-NC-SA 4.0 署名；静态和动作按统一视觉高度/落脚线归一，不插值假称高清。新增 6 帧侧身双手上攀，仅内置角色上攀启用；顶部、下落、导入包保持独立。
- 角色预览已支持点击、双击、喂食和限界拖动；内置角色播放真实动作帧，已安装自定义角色使用本地反馈，未确认 ZIP/单图试用不激活、不改变当前计数器或持久化。
- 原生接入灵动岛状态条/用量面板（仅真实字段、缺项未知、不估价、不写账本）、离线插件市场（10 条自撰摘要、白名单 HTTPS 跳转、不安装/不执行）、Magpie 渠道预填（确认后打开草稿、不自动保存/联网/读取凭据）。未打包 Cordis/Node 插件或 Go 网关。
- 用户追加“大肥鱼完整高清在线、全部安排到位”：本批未实现真正的在线高清素材服务或 3D 骨骼，当前源 GIF 与静态图分辨率不同，不能承诺放大后细节一致；需另行确定可授权高清/3D 素材与在线服务边界。
- 最终本地验证：`flutter analyze --no-pub` 无问题；完整 Flutter **385 项**通过；桌宠 JVM **170 项**通过；HarnessDestinations 3 项通过；Android SDK35 `aapt2` 测试 manifest 资源链接通过。首次全量 2 项失败已修复（旧聊天状态断言重复命中灵动岛状态条、市场搜索‘Magpie’同时命中卡片标题和项目 ID），复跑全通过。尚无本轮 APK、真机或 CI；下一步按用户授权提交推送并构建同签名 APK，不自动安装。

## 2026-12-24 — 灵动大肥鱼公开移植与 CI 测试包

- 按用户明确确认，将 `PC2005-cloud/dsh-pet` 固定提交 `41adc398ee51c7cd966e01f8d97a906c7a363199` 的无声 GIF 预览派生为 9 类、203 帧无损 RGBA WebP，共 2,958,013 字节。素材置于 `assets/pets/dafeiyu_motion/` 并随 Flutter assets 资源清单打包；动作接到内置原生宠物的呼吸、走路、摸摸、进食、玩耍、伸懒腰、拖拽、工作与庆祝流程。原三视图回退、用户导入角色和授权不变。未引入上游代码、WebM/音频或新权限。
- 随附上游与角色来源、CC BY-NC-SA 4.0 非商业/相同方式共享许可、逐动作源 GIF/哈希/抽帧信息与转换方法；更新 `README.md`、D-014 与用户可见许可入口，删除“仅本地”旧措辞。用户授权公开提交这些派生素材并推送 GitHub CI 测试构建。
- Flutter 定向测试 46 项通过；随后全量分析与 Flutter 测试 360 项通过；纯 JVM 桌宠 168 项及 SDK35 全量 Kotlin 直接类型检查通过。`git diff --check` 通过。本地隔离 APK 因 SDK35/36 许可与 build-tools 检测失败，未生成 APK；改用 `.github/workflows/android.yml` 既有同签名 CI，须等推送后实查 run 和 artifact。没有提交其他签名 APK、没有安装或改动用户手机。

## 2026-12-24 — 宠物小窝与桌宠任务演出

- 按用户要求优先桌宠。保留 `main` / `427925d` 上全部既有本机改动。宠物设置改为「宠物小窝」，提供原角色预览、悬浮开关与常用互动、快捷滚动分组；原导入、角色库、外观与学习逻辑保留。未导入上游插件代码、WebM 或音频，无安装、提交或推送。
- 指定 Flutter SDK：宠物设置与学习定向 42 项通过；格式、`flutter analyze --no-pub`、`flutter test --no-pub -r expanded`（358 项）及差异检查通过。首轮 5 项失败源于测试点击旧位置与导航命中，按新布局修正。深色预览由 Flutter 测试渲染，加载系统中文字库、原图和 Material 图标后检查；互动样本不是真机数据。
- 桌宠任务演出只改角色形变，保留真实状态光环、固定触摸区域和既有物理。运行时待自然停稳后专注，不为稳态持续绘帧；成功轻跳，失败轻缩，取消与未知只显示原光环。`bash android/app/src/test/run-pet-pack-tests.sh .artifacts/dragonbone-sprout-directional.zip` 最终 168 项通过；`K2JVMCompiler -jvm-target 17` 配合 Android 35、Flutter embedding、Lifecycle 与 Shizuku 类型检查全量原生 Kotlin 通过，首轮 SDK 路径错误已修正。仍待真机确认动画手感、触摸与悬浮窗生命周期。

## 2026-12-24 — 可撤销的本机项目书签

- 复核 `main` / `427925d`，保留已有 Git、桌宠、ACP 与 chroot 修改。固定 Git 检查以退出码 0 完成后，展开历史可按需「记住项目」；最多 8 个相对路径，重查仍预览并确认，移除不改项目及历史。书签独立存储，不复制输出或授权，不自动运行或外发。见 D-012。
- `flutter test --no-pub -r expanded test/project_check_bookmarks_test.dart test/task_activity_test.dart` 18 项通过；最终 `flutter analyze --no-pub` 无问题，`flutter test --no-pub -r expanded` 357 项通过，`flutter build web --no-pub` 和 `git diff --check` 通过。首轮测试发现两处书签加载/保存未到达，修正队列屏障；首轮静态检查两处花括号提示已修。未打 Android 新包、未运行真机、未提交或推送。

## 2026-12-24 — 本机任务与大肥鱼联动首版

- `main` / `427925d`，保留原有 chroot、ACP 与工作区缓存。完善固定 Git 项目检查与确认、缺 Git 提示、停止和历史复用；不运行原始插件程序、不自动安装。归档目录检查确认 Ubuntu Base 不含 Git；本机尚未实际运行手机 chroot 或执行 Git 工作流。
- 新增桌宠状态通道与只读悬浮光环、成功时有条件跳动，以及 opt-in 三项衰减动作偏好（可清除或关闭）。采用已有大肥鱼三视图并更新首页标识、任务入口图标和 Android 8.0+ 独立形状的自适应启动图标。不用上游另有授权的动画或标志，不读聊天、不训练模型或启用自主命令。
- `flutter analyze --no-pub` 无问题，定向命令覆盖任务入口、学习卡与反馈桥 16 项，`flutter test --no-pub -r expanded` 全量 351 项通过；`bash android/app/src/test/run-pet-pack-tests.sh .artifacts/dragonbone-sprout-directional.zip` 通过 162 项。`K2JVMCompiler -jvm-target 17` 用 Android 35、SDK 对应 Flutter embedding、Lifecycle 与 Shizuku 类库直接类型检查通过；SDK35 AAPT2 资源编译/链接、`git diff --check` 通过。未跑完整 Android 构建或真机、未提交推送安装。首轮 Dart 缺桥模拟、空返回警告与 Android 类型检查缺依赖已在批次记录留档。

## 2026-12-24 — 本机 Git 项目检查首版

- 保留 `427925d` 之后的 chroot 修复及 ACP 草稿。从「任务与工具记录」可输入项目相对路径，确认完整命令、目录及挂载说明后，通过同一 Linux 任务控制器检查 Git 状态、显示退出码/历史与停止入口。只接受含真实 `.git` 目录的普通仓库根，略过子模块；不自动构建、推送或发送结果。外部工具、Android Root 和真机均未调用。
- 指定 Flutter SDK 执行格式检查、`flutter analyze --no-pub`、`flutter test --no-pub -r expanded`（344 项）与 `flutter build web --no-pub`，均通过；`git diff --check` 通过。面板定向 9 项；首轮测试在 `Finder.single` 处编译失败，修正后复验。未打包、安装、提交或推送。工作区后续并行的桌宠反馈和图标草稿不是本次 Git 检查的完成凭据。

## 2026-12-24 — 产品方向与候选引擎调研

- `git rev-parse --short HEAD` 为 `427925d`。用 Runtime 版本查询及安装包解析核对 DSH 0.3.0-rc.2；读 ACP profile、stdio 协议与更新源码和 base 工具默认配置。证实 ACP 原生支持及其边界；建议先做桌宠和本机 Git 检查闭环，Harness 只作为可选后端，详见 D-010。
- 只更新开发交接；未启动或连接真实引擎，未执行 Root 或真机操作，未改变代码、运行配置或发布状态。

## 2026-12-24 — ACP v1 离线会话验证（本地）

- 依根目录规则和 `docs/dev/` 交接复核 Git 与源码：`main` 和本地 `origin/main` 引用均为 `427925d`，保留原有 chroot 修复及 `.artifacts/`。确认 `LinuxBridge.kt` 的单次命令启动后关闭 stdin，不能当作双向协议通道。
- 新增 `lib/acp_session.dart` 与 `test/acp_session_test.dart`：使用注入的内存通道验证 ACP v1 文本会话、权限拒绝、停止回执前的文本、断线和超时不重放、销毁及错误归类。未启动或认证引擎，不连接产品聊天、不开放工具。协议拒绝不能取代引擎隔离。记录 D-009 及传输层验证的下一步。
- 指定 Flutter SDK 的 `dart format --output=none --set-exit-if-changed` 通过；`flutter test --no-pub -r expanded test/acp_session_test.dart` 17 项通过；`flutter analyze --no-pub` 无问题；`flutter test --no-pub -r expanded` 341 项通过；`git diff --check` 通过。未运行 Android 构建或真机测试，未提交、推送或安装。

## 2026-12-23 21:41 — 修复 #54 后反馈的 chroot 启动错误（本地）

- `ChrootRules.kt` 不再绑定宿主字符设备至普通文件，改用独立临时 `/dev` 和四个固定字符设备。检查 mknod，保留项目绑定和降权，启动、退出和手动清理兼容旧版。`LinuxBridge.kt` 不再把准备失败描述为用户命令失败。更新 Flutter 支持检查、挂载与清理确认、说明与回归。
- `ChrootRulesTest` 新断言在旧版上 12 项中 5 项失败；改造后 12 项通过，再补工具缺失和命令失败不重放。缓存 `K2JVMCompiler -jvm-target 17` 搭配 Android 35 平台库编译规则、安装器，`JUnitCore` 运行 chroot、root、归档、硬链接和主机测试共 40 项通过，两处既有形参命名警告。`flutter analyze --no-pub` 无问题，定向 34 项及 `flutter test --no-pub -r expanded` 全量 324 项通过。
- 模拟使用 shell 函数，不代表真机允许 tmpfs、mknod 或实际降权。未执行用户手机 Root 操作，未提交本次修复、未构建新包；需另获推送授权后实测。

## 2026-12-23 19:37 — 用户授权推送构建

- `git push origin HEAD:refs/heads/main` 推送 `427925d`，`gh run watch` 确认 Android #54 首次构建成功。`gh run download`、`apksigner verify`、`aapt dump`、`unzip -t` 及归档哈希复核通过，`com.longu.ll` / `1.0.0-test.54.1` (54001)，APK SHA-256 `824f235d8f7b6169c6026a4bd79acba4215aeda0e334ee4f07e9d183ae0a893f`；下载目录副本复核一致。未自动安装。后续收到运行时挂载失败截图，构建成功不代表真机 chroot 成功。
- 核对 `git status -sb`、`git ls-remote origin refs/heads/main` 与最近 Android CI，基线 `main` / `5850657`，#53 成功。本次将上一批已验证代码、测试、交接记录一并提交，排除 `.artifacts/`。按现有 push 工作流生成固定签名测试版；不触发第二次手动构建，不自动安装。实际验收结果待 CI 返回。

## 最新进度 — 2026-12-23 19:32（接手复核、Ubuntu 失败交接、Harness 第一批）

- 最终 `flutter build web --no-pub` 成功（含 Wasm dry run）；`git diff --check` 通过。未执行 Android CI，未制作或安装签名包。
- `main` / `585065768d1b412fd6ce6a1e1f3698e989dbef39`。依据根规则、四份交接、实际 Git 与源码恢复，保留接手时 19 个跟踪文件的修改及未跟踪代码、文档和缓存。确认首帧准备早已在 `main.dart` 接入，并非旧状态中描述的“只在 Linux 页运行”。没有提交、推送、安装 APK 或改动 DSH 配置。
- `linux_environment.dart`：先用两条失败测试复现后台出错又解包及并发错误丢失，改为安装前持久化布尔标记，进程内传递原因、跨启动等待用户手动确认；偏好损坏不自动开始。Ubuntu 归档 SHA-256 与固定值一致。
- `main.dart`、`home_panels.dart`：新对话快捷操作、输入区指令、左侧最近会话、右侧任务及插件入口。`task_activity.dart`、`linux_tasks.dart`：本机 Linux 实时任务与历史、确认停止并核对任务、防重复取消和迟到回执、首次执行读历史、持久化前遮蔽跨分片 URL 用户信息。不等同于通用脱敏，历史不按会话区分。
- `shortcut_plugins.dart`：内置及粘贴 JSON 纯文本包，完整预览后确认安装，可移除，选取后追加草稿。`harness_hosts.dart`、`MainActivity.kt`、`HarnessDestinations.kt`：只将固定页面交给 DSH Go 或在浏览器打开不带凭据的主机根地址。未移植或启动 Node 引擎，未自动使用第三方插件。主机安装、配对与激活均不是跳转成功即可证明的结果。README、root-chroot 及开发交接已同步。
- 使用指定 Flutter SDK。接手基线 `flutter test --no-pub -r expanded` 301 项全过、`flutter build web --no-pub` 成功。两项旧抽屉用例因滚动后布局未完成未命中，补等待和可点击断言，UI 40 项通过。合并首轮 `flutter analyze --no-pub` 两处花括号提示、全量 322 过 1 失败（终端卡测试未模拟首次读取偏好），首轮 Web 成功。修正格式和模拟后终端/控制器 14 项通过；追加偏好损坏回归，最终分析无问题、完整 Flutter 324 项通过。
- 原生：`bash android/app/src/test/run-pet-pack-tests.sh .artifacts/dragonbone-sprout-directional.zip` 154 项通过；本机 Gradle 缓存 `K2JVMCompiler -jvm-target 17` + JUnitCore 运行 RootfsTar/HardLinkFallback/ChrootRules/RootRules 34 项、HarnessDestinations 2 项通过（RootfsTarTest 两处既有形参命名警告）。另用本机 `../pet/sdk/android-35/android.jar` 对安装器、硬链接、解包及 chroot/root 规则类型检查通过，不涵盖完整 Activity/Android 构建。
- 尚未真机验证外部应用跳转、浏览器配对、主机插件安装、Ubuntu 初装/硬链接回退、Root/Sui/chroot、悬浮窗与高刷体验。下一步先用离线模拟验证引擎双向会话、取消和审批；再在具备运行环境并获用户同意后做集成。详见 `docs/dev/STATUS.md` 与 D-007。

## 2026-12-23：右抽屉会话信息面板重做

- 按用户截图把右侧滑动抽屉重做为“会话信息”，并回应“当前太紧凑”：抽屉宽度从82%/320dp上限调到90%/460dp，高度从78%/640dp上限调到92%/840dp；卡片增加边距和内边距，入口行使用更高触控区。
- 新增真实本地统计卡：当前会话消息数、本机会话总数、当前会话绑定模型；明确提示 Token 用量由模型服务管理，不虚构 Token/s 或 token 花费。入口接到现有对话详情/模型 picker/本次思考选项/权限管理/Linux/桌宠/总设置。
- 移除右抽屉的计划/进度/后台/子代理预览，不引入不存在的插件、主机切换或 Agent 功能；没有复制 DSH 源代码。
- 更新 `home_panels_test.dart`、`chat_options_test.dart`、`widget_test.dart` 的抽屉名称/尺寸/入口滚动回归。验证：`flutter analyze` 无问题；`flutter test --no-pub -r compact` 301 项通过；`flutter build web` 成功；`git diff --check` 通过。
- 未构建或安装 Android APK；未提交或推送。窄屏/横屏/大字的 Flutter widget 测试通过，但实际设备视觉和 Android 触摸手感尚未验证。

> 本文件用于跨模型、跨会话交接。接手时先读本文件，再对照 `git status`、当前代码和 Timeline；完成工作后在“最新进度”追加记录，不要覆盖历史，也不要把旧计划误当成已经实现。

## 最新进度 — 2026-12-24 14:34（aff2e2e 已推送并构建）

- 用户已授权推送和构建；当前 `main` / `origin/main` 为 `aff2e2eda1231e9729dfcd018a3eff1e1084f56c`，CI #55 / `51507541167` 成功。
- 大肥鱼动态帧、任务/互动反应、项目书签、任务活动、ACP/Harness 本机入口和聊天工具结果二次确认已随提交进入远端；保留本机任务确认、撤销、停止和错误未知语义。
- 最新 APK 已下载 `/sdcard/Download/DSH-Go/Dragonbone-1.0.0-test.55.1.apk`：195,692,187 字节，SHA-256 `fc34ee6694b88a88217c5594f548f505af11efdf0b56d45542b0fde06da0b5d1`；ZIP CRC、固定证书、内置 Ubuntu 和大肥鱼 motion manifest 通过。未自动安装。
- 真机未验证：桌宠触摸/窗口手感、Ubuntu chroot/mount、任务 Git 实际执行、Harness 外部跳转/配对；不能把 CI/widget/JVM 结果写成真机通过。3D 全身骨骼仍未实现。

## 进度复核 — 2026-12-24 14:46

- 本机 `main` / `origin/main` 均为 `aff2e2e`；仅本地交接文档有未提交改动，`.artifacts/` 为本地缓存。完整 `flutter analyze --no-pub` 无问题。
- 此次只复核状态，未重跑全量测试/构建或真机操作；最新 APK 仍为 CI #55 / test.55.1，不是新包。

## 最新进度 — 2026-12-23 16:02（交接文档、rootfs兼容与流畅性修复进行中）

- 新增 `AGENTS.md`、`docs/dev/REQUIREMENTS.md`、`STATUS.md`、`CHANGELOG.md`、`DECISIONS.md`，记录开工顺序、确认需求、真实测试状态、失败复现、重要取舍和下一步；未提交、未推送。
- 当前基线仍为 `main` / `5850657`；工作区保留全部用户和协作者未提交修改，没有 reset/clean/commit/push，旧 APK 未安装。
- `RootfsInstaller` 处理 Android app-data 上 hard link 的 EACCES/EPERM：普通文件 no-follow、目标独占创建、精确复制、权限保留和统一 rootfs 预算；协作者报告官方 Ubuntu Base 两条 hard link 的两种拒绝路径均通过，但主代理尚待复跑。
- Linux 页面已移除重复 Ubuntu rootfs 卡片，Git 工具默认折叠；流式聊天按 scheduler frame 合并 token，并在停止/错误/dispose 前同步冲刷 pending。定向聊天/工具 17 项、Linux 页面 10 项通过；完整 Flutter 回归尚未重跑。
- 工具命令结果现在执行完成后另行确认发送给在线模型；拒绝/关闭只保留本机并停止循环。3D 骨骼桌宠仍未实现，不宣称已有 3D。
- 阻塞/下一步：复核权限页截图样式与默认启动 Ubuntu 自动准备；跑完整 analyze/test、原生 JVM/SDK35；用户明确要求后才构建 CI 同签名 APK。本批次不自动安装或推送。

## 接手进度 — 2026-12-23（接续 test.53.1 后本地未提交改动）

- 接手 `main` / `5850657`，确认工作区已有 9 个用户在途修改和本机 `.artifacts/` 缓存；未重置、删除、提交或推送，旧 APK 未安装。当前 Flutter/JDK 可用；沿用修改而非从零另建项目。
- 旧基线测试 `flutter test --no-pub -r expanded test/settings_ui_test.dart test/linux_settings_test.dart test/widget_test.dart test/chat_options_test.dart` 实测 34 项通过，`flutter analyze` 无问题。全目录 `dart format lib test` 会重排 3 个无关旧文件，已立刻反向撤销，仅保留本任务文件改动。
- 逐帧流输出的 pending buffer 在停止/错误尚未进入下一帧时先同步进部分回复；加入 burst 后断线与同帧停止回归。合并帧回调使用可取消的 scheduler callback，并在 interrupted turn settle 时冲刷缓冲文本；两项中断相关 widget 用例随全量测试通过。
- 发现模型 Linux 工具原先把批准命令也当作批准外发其输出。新增第二次逐次确认，显示实际请求主机、命令/目录及完整 `[[DRAGONBONE_TOOL_RESULT]]`；保留本机或关闭对话框时结束工具循环且不发送，拒绝执行时只回传固定 denied 状态。提示词、Linux 页、README 与 chroot 文档均更新。新增外发批准、本机保留、关闭对话框的回归用例。
- Ubuntu 安装器在 EACCES/EPERM 时才回退复制此前验证的普通文件；保留其他 errno；通过 no-follow 文件描述符固定源与目标，并将硬链接回退的复制字节和条目计入安装预算。完整 34 项 `RootfsTarTest` + `HardLinkFallbackTest` + `ChrootRulesTest` + `RootRulesTest` 纯 JVM 测试通过，Android SDK 35 `android.jar` 上对 Rootfs/HardLink/chroot/root 相关 Kotlin 源码的类型检查通过。硬链接目标使用独占创建；不要把此改动概括成整个 tar 安装器已普遍防止同名普通文件、目录或符号链接条目覆盖。
- 本轮最终 Flutter 验证：`flutter analyze` 无问题，完整 `flutter test --no-pub -r expanded` 300 项全通过，`flutter build web` 成功，`git diff --check` 通过。之前第一次定向测试中 URL 展示与模拟器可变列表快照断言失败，修正后定向测试 `chat_tool_test.dart` 4 项通过；失败记录没有被当作成功报告。
- `./gradlew :app:compileDebugKotlin --offline` 未能编译：项目配置所需 Android NDK `28.2.13676358` 未安装；不是 Kotlin 源码编译结果。没有下载 NDK、接受 license 或修改 SDK 环境。本轮不构建/交付 APK，未安装旧包、未提交或推送。没有真机验证；KernelSU chroot、Ubuntu 原生安装、悬浮窗 Android service 与 Root 权限仍须 CI/设备验证。

## 最新进度 — 2026-12-23 08:25（消失修复、吸附与设置/Ubuntu 更新）

- 用户反馈 test.52.1 行走后消失且通知仍在。定位到 FloatingPetService 只设置 `pivotY` 后 Android 首次布局前将水平 pivot 固定为 0，朝左 `scaleX=-1` 会把整个 view 翻到独立窗口外裁掉。新增 `PetSpriteTransform` 成对设置 pivotX/pivotY/scale，并在初始化、渲染、resize、互动缩放复用；新增旧行为可复现与多尺寸/左右/缩放几何回归。
- 用户追加左右/顶部吸附攀爬：`PetMotionEngine.attachToNearbyEdge(16dp)` 在拖动松手后吸附侧边或顶部，角落优先顶部，向外甩出保留弹道；自主步行到两侧墙也进入攀爬。Service 只在 ACTION_UP 且未取消/仍允许自由活动时调用。原生 pet 测试 154 项通过；吸附攀爬与消失修复尚待新 APK。
- 用户要求 3D 引擎/全身手脚/更真实攀爬和摆手：**本次没有完成，不宣称已有 3D 骨骼或全身动作**；当前仍是三视图 2D 素材、边缘吸附与 2D 物理引擎。真正 3D 需带骨骼的模型资源和渲染器，需单独实现。
- 用户要求内置 Ubuntu 免手动下载：将官方 Ubuntu Base 24.04.5 ARM64 归档（29,936,675 字节，SHA-256 固定）加入 APK assets，新增内置资源说明；`LinuxRootfsManager` 首次打开 Linux 环境自动从 assets 准备并安装，卸载后记住不自动重装；保留存储/ABI/校验/项目保留语义。`linux_environment_test` 13 项通过（含实际内置资源大小与自动准备）。
- 用户要求 Root/Sui 移入权限管理、在线模型页按截图重做（不含官方/订阅）：已由设置 UI 分工完成。设置首页系统区不再显示 Root/Sui，权限管理页新增管理入口并打开现有 RootSettingsScreen；在线模型页改为渠道统计/新对话默认卡/自定义渠道列表（初始收起，chevron 展开模型）/底部添加渠道，保留编辑、模型切换、分组、搜索、默认模式和 API Key 逻辑，没有官方/订阅分组。未改 Root/native 语义。
- 全量验证：Flutter analyze 无问题，293 项 Flutter 测试全部通过；原生 pet JVM 154 项通过（含吸附、多刷新率和几何回归）；此前 SDK35 原生源码类型检查通过。真实设备上的 3D/Canvas、通知、系统栏、Ubuntu 首次自动解压仍需验收。
- 提交 `5850657` 已推送 main；CI #53 / run `51210302119` 完整构建、293 项 Flutter 测试、原生 Gradle 单测、权限与固定证书校验均成功。
- 已下载 `/sdcard/Download/DSH-Go/Dragonbone-1.0.0-test.53.1.apk`（192,598,506 字节，约 183.7 MiB）；本地 ZIP CRC、固定证书 `613953e72be3caa5d247cd468dbc6ab3c216104b8b9fb7ca45de8a1b0a182762` 与包内 Ubuntu 归档大小/SHA-256 核对通过。APK SHA256 `b84dda66210e887fc8e008f60bd14be4f5de56564f5c9fdec5af19bf6e710c88`。旧 APK 保留，未自动安装或卸载。
- 仍需真机验证：翻转后可见性/吸附实际手感、后台和系统栏层级、首次内置 Ubuntu 自动解压与 chroot；API<30 反向横屏左侧导航栏边界仍为历史限制。**3D 全身手脚/骨骼未实现。**

## 最新进度 — 2026-12-23 07:30（内置 DeepSeek 大肥鱼）

- 用户要求默认改用DeepSeek大肥鱼，核对1190fasheqi/dafeiyu-pet固定版本MIT后下载其_306正面/侧面/背面PNG，原字节及完整许可、来源、SHA256一同分发。社区二创，不标为DeepSeek官方素材。未采用授权不明的另一套Codex社区参考图。
- 新增BuiltinPetStore，与用户库和active指针隔离；正面待机、侧面行走/飞行/拖拽、背面攀爬，侧面预镜像为朝右基准。仅usingDefaultImage且无活动导入角色时使用；恢复默认保留素材，已选用户角色升级不覆盖。设置页默认名称与图片同步，关于页有素材来源和开源许可入口。
- 最终提交42c2599已推送main，CI #52/run51198492656完整Android构建、284项Flutter测试、原生测试与固定签名校验成功；本地142项pet JVM测试及所有native pet/Builtin/Service源码SDK35类型检查通过（Activity替身）。新增素材真实PNG解码与默认/自定义状态回归。
- 已下载 `/sdcard/Download/DSH-Go/Dragonbone-1.0.0-test.52.1.apk`（163675815字节）；ZIP CRC、三张素材与完整MIT许可逐字节核对、固定证书本地验签通过。APK SHA256 `eb287244181d930a818a34073d7039f6c10f0924f6f23c9ffc0396884830ce85`。保留旧APK，未自动安装或卸载。原创三视图示例另存 `Dragonbone-Sprout-ThreeView.zip`。Android真实后台回收/系统栏层级/Bitmap播放仍待设备验收；API<30反向横屏左侧导航栏边界有历史限制，旧单图满库迁移会保留原文件但腾位后不自动重试。

## 最新进度 — 2026-12-23 07:20（主页简化、角色库与常驻运动）

- 主页移除两侧三条杠，保留滑动抽屉；左抽屉底部为紧凑宠物设置条，无主页互动按钮。Root/Sui/Linux使用当前进程真实结果缓存，冷启动不自动su，手动刷新与撤销/失败失效保留。
- 新增持久角色库：动画和单图均保留，可切换、停用与确认删除，最多12包/128MiB、每包24MiB。暂存隔离、原子清单、旧active/单图迁移、删除中断按索引恢复；满库和恢复默认不删除旧单图文件。MainActivity新增library/activate/delete通道，图片导入也使用串行packExecutor。
- 运动改为自然走到墙边后攀爬，顶部横行、停留、转向、松手，步速/驻留/跳飞随机。Service扩至屏幕顶部并处理导航栏边界，ceiling映射climb。新增specialUse前台服务、通知关闭与START_STICKY，手动关闭不自动重启。修复转向清drawable与慢解码逐帧追赶饥饿，初次加载保留可见基线。
- 独立实现大肥鱼三视图PNG和Codex v2精灵图适配；后者有界解码1536×1872/2288，左右走路独立行，固定100ms是兼容策略。未移植桌面执行引擎或捆绑第三方角色图。文档记录固定源版本与许可差异，新增原创三视图样例生成器。
- 最终本地验证：282项Flutter测试通过、flutter analyze无问题；142项原生JVM测试通过；所有actual pet Kotlin源码SDK35类型检查通过（仅Activity替身）。独立审查发现的删除中断清理顺序、旧单图满库恢复默认丢图均已修复。Android实际Bitmap、通知、系统回收和系统栏层级仍需真机验证，不宣称桌面运行时完整兼容或永不被杀。
- 下一步：提交推送并等待精确提交CI完整Android构建，沿用固定证书，下载APK到DSH-Go，保留旧APK且不自动安装。

## 最新进度 — 2026-12-23 06:00（导入前交互式动画预览）

- 在 `5d06303` 上继续完善角色包确认对话框：可选择包内已有动作、左右朝向、播放/暂停，默认暂停。沿用导入后的帧时长，帧计时不追赶延迟；应用后台、TickerMode关闭、退出和dispose均停表，回来需手动播放。
- 原生新增 `getPetPackPreview(token,action,facingLeft)`，仅接受当前暂存token，开始和完成时双校验；在已有packExecutor串行读取，不激活角色、不刷新悬浮服务。左右选图及镜像与悬浮播放一致。
- 新增纯逻辑PetPackPreviewPlan，保留动作前64帧的顺序/时长，文件去重生成图片索引；长动作返回总帧数和截断提示，不改变完整导入内容。等比缩略最长边96、单张最终≤32KiB、总编码≤2MiB，Bitmap逐图回收，无跨请求原生缓存。
- Flutter严格验证返回结构、图片/帧数、字节预算、索引和时长；单inflight和revision合并连续切换，仅获取最新选择，迟到成功/失败均不覆盖新选择。预览读取失败可重试，不阻断确认/取消；关闭对话框后阻止补发读取，并等待在途读取完成再确认或清理。等待确认期间退出设置改为取消，不在退出后激活。
- 验证：90项宠物JVM测试通过，Android SDK35导入器/预览类型检查通过；最终CI全量269项Flutter测试和flutter analyze通过，独立只读审查已完成。已将非方形图片缩略改用fit，新增真实192×96 PNG验证96×48解码。Android平台Bitmap预览、原生通道及悬浮对照仍需真机验收。
- 提交 `3748c06` 已推送main；CI #50/run `51181377843`成功（Android完整构建、原生单测、签名和权限校验）。已下载 `/sdcard/Download/DSH-Go/Dragonbone-1.0.0-test.50.1.apk`（163304766字节），本地CRC和固定证书验签通过；SHA256 `4ee480236cb0851794c3e32d637c3bf8a486ca4a42ca674d5c4954584a0bd743`。沿用双向小芽龙示例。未自动安装/卸载，旧APK保留。

## 最新进度 — 2026-12-23 05:10（Shimeji 独立左右朝向图片）

- 在 `cc2d46b` 上继续接入静态 `ImageRight`；动态右图姿势跳过，非法/缺图拒绝导入。`LookRight` 内置动作不执行。
- 新增纯逻辑 `PetDirectionalFrames`：Image为左向原图、右图锚点由 `(rightWidth-leftAnchorX,leftAnchorY)` 派生，左右原始尺寸一起计算共同画布；无右图时沿用镜像回退。内部派生锚点允许±65536，XML输入仍±32768。路径/锚点/镜像方式共同去重，最多256变体。
- 导入私有清单增加可选 `leftFile`，左右图均计入24MiB输出预算；读取左右文件使用相同扁平路径、存在性、体积和尺寸检查。旧包无leftFile保持原有镜像播放，不改已保存图片。JSON输入仍不允许leftFile。
- 播放器按运动方向选文件，转向只失效旧解码代际，不重置当前帧、动作或deadline。唯一解码槽在任务真正完成前保持占用；暂停时转向不开始解码。首次方向缓存未命中时清空旧方向画面，避免错误镜像，完成后显示当前文件。
- 原创样例生成器新增 `--shimeji --directional`：左右各28张PNG，左向粉色标记、右向金色标记，保留可变边距锚点。生成 `.artifacts/dragonbone-sprout-directional.zip`，未覆盖旧示例。
- 验证：83项宠物JVM测试（含方向切换时钟/代际、256变体、异尺寸左右锚点与缺图/动态分支），全量251项Flutter测试、flutter analyze及Android SDK35导入器/播放器类型检查通过。独立只读集成审查通过。Android Bitmap、stage→重启重载、真实悬浮窗左右播放与Root/Linux仍需真机验收。
- 提交 `5d06303` 已推送 main；CI #49/run `51171407921` 成功（Android构建、原生单测、签名与权限校验）。已下载 `/sdcard/Download/DSH-Go/Dragonbone-1.0.0-test.49.1.apk`（163297098字节），本地CRC和固定证书验签通过；APK SHA256 `55440fbb7ee4201133b69419c752445d94f056b28b04c28c3d67eaf2197b7370`。原创示例 `/sdcard/Download/DSH-Go/Dragonbone-Sprout-Directional.zip`。未自动安装或删除旧版；旧包需重新导入原ZIP以使用独立ImageRight。

## 最新进度 — 2026-12-23 04:30（Shimeji 静态锚点和朝向兼容）

- 在合并版 `77350ae` 上继续推进角色包兼容，Root/Linux、宠物设置及紧凑抽屉保持。构建前 fetch origin/main 并确认同步。
- `ImageAnchor` 两个静态整数（范围±32768，允许负/图外坐标）随动作引用保留；动态锚点的姿势跳过并提示，静态错误拒绝导入。缺锚点采用龙骨底部中心兼容策略，明确不是上游默认。
- 新增纯逻辑 `PetFrameLayout`：全部映射动作共用原始像素坐标与缩放比例、水平锚点居中、图像并集底对齐，512透明方画布预处理；按 Shimeji 朝左原图整画布镜像为龙骨朝右基准。同图不同锚点分别缓存，最多256变体，输出体积上限保留。旧包不自动修改，重新导入才采用新对齐。
- `LookRight` 为上游内置 Look 动作参数，不误当通用 Pose 镜像属性；独立 ImageRight 尚不导入并准确提示。上游参考版本与链接记录在角色包文档。修复大图采样整除边界，1025像素等图按向上取整选采样。
- 原创 Shimeji 示例增加每帧不同透明边距和匹配锚点，输出 `.artifacts/dragonbone-sprout-anchors.zip`；JSON 示例不变。新增解析/负锚点/共享比例/防裁切/底对齐/镜像中心/采样边界回归。
- 验证：70项宠物纯JVM回归通过，Android SDK35对导入器类型检查通过；全量251项Flutter测试及flutter analyze通过。独立审查发现动态锚点检查顺序问题，已修复并加入缺图/无效时长仍跳过分支的测试。Android Bitmap绘制与真机播放仍需设备验收。
- 提交 `cc2d46b` 已推送 main；CI #48/run `51162844583` 成功（完整Android构建、原生单测、权限和签名检查）。已下载 `/sdcard/Download/DSH-Go/Dragonbone-1.0.0-test.48.1.apk`（163280702字节），本地CRC及固定证书验签通过；APK SHA256 `756f7befeb405d1f9ac408c3419e880d24b846478f791036b2f39594dc04dabe`。示例 `/sdcard/Download/DSH-Go/Dragonbone-Sprout-Anchors.zip`。未自动安装，旧版保留。

## 最新进度 — 2026-12-23 03:35（main 合并 feat/root-chroot）

- 用户明确要求合并协作分支并构建。将 `origin/feat/root-chroot` 的 `57d43f2` 合入 main（宠物/抽屉基线 `52d4e8f`），协作 worktree 保持不动。
- 唯一内容冲突在 `home_panels.dart`：保留主线紧凑几何与短屏滚动容器，同时加入 chrootLoader、onManageChroot、terminalCard 的完整传递。左上角状态详情保持打开左抽屉。
- 合并范围包含 Ubuntu Base 环境管理、Sui/Shizuku 申请、左抽屉 Linux 状态/终端卡、共享 LinuxTaskHub 和模型 Linux 文本工具调用；也包含本轮 Shimeji ZIP 导入与宠物设置优化。
- 合并审查确认 MainActivity 生命周期、Shizuku 依赖/provider、LinuxTaskHub 共享控制器、两个宠物设置入口与桌宠服务均保留。`flutter analyze` 无问题、全量 Flutter 测试251项通过；额外直接 JVM 运行 RootfsTarTest/ChrootRulesTest 共20项通过。宠物侧61项原生回归已通过。
- 合并提交 `77350ae` 已推送 main，CI run `51148915091`（#47）成功，含 Flutter/Android 原生测试及签名权限校验。APK `/sdcard/Download/DSH-Go/Dragonbone-1.0.0-test.47.1.apk` 已下载（163280678字节），本地 ZIP CRC、apksigner 验证通过，固定证书SHA256 `613953e72be3caa5d247cd468dbc6ab3c216104b8b9fb7ca45de8a1b0a182762`。APK SHA256 `42fb05f4aaf34b15c181dd667f137a764bc150d59a6ec2ef5d260b53a2007bf8`。未安装、未删除旧版。原创示例 `/sdcard/Download/DSH-Go/Dragonbone-Sprout-Shimeji.zip` 已提供，可在桌宠设置导入。
- Sui 实际授权、Root/chroot 运行与 Android 悬浮宠物导入仍未真机实测；下方各分支阶段记录保留为历史。

## 最新进度 — 2026-12-23 03:25（main：Shimeji 角色包、宠物设置、紧凑抽屉）

- 接入 Shimeji ZIP 数据型导入：`conf/actions.xml` + `img/`（可单层角色目录），解析静态 Animation/Pose、Sequence/ActionReference 与 Embedded 的视觉帧，60Hz tick 转毫秒；映射待机、行走、跳跃、下落、攀爬、拖拽和玩耍。原 Dragonbone `pet.json` 包继续兼容，format 与短帧时长持久化。
- 明确仅兼容静态动画子集：不执行 Condition/动态表达式/Java/JAR/behaviors.xml；锚点、速度、桌面窗口行为不导入，预览显示 warnings。ZIP/XML 上限、DTD/实体与路径校验、私有暂存和确认切换保留。
- 宠物设置增加来源格式与动作标签、清晰的素材导入说明、角色预览样式、悬浮宠物显示开关和固定底部反馈。原创小芽龙生成器增加 `--shimeji`，输出 28 张透明 PNG、7 种动作，未使用第三方素材。
- 左右抽屉收为安全区可用宽 82%（最多320dp）、高78%（最多640dp），上下留白、内部滚动；横屏/大字时页脚随内容滚动。修复左上角按钮反向：左按钮打开左侧状态详情，右按钮打开右侧快捷功能。
- 修复上一轮攀爬重复积分、从地面选到向下攀爬和飞行目标未初始化；新增运动回归断言。
- 验证：`flutter analyze` 无问题；全量 `flutter test` 209 项通过；`bash android/app/src/test/run-pet-pack-tests.sh .artifacts/dragonbone-sprout-shimeji.zip` 61 项通过（含实际 ZIP 解析）；PetPack 引擎以 Android SDK35独立类型检查通过；`git diff --check` 通过。APK 待 CI 构建。尚未真机验证 XML 导入后的 Bitmap 播放、悬浮窗口与权限交互。
- 构建前已 fetch origin/main，main 与远程无差异（基线 f15f8fa）。`feat/root-chroot` 工作区/分支保持独立，未合并；保留下方协作日志。不要将此主分支 APK 当作包含 root/chroot 分支的完整包。

## 最新进度 — 2026-12-23 01:25（feat/root-chroot：Sui 申请、Ubuntu 容器、抽屉终端与模型工具调用；APK 已交付）

> 本轮由 feat/root-chroot 会话追加；保留下方 23:50 与 build 36 记录。用户要求：**每次构建前先合并 origin/main 再构建**（本轮已按此执行）。

### 分支、提交与交付

- 分支 `feat/root-chroot`，worktree `/root/workspace/dragonbone-chroot`；未合并回 main。
- 已合入主分支最新（含 Shimeji 攀爬提交 `48126e3`/`534d34e`，以及修复攀爬测试的 `f15f8fa`；合并提交 `cc76b57` 后再合并为 `57d43f2`）；本轮代码提交 `a5c598c`（模型工具调用与左抽屉终端卡片），前序 `d460e1c`（Sui 申请/Ubuntu/抽屉状态卡）。
- 首次构建 run `51116896644`（commit `cc76b57`，版本 `1.0.0-test.44.1`）APK 构建与 Flutter 测试通过，但原生单测失败于合并进来的 Shimeji 攀爬测试（`PetMotionEngineTest`）；主分支已用 `f15f8fa Relax climb boundary test` 修复。再次合并 main 后推送 `57d43f2`，CI run `51119887293` 成功（Dart/Android/native/签名权限均通过）；APK `1.0.0-test.45.1` 已验签（固定证书 SHA-256 `613953e7…2762`、versionCode `45001`、包名 `com.longu.ll`，含 `INTERNET`/`MODIFY_AUDIO_SETTINGS`/`SYSTEM_ALERT_WINDOW` 与 Shizuku `moe.shizuku.manager.permission.API_V23`，无 `RECORD_AUDIO`）并交付 `/sdcard/Download/DSH-Go/Dragonbone-1.0.0-test.45.1.apk`（未安装，旧 APK 保留）。
- 已交付：`1.0.0-test.35.1`（阶段 C）、`1.0.0-test.38.1`（阶段 D 首次）；新 APK 待交付。

### 本轮实现

- **Ubuntu Base 24.04.5 ARM64 rootfs**（取代 Alpine）：固定 URL/大小 29,936,675 字节/SHA-256 `a91d5a93…14f2`；256 MiB 安装余量；`bin/bash` + `etc/os-release` 含 Ubuntu 校验；`/etc/resolv.conf` 符号链接先删除再写；`setpriv --reuid <应用UID> --regid <应用GID> --clear-groups --no-new-privs` + `env -i` 降权。真实归档 3413 条用 `RootfsTar` 解压（655 目录/2562 文件/194 symlink/2 hardlink），宿主机 chroot 验证 `setpriv --version`、`/bin/sh`、`env` 可用。
- **Sui/Shizuku 申请**：Shizuku API `13.1.5`（api+provider）依赖、`ShizukuProvider` manifest、`SuiBridge.kt`（getStatus/requestPermission，权限结果与 binder 事件监听）；Root/Sui 页“申请 Sui 授权”按钮与状态/服务 UID/版本/通道显示；服务 UID 明确不等于 Root 授权；MIT 许可保存于 `docs/licenses/Shizuku-API-LICENSE.txt`；本地用 Shizuku AAR 编译 `SuiBridge` 通过。
- **主页左抽屉**：`ChrootStatusCard` 接入真实 Linux 环境/任务状态（刷新/打开 Linux 环境）；新增完整 `TerminalCard`（命令/工作目录、确认运行、取消、输出、打开 Linux 环境）并加入默认卡片；与 Linux 设置页、模型工具调用共用 `LinuxTaskHub`（同一 `LinuxTaskController` 和事件流）。
- **模型工具调用**：跨协议文本工具块 `[[DRAGONBONE_TOOL]]` 的 `linux_run`；系统提示、解析/结果截断、确认弹窗（命令/目录/挂载/风险/输出会发送回当前在线模型）、通过共享控制器执行、结果 `[[DRAGONBONE_TOOL_RESULT]]` 回传模型、拒绝/4 轮上限/无效块报错。OpenAI/Anthropic/Gemini/Ollama/Responses 通用文本协议（非厂商原生 function calling）；`chat_tool_test` 覆盖允许/拒绝与结果回传。
- 文档：README、`docs/root-chroot.md`、`docs/sui-shizuku.md`、`docs/OPEN_SOURCE_REVIEW.md` 更新。

### 验证（实际执行）

- 合并 main 后：`flutter analyze` 无问题；`flutter test` 242 项通过；`flutter build web` 成功；`git diff --check` 通过。
- 本地原生纯逻辑：`RootfsTarTest`(10) + `ChrootRulesTest`(10) = 20 项通过；`RootRulesTest` 9 项通过；全部 Kotlin 本地编译（含 `SuiBridge` + Shizuku AAR）通过。
- 分支 CI：`eedc4a7` run `51092871255` 成功；`e99045a` run `51096699003` 成功；`cc76b57` run `51116896644` 原生单测失败（Shimeji 攀爬测试，非 Linux/Sui 代码）；合并 `f15f8fa` 后 `57d43f2` 的 run `51119887293` 成功。
- 未真机验证：Sui/Shizuku 授权弹窗允许/拒绝、KernelSU 下 mount/chroot/setpriv、apt/dpkg 以应用 UID 运行、模型真实服务是否遵循文本工具协议、真实 rootfs 下载/安装/更新/卸载等。

### 下一步

- APK `1.0.0-test.45.1` 已交付；下一步真机验证阶段 D/F 与模型工具调用，再考虑合并回 main（合并前再次同步最新 main 并重跑全量测试）。
- 真机验证上述项目；后续再做 Android 用户目录手动挂载（阶段 E）、Sui/Shizuku 系统操作（阶段 F）等。
- 合并回 main 前再次合并最新 main 并重跑全量测试；不要覆盖主工作区日志。

## 最新进度 — 2026-12-22 23:50（feat/root-chroot 分支：阶段 C/D 已构建，阶段 D APK 已交付）

> 这是与主分支并行的 Root/chroot 工作线。主分支的抽屉/会话/模型页工作由另一会话继续（见下方 build 36 记录）。本分支从 `4d24e3e` 派生，已合并主分支 `10b7221`；尚未合并回 main。本段由 feat/root-chroot 会话追加到主工作区日志（未提交），主分支会话提交日志时请保留本段。

### 分支、提交与交付

- 分支 `feat/root-chroot`，独立 worktree `/root/workspace/dragonbone-chroot`（避免与主工作区并行修改冲突）。
- 阶段 C 提交 `4d24e3e`：Root/KernelSU 管理器检测、Root 设置页、最小受控 Root broker（仅固定只读 `su` 检查）。CI run `51079380366` 成功；APK `1.0.0-test.35.1` 已验签（固定证书，versionCode 35001）并交付 `/sdcard/Download/DSH-Go/Dragonbone-1.0.0-test.35.1.apk`。
- 阶段 D 提交 `eedc4a7`：Alpine rootfs 下载/校验/安装/更新/卸载、最小挂载 chroot、手动终端与 Git 工具。已合并主分支 `10b7221`（合并提交 `e99045a`，当时无冲突）。
- 分支 CI：`eedc4a7` 的 run `51092871255` 成功（Dart 分析/测试、Android debug 构建、原生单测、签名/权限检查）；合并后 `e99045a` 的 run `51096699003` 成功（同样全部通过），对应版本 `1.0.0-test.38.1`。APK 已验签（固定证书 SHA-256 `613953e7…2762`、versionCode `38001`、包名 `com.longu.ll`，含 `INTERNET`/`MODIFY_AUDIO_SETTINGS`/`SYSTEM_ALERT_WINDOW`，无 `RECORD_AUDIO`）并交付 `/sdcard/Download/DSH-Go/Dragonbone-1.0.0-test.38.1.apk`（未安装，旧 APK 保留）。

### 阶段 D 已实现（事实）

- 原生：`RootfsTar.kt`（流式 tar/PAX/GNU 长名解析，路径与 symlink 穿越防护，条目/大小限制）、`RootfsInstaller.kt`（SHA-256 校验、临时目录解压、`dragon` 用户与 `resolv.conf`、原子切换、卸载、占用统计）、`ChrootRules.kt`（固定支持检查、单引号转义、工作目录限制、最小挂载包装脚本、清理脚本）、`LinuxBridge.kt`（`com.longu.ll/linux`：环境/安装/卸载/检查/清理/运行任务/取消/事件）；`MainActivity.kt` 接入。
- Dart：`lib/linux_environment.dart`（Alpine 3.25.1 aarch64 固定元数据、HTTP Range 断点续传下载器、rootfs 管理器、bridge）、`lib/linux_tasks.dart`（任务控制器、取消/结果未知、风险识别、独立偏好 `linux.tasks.v1`、Git 命令、URL 凭据脱敏）、`lib/linux_settings.dart`（Linux 环境设置页）；`main.dart`/`permission_settings.dart` 接入。
- 文档：README 阶段 D 章节与 `docs/root-chroot.md`（挂载表、边界、真机清单）。
- 当前只挂载最小伪文件系统 + 应用内部项目目录：`/proc`、`/tmp`、`/dev/null|zero|random|urandom`、`/home/dragon/projects`。不挂载 Android 用户目录（阶段 E）；Root 仅用于挂载/chroot 启动，命令通过 BusyBox `su` 以应用 UID 运行；chroot 不是安全沙箱。
- 模型工具调用尚未接入；当前为 Linux 环境页手动终端/Git 操作。

### 本地验证（实际执行）

- 合并后分支：`flutter analyze` 无问题；`flutter test` 226 项通过；`flutter build web` 成功；`git diff --check` 通过。
- 本地原生纯逻辑：缓存 Kotlin 编译器 + JUnit 运行 `RootfsTarTest`(10) + `ChrootRulesTest`(9) = 19 项通过；`RootRulesTest` 9 项通过。
- 本地原生语法：Android API 23 `android.jar` + Flutter 通道桩编译 `RootRules`/`RootBridge`/`RootfsTar`/`ChrootRules`/`RootfsInstaller`/`LinuxBridge` 通过；`MainActivity` 完整 Android 编译由 CI 执行。
- 真实 Alpine 3.25.1 aarch64 minirootfs 归档（SHA-256 与固定值一致）在本地 JVM 用 `RootfsTar` 实际解压成功：96 目录、83 文件、340 symlink、0 hardlink，共 520 条；`bin/busybox` 与 `etc/alpine-release`（3.25.1）正常。仅验证解析，未在真机安装。

### 未验证 / 限制

- 未连接真机：KernelSU 下 `mount`/`umount`/`chroot` 的 SELinux/挂载命名空间行为、BusyBox `su` 降权、`/proc` 可见范围、`getprop net.dns`、rootfs 解压权限、取消后挂载清理、真实 rootfs 下载/安装/更新/卸载均需真机验证。
- 阶段 E 手动 Android 挂载、阶段 F Sui/Shizuku、模型工具调用未开始/未接入。
- 本分支的 `DEVELOPMENT_LOG.md` 是合并时的版本，可能落后于主工作区；Root/chroot 细节以本段与 `docs/root-chroot.md` 为准。

### 接手建议

- run `51096699003` 已成功，APK `1.0.0-test.38.1` 已交付；下一步为真机验证阶段 D 与接入模型工具调用。
- 真机验证阶段 D 后，再接入模型工具调用（复用 `LinuxTaskController` 与确认流程）；合并回 main 前先同步最新 main 并重跑全量测试。

## 最新进度 — 2026-12-22（Android build 36 已交付）

### 当前工作区与基线

- 项目目录：`/root/workspace/dragonbone`。
- 当前分支：`main`；本轮代码提交：`10b7221`（`Smooth home drawers and add model defaults`），已推送 `origin/main`。
- Android Root 手动检查界面和固定只读 probe 已包含在 build 34 / HEAD；Root bridge 不接受 Dart 传入的命令或路径。只读审查未见任意 shell 通道；本地 Android JVM 测试因 SDK NDK license 未接受而无法启动；build 36 CI native unit tests 已通过。Reviewer 指出的原生 bridge I/O 线程 join/字符串边界属于低风险待优化项。
- 本轮源码改动已提交并推送；`.artifacts/` 仍为未跟踪下载缓存，不要提交或随意清理。本条 build 36 交付记录是在 CI 完成后补写。
- 当前交付版本：`1.0.0-test.36.1`。APK 路径：`/sdcard/Download/DSH-Go/Dragonbone-1.0.0-test.36.1.apk`；包名 `com.longu.ll`、versionCode `36001`、固定签名 SHA-256 已核对，含 INTERNET 与 MODIFY_AUDIO_SETTINGS，不含 RECORD_AUDIO。未安装；build 34.1 与其他旧 APK 仍保留。
- build 36 CI run `51086868603` 成功（commit `10b7221ae66b63dab49d13d73fa4a4b88911f8b2`），包含 Flutter analyze/test、Android debug 构建、native unit tests、证书与权限校验。详情：https://github.com/waxf433/longu/actions/runs/51086868603。
- 固定分发证书 SHA-256：`613953e72be3caa5d247cd468dbc6ab3c216104b8b9fb7ca45de8a1b0a182762`。
- Android 包名：`com.longu.ll`。CI 还会验证包含 `INTERNET`、`MODIFY_AUDIO_SETTINGS`，并且**不能有** `RECORD_AUDIO`。
- Flutter SDK：`/root/workspace/.flutter-sdk-RMuRI7/flutter/bin/flutter`。

### 这轮目标与已实现进展

用户要求优化 Dragonbone：

1. 双侧抽屉动画不连贯，希望重写/整理旧代码，但外观和当前造型保持一致；同时改善全 App 流畅性，设备支持时最高运行到 120Hz。已把屏幕几何从布局副作用中抽成纯函数并扩展边界测试；宠物 UI 状态改为局部 ValueListenable 更新，避免常见宠物状态/计数更新触发整棵 HomeScreen（包括聊天）重建。保留 Flutter vsync spring。Android 11+ 请求 120Hz，但真机帧时间尚未测量。
2. 右抽屉移除“新对话”；“我的模型”应成为**当前会话**的模型选择入口。历史会话切换模型后可以继续，不应清空或隔离丢失历史。HEAD 已实现会话隔离和快捷入口；本轮还补了“沿用上次/固定默认”两种新会话模型策略，固定默认只影响新会话，不改写旧会话绑定。
3. “对话详情”改成可折叠的会话列表；点击某个会话后，回到主聊天页并显示该会话。已实现会话详情弹层/折叠摘要、会话跳转与独立新建；现有测试覆盖消息隔离、保存失败和会话切换。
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
- build 36 的在线模型页调整在 `lib/main.dart`：统计渠道/型号数、新会话默认模式 segmented control、“固定默认”写入独立偏好、编辑页固定底部保存。没有加入官方目录/账号授权/订阅 UI；没有加入截图中的可选 request headers，因为当前模型协议/资料 schema 尚无安全、完整的数据流支持。

### 最近验证基线

在 `89d9f5b` 交付前，曾通过：

- `flutter analyze`（无问题）
- `flutter test --no-pub -r expanded`（174 项通过）
- `flutter build web`
- `git diff --check`
- GitHub Android CI run `50977309247`（成功；签名、包名、权限均验证）

本轮 `flutter analyze` 无问题，全量 Flutter suite 200 项通过，`flutter build web` 成功，`git diff --check` 通过；定向 drawer/session/model tests 也通过。尝试本机 `android/./gradlew :app:testDebugUnitTest` 失败于 SDK 环境：NDK `28.2.13676358` license 未接受；未在本机变更/接受 SDK license。Android build 36 CI 已跑过 native unit tests 并通过，另核对 APK 包名、版本、固定证书、联网/音频设置权限及不含 `RECORD_AUDIO`。

### 本轮任务跟踪

- Goal：`goal-1e3cbe8c-54e3-4ba8-b75e-4b405dfa46b8`。
- Timeline tree：`tree-8d3ae123567c7769`（“抽屉与会话流畅优化”）。任务：`inspect`、`drawer`、`sessions`、`performance`、`verify`，另有 `handoff-log`。
- 抽屉只读审查已收到：动画主体仍为 vsync spring + Transform/RepaintBoundary；建议量测外围重建和布局开销，补边界手势/尺寸测试，不把现状误报成 120Hz 已实测。
- 会话只读审查后的实现已进入 build 34 / HEAD `8ac1a30`，日志已依据代码更新；会话迁移、会话模型绑定、详情展开和点击切换有实现及测试。
- `home_panels.dart` 当前快捷列表为“对话详情”和“我的模型：当前会话…”，未见快捷列表里的“新对话”；顶栏仍保留独立的新对话按钮，用于创建独立会话。
- Root 设置在 build 34 中已是 tracked baseline；只读 review 未发现任意命令注入，但指出一个低风险的原生线程 join/输出截断边界，不阻断 build 36。
- 抽屉/会话/模型设置代码已提交为 `10b7221` 并推送；build 36 APK 已下载并验签。此条最终交付记录在 CI 完成后补进开发日志，尚未再提交。

## 下一步建议（不是当前阻塞）

1. 可在支持高刷的真机用 profile 模式记录抽屉开合 build/raster frame timing；当前只验证了请求 120Hz 的 Android 窗口提示，不声称硬件实测帧率。
2. 按用户后续反馈补充慢拖/快甩、旋转/安全区、会话删除等功能；当前 build 36 已完成本轮要求，不要将这些可选增强误报成阻塞。
3. 继续保留四协议、API Key 安全存储、build 34 已有的 Root 固定 probe 和 build 36 的本地多会话模型绑定；不要加在线账号或订阅目录。

## 后续日志格式

追加新条目时至少写清：日期、涉及 commit/branch、改动文件/行为、测试与构建结果、未解决风险、接手下一步。事实与计划分开，测试命令需保留真实通过/失败结果。
