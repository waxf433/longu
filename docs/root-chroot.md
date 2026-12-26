# 本机 Linux 环境与 chroot（阶段 D）

应用在私有目录内管理 ARM64 **Ubuntu Base 24.04.5** rootfs，通过受控 Root 包装脚本启动最小挂载的 chroot；命令以应用 UID 运行（`setpriv` 降权 + `env -i`）。聊天中的 `linux_run` 先确认执行，再单独确认是否发送结果。主页右栏的「状态卡片」页和 Linux 环境页共用现有环境接口与任务控制器。

## 组件

| 层 | 文件 | 职责 |
| --- | --- | --- |
| rootfs 目录信息 | `lib/linux/linux_environment.dart` | 固定 Ubuntu Base 24.04.5 arm64 元数据（URL/大小/SHA-256）、内置归档准备与安装状态机、环境/状态模型、MethodChannel `com.longu.ll/linux`、兼容的 HTTP 断点续传下载器、rootfs 管理器 |
| 终端任务 | `lib/linux/linux_tasks.dart` | 任务状态、事件流、取消与结果未知处理、工作目录与命令校验、风险识别、任务记录持久化、Git 命令构造与 URL 凭据脱敏 |
| 设置界面 | `lib/linux/linux_settings.dart` | 环境/占用、内置归档准备/安装/更新/卸载确认（自定义 release 保留下载暂停/继续）、chroot 检查/清理、手动终端、Git 工具、任务记录与边界说明 |
| 卡片装配与管理 | `lib/home/status_cards_screen.dart` | 按已保存的布局挂载运行状态、模型、chroot、终端和桌宠卡片 |
| 环境状态卡 | `lib/linux/chroot_status_card.dart` | 读取 Linux 环境与任务快照、刷新、打开 Linux 环境页 |
| 终端卡片 | `lib/linux/terminal_card.dart`、`lib/linux/terminal_ui.dart` | 命令/工作目录输入、确认运行、取消、共享输出与交互控件 |
| 工具协议 | `lib/linux/linux_agent_tools.dart` | 模型 `linux_run` 文本工具块解析、结果构造（截断）与系统提示 |
| 原生桥接 | `android/app/src/main/kotlin/com/longu/ll/LinuxBridge.kt` | rootfs 环境/安装/卸载、chroot 支持检查、清理、启动任务、输出事件、取消、当前任务状态 |
| rootfs 安装器 | `RootfsInstaller.kt` | SHA-256 校验、tar 解压到临时目录、Ubuntu 校验、用户与 DNS 配置、原子切换、卸载、占用统计 |
| tar 解析 | `RootfsTar.kt` | 纯 JVM 流式 tar/PAX/GNU 长名解析、路径与 symlink 穿越防护、条目/大小限制 |
| chroot 规则 | `ChrootRules.kt` | 固定支持检查命令、shell 单引号转义、工作目录限制、最小挂载与 setpriv 降权包装脚本、清理脚本 |

## rootfs 来源与自动准备

- 固定版本：Ubuntu Base **24.04.5 / arm64**（Ubuntu 24.04 LTS point release）。
- 地址：`https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release/ubuntu-base-24.04.5-base-arm64.tar.gz`。
- 压缩大小：29,936,675 字节（约 28.5 MiB）。
- SHA-256：`a91d5a93010193712d346d761372b7c9db6dfcf093893161c64ca107f05914f2`（来自 Ubuntu 官方 `SHA256SUMS`；下载后本地核对一致）。
- 默认发行版把上述官方归档随 APK 内置（`assets/ubuntu/ubuntu-base-24.04.5-base-arm64.tar.gz`）。引导完成或已引导启动后，主界面首帧后自动将内置归档准备到 `files/linux/downloads/` 并安装，无需联网；Linux 页共享进行中的安装。失败或结果未知时，重新打开页面或重启不会自动重放，请核对状态后在页面手动重试。
- 归档准备前校验内置资源大小与发布信息，原生安装器再次计算 SHA-256；失败则删除坏文件并保留原有环境。卸载后会记住不自动重装，仍可手动安装。
- 非内置自定义 release 的测试/兼容路径仍保留 HTTP 断点续传与暂停/继续逻辑（`Range`）；默认发行版不再走网络下载。
- 准备归档在 `files/linux/downloads/`。安装/更新要求至少 256 MiB 额外可用空间；使用临时目录，成功后原子切换；失败清理临时目录并恢复旧目录。
- rootfs 解压到 `files/linux/rootfs/`，项目目录独立在 `files/linux/projects/`，因此更新/重装 rootfs 不会删除用户项目。
- 卸载前列出将删除的 rootfs、准备缓存与可选的项目目录；默认保留项目，需勾选才会删除；不会删除对话、人格、记忆、模型配置或 Root 授权。

