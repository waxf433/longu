import 'dart:async';
import 'dart:convert';

import 'package:dragonbone/chat/call_options.dart';
import 'package:dragonbone/chat/chat_call_ui.dart' show CallDetails;
import 'package:dragonbone/chat/chat_history_store.dart';
import 'package:dragonbone/chat/chat_session_store.dart';
import 'package:dragonbone/main.dart';
import 'package:dragonbone/models/model_profile_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class _StreamTransport extends http.BaseClient {
  final input = StreamController<List<int>>();
  final sent = <Map<String, dynamic>>[];
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    sent.add(
      jsonDecode((request as http.Request).body) as Map<String, dynamic>,
    );
    return http.StreamedResponse(input.stream, 200);
  }
}

class _Keys implements ApiKeyStore {
  @override
  Future<String?> read({String profileId = 'default'}) async => 'test';
  @override
  Future<void> write(String value, {String profileId = 'default'}) async {}
  @override
  Future<void> delete({String profileId = 'default'}) async {}
}

const _profile = ModelProfile(
  id: 'choice',
  label: '日常',
  protocol: 'openai',
  endpoint: 'https://example.test/v1',
  model: 'gpt-5',
  models: ['gpt-5', 'second'],
  modelGroups: {'second': '工作'},
);

void main() {
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({'persona.memory': '仅限本机'});
    await ModelProfileStore().saveProfile(_profile);
  });
  test('automatic mode leaves provider payloads untouched', () {
    for (final api in ThinkingApi.values) {
      final payload = <String, Object?>{};
      api.apply(payload, ThinkingMode.automatic);
      expect(payload, isEmpty);
    }
    for (final (protocol, id, mode, field, want)
        in <(String, String, ThinkingMode, String, Object)>[
          ('openai', 'gpt-5', ThinkingMode.high, 'reasoning_effort', 'high'),
          (
            'openai',
            'deepseek-v4-pro',
            ThinkingMode.off,
            'thinking',
            {'type': 'disabled'},
          ),
          (
            'anthropic',
            'claude-sonnet-4-6',
            ThinkingMode.on,
            'thinking',
            {'type': 'adaptive'},
          ),
          ('ollama', 'qwen3', ThinkingMode.on, 'think', true),
          (
            'gemini',
            'gemini-2.5-flash',
            ThinkingMode.low,
            'generationConfig',
            {
              'thinkingConfig': {
                'includeThoughts': true,
                'thinkingBudget': 1024,
              },
            },
          ),
        ]) {
      final payload = <String, Object?>{};
      ThinkingApi.forModel(protocol, id).apply(payload, mode);
      expect(payload[field], want);
    }
  });

  testWidgets(
    'per-chat options change the request and separate provider details from history',
    (tester) async {
      final initial = const ChatHistoryStore().save(const [
        ChatHistoryMessage(text: '旧消息', isUser: true),
        ChatHistoryMessage(text: '旧回答', isUser: false),
      ]);
      await tester.pump();
      await initial;
      final transport = _StreamTransport();
      await tester.pumpWidget(
        MaterialApp(
          home: ChatScreen(
            keyStore: _Keys(),
            client: DefaultChatClient(clientFactory: () => transport),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '测试消息');
      expect(
        find.descendant(
          of: find.byTooltip('调用设置'),
          matching: find.text('gpt-5'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('调用设置'));
      await tester.pumpAndSettle();
      expect(find.text('仅影响当前聊天窗口'), findsOneWidget);
      expect(find.text('gpt-5'), findsWidgets);
      await tester.tap(find.text('高'));
      await tester.tap(find.text('携带对话上下文'));
      await tester.tap(find.text('使用人格与记忆'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('应用到当前对话'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用到当前对话'));
      await tester.pumpAndSettle();
      expect(find.text('测试消息'), findsOneWidget);
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      expect(transport.sent.single['reasoning_effort'], 'high');
      final sentMessages = transport.sent.single['messages'] as List;
      expect(sentMessages.length, 2);
      expect((sentMessages.first as Map)['role'], 'system');
      expect(
        (sentMessages.first as Map)['content'],
        contains('DRAGONBONE_TOOL'),
      );
      expect((sentMessages.first as Map)['content'], isNot(contains('仅限本机')));
      expect(sentMessages.last, {'role': 'user', 'content': '测试消息'});
      transport.input.add(
        utf8.encode(
          'data: {"choices":[{"delta":{"reasoning_content":"服务返回的摘要"}}]}\n\n',
        ),
      );
      await tester.pumpAndSettle();
      final island = find.byKey(const ValueKey('builtin-island-strip'));
      expect(
        find.descendant(of: island, matching: find.textContaining('思考中')),
        findsOneWidget,
      );
      final thinkingDetail = find.ancestor(
        of: find.textContaining('思考中'),
        matching: find.byType(CallDetails),
      );
      expect(thinkingDetail, findsOneWidget);
      expect(find.text('服务返回的摘要'), findsNothing);
      await tester.tap(
        find.descendant(
          of: thinkingDetail,
          matching: find.textContaining('思考中'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('服务返回的摘要'), findsNothing);
      expect(find.textContaining('为避免展示隐藏的内部推理内容'), findsOneWidget);
      expect(find.text('本次调用未启用工具执行器，暂无工具调用记录。'), findsOneWidget);
      transport.input.add(
        utf8.encode(
          'data: {"choices":[{"delta":{"content":"正文回复"},"finish_reason":"stop"}]}\n\n',
        ),
      );
      await tester.pumpAndSettle();
      unawaited(transport.input.close());
      await tester.pumpAndSettle();
      expect(find.text('正文回复'), findsOneWidget);
      expect(find.text('服务返回的摘要'), findsNothing);
      await tester.tap(find.textContaining('思考详情'));
      await tester.pumpAndSettle();
      expect(find.textContaining('为避免展示隐藏的内部推理内容'), findsOneWidget);
      expect(find.text('本次调用未启用工具执行器，暂无工具调用记录。'), findsOneWidget);
      final saved = (await SharedPreferences.getInstance()).getString(
        ChatHistoryStore.storageKey,
      )!;
      expect(saved, contains('正文回复'));
      expect(saved, isNot(contains('服务返回的摘要')));
    },
  );

  testWidgets('home model shortcut shares grouping and search with chat', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: HomeScreen(themeMode: ThemeMode.dark, onThemeModeChanged: (_) {}),
      ),
    );
    await tester.pumpAndSettle();
    await tester.dragFrom(const Offset(180, 330), const Offset(-300, 0));
    await tester.pumpAndSettle();
    final sessionPanel = find.text('会话信息').evaluate().isNotEmpty;
    expect(sessionPanel, isTrue);
    expect(find.text('我的模型'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭面板'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(AppBar), matching: find.text('gpt-5')),
    );
    await tester.pumpAndSettle();
    expect(find.text('选择模型'), findsOneWidget);
    expect(find.text('当前使用'), findsOneWidget);
    expect(find.text('gpt-5'), findsWidgets);
    expect(find.text('管理模型渠道'), findsOneWidget);
    expect(find.textContaining('workspace'), findsNothing);
    expect(find.text('工作'), findsOneWidget);
    await tester.tap(find.byTooltip('全部收起'));
    await tester.pumpAndSettle();
    expect(find.text('second'), findsNothing);
    await tester.tap(find.byTooltip('搜索模型'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'SEC');
    await tester.pumpAndSettle();
    await tester.tap(find.text('second'));
    await tester.pumpAndSettle();
    expect((await ModelProfileStore().loadActiveProfile())!.model, 'gpt-5');
    expect(
      find.descendant(of: find.byType(AppBar), matching: find.text('second')),
      findsOneWidget,
    );
    await tester.dragFrom(const Offset(180, 330), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(find.text('会话信息'), findsOneWidget);
    expect(find.text('我的模型'), findsOneWidget);
    final drawer = find.byKey(const ValueKey('home-drawer'));
    final settings = find.descendant(of: drawer, matching: find.text('设置'));
    await tester.scrollUntilVisible(
      settings,
      120,
      scrollable: find.descendant(
        of: drawer,
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    expect(settings.hitTestable(), findsOneWidget);
    await tester.tap(settings);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('搜索设置'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '分组');
    await tester.pumpAndSettle();
    expect(find.text('模型'), findsOneWidget);
    expect(find.text('权限管理'), findsNothing);
    await tester.tap(find.text('模型'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('按渠道'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('编辑渠道'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('model selection updates only the current session binding', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const sessions = ChatSessionStore();
    final session = await sessions.create(
      profileId: _profile.id,
      model: 'gpt-5',
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: HomeScreen(
          themeMode: ThemeMode.dark,
          onThemeModeChanged: (_) {},
          sessionStore: sessions,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(AppBar), matching: find.text('gpt-5')),
    );
    await tester.pumpAndSettle();
    final model = find.text('second');
    await tester.ensureVisible(model);
    await tester.pumpAndSettle();
    await tester.tap(model);
    await tester.pumpAndSettle();

    final snapshot = await sessions.load();
    expect(snapshot.currentId, session.id);
    expect(snapshot.current!.profileId, _profile.id);
    expect(snapshot.current!.model, 'second');
    expect((await ModelProfileStore().loadActiveProfile())!.model, 'gpt-5');
    expect(tester.takeException(), isNull);
  });
}
