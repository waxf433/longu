import 'dart:async';

import 'package:dragonbone/chat/chat_history_store.dart';
import 'package:dragonbone/linux/linux_environment.dart';
import 'package:dragonbone/linux/linux_tasks.dart';
import 'package:dragonbone/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Keys implements ApiKeyStore {
  @override
  Future<String?> read({String profileId = 'default'}) async => 'test-key';
  @override
  Future<void> write(String value, {String profileId = 'default'}) async {}
  @override
  Future<void> delete({String profileId = 'default'}) async {}
}

class _ToolClient implements StreamingChatClient {
  _ToolClient({this.requestSecondCommand = false});

  final bool requestSecondCommand;
  final bodies = <Map<String, Object>>[];
  late ChatCancellation token;
  @override
  Future<String> complete(Uri uri, String apiKey, Map<String, Object> body) =>
      throw UnimplementedError();

  @override
  Stream<String> stream(
    Uri uri,
    String apiKey,
    Map<String, Object> body, {
    required ChatCancellation cancellation,
  }) async* {
    token = cancellation;
    bodies.add({
      ...body,
      'messages': (body['messages'] as List)
          .map((entry) => Map<String, Object>.from(entry as Map))
          .toList(growable: false),
    });
    if (bodies.length == 1) {
      yield '[[DRAGONBONE_TOOL]]\n'
          '{"tool":"linux_run","command":"ls -la","working_directory":"demo"}\n'
          '[[/DRAGONBONE_TOOL]]';
    } else if (requestSecondCommand && bodies.length == 2) {
      yield '[[DRAGONBONE_TOOL]]\n'
          '{"tool":"linux_run","command":"pwd","working_directory":"demo"}\n'
          '[[/DRAGONBONE_TOOL]]';
    } else {
      yield '命令已完成：文件已列出';
    }
  }
}

class _ImmediateExecutor implements LinuxExecutor {
  _ImmediateExecutor({this.completeBeforeStartReturns = false});

  final bool completeBeforeStartReturns;
  void Function(LinuxTaskEvent event)? _onEvent;
  final starts = <Map<String, String>>[];
  final cancels = <String>[];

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
    void complete() {
      _onEvent?.call(
        const LinuxTaskEvent(
          taskId: 'tool-1',
          type: 'output',
          stream: 'stdout',
          text: 'file.txt\n',
        ),
      );
      _onEvent?.call(
        const LinuxTaskEvent(
          taskId: 'tool-1',
          type: 'done',
          status: 'succeeded',
          exitCode: 0,
          rootUsed: true,
          runsAsAppUid: true,
          mounts: ['/proc'],
        ),
      );
    }

    if (completeBeforeStartReturns) {
      complete();
    } else {
      Future<void>.microtask(complete);
    }
    return 'tool-1';
  }

  @override
  Future<String> cancel(String taskId) async {
    cancels.add(taskId);
    return 'cancel_requested';
  }

  @override
  void dispose() {}
}

class _ControlledExecutor extends _ImmediateExecutor {
  Completer<String>? firstReply;
  String nextId = 'tool-1';

  @override
  Future<String> start({
    required String command,
    required String workingDirectory,
  }) async {
    starts.add({'command': command, 'workingDirectory': workingDirectory});
    if (starts.length == 1 && firstReply != null) return firstReply!.future;
    return nextId;
  }

  void finish(String id, String output) {
    _onEvent!(
      LinuxTaskEvent(
        taskId: id,
        type: 'output',
        stream: 'stdout',
        text: output,
      ),
    );
    _onEvent!(
      LinuxTaskEvent(
        taskId: id,
        type: 'done',
        status: 'succeeded',
        exitCode: 0,
      ),
    );
  }
}