## rootfs 解压安全

- 拒绝绝对路径、`..`、NUL、过长路径、超过 20,000 个条目、超过 512 MiB 总量或 256 MiB 单文件；归档最大 128 MiB。
- 拒绝经由已创建 symlink 的后续路径写入，拒绝覆盖已存在的 symlink，拒绝指向不存在/越界目标的 hardlink。
- 归档中的设备节点/FIFO 不创建；普通命令运行时在临时 `/dev` 中只创建 `null`、`zero`、`random`、`urandom`。手动交互的差异见挂载清单。
- 仅应用 tar 的权限位（`0777`），不设置 setuid/setgid/sticky（Ubuntu 的 `/usr/bin/su`、`/usr/bin/passwd` 等 setuid 位会被去掉）；目录保留属主读写执行以便解压。
- 只接受 Ubuntu Base（要求 `bin/bash` 与 `etc/os-release` 含 Ubuntu）；`bin -> usr/bin` 等符号链接按相对目标解析。
- 安装时写入 `dragon` 用户（UID/GID 为应用 UID，shell `/bin/bash`）、`/etc/group` 与 `/etc/resolv.conf`（若原文件是符号链接先删除再写普通文件）；不会修改 Android 系统文件。
- 真实 Ubuntu Base 24.04.5 arm64 归档（3413 条）已用 `RootfsTar` 实际解压：655 目录、2562 文件、194 symlink、2 hardlink；`bin/bash`、`bin/sh -> dash`、`usr/bin/setpriv`、`usr/bin/env`、`etc/os-release`（Ubuntu 24.04.5 LTS）均存在。宿主机 chroot 内验证了 `setpriv --version`、`/bin/sh`、`env` 可用。

## chroot 启动与降权

可通过 `su` 运行固定只读检查（UID、架构、`chroot/mount/umount/mknod` 路径），需要用户确认。找到工具不代表系统允许挂载或创建设备。每次任务运行前再次显示完整命令、工作目录、挂载与风险并确认。

Root 仅用于：

1. 卸载应用自己的已知 chroot 挂载点（残留清理）。
2. 挂载最小伪文件系统与项目目录。
3. `chroot` 启动并调用 rootfs 内的 `/usr/bin/setpriv` 降权。

降权命令形如：

```sh
chroot "$ROOTFS" /usr/bin/setpriv --reuid <应用UID> --regid <应用GID> \
  --clear-groups --no-new-privs \
  /usr/bin/env -i HOME=/home/dragon \
  PATH=/home/dragon/.local/node/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
  TERM=dumb LANG=C.UTF-8 /bin/sh -c '<cd 工作目录并执行用户命令>'
```

应用 UID/GID 由原生层读取；若无效（≤0）则拒绝启动，绝不以 Root 身份执行用户命令。`--no-new-privs` 禁止通过 setuid 程序重新获得权限；从 Root 切换到应用 UID 时 capabilities 被丢弃。当前不主动设置 `--bounding-set`，真机需确认实际能力集。

