import 'dart:async';

import 'package:dragonbone/chat_history_store.dart';
import 'package:dragonbone/linux_environment.dart';
import 'package:dragonbone/linux_tasks.dart';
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
  final bodies = <Map<String, Object>>[];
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
    } else {
      yield '命令已完成：文件已列出';
    }
  }
}

class _ImmediateExecutor implements LinuxExecutor {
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
    Future<void>.microtask(() {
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
    });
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
