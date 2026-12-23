# 龙骨 · Dragonbone

面向 Android ARM64 Root 手机的独立 AI 桌宠，由 Flutter 和 Kotlin 构建。当前包含龙骨首页、自定义图片与动画角色库、悬浮桌宠自由活动与本地互动、在线模型自定义渠道配置、流式聊天与独立会话、手动语音输入和回复朗读、人格与记忆设置、阶段 C 的 Root 检测，阶段 D 的 Ubuntu Base rootfs 内置自动准备/校验/安装、最小挂载 chroot、手动终端与 Git 工具、模型工具调用（linux_run，经用户确认后在 Ubuntu chroot 运行），以及阶段 F 起步的 Sui/Shizuku 授权申请。

## 架构

- Flutter：桌宠首页、在线模型设置与对话、人格和记忆设置、权限管理内的 Root/Sui（含 Sui/Shizuku 授权申请）、内置 Ubuntu Linux 环境、左侧抽屉 chroot 状态卡和权限界面。
- Kotlin：Android 悬浮窗入口和生命周期；阶段 C 的最小 Root broker；阶段 D 的 Linux bridge（rootfs 解压安装、最小挂载 chroot 启动与降权命令执行）；阶段 F 起步的 SuiBridge（Shizuku API 授权申请/状态，不执行系统操作）；后续承接前台麦克风服务及更多 Sui 工具。
- API Key 使用 Android Keystore 支持的安全存储；模型地址、型号和人格资料保存在本机偏好中。独立会话的文字保存在本机，可切换、恢复和清空；图片附件只在页面内存中保留。
- 已接入 OpenAI Chat Completions 兼容、Anthropic Messages、Google Gemini generateContent 和 Ollama 原生 `/api/chat` 协议，并支持多渠道保存和切换。OpenAI 兼容协议可用于实现兼容 API 的 DeepSeek、Qwen 等服务；具体参数支持仍由服务商决定。
- 聊天可附带图片；支持的视觉模型由服务端型号决定。图片只在当前会话内存中保留，并随请求发送至用户配置的服务端。
- 尚未实现语音唤醒、任意 Root shell 和 Android 用户目录挂载。Root 检测、chroot 环境与模型工具调用已接入，边界见下文。
- Android 悬浮窗在设置 → 权限管理中打开系统授权页。桌宠默认开启：已有授权时打开 App 自动显示，首次授权返回后自动显示；手动关闭会记住选择，不在恢复前台时强制重开。未授权时首页仅提示前往设置；网页预览不提供该能力。

## 分阶段计划

1. **A · 已完成**：独立 Android 工程、龙骨首页、悬浮桌宠基础入口。
2. **B · 部分完成**：多协议模型、流式输出、手动语音输入/朗读、人格与记忆、独立会话已接入；后台语音唤醒尚未实现。
3. **C · 已完成**：KernelSU/Root 管理器检测、Root 权限界面和最小受控 Root broker（仅固定只读检查）；任意 Root shell 与系统操作未开放。
4. **D · 当前**：ARM64 Ubuntu Base rootfs 内置自动准备/校验/安装/更新/卸载、最小挂载 chroot、降权终端任务与 Git 工具；左侧抽屉 chroot 状态卡和完整终端卡片已接入；模型工具调用（linux_run）已接入。
5. **E–G**：手动挂载边界、可选 Sui/Shizuku 手机工具（已接入授权申请与状态，系统操作未开放）、角色包导入。
6. **H**：真机验证、诊断、性能优化和清理。

## 开发运行

需要 Flutter 3.47.7、Android SDK、Java 17 和 Android ARM64 设备。Android 安装包：

```sh
flutter run -d <android-device-id>
flutter build apk --release
```

桌面/网页预览可用于检查 Flutter 首页；它不等于 Android 悬浮窗或 Root 功能已验证。

## 数据、权限与恢复

