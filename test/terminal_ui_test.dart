import 'dart:async';

import 'package:dragonbone/linux/linux_environment.dart';
import 'package:dragonbone/linux/linux_tasks.dart';
import 'package:dragonbone/linux/terminal_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

List<String> _mockClipboard(WidgetTester tester, Future<void> reply) {
  final writes = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      writes.add((call.arguments as Map)['text'] as String);
      await reply;
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return writes;
}

class _PtyBridge extends LinuxBridge {
  late void Function(LinuxTaskEvent) emit;
  final writes = <(String, String)>[];
  final reply = Completer<void>();

  @override
  void listenTaskEvents(void Function(LinuxTaskEvent) onEvent) =>
      emit = onEvent;

  @override
  Future<String> startInteractive({
    required String command,
    required String workingDirectory,
  }) async => command;

  @override
  Future<void> writeInput(String taskId, String text) async {
    writes.add((taskId, text));
    await reply.future;
  }

  @override
  void dispose() {}
}

Future<LinuxTaskController> _showInput(
  WidgetTester tester,
  _PtyBridge bridge,
) async {
  SharedPreferences.setMockInitialValues({});
  final tasks = LinuxTaskController(executor: NativeLinuxExecutor(bridge));
  addTearDown(tasks.dispose);
  await tasks.run(command: 'first', workingDirectory: '.', interactive: true);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ListenableBuilder(
          listenable: tasks,
          builder: (context, _) => TerminalInteractiveInput(
            controller: tasks,
            taskId: tasks.current!.id,
          ),
        ),
      ),
    ),
  );
  return tasks;
}

void main() {
  test('terminal display removes bounded ANSI controls and CR redraws', () {
    expect(
      terminalDisplayText('\u001b[31mred\u001b[0m\r\nnext\u0000'),
      'red\nnext�',
    );
  });

  testWidgets('shared shortcuts include Node and npm commands', (tester) async {
    final selected = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TerminalCommandSuggestions(onSelected: selected.add),
        ),
      ),
    );

    expect(
      find.byKey(const ValueKey('terminal-command-node --version')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('terminal-command-npm --version')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('terminal-command-node -i')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('terminal-command-npm run')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('terminal-command-node -i')));
    expect(selected, ['node -i']);
  });

  testWidgets('shared output viewer bounds long output and offers copy', (
    tester,
  ) async {
    final reply = Completer<void>();
    final writes = _mockClipboard(tester, reply.future);
    final lines = List<String>.generate(400, (index) => 'line-$index');
    final text = '\x1b[32mstart\x1b[0m\n${lines.join('\n')}';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TerminalOutputView(
            label: '标准输出',
            text: text,
            maxCharacters: 120,
            maxHeight: 100,
          ),
        ),
      ),
    );

    expect(find.text('标准输出'), findsOneWidget);
    expect(find.textContaining('当前仅显示前 120 个字符'), findsOneWidget);
    expect(find.byTooltip('复制标准输出'), findsOneWidget);
    await tester.tap(find.byTooltip('复制标准输出'));
    await tester.pump();
    expect(writes, [text]);
    expect(find.text('标准输出已复制'), findsNothing);
    reply.complete();
    await tester.pumpAndSettle();
    expect(find.text('标准输出已复制'), findsOneWidget);
  });

  testWidgets('a platform clipboard failure never reports success or retries', (
    tester,
  ) async {
    final reply = Completer<void>();
    final writes = _mockClipboard(tester, reply.future);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: TerminalOutputView(label: '标准错误', text: 'fixture'),
        ),
      ),
    );
    await tester.tap(find.byTooltip('复制标准错误'));
    reply.completeError(
      PlatformException(code: 'unavailable', message: 'private detail'),
    );
    await tester.pumpAndSettle();
    expect(find.text('标准错误已复制'), findsNothing);
    expect(find.text('标准错误复制失败'), findsOneWidget);
    expect(find.textContaining('private detail'), findsNothing);
    expect(writes, ['fixture']);
  });

  testWidgets('a late clipboard reply does not turn a timeout into success', (
    tester,
  ) async {
    final reply = Completer<void>();
    final writes = _mockClipboard(tester, reply.future);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: TerminalOutputView(label: '标准输出', text: 'fixture'),
        ),
      ),
    );
    await tester.tap(find.byTooltip('复制标准输出'));
    await tester.pump(const Duration(seconds: 5));
    reply.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('复制结果未知'), findsOneWidget);
    expect(find.text('标准输出已复制'), findsNothing);
    expect(writes, ['fixture']);
  });

  testWidgets(
    'PTY send only consumes the submitted draft once and control keys keep drafts',
    (tester) async {
      final bridge = _PtyBridge();
      await _showInput(tester, bridge);
      final send = find.byTooltip('发送到当前 PTY');
      await tester.enterText(find.byType(TextField), 'one\n');
      await tester.tap(send);
      await tester.tap(send);
      await tester.enterText(find.byType(TextField), 'two');
      bridge.reply.complete();
      await tester.pump();
      expect(bridge.writes, [('first', 'one\n')]);
      expect(find.text('two'), findsOneWidget);
      await tester.tap(find.text('Ctrl+C'));
      await tester.pump();
      expect(bridge.writes.last, ('first', '\u0003'));
      expect(find.text('two'), findsOneWidget);
      await tester.tap(send);
      await tester.pump();
      expect(bridge.writes.last, ('first', 'two'));
      expect(find.text('two'), findsNothing);
    },
  );

  testWidgets(
    'a PTY change discards the old draft and ignores its pending reply',
    (tester) async {
      final bridge = _PtyBridge();
      final tasks = await _showInput(tester, bridge);
      await tester.enterText(find.byType(TextField), 'first draft');
      await tester.tap(find.byTooltip('发送到当前 PTY'));
      bridge.emit(
        const LinuxTaskEvent(
          taskId: 'first',
          type: 'done',
          status: 'succeeded',
        ),
      );
      await tasks.run(
        command: 'second',
        workingDirectory: '.',
        interactive: true,
      );
      await tester.pump();
      expect(find.text('first draft'), findsNothing);
      await tester.enterText(find.byType(TextField), 'second draft');
      bridge.reply.completeError(StateError('stale'));
      await tester.pump();
      expect(find.text('second draft'), findsOneWidget);
      expect(find.textContaining('未知'), findsNothing);
      expect(bridge.writes, [('first', 'first draft')]);
    },
  );

  testWidgets(
    'an unconfirmed PTY write preserves text without claiming non-delivery',
    (tester) async {
      final bridge = _PtyBridge();
      await _showInput(tester, bridge);
      await tester.enterText(find.byType(TextField), 'draft');
      await tester.tap(find.byTooltip('发送到当前 PTY'));
      bridge.reply.completeError(StateError('private detail'));
      await tester.pumpAndSettle();
      expect(find.text('draft'), findsOneWidget);
      expect(find.textContaining('未发送'), findsNothing);
      expect(find.textContaining('写入结果未知'), findsOneWidget);
      expect(find.textContaining('private detail'), findsNothing);
      expect(bridge.writes, [('first', 'draft')]);
    },
  );
}
