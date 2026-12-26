import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:dragonbone/main.dart';
import 'package:dragonbone/chat/chat_history_store.dart';
import 'package:dragonbone/models/model_profile_store.dart';
import 'package:dragonbone/pet/pet_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'onboardingComplete': true});
  });

  testWidgets('first launch onboarding explains permissions step by step', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const DragonboneApp());
    await tester.pumpAndSettle();
    await tester.pumpAndSettle();

    expect(find.text('先认识龙骨'), findsOneWidget);
    final logo = find.byWidgetPredicate(
      (widget) =>
          widget is Image &&
          widget.image is AssetImage &&
          (widget.image as AssetImage).assetName ==
              'assets/images/dragonbone_icon.jpg',
    );
    expect(logo, findsOneWidget);
    expect(find.text('权限在需要时再开启'), findsNothing);
    await tester.tap(find.text('继续'));
    await tester.pumpAndSettle();
    expect(find.text('再设置陪伴方式'), findsOneWidget);
    await tester.tap(find.text('继续'));
    await tester.pumpAndSettle();
    expect(find.text('权限在需要时再开启'), findsOneWidget);
    await tester.tap(find.text('进入龙骨'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(logo, findsOneWidget);
    expect(find.text('启用悬浮桌宠'), findsNothing);
  });

  testWidgets('home opens directly to chat without extra intro cards', (
    tester,
  ) async {
    await tester.pumpWidget(const DragonboneApp());
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('龙骨'), findsNothing);
    expect(find.text('启用悬浮桌宠'), findsNothing);
    expect(find.text('语音唤醒'), findsNothing);
    expect(find.text('能力状态'), findsNothing);
    expect(find.text('Linux 环境'), findsNothing);
    expect(find.text('Root / Sui'), findsNothing);
    expect(find.textContaining('原创轻柔卡片风格'), findsNothing);
  });

  testWidgets(
    'Magpie preset opens an unsaved channel without network calls or a key',
    (tester) async {
      final keys = _MemoryApiKeyStore();
      var probes = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: ModelSettingsScreen(
            keyStore: keys,
            connectionProbe: (uri, key, {required protocol}) async {
              probes++;
              return 200;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final preset = find.byKey(const ValueKey('magpie-channel'));
      await tester.scrollUntilVisible(preset, 200);
      await tester.tap(preset);
      await tester.pumpAndSettle();
      expect(find.textContaining('不会安装或启动网关'), findsOneWidget);
      await tester.tap(find.text('预填渠道'));
      await tester.pumpAndSettle();
      expect(find.text('http://127.0.0.1:3425/v1'), findsOneWidget);
      expect(find.text('Magpie 网关'), findsOneWidget);
      expect(probes, 0);
      expect(keys.values, isEmpty);
      expect(await (await ModelProfileStore.open()).loadProfiles(), isEmpty);
    },
  );

  testWidgets('settings live only in the shortcut drawer', (tester) async {
    await tester.pumpWidget(const DragonboneApp());
    await tester.pumpAndSettle();

    expect(find.byTooltip('设置'), findsNothing);
    await tester.dragFrom(const Offset(400, 300), const Offset(-300, 0));
    await tester.pumpAndSettle();
    final drawer = find.byKey(const ValueKey('home-drawer'));
    final settings = find.descendant(of: drawer, matching: find.text('设置'));
    await tester.scrollUntilVisible(
      settings,
      160,
      scrollable: find.descendant(
        of: drawer,
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    expect(settings.hitTestable(), findsOneWidget);
    await tester.tap(settings);
    await tester.pumpAndSettle();

    expect(find.text('模型'), findsOneWidget);
    expect(find.text('人格与记忆'), findsOneWidget);
    expect(find.text('未配置'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.widgetWithText(ChoiceChip, '暗色'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('自动'), findsOneWidget);
    expect(find.text('亮色'), findsOneWidget);
    expect(find.text('暗色'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, '暗色'));
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(find.byType(SettingsScreen))).brightness,
      Brightness.dark,
    );

    await tester.scrollUntilVisible(find.text('关于'), 220);
    expect(find.text('关于'), findsOneWidget);
  });

  testWidgets(
    'home pet bar only opens settings and refreshes the current role on return',
    (tester) async {
      const channel = MethodChannel('com.longu.ll/pet');
      var petName = '月光小龙';
      var enabled = false;
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call.method);
            if (call.method == 'canDrawOverlays') return false;
            if (call.method == 'consumePendingPetAction') return null;
            return <String, Object>{
              'enabled': enabled,
              'size': 80,
              'fit': 'contain',
              'longPressMenu': false,
              'freeMovement': true,
              'petCount': 2,
              'feedCount': 1,
              'message': '摸摸收到啦',
              'petPack': <String, Object>{'name': petName},
            };
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      await tester.pumpWidget(const DragonboneApp());
      await tester.pumpAndSettle();
      await tester.dragFrom(const Offset(400, 300), const Offset(-300, 0));
      await tester.pumpAndSettle();
      final bar = find.byKey(const ValueKey('home-pet-settings'));
      expect(bar.hitTestable(), findsOneWidget);
      expect(find.text('月光小龙 · 未显示'), findsOneWidget);
      expect(tester.getSize(bar).height, lessThanOrEqualTo(88));
      expect(find.text('摸摸 2'), findsNothing);
      expect(find.text('喂食 1'), findsNothing);
      expect(find.text('摸摸收到啦'), findsNothing);
      expect(find.text('启用悬浮桌宠'), findsNothing);
      expect(find.text('外观与互动'), findsOneWidget);
      expect(calls, isNot(contains('interactWithPet')));
      await tester.tap(bar);
      await tester.pumpAndSettle();
      expect(find.byType(PetSettingsScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('home-drawer')), findsNothing);
      petName = '晨光小龙';
      enabled = true;
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.dragFrom(const Offset(400, 300), const Offset(-300, 0));
      await tester.pumpAndSettle();
      expect(find.text('晨光小龙 · 桌面陪伴中'), findsOneWidget);
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(calls, isNot(contains('interactWithPet')));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('pet chat shortcut is consumed once without duplicate pages', (
    tester,
  ) async {
    const channel = MethodChannel('com.longu.ll/pet');
    var pending = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'canDrawOverlays') return false;
          if (call.method == 'consumePendingPetAction') {
            if (!pending) return null;
            pending = false;
            return 'chat';
          }
          return <String, Object>{'enabled': false};
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    await tester.pumpWidget(const DragonboneApp());
    await tester.pumpAndSettle();
    expect(find.byType(ChatScreen), findsOneWidget);
    tester.binding.channelBuffers.push(
      'com.longu.ll/pet',
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('openChat'),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
    expect(find.byType(ChatScreen), findsOneWidget);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
      isTrue,
    );
    expect(
      Navigator.of(tester.element(find.byType(ChatScreen))).canPop(),
      isFalse,
    );
  });

  testWidgets(
    'model connection fields persist and keep the key in secure store',
    (tester) async {
      final keyStore = _MemoryApiKeyStore();
      Uri? checkedUri;
      String? checkedKey;
      String? checkedProtocol;
      await tester.pumpWidget(
        MaterialApp(
          home: ModelSettingsScreen(
            keyStore: keyStore,
            connectionProbe: (uri, key, {required protocol}) async {
              checkedUri = uri;
              checkedKey = key;
              checkedProtocol = protocol;
              return 200;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('自定义'), findsOneWidget);
      expect(find.text('准备加入'), findsNothing);
      expect(find.byType(TextField), findsNothing);
      await tester.tap(find.text('添加渠道'));
      await tester.pumpAndSettle();

      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'Dragonbone 测试');
      await tester.enterText(fields.at(1), 'https://example.com/v1');
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('channel-current-model')),
        160,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.enterText(
        find.byKey(const ValueKey('channel-current-model')),
        'dragon-model',
      );
      await tester.enterText(
        find.byKey(const ValueKey('channel-api-key')),
        'secret-test-key',
      );
      await tester.scrollUntilVisible(
        find.text('保存配置'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存配置'));
      await tester.pumpAndSettle();

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('model.endpoint'), 'https://example.com/v1');
      expect(prefs.getString('model.name'), 'dragon-model');
      expect(
        (await ModelProfileStore.open()).loadActiveProfile(),
        completion(
          isA<ModelProfile>().having(
            (profile) => profile.label,
            'label',
            'Dragonbone 测试',
          ),
        ),
      );
      final active = await (await ModelProfileStore.open()).loadActiveProfile();
      expect(keyStore.values[active!.id], 'secret-test-key');
      expect(
        await (await ModelProfileStore.open()).loadProfiles(),
        hasLength(1),
      );
      expect(find.text('配置已保存在本机'), findsOneWidget);
      expect(find.text('Dragonbone 测试'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dragonbone 测试'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('测试连接'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('测试连接'));
      await tester.pumpAndSettle();
      expect(checkedUri?.toString(), 'https://example.com/v1/models');
      expect(checkedKey, 'secret-test-key');
      expect(checkedProtocol, 'openai');
      expect(find.text('模型目录可达，尚未验证聊天回复'), findsOneWidget);
    },
  );

  testWidgets('persona details persist locally', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: PersonaSettingsScreen()));
    await tester.pumpAndSettle();

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), '小龙');
    await tester.enterText(fields.at(1), '安静但有主见');
    await tester.enterText(fields.at(2), '伙伴');
    await tester.enterText(fields.at(3), '喜欢夜间写代码');
    await tester.tap(find.text('保存人格与记忆'));
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('persona.name'), '小龙');
    expect(prefs.getString('persona.personality'), '安静但有主见');
    expect(prefs.getString('persona.address'), '伙伴');
    expect(prefs.getString('persona.memory'), '喜欢夜间写代码');
  });

  testWidgets('Gemini selection uses its models endpoint', (tester) async {
    Uri? checkedUri;
    String? checkedProtocol;
    await tester.pumpWidget(
      MaterialApp(
        home: ModelSettingsScreen(
          keyStore: _MemoryApiKeyStore(),
          connectionProbe: (uri, key, {required protocol}) async {
            checkedUri = uri;
            checkedProtocol = protocol;
            return 200;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加渠道'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Google Gemini').last);
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Gemini 测试');
    await tester.enterText(
      fields.at(1),
      'https://generativelanguage.googleapis.com/v1beta',
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('channel-current-model')),
      160,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(
      find.byKey(const ValueKey('channel-current-model')),
      'gemini-test',
    );
    await tester.enterText(
      find.byKey(const ValueKey('channel-api-key')),
      'gemini-key',
    );
    await tester.scrollUntilVisible(
      find.text('测试连接'),
      160,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('测试连接'));
    await tester.pumpAndSettle();

    expect(
      checkedUri?.toString(),
      'https://generativelanguage.googleapis.com/v1beta/models',
    );
    expect(checkedProtocol, 'gemini');
    await tester.ensureVisible(find.text('保存配置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存配置'));
    await tester.pumpAndSettle();
    final store = await ModelProfileStore.open();
    expect((await store.loadActiveProfile())!.protocol, 'gemini');
    await tester.tap(find.text('Gemini 测试'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<DropdownButtonFormField<String>>(
            find.byType(DropdownButtonFormField<String>),
          )
          .initialValue,
      'gemini',
    );
  });

  testWidgets('model settings switch between isolated saved channels', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final profileStore = await ModelProfileStore.open();
    await profileStore.saveProfile(
      const ModelProfile(
        id: 'first',
        label: '第一渠道',
        protocol: 'openai',
        endpoint: 'https://first.example/v1',
        model: 'first-model',
      ),
    );
    await profileStore.saveProfile(
      const ModelProfile(
        id: 'second',
        label: '第二渠道',
        protocol: 'anthropic',
        endpoint: 'https://second.example',
        model: 'second-model',
      ),
    );
    final keyStore = _MemoryApiKeyStore()
      ..values['first'] = 'key-first'
      ..values['second'] = 'key-second';

    await tester.pumpWidget(
      MaterialApp(home: ModelSettingsScreen(keyStore: keyStore)),
    );
    await tester.pumpAndSettle();
    expect(find.text('自定义'), findsOneWidget);
    expect(find.text('第一渠道'), findsOneWidget);
    await tester.tap(find.text('第一渠道'));
    await tester.pumpAndSettle();
    expect(find.text('第二渠道'), findsNothing);
    await tester.tap(find.byTooltip('返回渠道列表'));
    await tester.pumpAndSettle();
    final secondToggle = find.byKey(
      const ValueKey(('group-toggle', false, 'second')),
    );
    await tester.ensureVisible(secondToggle);
    await tester.pumpAndSettle();
    await tester.tap(secondToggle);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('second-model'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('second-model'));
    await tester.pumpAndSettle();
    expect(await profileStore.loadActiveId(), 'second');
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.text('第二渠道'));
    await tester.pumpAndSettle();

    expect(profileStore.loadActiveId(), completion('second'));
    expect(find.text('配置模型渠道'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField).at(1)).controller?.text,
      'https://second.example',
    );
    expect(find.text('已安全保存；留空则保持不变'), findsOneWidget);
  });

  testWidgets(
    'unified channel list adds with inline protocol and discards cancelled drafts',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final store = await ModelProfileStore.open();
      await store.saveProfile(
        const ModelProfile(
          id: 'existing',
          label: '常用渠道',
          protocol: 'openai',
          endpoint: 'https://example.com/v1',
          model: 'test-model',
        ),
      );
      await store.selectProfile('existing');
      await tester.pumpWidget(
        MaterialApp(home: ModelSettingsScreen(keyStore: _MemoryApiKeyStore())),
      );
      await tester.pumpAndSettle();
      expect(find.text('常用渠道'), findsOneWidget);
      expect(find.text('Google Gemini'), findsNothing);
      expect(find.text('准备加入'), findsNothing);
      expect(find.text('自定义'), findsOneWidget);
      await tester.tap(find.text('添加渠道'));
      await tester.pumpAndSettle();
      expect(find.text('常用渠道'), findsNothing);
      expect(find.byType(TextField), findsNWidgets(4));
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Google Gemini').last);
      await tester.pumpAndSettle();
      expect(await store.loadActiveId(), 'existing');
      expect(await store.loadProfiles(), hasLength(1));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('添加渠道'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(find.text('常用渠道'), findsOneWidget);
      await tester.tap(find.text('添加渠道'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DropdownButtonFormField<String>>(
              find.byType(DropdownButtonFormField<String>),
            )
            .initialValue,
        'openai',
      );
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller!.text,
        isEmpty,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('saved channels remain editable when key reads fail', (
    tester,
  ) async {
    final store = await ModelProfileStore.open();
    await store.saveProfile(
      const ModelProfile(
        id: 'repair',
        label: '需要修复的渠道',
        protocol: 'openai',
        endpoint: 'https://example.com/v1',
        model: 'test-model',
      ),
    );
    final keys = _UnreadableApiKeyStore();
    await tester.pumpWidget(
      MaterialApp(home: ModelSettingsScreen(keyStore: keys)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('需要修复的渠道'));
    await tester.pumpAndSettle();
    expect(find.text('配置模型渠道'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('channel-api-key')),
      'replacement-key',
    );
    await tester.scrollUntilVisible(
      find.text('保存配置'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('保存配置'));
    await tester.pumpAndSettle();
    expect(keys.values['repair'], 'replacement-key');
    expect(find.text('自定义'), findsOneWidget);
    expect(await store.loadProfiles(), hasLength(1));
  });

  testWidgets('chat forwards the selected protocol and persona context', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('model.protocol', 'anthropic');
    await prefs.setString('model.endpoint', 'https://api.anthropic.com');
    await prefs.setString('model.name', 'claude-test');
    await prefs.setString('persona.name', '小龙');
    await prefs.setString('persona.memory', '喜欢夜间写代码');
    final keyStore = _MemoryApiKeyStore()..value = 'chat-secret';
    final client = _MemoryChatClient();
    await tester.pumpWidget(
      MaterialApp(
        home: ChatScreen(
          keyStore: keyStore,
          client: client,
          historyStore: _EmptyChatHistoryStore(),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), '你好');
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();

    expect(client.uri.toString(), 'https://api.anthropic.com/v1/messages');
    expect(client.apiKey, 'chat-secret');
    expect(client.body?['protocol'], 'anthropic');
    expect(client.body?['system'], contains('你是小龙'));
    expect(client.body?['system'], contains('喜欢夜间写代码'));
    expect(find.text('测试回复'), findsOneWidget);
  });

  testWidgets('chat restores the draft after a failed request', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('model.protocol', 'openai');
    await prefs.setString('model.endpoint', 'https://api.example/v1');
    await prefs.setString('model.name', 'test-model');
    final keyStore = _MemoryApiKeyStore()..value = 'chat-secret';
    final client = _FailingChatClient();
    await tester.pumpWidget(
      MaterialApp(
        home: ChatScreen(
          keyStore: keyStore,
          client: client,
          historyStore: _EmptyChatHistoryStore(),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), '请重试这句话');
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();

    expect(find.text('请重试这句话'), findsOneWidget);
    expect(find.text('请求失败（测试）'), findsWidgets);
    expect(find.text('确认后重试'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      '请重试这句话',
    );
    await tester.tap(find.text('确认后重试'));
    await tester.pumpAndSettle();
    expect(find.textContaining('可能重复计费'), findsOneWidget);
    expect(client.calls, 1);
    await tester.tap(find.text('确认重试'));
    await tester.pumpAndSettle();
    expect(client.calls, 2);
  });
}

class _MemoryApiKeyStore implements ApiKeyStore {
  final values = <String, String>{};
  String? get value => values['default'];
  set value(String? value) {
    if (value == null) {
      values.remove('default');
    } else {
      values['default'] = value;
    }
  }

  @override
  Future<String?> read({String profileId = 'default'}) async =>
      values[profileId];

  @override
  Future<void> write(String value, {String profileId = 'default'}) async =>
      values[profileId] = value;

  @override
  Future<void> delete({String profileId = 'default'}) async =>
      values.remove(profileId);
}

class _EmptyChatHistoryStore extends ChatHistoryStore {
  @override
  Future<ChatHistorySnapshot> load() async => const ChatHistorySnapshot();

  @override
  Future<void> save(List<ChatHistoryMessage> messages) async {}
}

class _UnreadableApiKeyStore extends _MemoryApiKeyStore {
  @override
  Future<String?> read({String profileId = 'default'}) async =>
      throw StateError('Unreadable key');
}

class _MemoryChatClient implements ChatClient {
  Uri? uri;
  String? apiKey;
  Map<String, Object>? body;

  @override
  Future<String> complete(
    Uri uri,
    String apiKey,
    Map<String, Object> body,
  ) async {
    this.uri = uri;
    this.apiKey = apiKey;
    this.body = body;
    return '测试回复';
  }
}

class _FailingChatClient implements ChatClient {
  int calls = 0;

  @override
  Future<String> complete(Uri uri, String apiKey, Map<String, Object> body) {
    calls++;
    return Future.error(const ChatRequestException('请求失败（测试）'));
  }
}
