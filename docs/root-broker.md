# Root broker（阶段 C）

## 目标与范围

阶段 C 只接入 **KernelSU 用户授权 `su` 通道的检测与最小受控接口**，为后续 Root 工具、Linux chroot 初始化和权限确认打基础。当前不提供任意 Root shell、文件访问、应用管理或系统设置修改。

Root 与 Sui/Shizuku 是两个独立通道。Sui/Shizuku 在阶段 F 接入；Root 已授权不会自动启用 Sui，Sui 已授权也不会被当作 Root，任何通道失败后都不会自动切换到另一通道重放。

## 组件

| 层 | 文件 | 职责 |
| --- | --- | --- |
| Flutter 模型/通道 | `lib/settings/root_settings.dart` | 解析环境与检查结果、展示状态、显示确认对话框；Root 通道只调用两个固定方法 |
| Flutter 页面 | `RootSettingsScreen`（设置 → 权限管理 → 管理 Root / Sui） | 设备/管理器信息、Root 检查入口与结果、Sui 与边界说明 |
| Kotlin broker | `android/app/src/main/kotlin/com/longu/ll/RootBridge.kt` | MethodChannel `com.longu.ll/root`；无 Root 环境读取；单次固定只读 `su` 检查 |
| Kotlin 规则 | `RootRules.kt` | 纯 Kotlin：固定命令、管理器列表、结果分类、输出清理与截断 |
| 接入 | `MainActivity.kt`、`AndroidManifest.xml` | 创建/销毁 broker；声明管理器包可见性查询 |

### 通道方法

- `getEnvironment`：不需要 Root。返回 Android 版本/API、ABI、内核版本、应用 UID、四个 Root 管理器包是否安装及版本、固定检查命令和超时时间。使用 `PackageManager.getPackageInfo` 和 manifest 的 `<queries><package .../></queries>` 查询包可见性。
- `probeRootIdentity`：不接受任何参数。每次由用户点击并在确认对话框同意后调用；启动固定命令 `su -c 'id -u; uname -m'`，单次执行，最长等待 60 秒。

Flutter 无法传入命令、路径、shell 参数或文件；聊天模型和在线 Provider 也无法调用此通道。检查结果只存在于当前页面内存，不写入偏好、日志、会话或模型上下文。

## 检查流程与结果

1. 打开设置 → 权限管理 → 管理 Root / Sui，读取无 Root 环境信息；不会请求 `su`。
2. 点击“检查 Root 授权”，先显示确认对话框，列出完整命令、最长等待时间、Root 管理器可能弹出的授权请求，以及不读写文件/系统设置、不联网、不发送给模型的影响说明。
3. 用户确认后才调用 `probeRootIdentity`。一次只允许一个检查；正在运行时按钮禁用，并发调用返回 `probe_busy`。
4. 结果分类：
   - `granted`：退出码 0 且 `id -u` 返回 0。
   - `notRoot`：退出码 0 但 UID 不是 0。
   - `denied`：`su` 返回非 0 退出码（未授权或命令失败）。
   - `unavailable`：无法启动 `su`（不存在或被系统拒绝）。
   - `timeout`：60 秒内未返回退出状态，结果未知；不会自动重试。
   - `error`：无退出状态或输出无法解析，结果未知。
5. 输出去除控制字符并截断到 400 字符后仅在页面显示。原始异常信息不直接展示。

结果未知时页面提示先查看 Root 管理器中的授权提示，再由用户手动重新发起；不会自动重发、循环请求或切换 Root 管理器。

## 权限边界与安全约定

- 没有“始终允许 Root”开关；每次检查都是新的用户动作。
- Root broker 只暴露上述两个方法；未来新增 Root 操作必须逐个加入允许列表，并在执行前展示目标 App/文件/路径、读写范围、完整命令或可读描述及预期影响。
- 不读取 `/data`、系统目录、应用私有数据、凭据或屏幕内容；当前检查不访问文件系统。
- 不自动改写 Android 启动项、系统分区、KernelSU 配置或安装模块。
- chroot 不是安全边界；当前尚未接入 chroot。接入后默认不挂载 Android 用户目录，仅挂载最小伪文件系统并逐项列出。
- 结果不确定或超时后不自动重试可能有副作用的操作。
- Root 管理器包检测仅作提示：管理器可能隐藏或更名；检测到应用不代表已授权，未检测到也不代表设备没有 Root。

## 数据与错误恢复

- 环境信息与检查结果不持久化，离开页面即丢弃；不涉及清除/导出数据。
- 启动失败、被拒绝、超时分别显示真实状态；不会伪报成功。
- 应用销毁时销毁 broker 并结束正在运行的检查进程；不保留后台 Root 服务。
- 缺少原生通道（如网页预览）时页面显示“Root 检测需要在 Android 应用中使用”并禁用检查按钮。

## 测试与验证

- Flutter：`test/root_settings_test.dart` 覆盖结果解析、环境加载不触发 Root、确认后才检查、取消不检查、超时/未知不自动重试、通道缺失、检查中禁用、忙碌错误和大字号窄屏无溢出。
- 原生：`android/app/src/test/kotlin/com/longu/ll/RootRulesTest.kt` 覆盖 UID 分类、拒绝、超时、非 Root、不可解析、输出清理/截断、不可用、管理器列表和固定命令。
- 本机在无完整 Android SDK 的情况下，用缓存的 Kotlin 编译器和 Android API 23 `android.jar` + Flutter 通道桩编译过 `RootRules.kt`、`RootBridge.kt`，并单独运行 `RootRulesTest`；完整 Android 编译、原生单测与 APK 由 GitHub Actions 执行。

## 仍需真机验证

- KernelSU 的授权弹窗、允许、拒绝、超时和取消行为。
- KernelSU Next、APatch、Magisk 的包名/包可见性与授权行为。
- `su` 在 PATH 中的实际位置、UID 输出格式、`uname -m` 与设备 ABI 的对应关系。
- Android 11+ 包可见性查询是否返回预期结果；管理器隐藏/随机包名时的表现。
- 超时后进程是否被结束、Root 管理器是否仍显示未决授权提示。
- 与阶段 D 的 chroot 初始化如何共享 broker，以及降权与能力限制的实际可行性。

以上均为真机验证事项；模拟器、网页预览和本地 JVM 测试不能代替真实设备结论。

## 尚未实现

- 任意 Root shell、文件读写、应用管理、系统设置、启动项、模块安装。
- Sui/Shizuku（阶段 F）。
- Linux rootfs 下载/校验、chroot 启动与降权（阶段 D）。
- 手动挂载项管理与路径边界（阶段 E）。
- 后台语音唤醒与持续麦克风服务（阶段 B 未完成部分）。
