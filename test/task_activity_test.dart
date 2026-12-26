import 'dart:convert';

import 'package:dragonbone/linux/linux_environment.dart';
import 'package:dragonbone/linux/linux_tasks.dart';
import 'package:dragonbone/tasks/project_check_bookmarks.dart';
import 'package:dragonbone/tasks/task_activity.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Executor implements LinuxExecutor {
  late void Function(LinuxTaskEvent event) emit;
  int starts = 0;
  final requests = <(String, String)>[];
  final stops = <String>[];
  String reply = 'cancel_requested';
  bool failStart = false;
  bool disposed = false;

  @override
  void listen(void Function(LinuxTaskEvent event) onEvent) => emit = onEvent;

  @override
  Future<String> start({
    required String command,
    required String workingDirectory,
  }) async {
    requests.add((command, workingDirectory));
    starts++;
    if (failStart) throw StateError('mock start failure');
    return 'task-$starts';
  }

  @override
  Future<String> cancel(String taskId) async {
    stops.add(taskId);
    return reply;
  }

  @override
  void dispose() => disposed = true;
}

void main() {
  late _Executor executor;
  late LinuxTaskController tasks;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    executor = _Executor();
    tasks = LinuxTaskController(executor: executor);
    addTearDown(tasks.dispose);
  });

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(home: TaskActivityScreen(controller: tasks)),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  testWidgets('shows no synthetic work and never owns the shared runtime', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('暂无任务记录'), findsOneWidget);
    expect(find.textContaining('不按会话区分'), findsOneWidget);
    expect(find.text('停止任务'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(executor.starts, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(executor.disposed, isFalse);
  });

  testWidgets('reads persisted history, masking credentials without replay', (
    tester,
  ) async {
    const past = LinuxTask(
      id: 'previous',
      command: 'git fetch https://user:example@example.org/repo',
      workingDirectory: 'demo',
      status: LinuxTaskStatus.failed,
      startedAt: 1700000000000,
      exitCode: 128,
      errorOutput: 'https://user:example@example.org/repo failed',
      message: '无法连接',
    );
    SharedPreferences.setMockInitialValues({
      LinuxTaskController.storageKey: jsonEncode([past.toJson()]),
    });
    await open(tester);
    expect(find.text('失败'), findsOneWidget);
    expect(find.text('退出码：128'), findsOneWidget);
    expect(find.text('无法连接'), findsNothing);
    await tap(tester, 'git fetch https://***@example.org/repo');
    expect(find.text('工作目录：demo'), findsOneWidget);
    expect(find.text('无法连接'), findsOneWidget);
    expect(find.text('https://***@example.org/repo failed'), findsOneWidget);
    expect(find.textContaining('user:example'), findsNothing);
    expect(find.text('停止任务'), findsNothing);
    expect(executor.starts, 0);
    expect(executor.stops, isEmpty);
  });

  Future<void> chooseProject(WidgetTester tester, String path) async {
    await tap(tester, '检查本机项目');
    await tester.enterText(find.byType(TextFormField), path);
    await tap(tester, '查看命令');
  }

  testWidgets('rejects outside and base directories without starting a task', (
    tester,
  ) async {
    await open(tester);
    await chooseProject(tester, '../outside');
    expect(find.text('工作目录不能包含 ..'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '/tmp');
    await tap(tester, '查看命令');
    expect(find.text('工作目录必须相对于项目目录'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), './');
    await tap(tester, '查看命令');
    expect(find.text('请选择工作区下的一个项目目录'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '  ');
    await tap(tester, '查看命令');
    expect(find.text('请输入项目目录名（不含控制字符）'), findsOneWidget);
    await tap(tester, '取消');
    expect(executor.requests, isEmpty);
  });

  testWidgets('runs exactly the previewed fixed check only after approval', (
    tester,
  ) async {
    await open(tester);
    await chooseProject(tester, './examples//my repo');
    expect(
      find.text('工作目录：/home/dragon/projects/examples/my repo'),
      findsOneWidget,
    );
    expect(executor.requests, isEmpty);
    await tap(tester, '取消');
    expect(executor.requests, isEmpty);
    await chooseProject(tester, './examples//my repo');
    final preview = tester
        .widget<SelectableText>(find.byType(SelectableText))
        .data!;
    expect(preview, contains('git --git-dir=.git --work-tree=.'));
    expect(preview, contains('GIT_ALLOW_PROTOCOL= GIT_TERMINAL_PROMPT=0'));
    expect(preview, contains('pwd -P'));
    expect(preview, contains('[ -d .git ] && [ ! -L .git ]'));
    expect(preview, contains('GIT_OPTIONAL_LOCKS=0'));
    expect(preview, contains('GIT_CONFIG_NOSYSTEM=1'));
    expect(preview, contains('GIT_CONFIG_GLOBAL=/dev/null'));
    expect(preview, contains('GIT_NO_LAZY_FETCH=1'));
    expect(preview, contains('config --includes --name-only --list)" ||'));
    expect(preview, contains('无法读取 Git 配置，检查已停止'));
    expect(preview, contains('filter."*'));
    expect(preview, contains('core.fsmonitor=false'));
    expect(preview, contains('core.hooksPath=/dev/null'));
    expect(
      preview,
      contains('status --short --branch --ignore-submodules=all'),
    );
    await tap(tester, '确认检查');
    expect(executor.requests, [(preview, 'examples/my repo')]);
    expect(find.text('运行中'), findsOneWidget);
    executor.emit(
      const LinuxTaskEvent(
        taskId: 'task-1',
        type: 'done',
        status: 'failed',
        exitCode: 128,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('退出码：128'), findsOneWidget);
    expect(find.text('失败'), findsOneWidget);
    expect(find.text('记住项目'), findsNothing);
    expect(find.text('历史记录 · 1'), findsOneWidget);
    expect(executor.starts, 1);
  });

  testWidgets('successful project check keeps output in one history entry', (
    tester,
  ) async {
    await open(tester);
    await chooseProject(tester, 'demo');
    await tap(tester, '确认检查');
    expect(find.text('本机项目 · Git 状态'), findsOneWidget);
    executor.emit(
      const LinuxTaskEvent(
        taskId: 'task-1',
        type: 'output',
        text: '## main\n M README.md',
      ),
    );
    executor.emit(
      const LinuxTaskEvent(
        taskId: 'task-1',
        type: 'done',
        status: 'succeeded',
        exitCode: 0,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('本机项目 · Git 状态'), findsOneWidget);
    expect(find.text('历史记录 · 1'), findsOneWidget);
    expect(find.text('成功'), findsOneWidget);
    expect(find.text('退出码：0'), findsOneWidget);
    expect(find.text('## main\n M README.md'), findsOneWidget);
    expect(find.text('停止任务'), findsNothing);
    expect(executor.requests, hasLength(1));
  });

  testWidgets('remembering a successful check stores only its path', (
    tester,
  ) async {
    await open(tester);
    await chooseProject(tester, 'demo');
    await tap(tester, '确认检查');
    executor.emit(
      const LinuxTaskEvent(
        taskId: 'task-1',
        type: 'output',
        text: 'fixture-output',
      ),
    );
    executor.emit(
      const LinuxTaskEvent(
        taskId: 'task-1',
        type: 'done',
        status: 'succeeded',
        exitCode: 0,
      ),
    );
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.get(ProjectCheckBookmarks.storageKey), isNull);
    await tester.ensureVisible(find.text('记住项目'));
    await tap(tester, '记住项目');
    expect(prefs.getStringList(ProjectCheckBookmarks.storageKey), ['demo']);
    expect(find.text('已记项目'), findsOneWidget);
    expect(executor.requests, hasLength(1));
  });

  testWidgets(
    'saved shortcuts never run without fresh approval and can be removed',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        ProjectCheckBookmarks.storageKey: ['nested/demo'],
      });
      await open(tester);
      expect(executor.requests, isEmpty);
      await tap(tester, 'nested/demo');
      expect(
        find.text('工作目录：/home/dragon/projects/nested/demo'),
        findsOneWidget,
      );
      expect(executor.requests, isEmpty);
      await tap(tester, '取消');
      expect(executor.requests, isEmpty);
      await tap(tester, 'nested/demo');
      await tap(tester, '确认检查');
      expect(executor.requests.single.$2, 'nested/demo');
      expect(executor.requests.single.$1, contains('status --short --branch'));
      executor.emit(
        const LinuxTaskEvent(
          taskId: 'task-1',
          type: 'done',
          status: 'succeeded',
          exitCode: 0,
        ),
      );
      await tester.pumpAndSettle();
      final remove = find.byTooltip('移除已记项目');
      await tester.ensureVisible(remove);
      await tester.tap(remove);
      await tester.pumpAndSettle();
      await tap(tester, '取消');
      expect(await ProjectCheckBookmarks.instance.load(), ['nested/demo']);
      await tester.tap(remove);
      await tester.pumpAndSettle();
      await tap(tester, '确认移除');
      expect(await ProjectCheckBookmarks.instance.load(), isEmpty);
      expect(tasks.history.single.workingDirectory, 'nested/demo');
      expect(executor.requests, hasLength(1));
    },
  );

  testWidgets('project stop requires confirmation and preserves final state', (
    tester,
  ) async {
    await open(tester);
    await chooseProject(tester, 'demo');
    await tap(tester, '确认检查');
    await tap(tester, '停止任务');
    await tap(tester, '继续运行');
    expect(executor.stops, isEmpty);
    await tap(tester, '停止任务');
    await tap(tester, '确认停止');
    expect(executor.stops, ['task-1']);
    expect(find.text('正在取消…'), findsOneWidget);
    expect(find.text('已取消'), findsNothing);
    executor.emit(
      const LinuxTaskEvent(taskId: 'task-1', type: 'done', status: 'cancelled'),
    );
    await tester.pumpAndSettle();
    expect(find.text('历史记录 · 1'), findsOneWidget);
    expect(find.text('已取消'), findsOneWidget);
    expect(find.text('停止任务'), findsNothing);
    expect(executor.requests, hasLength(1));
    expect(executor.stops, ['task-1']);
  });

  testWidgets('failed project launch is recorded without retry', (
    tester,
  ) async {
    executor.failStart = true;
    await open(tester);
    await chooseProject(tester, 'demo');
    await tap(tester, '确认检查');
    expect(find.text('失败'), findsOneWidget);
    expect(find.text('历史记录 · 1'), findsOneWidget);
    expect(find.textContaining('不会自动重试'), findsOneWidget);
    expect(find.text('停止任务'), findsNothing);
    expect(executor.requests, hasLength(1));
  });

  testWidgets('approval cannot displace a newly started Linux task', (
    tester,
  ) async {
    await open(tester);
    await chooseProject(tester, 'demo');
    await tasks.run(command: 'existing task', workingDirectory: '.');
    await tap(tester, '确认检查');
    expect(executor.requests, [('existing task', '.')]);
    expect(find.text('已有 Linux 任务在运行；本次检查未启动。'), findsOneWidget);
  });

  testWidgets('streams both outputs and shows a finished run only once', (
    tester,
  ) async {
    await open(tester);
    await tasks.run(command: 'git status', workingDirectory: 'demo');
    executor.emit(
      const LinuxTaskEvent(taskId: 'task-1', type: 'output', text: 'main'),
    );
    executor.emit(
      const LinuxTaskEvent(
        taskId: 'task-1',
        type: 'output',
        stream: 'stderr',
        text: 'warning',
      ),
    );
    await tester.pump();
    expect(find.text('运行中'), findsOneWidget);
    expect(find.text('git status'), findsOneWidget);
    expect(find.text('main'), findsOneWidget);
    expect(find.text('warning'), findsOneWidget);
    executor.emit(
      const LinuxTaskEvent(
        taskId: 'task-1',
        type: 'done',
        status: 'succeeded',
        exitCode: 0,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('历史记录 · 1'), findsOneWidget);
    expect(find.text('成功'), findsOneWidget);
    expect(find.text('退出码：0'), findsOneWidget);
    expect(find.text('main'), findsOneWidget);
    expect(find.text('停止任务'), findsNothing);
    await tasks.clearHistory();
    await tester.pumpAndSettle();
    expect(find.text('git status'), findsNothing);
    expect(executor.starts, 1);
  });

  testWidgets('stopping needs approval and waits for a terminal event', (
    tester,
  ) async {
    await tasks.run(command: 'sleep 20', workingDirectory: '.');
    await open(tester);
    await tap(tester, '停止任务');
    await tap(tester, '继续运行');
    expect(executor.stops, isEmpty);
    await tap(tester, '停止任务');
    executor.emit(
      const LinuxTaskEvent(taskId: 'task-1', type: 'output', text: 'live'),
    );
    await tap(tester, '确认停止');
    expect(executor.stops, ['task-1']);
    expect(find.text('正在取消…'), findsOneWidget);
    expect(find.text('已取消'), findsNothing);
    await tap(tester, '停止任务');
    expect(find.text('确认停止'), findsNothing);
    executor.emit(
      const LinuxTaskEvent(taskId: 'task-1', type: 'done', status: 'cancelled'),
    );
    await tester.pumpAndSettle();
    expect(find.text('已取消'), findsOneWidget);
    expect(find.text('live'), findsOneWidget);
    expect(executor.stops, ['task-1']);
    expect(executor.starts, 1);
  });

  testWidgets('stale confirmation cannot stop the next task', (tester) async {
    await tasks.run(command: 'sleep 1', workingDirectory: '.');
    await open(tester);
    await tap(tester, '停止任务');
    executor.emit(
      const LinuxTaskEvent(taskId: 'task-1', type: 'done', status: 'succeeded'),
    );
    await tasks.run(command: 'sleep 2', workingDirectory: '.');
    await tap(tester, '确认停止');
    expect(executor.stops, isEmpty);
    expect(find.text('sleep 2'), findsOneWidget);
    expect(tasks.busy, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(executor.disposed, isFalse);
    expect(executor.stops, isEmpty);
  });

  testWidgets('uncertain stop stays unknown without retry on a narrow phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    executor.reply = 'unknown';
    await tasks.run(command: 'sleep 3', workingDirectory: '.');
    await open(tester);
    await tap(tester, '停止任务');
    await tap(tester, '确认停止');
    expect(find.text('结果未知'), findsOneWidget);
    expect(find.textContaining('不会自动重试'), findsOneWidget);
    expect(find.text('停止任务'), findsNothing);
    expect(executor.stops, ['task-1']);
    expect(executor.starts, 1);
    expect(tester.takeException(), isNull);
  });
}
