# 龙骨 · Dragonbone

面向 Android ARM64 Root 手机的独立 AI 桌宠，由 Flutter 和 Kotlin 构建。当前包含龙骨首页、自定义图片外观、悬浮桌宠自由活动与本地互动、在线模型协议配置、流式聊天与本地文本会话恢复、手动语音输入和回复朗读、人格与记忆设置。

## 架构

- Flutter：桌宠首页、在线模型设置与对话、人格和记忆设置、Linux 环境和权限界面。
- Kotlin：Android 悬浮窗入口和生命周期；后续承接前台麦克风服务及 Root/Sui 桥接。
- API Key 使用 Android Keystore 支持的安全存储；模型地址、型号和人格资料保存在本机偏好中。最近一段对话的文字保存在本机，可恢复和清空；图片附件只在页面内存中保留。
- 已接入 OpenAI Chat Completions 兼容、Anthropic Messages、Google Gemini generateContent 和 Ollama 原生 `/api/chat` 协议，并支持多渠道保存和切换。OpenAI 兼容协议可用于实现兼容 API 的 DeepSeek、Qwen 等服务；具体参数支持仍由服务商决定。
- 聊天可附带图片；支持的视觉模型由服务端型号决定。图片只在当前会话内存中保留，并随请求发送至用户配置的服务端。
- 尚未实现语音唤醒、Root shell、chroot 或自动文件挂载。
- Android 悬浮窗由用户点击后请求系统“显示在其他应用上层”授权；网页预览不提供该能力。

## 分阶段计划

1. **A · 当前**：独立 Android 工程、龙骨首页、悬浮桌宠基础入口。
2. **B**：扩充模型供应商能力、流式输出、语音唤醒和独立会话管理。
3. **C**：KernelSU 检测、权限界面和最小 Root broker。
4. **D**：ARM64 Linux rootfs 校验安装、受控 chroot、Git 和终端任务。
5. **E–G**：手动挂载边界、可选 Sui/Shizuku 手机工具、角色包导入。
6. **H**：真机验证、诊断、性能优化和清理。

## 开发运行

需要 Flutter 3.47.7、Android SDK、Java 17 和 Android ARM64 设备。Android 安装包：

```sh
flutter run -d <android-device-id>
flutter build apk --release
```

桌面/网页预览可用于检查 Flutter 首页；它不等于 Android 悬浮窗或 Root 功能已验证。

## 数据、权限与恢复

模型渠道地址、型号和名称、人格名字/性格/称呼/长期记忆保存在本机偏好。每个渠道的 API Key 独立保存在 Android 安全存储；Android 备份已关闭，避免恢复加密偏好后缺少原 Keystore 密钥。最近一段聊天的文字、图片数量和回复中断状态保存在独立的 `chat.history.v1` 偏好，最多 200 条、512 KiB，超限从最旧的完整回合开始裁剪；单回合过大时报告保存失败并保留原记录。聊天附件的原图和 base64 不落盘，恢复时明确提示未保存，不作为图片重新发送。聊天页可确认清空当前会话，保留草稿、模型、人格与记忆。自定义宠物图片单独保存在 App 私有文件 `pet_custom.png`，外观、位置和互动计数保存在独立的 `pet_appearance` 偏好；更换图片或恢复默认不删除人格、渠道与长期记忆。关闭 App 服务会移除悬浮窗。系统授权页由 Android 管理，可在系统“特殊应用权限”中撤销。尚未实现 Linux rootfs、挂载项和数据导出。

## 宠物与悬浮互动

首页“外观与互动”可从系统相册选择 PNG/JPEG/WebP/GIF 图片，在本地预览确认后导入；GIF 当前只导入静态帧。文件上限 10 MB，原生层校验解码并规范化为最长边 512 像素的 PNG；无效图片保留旧外观。可恢复默认图片、调节 48–128 dp 大小、选择完整显示或填满裁切。

悬浮宠物使用自有轻量行为引擎，在可用屏幕内自主停留、走动、跳跃和短暂飞行，碰到边界转向或落地；不做边缘吸附。拖动期间暂停自主动作，松手可轻抛。关闭“自由活动”后仍可拖动和互动。单击摸摸、双击玩耍；长按菜单默认关闭，开启后提供摸摸、喂食、进入聊天和关闭。摸摸/喂食反馈为本机预设互动，并非自动向模型发送的 AI 回复。

运动使用独立时间步推进，包含起步加速、刹车减速、空中阻力、重力、平滑飞行转向与衰减落地回弹。拖动取消不会额外施加投掷；触摸、菜单和屏幕关闭时暂停，恢复后不追赶长时间停顿。运动窗口保留小数位置以改善低速移动的平滑度。

“外观与互动”（或设置 → 悬浮桌宠）可将目标运动帧率设为 15–120 Hz，默认 60 Hz，支持整数自定义及 30/60/90/120 快捷档位，保存后实时生效。运动调度与屏幕刷新同步，实际更新率受屏幕、系统调度和性能限制，选择120并不保证设备输出120；较高帧率增加耗电。静止和暂停时降低调度频率。目标帧率控制位置刷新，不改变角色包的帧持续时间或物理速度；低帧数素材不会凭空变成120帧动画。

