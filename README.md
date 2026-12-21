# 龙骨 · Dragonbone

面向 Android ARM64 Root 手机的独立语音 AI 桌宠。它是单独的 Flutter/Kotlin 应用和 Git 仓库，不依赖或复制 DSH Go。当前仓库完成了阶段 A 的起步实现：龙骨首页、桌宠预览和 Android 悬浮窗授权/拖动最小实现。

## 架构

- Flutter：桌宠首页及后续人格、模型、记忆、Linux 环境和权限界面。
- Kotlin：Android 悬浮窗入口和生命周期；后续承接前台麦克风服务及 Root/Sui 桥接。
- 本地数据和在线模型尚未接入。没有 API Key、Root shell、chroot 或自动文件挂载。
- Android 悬浮窗由用户点击后请求系统“显示在其他应用上层”授权；网页预览不提供该能力。

## 分阶段计划

1. **A · 当前**：独立 Android 工程、龙骨首页、悬浮桌宠基础入口。
2. **B**：OpenAI 兼容 Provider、语音唤醒、独立会话/人格/记忆与加密凭据。
3. **C**：KernelSU 检测、权限界面和最小 Root broker。
4. **D**：ARM64 Linux rootfs 校验安装、受控 chroot、Git 和终端任务。
5. **E–G**：手动挂载边界、可选 Sui/Shizuku 手机工具、角色包导入。
6. **H**：真机验证、诊断、性能优化和清理。

## 开发运行

需要 Flutter 3.13+、Android SDK、Java 和 Android ARM64 设备。Android 安装包：

```sh
flutter run -d <android-device-id>
flutter build apk --release
```

桌面/网页预览可用于检查 Flutter 首页；它不等于 Android 悬浮窗或 Root 功能已验证。

## 数据、权限与恢复

当前阶段不保存人格、对话、记忆或凭据。Android 悬浮窗只显示一个可拖动的本机标签；关闭 App 服务会移除窗口。系统授权页由 Android 管理，可在系统“特殊应用权限”中撤销。尚未实现 Linux rootfs、挂载项和数据导出。

每个阶段应先增加针对性测试，再运行静态检查与构建，并在交付记录命令和结果。KernelSU、Root chroot、后台唤醒、悬浮窗与 Sui 能力需要在对应真机上验证；模拟器/网页预览不能代替真机结论。

## 构建环境

项目使用 Flutter 3.47.7、Java 17、Android Gradle Plugin 9.1.0、Kotlin 2.4.0、Gradle 9.3.1 和 Android API 36。Linux/macOS/Windows 构建机还需要安装与主机系统匹配的 Android SDK Command-line Tools、API 36、Build Tools 36.0.0，并设置 `ANDROID_HOME`。本仓库不提交 SDK、JDK 或本地 `android/local.properties`。

`.github/workflows/android.yml` 固定 Flutter 3.47.7 与 Java 17，并在 GitHub Actions 安装 API 36 / Build Tools 36.0.0，运行检查和测试。代码 push / PR 时产出 debug APK；另可手动触发 Beta build，每周一北京时间 20:00（UTC 12:00）自动生成带递增构建号的 release-mode Beta APK artifact。当前 Beta 使用 debug signing，仅适合测试安装，不是商店发布签名。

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
