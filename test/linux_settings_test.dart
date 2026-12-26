import 'package:dragonbone/settings/access_state.dart';
import 'package:dragonbone/linux/linux_environment.dart';
import 'package:dragonbone/linux/linux_settings.dart';
import 'package:dragonbone/linux/linux_tasks.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _release = LinuxRootfsRelease(
  name: 'Test rootfs',
  version: '1.0.0',
  arch: 'aarch64',
  fileName: 'test-rootfs.tar.gz',
  baseUrl: 'https://example.invalid/releases',
  sizeBytes: 4,
  sha256: '0000000000000000000000000000000000000000000000000000000000000000',
  source: 'test',
);

const _bundledRelease = LinuxRootfsRelease(
  name: 'Bundled rootfs',
  version: '1.0.0',
  arch: 'aarch64',
  fileName: 'bundled-rootfs.tar.gz',
  baseUrl: 'https://example.invalid/releases',
  sizeBytes: 4,
  sha256: '0000000000000000000000000000000000000000000000000000000000000000',
  source: 'bundled test',
  bundledAsset: 'assets/test-rootfs.tar.gz',
);

LinuxEnvironment _environment({
  String downloadsDir = '/data/files/linux/downloads',
  bool installed = false,
  String? version,
  bool supported = true,
  bool projects = true,
}) => LinuxEnvironment(
  filesDir: '/data/files',
  rootfsDir: '/data/files/linux/rootfs',
  downloadsDir: downloadsDir,
  projectsDir: '/data/files/linux/projects',
  freeBytes: 1024 * 1024 * 1024,
  totalBytes: 8 * 1024 * 1024 * 1024,
  rootfsBytes: installed ? 12 * 1024 * 1024 : 0,
  downloadsBytes: 0,
  projectsBytes: projects ? 2048 : 0,
  projectCount: projects ? 2 : 0,
  appUid: 10123,
  abis: const ['arm64-v8a'],
  supported: supported,
  rootfs: LinuxRootfsState(
    installed: installed,
    version: version,
    sha256: installed ? _release.sha256 : null,
    source: installed ? _release.baseUrl : null,
    installedAt: installed ? 1000 : null,
  ),
);

class _FakeBridge extends LinuxBridge {
  _FakeBridge(this.environment);

  LinuxEnvironment environment;
  int installCalls = 0;
  int uninstallCalls = 0;
  int supportCalls = 0;
  int cleanupCalls = 0;
  bool? lastDeleteProjects;

  @override
  Future<LinuxEnvironment> getEnvironment() async => environment;

  @override
  Future<LinuxEnvironment> installRootfs(LinuxRootfsRelease release) async {
    installCalls++;
    environment = _environment(
      installed: true,
      version: release.version,
      downloadsDir: environment.downloadsDir,
    );
    return environment;
  }

  @override
  Future<LinuxUninstallResult> uninstallRootfs({
    required bool deleteProjects,
  }) async {
    uninstallCalls++;
    lastDeleteProjects = deleteProjects;
    final removed = [
      environment.rootfsDir,
      environment.downloadsDir,
      if (deleteProjects) environment.projectsDir,
    ];
    environment = _environment(
      installed: false,
      projects: !deleteProjects,
      downloadsDir: environment.downloadsDir,
    );
    return LinuxUninstallResult(removed: removed, environment: environment);
  }

  @override
  Future<ChrootSupportResult> checkChrootSupport() async {
    supportCalls++;
    return const ChrootSupportResult(
      status: ChrootSupportStatus.granted,
      command: linuxChrootSupportCommand,
      message: 'Root、ARM64 与 chroot 所需命令均可用。',
      uid: 0,
      machine: 'aarch64',
      chrootPath: '/system/bin/chroot',
      mountPath: '/system/bin/mount',
      umountPath: '/system/bin/umount',
      mknodPath: '/system/bin/mknod',
    );
  }

  @override
  Future<ChrootCleanupResult> cleanupChroot() async {
    cleanupCalls++;
    return const ChrootCleanupResult(
      status: 'done',
      message: '已清理本项目 chroot 的挂载点。',
    );
  }
}

