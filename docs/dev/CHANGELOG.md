# 开发批次记录

## 2026-12-25：品牌、角色视觉与扩展入口（本地验证完成）

- `main.dart` 与 Android 启动资源改回原龙骨像素标识；原 launcher PNG 保留，移除覆盖它的矢量版。新增 Magpie 网关预填，需确认，不保存草稿、不请求网络、不取其他应用凭据；Android 仅对 `127.0.0.1` 放行明文请求。
- 大肥鱼内置动作按源像素取统一画布，静态帧调整透明留白，侧墙新增适配轨道；组内预览复用实际动作，试用不会激活待导入角色。市场目录与灵动岛为龙骨原生实现，原版 Node/Cordis 和 Magpie 守护进程未打包。
- 分工定向结果：预览 61 项、市场 7 项、灵动岛 46 项、聊天客户端回归通过；桌宠 JVM 170 项、Android 35 全量 Kotlin 直接类型检查通过。
- 整体验证：`flutter analyze --no-pub` 无问题；完整 `flutter test --no-pub -r expanded` **385 项通过**；`HarnessDestinationsTest` 3 项通过；Android SDK35 `aapt2` 资源编译/链接用测试 manifest 通过。首次全量有 2 项失败（灵动岛状态下旧聊天断言重复命中、市场测试搜索词命中两张卡片），均按新语义修正后全通过。尚无本轮 APK、提交或真机验证。

## 2026-12-24 14:46：本地进度复核

- 重新核对实际分支与 HEAD：`main` / `aff2e2eda1231e9729dfcd018a3eff1e1084f56c`，与 `origin/main` 一致；源码无新改动，仅文档交接记录和本地 `.artifacts/`。
- 重新运行完整 `flutter analyze --no-pub`：无问题；本次仅询问本地进度，未重跑全量测试、构建、真机操作、安装、提交或推送。
- 最新 APK 仍为 CI #55 的 `Dragonbone-1.0.0-test.55.1.apk`；不把它误称为本次新构建。

## 2026-12-24：aff2e2e 大肥鱼表现与桌宠任务交付

- 改动：大肥鱼动态帧资产、`BuiltinPetStore` 任务/互动动作、`PetInteractionLearning`、`PetTaskReaction`、Chroot/挂载准备修复、Android launcher 图标、任务活动与项目书签、ACP/Harness 本机入口和聊天工具结果二次确认。
- 推送：`aff2e2eda1231e9729dfcd018a3eff1e1084f56c` 已在 `origin/main`；CI #55 / `51507541167` 成功。
- 验证：Flutter 360 项、桌宠 JVM 168 项、`flutter analyze`、Android Kotlin SDK35 直接类型检查、资产核验均通过；未进行真机触摸/窗口/chroot/外部 Harness 互通验收。
- APK：`/sdcard/Download/DSH-Go/Dragonbone-1.0.0-test.55.1.apk`，195692187 字节，SHA-256 `fc34ee6694b88a88217c5594f548f505af11efdf0b56d45542b0fde06da0b5d1`；ZIP CRC、固定证书和包内 motion/Ubuntu 资产通过。未自动安装。
- 限制：权限子页截图改版尚未完成；真正 3D 骨骼不在当前版本；`.artifacts/` 仅本地缓存。

## 2026-12-24：大肥鱼真帧动作与本机测试构建（进行中）

- 用户确认将素材按 CC BY-NC-SA 4.0 公开提交并用于 GitHub CI 测试构建；已更新 README、D-014、双方 NOTICE 与工作状态，移除“仅本地、不进仓库”的旧口径。
- 本地 APK 继续受隔离 Android 35/36 SDK 安装和 build-tools 校验阻断，无 APK 产物；转为 GitHub Actions 同签名测试流程。素材及所有本机改动会在提交前重新执行 Flutter 全量、桌宠 JVM 与 Kotlin 类型检查。
- 已完成 9 类动作的无声逐帧转换：`idle`、`walk`、`wave`（映射摸摸）、`feed`、`play`、`stretch`、`drag`、`working`、`celebrate`，共 203 帧、约 2.96 MB；每帧无损透明 WebP。原生任务状态改为尝试 `working`/`celebrate` 真帧动作，互动时长跟随动画总长，无素材时继续回退旧三视图。Flutter 全量 360 项、分析无问题；桌宠 JVM 168 项、Android 35 全量 Kotlin 类型检查通过。素材清单确认 9 类/203 个唯一透明 RGBA WebP 帧，`git diff --check` 通过。
- 用户追加移植上游动作、手脚更灵活并构建一版。核对上游角色 CC BY-NC-SA 4.0 与保留署名约定，仅取无声 GIF 预览帧，保留本机源码与旧静态回退；准备本地 Android 构建环境，不推送或安装。

