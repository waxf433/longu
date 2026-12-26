import 'package:dragonbone/main.dart';
import 'package:dragonbone/settings/settings_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  void resumeAfterPause(WidgetTester tester) {
    for (final state in const [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  Future<void> narrowPage(WidgetTester tester, Widget page) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 740);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(1.6)),
          child: child!,
        ),
        home: page,
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('narrow settings wrap all theme choices and navigate to about', (
    tester,
  ) async {
    ThemeMode? selected;
    await narrowPage(
      tester,
      SettingsScreen(
        themeMode: ThemeMode.system,
        onThemeModeChanged: (mode) => selected = mode,
      ),
    );

    for (final choice in ['亮色', '暗色', '自动']) {
      final chip = find.widgetWithText(ChoiceChip, choice);
      await tester.scrollUntilVisible(
        chip,
        160,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    expect(selected, ThemeMode.system);
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '自动')).selected,
      isTrue,
    );

    await tester.scrollUntilVisible(find.text('关于'), 250);
    await tester.ensureVisible(find.text('关于'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('关于'));
    await tester.pumpAndSettle();
    expect(find.text('龙骨 · Dragonbone'), findsOneWidget);
    expect(find.text('权限原则'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);
  });

  testWidgets('settings exposes the local independent conversation list', (
    tester,
  ) async {
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          themeMode: ThemeMode.system,
          onThemeModeChanged: (_) {},
          onOpenSessions: () async => opened = true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('会话与历史'));
    await tester.pumpAndSettle();
    expect(opened, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'settings search finds Root / Sui under permission management only',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            themeMode: ThemeMode.system,
            onThemeModeChanged: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('搜索设置'));
      await tester.pumpAndSettle();
      for (final query in ['root', 'sui', 'shizuku', 'root / sui']) {
        await tester.enterText(find.byType(TextField), query);
        await tester.pumpAndSettle();
        expect(find.text('权限管理'), findsOneWidget);
        expect(find.text('Root / Sui'), findsNothing);
        if (query != 'root') {
          expect(find.text('Linux 环境'), findsNothing);
        }
      }
      await tester.enterText(find.byType(TextField), 'linux');
      await tester.pumpAndSettle();
      expect(find.text('Linux 环境'), findsOneWidget);
      expect(find.text('权限管理'), findsNothing);
    },
  );

  testWidgets('settings groups concise entries and hides long subtitles', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          themeMode: ThemeMode.system,
          onThemeModeChanged: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('设置'), findsOneWidget);
    expect(find.byTooltip('返回'), findsOneWidget);
    expect(find.byTooltip('搜索设置'), findsOneWidget);
    expect(find.text('在线模型'), findsNothing);
    expect(find.text('悬浮桌宠'), findsNothing);
    expect(find.text('语音输入与朗读'), findsNothing);
    expect(find.text('渠道、自定义分组与默认模型'), findsNothing);
    expect(find.text('名字、性格、称呼与长期记忆'), findsNothing);
    expect(find.text('独立会话、历史内容和当前会话模型'), findsNothing);
    for (final label in [
      'AI',
      '模型',
      '人格与记忆',
      '会话与历史',
      '手机',
      '权限管理',
      '外观与声音',
      '宠物',
      '语音',
      '主题',
      '系统',
      'Linux 环境',
      '关于',
    ]) {
      await tester.scrollUntilVisible(
        find.text(label),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text(label), findsOneWidget);
    }
  });

  testWidgets('settings search keeps old entry names as aliases', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          themeMode: ThemeMode.system,
          onThemeModeChanged: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('搜索设置'));
    await tester.pumpAndSettle();
    for (final (query, label) in [
      ('在线模型', '模型'),
      ('分组', '模型'),
      ('悬浮桌宠', '宠物'),
      ('语音输入与朗读', '语音'),
      ('外观主题', '主题'),
    ]) {
      await tester.enterText(find.byType(TextField), query);
      await tester.pumpAndSettle();
      expect(find.text(label), findsOneWidget);
    }
  });

  testWidgets('narrow persona keeps field order and saves from rounded form', (
    tester,
  ) async {
    await narrowPage(tester, const PersonaSettingsScreen());
    expect(find.byType(SettingsGroup), findsOneWidget);
    final fields = find.byType(TextField);
    for (final entry in ['小龙', '温柔而直接', '伙伴', '喜欢夜间写代码'].indexed) {
      await tester.ensureVisible(fields.at(entry.$1));
      await tester.enterText(fields.at(entry.$1), entry.$2);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存人格与记忆'));
    await tester.pumpAndSettle();
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getString('persona.name'), '小龙');
    expect(preferences.getString('persona.personality'), '温柔而直接');
    expect(preferences.getString('persona.address'), '伙伴');
    expect(preferences.getString('persona.memory'), '喜欢夜间写代码');
    expect(tester.takeException(), isNull);

    for (final page in const [
      VoiceInfoScreen(),
      SettingsDetailScreen(title: 'Root / Sui'),
      SettingsDetailScreen(title: 'Linux 环境'),
    ]) {
      await narrowPage(tester, page);
      await tester.drag(find.byType(ListView), const Offset(0, -450));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    'home respects overlay permission and native manual-off on resume',
    (tester) async {
      const channel = MethodChannel('com.longu.ll/pet');
      final calls = <String>[];
      var allowed = false;
      var enabled = false;
      var manuallyClosed = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call.method);
            if (call.method == 'canDrawOverlays') return allowed;
            if (call.method == 'consumePendingPetAction') return null;
            if (call.method == 'startFloatingPet') {
              enabled = true;
              manuallyClosed = false;
              return true;
            }
            if (call.method == 'stopFloatingPet') enabled = false;
            return <String, Object>{
              'enabled': enabled,
              'manuallyClosed': manuallyClosed,
            };
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            themeMode: ThemeMode.system,
            onThemeModeChanged: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(calls, isNot(contains('startFloatingPet')));
      await tester.dragFrom(const Offset(400, 300), const Offset(-300, 0));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('home-pet-settings')), findsOneWidget);
      expect(find.text('启用悬浮桌宠'), findsNothing);
      expect(calls, contains('canDrawOverlays'));
      expect(calls, isNot(contains('startFloatingPet')));
      expect(calls, isNot(contains('openOverlayPermission')));
      allowed = true;
      resumeAfterPause(tester);
      await tester.pumpAndSettle();
      expect(calls, contains('startFloatingPet'));
      expect(find.text('龙骨 · 桌面陪伴中'), findsOneWidget);

      // A native long-press close is authoritative on the next foreground read.
      final preferences = await SharedPreferences.getInstance();
      enabled = false;
      manuallyClosed = true;
      calls.clear();
      resumeAfterPause(tester);
      await tester.pumpAndSettle();
      expect(calls, isNot(contains('startFloatingPet')));
      expect(preferences.getBool('pet.autoShow'), isFalse);
      expect(find.text('龙骨 · 未显示'), findsOneWidget);
      calls.clear();
      resumeAfterPause(tester);
      await tester.pumpAndSettle();
      expect(calls, isNot(contains('startFloatingPet')));

      // A new home respects manual-off, while the default starts only with grant.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            key: const ValueKey('manual-off'),
            themeMode: ThemeMode.system,
            onThemeModeChanged: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(calls, isNot(contains('startFloatingPet')));
      await preferences.remove('pet.autoShow');
      manuallyClosed = false;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            key: const ValueKey('default-on'),
            themeMode: ThemeMode.system,
            onThemeModeChanged: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(calls, contains('startFloatingPet'));
      await tester.dragFrom(const Offset(400, 300), const Offset(-300, 0));
      await tester.pumpAndSettle();
      expect(find.text('龙骨 · 桌面陪伴中'), findsOneWidget);
    },
  );
}