“动画角色包”使用项目自有的 ZIP 格式：根目录 `pet.json` 描述名称、作者、许可和动作帧图片，导入前显示元数据、动作映射与预览，用户确认后激活。缺作者或许可显示“未注明”；不执行包内脚本，不解析 Shimeji XML。待机、走路、跳跃、落地、飞行、拖动、摸摸、喂食和玩耍可分别配置帧，未提供的动作回退到待机。详细结构、大小限制和原创小芽龙示例生成方式见 [角色包格式](docs/pet-pack-format.md)。

角色包在私有目录暂存，校验失败或取消不替换现有角色；移除动画包恢复之前的单张图片或默认图。重新导入单张图片或恢复默认图会退出动画包，普通大小/显示/互动开关设置保留角色包。资源读取限制 ZIP 体积、展开体积、条目数、帧数和图像大小，并拒绝路径穿越、重复路径与未知文件。动画缓存有内存上限，运动与帧播放使用各自的时间间隔。

屏幕关闭时同时暂停运动与角色帧时钟，不排队读取新帧；亮屏后继续当前动作，不补播熄屏期间的帧。暂停自由活动只关闭位移，亮屏的待机动画仍可播放。

悬浮活动、手势、旋转/多窗口、系统权限撤销以及后台驻留需要 Android 真机验证。服务没有永久驻留保证，系统停止后由用户重新启用，不循环重启。当前快捷聊天进入独立聊天页；手动语音输入与朗读位于聊天页，悬浮气泡流式回复和后台语音唤醒尚未接入。

## 手动语音输入与回复朗读

聊天页麦克风按钮每次先说明识别服务可能联网，并在确认后打开系统可见的语音识别界面。识别结果只追加到输入草稿，不覆盖已输入文字，也不会自动发送给在线模型；取消时保留原草稿。龙骨不直接录音、不申请 `RECORD_AUDIO`，不保存音频文件；系统识别服务的权限、网络和数据处理由该服务管理，`EXTRA_PREFER_OFFLINE` 只是离线偏好，不保证识别离线。设备未安装系统识别服务时提示不可用，不自动下载安装。

模型文字回复提供手动朗读/停止，使用系统 TTS 中已安装且标记为无需网络的中文语音；缺少可用离线中文语音时明确报错，不拉起安装或下载，不自动改用联网语音。系统 TTS 引擎可能由第三方提供，离线标记不等于对引擎网络行为的系统级保证。较长回复按安全字符边界分段，每段完成才继续；不会朗读尚在生成的 token。开始输入语音、发送消息、清空会话、离开聊天页或应用退后台时停止朗读。启动已接受、正在朗读与完成使用真实引擎事件区分，迟到回调不得恢复已停止的朗读。

本阶段不包含唤醒词检测、后台麦克风服务、悬浮字幕或自动朗读。系统识别及 TTS 可用性、中文语音、音频焦点、取消、锁屏和 Activity 生命周期需要 Android 真机验证；网页预览只显示不可用说明。

## 在线模型协议

设置 → 在线模型统一显示已保存渠道；点击“添加渠道”，在同一填写页选择协议并填写渠道名称、Base URL、模型名称和密钥，无需预先进入协议分类。取消添加不创建渠道；已有渠道保留独立配置和密钥。也可读取服务端模型列表或直接手动填写型号。已支持：

添加/编辑页将渠道名称放在最上方，使用圆角描边输入框、卡片和按钮。读取模型后可多选或全选本次返回的列表，再统一添加到同一渠道；取消选择不会改动已有模型。已添加模型去重保存，可选择当前模型并移除不需要的条目，手动输入的型号也会在保存时加入。一个渠道共用一份地址、协议和密钥，聊天只使用其当前模型。模型列表保存在 `model.profiles` 的 `models` 字段；旧版单个 `model` 自动兼容，无需重新填写密钥。部分服务端提供分页，当前全选仅针对本次读取返回的型号，不保证遍历服务商的全部分页。

- **OpenAI 兼容**：`/chat/completions` 与 `/models`，Bearer Key；可连接 OpenAI 及兼容服务（例如 DeepSeek、Qwen、Moonshot，具体以服务商 API 兼容范围为准）。
- **Anthropic Messages**：`/v1/messages` 与 `/v1/models`，`x-api-key` 和 `anthropic-version`。
- **Google Gemini**：`/models/{model}:generateContent` 与 `/models`，`x-goog-api-key`。
- **Ollama**：`/api/chat` 与 `/api/tags`，本地服务可不填 Key，Ollama Cloud 可填 Bearer Key。