模型渠道地址、型号和名称、人格名字/性格/称呼/长期记忆保存在本机偏好。每个渠道的 API Key 独立保存在 Android 安全存储；Android 备份已关闭，避免恢复加密偏好后缺少原 Keystore 密钥。独立会话保存在 `chat.sessions.v2` 偏好：最多 50 个会话、总量 2 MiB，每个会话最多 200 条消息；超限按更新时间保留并报告保存失败，不静默丢弃当前会话。首次升级从旧的 `chat.history.v1` 无损迁移，旧键只在新记录写入成功后移除。会话记录包含消息文字、图片数量、中断状态、会话标题及当前会话的渠道/模型绑定；聊天附件的原图和 base64 不落盘，恢复时明确提示未保存，不作为图片重新发送。清除当前会话与清除长期记忆分开操作，保留草稿、模型、人格与记忆。自定义图片和动画存放于私有角色库，旧版 `pet_custom.png` 保留迁移；外观、位置和互动计数保存在独立的 `pet_appearance` 偏好，更换图片或恢复默认不删除人格、渠道与长期记忆。Root 检查结果在当前进程共享复用，不写入偏好、日志或模型上下文；应用不新增危险权限，manifest 增加对四个 Root 管理器包名的可见性查询与 ShizukuProvider（用于 Sui/Shizuku 授权；不申请危险权限）。Sui/Shizuku 授权状态由服务实时读取，不写入偏好。Linux 环境数据位于应用私有 `files/linux/`：`rootfs/`（解压后的 Ubuntu Base）、`projects/`（项目目录，更新 rootfs 保留）、`downloads/`（归档准备缓存）；元数据在 `rootfs/etc/dragonbone-rootfs.properties`。默认发行版将官方 Ubuntu Base ARM64 归档随 APK 提供，首次打开 Linux 环境自动解包并校验安装，无需手动下载或联网；卸载后记住选择，之后可手动重装。任务记录在独立偏好 `linux.tasks.v1`（最多 20 条，输出截断，URL 用户信息脱敏，可清空），不写入人格、对话或长期记忆。关闭 App 服务会移除悬浮窗。系统授权页由 Android 管理，可在系统“特殊应用权限”中撤销。尚未实现 Android 挂载项和数据导出。

## 宠物与悬浮互动