Future<void> _showChat(
  WidgetTester tester,
  _ToolClient client,
  LinuxTaskController controller,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: ChatScreen(
        client: client,
        keyStore: _Keys(),
        historyStore: const ChatHistoryStore(),
        linuxTasks: controller,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _allowTool(
  WidgetTester tester,
  _ToolClient client,
  LinuxTaskController controller,
) async {
  await _showChat(tester, client, controller);
  await tester.enterText(find.byType(TextField), '列出文件');
  await tester.tap(find.byTooltip('发送'));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(FilledButton, '允许并运行'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'model.endpoint': 'https://example.com/v1',
      'model.name': 'test-model',
      'persona.name': '小龙',
    });
  });

  testWidgets('model tool call requires confirmation then returns result', (
    tester,
  ) async {
    final client = _ToolClient();
    final executor = _ImmediateExecutor();
    final controller = LinuxTaskController(executor: executor);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ChatScreen(
          client: client,
          keyStore: _Keys(),
          historyStore: const ChatHistoryStore(),
          linuxTasks: controller,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '列出文件');
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(find.text('模型请求运行 Linux 命令'), findsOneWidget);
    expect(find.text('ls -la'), findsWidgets);
    expect(executor.starts, isEmpty);
    await tester.tap(find.widgetWithText(FilledButton, '允许并运行'));
    await tester.pumpAndSettle();
    expect(executor.starts.single['command'], 'ls -la');
    expect(executor.starts.single['workingDirectory'], 'demo');
    expect(client.bodies, hasLength(1));
    expect(find.text('发送本次工具结果？'), findsOneWidget);
    expect(find.textContaining('example.com'), findsOneWidget);
    final preview = tester
        .widget<SelectableText>(find.byType(SelectableText).last)
        .data!;
    expect(preview, contains('file.txt'));
    expect(preview, contains('"task_id":"tool-1"'));
    await tester.tap(find.widgetWithText(FilledButton, '仅发送本次'));
    await tester.pumpAndSettle();
    expect(client.bodies.length, 2);
    expect(client.bodies.first['messages'] as List, hasLength(1));
    expect(client.bodies.first['system'], contains('DRAGONBONE_TOOL'));
    final followUp = client.bodies.last['messages'] as List;
    expect(followUp.length, greaterThan(1));
    expect(
      (followUp.last as Map)['content'],
      contains('DRAGONBONE_TOOL_RESULT'),
    );
    expect((followUp.last as Map)['content'], preview);
    expect(find.textContaining('命令已完成'), findsOneWidget);
  });

  for (final allowSecond in [true, false]) {
    testWidgets(
      'single-use tool result is not resent (allow second=$allowSecond)',
      (tester) async {
        final client = _ToolClient(requestSecondCommand: true);
        final executor = _ControlledExecutor();
        final controller = LinuxTaskController(executor: executor);
        addTearDown(controller.dispose);
        await _allowTool(tester, client, controller);
        executor.finish('tool-1', 'first-only-output');
        await tester.pumpAndSettle();
        await tester.tap(find.text('仅发送本次'));
        await tester.pumpAndSettle();
        expect(client.bodies, hasLength(2));
        expect(
          client.bodies.last['messages'].toString(),
          contains('first-only-output'),
        );
        expect(find.text('pwd'), findsOneWidget);
        expect(executor.starts, hasLength(1));

        if (allowSecond) {
          executor.nextId = 'tool-2';
          await tester.tap(find.text('允许并运行'));
          await tester.pump();
          expect(executor.starts.last['command'], 'pwd');
          executor.finish('tool-2', 'second-only-output');
          await tester.pumpAndSettle();
          expect(find.textContaining('second-only-output'), findsOneWidget);
          expect(find.textContaining('first-only-output'), findsNothing);
          expect(client.bodies, hasLength(2));
          await tester.tap(find.text('仅发送本次'));
        } else {
          await tester.tap(find.text('拒绝'));
        }
        await tester.pumpAndSettle();
        expect(executor.starts, hasLength(allowSecond ? 2 : 1));
        expect(client.bodies, hasLength(3));
        final messages = client.bodies.last['messages'] as List;
        expect((messages.first as Map)['content'], '列出文件');
        expect(
          (messages.last as Map)['content'],
          contains(allowSecond ? 'second-only-output' : '"denied":true'),
        );
        expect(messages.toString(), isNot(contains('first-only-output')));
        expect(messages.toString(), isNot(contains('tool-1')));
        expect(controller.history.last.output, 'first-only-output');
      },
    );
  }

  testWidgets('accepts a task that completed before the start response', (
    tester,
  ) async {
    final client = _ToolClient();
    final executor = _ImmediateExecutor(completeBeforeStartReturns: true);
    final controller = LinuxTaskController(executor: executor);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ChatScreen(
          client: client,
          keyStore: _Keys(),
          historyStore: const ChatHistoryStore(),
          linuxTasks: controller,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '列出文件');
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '允许并运行'));
    await tester.pumpAndSettle();
    expect(executor.starts, hasLength(1));
    expect(find.text('发送本次工具结果？'), findsOneWidget);
    expect(find.textContaining('tool-1'), findsWidgets);
    await tester.tap(find.widgetWithText(TextButton, '仅保留在本机'));
    await tester.pumpAndSettle();
    expect(client.bodies, hasLength(1));
  });

  for (final dismiss in [false, true]) {
    testWidgets('keeping result local stops follow-up (dismiss=$dismiss)', (
      tester,
    ) async {
      final client = _ToolClient();
      final executor = _ImmediateExecutor();
      final controller = LinuxTaskController(executor: executor);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ChatScreen(
            client: client,
            keyStore: _Keys(),
            historyStore: const ChatHistoryStore(),
            linuxTasks: controller,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '列出文件');
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '允许并运行'));
      await tester.pumpAndSettle();
      expect(find.textContaining('file.txt'), findsOneWidget);
      if (dismiss) {
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(find.text('仅保留在本机'));
      }
      await tester.pumpAndSettle();
      expect(executor.starts, hasLength(1));
      expect(client.bodies, hasLength(1));
      expect(controller.current!.output, contains('file.txt'));
      expect(find.byTooltip('发送'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      await tester.enterText(find.byType(TextField), '下一轮');
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      expect(client.bodies, hasLength(2));
      expect(client.bodies.last.toString(), isNot(contains('file.txt')));
      expect(executor.starts, hasLength(1));
    });
  }

  testWidgets(
    'reentrant replacement cannot strand chat waiting for the old task',
    (tester) async {
      final client = _ToolClient();
      final executor = _ControlledExecutor();
      final controller = LinuxTaskController(executor: executor);
      addTearDown(controller.dispose);
      // Another surface observes completion before the chat listener does.
      controller.addListener(() {
        if (controller.current?.status == LinuxTaskStatus.succeeded &&
            executor.starts.length == 1) {
          executor.nextId = 'manual';
          unawaited(
            controller.run(command: 'ls -la', workingDirectory: 'demo'),
          );
        }
      });
      await _allowTool(tester, client, controller);
      expect(controller.current!.id, 'tool-1');
      executor.finish('tool-1', 'private result');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(controller.current!.id, 'manual');
      expect(controller.busy, isTrue);
      expect(find.byTooltip('发送'), findsOneWidget);
      expect(find.text('发送本次工具结果？'), findsNothing);
      expect(client.bodies, hasLength(1));
      expect(executor.cancels, isEmpty);
    },
  );

  testWidgets(
    'same command and reused ID cannot inherit an old result approval',
    (tester) async {
      final client = _ToolClient();
      final executor = _ControlledExecutor();
      final controller = LinuxTaskController(executor: executor);
      addTearDown(controller.dispose);
      await _allowTool(tester, client, controller);
      executor.finish('tool-1', 'old result');
      await tester.pumpAndSettle();
      expect(find.textContaining('old result'), findsOneWidget);
      await controller.run(command: 'ls -la', workingDirectory: 'demo');
      executor.finish('tool-1', 'new result');
      await tester.tap(find.widgetWithText(FilledButton, '仅发送本次'));
      await tester.pumpAndSettle();
      expect(client.bodies, hasLength(1));
      expect(find.textContaining('已被其他任务取代'), findsOneWidget);
      expect(controller.current!.output, 'new result');
      expect(executor.starts, hasLength(2));
      expect(executor.cancels, isEmpty);
    },
  );

  testWidgets('a replaced task controller cannot inherit command approval', (
    tester,
  ) async {
    final client = _ToolClient();
    final original = LinuxTaskController(executor: _ImmediateExecutor());
    final replacement = LinuxTaskController(executor: _ImmediateExecutor());
    addTearDown(original.dispose);
    addTearDown(replacement.dispose);
    await _showChat(tester, client, original);
    await tester.enterText(find.byType(TextField), '列出文件');
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(find.text('模型请求运行 Linux 命令'), findsOneWidget);
    await _showChat(tester, client, replacement);
    await tester.tap(find.widgetWithText(FilledButton, '允许并运行'));
    await tester.pumpAndSettle();
    expect(original.current, isNull);
    expect(replacement.current, isNull);
    expect(find.textContaining('未执行命令'), findsOneWidget);
    expect(client.bodies.length, 1);
  });

  testWidgets(
    'a replaced task controller invalidates a visible result approval',
    (tester) async {
      final client = _ToolClient();
      final executor = _ControlledExecutor();
      final original = LinuxTaskController(executor: executor);
      final replacement = LinuxTaskController(executor: _ControlledExecutor());
      addTearDown(original.dispose);
      addTearDown(replacement.dispose);
      await _allowTool(tester, client, original);
      executor.finish('tool-1', 'old result');
      await tester.pumpAndSettle();
      expect(find.textContaining('old result'), findsOneWidget);
      await _showChat(tester, client, replacement);
      await tester.tap(find.widgetWithText(FilledButton, '仅发送本次'));
      await tester.pumpAndSettle();
      expect(client.bodies.length, 1);
      expect(find.textContaining('未发送给在线模型'), findsOneWidget);
      expect(replacement.current, isNull);
    },
  );

  testWidgets(
    'early completion followed by chat cancellation cannot stop an identical manual command',
    (tester) async {
      final client = _ToolClient();
      final executor = _ControlledExecutor()..firstReply = Completer<String>();
      final controller = LinuxTaskController(executor: executor);
      addTearDown(controller.dispose);
      controller.addListener(() {
        if (controller.current?.status == LinuxTaskStatus.succeeded &&
            executor.starts.length == 1) {
          executor.nextId = 'manual';
          unawaited(
            controller.run(command: 'ls -la', workingDirectory: 'demo'),
          );
          client.token.cancel();
        }
      });
      await _allowTool(tester, client, controller);
      executor.finish('tool-1', 'before ack');
      executor.firstReply!.complete('tool-1');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(executor.cancels, isEmpty);
      expect(executor.starts, hasLength(2));
      expect(controller.current!.id, 'manual');
      expect(controller.cancelling, isFalse);
      expect(find.text('发送本次工具结果？'), findsNothing);
      expect(client.bodies, hasLength(1));
    },
  );

  testWidgets(
    'stopping chat during startup cancels its eventual ID once with no result follow-up',
    (tester) async {
      final client = _ToolClient();
      final executor = _ControlledExecutor()..firstReply = Completer<String>();
      final controller = LinuxTaskController(executor: executor);
      addTearDown(controller.dispose);
      await _allowTool(tester, client, controller);
      expect(executor.starts, hasLength(1));
      await tester.tap(find.byTooltip('停止生成'));
      await tester.pump();
      expect(executor.cancels, isEmpty);
      expect(controller.cancelling, isTrue);
      executor.firstReply!.complete('tool-1');
      await tester.pump();
      expect(executor.cancels, ['tool-1']);
      executor.finish('tool-1', 'late result');
      await tester.pumpAndSettle();
      expect(find.text('发送本次工具结果？'), findsNothing);
      expect(client.bodies, hasLength(1));
      expect(executor.starts, hasLength(1));
    },
  );

  testWidgets('denied model tool call is not executed and is reported back', (
    tester,
  ) async {
    final client = _ToolClient();
    final executor = _ImmediateExecutor();
    final controller = LinuxTaskController(executor: executor);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ChatScreen(
          client: client,
          keyStore: _Keys(),
          historyStore: const ChatHistoryStore(),
          linuxTasks: controller,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '列出文件');
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '拒绝'));
    await tester.pumpAndSettle();
    expect(executor.starts, isEmpty);
    expect(client.bodies.length, 2);
    final followUp = client.bodies.last['messages'] as List;
    expect((followUp.last as Map)['content'], contains('"denied":true'));
    expect(find.textContaining('命令已完成'), findsOneWidget);
  });
}