## 2026-12-24：宠物小窝与任务动作（本地完成）

- 最终 Flutter 全量 358 项、桌宠 JVM 168 项（新增动作策略 6 项）、静态分析、SDK35 全量 Kotlin 类型检查及差异检查通过。预览是测试渲染，不是真机截图；未发包、安装或运行真机。
- 原生已接线专注、成功轻跳和失败轻缩；分离悬浮窗口与角色变形。SDK35 首轮手工类型检查的 SDK 路径错误，定位实际缓存后改正并通过；增加过渡连续性后复验。
- 已在 Flutter 渲染中复核深色小窝与真实角色/图标；提取页面内容以减小结构改动的缩进差异，准备最后回归。
- Flutter 全量 358 项、静态分析通过；测试渲染首图未等到实际 512 像素素材变体，且未加载图标字体，补齐后重新渲染，不把首图当成 UI 截图交付。
- 修订后的 Flutter 桌宠设置/学习定向 42 项通过，包含放大文字下可达性、导航不会冲掉外观草稿和原导入流程；开始预览渲染、静态分析与全量测试。
- Flutter 定向首轮 37 过 5 失败：旧位置的导入/恢复按钮不在测试视口，新增导航断言按文本命中不稳，调整后复测。
- 小窝 UI 已把摸摸、喂食与玩耍移到角色预览，加入角色库、活动与学习跳转；角色导入、滑杆和确认流程继续复用，准备验证窄屏与草稿保留。
- 按用户要求将桌宠体验置顶，复核 `main` / `427925d` 及既有未提交差异。重整设置页并补原生任务动作；不引入上游受单独授权的动画，不安装或发布。

## 2026-12-24：项目经验首版（本地完成）

- 最终分析、格式检查、全量 Flutter 357 项、Web 构建及差异检查通过；未发包或真机执行。
- 全量验证首轮在分析阶段停止：两处异步完成后的 `if (mounted)` 缺花括号，已修正并复跑。
- 修正后的任务与书签定向 18 项通过；更新用户说明与 D-012，准备全量 Flutter 与 Web 构建。
- 定向首轮 16 过 2 失败：两个任务页用例未看到书签读取/写入。移除跨页面永久缓存的空队列 Future，只保留在途写入屏障，准备复测。
- 已接入成功结果的「记住项目」、列表重查及确认移除，存储最多八个规范相对路径。开始验证写入、拒绝、重启读取、容量上限和批准前不运行。
- 复核 `main` / `427925d` 与本机变更，保留原有代码。把可撤销的项目经验做成固定 Git 检查的本机项目书签：仅可从成功结果显式保存，不自动执行、外发或写入模型记忆。

## 2026-12-24：本机任务与大肥鱼联动（本地完成）

- 最终 Flutter 定向 16 项、完整 351 项通过，分析无问题；JVM 162 项与 SDK35 原生 Kotlin 类型检查、AAPT2 Android 资源链接通过。未执行真实 Root/chroot、未生成、安装或推送发布 APK。
- 静态复跑通过。全量首轮未接原生桥接的用例仍未得到回执，改用显式 `MissingPluginException` 模拟并待复跑。检查内置 Ubuntu 归档确认不含 Git，新增预览和缺依赖提示；不自动安装。Android Kotlin 直接类型检查首轮缺少 Flutter embedding 的 AndroidX Lifecycle 间接依赖，补 classpath 后复验。
- 静态检查首轮发现模拟任务桥回调缺少显式空返回，已补；完整回归待复跑。
- JVM 桌宠 162 项通过（8 项学习新增）；Flutter 定向首轮 75 过 1 失败，缺少原生学习桥接的测试收到空回执而非预期文案，补空回执降级后复测。状态光环用前景绘制，不更改角色裁切轮廓。
- 本机 Git 定向 12 项通过：目录、预览拒绝、冲突、完成与停止均走原执行器；已增加对不受信仓库配置的防御检查，不把 chroot 当安全沙箱。Android 8.0+ 原创自适应启动图标通过 SDK 35 资源编译/链接，旧系统保留 PNG。任务状态光环、设置学习入口与轻量行为偏好已接线，准备定向、完整 Flutter 和 JVM 验证。
- 接手时 `task_activity.dart` 已有未提交的 Git 入口，保留并补验证；桌宠只消费任务状态，经验仅保存非敏感摘要，视觉参照 Harness 的状态/动作反馈，不复制插件素材或改 Harness 配置。

