import 'dart:convert';

import 'package:dragonbone/agents/agent_channels.dart';
import 'package:dragonbone/chat/chat_session_store.dart';
import 'package:dragonbone/main.dart';
import 'package:dragonbone/models/model_catalog.dart';
import 'package:dragonbone/models/model_profile_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _parent = ModelProfile(
  id: 'main',
  label: '主渠道',
  protocol: 'openai',
  endpoint: 'https://main.example/v1',
  model: 'primary',
);
const _secondary = ModelProfile(
  id: 'child',
  label: '副渠道',
  protocol: 'gemini',
  endpoint: 'https://child.example/v1beta',
  model: 'secondary',
);

class _Keys implements ApiKeyStore {
  final data = <String, String>{'main': 'main-secret', 'child': 'child-secret'};
  @override
  Future<String?> read({String profileId = 'default'}) async => data[profileId];
  @override
  Future<void> write(String value, {String profileId = 'default'}) async {
    data[profileId] = value;
  }

  @override
  Future<void> delete({String profileId = 'default'}) async {
    data.remove(profileId);
  }
}

class _Client implements ChatClient {
  final calls = <(Uri, String, Map<String, Object>)>[];
  @override
  Future<String> complete(
    Uri uri,
    String apiKey,
    Map<String, Object> body,
  ) async {
    calls.add((uri, apiKey, body));
    if (calls.length == 1) {
      return '[[DRAGONBONE_DELEGATE]]\n{"agent":"gemini","task":"只检查一个测试"}\n[[/DRAGONBONE_DELEGATE]]';
    }
    return '独立子任务的答复';
  }
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Finder _key(String id) => find.byKey(ValueKey(id));

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({'persona.memory': '不要传给分支'});
    final store = await ModelProfileStore.open();
    await store.saveProfile(_parent);
    await store.saveProfile(_secondary);
  });

  test(
    'route references share credentials without fallback or endpoint reuse',
    () async {
      await AgentSlot.gemini.bind(_secondary);
      await AgentSlot.codex.bind(_secondary);
      final selected = await AgentTarget.load(_parent);
      expect(selected.map((e) => e.alias), ['current', 'codex', 'gemini']);
      expect(selected.last.identity, isNot(contains('child.example')));
      final store = await ModelProfileStore.open();
      await store.saveProfile(
        _secondary.copyWith(endpoint: 'https://changed.example'),
      );
      expect(
        (await AgentTarget.load(_parent)).last.identity,
        isNot(selected.last.identity),
      );
      await store.deleteProfile('child');
      expect((await AgentTarget.load(_parent)).single.profile, _parent);
      expect(await store.loadActiveId(), 'main');
    },
  );

  test('rejects unknown, multiple or oversized delegation requests', () {
    const target = AgentTarget(null, _parent);
    String proposal(String id, String task) =>
        '[[DRAGONBONE_DELEGATE]]${jsonEncode({'agent': id, 'task': task})}[[/DRAGONBONE_DELEGATE]]';
    expect(parseDelegation('普通回复', [target]), isNull);
    final valid = proposal('current', 'task');
    expect(parseDelegation(valid, [target])?.task, 'task');
    for (final invalid in [
      valid + valid,
      proposal('random', 'foo'),
      proposal('current', 'x' * 2001),
    ]) {
      expect(() => parseDelegation(invalid, [target]), throwsFormatException);
    }
  });

  test(
    'both CLI routes send only allowed text and SSE fields to loopback',
    () async {
      for (final slot in [AgentSlot.codex, AgentSlot.gemini]) {
        final target = AgentTarget(
          slot,
          ModelProfile(
            id: AgentSlot.bridgeId,
            label: '本机 CLI',
            protocol: 'openai',
            endpoint: AgentSlot.bridgeUrl,
            model: slot.cli!,
          ),
        );
        http.Request? captured;
        final client = DefaultChatClient(
          clientFactory: () => MockClient((r) async {
            captured = r;
            return http.Response.bytes(
              utf8.encode(
                ': waiting\n\ndata: {"choices":[{"delta":{"content":"文字"},"finish_reason":null}]}\n\ndata: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n',
              ),
              200,
              headers: {'content-type': 'text/event-stream'},
            );
          }),
        );
        final text = await target.run(client, 'pairing-code', [
          {
            'role': 'user',
            'content': '任务',
            'images': ['attachment'],
          },
        ], ChatCancellation()).join();
        expect(text, '文字');
        expect(
          captured!.url.toString(),
          '${AgentSlot.bridgeUrl}/chat/completions',
        );
        expect(captured!.headers['authorization'], 'Bearer pairing-code');
        expect(captured!.followRedirects, isFalse);
        final payload = jsonDecode(captured!.body) as Map;
        expect(payload.keys, unorderedEquals(['model', 'stream', 'messages']));
        expect(payload['model'], slot.cli);
        expect(payload['messages'].last, {'role': 'user', 'content': '任务'});
      }
    },
  );

  testWidgets(
    'API presets use separate protocols and never auto-save or probe',
    (tester) async {
      final keys = _Keys();
      await tester.pumpWidget(
        MaterialApp(home: ModelSettingsScreen(keyStore: keys)),
      );
      await tester.pumpAndSettle();
      for (final (slot, endpoint) in [
        ('codex', 'https://api.openai.com/v1'),
        ('gemini', 'https://generativelanguage.googleapis.com/v1beta'),
      ]) {
        await _tap(tester, find.byTooltip('模型渠道'));
        await _tap(tester, _key('agent-route-$slot'));
        await _tap(tester, _key('agent-new-api'));
        expect(
          tester.widget<TextField>(_key('channel-endpoint')).controller!.text,
          endpoint,
        );
        expect(
          tester.widget<TextField>(_key('channel-api-key')).controller!.text,
          isEmpty,
        );
        await _tap(tester, find.byTooltip('返回渠道列表'));
      }
      expect((await (await ModelProfileStore.open()).loadProfiles()).length, 2);
      expect(keys.data.length, 2);
    },
  );

  testWidgets(
    'pair once for two local CLIs without copying secrets into preferences',
    (tester) async {
      final keys = _Keys();
      const code = '0123456789abcdef0123456789abcdef';
      final calls = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ModelSettingsScreen(
            keyStore: keys,
            modelLoader:
                ({required protocol, required baseUri, required apiKey}) async {
                  calls.add('$protocol $baseUri $apiKey');
                  return const [
                    AvailableModel(id: 'codex'),
                    AvailableModel(id: 'gemini-cli'),
                  ];
                },
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final id in ['codex', 'gemini']) {
        await _tap(tester, find.byTooltip('模型渠道'));
        await _tap(tester, _key('agent-route-$id'));
        await _tap(tester, _key('agent-use-cli'));
        if (id == 'codex') {
          expect(calls, isEmpty);
          await tester.enterText(_key('bridge-token'), code);
        }
        await _tap(tester, find.text('验证本机桥并保存'));
      }
      expect(calls, List.filled(2, 'openai ${AgentSlot.bridgeUrl} $code'));
      final store = await ModelProfileStore.open();
      expect(
        (await store.loadProfiles()).last.availableModels,
        containsAll(['codex', 'gemini-cli']),
      );
      expect(await store.loadActiveId(), 'main');
      expect(keys.data[AgentSlot.bridgeId], code);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys().map(prefs.get).join(), isNot(contains(code)));
      expect((await AgentTarget.load(null)).map((t) => t.profile.model), [
        'codex',
        'gemini-cli',
      ]);
    },
  );

  test(
    'branch budgets cannot overwrite other sessions or reopen evicted work',
    () async {
      const store = ChatSessionStore();
      final first = await store.create();
      final second = await store.create();
      await store.saveTeam(first.id, {'v': 'one'});
      await store.saveTeam(second.id, {'v': 'two'});
      await expectLater(
        store.saveTeam(first.id, {'v': 'a' * ChatSessionStore.maxTeamBytes}),
        throwsStateError,
      );
      expect(await store.loadTeam(first.id), {'v': 'one'});
      await store.saveTeam(first.id, null);
      expect(await store.loadTeam(first.id), isNull);
      expect(await store.loadTeam(second.id), {'v': 'two'});
      await store.saveTeam('missing', {'v': 'discard'});
      expect(await store.loadTeam('missing'), isNull);
    },
  );

  testWidgets('failed CLI discovery does not persist or replace an API key', (
    tester,
  ) async {
    final keys = _Keys();
    await tester.pumpWidget(
      MaterialApp(
        home: ModelSettingsScreen(
          keyStore: keys,
          modelLoader: ({
            required protocol,
            required baseUri,
            required apiKey,
          }) async => const [AvailableModel(id: 'codex')],
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.byTooltip('模型渠道'));
    await _tap(tester, _key('agent-route-gemini'));
    await _tap(tester, _key('agent-use-cli'));
    await tester.enterText(
      _key('bridge-token'),
      '0123456789abcdef0123456789abcdef',
    );
    await _tap(tester, find.text('验证本机桥并保存'));
    expect(find.textContaining('本机桥未找到所选 CLI'), findsOneWidget);
    expect(keys.data.keys, unorderedEquals(['main', 'child']));
    expect(await (await ModelProfileStore.open()).loadProfiles(), [
      _parent,
      _secondary,
    ]);
    expect(await AgentTarget.load(null), isEmpty);
  });

  for (final approve in [false, true]) {
    testWidgets(
      'main delegation approval=$approve, no history leak or replay after restart',
      (tester) async {
        final client = _Client();
        final keys = _Keys();
        const sessions = ChatSessionStore();
        await AgentSlot.gemini.bind(_secondary);
        Widget screen() => MaterialApp(
          home: ChatScreen(
            client: client,
            keyStore: keys,
            sessionStore: sessions,
          ),
        );
        await tester.pumpWidget(screen());
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '请委派，主对话私有内容');
        await tester.tap(find.byTooltip('发送'));
        await tester.pumpAndSettle();
        expect(find.text('主模型请求派出子代理'), findsOneWidget);
        expect(client.calls, hasLength(1));
        await _tap(tester, find.text(approve ? '确认派出' : '拒绝委派'));
        final id = (await sessions.load()).currentId!;
        if (!approve) {
          expect(client.calls, hasLength(1));
          expect(await sessions.loadTeam(id), isNull);
          return;
        }
        expect(client.calls, hasLength(2));
        final (uri, key, body) = client.calls.last;
        expect(uri.host, 'child.example');
        expect(key, 'child-secret');
        expect(body['messages'], [
          {'role': 'user', 'content': '只检查一个测试'},
        ]);
        expect(body['system'], isNot(contains('不要传给分支')));
        expect(body['system'], isNot(contains('linux_run')));
        final saved = jsonEncode(await sessions.loadTeam(id));
        expect(saved, contains('独立子任务的答复'));
        expect(saved, isNot(contains('child-secret')));
        expect(saved, isNot(contains('child.example')));
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        await tester.pumpWidget(screen());
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '原有草稿');
        await _tap(tester, _key('chat-agents'));
        expect(_key('team-branch-1'), findsOneWidget);
        expect(client.calls, hasLength(2));
        for (final id in ['team-select-1', 'team-draft']) {
          final button = _key(id);
          await tester.dragUntilVisible(
            button.hitTestable(),
            find.byType(ListView),
            const Offset(0, -120),
          );
          await tester.tap(button);
          await tester.pumpAndSettle();
        }
        final draft = tester
            .widget<TextField>(find.byType(TextField))
            .controller!
            .text;
        expect(draft, startsWith('原有草稿\n【Gemini CLI'));
        expect(draft, endsWith('独立子任务的答复'));
        expect(client.calls, hasLength(2));
        await _tap(tester, find.byTooltip('清空当前会话'));
        await _tap(tester, find.text('清空会话'));
        expect(await sessions.loadTeam(id), isNull);
      },
    );
  }
}
