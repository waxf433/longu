# 本机 CLI 桥：用已登录的 Codex 或 Gemini CLI 对话

这是一个需要**自己在终端启动、每轮自己确认**的可选文本桥，不是账号登录服务。龙骨用独立的配对码向桥认证，文字对话经你确认后交给官方 CLI，可能发送到云端并计费。账号登录、续期和推理由 CLI 处理。桥不读取账号文件，不安装、登录或更新 CLI，不随 APK 自启。

## 先确认是否适合你的设备

- 需要与龙骨共享 `127.0.0.1` 的 POSIX 环境、Node.js 22+ 和交互终端。普通电脑的回环地址不是手机的回环地址。不要把端口映射到局域网或公网，也不要用 Root、共享账号或不可信的 `PATH` 运行。
- **只用可信、专用、无额外权限的系统账号**。CLI 仍在该账号下运行，能接触账号自己的数据和网络。空工作目录、只读选项、工具策略和 proot 都不能代替系统隔离。若无法确认环境安全，请不要启动。
- 由你根据官方说明安装并登录需要的程序：[OpenAI Codex](https://developers.openai.com/codex/cli/) 用 `codex login`；[Gemini CLI](https://geminicli.com/docs/get-started/authentication/) 用 `gemini` 交互登录。只在官方界面完成认证。先在同一终端核对可执行文件来源和 `--version`，并检查服务条款、账号权限与计费。不要把账号令牌、API Key、登录码或配置文件交给龙骨。
- 当前仅接受 `codex --version` 返回 **`codex-cli 0.177.4`** 或 `gemini --version` 返回 **`0.74.1`**。版本相异即停止，不去掉保护参数尝试兼容；版本号不是软件来源证明。无需同时安装两者。手机上的 ABI、终端和沙箱支持需自行验证。

## 配对和使用

1. 使用本机密码管理器独立生成随机配对码，建议 32 随机字节的十六进制表示。格式为 32–256 个可见、无空格的 ASCII 字符（`!` 到 `~`），至少 10 种不同字符。格式检查不能证明随机性；不要复用已有密码或服务密钥。
2. 在项目根目录的 **Bash** 交互终端执行下列命令。提示后输入配对码，不要直接把码写进命令、脚本或终端日志。子 shell 退出后变量不留在当前 shell；不要启用命令跟踪或录屏。

   ```bash
   (
     set +x
     IFS= read -r -s -p '本机桥配对码：' DRAGONBONE_BRIDGE_TOKEN || exit 1
     printf '\n'
     export DRAGONBONE_BRIDGE_TOKEN
     exec node tools/agent_bridge.mjs
   )
   ```

3. 确认自己的终端显示启动成功，再在龙骨的模型渠道中为 **Codex** 或 **Gemini CLI** 选择「使用本机 CLI · 官方登录」，填入同一配对码。两者共用一个桥渠道。协议为 OpenAI 兼容，地址固定 `http://127.0.0.1:3436/v1`；模型 ID 分别是 `codex`、`gemini-cli`，不是云端模型名称。实际云端模型由 CLI 决定。
4. 发送一条不敏感的短消息。切回终端，对照自己刚发送的请求，检查模型、角色数量和文字字节数。只有输入**本轮随机显示的 6 位确认字符**并回车，才检查版本并启动本轮推理；这不是配对码。直接回车或输错即拒绝。没有自己刚发起的请求、摘要不符或无法识别来源时，请一律拒绝。程序不把原始对话或 CLI 日志写到终端。
5. 龙骨停止请求会断开连接；在终端按 `Ctrl+C` 可停止桥。停止后不要继续向该端口发送配对码。更换配对码时停止桥、生成新码，重新启动并更新龙骨。配对码泄露时立即更换。

## 请求与失败语义

- 监听地址和端口不可由请求修改。只接收精确的 `Host: 127.0.0.1:3436`，要求单个 `Authorization: Bearer <配对码>`。拒绝带 `Origin`、`Referer`、`Sec-Fetch-*` 的浏览器请求，不提供 CORS、代理或重定向。仅限本机明文 HTTP，其他本机应用也可能访问回环口；配对码不校验服务端身份，须先确认端口由自己的桥占用。
- `GET /v1/models` 仅在绝对 `PATH` 目录中查找名为 `codex`、`gemini` 的可执行文件，不启动程序。未发现返回空列表。**能列出、已配对均不表示版本匹配、已登录、账号可用或推理成功。**
- `POST /v1/chat/completions` 只接收 UTF-8 `application/json`，仅支持 `model`、`stream: true`、`messages`。消息只含 `role`（`system`、`user`、`assistant`）和字符串 `content`，至少一条非空用户消息。不接收工具、文件、图片、命令、执行参数或目录。每轮把消息序列化为一段带角色的 JSON 对话文本交给 CLI，属于提示文本而非原生多角色权限边界；不续接 CLI 会话。
- 同时只处理一轮。请求体至多 256 KiB、128 条消息；单次进程的标准输出和错误合计至多 2 MiB，回复文本 768 KiB、SSE 数据预算 4 MiB。开始等待确认即发送 SSE 注释，随后每 15 秒保活，确认与执行共 240 秒。Codex 在消息完成后转发文本，Gemini 按增量转发，不虚构 token 用量。
- 仅收到 CLI 明确成功事件、非空正文且正常退出后，才发送 `finish_reason: stop` 和 `[DONE]`。拒绝、版本不符、意外工具事件、输出异常、超时或 CLI 异常等在流内发 `event: error`，不附成功帧；之前收到的部分文字不代表成功。未开始流时，401 检查配对码、403 检查来源、400/413/415 检查输入、429 等待上一轮结束、503 检查程序安装与路径。桥不转发原始诊断；需要排查时请自行在可信终端核对登录和版本。
- 取消/断线/超时会中止本轮本地进程组并清理临时目录；桥不会重试或切换供应商。无法撤回已发往云端的内容、费用或已发生的副作用，不保证终止另起会话的外部进程或 CLI 自身的网络重试。强杀桥或断电可能留下临时目录。

## 权限边界与参数依据

- 桥不调用 shell，消息仅经标准输入传入。固定前缀避免斜杠命令，正文中的 `@` 和 `$` 编成 JSON 转义，避免将文件引用、技能提及作为 CLI 指令。进程环境只提供经过筛选的 `PATH`、`HOME`、`LANG` 和 `NO_BROWSER`，不继承桥配对码、API Key 或代理变量。使用专用账号的默认登录位置；依赖自定义主目录、钥匙环会话变量或代理的安装可能不可用。
- Codex：`--no-daemon --ask-for-approval never exec --json --sandbox read-only --ephemeral --skip-git-repo-check --ignore-user-config`，关闭网页搜索及 shell、统一执行、插件、钩子、应用、浏览器、多代理等功能。`never` 不请求提权，不是越过沙箱。只接收已完成的助手正文和 `turn.completed`，不转发推理摘要。参见 [非交互模式](https://developers.openai.com/codex/noninteractive/) 和 [Codex 事件定义](https://raw.githubusercontent.com/openai/codex/main/codex-rs/exec/src/exec_events.rs)。
- Gemini：`--output-format stream-json --approval-mode plan --extensions none`，MCP 白名单只给占位名，`--policy` 指向工作目录外的一次性 `toolName = "*"`、`decision = "deny"`、`priority = 999` 规则。`--prompt` 仅附固定的纯文本要求。只接收助手增量及 `result.status = success`。参见 [参数](https://raw.githubusercontent.com/google-gemini/gemini-cli/main/docs/cli/cli-reference.md)、[无界面模式](https://raw.githubusercontent.com/google-gemini/gemini-cli/main/docs/cli/headless.md)、[策略优先级](https://raw.githubusercontent.com/google-gemini/gemini-cli/main/docs/reference/policy-engine.md) 和 [输入处理](https://raw.githubusercontent.com/google-gemini/gemini-cli/main/packages/cli/src/nonInteractiveCli.ts)。
- **这些限制不是无工具或无写入保证。** Gemini 在未信任工作区可能退回默认批准模式，系统策略、用户配置、钩子和隐式上下文仍可能影响 CLI。发现工具事件后终止不能阻止已发生的行为。CLI 自身可能读取配置、刷新登录、保留历史、写缓存或发送遥测。请在没有额外 MCP、钩子、自动批准、私密文件或额外登录的隔离环境中使用；不要给不可信请求授权。

## 离线验证

在项目根目录运行 `node --test tools/agent_bridge.test.mjs`。测试只使用临时目录里的假程序和系统分配的回环端口，覆盖鉴权、命令和输入限制、终端拒绝、SSE、版本/输出错误、超时和断连。不会登录或付费推理，不能代替官方账号和真机端到端验证。
