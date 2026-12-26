import 'dart:convert';

import 'package:dragonbone/main.dart';
import 'package:dragonbone/models/model_profile_store.dart';
import 'package:dragonbone/home/runtime_dashboard.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Keys implements ApiKeyStore {
  @override
  Future<String?> read({String profileId = 'default'}) async =>
      'key-$profileId';
  @override
  Future<void> write(String value, {String profileId = 'default'}) async =>
      fail('Selecting a model should not rewrite its key');
  @override
  Future<void> delete({String profileId = 'default'}) async =>
      fail('Unexpected key deletion');
}

const first = ModelProfile(
  id: 'one',
  label: '服务甲',
  protocol: 'openai',
  endpoint: 'https://one.example/v1',
  model: '同名模型',
);
const second = ModelProfile(
  id: 'two',
  label: '服务乙',
  protocol: 'openai',
  endpoint: 'https://two.example/v1/chat/completions',
  model: '同名模型',
  models: ['同名模型', '编程模型'],
);

Future<void> tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  late ModelProfileStore store;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = await ModelProfileStore.open();
    await store.saveProfile(first);
    await store.saveProfile(second);
  });
  testWidgets(
    'custom groups persist, editing is not selection, and radios distinguish identical ids',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: ModelSettingsScreen(keyStore: _Keys()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('自定义'), findsOneWidget);
      await tap(tester, find.text('服务乙'));
      await tap(tester, find.byTooltip('返回渠道列表'));
      expect(await store.loadActiveId(), 'one');
      await tap(
        tester,
        find.byKey(const ValueKey(('group-toggle', false, 'two'))),
      );
      await tap(tester, find.byKey(const ValueKey(('two', '同名模型'))));
      expect(await store.loadActiveId(), 'two');
      await tap(tester, find.byTooltip('管理 编程模型'));
      await tap(tester, find.text('移动到分组'));
      await tester.enterText(find.byType(TextField), '工作');
      await tap(tester, find.text('确定'));
      expect((await store.loadActiveProfile())!.modelGroups, {'编程模型': '工作'});
      expect(find.text('工作'), findsOneWidget);
      await tap(tester, find.text('工作'));
      await tap(tester, find.text('编程模型'));
      expect((await store.loadActiveProfile())!.model, '编程模型');
      expect(
        (await SharedPreferences.getInstance()).getString('model.name'),
        '编程模型',
      );
      await tap(tester, find.text('工作'));
      expect(find.byKey(const ValueKey(('two', '编程模型'))), findsNothing);
      expect(find.text('当前使用'), findsOneWidget);
      expect(find.text('编程模型'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'floating chat preserves drafts and uses the chosen service, key, model and real response parser',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final sent = <http.Request>[];
      final client = DefaultChatClient(
        clientFactory: () => MockClient((request) async {
          sent.add(request);
          return http.Response.bytes(
            utf8.encode('{"choices":[{"message":{"content":"收到测试"}}]}'),
            200,
          );
        }),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: ChatScreen(floating: true, client: client, keyStore: _Keys()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('floating-composer')), findsOneWidget);
      await tester.enterText(find.byType(TextField), '保持草稿');
      await tap(tester, find.byTooltip('展开聊天'));
      await tap(tester, find.byTooltip('恢复悬浮'));
      await tap(tester, find.byTooltip('切换模型'));
      await tap(tester, find.text('编程模型'));
      expect(find.text('保持草稿'), findsOneWidget);
      expect(sent, isEmpty);
      await tap(tester, find.byTooltip('发送'));
      expect(
        sent.single.url.toString(),
        'https://two.example/v1/chat/completions',
      );
      expect(sent.single.headers['Authorization'], 'Bearer key-two');
      expect(jsonDecode(sent.single.body)['model'], '编程模型');
      expect(find.text('收到测试'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'only confirmed chat probe sends fixed text, never persona or history',
    (tester) async {
      final sent = <http.Request>[];
      final client = DefaultChatClient(
        clientFactory: () => MockClient((request) async {
          sent.add(request);
          return http.Response(
            'data: {"choices":[{"delta":{"content":"yes"},"finish_reason":"stop"}]}\n\n',
            200,
          );
        }),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: RuntimeDashboard(
                chatClient: client,
                runtimeLoader: () async => null,
                profileLoader: () async => first,
                keyLoader: (_) async => 'fake',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tap(tester, find.text('测试对话'));
      await tap(tester, find.text('取消'));
      expect(sent, isEmpty);
      await tap(tester, find.text('测试对话'));
      await tap(tester, find.text('发送测试'));
      expect(jsonDecode(sent.single.body)['messages'], [
        {'role': 'user', 'content': '请只回复：你好'},
      ]);
      expect(find.textContaining('对话已接通'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