class _FakeExecutor implements LinuxExecutor {
  void Function(LinuxTaskEvent event)? _onEvent;
  final List<Map<String, String>> starts = [];
  final List<String> cancels = [];
  String cancelStatus = 'cancel_requested';
  String nextId = 'task-1';

  @override
  void listen(void Function(LinuxTaskEvent event) onEvent) {
    _onEvent = onEvent;
  }

  @override
  Future<String> start({
    required String command,
    required String workingDirectory,
  }) async {
    starts.add({'command': command, 'workingDirectory': workingDirectory});
    return nextId;
  }

  @override
  Future<String> cancel(String taskId) async {
    cancels.add(taskId);
    return cancelStatus;
  }

  @override
  void dispose() {}

  void emit(LinuxTaskEvent event) => _onEvent?.call(event);

  void output(String taskId, String text, {String stream = 'stdout'}) => emit(
    LinuxTaskEvent(taskId: taskId, type: 'output', stream: stream, text: text),
  );

  void done(String taskId, {String status = 'succeeded', int? exitCode = 0}) =>
      emit(
        LinuxTaskEvent(
          taskId: taskId,
          type: 'done',
          status: status,
          exitCode: exitCode,
          rootUsed: true,
          runsAsAppUid: true,
          mounts: const ['/proc（procfs，进程信息）'],
        ),
      );
}

class _FakeManager extends LinuxRootfsManager {
  _FakeManager(this.initial)
    : super(bridge: _FakeBridge(initial), release: _release);

  final LinuxEnvironment initial;
  int startCalls = 0;
  int pauseCalls = 0;
  int resumeCalls = 0;
  int uninstallCalls = 0;
  bool? lastDeleteProjects;

  @override
  Future<void> refresh() async {
    environment = initial;
    loading = false;
    error = null;
    notifyListeners();
  }

  @override
  Future<void> startDownload() async {
    startCalls++;
    error = null;
    message = null;
    phase = RootfsManagerPhase.downloading;
    downloadedBytes = 0;
    totalBytes = release.sizeBytes;
    notifyListeners();
  }

  @override
  void pauseDownload() {
    pauseCalls++;
    phase = RootfsManagerPhase.paused;
    notifyListeners();
  }

  @override
  Future<void> resumeDownload() async {
    resumeCalls++;
    completeDownload();
  }

  void completeDownload() {
    environment = _environment(
      installed: true,
      version: release.version,
      downloadsDir: environment!.downloadsDir,
    );
    phase = RootfsManagerPhase.idle;
    downloadedBytes = release.sizeBytes;
    totalBytes = release.sizeBytes;
    message = '已安装 ${release.name} ${release.version}；项目目录保持不变。';
    notifyListeners();
  }

