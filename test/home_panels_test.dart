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
    'opposite sides hold the swapped panels and shortcuts expand independently',
    (tester) async {
      await open(tester);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('chat.history.v1', '{"version":1,"messages":[]}');
      await swipe(tester, 145);
      expect(find.text('状态详情'), findsOneWidget);
      expect(find.text('桌宠与互动'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('home-drawer')),
          matching: find.text('新对话'),
        ),
        findsNothing,
      );
      await swipe(tester, -150);
      await swipe(tester, -145);
      expect(find.text('快捷功能'), findsOneWidget);
      expect(find.text('继续对话'), findsNothing);
      final panel = find.descendant(
        of: find.byKey(const ValueKey('home-drawer')),
        matching: find.text('设置'),
      );
      final position = tester.getCenter(panel);
      expect(position.dy, greaterThan(640));
      final plan = find.descendant(
        of: find.byKey(const ValueKey('home-drawer')),
        matching: find.text('计划模式'),
      );
      await tap(tester, plan);
      expect(find.text('梳理需求'), findsOneWidget);
      expect(find.textContaining('尚未连接计划执行器'), findsOneWidget);
      for (final text in ['进度', '后台', '子代理']) {
        await tester.scrollUntilVisible(
          find.text(text),
          100,
          scrollable: find.descendant(
            of: find.byKey(const ValueKey('home-drawer')),
            matching: find.byType(Scrollable),
          ),
        );
        expect(find.text(text), findsOneWidget);
      }
      expect(prefs.getString('chat.history.v1'), '{"version":1,"messages":[]}');
      await tap(tester, panel);
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'left drag opens shortcuts and detail cards can be removed and restored',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('home.visibleCards.v1', ['model']);
      await open(tester);
      await swipe(tester, -145);
      expect(find.text('快捷功能'), findsOneWidget);
      expect(find.text('我的模型'), findsOneWidget);
      await swipe(tester, 150);
      await tap(tester, find.byTooltip('状态详情'));
      expect(find.text('桌宠与互动'), findsOneWidget);
      expect(find.text('模型连接'), findsOneWidget);
      await tap(tester, find.byTooltip('移出桌宠与互动'));
      expect(find.text('桌宠与互动'), findsNothing);
      await swipe(tester, -150);
      await tap(tester, find.byTooltip('状态详情'));
      expect(find.text('桌宠与互动'), findsNothing);
      await tap(tester, find.text('添加或管理卡片'));
      await tap(tester, find.text('桌宠与互动'));
      await tap(tester, find.text('保存布局'));
      expect(find.text('桌宠与互动'), findsOneWidget);
      await tap(tester, find.byTooltip('移出模型连接'));
      expect(find.text('模型连接'), findsNothing);
      await tap(tester, find.text('添加或管理卡片'));
      await tap(tester, find.text('模型连接'));
      await tap(tester, find.text('保存布局'));
      expect(find.text('模型连接'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  Future<GlobalKey<PanelSwipeState>> surface(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final key = GlobalKey<PanelSwipeState>();
    await tester.pumpWidget(
      MaterialApp(
        home: PanelSwipe(
          key: key,
          onAction: (_) {},
          child: Scaffold(
            body: ListView(
              children: [
                for (var i = 0; i < 30; i++)
                  SizedBox(height: 70, child: Text('内容 $i')),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return key;
  }

  final drawer = find.byKey(const ValueKey('home-drawer'));
  testWidgets(
    'held pointer moves left drawer continuously and reverses before release',
    (tester) async {
      await surface(tester);
      final pointer = await tester.startGesture(const Offset(100, 300));
      await pointer.moveBy(const Offset(65, 0));
      await tester.pump();
      final first = tester.getTopLeft(drawer).dx;
      expect(first, lessThan(0));
      await pointer.moveBy(const Offset(70, 0));
      await tester.pump();
      expect(tester.getTopLeft(drawer).dx - first, closeTo(70, 1));
      await pointer.moveBy(const Offset(-90, 0));
      await tester.pump();
      expect(tester.getTopLeft(drawer).dx, closeTo(first - 20, 1));
      await tester.pump(const Duration(milliseconds: 300));
      await pointer.up();
      await tester.pumpAndSettle();
      expect(drawer, findsNothing);
    },
  );

  testWidgets('right drawer follows left drag and can be dragged closed', (
    tester,
  ) async {
    await surface(tester);
    final pointer = await tester.startGesture(const Offset(280, 300));
    await pointer.moveBy(const Offset(-65, 0));
    await tester.pump();
    final first = tester.getTopLeft(drawer).dx;
    await pointer.moveBy(const Offset(-95, 0));
    await tester.pump();
    expect(tester.getTopLeft(drawer).dx - first, closeTo(-95, 1));
    await tester.pump(const Duration(milliseconds: 300));
    await pointer.up();
    await tester.pumpAndSettle();
    expect(tester.getTopRight(drawer).dx, closeTo(352, 1));
    await tester.dragFrom(const Offset(150, 300), const Offset(180, 0));
    await tester.pumpAndSettle();
    expect(drawer, findsNothing);
  });

  testWidgets(
    'new drag takes over spring animation and back only closes drawer',
    (tester) async {
      final key = await surface(tester);
      key.currentState!.open(false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      final pointer = await tester.startGesture(const Offset(180, 300));
      await pointer.moveBy(const Offset(30, 0));
      await tester.pump();
      final stopped = tester.getTopLeft(drawer).dx;
      await tester.pump(const Duration(milliseconds: 120));
      expect(tester.getTopLeft(drawer).dx, stopped);
      await pointer.moveBy(const Offset(140, 0));
      await pointer.up();
      await tester.pumpAndSettle();
      expect(drawer, findsNothing);
      key.currentState!.open(false);
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(drawer, findsNothing);
      expect(find.byType(PanelSwipe), findsOneWidget);
    },
  );

  testWidgets('vertical scrolling remains independent of drawers', (
    tester,
  ) async {
    await surface(tester);
    await tester.drag(find.byType(ListView), const Offset(0, -280));
    await tester.pumpAndSettle();
    expect(drawer, findsNothing);
    expect(tester.getTopLeft(find.text('内容 5')).dy, lessThan(350));
    expect(tester.takeException(), isNull);
  });
}
