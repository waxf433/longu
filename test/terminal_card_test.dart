import 'package:dragonbone/linux/linux_environment.dart';
import 'package:dragonbone/linux/linux_tasks.dart';
import 'package:dragonbone/linux/terminal_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

LinuxEnvironment _environment({bool installed = true}) => LinuxEnvironment(
  filesDir: '/data/files',
  rootfsDir: '/data/files/linux/rootfs',
  downloadsDir: '/data/files/linux/downloads',
  projectsDir: '/data/files/linux/projects',
  freeBytes: 2 * 1024 * 1024 * 1024,
  totalBytes: 8 * 1024 * 1024 * 1024,
  rootfsBytes: installed ? 105 * 1024 * 1024 : 0,
  downloadsBytes: 0,
  projectsBytes: 2048,
  projectCount: 1,
  appUid: 10123,
  abis: const ['arm64-v8a'],
  supported: true,
  rootfs: LinuxRootfsState(
    installed: installed,
    version: installed ? '24.04.5' : null,
  ),
);

class _FakeBridge extends LinuxBridge {
  _FakeBridge(this.environment);
  final LinuxEnvironment environment;
  @override
  Future<LinuxEnvironment> getEnvironment() async => environment;
}

class _FakeExecutor implements LinuxExecutor {
  void Function(LinuxTaskEvent event)? _onEvent;
  final starts = <Map<String, String>>[];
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
    return 'task-1';
  }

  @override
  Future<String> cancel(String taskId) async => 'cancel_requested';

  @override
  void dispose() {}

  void emit(LinuxTaskEvent event) => _onEvent?.call(event);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('terminal card confirms and shows task output', (tester) async {
    final executor = _FakeExecutor();
    final controller = LinuxTaskController(executor: executor);
    addTearDown(controller.dispose);
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: TerminalCard(
              controller: controller,
              bridge: _FakeBridge(_environment()),
              onOpen: () => opened++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('终端'), findsOneWidget);
    await tester.tap(find.text('终端'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Ubuntu 24.04.5'), findsWidgets);
    final commandField = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == '命令',
    );
    await tester.ensureVisible(commandField);
    await tester.enterText(commandField, 'ls -la');
    final run = find.widgetWithText(FilledButton, '运行');
    await tester.ensureVisible(run);
    await tester.tap(run);
    await tester.pumpAndSettle();
    expect(find.text('运行 Linux 命令'), findsOneWidget);
    expect(find.text('ls -la'), findsWidgets);
    await tester.tap(find.widgetWithText(FilledButton, '继续运行'));
    await tester.pumpAndSettle();
    expect(executor.starts.single['command'], 'ls -la');
    expect(executor.starts.single['workingDirectory'], '.');
    executor.emit(
      const LinuxTaskEvent(
        taskId: 'task-1',
        type: 'output',
        stream: 'stdout',
        text: 'file.txt\n',
      ),
    );
    await tester.pump();
    expect(find.textContaining('file.txt'), findsWidgets);
    executor.emit(
      const LinuxTaskEvent(
        taskId: 'task-1',
        type: 'done',
        status: 'succeeded',
        exitCode: 0,
        rootUsed: true,
        runsAsAppUid: true,
        mounts: ['/proc'],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('成功'), findsOneWidget);
    await tester.ensureVisible(find.text('打开 Linux 环境'));
    await tester.tap(find.text('打开 Linux 环境'));
    await tester.pump();
    expect(opened, 1);
  });

  testWidgets('terminal card disables run without installed rootfs', (
    tester,
  ) async {
    final executor = _FakeExecutor();
    final controller = LinuxTaskController(executor: executor);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: TerminalCard(
              controller: controller,
              bridge: _FakeBridge(_environment(installed: false)),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('终端'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Ubuntu rootfs 未安装'), findsWidgets);
    final run = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '运行'),
    );
    expect(run.onPressed, isNull);
  });

  testWidgets('drawer command shortcuts only fill the draft', (tester) async {
    final executor = _FakeExecutor();
    final controller = LinuxTaskController(executor: executor);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: TerminalCard(
              controller: controller,
              bridge: _FakeBridge(_environment()),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('终端'));
    await tester.pumpAndSettle();

    final shortcut = find.byKey(const ValueKey('terminal-command-pwd'));
    await tester.ensureVisible(shortcut);
    await tester.tap(shortcut);
    await tester.pump();

    final commandField = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == '命令',
    );
    expect(tester.widget<TextField>(commandField).controller?.text, 'pwd');
    expect(executor.starts, isEmpty);
  });

  testWidgets('drawer previews only PTY mounts and cancelling starts nothing', (
    tester,
  ) async {
    final executor = _FakeExecutor();
    final controller = LinuxTaskController(executor: executor);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: TerminalCard(
              controller: controller,
              bridge: _FakeBridge(_environment()),
            ),
          ),
        ),
      ),
    );
    for (final target in [
      find.text('终端'),
      find.text('手动 PTY 模式'),
      find.byKey(const ValueKey('terminal-command-node -i')),
      find.widgetWithText(FilledButton, '运行'),
    ]) {
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }
    expect(find.textContaining('挂载：/dev/pts'), findsOneWidget);
    expect(find.textContaining('挂载：/dev（'), findsOneWidget);
    expect(find.textContaining('挂载：/home/dragon/projects'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(controller.current, isNull);
    expect(executor.starts, isEmpty);
  });
}
