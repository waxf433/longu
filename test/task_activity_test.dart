import 'dart:convert';

import 'package:dragonbone/linux_environment.dart';
import 'package:dragonbone/linux_tasks.dart';
import 'package:dragonbone/task_activity.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Executor implements LinuxExecutor {
  late void Function(LinuxTaskEvent event) emit;
  int starts = 0;
  final stops = <String>[];
  String reply = 'cancel_requested';
  bool disposed = false;

  @override
  void listen(void Function(LinuxTaskEvent event) onEvent) => emit = onEvent;

  @override
  Future<String> start({
    required String command,
    required String workingDirectory,
  }) async => 'task-${++starts}';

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
