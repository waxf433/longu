# 开发批次记录

## 2026-12-23：推送构建测试版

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
