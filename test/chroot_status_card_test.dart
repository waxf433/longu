import 'package:dragonbone/linux/chroot_status_card.dart';
import 'package:dragonbone/linux/linux_environment.dart';
import 'package:dragonbone/home/runtime_dashboard.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

LinuxEnvironment _environment({
  bool installed = true,
  bool taskRunning = true,
}) => LinuxEnvironment(
  filesDir: '/data/files',
  rootfsDir: '/data/files/linux/rootfs',
  downloadsDir: '/data/files/linux/downloads',
  projectsDir: '/data/files/linux/projects',
  freeBytes: 2 * 1024 * 1024 * 1024,
  totalBytes: 8 * 1024 * 1024 * 1024,
  rootfsBytes: installed ? 12 * 1024 * 1024 : 0,
  downloadsBytes: 3 * 1024 * 1024,
  projectsBytes: 2048,
  projectCount: 2,
  appUid: 10123,
  abis: const ['arm64-v8a'],
  supported: true,
  rootfs: LinuxRootfsState(
    installed: installed,
    version: installed ? '24.04.5' : null,
    sha256: installed ? 'abc' : null,
    source: installed ? 'https://cdimage.ubuntu.com' : null,
    installedAt: installed ? 1000 : null,
  ),
  taskRunning: taskRunning,
  taskCommand: taskRunning ? 'ls -la' : null,
  taskWorkingDirectory: taskRunning ? 'demo' : null,
);

Future<void> _pump(WidgetTester tester, Widget child) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: child,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('chroot card shows Ubuntu status, task state, refresh and open', (
    tester,
  ) async {
    var calls = 0;
    var opened = 0;
    await _pump(
      tester,
      ChrootStatusCard(
        loader: () async {
          calls++;
          return _environment();
        },
        onOpen: () => opened++,
      ),
    );
    expect(find.text('Ubuntu 24.04.5 · 12.0 MiB'), findsOneWidget);
    expect(calls, 1);
    await tester.tap(find.text('chroot'));
    await tester.pumpAndSettle();
    expect(find.textContaining('终端任务：运行中 · ls -la（demo）'), findsOneWidget);
    expect(find.textContaining('项目：2 个'), findsOneWidget);
    expect(find.textContaining('chroot 不是安全沙箱'), findsOneWidget);
    expect(calls, 1);
    await tester.ensureVisible(find.text('打开 Linux 环境'));
    await tester.tap(find.text('打开 Linux 环境'));
    await tester.pump();
    expect(opened, 1);
    await tester.ensureVisible(find.text('刷新'));
    await tester.tap(find.text('刷新'));
    await tester.pumpAndSettle();
    expect(calls, 2);
  });

  testWidgets('chroot card shows not-installed and missing-plugin states', (
    tester,
  ) async {
    await _pump(
      tester,
      ChrootStatusCard(loader: () async => _environment(installed: false)),
    );
    expect(find.text('Ubuntu rootfs 未安装'), findsOneWidget);
    await tester.tap(find.text('chroot'));
    await tester.pumpAndSettle();
    expect(find.text('rootfs：未安装'), findsOneWidget);

    await _pump(
      tester,
      ChrootStatusCard(loader: () async => throw MissingPluginException()),
    );
    expect(find.text('需要在 Android 应用中使用'), findsWidgets);
    await tester.tap(find.text('chroot'));
    await tester.pumpAndSettle();
    expect(find.text('需要在 Android 应用中使用'), findsWidgets);
  });

  testWidgets(
    'chroot card without loader shows neutral status and open button',
    (tester) async {
      var opened = 0;
      await _pump(tester, ChrootStatusCard(onOpen: () => opened++));
      expect(find.text('尚未读取到 Linux 环境状态'), findsOneWidget);
      await tester.tap(find.text('chroot'));
      await tester.pumpAndSettle();
      expect(find.text('刷新'), findsNothing);
      await tester.tap(find.text('打开 Linux 环境'));
      await tester.pump();
      expect(opened, 1);
    },
  );

  testWidgets('runtime dashboard chroot card uses loader and open callback', (
    tester,
  ) async {
    var opened = 0;
    await _pump(
      tester,
      RuntimeDashboard(
        cards: const [DashboardCard.chroot],
        chrootLoader: () async => _environment(taskRunning: false),
        onManageChroot: () => opened++,
      ),
    );
    expect(find.text('Ubuntu 24.04.5 · 12.0 MiB'), findsOneWidget);
    await tester.tap(find.text('chroot'));
    await tester.pumpAndSettle();
    expect(find.textContaining('终端任务：空闲'), findsOneWidget);
    await tester.ensureVisible(find.text('打开 Linux 环境'));
    await tester.tap(find.text('打开 Linux 环境'));
    await tester.pump();
    expect(opened, 1);
  });

  testWidgets('narrow large-text chroot card has no overflow', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 740));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.6)),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: ChrootStatusCard(loader: () async => _environment()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('chroot'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
