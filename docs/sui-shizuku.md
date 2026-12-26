# Sui / Shizuku 授权（阶段 F 起步）

## 范围

当前只接入 **Sui/Shizuku 授权申请与状态查询**，不调用任何系统服务、不执行 shell 命令、不提供跨 App 操作。Sui/Shizuku 与 Root 是分开的通道：

- Root 已授权不会自动启用 Sui/Shizuku；
- Sui/Shizuku 授权不会被当作 Root 授权；
- 不因 Sui/Shizuku 授权而开放 Root 检查/任意 Root shell；
- 任一通道失败后不会自动切换到另一通道重放。

## 实现

- 依赖：`dev.rikka.shizuku:api:13.1.5` 与 `dev.rikka.shizuku:provider:13.1.5`（Maven Central，MIT）。
- Manifest：加入 `rikka.shizuku.ShizukuProvider`（authority `${applicationId}.shizuku`，`exported=true` 但受 `android.permission.INTERACT_ACROSS_USERS_FULL` 保护）。provider 自 v12.1.0 起自动初始化 Sui，因此本应用不重复调用 `Sui.init`。
- 原生：`SuiBridge.kt`，MethodChannel `com.longu.ll/sui`：
  - `getStatus`：返回服务是否可用、是否已授权、`Sui.isSui()`、服务 UID、服务版本、是否 pre-v11、是否显示 rationale、说明文字。
  - `requestPermission`：服务可用且未授权时调用 `Shizuku.requestPermission(4201)`；权限结果由 `OnRequestPermissionResultListener` 通过 `suiStatus` 事件推给 Dart。binder 收到/断开事件也会推送状态。
  - 不捕获或保存任何凭据；状态实时读取，不写入偏好。
- Dart：`SuiBridge`/`SuiStatus`（`lib/settings/root_settings.dart`）。从“设置 → 权限管理 → 管理 Root / Sui”进入。Sui/Shizuku 区块显示授权状态、服务 UID/版本/通道类型，并提供“申请 Sui 授权”按钮；点击后调用申请，显示等待弹窗/已授权/被拒绝等真实状态。按钮不依赖 Root 页的 Root probe，测试确认申请 Sui 不会触发 Root 检查。
- 身份说明：服务 UID 只表示 Sui/Shizuku 服务端身份（可能是 0、2000 等），UI 明确标注“不等于 Root 授权”。Sui 是 Magisk 模块，Shizuku 是独立 App；两者都通过 Shizuku API 通信。

## 许可

Shizuku API 以 MIT 许可引入，Copyright (c) 2021 RikkaW；完整文本见 `docs/licenses/Shizuku-API-LICENSE.txt`。Sui 由 Shizuku API 的 `Sui` 类初始化，本应用未复制其源码。

## 验证

- Dart：`test/root_settings_test.dart` 覆盖 Sui 状态解析、申请中状态、权限结果事件、服务不可用、服务 UID/通道显示，以及“Sui 申请不触发 Root probe”。
- 本地原生：使用 Shizuku API 13.1.5 的 `classes.jar` 与 Android API 23 `android.jar` 编译 `SuiBridge.kt` 通过。
- CI：Android 构建会解析 Maven 依赖、合并 provider 并编译 MainActivity/SuiBridge；签名/权限检查继续执行。
- 未在真机验证：Sui/Shizuku 安装与启动、权限弹窗允许/拒绝、`shouldShowRequestPermissionRationale`、binder 断开恢复、服务 UID/版本、Android 版本差异（pre-v11 不支持）。

## 尚未实现

- 任何 Sui/Shizuku 系统操作（应用管理、设置、文件、截图/OCR、点击输入等）。
- 用户服务、跨 App 操作授权范围展示与逐次确认；后续工具需逐项实现并展示对象/影响。
- 不提供“始终允许”替代 Sui/Shizuku 自身权限模型，也不在 Root/Sui 通道间自动切换。