  @override
  Future<void> uninstall({required bool deleteProjects}) async {
    uninstallCalls++;
    lastDeleteProjects = deleteProjects;
    final env = environment!;
    final removed = [
      env.rootfsDir,
      env.downloadsDir,
      if (deleteProjects) env.projectsDir,
    ];
    environment = _environment(
      installed: false,
      projects: !deleteProjects,
      downloadsDir: env.downloadsDir,
    );
    phase = RootfsManagerPhase.idle;
    message = '已删除：${removed.join('、')}';
    notifyListeners();
  }
}

Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      finder,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
  }
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await _scrollTo(tester, finder);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Finder _field(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  setUp(AccessState.resetForTesting);

  testWidgets('chroot grant survives page recreation without another probe', (
    tester,
  ) async {
    final bridge = _FakeBridge(_environment(installed: true, version: '1.0.0'));
    Widget page() => MaterialApp(
      home: LinuxSettingsScreen(
        bridge: bridge,
        executor: _FakeExecutor(),
        release: _release,
      ),
    );
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    expect(bridge.supportCalls, 0);
    await _tapVisible(tester, find.text('检查 chroot 支持'));
    expect(bridge.supportCalls, 0);
    await _tapVisible(tester, find.widgetWithText(FilledButton, '继续检查'));
    expect(bridge.supportCalls, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.text('Root 可用'));
    expect(find.text('Root 可用'), findsOneWidget);
    expect(find.text('重新检查 chroot 支持'), findsOneWidget);
    expect(bridge.supportCalls, 1);

    // An existing grant never bypasses the command confirmation dialog.
    final command = _field('命令');
    await _scrollTo(tester, command);
    await tester.enterText(command, 'ls');
    await _tapVisible(tester, find.widgetWithText(FilledButton, '运行'));
    expect(find.text('运行 Linux 命令'), findsOneWidget);
    await _tapVisible(tester, find.widgetWithText(TextButton, '取消'));
    expect(bridge.supportCalls, 1);
  });
  testWidgets('download requires confirmation then installs rootfs', (
    tester,
  ) async {
    final executor = _FakeExecutor();
    final bridge = _FakeBridge(_environment());
    final manager = _FakeManager(_environment());
    addTearDown(manager.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: LinuxSettingsScreen(
          bridge: bridge,
          executor: executor,
          manager: manager,
          release: _release,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('未安装'), findsOneWidget);
    expect(manager.startCalls, 0);

    await _tapVisible(tester, find.text('下载并安装'));
    expect(
      find.text('GET https://example.invalid/releases/test-rootfs.tar.gz'),
      findsOneWidget,
    );
    expect(find.textContaining('SHA-256'), findsWidgets);
    await _tapVisible(tester, find.widgetWithText(TextButton, '取消'));
    expect(manager.startCalls, 0);

    await _tapVisible(tester, find.text('下载并安装'));
    await _tapVisible(tester, find.widgetWithText(FilledButton, '开始下载'));
    expect(manager.startCalls, 1);
    expect(find.text('暂停下载'), findsOneWidget);
    manager.completeDownload();
    await tester.pumpAndSettle();
    expect(find.textContaining('已安装 Test rootfs 1.0.0'), findsOneWidget);
    expect(find.text('更新 / 重装'), findsOneWidget);
    expect(find.text('卸载'), findsOneWidget);
  });

  testWidgets('download can be paused and resumed from the page', (
    tester,
  ) async {
    final executor = _FakeExecutor();
    final bridge = _FakeBridge(_environment());
    final manager = _FakeManager(_environment());
    addTearDown(manager.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: LinuxSettingsScreen(
          bridge: bridge,
          executor: executor,
          manager: manager,
          release: _release,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _tapVisible(tester, find.text('下载并安装'));
    await _tapVisible(tester, find.widgetWithText(FilledButton, '开始下载'));
    expect(manager.startCalls, 1);
    expect(find.text('暂停下载'), findsOneWidget);
    await _tapVisible(tester, find.text('暂停下载'));
    expect(manager.pauseCalls, 1);
    expect(find.text('继续下载'), findsOneWidget);
    await _tapVisible(tester, find.text('继续下载'));
    expect(manager.resumeCalls, 1);
    expect(find.textContaining('已安装 Test rootfs 1.0.0'), findsOneWidget);
  });

  testWidgets('uninstall dialog lists paths and passes project choice', (
    tester,
  ) async {
    final executor = _FakeExecutor();
    final environment = _environment(installed: true, version: '1.0.0');
    final bridge = _FakeBridge(environment);
    await tester.pumpWidget(
      MaterialApp(
        home: LinuxSettingsScreen(
          bridge: bridge,
          executor: executor,
          release: _release,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _tapVisible(tester, find.text('卸载'));
    expect(find.textContaining('/data/files/linux/rootfs'), findsOneWidget);
    expect(find.textContaining('/data/files/linux/downloads'), findsOneWidget);
    expect(find.textContaining('/data/files/linux/projects'), findsWidgets);
    await tester.tap(find.text('同时删除项目文件'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '确认卸载'));
    await tester.pumpAndSettle();
    expect(bridge.uninstallCalls, 1);
    expect(bridge.lastDeleteProjects, isTrue);
    expect(find.textContaining('已删除'), findsOneWidget);
    expect(find.text('下载并安装'), findsOneWidget);
  });

  testWidgets('chroot support check shows fixed command and result', (
    tester,
  ) async {
    final executor = _FakeExecutor();
    final bridge = _FakeBridge(_environment());
    await tester.pumpWidget(
      MaterialApp(
        home: LinuxSettingsScreen(
          bridge: bridge,
          executor: executor,
          release: _release,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _tapVisible(tester, find.text('检查 chroot 支持'));
    expect(find.text(linuxChrootSupportCommand), findsOneWidget);
    expect(linuxChrootSupportCommand, contains('command -v mknod'));
    await _tapVisible(tester, find.widgetWithText(FilledButton, '继续检查'));
    expect(bridge.supportCalls, 1);
    expect(find.text('Root 可用'), findsOneWidget);
    expect(find.text('/system/bin/chroot'), findsOneWidget);
    expect(find.text('/system/bin/mknod'), findsOneWidget);
    expect(find.text('aarch64'), findsOneWidget);
  });

  testWidgets('terminal confirms, streams output and handles cancel', (
    tester,
  ) async {
    final executor = _FakeExecutor();
    final bridge = _FakeBridge(_environment(installed: true, version: '1.0.0'));
    await tester.pumpWidget(
      MaterialApp(
        home: LinuxSettingsScreen(
          bridge: bridge,
          executor: executor,
          release: _release,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final commandField = _field('命令');
    await _scrollTo(tester, commandField);
    await tester.enterText(commandField, 'ls -la');
    await _tapVisible(tester, find.widgetWithText(FilledButton, '运行'));
    expect(find.text('运行 Linux 命令'), findsOneWidget);
    expect(find.text('ls -la'), findsWidgets);
    expect(find.textContaining('挂载：/dev（临时 tmpfs'), findsOneWidget);
    expect(find.textContaining('命令在 chroot 内以应用 UID 运行'), findsWidgets);
    await _tapVisible(tester, find.widgetWithText(FilledButton, '继续运行'));
    expect(executor.starts.single['command'], 'ls -la');
    expect(executor.starts.single['workingDirectory'], '.');
    executor.output('task-1', 'hello\n');
    await tester.pump();
    expect(find.textContaining('hello'), findsWidgets);
    executor.done('task-1');
    await tester.pumpAndSettle();
    expect(find.text('成功'), findsOneWidget);

    executor.nextId = 'task-2';
    await tester.enterText(commandField, 'sleep 99');
    await _tapVisible(tester, find.widgetWithText(FilledButton, '运行'));
    await _tapVisible(tester, find.widgetWithText(FilledButton, '继续运行'));
    await _tapVisible(tester, find.widgetWithText(OutlinedButton, '取消任务'));
    expect(executor.cancels, ['task-2']);
    expect(find.textContaining('正在取消'), findsOneWidget);
    executor.done('task-2', status: 'cancelled', exitCode: null);
    await tester.pumpAndSettle();
    expect(find.text('已取消'), findsWidgets);
    expect(executor.starts.length, 2);
  });

  testWidgets(
    'Linux page confirms the interactive mount list instead of both modes',
    (tester) async {
      final executor = _FakeExecutor();
      await tester.pumpWidget(
        MaterialApp(
          home: LinuxSettingsScreen(
            bridge: _FakeBridge(
              _environment(installed: true, version: '1.0.0'),
            ),
            executor: executor,
            release: _release,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _tapVisible(tester, find.text('手动 PTY 模式'));
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('terminal-command-node -i')),
      );
      await _tapVisible(tester, find.widgetWithText(FilledButton, '运行'));
      expect(find.textContaining('挂载：/dev/pts'), findsOneWidget);
      expect(find.textContaining('挂载：/dev（'), findsOneWidget);
      expect(find.textContaining('挂载：/home/dragon/projects'), findsOneWidget);
      await _tapVisible(tester, find.widgetWithText(TextButton, '取消'));
      expect(executor.starts, isEmpty);
    },
  );

  testWidgets('uncertain cancel is reported as unknown without retry', (
    tester,
  ) async {
    final executor = _FakeExecutor()..cancelStatus = 'unknown';
    final bridge = _FakeBridge(_environment(installed: true, version: '1.0.0'));
    await tester.pumpWidget(
      MaterialApp(
        home: LinuxSettingsScreen(
          bridge: bridge,
          executor: executor,
          release: _release,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final commandField = _field('命令');
    await _scrollTo(tester, commandField);
    await tester.enterText(commandField, 'sleep 99');
    await _tapVisible(tester, find.widgetWithText(FilledButton, '运行'));
    await _tapVisible(tester, find.widgetWithText(FilledButton, '继续运行'));
    await _tapVisible(tester, find.widgetWithText(OutlinedButton, '取消任务'));
    expect(find.text('结果未知'), findsOneWidget);
    expect(find.textContaining('不会自动重试'), findsOneWidget);
    expect(executor.starts.length, 1);
  });

  testWidgets('git remote target is shown redacted before push', (
    tester,
  ) async {
    final executor = _FakeExecutor();
    final bridge = _FakeBridge(_environment(installed: true, version: '1.0.0'));
    await tester.pumpWidget(
      MaterialApp(
        home: LinuxSettingsScreen(
          bridge: bridge,
          executor: executor,
          release: _release,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.widgetWithText(OutlinedButton, '推送'), findsNothing);
    await _tapVisible(tester, find.byKey(const ValueKey('git-tools-toggle')));
    await _tapVisible(tester, find.widgetWithText(OutlinedButton, '推送'));
    expect(find.textContaining('请先点击“查看远程”'), findsOneWidget);
    expect(executor.starts, isEmpty);

    await _tapVisible(tester, find.widgetWithText(OutlinedButton, '查看远程'));
    await _tapVisible(tester, find.widgetWithText(FilledButton, '继续'));
    expect(executor.starts.single['command'], 'git remote -v');
    executor.output(
      'task-1',
      'origin\thttps://user:pass@example.com/repo.git (fetch)\n',
    );
    executor.done('task-1');
    await tester.pumpAndSettle();
    expect(
      find.textContaining('https://***@example.com/repo.git'),
      findsWidgets,
    );
    expect(find.textContaining('user:pass'), findsNothing);

    executor.nextId = 'task-2';
    await _tapVisible(tester, find.widgetWithText(OutlinedButton, '推送'));
    expect(find.text('推送到远程'), findsOneWidget);
    expect(
      find.textContaining('https://***@example.com/repo.git'),
      findsWidgets,
    );
    await _tapVisible(tester, find.widgetWithText(FilledButton, '继续'));
    expect(executor.starts.length, 2);
    expect(executor.starts.last['command'], 'git push');
  });

  testWidgets('Linux page explains the separate output approval', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: LinuxSettingsScreen(
          bridge: _FakeBridge(_environment(installed: true)),
          executor: _FakeExecutor(),
          release: _release,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.text('权限与边界'));
    expect(find.textContaining('模型工具调用尚未接入'), findsNothing);
    expect(find.textContaining('单独确认'), findsOneWidget);
  });

  testWidgets('narrow large-text Linux page has no overflow', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final executor = _FakeExecutor();
    final bridge = _FakeBridge(_environment(installed: true, version: '1.0.0'));
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.8)),
          child: child!,
        ),
        home: LinuxSettingsScreen(
          bridge: bridge,
          executor: executor,
          release: _release,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -1200));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.drag(find.byType(ListView), const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'bundled Ubuntu explains automatic preparation and manual install',
    (tester) async {
      final bridge = _FakeBridge(_environment());
      final manager = LinuxRootfsManager(
        bridge: bridge,
        release: _bundledRelease,
        autoInstallBundled: false,
      );
      addTearDown(manager.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: LinuxSettingsScreen(
            bridge: bridge,
            executor: _FakeExecutor(),
            manager: manager,
            release: _bundledRelease,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Ubuntu rootfs'), findsNothing);
      expect(
        find.text('内置 Bundled rootfs 1.0.0 · 4 B，无需手动下载。'),
        findsOneWidget,
      );
      await _scrollTo(tester, find.text('安装内置 Ubuntu'));
      expect(find.text('安装内置 Ubuntu'), findsOneWidget);
      await _tapVisible(tester, find.text('安装内置 Ubuntu'));
      expect(find.text('安装内置 Ubuntu 环境'), findsOneWidget);
      expect(find.textContaining('从安装包解出'), findsOneWidget);
      expect(find.textContaining('不访问网络'), findsOneWidget);
      await _tapVisible(tester, find.widgetWithText(TextButton, '取消'));
    },
  );
}
