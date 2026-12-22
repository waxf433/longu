# 本机 Linux 环境与 chroot（阶段 D）

分支：`feat/root-chroot`（基于主分支阶段 C 提交 `4d24e3e`）。本阶段在应用私有目录内管理 ARM64 Alpine rootfs，并通过受控 Root 包装脚本启动最小挂载的 chroot；模型工具调用尚未接入，当前通过 Linux 环境页手动运行终端与 Git 操作。

## 组件

| 层 | 文件 | 职责 |
| --- | --- | --- |
| rootfs 目录信息 | `lib/linux_environment.dart` | 固定 Alpine 3.25.1 aarch64 元数据（URL/大小/SHA-256）、环境/状态模型、MethodChannel `com.longu.ll/linux`、HTTP 断点续传下载器、rootfs 管理器 |
| 终端任务 | `lib/linux_tasks.dart` | 任务状态、事件流、取消与结果未知处理、工作目录与命令校验、风险识别、任务记录持久化、Git 命令构造与 URL 凭据脱敏 |
| 设置界面 | `lib/linux_settings.dart` | 环境/占用、下载/暂停/继续/更新/卸载确认、chroot 检查/清理、手动终端、Git 工具、任务记录与边界说明 |
| 原生桥接 | `android/app/src/main/kotlin/com/longu/ll/LinuxBridge.kt` | rootfs 环境/安装/卸载、chroot 支持检查、清理、启动任务、输出事件、取消 |
| rootfs 安装器 | `RootfsInstaller.kt` | SHA-256 校验、tar 解压到临时目录、用户与 DNS 配置、原子切换、卸载、占用统计 |
| tar 解析 | `RootfsTar.kt` | 纯 JVM 流式 tar/PAX/GNU 长名解析、路径与 symlink 穿越防护、条目/大小限制 |
| chroot 规则 | `ChrootRules.kt` | 固定支持检查命令、shell 单引号转义、工作目录限制、最小挂载包装脚本、清理脚本 |

## rootfs 来源与下载

- 固定版本：Alpine Linux minirootfs **3.25.1 / aarch64**。
- 地址：`https://dl-cdn.alpinelinux.org/alpine/v3.25/releases/aarch64/alpine-minirootfs-3.25.1-aarch64.tar.gz`。
- 压缩大小：4,048,131 字节（约 3.9 MiB）。
- SHA-256：`ec3045bc27d4fdb0a6f4405f7f8a71058477832225c03f853f062e949d442964`（来自 Alpine 官方 `latest-releases.yaml`，开发时核对过 HTTP 长度与发布日期）。
- 下载前在确认框展示来源、文件、大小、校验值和影响；下载支持暂停/继续，续传使用 HTTP `Range`；服务端忽略 Range 时从头重写，返回大小与目录不一致时失败。
- 下载文件在 `files/linux/downloads/`。原生安装器再次计算 SHA-256，失败则删除坏文件并保留原有环境。
- rootfs 解压到 `files/linux/rootfs/`，项目目录独立在 `files/linux/projects/`，因此更新/重装 rootfs 不会删除用户项目。
- 安装/更新使用临时目录，成功后原子切换；失败清理临时目录并恢复旧目录。
- 卸载前列出将删除的 rootfs、下载缓存与可选的项目目录；默认保留项目，需勾选才会删除；不会删除对话、人格、记忆、模型配置或 Root 授权。

## rootfs 解压安全

- 拒绝绝对路径、`..`、NUL、过长路径、超过 20,000 个条目、超过 512 MiB 总量或 256 MiB 单文件。
- 拒绝经由已创建 symlink 的后续路径写入，拒绝覆盖已存在的 symlink，拒绝指向不存在/越界目标的 hardlink。
- 归档中的设备节点/FIFO 不创建；运行时只绑定 `/dev/null`、`/dev/zero`、`/dev/random`、`/dev/urandom`。
- 仅应用 tar 的权限位（`0777`），不设置 setuid/setgid/sticky；目录保留属主读写执行以便解压。
- 只接受 Alpine rootfs（要求 `bin/busybox` 与 `etc/alpine-release`）。
- 安装时写入 `dragon` 用户（UID/GID 为应用 UID）与 `/etc/resolv.conf`；不会修改 Android 系统文件。

## chroot 启动与降权

启动前通过 `su` 运行固定支持检查（UID、架构、`command -v chroot/mount/umount`），需要用户确认。每次任务运行前再次显示完整命令、工作目录、挂载与风险并确认。

Root 仅用于：

1. 卸载应用自己的已知 chroot 挂载点（残留清理）。
2. 挂载最小伪文件系统与项目目录。
3. `chroot` 启动并调用 rootfs 内的 BusyBox `su` 降权。

挂载清单：

| 挂载 | 类型 | 用途 |
| --- | --- | --- |
| `<rootfs>/proc` | procfs | 进程/系统信息，许多开发工具需要 |
| `<rootfs>/tmp` | tmpfs（64 MiB，1777） | 临时文件 |
| `<rootfs>/dev/null` 等 4 项 | 单设备 bind | 最小设备节点；不挂载整个 Android `/dev` |
| `<rootfs>/home/dragon/projects` | bind，读写 | 绑定应用私有项目目录，rootfs 更新时保留 |