四种协议支持流式文字：OpenAI 兼容、Anthropic、Gemini 使用 SSE，Ollama 使用 NDJSON。回复逐步显示，可停止生成；中止或断线时保留已收到的部分并标记中断，尚未收到正文的失败/停止恢复图文草稿。离开聊天页会取消请求并保存已有文字。不会在流式失败后自动重试整包请求。图片按各自格式传入；实际看图能力和流式支持取决于服务商和所选模型，真实连接仍需配置凭据后验证。工具调用尚未接入。Ollama 运行在手机本机时填写 `127.0.0.1:11434`；远端 Ollama 应填写手机可访问的局域网地址，并自行配置服务端网络访问。

每个阶段应先增加针对性测试，再运行静态检查与构建，并在交付记录命令和结果。KernelSU、Root chroot、后台唤醒、悬浮窗与 Sui 能力需要在对应真机上验证；模拟器/网页预览不能代替真机结论。模型协议请求已做本地 UI/适配测试，真实服务商凭据、网络和具体模型仍需用户自行配置后验证。

## 构建环境

项目使用 Flutter 3.47.7、Java 17、Android Gradle Plugin 9.1.0、Kotlin 2.4.0、Gradle 9.3.1 和 Android API 36。Linux/macOS/Windows 构建机还需要安装与主机系统匹配的 Android SDK Command-line Tools、API 36、Build Tools 36.0.0，并设置 `ANDROID_HOME`。本仓库不提交 SDK、JDK 或本地 `android/local.properties`。

`.github/workflows/android.yml` 固定 Flutter 3.47.7 与 Java 17，并在 GitHub Actions 安装 API 36 / Build Tools 36.0.0，运行检查和测试。代码 push 时产出 debug APK；PR 只验证构建，不提供私钥或分发安装包。另可手动触发 Beta build，每周一北京时间 20:00（UTC 12:00）自动生成 release-mode Beta APK artifact。

从固定签名基线开始，所有 CI 分发的测试版和 Beta 版共用包名 `com.longu.ll` 和专用持久密钥。CI 通过 `DRAGONBONE_KEYSTORE_BASE64`、`DRAGONBONE_KEYSTORE_PASSWORD` 两个仓库 Secret 恢复密钥，缺失时构建失败，不生成随机签名的替代安装包；上传前核对证书 SHA-256 为 `613953e72be3caa5d247cd468dbc6ab3c216104b8b9fb7ca45de8a1b0a182762`。私钥不提交到 Git，维护者需要保留独立的安全备份。

每次 CI 构建的测试版本名为 `1.0.0-test.<run_number>.<run_attempt>`，Beta 为 `1.0.0-beta.<run_number>.<run_attempt>`；Android `versionCode = run_number * 1000 + run_attempt`。重试同一次构建也递增；后续更新始终使用较新运行号的产物，不重新发布旧运行号的包。同包名、同签名的较新版可覆盖更新，保留模型渠道、密钥、人格、长期记忆与已保存的文本会话。固定签名之前的临时调试包签名不同，不能直接覆盖，本流程不会卸载应用或清空其数据。聊天图片和未发送草稿仍只存于页面内存。

本地生成可分发包需设置 `DRAGONBONE_KEYSTORE_PATH` 和 `DRAGONBONE_KEYSTORE_PASSWORD`，同时显式传入递增的 `--build-name` / `--build-number` 及同值的 `--dart-define=DRAGONBONE_VERSION_NAME=...`、`--dart-define=DRAGONBONE_BUILD_NUMBER=...`，供“关于”页显示。CI 已自动同步这些值。不带签名环境变量的本地 debug 包仅用于开发，不能替代 CI 固定签名包；release 构建缺少固定签名时会报错。

```sh
flutter doctor -v
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```

Ubuntu 手机 proot 环境可以装 Java 17 和 Ubuntu 提供的 ARM64 SDK 基础工具，但官方最新 SDK 管理器入口和 Google build-tools 面向 x86_64，Ubuntu SDK 平台最高为 API 23；Flutter 3.47.7 要求 API 36。这个设备不能直接运行完整 Android 打包工具链。推荐通过上述 GitHub Actions x86_64 runner 构建 APK；本机仍能运行 Flutter 分析、widget 测试和 Web 预览。

## 开源依赖评估

- [libsu](https://github.com/topjohnwu/libsu)：Apache-2.0，提供 Root shell 与 Root service API；适合后续 KernelSU Root broker 阶段。加入前应保留许可证、版权声明和上游 NOTICE（如所用版本提供）。本阶段没有引入，因为首屏没有 Root 功能。
- [Shizuku API](https://github.com/RikkaApps/Shizuku-API)：MIT，提供 Shizuku/Sui binder 和权限 API；适合后续可选系统操作通道。需保留 MIT 版权与许可文本，并按文档分别展示 shell/ADB 与 Root 身份。当前没有引入，因为 Sui/Shizuku 在阶段 F。

没有复制第三方应用源码或外部角色素材。当前首屏以 ColorOS 常见的宽松圆角卡片、浅色渐层和紧凑状态标签为视觉参考，组件、文案和图标排布均为本项目实现；未使用 OPPO/ColorOS 商标、专有字体或界面资源。
