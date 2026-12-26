import 'dart:async';

import 'package:dragonbone/agents/agent_team.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<String> calls;
  late Map<String, StreamController<String>> streams;
  late AgentTeamController controller;

  setUp(() {
    calls = <String>[];
    streams = <String, StreamController<String>>{};
    controller = AgentTeamController(
      run: (agentId, messages, cancellation) {
        calls.add('$agentId:${messages.map((item) => item['role']).join(',')}');
        final stream = StreamController<String>();
        streams[agentId] = stream;
        cancellation.whenCancelled.then((_) {
          if (!stream.isClosed) stream.close();
        });
        return stream.stream;
      },
    );
  });

  tearDown(() {
    controller.dispose();
    for (final stream in streams.values) {
      stream.close();
    }
  });

  test(
    'keeps plain-text branch history and limits active work to three',
    () async {
      await controller.delegate('agent-a', '整理风险');
      await controller.delegate('agent-b', '整理测试');
      await controller.delegate('agent-c', '整理边界');
      await controller.delegate('agent-d', '整理文档');

      expect(controller.count, 4);
      expect(controller.runningCount, 3);
      expect(controller.queuedCount, 1);
      expect(calls, hasLength(3));
      expect(calls.first, 'agent-a:user');

      streams['agent-a']!.add('风险');
      streams['agent-a']!.close();
      await Future<void>.delayed(Duration.zero);
      expect(controller.runningCount, 3);
      expect(calls, contains('agent-d:user'));

      for (final agent in ['agent-b', 'agent-c', 'agent-d']) {
        streams[agent]!.close();
      }
      await Future<void>.delayed(Duration.zero);
      expect(controller.runningCount, 0);
      await controller.delegate('agent-a', '补充一个建议');
      expect(controller.count, 5);
      expect(calls.where((call) => call.startsWith('agent-a:')).length, 2);
    },
  );

  test(
    'stopAll cancels active work and never dispatches queued work',
    () async {
      await controller.delegate('one', '第一项');
      await controller.delegate('two', '第二项');
      await controller.delegate('three', '第三项');
      await controller.delegate('four', '排队项');
      expect(controller.runningCount, 3);

      controller.stopAll();
      await Future<void>.delayed(Duration.zero);
      expect(controller.runningCount, 0);
      expect(controller.queuedCount, 0);
      expect(calls, isNot(contains('four:user')));
    },
  );

  test('runner errors are sanitized and output stays bounded', () async {
    final local = AgentTeamController(
      run: (agentId, messages, cancellation) async* {
        if (agentId == 'error') {
          throw StateError('secret-api-key=do-not-show');
        }
        yield List<String>.filled(
          AgentTeamController.maxReplyLength + 20,
          'x',
        ).join();
      },
    );
    addTearDown(local.dispose);
    await local.delegate('error', '失败');
    await local.delegate('long', '过长');
    await Future<void>.delayed(Duration.zero);
    expect(local.count, 2);
    expect(local.runningCount, 0);
    final saved = local.snapshot();
    final branches = (saved['branches']! as List).cast<Map>();
    final failed = (branches.first['turns'] as List).single as Map;
    final truncated = (branches.last['turns'] as List).single as Map;
    expect(failed['status'], 'failed');
    expect(failed['output'], isEmpty);
    expect(saved.toString(), isNot(contains('do-not-show')));
    expect(truncated['status'], 'truncated');
    expect(truncated['output'], hasLength(AgentTeamController.maxReplyLength));
  });

  testWidgets(
    'snapshot flushes partial output and restores active work as interrupted',
    (tester) async {
      await controller.delegate('opaque-ref', '保存中的任务');
      streams['opaque-ref']!.add('已经收到的一段');
      await tester.pump();
      final saved = controller.snapshot();
      final rawBranches = saved['branches']! as List;
      final rawBranch = rawBranches.single as Map;
      final rawTurn = (rawBranch['turns'] as List).single as Map;
      expect(rawTurn['status'], 'running');
      expect(rawTurn['output'], '已经收到的一段');

      final callsBeforeRestore = calls.length;
      var replayed = false;
      final restored = AgentTeamController(
        run: (agentId, messages, cancellation) {
          replayed = true;
          return const Stream<String>.empty();
        },
      );
      addTearDown(restored.dispose);
      restored.restore(saved);
      expect(restored.count, 1);
      expect(restored.runningCount, 0);
      expect(calls.length, callsBeforeRestore);
      expect(replayed, isFalse);

      final savedAgain = restored.snapshot();
      final restoredAgainBranch =
          (savedAgain['branches']! as List).single as Map;
      final restoredAgainTurn =
          (restoredAgainBranch['turns'] as List).single as Map;
      expect(restoredAgainTurn['status'], 'interrupted');
      expect(restoredAgainTurn['output'], '已经收到的一段');

      await tester.pumpWidget(
        MaterialApp(
          home: AgentTeamPage(
            controller: restored,
            agents: const {'opaque-ref': '离线模型'},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('已经收到的一段'), findsOneWidget);
      expect(find.text('已中断'), findsOneWidget);
      controller.stopAll();
      restored.dispose();
    },
  );

  test('bad snapshots are ignored and never create runnable work', () {
    controller.restore(null);
    controller.restore(<String, Object>{
      'version': 1,
      'branches': <Object>[
        <String, Object>{'number': 1, 'agentId': '', 'turns': <Object>[]},
      ],
    });
    expect(controller.count, 0);
    expect(controller.runningCount, 0);
  });

  testWidgets(
    'shows available labels, confirms delegation, and returns draft',
    (tester) async {
      final result = <String?>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => FilledButton(
              onPressed: () async {
                final value = await Navigator.push<String>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => AgentTeamPage(
                      controller: controller,
                      agents: const {'opaque-a': '本地模型 · Gemini'},
                    ),
                  ),
                );
                result.add(value);
              },
              child: const Text('打开'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      expect(find.text('本地模型 · Gemini'), findsOneWidget);
      expect(find.textContaining('不自动回传'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('team-member-0')));
      await tester.enterText(
        find.byKey(const ValueKey('team-prompt')),
        '给出离线建议',
      );
      await tester.tap(find.byKey(const ValueKey('team-delegate')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('team-confirm')), findsOneWidget);
      expect(calls, isEmpty);
      await tester.tap(find.byKey(const ValueKey('team-confirm')));
      await tester.pumpAndSettle();
      streams['opaque-a']!
        ..add('建议内容')
        ..close();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('建议内容'), findsOneWidget);

      final list = find.byType(ListView);
      final select = find.byKey(const ValueKey('team-select-1'));
      final draft = find.byKey(const ValueKey('team-draft'));
      await tester.dragUntilVisible(
        select.hitTestable(),
        list,
        const Offset(0, -120),
      );
      await tester.tap(select);
      await tester.pumpAndSettle();
      await tester.dragUntilVisible(
        draft.hitTestable(),
        list,
        const Offset(0, -120),
      );
      await tester.tap(draft);
      await tester.pumpAndSettle();
      expect(calls, ['opaque-a:user']);
      expect(result.single, contains('建议内容'));
      expect(result.single, contains('本地模型 · Gemini'));
    },
  );

  testWidgets('a follow-up does not inherit the previous result selection', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(420, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await controller.delegate('opaque-a', '第一轮');
    streams['opaque-a']!
      ..add('第一轮答复')
      ..close();
    await tester.pumpWidget(
      MaterialApp(
        home: AgentTeamPage(
          controller: controller,
          agents: const {'opaque-a': '本地模型'},
        ),
      ),
    );
    await tester.pumpAndSettle();
    final selected = find.byKey(const ValueKey('team-select-1'));
    await tester.tap(selected);
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(selected).value, isTrue);
    await tester.tap(find.byKey(const ValueKey('team-open-1')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('team-follow-up-input')),
      '补充',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('team-follow-up')));
    await tester.pumpAndSettle();
    expect(calls, ['opaque-a:user', 'opaque-a:user,assistant,user']);
    streams['opaque-a']!
      ..add('第二轮答复')
      ..close();
    await tester.pumpAndSettle();
    expect(find.text('第二轮答复'), findsOneWidget);
    expect(tester.widget<Checkbox>(selected).value, isFalse);
  });

  testWidgets('long tasks can be reviewed and cancelled before dispatch', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AgentTeamPage(
          controller: controller,
          agents: const {'opaque-a': '本地模型'},
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('team-member-0')));
    await tester.enterText(
      find.byKey(const ValueKey('team-prompt')),
      '长' * AgentTeamController.maxTaskLength,
    );
    await tester.pumpAndSettle();
    final delegate = find.byKey(const ValueKey('team-delegate'));
    await tester.ensureVisible(delegate);
    await tester.pumpAndSettle();
    await tester.tap(delegate);
    await tester.pumpAndSettle();
    expect(find.text('确认委派？'), findsOneWidget);
    final review = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(review).position;
    expect(position.maxScrollExtent, greaterThan(0));
    await tester.drag(review, const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThan(0));
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    expect(controller.count, 0);
  });

  testWidgets('changed channel preserves a result but disables follow-up', (
    tester,
  ) async {
    final local = AgentTeamController(
      run: (agentId, messages, cancellation) =>
          Stream<String>.fromIterable(['完成']),
    );
    addTearDown(local.dispose);
    await local.delegate('old-agent', '旧任务');
    await tester.pumpWidget(
      MaterialApp(
        home: AgentTeamPage(
          controller: local,
          agents: const <String, String>{},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('原渠道已变更'), findsOneWidget);
    expect(find.text('原渠道已变更，结果仍可带回但不可续发。'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('team-open-1')));
    await tester.pumpAndSettle();
    expect(find.text('原渠道已变更，保留结果但不可续发。'), findsOneWidget);
    expect(find.text('追问此子代理'), findsNothing);
  });
}