挂载清单：

| 挂载 | 类型 | 用途 |
| --- | --- | --- |
| `<rootfs>/proc` | procfs | 进程/系统信息，许多开发工具需要 |
| `<rootfs>/tmp` | tmpfs（64 MiB，1777） | 临时文件 |
| `<rootfs>/dev` | tmpfs（1 MiB，0755，nosuid、noexec、dev） | 默认创建 null、zero、random、urandom；仅手动 PTY 另建 tty 和指向 `pts/ptmx` 的 ptmx 链接，不挂载宿主 `/dev` |
| `<rootfs>/dev/pts` | devpts（newinstance，仅手动 PTY） | 私有终端，挂载失败即停止，不回退到宿主终端 |
| `<rootfs>/home/dragon/projects` | bind，读写 | 绑定应用私有项目目录，rootfs 更新时保留 |

不挂载 Android 用户目录、`/data`、`/storage`、系统目录或设备全量节点。阶段 E 才提供用户逐项手动添加的 Android 路径挂载。

#54 的单设备绑定在部分 Android 上可能触发 `losetup`。新版不走该路径，退出和手动清理仍会尝试卸载旧版残留绑定，再卸载临时 `/dev`。准备失败时请查看标准错误中的具体步骤；不会切换为 Root 执行用户命令，也不会自动重试。无需为此重新解压 Ubuntu。

命令在 chroot 内以应用 UID 运行，不保留 Root 身份。包装脚本在退出时卸载上述挂载点；取消/异常后可用“清理挂载”固定脚本清理。chroot 不是安全沙箱：`/proc` 仍可能暴露进程信息，应用 UID 可访问本应用私有数据；配置错误或内核漏洞可能影响主机。无法确认降权或挂载能力时应报告限制，而不是宣称已隔离。

## 终端任务与 Git 工具

- Linux 页和终端卡片默认只执行单次命令。需要交互时手动开启 **手动 PTY 模式**，核对额外挂载和完整命令后运行。快捷命令只填草稿，不会自动执行。模型和 Git 工具始终使用非交互模式。
- PTY 的发送按钮按原文写入，需要回车时在文本中输入换行。Ctrl+C / Ctrl+D 只发送控制字符，不等同于确认进程已退出。只在当前会话接受输入，每次最多 4096 个 UTF-16 单元、不含 NUL。写入结果未知时先检查终端，不自动补发。龙骨任务历史不保存交互命令和输出；程序自身仍可能回显或记录，**不要输入密码或令牌**。
- 输出预览会清理部分控制码并限制显示长度。复制按钮将点击时保留的原文写入系统剪贴板，包含原始控制码，不能还原任务已截断的内容。平台未及时应答时提示结果未知，不自动重试。
- 任务状态：运行中、成功、失败、已取消、结果未知；显示命令、工作目录、退出码、输出、标准错误、是否经过 Root（启动 chroot 经过 Root；命令以应用 UID 运行）、挂载项。
- 取消：只发送取消请求；最终状态以任务事件为准；无法确认时显示结果未知且不自动重试。开始失败、超时、取消均不自动重放。
- 工作目录限制：必须相对于 `/home/dragon/projects`，拒绝绝对路径、`..`、NUL；Dart 与原生双重校验。
- 风险提示：删除、重定向覆盖、覆盖/格式化、移动/复制、递归权限修改、包安装、系统配置、Git 写操作、网络访问、提权/挂载尝试。提示只是 UI 辅助，真正的边界是每次确认与原生执行器。
- Git 工具：状态、差异、暂存差异、日志、分支、远程、新建/切换分支、提交、推送、新建项目。提交使用 `git add -A && git commit`，确认框会说明暂存全部改动；推送前必须先“查看远程”，确认框显示远程目标。
- 输出中的 URL 用户信息在显示/保存前脱敏为 `***`；不要把令牌放进命令或远程 URL。任务记录保存在独立偏好 `linux.tasks.v1`（最多 20 条，存储输出截断到 4000/2000 字符），不写入人格/对话/长期记忆，也不会自动发送给模型；可清空。
- 模型工具调用：`ChatScreen._send` 在系统提示中附带 `linuxToolPrompt`；模型输出 `[[DRAGONBONE_TOOL]]` JSON（`linux_run`、`command`、`working_directory`）后，本地解析、校验工作目录，弹出执行确认框（命令、工作目录、Root 仅用于挂载/chroot、挂载清单与风险）；允许后通过共享 `LinuxTaskController` 执行。完成后再弹出独立的数据发送确认，显示接收模型服务域名和完整工具结果。用户同意后结果才以 `[[DRAGONBONE_TOOL_RESULT]]` 发送给模型继续回答；保留本机或关闭确认框时，不向模型发送结果并结束本轮工具循环；拒绝执行时不运行命令，仅返回固定 denied 状态。每次命令和每份实际结果均独立确认，最多 4 轮，取消/结果未知不自动重试，无效工具块报错而不执行。该协议基于文本，不依赖各厂商原生 function calling；模型实际是否遵循提示取决于模型能力。