## 2026-12-24：本机 Git 检查首版（进行中）

- 继续时保留 chroot 修复与 ACP 离线草稿。首版只新增用户主动发起的固定 Git 检查，复用已有任务历史、终止和 chroot 确认，不改桌宠渲染、不接引擎。
- 定向测试首轮未编译：Flutter `Finder` 没有 `.single`，已改用 `tester.widget` 检查唯一匹配，准备复测。
- 复测任务面板 9 项通过；随后为固定 Git 检查禁用传输协议和交互凭据提示，准备再跑完整分析、测试及 Web 构建。
- 本批完成：项目检查经确认走共享控制器、沿用停止和历史显示；格式检查、静态分析、完整 Flutter 344 项、Web 构建、差异检查均通过。未做 Android 构建或设备验证。

## 2026-12-24：产品方向与 Harness 接入调研

- 实查运行版本 0.3.0-rc.2 的 ACP profile、协议实现与默认工具配置。确认候选支持 ACP v1 NDJSON stdio，但不是 Web 插件/界面同步接口；默认工具并不因客户端不声明权限而消失。建议桌宠与本机 Git 项目检查为主线，ACP 作为独立实验，不内嵌引擎。结论见 D-010；只更新交接文档，不修改代码或运行配置。

## 2026-12-24：ACP v1 离线协议验证（已完成）

- 格式检查、`git diff --check` 通过，静态分析无问题，完整 Flutter 测试 341 项全部通过。未启动引擎、未接入应用、未运行 Android 构建或真机验证；未提交、推送或安装。
- `acp_session.dart` 和 `acp_session_test.dart` 已写入，定向首轮 17 项通过，覆盖匹配会话文本、停止回执竞态、权限一律拒绝、断线/超时不重放及幂等销毁；记录 D-009，准备静态分析和全量 Flutter 测试。
- 读取交接与源码；实际 `main` / `427925d`，保留未提交 chroot 修复和 `.artifacts/`。按 ACP v1 初始化、会话和权限约定，使用注入的内存通道验证文本更新、停止、默认拒绝和断线不重放，不启动进程或连接引擎。

## 2026-12-23：本机开发任务与大肥鱼陪伴（进行中）

- 保留 `427925d` 后的挂载相关在途修改。独立实现 Git 与 Flutter 项目检查，逐步确认、无自动重放；项目经验仅记录验证通过的流程，第一次不保存原始输出。
- 找到大肥鱼互动参考 `luweiyabo/dsh-whale-pet`、`yanzwzz/dsh-whale-girl-pet` 和成长参考 `mochi-fish/dsh-fish`，不是同一款。目前只借鉴设计；上游部分 WebM 有独立的非商用素材条款，不并入 APK。

## 2026-12-23：chroot 设备挂载兼容性