不挂载 Android 用户目录、`/data`、`/storage`、系统目录或设备全量节点。阶段 E 才提供用户逐项手动添加的 Android 路径挂载。

命令在 chroot 内以 `dragon`（应用 UID）运行，不保留 Root 身份。包装脚本在退出时卸载上述挂载点；取消/异常后可用“清理挂载”固定脚本清理。chroot 不是安全沙箱：`/proc` 仍可能暴露进程信息，应用 UID 可访问本应用私有数据；配置错误或内核漏洞可能影响主机。无法确认降权或挂载能力时应报告限制，而不是宣称已隔离。

## 终端任务与 Git 工具

- 任务状态：运行中、成功、失败、已取消、结果未知；显示命令、工作目录、退出码、输出、标准错误、是否经过 Root（启动 chroot 经过 Root；命令以应用 UID 运行）、挂载项。
- 取消：只发送取消请求；最终状态以任务事件为准；无法确认时显示结果未知且不自动重试。开始失败、超时、取消均不自动重放。
- 工作目录限制：必须相对于 `/home/dragon/projects`，拒绝绝对路径、`..`、NUL；Dart 与原生双重校验。
- 风险提示：删除、重定向覆盖、覆盖/格式化、移动/复制、递归权限修改、包安装、系统配置、Git 写操作、网络访问、提权/挂载尝试。提示只是 UI 辅助，真正的边界是每次确认与原生执行器。
- Git 工具：状态、差异、暂存差异、日志、分支、远程、新建/切换分支、提交、推送、新建项目。提交使用 `git add -A && git commit`，确认框会说明暂存全部改动；推送前必须先“查看远程”，确认框显示远程目标。
- 输出中的 URL 用户信息在显示/保存前脱敏为 `***`；不要把令牌放进命令或远程 URL。任务记录保存在独立偏好 `linux.tasks.v1`（最多 20 条，存储输出截断到 4000/2000 字符），不写入人格/对话/长期记忆，也不会自动发送给模型；可清空。
- 模型工具调用尚未接入；当前通过 Linux 环境页手动发起。`LinuxTaskController` 的状态/取消/风险接口可供后续工具调用复用。

## 数据位置与错误恢复

- `files/linux/rootfs/`：解压后的 Alpine rootfs；元数据在 `rootfs/etc/dragonbone-rootfs.properties`。
- `files/linux/projects/`：用户项目，rootfs 更新保留。
- `files/linux/downloads/`：rootfs 下载缓存/未完成下载（暂停或网络失败后保留，用于续传）。
- `SharedPreferences` 的 `linux.tasks.v1`：最近任务记录（独立于对话/人格/记忆）。
- rootfs 下载失败、校验失败、空间不足或解压失败时保留原有 rootfs；任务失败/取消不修改 rootfs。
- 安装时写入 `/etc/resolv.conf`：优先读取 Android `net.dns1-4`，取不到时使用 `1.1.1.1` / `8.8.8.8`；chroot 共享手机网络，可在 rootfs 内修改该文件。

## 验证记录

- 本地 Flutter：`dart format`、`flutter analyze`、`flutter test`（全量 222 项通过，含本阶段新增 8 个 Linux 页面测试、17 个环境/任务测试）。
- 本地原生纯逻辑：用缓存的 Kotlin 编译器与 JUnit 运行 `RootfsTarTest`、`ChrootRulesTest`（19 项通过）；`RootRulesTest` 9 项通过。
- 本地原生语法：用 Android API 23 `android.jar` + Flutter 通道桩编译 `RootRules`、`RootBridge`、`RootfsTar`、`ChrootRules`、`RootfsInstaller`、`LinuxBridge`；`MainActivity` 的完整 Android 编译由 CI 执行。
- 分支 CI：`feat/root-chroot` 推送后的 GitHub Actions 结果见最终交付记录；真实设备尚未连接，未在真机执行 chroot 或安装 rootfs。

## 真机验证清单

- KernelSU/其他管理器下 `mount`、`umount`、`chroot` 是否被 SELinux 或挂载命名空间允许。
- BusyBox `su -s /bin/sh dragon -c` 是否按预期降权，命令是否以应用 UID 运行。
- `/proc` 挂载的实际可见范围；应用 UID 在 rootfs/项目目录内的读写权限。
- `/etc/passwd` 中 `dragon` 的用户名/UID 解析、`/etc/group`、`/bin/busybox` 是否存在。
- Android 各版本的 `getprop net.dns1-4`、网络/DNS 可用性；`/etc/resolv.conf` 写入是否足够。
- 取消/异常后挂载是否清理；`/proc/mounts` 是否反映应用命名空间内的挂载；卸载/更新前清理是否必要。
- rootfs 解压 symlink/权限行为、空间不足、校验失败、下载中断续传。
- 真实 rootfs 的首次下载/安装/更新/卸载，以及 `apk add` 等包管理器行为（仅影响 rootfs）。
- chroot 共享网络与 Git 远程操作、凭据配置与脱敏。

## 尚未实现

- 模型工具调用（当前为手动终端/Git 页面）。
- Android 用户目录手动挂载与路径边界（阶段 E）。
- Sui/Shizuku（阶段 F）。
- 后台语音唤醒、持续麦克风服务。
- 数据导出、rootfs 包签名/多发行版支持、rootfs 内软件安装的专门 UI（目前可在终端运行 `apk add`）。