**“仅发送本次”的范围：** 工具结果只附在紧接着的一次模型请求中。如果模型继续申请命令，下一次同意发送时只附新的结果；拒绝执行时只附拒绝状态，不再附加前一份结果。已发送的内容仍可能被模型引用。若启动期间事件过多，无法可靠还原输出开头，应用会提示并隐藏本次输出；无法确认是否已结束时显示“结果未知”，不会自动重试。

## 主页右栏 → 状态卡片：chroot 与终端

左栏仅用于搜索和切换会话。左滑打开右侧「会话信息」，点「状态卡片」才会进入卡片页；若未显示所需卡片，点「添加或管理卡片」勾选后保存布局。也可以直接从右栏进入「Linux 环境」。

**切换任务时如何处理确认：** 聊天、终端卡片和 Linux 页共用一个任务控制器。停止聊天只请求停止这个聊天回合启动的任务，不会按命令文本查找其它任务。执行确认期间如果换了控制器，旧确认不再执行命令。结果确认期间如果手动启动了另一个任务，即使命令和目录完全相同，之前的“仅发送本次”也不再生效，聊天会提示未发送。需要再次处理时请核对当前任务，不会自动重跑。

`ChrootStatusCard` 通过 `LinuxBridge.getEnvironment` 读取 Ubuntu rootfs 安装情况、版本、占用、项目数量、下载缓存、可用存储、架构和任务快照，支持手动刷新。卡片不会挂载任何 Android 目录。

`TerminalCard` 提供命令/工作目录输入、运行确认、取消任务和当前任务状态/退出码/输出。它与 Linux 环境页、模型工具调用共用 `LinuxTaskHub`（同一 `LinuxTaskController` 和原生事件流）。两张卡片均可展开后点「打开 Linux 环境」，返回时回到卡片页。手动终端的输出不会自动发给模型。模型工具的结果仅在用户逐次同意后回传，不写入人格或长期记忆。

## 数据位置与错误恢复

- `files/linux/rootfs/`：解压后的 Ubuntu Base rootfs；元数据在 `rootfs/etc/dragonbone-rootfs.properties`。
- `files/linux/projects/`：用户项目，rootfs 更新保留。
- `files/linux/downloads/`：rootfs 下载缓存/未完成下载（暂停或网络失败后保留，用于续传）。
- `SharedPreferences` 的 `linux.tasks.v1`：最近任务记录（独立于对话/人格/记忆）。
- rootfs 下载失败、校验失败、空间不足或解压失败时保留原有 rootfs；任务失败/取消不修改 rootfs。
- 安装时写入 `/etc/resolv.conf`：优先读取 Android `net.dns1-4`，取不到时使用 `1.1.1.1` / `8.8.8.8`；chroot 共享手机网络，可在 rootfs 内修改该文件。
- Ubuntu Base 自带 bash、apt、coreutils、util-linux（setpriv/env）等；Git、Python、Node 和编译工具可在 rootfs 内通过 apt 按需安装。真实设备上以应用 UID 运行 apt/dpkg 的权限行为需验证；阶段 D 未自动预装这些包。