- 21:41，最终 Flutter 分析无问题，完整 324 项通过；SDK 35 安装器和规则编译及 40 项 JVM 通过（含 chroot 14 项），保留两条既有 RootfsTarTest 形参名警告。D-008 和用户文档已同步。修复未推送、未实机验证，仅 #54 已交付。
- Flutter 定向 34 项通过。原生任务失败摘要不再断言用户命令已运行，保留标准错误；补缺少 mknod 时不挂载、命令失败保留退出码且不重放的脚本验证，准备全量测试。
- 替换设备准备逻辑后 `ChrootRulesTest` 12 项通过，包含模拟成功与失败清理。同步 Dart 只读探测、权限说明、清理清单和终端确认，准备重新验证。
- 修改前 `ChrootRulesTest` 12 项中 5 项失败：隔离 shell 以函数模拟设备 bind 报错，旧流程在 `/dev/null` 退出 1；另外覆盖临时设备准备失败、清理、挂载策略和只读探测。未实际调用 su、mount、mknod。
- 21:19，用户两张截图显示 `ls` 退出 1、`mount: losetup failed`。核对 `ChrootRules.buildWrapper` 与 [AOSP Toybox mount](https://android.googlesource.com/platform/external/toybox/+/refs/heads/main/toys/lsb/mount.c)：字符设备到普通文件不匹配其自动 bind 条件，`--bind` 也走选项解析；截图未提供具体 ROM 的实现版本。准备以独立 tmpfs 和四个固定节点代替单设备 bind，保留旧版清理。

## 2026-12-23：推送构建测试版

- 已下载 #54 原包并核对 `com.longu.ll` / `1.0.0-test.54.1` (54001)、固定证书、权限、ZIP 完整性和内置 Ubuntu 哈希，复制至下载目录复核一致。这是出现问题时的基线，不含下述修复。
- Android CI #54 第一次运行成功（5 分 24 秒）：Flutter 分析和测试、Android debug APK、原生测试、固定证书及权限校验、上传均通过。部分 Action 使用 Node 20 的弃用提示未影响本次结果。
- `git diff --cached --check` 通过，提交 `427925d` 共 38 个文件，`git push origin HEAD:refs/heads/main` 成功。按完整 SHA 核对 Android build [#54](https://github.com/waxf433/longu/actions/runs/51322686189) 已启动，等待结果。
- 19:37，用户明确要求推送构建一版。本地及远端 `main` 基线均为 `5850657`，最近成功构建 #53。按现有 Android 工作流只推送一次触发测试版，不额外触发 beta；排除本机缓存及签名材料。

## 2026-12-23：接手复核与 Harness 第一批

- 最终 `flutter build web --no-pub` 成功（含 Wasm dry run），`git diff --check` 通过。保持 `main` / `5850657`，未提交、推送或装包。Android 全应用编译与真机外部跳转未验；主机为外部入口，不是嵌入式引擎。

- 19:32，最终分析无问题，Flutter 全量 324 项通过（接手基线 301 项）。已核对本轮源码、补充长期开发日志和下一步离线协议测试建议。
- 19:31，终端卡与控制器 14 项复测通过，分析无问题，首轮 Web 构建成功（组合命令因之前分析和测试失败整体退出 1）。补安装标记类型异常时不自动安装、清理标记失败不误报已成功安装；准备最终全量和 Web 复跑。
- 合并全量首轮 322 过、1 失败：`terminal_card_test.dart:98` 执行列表为空。终端首次运行现在需要读历史，该测试未初始化 SharedPreferences 模拟，补与其他控制器测试相同的隔离偏好后复测；不跳过原断言。
- 合并首轮分析退出 1：`main.dart` 草稿返回保护和 `shortcut_plugins.dart` 确认移除分支两处 `curly_braces_in_flow_control_structures`，已补花括号，待复跑。
- 19:28，滚动后等待布局并断言可点击，UI 定向 40 项通过；本机插件定向 7 项通过。增加跨分片输出持久化前 URL 用户信息遮蔽，准备最终 analyze、全量测试和 Web 构建。
- 任务控制器与面板 17 项、主机白名单 JVM 2 项通过。`widget_test`、`chat_options_test` 各有一项在抽屉加长后点击设置未命中；测试改为先等待滚动布局并断言可点击，同时新增插件内容只追加到草稿的跨页回归。
- 19:25，聊天页空态、左侧最近会话、右侧任务和插件入口、主机选择页与原生目标白名单已写入。任务面板定向 6 项通过；准备编译原生路由及测试，随后合并本地指令并验证跨页面操作。
- 核实 DSH CLI 0.3.0-rc.2 MIT、SDK 与 Web 认证机制、DSH Go 2.1.2 的入口。任务面板初版和冷启动历史、取消竞态保护已写入，准备复测。原生端仅委托已有主机，不引入未知第三方执行代码。
- 19:21，安装失败重放与错误丢失已修复，Linux 管理器及页面 27 项通过。半移植采用本机跨会话任务面板、左侧最近会话与右侧工具入口；另核查冷启动任务历史与 DSH 主机入口。
- 用户追加 Harness 半移植：任务与工具记录、聊天和双侧栏、引擎与插件。采用真实数据，先查许可、运行边界与可用接口，不安装第三方代码。SDK 35 安装器及规则编译通过；新测 `failed warmup`、`concurrent page keeps` 修复前分别出现二次加载与错误提示丢失，计划使用持久化尝试标记和进程内错误传递。
- 19:11，`main` / `5850657`，19 个已跟踪文件有在途修改，另有未跟踪交接文件、硬链接实现与测试及缓存。保留原工作区。源码确认右抽屉与 Ubuntu 首帧准备已经接入，权限子页未改。按交接先复跑 Flutter 全量与 Web 构建，随后检查失败重试。
- 19:13，接手基线 301 项 Flutter 测试全通过，Web 构建成功。检查发现自动安装只合并进行中的请求，失败后打开 Linux 页有重放风险；准备补跨管理器回归并复跑原生 JVM。SDK 配置目录仅见 API 23，需另核 API 35。
- 19:15，桌宠 154 项、rootfs/硬链接/chroot/root 34 项 JVM 测试通过，`RootfsTarTest` 两处形参命名警告；内置归档 SHA-256 与固定值一致。找到独立 Android 35 平台缓存，准备直接类型检查。

## 2026-12-23：右抽屉会话信息 UI（已实现）

- 用户提供 DSH 右侧会话信息面板截图，希望在 Dragonbone 右抽屉复用功能/信息组织，并反馈当前面板过于紧凑。
- 实现已落地：放宽面板上限、独立会话统计卡和更舒展设置行；对话、模型、调用选项、权限、Linux、宠物和设置均走 Dragonbone 真实入口。
- 不复制 DSH 源码或交互实现；不添加 Dragonbone 尚无的插件管理、计划模式、Agent/主机切换等假入口。
- 已完成代码改动和定向 UI 测试。
- 已将右抽屉宽度调整为 90%/最大 460dp，高度 92%/最大 840dp；替换为会话消息/会话数统计卡和加大行高的模型、对话、思考、权限、Linux、桌宠、设置入口。移除无实际执行器的计划/后台/子代理预览项。
- `flutter analyze` 无问题；`test/home_panels_test.dart` 19 项通过，覆盖新面板、左右开合、安全区、多屏幕尺寸与滚动。
- 全量 Flutter `test --no-pub -r compact` 301 项通过；`flutter analyze` 无问题；`flutter build web` 成功；`git diff --check` 通过。旧入口测试现已滚动到新面板的设置项后再进入。

## 2026-12-23：test.53.1 后续本地修复（进行中）

### 已改文件与摘要

- `RootfsInstaller.kt`、`HardLinkFallback.kt`、`RootfsTarTest.kt`：处理 Android app-data 上硬链接被 EACCES/EPERM 拒绝；普通文件 no-follow 读取、独占创建、精确复制、权限保留和 rootfs 总预算限制。
- `linux_settings.dart`、`linux_settings_test.dart`：移除第二张 Ubuntu rootfs 卡片；状态卡显示准备/安装/失败/重试；Git 工具默认折叠。
- `main.dart`、`chat_screen_test.dart`、`chat_tool_test.dart`：帧级合并流式 token；停止、错误、dispose 冲刷 pending；工具执行结果在发送模型前再次确认。
- `FloatingPetService.kt`：避免每个动画帧重复写入相同 transform/translation 属性。
- `README.md`、`docs/root-chroot.md`、`DEVELOPMENT_LOG.md`：同步实际限制、工具结果确认和 rootfs 说明。
- `AGENTS.md` 与本目录五份交接文档：建立可跨会话恢复的工作规则、需求、状态、日志和决策记录。

### 已执行验证

- `flutter test --no-pub test/chat_screen_test.dart test/chat_tool_test.dart -r expanded`：17 项通过。
- `flutter test --no-pub test/linux_settings_test.dart --reporter compact`：10 项通过。
- `bash android/app/src/test/run-pet-pack-tests.sh .artifacts/dragonbone-sprout-directional.zip`：154 项通过（前一批基线）。
- 协作者报告 Rootfs fallback 15/15、官方 Ubuntu 归档两条硬链接的两种拒绝路径、SDK35 类型检查通过；主代理待复跑。

### 失败与未解决

- 全量 Flutter 在早期帧合并版本失败 5 项聊天测试，原因是中断前 pending 文本未同步进入 `_partial`；后续已加入同步冲刷和 burst 断线回归，完整套件尚未重跑。
- 真实 Android 设备仍未验证 rootfs 安装、chroot、悬浮窗、桌宠帧率和系统回收。
- 3D 骨骼/手脚/摆手不在本批次实现范围。

## 2026-12-23：test.53.1 基线

- 提交 `5850657` / CI #53 已构建同签名 `Dragonbone-1.0.0-test.53.1.apk`；293 项 Flutter、154 项原生 pet 测试通过，包内 Ubuntu 归档已核对大小和 SHA-256。该 APK 对应旧基线，不包含本页“进行中”的后续改动。
