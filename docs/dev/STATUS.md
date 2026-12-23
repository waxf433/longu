# 当前开发状态

最近更新时间：2026-12-23 19:37（Asia/Shanghai）

分支：`main`；推送前本机与远端基线一致：`585065768d1b412fd6ce6a1e1f3698e989dbef39`（CI #53）。

用户已授权推送构建一版。准备提交代码、测试与文档，保留 `.artifacts/` 在本机；由 push 触发固定签名 Android 测试包，结果以对应提交的 CI 为准，不自动安装。

## 当前目标

Harness 半移植第一批：龙骨本机聊天、任务记录、可安装的快捷指令包，加上通往外部 Harness 主机的入口。没有把外部导航当作已连接的引擎；未改当前 DSH 配置。

## 已完成或已写入代码

- 新对话提供最近会话、任务、指令库与会话面板。左侧读取当前会话快照，使用已有切换流程；右侧增加任务、指令和主机入口。输入区闪电按钮只追加草稿，不发送。
- `TaskActivityScreen` 共享 `LinuxTaskController`，显示本机跨会话任务及历史。停止前确认并核对任务，合并重复取消，避免迟到回执覆盖完成事件；首次执行前读取历史，写入前遮蔽 URL 用户信息（不是通用敏感内容过滤器）。
- `ShortcutPluginsScreen` 支持可选内置模板和粘贴龙骨 v1 JSON；完整预览、确认安装、拒绝同 ID 覆盖、确认移除。格式和限制见 README。不是 DSH 代码插件加载器。
- `HarnessHostsScreen` / `HarnessDestinations` 仅在点击后打开 DSH Go 固定页面或外部浏览器裸根地址。网页配对、市场和索引安装审批留在主机。未安装插件、未导入凭据、未探测地址。
- 内置 Ubuntu 尝试前写布尔标记，失败或结果未知不再自动安装，原始错误仅在进程内保留；成功安装清标记。损坏的偏好不作为授权依据。
- 桌宠 pivot 修复、左右/顶部吸附和边界运动已在前一批完成；原生 pet 测试曾通过 154 项。
- 设置首页已改为分组简洁行；Root/Sui 入口保留在权限管理；在线模型页保留自定义渠道和默认模型逻辑。
- Linux 页面已移除重复 Ubuntu rootfs 卡片，Git 工具默认折叠；相关定向 Linux UI 测试通过。
- `RootfsInstaller` 对 EACCES/EPERM 硬链接增加 no-follow、独占创建、复制预算和模式保留；`HardLinkFallback` 与测试文件已在工作区。
- 聊天流式 token 改为 scheduler 帧合并；停止、错误和 dispose 路径会冲刷待显示缓冲。聊天/工具定向测试已通过。
- 模型 Linux 工具结果已增加“执行后、发送给模型前”的第二次确认；拒绝或关闭只保留本机并停止工具循环。
- `DragonboneApp` 已在引导完成和已引导启动后通过首帧回调调用 `warmBundledLinuxRootfs`；Linux 页另建管理器。
- 右抽屉会话信息页已替换掉计划/进度/后台/子代理预览项；会话统计卡读取本地会话数、当前会话消息数与绑定模型。
- 抽屉宽高已改为 90%/最大460dp 和 92%/最大840dp，加入真实模型/会话/调用选项/权限/Linux/桌宠/设置入口；标题为“会话信息”，支持内部滚动。

## 未完成部分

- 权限子页仍为原有 `SettingsPageFrame` / `SettingsGroup`，该文件相对 HEAD 无改动；未确认截图改版。
- 龙骨聊天尚不能由 Harness 直接驱动。引擎原生会话、插件工具调用和事件同步未实现，须另建隔离的运行时、双向通道及逐次审批；见 D-007。未编译完整 Android 应用或实测外部跳转、配对、插件安装。

## 最近验证

- 最终 `flutter analyze --no-pub` 无问题，`flutter test --no-pub -r expanded` **324 项通过**，`flutter build web --no-pub` 成功，`git diff --check` 通过。接手基线 301 项和 Web 成功。定向：Linux 环境与设置 27 项、任务控制器与面板 17 项、终端卡与控制器 14 项、主机/抽屉/聊天/首页 40 项、快捷指令 7 项通过，集合有重叠。
- JVM：桌宠 154、rootfs/硬链接/chroot/root 34、主机目标白名单 2 项通过；内置归档 SHA-256 匹配。SDK 35 直接编译 `RootfsInstaller`、`RootfsTar`、`HardLinkFallback`、`ChrootRules`、`RootRules` 通过，不含 FlutterActivity。
- 官方 Ubuntu 两条硬链接的两种拒绝路径为前轮模拟结果，不替代 Android 实测。
- 尚未真机验证：首次后台安装、rootfs 解压、chroot、悬浮窗回收、系统栏和动画手感。

## 阻塞与复现

- 新增 Ubuntu 回归先复现二次加载与错误提示丢失；修复后通过。抽屉加长导致旧测试两次点击未命中，已等待布局并断言可点。合并首轮分析两处花括号提示已修；全量 322 过、1 失败（终端卡缺少偏好模拟），补模拟后定向通过。
- 之前流式文本合并引起 5 个中断/partial 测试失败；使用可取消 scheduler callback 并同步冲刷，接手基线全量已通过。
- Android rootfs 曾在硬链接处报 `link failed: EACCES (Permission denied)`；复现方式是 Android 应用目录安装官方 Ubuntu Base 归档。fallback 代码已写，设备复现尚未完成。
- 右抽屉首轮接线静态分析曾暴露重复 widget/语法错误，已移除并修复；最终 analyze 已通过。
- 全量测试首轮暴露两项旧 UI 断言不适配新抽屉，入口与标题测试已更新，相关定向用例通过。

## 下一步最小任务

1. 先做原生引擎适配的离线协议测试：候选为 ACP v1 `initialize`、`session/new`、`session/prompt`、`session/update`、`session/cancel`，覆盖拒绝授权、断线不重放和销毁。现有 `LinuxBridge.kt` 启动后即关闭 stdin，不能直接复用作长连接。没有结果外发确认前不开放工具执行。
2. 获得用户授权后走 Android CI 与真机验收：无/有 DSH Go 两种跳转、浏览器配对、无凭据传递、归档失败重启不重放、任务停止。固定签名包只由 CI 生成，禁止自动提交、推送或安装。

## 不能覆盖的改动

- 保留当前工作区所有未提交修改和 `.artifacts/` 缓存；不使用破坏性 Git 清理。
- 不记录或外发 API Key、Token、密码、私钥、真实设备敏感日志。