默认桌宠为社区二创 **DeepSeek 大肥鱼**，内置正面、侧面、背面三张透明PNG：待机正面、走路侧面、攀爬背面，配合龙骨随机运动。来源为 [1190fasheqi/dafeiyu-pet](https://github.com/1190fasheqi/dafeiyu-pet/tree/5b0e01856116bd2bae82df1f43c32faa5f056196) 的MIT版本，完整许可和素材来源随App分发，“关于→开源许可”可查。升级保留用户已选角色和旧自定义图片；“恢复默认”返回大肥鱼。应用图标、人格和模型配置不随默认角色改变；该形象不表示DeepSeek官方背书。

当前悬浮桌宠使用 2D 三视图/帧素材和龙骨自己的 2D 运动引擎，**不包含全身 3D 骨骼、独立手脚/摆手动作或真正 3D 引擎**；若后续接入 True 3D，需要带骨骼的模型资源与渲染器单独实现。

主页就是聊天页，底部输入框直接发送，向右拖出左侧状态详情，向左拖出右侧快捷功能；顶栏已移除两侧三条杠入口。两侧面板跟手拖动，松手后按距离和速度展开或收回。左抽屉底部保留紧凑宠物设置条，显示角色名和启用状态，点击进入宠物设置；主页不再摆放摸摸、喂食等互动按钮。右抽屉提供快捷功能、对话详情和独立会话切换；新对话不覆盖其他会话，每个会话可绑定模型。计划模式、进度、后台和子代理尚无执行器，仅显示真实空状态。状态卡片可移出、重新添加并保存布局，chroot状态和终端卡与Linux环境页共享任务状态。

设置总览、桌宠、人格、语音说明、权限管理及功能说明页统一使用圆角描边分组、输入框和按钮。Root/Sui 入口位于权限管理页，系统区只保留 Linux 环境与关于。在线模型页按自定义渠道列表展示：顶部显示渠道/可用模型数量，新对话默认卡片提供沿用上次/固定默认和当前模型切换，渠道行支持编辑/展开模型，底部提供添加渠道；不显示官方或订阅渠道。运行状态卡显示 Android 进程 PSS 内存、两次采样计算的 CPU 占用（单核为 100%，多核可超过 100%）及进程运行时间，前台可见时约每 3 秒刷新。模型状态区分已配置与实际连接检查，只有点击检查才读取用户配置服务的模型目录；目录可达不保证当前型号可完成推理。Linux 环境页管理内置 Ubuntu rootfs 与 chroot；首次打开自动准备，页面不会把本机宿主环境当作龙骨安装或启动的 chroot。系统权限介绍集中在设置，不在主页重复展示。

首页“外观与互动”可从系统相册选择 PNG/JPEG/WebP/GIF 图片，在本地预览确认后导入；GIF 当前只导入静态帧。文件上限 10 MB，原生层校验解码并规范化为最长边 512 像素的 PNG；无效图片保留旧外观。可恢复默认图片、调节 48–128 dp 大小、选择完整显示或填满裁切。

悬浮宠物使用自有轻量行为引擎，在可用屏幕内自主停留、走动、跳跃、贴边攀爬和短暂飞行，碰到边界转向或落地。拖动期间暂停自主动作，松手可轻抛；松手时宠物靠近左右屏幕边缘或顶部会吸附并开始攀爬，明显朝远离边缘方向甩出时保持抛出，不会被迫吸附。关闭“自由活动”后仍可拖动和互动。单击摸摸、双击玩耍；长按菜单默认关闭，开启后提供摸摸、喂食、进入聊天和关闭。摸摸/喂食反馈为本机预设互动，并非自动向模型发送的 AI 回复。

爬墙会先走到墙边再攀爬，不瞬移；到顶可横行、倒挂停留、转向或松手下落。左右和顶部吸附会优先固定到最近的已命中边缘，角落优先顶部；拖动落点距边缘约16dp内且未被向外甩出时吸附。动作权重、速度、停留、跳跃与飞行目标随机变化。活动区域扩展到屏幕顶部，避让导航栏；Android系统状态栏图标仍可能覆盖宠物，无法承诺盖在系统界面之上。不同刷新率采用同一固定时间步物理。

运动使用独立时间步推进，包含起步加速、刹车减速、空中阻力、重力、平滑飞行转向与衰减落地回弹。拖动取消不会额外施加投掷；触摸、菜单和屏幕关闭时暂停，恢复后不追赶长时间停顿。运动窗口保留小数位置以改善低速移动的平滑度。

“外观与互动”（或设置 → 悬浮桌宠）可将目标运动帧率设为 15–120 Hz，默认 60 Hz，支持整数自定义及 30/60/90/120 快捷档位，保存后实时生效。运动调度与屏幕刷新同步，实际更新率受屏幕、系统调度和性能限制，选择120并不保证设备输出120；较高帧率增加耗电。静止和暂停时降低调度频率。目标帧率控制位置刷新，不改变角色包的帧持续时间或物理速度；低帧数素材不会凭空变成120帧动画。

“动画角色包”支持 Dragonbone ZIP（根目录 `pet.json`）和 Shimeji ZIP（`conf/actions.xml` 与 `img/`，可带一层角色目录）。Shimeji 导入静态动作、动作引用、帧图片和以 60 Hz tick 标注的时长，映射到待机、走路、跳跃、下落、攀爬、拖动和玩耍；由龙骨自己的行为引擎驱动，不执行动态表达式、Java 插件或桌面窗口交互。导入前显示来源格式、元数据、动作映射、兼容提示与预览，确认后激活。未提供的动作回退到待机。宠物设置页同时显示当前角色、支持动作和导入状态。详细结构、大小限制和原创小芽龙示例生成方式见 [角色包格式](docs/pet-pack-format.md)。

角色包在私有目录暂存，校验失败或取消不替换现有角色；移除动画包恢复之前的单张图片或默认图。重新导入单张图片或恢复默认图会退出动画包，普通大小/显示/互动开关设置保留角色包。资源读取限制 ZIP 体积、展开体积、条目数、帧数和图像大小，并拒绝路径穿越、重复路径与未知文件。动画缓存有内存上限，运动与帧播放使用各自的时间间隔。

确认后的动画和单图保存到角色库，可随时切换，停用或恢复默认不会删除已存素材。角色库最多12个角色、累计128MiB；达到上限明确提示，删除需要单独确认。新增大肥鱼三视图PNG包和Codex v2图集适配，详细目录与兼容限制见角色包格式文档；不捆绑授权未明确的第三方角色图。

导入确认前可选择包内动作、切换左右朝向并播放/暂停，默认暂停；后台或离开预览后停止计时。预览使用等比96像素缩略图，每次最多前64帧，长动作显示截断提示，不影响导入后的完整动画。缩略图仅从暂存包读取，确认前不改变当前角色。

新导入的 Shimeji 静态 `ImageAnchor` 会将全部动作和左右图片按统一比例对齐到同一透明画布，避免不同图片尺寸造成帧间跳动。支持独立 `ImageRight` 右向PNG，按运动方向切换，转向不重播当前动作；缺省时继续使用 `Image` 镜像。缺锚点采用左图底部中心兼容策略并提示，再派生右图锚点。已保存的旧包保持原样，重新导入原 ZIP 才采用新对齐与双向素材；不执行 Look 动作或动态表达式。

屏幕关闭时同时暂停运动与角色帧时钟，不排队读取新帧；亮屏后继续当前动作，不补播熄屏期间的帧。暂停自由活动只关闭位移，亮屏的待机动画仍可播放。

桌宠使用specialUse前台服务及运行通知，通知可返回App或关闭桌宠，系统回收后使用START_STICKY恢复；用户关闭会记录状态，不自动重开，不提供开机自启。切换方向保留旧画面直到新图就绪，同代晚到帧可显示，避免清空和慢解码追帧导致不可见。翻转时显式设置水平/垂直轴心，避免 Android 只设置 `pivotY` 后把 `scaleX=-1` 的整张画面翻到独立窗口外；缩放、改大小和互动收缩都复用同一几何约束。Android厂商后台限制、强制停止、通知可见性和系统栏层级仍需真机验证，不能保证永久驻留。桌宠快捷聊天回到现有主页，后台语音唤醒尚未接入。

Root/Sui授权与Linux环境在当前进程复用真实结果，切页不重复弹授权或检查；手动刷新仍可用，授权撤销事件或实际操作失败会失效旧结果。Root冷启动保持未知而不自动运行su；Sui仅首次做非交互状态读取。Root已授权不等于chroot工具已验证。

## 手动语音输入与回复朗读

聊天页麦克风按钮每次先说明识别服务可能联网，并在确认后打开系统可见的语音识别界面。识别结果只追加到输入草稿，不覆盖已输入文字，也不会自动发送给在线模型；取消时保留原草稿。龙骨不直接录音、不申请 `RECORD_AUDIO`，不保存音频文件；系统识别服务的权限、网络和数据处理由该服务管理，`EXTRA_PREFER_OFFLINE` 只是离线偏好，不保证识别离线。设备未安装系统识别服务时提示不可用，不自动下载安装。

模型文字回复提供手动朗读/停止，使用系统 TTS 中已安装且标记为无需网络的中文语音；缺少可用离线中文语音时明确报错，不拉起安装或下载，不自动改用联网语音。系统 TTS 引擎可能由第三方提供，离线标记不等于对引擎网络行为的系统级保证。较长回复按安全字符边界分段，每段完成才继续；不会朗读尚在生成的 token。开始输入语音、发送消息、清空会话、离开聊天页或应用退后台时停止朗读。启动已接受、正在朗读与完成使用真实引擎事件区分，迟到回调不得恢复已停止的朗读。

顶栏电话按钮打开深色全屏 AI 语音对话页，包含大头像、会话计时、免提/听筒、说话与挂断。它是前台轮次式对话，不是拨打真实电话或持续实时监听：点说话打开系统识别（可能联网），识别后确认“发送并朗读”才按当前聊天设置请求模型；不携带输入框草稿或待发图片。完整回复使用现有离线中文 TTS 朗读。Android 使用通信音频输出请求内置扬声器/听筒，缺少设备或被占用会提示失败；仅选择图标不代表路由成功。挂断、离开和后台会停止朗读并释放输出设置，不自动恢复播放。不申请录音权限，新增普通权限 `MODIFY_AUDIO_SETTINGS` 用于输出路由。

本阶段不包含唤醒词检测、后台麦克风服务、悬浮字幕或普通文字聊天自动朗读。系统识别及 TTS 可用性、中文语音、音频焦点、实际听筒/免提切换、取消、锁屏和 Activity 生命周期需要 Android 真机验证；网页预览不提供这些原生能力。

## 在线模型协议

设置 → 在线模型 → 我的模型默认按渠道分组。点模型旁的菜单可以移动到自定义分组，留空恢复默认分组。设置页和聊天顶部的圆点选择同一个当前模型；同名模型仍按渠道区分，打开编辑页不会自动切换。切换后发送消息时，当前对话上下文也会发往所选服务。添加渠道时选择协议并填写名称、Base URL、模型和密钥，取消添加不创建渠道。

主页顶栏和右侧快捷区共用模型选择面板，支持按型号、分组、服务名和协议搜索，收起全部分组或按渠道查看。输入框的调用设置按钮直接显示当前模型；打开后按模型、思考模式和发送内容分组，并固定底部应用按钮。可调整思考模式，以及是否携带历史消息、人格与记忆；这些选项只用于当前聊天窗口。切换型号或渠道后思考模式恢复为跟随模型，默认不附加思考参数。支持的选项按协议与常见型号判断，实际以服务商的实现为准；若出现参数不兼容可恢复默认。

聊天生成时，可展开查看本次调用状态和用时。服务显式返回的思考详情或摘要与正文分开，默认折叠，只在当前窗口内保留有限长度，不参与朗读、历史保存或后续模型请求。未收到相关字段时只展示调用信息，不推测模型的内部过程。

首页“检查连接”只检查模型目录；“测试对话”经确认后向当前模型发送一条固定短消息，不包含聊天记录、图片或人格资料，可能产生模型调用费用。只有收到文字回复才显示对话已接通。聊天和目录读取共用接口地址规则，可识别四种协议的标准完整路径以避免重复拼接。兼容部分网关在请求流式输出时返回的普通 JSON 回复，不重复发送请求。

添加/编辑页将渠道名称放在最上方，使用圆角描边输入框、卡片和按钮。读取模型后可多选或全选本次返回的列表，再统一添加到同一渠道；取消选择不会改动已有模型。已添加模型去重保存，可选择当前模型并移除不需要的条目，手动输入的型号也会在保存时加入。一个渠道共用一份地址、协议和密钥，聊天只使用其当前模型。模型列表保存在 `model.profiles` 的 `models` 字段；旧版单个 `model` 自动兼容，无需重新填写密钥。部分服务端提供分页，当前全选仅针对本次读取返回的型号，不保证遍历服务商的全部分页。

- **OpenAI 兼容**：`/chat/completions` 与 `/models`，Bearer Key；可连接 OpenAI 及兼容服务（例如 DeepSeek、Qwen、Moonshot，具体以服务商 API 兼容范围为准）。
- **Anthropic Messages**：`/v1/messages` 与 `/v1/models`，`x-api-key` 和 `anthropic-version`。
- **Google Gemini**：`/models/{model}:generateContent` 与 `/models`，`x-goog-api-key`。
- **Ollama**：`/api/chat` 与 `/api/tags`，本地服务可不填 Key，Ollama Cloud 可填 Bearer Key。

四种协议支持流式文字：OpenAI 兼容、Anthropic、Gemini 使用 SSE，Ollama 使用 NDJSON。回复逐步显示，可停止生成；中止或断线时保留已收到的部分并标记中断，尚未收到正文的失败/停止恢复图文草稿。离开聊天页会取消请求并保存已有文字。不会在流式失败后自动重试整包请求。图片按各自格式传入；实际看图能力和流式支持取决于服务商和所选模型，真实连接仍需配置凭据后验证。模型可通过文本工具块请求 linux_run（见下方模型工具调用章节）；其他系统工具调用尚未接入。Ollama 运行在手机本机时填写 `127.0.0.1:11434`；远端 Ollama 应填写手机可访问的局域网地址，并自行配置服务端网络访问。

每个阶段应先增加针对性测试，再运行静态检查与构建，并在交付记录命令和结果。KernelSU、Root chroot、后台唤醒、悬浮窗与 Sui 能力需要在对应真机上验证；模拟器/网页预览不能代替真机结论。模型协议请求已做本地 UI/适配测试，真实服务商凭据、网络和具体模型仍需用户自行配置后验证。

## Root 检测与最小 Root broker（阶段 C）

设置 → Root / Sui 先读取不需要 Root 的环境信息：Android 版本/API、ABI、内核版本、应用 UID，以及 KernelSU、KernelSU Next、APatch、Magisk 管理器包是否安装。该检测只说明应用可见的安装状态：Root 管理器可能隐藏或更名，检测到管理器不等于已获得 Root，未检测到也不证明设备没有 Root。

点击“检查 Root 授权”会先显示确认对话框，列出将运行的固定只读命令 `su -c 'id -u; uname -m'`、最长等待约 60 秒、Root 管理器可能弹出授权请求，以及不读写文件/系统设置、不联网、不发送给模型的影响说明；确认后才会启动 `su`。每次检查都重新请求，结果分为已获得 Root（退出码 0 且 UID 0）、未获得 Root、被拒绝或失败、su 不可用、结果未知（超时）和检查失败；超时或结果未知时不会自动重试，需要先查看 Root 管理器再手动发起。输出会去除控制字符并截断到 400 字符，仅用于本页显示。

Root broker 是 Kotlin 侧独立通道 `com.longu.ll/root`，Flutter 只能调用 `getEnvironment` 和 `probeRootIdentity`，不能传入命令、路径或 shell 参数；聊天模型无法调用。当前没有任意 Root shell、文件访问、应用管理或系统设置修改能力，也没有引入 libsu。后续 Root 操作会逐项展示目标、范围、完整命令和影响并再次确认；Sui/Shizuku 是独立通道（授权申请见下节），不会因为 Root 已授权而自动启用，也不会在某通道失败后切换通道重放。

当前实现与测试：Dart 侧有解析和确认/超时/不可用/忙碌状态测试；原生 `RootRulesTest` 覆盖 UID 分类、拒绝、超时、不可用、输出清理与截断、管理器列表和固定命令。KernelSU/其他管理器的真实授权弹窗、拒绝、超时、包可见性、实际 ABI 和 su 路径仍需在对应 Root 真机验证；模拟器、网页预览或本地 JVM 测试不能证明设备 Root 行为。Root 检查未在真机上执行过。

## Sui / Shizuku 授权（阶段 F 起步）

设置 → Root / Sui 的 Sui/Shizuku 区块提供“申请 Sui 授权”按钮。应用通过 Shizuku API 13.1.5 与 Sui/Shizuku 服务通信，显示服务是否可用、是否已授权、服务 UID/版本以及当前是 Sui 还是 Shizuku；点击申请会调用 Shizuku 运行时权限弹窗，结果通过监听器实时更新。Sui 由 ShizukuProvider 自动初始化（不再重复调用 `Sui.init`）；设备需安装并启动 Sui 或 Shizuku。

Sui/Shizuku 与 Root 严格分开：Root 已授权不会自动启用 Sui/Shizuku，Sui/Shizuku 授权也不会被当作 Root；服务 UID 只表示该通道服务端身份（可能是 0 或 2000 等），不代表本应用获得 Root 检查或任意 Root shell。当前只接入授权申请与状态查询，尚未调用任何 Sui/Shizuku 系统操作；后续操作仍需逐次确认。Shizuku API 以 MIT 许可引入，版权与许可文本见 [Shizuku-API-LICENSE.txt](docs/licenses/Shizuku-API-LICENSE.txt)。真机需验证 Sui/Shizuku 安装与启动、权限弹窗允许/拒绝、服务 UID 显示和 binder 断线恢复；模拟器/测试不能替代。详细说明见 [Sui / Shizuku](docs/sui-shizuku.md)。

## 本机 Linux 环境（阶段 D）

设置 → Linux 环境 管理应用私有的 ARM64 Ubuntu 环境。当前固定 Ubuntu Base **24.04.5 / arm64**（官方镜像 `cdimage.ubuntu.com`，压缩包约 28.5 MiB，SHA-256 `a91d5a93010193712d346d761372b7c9db6dfcf093893161c64ca107f05914f2`），归档随 APK 内置。首次打开 Linux 环境会在满足部署空间/架构检查后自动把内置归档解包到 `files/linux/downloads/` 并交给原生层重新计算 SHA-256，再解压到 `files/linux/rootfs/`；不需要用户手动下载或联网。安装/更新前要求至少 256 MiB 额外可用空间；空间不足、ABI 不支持或校验失败时保留现有环境并显示错误，可手动重试。项目目录单独放在 `files/linux/projects/`，因此更新/重装 rootfs 不会删除用户项目。卸载前会列出将删除的 rootfs、准备缓存和可选的项目目录，并确认；卸载后会记住不自动重装，仍可在页面手动安装；对话、人格、记忆、模型配置和 Root 授权不受影响。

chroot 检查会通过 `su` 运行固定只读命令，确认 Root、ARM64 以及 `chroot`、`mount`、`umount` 可用；每次执行任务前也会先展示完整命令、工作目录、影响与风险提示。启动 chroot 时 Root 只用于挂载和 chroot 启动，命令通过 rootfs 内的 `/usr/bin/setpriv --reuid <应用UID> --regid <应用GID> --clear-groups --no-new-privs` 与 `env -i` 降权为应用 UID 运行，不保留 Root 身份。最小挂载清单：`/proc`（进程信息）、`/tmp`（tmpfs 临时文件）、`/dev/null`、`/dev/zero`、`/dev/random`、`/dev/urandom`（单设备绑定）、`/home/dragon/projects`（绑定应用内部项目目录）。**不挂载 Android 用户目录、`/data`、`/storage` 或系统目录**；Android 路径挂载属于阶段 E，需用户逐项手动添加。chroot 不是安全沙箱；`/proc` 会暴露进程信息，应用 UID 仍能访问本应用私有数据，配置错误或内核漏洞可能影响主机。

终端任务会显示工作目录、完整命令、运行中/成功/失败/已取消/结果未知状态、输出、退出码、是否经过 Root 与挂载项；可取消任务。取消后如果无法确认进程结束，会显示结果未知且不会自动重试；超时/取消/失败都不会自动重放命令。命令风险检查会提示删除/覆盖、递归权限修改、包安装、系统配置、Git 写操作、网络访问和提权/挂载尝试，但这些只是提示，本地确认和执行器才是强制边界。Git 工具提供状态、差异、暂存差异、日志、分支、远程查看、新建/切换分支、提交、推送和新建项目；分支/提交/推送等写操作先确认，提交会暂存当前项目全部改动（`git add -A`），推送前必须先“查看远程”并在确认框中显示目标远程。输出中的 URL 用户信息会脱敏为 `***` 后显示和保存；不要把令牌放进命令或远程 URL。任务记录保存在独立偏好 `linux.tasks.v1`（最多 20 条，输出截断），不写入人格/对话/长期记忆，也不会自动发给模型；页面可清空。

rootfs 安装时会在 rootfs 内写入 `dragon` 用户（UID/GID 为应用 UID）和 `/etc/resolv.conf`（优先读取 Android `net.dns1-4`，取不到时使用 `1.1.1.1` / `8.8.8.8`），chroot 共享手机网络。rootfs 内的包管理器（如 `apt-get install`）只影响该 rootfs；Ubuntu Base 自带 bash、apt 等基础组件，Git、Python、Node 和编译工具可在 rootfs 内按需安装（真实设备上的包管理器权限需验证）。模型工具调用已接入：系统提示要求模型在需要时输出 `[[DRAGONBONE_TOOL]]` JSON（`tool: linux_run`）工具块；本地解析后先向用户展示命令、工作目录、挂载、风险及“输出会截断后发送回当前在线模型”的影响，允许后通过共享 `LinuxTaskController` 在 Ubuntu chroot 中执行，结果以 `[[DRAGONBONE_TOOL_RESULT]]` 返回模型并继续回答；拒绝则不执行并返回 denied。每次调用都需确认，取消/结果未知不自动重试，最多 4 轮；无效工具块报错而不执行。终端和 Git 仍可在 Linux 环境页或左侧终端卡片手动使用。详细架构、挂载表与真机清单见 [Linux 环境与 chroot](docs/root-chroot.md)。

主页左侧状态详情的 chroot 卡片读取同一接口，显示 Ubuntu rootfs/终端任务状态，可刷新并打开本页。测试：Dart `test/linux_environment_test.dart`（目录元数据、下载暂停/续传/大小不符/HTTP 错误/不完整、存储与 ABI 检查、安装失败保留环境、卸载）、`test/linux_tasks_test.dart`（流式输出、工作目录/命令校验、取消与结果未知、不自动重试、输出上限与持久化、风险识别、Git 命令构造与凭据脱敏）、`test/linux_settings_test.dart`（下载确认与暂停/继续、卸载确认、chroot 检查、终端确认/取消、Git 远程与推送确认、大字号窄屏）。另有 `test/chroot_status_card_test.dart`、`test/terminal_card_test.dart`、`test/linux_agent_tools_test.dart`、`test/chat_tool_test.dart` 与 `test/root_settings_test.dart` 的抽屉/终端/工具循环/Sui 授权测试。原生 `RootfsTarTest` 覆盖 tar/PAX/GNU 长路径、路径穿越与 symlink 穿越拒绝、设备节点跳过、校验和、截断与大小限制；`ChrootRulesTest` 覆盖引号转义、工作目录限制、setpriv/env 最小挂载包装脚本、注入尝试、支持检查解析与清理脚本。合并主分支后全量 Flutter 测试 242 项通过，原生 `RootfsTarTest`+`ChrootRulesTest` 共 20 项通过；真实 Ubuntu Base 24.04.5 arm64 归档已用 `RootfsTar` 解压并在宿主机 chroot 验证 `setpriv`/`env`/`sh` 可用。

## 模型工具调用与左侧终端卡片

模型可通过跨协议文本工具块请求运行 Linux 命令：系统提示要求模型在需要时输出 `[[DRAGONBONE_TOOL]]` 包裹的 JSON（`tool: "linux_run"`、`command`、`working_directory`）；本地解析后展示确认对话框（命令、工作目录、Root 仅用于挂载/chroot、挂载清单、风险、输出会截断发送回当前在线模型），用户允许后通过共享 `LinuxTaskController` 在 Ubuntu chroot 中执行，结果以 `[[DRAGONBONE_TOOL_RESULT]]` 返回模型并继续流式回答；拒绝则不执行并返回 denied。每次调用都需确认，取消/结果未知不自动重试，最多 4 轮工具调用；无效工具块会报错而不是执行。该协议不依赖各厂商原生 function calling 格式，因此 OpenAI/Anthropic/Gemini/Ollama/Responses 都可使用；模型实际是否遵循提示取决于模型能力。

左侧状态详情新增完整“终端”卡片：显示 Ubuntu rootfs 状态，提供工作目录/命令输入、运行确认、取消任务、当前任务状态/退出码/输出与“打开 Linux 环境”。它与 Linux 环境页、模型工具调用共用 `LinuxTaskHub`（同一 `LinuxTaskController` 和原生事件流），因此模型触发或取消的任务会在抽屉中实时可见；`LinuxSettingsScreen` 在未注入 executor 时也使用同一 Hub。手动终端与模型工具调用的命令输出只发送给模型当次请求（模型工具调用时，截断后），不写入人格/长期记忆；任务记录在独立 `linux.tasks.v1`。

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

Ubuntu 手机 proot 环境可以装 Java 17 和 Ubuntu 提供的 ARM64 SDK 基础工具，但官方最新 SDK 管理器入口和 Google build-tools 面向 x86_64，Ubuntu SDK 平台最高为 API 23；Flutter 3.47.7 要求 API 36。这个设备不能直接运行完整 Android 打包工具链。推荐通过上述 GitHub Actions x86_64 runner 构建 APK；本机仍能运行 Flutter 分析、widget 测试和 Web 预览，原生单测由 CI 的 `:app:testDebugUnitTest` 执行（含 `RootRulesTest`、`RootfsTarTest`、`ChrootRulesTest`）。

## 开源依赖评估

- [libsu](https://github.com/topjohnwu/libsu)：Apache-2.0，提供 Root shell 与 Root service API；适合后续需要更完整 Root 操作时评估。加入前应保留许可证、版权声明和上游 NOTICE（如所用版本提供）。阶段 C/D 只运行固定 `su` 命令与 chroot 包装脚本，未引入 libsu。
- [Shizuku API](https://github.com/RikkaApps/Shizuku-API)：MIT，提供 Shizuku/Sui binder 和权限 API。阶段 F 起步已引入 `dev.rikka.shizuku:api:13.1.5` 与 `provider:13.1.5`，仅用于 Sui/Shizuku 授权申请与状态查询；MIT 版权与许可文本保存在 [Shizuku-API-LICENSE.txt](docs/licenses/Shizuku-API-LICENSE.txt)。按文档分别展示服务 UID 与 Root 身份，不把 Sui/Shizuku 授权当作 Root。
- Ubuntu Base 24.04.5 arm64 官方归档随 APK 内置分发（来源/大小/SHA-256 说明见 `assets/ubuntu/README.md`），首次打开 Linux 环境自动准备，用户无需手动下载；rootfs 内各软件包遵循其各自许可证，应用未复制第三方源码。本阶段新增 Android 依赖为 Shizuku API 13.1.5（MIT，见上）；未新增 Dart 第三方依赖。

没有复制第三方应用源码或外部角色素材。当前首屏以 ColorOS 常见的宽松圆角卡片、浅色渐层和紧凑状态标签为视觉参考，组件、文案和图标排布均为本项目实现；未使用 OPPO/ColorOS 商标、专有字体或界面资源。