## 验证记录

- 本地 Flutter：`dart format`、`flutter analyze`、`flutter test`（全量 242 项通过，含 `test/chroot_status_card_test.dart`、`test/terminal_card_test.dart`、`test/linux_agent_tools_test.dart`、`test/chat_tool_test.dart` 与 Sui 授权测试）。
- 本地原生纯逻辑：缓存 Kotlin 编译器 + JUnit 运行 `RootfsTarTest`(10) + `ChrootRulesTest`(10) = 20 项通过；`RootRulesTest` 9 项通过。
- 本地原生语法：Android API 23 `android.jar` + Flutter 通道桩编译 `RootRules`、`RootBridge`、`RootfsTar`、`ChrootRules`、`RootfsInstaller`、`LinuxBridge`、`SuiBridge`（配合 Shizuku API 13.1.5 classes.jar）通过；`MainActivity` 完整 Android 编译与依赖解析由 CI 执行。
- 真实 Ubuntu Base 24.04.5 arm64 归档已用 `RootfsTar` 解压并在宿主机 chroot 验证 `setpriv --version`、`/bin/sh`、`env` 路径可用；未在 Android 真机安装或运行。
- 分支 CI 结果与 APK 交付版本见共享长期日志与最终交付记录；真实设备尚未连接，未在真机执行 chroot、Ubuntu rootfs 安装或 apt 安装。

## 真机验证清单

- 使用包含本地终端批次的验签包，分别确认每项操作；桌宠测试包 #58 不含这些改动。检查两处终端与聊天是否展示同一任务状态，停止聊天后新任务是否不受影响。取消或关闭结果确认后不应出现携带结果的新请求，下一轮聊天也不应自动带入该输出。只用无敏感信息的测试数据。
- KernelSU/其他管理器下 `mount`、`umount`、`chroot` 是否被 SELinux 或挂载命名空间允许。
- `/usr/bin/setpriv --reuid/--regid --clear-groups --no-new-privs` 是否按预期降权，命令是否以应用 UID 运行、capabilities 是否清空。
- `/proc` 挂载的实际可见范围；应用 UID 在 rootfs/项目目录内的读写权限。
- Ubuntu 的 `/etc/passwd`/`/etc/group`、`/bin/bash`、`/bin/sh -> dash`、`/usr/bin/env`、`/usr/bin/setpriv` 是否存在；`/etc/resolv.conf` 写入是否正确。
- Android 各版本的 `getprop net.dns1-4`、网络/DNS 可用性。
- 取消/异常后挂载是否清理；`/proc/mounts` 是否反映应用命名空间内的挂载；卸载/更新前清理是否必要。
- Ubuntu rootfs 解压 symlink/权限、setuid 位剥离后的 su/passwd 行为、空间不足、校验失败、下载中断续传。
- 真实 rootfs 首次下载/安装/更新/卸载，以及 `apt-get`/`dpkg` 以应用 UID 运行的行为（仅影响 rootfs）。
- chroot 共享网络与 Git 远程操作、凭据配置与脱敏；状态页 chroot 卡片在真实任务运行/完成时的刷新显示。

## 尚未实现

- Android 用户目录手动挂载与路径边界（阶段 E）。
- Sui/Shizuku 系统操作（阶段 F 仅接入授权申请与状态查询，见 `docs/sui-shizuku.md`）。
- 后台语音唤醒、持续麦克风服务。
- 数据导出、多发行版支持、rootfs 内软件安装的专门 UI（当前可在终端运行 apt）。
