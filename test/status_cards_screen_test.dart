import 'package:dragonbone/chat/chat_session_store.dart';
import 'package:dragonbone/home/home_panels.dart';
import 'package:dragonbone/home/runtime_dashboard.dart';
import 'package:dragonbone/home/status_cards_screen.dart';
import 'package:dragonbone/linux/chroot_status_card.dart';
import 'package:dragonbone/linux/linux_settings.dart';
import 'package:dragonbone/linux/terminal_card.dart';
import 'package:dragonbone/main.dart';
import 'package:dragonbone/models/model_profile_store.dart';
import 'package:dragonbone/settings/access_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _openCards(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
      home: HomeScreen(themeMode: ThemeMode.system, onThemeModeChanged: (_) {}),
    ),
  );
  await tester.pumpAndSettle();
  tester.state<PanelSwipeState>(find.byType(PanelSwipe)).open(false);
  await tester.pumpAndSettle();
  final drawer = find.byKey(const ValueKey('home-drawer'));
  final action = find.descendant(of: drawer, matching: find.text('状态卡片'));
  await tester.scrollUntilVisible(
    action,
    150,
    scrollable: find.descendant(of: drawer, matching: find.byType(Scrollable)),
  );
  await tester.pumpAndSettle();
  await tester.tap(action);
  await tester.pumpAndSettle();
  expect(find.byType(StatusCardsScreen), findsOneWidget);
}

void main() {
  final linuxCalls = <String>[];
  setUp(() {
    AccessState.resetForTesting();
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    linuxCalls.clear();
    const channel = MethodChannel('com.longu.ll/linux');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      linuxCalls.add(call.method);
      throw PlatformException(code: 'unavailable');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  });

  testWidgets('default status cards stop sampling after leaving the page', (
    tester,
  ) async {
    const channel = MethodChannel('com.longu.ll/runtime');
    final messenger = tester.binding.defaultBinaryMessenger;
    final samples = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      samples.add(call.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await _openCards(tester);
    expect(samples, isNotEmpty);
    expect(samples, everyElement('getRuntimeStatus'));
    expect(find.byType(ChrootStatusCard), findsOneWidget);
    expect(find.byType(TerminalCard), findsOneWidget);
    expect(find.byKey(const ValueKey('home-pet-settings')), findsOneWidget);
    expect(find.text('添加模型'), findsOneWidget);
    await tester.tap(find.text('添加模型'));
    await tester.pumpAndSettle();
    expect(find.byType(ModelSettingsScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(StatusCardsScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    final afterExit = samples.length;
    await tester.pump(const Duration(seconds: 7));
    expect(samples, hasLength(afterExit));
    expect(find.byType(ChatScreen), findsOneWidget);
  });

  testWidgets('both Linux cards open settings without starting a task', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('home.visibleCards.v2', ['chroot', 'terminal']);
    await _openCards(tester);
    for (final type in [ChrootStatusCard, TerminalCard]) {
      final card = find.byType(type);
      final title = find.descendant(
        of: card,
        matching: find.text(type == ChrootStatusCard ? 'chroot' : '终端'),
      );
      await tester.ensureVisible(title);
      await tester.pumpAndSettle();
      await tester.tap(title);
      await tester.pumpAndSettle();
      final button = find.descendant(
        of: card,
        matching: find.text('打开 Linux 环境'),
      );
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.byType(LinuxSettingsScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(StatusCardsScreen), findsOneWidget);
    }
    expect(linuxCalls, isNotEmpty);
    expect(linuxCalls, everyElement('getEnvironment'));
  });

  testWidgets('model card follows the session binding, not the app default', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('home.visibleCards.v2', ['model']);
    final profiles = ModelProfileStore(prefs);
    const primary = ModelProfile(
      id: 'primary',
      label: '默认渠道',
      protocol: 'openai',
      endpoint: 'https://primary.example/v1',
      model: 'alpha',
    );
    await profiles.saveProfile(primary);
    final bound = primary.copyWith(
      id: 'bound',
      label: '会话渠道',
      endpoint: 'https://bound.example/v1',
      models: ['alpha', 'beta'],
    );
    await profiles.saveProfile(bound);
    const sessions = ChatSessionStore();
    final current = await sessions.create(profileId: bound.id, model: 'beta');
    await _openCards(tester);
    expect(find.text('bound.example'), findsOneWidget);
    expect(find.text('beta'), findsOneWidget);
    expect(linuxCalls, isEmpty);
    await tester.tap(find.text('测试对话'));
    await tester.pumpAndSettle();
    expect(find.textContaining('向 bound.example 的 beta'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    // 渠道移除后，旧卡片不能借用另一个渠道的密钥或目标。
    await profiles.deleteProfile(bound.id);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.byType(RuntimeDashboard), findsOneWidget);
    expect(find.text('primary.example'), findsNothing);
    expect(find.text('测试对话'), findsNothing);
    expect(find.text('检查连接'), findsNothing);
    expect(await profiles.loadActiveId(), primary.id);
    expect((await sessions.load()).currentId, current.id);
    expect((await sessions.load()).current!.profileId, bound.id);
  });
}
