# Dragonbone 开发交接规则

## 开工顺序
1. 读取本文件、`docs/dev/REQUIREMENTS.md`、`docs/dev/STATUS.md`。
2. 按任务读取 `docs/dev/DECISIONS.md` 和 `docs/dev/CHANGELOG.md` 最近记录。
3. 检查 `git status`、分支、HEAD，再读取相关源码和测试；不覆盖未提交改动。

## 构建与测试入口
- Flutter：`flutter analyze`、`flutter test`。
- 指定 Flutter SDK：`/root/workspace/.flutter-sdk-RMuRI7/flutter/bin/flutter`。
- 原生纯 JVM 桌宠测试：`bash android/app/src/test/run-pet-pack-tests.sh .artifacts/dragonbone-sprout-directional.zip`。
- Android CI：`.github/workflows/android.yml`；本机不伪造固定签名 APK，不自动安装 APK。

## 代码约定
- 先复用现有状态、权限、任务和存储接口；系统权限、Root/Sui、chroot 和工具调用必须显式确认，不能后台猜测授权。
- 变更要补针对性测试；错误、取消、超时和结果未知不得自动重放。
- 动画热路径避免逐 token/逐帧无意义重建；窗口、桌宠和 rootfs 行为不能仅凭 JVM/widget 测试宣称真机通过。
- 不记录 API Key、Token、密码、私钥或未经脱敏的设备数据。

## 交接更新
每个可检查小任务、测试失败、实现方向变化和耗时构建前，更新 `docs/dev/STATUS.md` 与 `docs/dev/CHANGELOG.md`；重要取舍写入 `docs/dev/DECISIONS.md`。完成本轮前追加 `DEVELOPMENT_LOG.md`，记录实际改动、命令、结果和未验证项。除非用户明确要求，不自动 commit 或 push。
