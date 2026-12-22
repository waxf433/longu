import 'package:dragonbone/main.dart';
import 'package:dragonbone/home_panels.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  Future<void> open(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: HomeScreen(themeMode: ThemeMode.dark, onThemeModeChanged: (_) {}),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> swipe(WidgetTester tester, double dx) async {
    await tester.dragFrom(const Offset(180, 330), Offset(dx, 0));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'left swipe opens shortcuts with fixed settings, shell previews do not clear history',
    (tester) async {
      await open(tester);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('chat.history.v1', '{"version":1,"messages":[]}');
      await swipe(tester, -145);
      expect(find.text('快捷功能'), findsOneWidget);
      final panel = find.descendant(
        of: find.byType(PanelSwipe).last,
        matching: find.text('设置'),
      );
      final position = tester.getCenter(panel);
      expect(position.dy, greaterThan(640));
      for (final text in ['新对话', '计划模式', '进度', '后台', '子代理']) {
        final item = find.descendant(
          of: find.byType(PanelSwipe).last,
          matching: find.text(text),
        );
        await tap(tester, item);
        expect(find.text('界面预览 · 功能尚未启用'), findsOneWidget);
        await tap(tester, find.text('返回'));
      }
      expect(prefs.getString('chat.history.v1'), '{"version":1,"messages":[]}');
      expect(tester.getCenter(panel), position);
      await tap(tester, panel);
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'right swipe shows status cards and saves removal and re-addition',
    (tester) async {
      await open(tester);
      expect(find.text('模型连接'), findsNothing);
      await swipe(tester, 145);
      expect(find.text('状态详情'), findsOneWidget);
      expect(find.text('模型连接'), findsOneWidget);
      await tap(tester, find.byTooltip('移出模型连接'));
      expect(find.text('模型连接'), findsNothing);
      await swipe(tester, -150);
      expect(find.text('状态详情'), findsNothing);
      await tap(tester, find.byTooltip('状态详情'));
      expect(find.text('模型连接'), findsNothing);
      await tap(tester, find.text('添加或管理卡片'));
      await tap(tester, find.text('模型连接'));
      await tap(tester, find.text('保存布局'));
      expect(find.text('模型连接'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
