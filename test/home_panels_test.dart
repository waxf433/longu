import 'package:dragonbone/main.dart';
import 'package:dragonbone/home_panels.dart';
import 'package:dragonbone/chat_session_store.dart';
import 'package:dragonbone/chat_history_store.dart';
import 'package:dragonbone/model_profile_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  Future<void> open(
    WidgetTester tester, {
    ChatSessionStore sessionStore = const ChatSessionStore(),
  }) async {
    await tester.binding.setSurfaceSize(const Size(360, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(size: const Size(360, 760)),
          child: child!,
        ),
        home: HomeScreen(
          themeMode: ThemeMode.dark,
          onThemeModeChanged: (_) {},
          sessionStore: sessionStore,
        ),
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
    'home creates isolated conversations and opens the selected history',
    (tester) async {
      await open(tester);
      await swipe(tester, -145);
      final drawer = find.byKey(const ValueKey('home-drawer'));
      expect(
        find.descendant(of: drawer, matching: find.text('新对话')),
        findsNothing,
      );
      expect(find.text('我的模型'), findsOneWidget);
      await tester.tap(find.text('对话详情'));
      await tester.pumpAndSettle();
      expect(find.text('对话详情'), findsOneWidget);
      expect(find.text('新对话'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('新对话'));
      await tester.pumpAndSettle();
      final sessions = await const ChatSessionStore().load();
      expect(sessions.sessions, hasLength(2));
      expect(sessions.currentId, isNot(sessions.sessions.first.id));
      expect(sessions.current!.messages, isEmpty);

      await swipe(tester, -145);
      await tester.tap(find.text('对话详情'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('新对话 1'));
      await tester.pumpAndSettle();
      final selected = await const ChatSessionStore().load();
      expect(selected.currentId, selected.sessions.first.id);
      expect(find.byKey(const ValueKey('home-drawer')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'welcome and drawers navigate to real tasks, recent chats and host pages',
    (tester) async {
      await open(tester);
      await tap(tester, find.text('查看任务'));
      expect(find.text('任务与工具记录'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(tester, find.byTooltip('新对话'));
      final previous = (await const ChatSessionStore().load()).sessions.first;
      await tap(tester, find.text('最近会话'));
      await tap(tester, find.byKey(ValueKey('recent-${previous.id}')));
      expect((await const ChatSessionStore().load()).currentId, previous.id);
      await tap(tester, find.text('会话面板'));
      final drawer = find.byKey(const ValueKey('home-drawer'));
      final host = find.text('Harness 主机与插件');
      await tester.scrollUntilVisible(
        host,
        150,
        scrollable: find.descendant(
          of: drawer,
          matching: find.byType(Scrollable),
        ),
      );
      await tap(tester, host);
      expect(find.text('插件市场与已安装'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('shortcut appends to the current draft without sending', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'plugins.shortcuts.v1': <String>[
        '{"version":1,"id":"example.notes","name":"笔记","shortcuts":[{"title":"提炼","prompt":"整理成笔记"}]}',
      ],
    });
    await open(tester);
    await tester.enterText(find.byType(TextField), '已有草稿');
    await tap(tester, find.byTooltip('插入快捷指令'));
    await tap(tester, find.text('填入草稿'));
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '已有草稿\n整理成笔记',
    );
    expect((await const ChatSessionStore().load()).current!.messages, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fixed default only binds newly created sessions', (
    tester,
  ) async {
    final profiles = await ModelProfileStore.open();
    await profiles.saveProfile(
      const ModelProfile(
        id: 'last-used',
        label: '最近使用',
        protocol: 'openai',
        endpoint: 'https://last.example/v1',
        model: 'alpha',
      ),
    );
    await profiles.saveProfile(
      const ModelProfile(
        id: 'pinned',
        label: '固定默认',
        protocol: 'openai',
        endpoint: 'https://fixed.example/v1',
        model: 'beta',
      ),
    );
    await profiles.selectProfile('last-used');
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString('model.newConversationMode', 'fixed');
    await preferences.setString('model.newConversationProfileId', 'pinned');
    await preferences.setString('model.newConversationModel', 'beta');
    const sessions = ChatSessionStore();
    await open(tester, sessionStore: sessions);
    final original = (await sessions.load()).current!;
    expect(original.profileId, 'last-used');

    await tester.tap(find.byTooltip('新对话'));
    await tester.pumpAndSettle();
    final snapshot = await sessions.load();
    expect(snapshot.sessions, hasLength(2));
    expect(snapshot.current!.profileId, 'pinned');
    expect(snapshot.current!.model, 'beta');
    expect(snapshot.sessions.first.profileId, 'last-used');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'expanded history switches the main chat without mixing messages',
    (tester) async {
      const store = ChatSessionStore();
      final first = await store.create(profileId: 'p1', model: 'alpha');
      await store.saveSession(
        first.copyWith(
          messages: const [ChatHistoryMessage(text: '甲会话内容', isUser: true)],
        ),
      );
      final second = await store.create(profileId: 'p2', model: 'beta');
      await store.saveSession(
        second.copyWith(
          messages: const [ChatHistoryMessage(text: '乙会话内容', isUser: true)],
        ),
      );
      await open(tester);
      expect(find.text('乙会话内容'), findsWidgets);
      await swipe(tester, -145);
      await tester.tap(find.text('对话详情'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('展开会话详情').first);
      await tester.pumpAndSettle();
      await tester.tap(
        find
            .descendant(
              of: find.byType(BottomSheet),
              matching: find.text('甲会话内容'),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(find.text('甲会话内容'), findsWidgets);
      expect(find.text('乙会话内容'), findsNothing);
      final snapshot = await store.load();
      expect(snapshot.currentId, first.id);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('failed session save prevents switching away from current chat', (
    tester,
  ) async {
    final store = _FailingSessionStore();
    final first = await store.create();
    await store.saveSession(
      first.copyWith(
        messages: const [ChatHistoryMessage(text: '旧会话', isUser: true)],
      ),
    );
    final current = await store.create();
    await store.saveSession(
      current.copyWith(
        messages: const [ChatHistoryMessage(text: '当前未能保存', isUser: true)],
      ),
    );
    store.failWrites = true;

    await open(tester, sessionStore: store);
    await swipe(tester, -145);
    await tester.tap(find.text('对话详情'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('展开会话详情').first);
    await tester.pumpAndSettle();
    await tester.tap(
      find
          .descendant(of: find.byType(BottomSheet), matching: find.text('旧会话'))
          .first,
    );
    await tester.pumpAndSettle();

    expect(find.text('当前未能保存'), findsWidgets);
    expect(find.text('本机会话保存失败，请检查设备存储空间'), findsOneWidget);
    final snapshot = await const ChatSessionStore().load();
    expect(snapshot.currentId, current.id);
    expect(snapshot.current!.messages.single.text, '当前未能保存');
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed session save prevents creating a new conversation', (
    tester,
  ) async {
    final store = _FailingSessionStore();
    final current = await store.create();
    await store.saveSession(
      current.copyWith(
        messages: const [ChatHistoryMessage(text: '未能保存的当前内容', isUser: true)],
      ),
    );
    store.failWrites = true;

    await open(tester, sessionStore: store);
    await tester.tap(find.byTooltip('新对话'));
    await tester.pumpAndSettle();

    expect(find.text('未能保存的当前内容'), findsWidgets);
    expect(find.text('本机会话保存失败，请检查设备存储空间'), findsOneWidget);
    final snapshot = await const ChatSessionStore().load();
    expect(snapshot.currentId, current.id);
    expect(snapshot.sessions, hasLength(1));
    expect(snapshot.current!.messages.single.text, '未能保存的当前内容');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'opposite sides hold the swapped panels and shortcuts expand independently',
    (tester) async {
      await open(tester);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('chat.history.v1', '{"version":1,"messages":[]}');
      await swipe(tester, 145);
      expect(find.text('状态详情'), findsOneWidget);
      expect(find.byKey(const ValueKey('home-pet-settings')), findsOneWidget);
      expect(find.text('桌宠与互动'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('home-drawer')),
          matching: find.text('新对话'),
        ),
        findsNothing,
      );
      await swipe(tester, -150);
      await swipe(tester, -145);
      expect(find.text('会话信息'), findsOneWidget);
      expect(find.text('继续对话'), findsNothing);
      expect(find.text('本地消息'), findsOneWidget);
      expect(find.text('对话详情'), findsOneWidget);
      expect(find.text('思考与上下文'), findsOneWidget);
      expect(find.text('权限管理'), findsOneWidget);
      expect(find.text('Linux 环境'), findsOneWidget);
      expect(find.text('桌宠'), findsOneWidget);
      final panel = find.descendant(
        of: find.byKey(const ValueKey('home-drawer')),
        matching: find.text('设置'),
      );
      await tester.scrollUntilVisible(
        panel,
        100,
        scrollable: find.descendant(
          of: find.byKey(const ValueKey('home-drawer')),
          matching: find.byType(Scrollable),
        ),
      );
      final position = tester.getCenter(panel);
      final bounds = tester.getRect(find.byKey(const ValueKey('home-drawer')));
      expect(position.dy, greaterThan(bounds.bottom - 90));
      expect(position.dy, lessThan(bounds.bottom));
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
      expect(find.text('会话信息'), findsOneWidget);
      expect(find.text('我的模型'), findsOneWidget);
      await swipe(tester, 150);
      await swipe(tester, 145);
      expect(find.byKey(const ValueKey('home-pet-settings')), findsOneWidget);
      expect(find.text('模型连接'), findsOneWidget);
      await tap(tester, find.text('添加或管理卡片'));
      await tap(tester, find.text('桌宠与互动'));
      await tap(tester, find.text('保存布局'));
      expect(find.byKey(const ValueKey('home-pet-settings')), findsNothing);
      await swipe(tester, -150);
      await swipe(tester, 145);
      expect(find.byKey(const ValueKey('home-pet-settings')), findsNothing);
      await tap(tester, find.text('添加或管理卡片'));
      await tap(tester, find.text('桌宠与互动'));
      await tap(tester, find.text('保存布局'));
      expect(find.byKey(const ValueKey('home-pet-settings')), findsOneWidget);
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

  Future<GlobalKey<PanelSwipeState>> surface(
    WidgetTester tester, {
    Size size = const Size(360, 760),
    EdgeInsets safeInsets = EdgeInsets.zero,
    double textScale = 1,
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final key = GlobalKey<PanelSwipeState>();
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            size: size,
            padding: safeInsets,
            textScaler: TextScaler.linear(textScale),
          ),
          child: child!,
        ),
        home: PanelSwipe(
          key: key,
          onAction: (_) {},
          petCard: const SizedBox(height: 72, child: Text('桌宠内容')),
          terminalCard: const SizedBox(height: 500, child: Text('终端内容')),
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
  testWidgets('home removes panel buttons and both drawers open by swipe', (
    tester,
  ) async {
    await open(tester);
    expect(find.byTooltip('状态详情'), findsNothing);
    expect(find.byTooltip('会话信息'), findsNothing);
    expect(find.byIcon(Icons.menu_rounded), findsNothing);
    final title = tester.getRect(find.byTooltip('切换模型'));
    expect(title.left, 8);
    expect(title.width, greaterThan(240));
    expect(find.byTooltip('语音对话'), findsOneWidget);
    expect(find.byTooltip('新对话'), findsOneWidget);
    await swipe(tester, 145);
    expect(tester.getRect(drawer).left, 8);
    expect(
      find.descendant(of: drawer, matching: find.text('状态详情')),
      findsOneWidget,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await swipe(tester, -145);
    expect(tester.getRect(drawer).right, 352);
    expect(
      find.descendant(of: drawer, matching: find.text('会话信息')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  for (final scenario in [
    (
      size: const Size(360, 760),
      insets: const EdgeInsets.fromLTRB(12, 32, 20, 24),
      scale: 1.0,
    ),
    (
      size: const Size(320, 568),
      insets: const EdgeInsets.only(top: 24, bottom: 20),
      scale: 2.5,
    ),
    (
      size: const Size(760, 360),
      insets: const EdgeInsets.fromLTRB(36, 0, 24, 20),
      scale: 2.0,
    ),
    (
      size: const Size(568, 240),
      insets: const EdgeInsets.fromLTRB(24, 0, 16, 8),
      scale: 2.0,
    ),
    (
      size: const Size(840, 1180),
      insets: const EdgeInsets.only(top: 32, bottom: 24),
      scale: 1.0,
    ),
  ]) {
    testWidgets(
      'both drawers stay inside safe area and scroll at ${scenario.size}, text ${scenario.scale}',
      (tester) async {
        final key = await surface(
          tester,
          size: scenario.size,
          safeInsets: scenario.insets,
          textScale: scenario.scale,
        );
        final safeRect = Rect.fromLTRB(
          scenario.insets.left,
          scenario.insets.top,
          scenario.size.width - scenario.insets.right,
          scenario.size.height - scenario.insets.bottom,
        );
        for (final details in [true, false]) {
          key.currentState!.open(details);
          await tester.pumpAndSettle();
          final rect = tester.getRect(drawer);
          expect(
            rect.width,
            closeTo((safeRect.width * .90).clamp(0, 460), .01),
          );
          expect(
            rect.height,
            closeTo((safeRect.height * .92).clamp(0, 840), 2),
          );
          expect(rect.width, lessThan(safeRect.width));
          expect(rect.width, lessThanOrEqualTo(460));
          expect(rect.height, lessThan(safeRect.height));
          expect(rect.height, lessThanOrEqualTo(840));
          expect(rect.left, greaterThanOrEqualTo(safeRect.left + 8));
          expect(rect.right, lessThanOrEqualTo(safeRect.right - 8));
          expect(rect.top, greaterThan(safeRect.top + 8));
          expect(rect.bottom, lessThan(safeRect.bottom - 8));
          expect(rect.center.dy, closeTo(safeRect.center.dy, .01));
          final scrollable = find
              .descendant(of: drawer, matching: find.byType(Scrollable))
              .first;
          final position = tester.state<ScrollableState>(scrollable).position;
          // The content panel should remain independently scrollable on short screens.
          expect(position.maxScrollExtent, greaterThan(0));
          await tester.drag(scrollable, const Offset(0, -120));
          await tester.pumpAndSettle();
          expect(position.pixels, greaterThan(0));
          expect(drawer, findsOneWidget);
          final footer = find.descendant(
            of: drawer,
            matching: find.text(details ? '添加或管理卡片' : '设置'),
          );
          await tester.scrollUntilVisible(footer, 100, scrollable: scrollable);
          await tester.pumpAndSettle();
          expect(footer.hitTestable(), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.tapAt(Offset(scenario.size.width / 2, safeRect.top + 2));
          await tester.pumpAndSettle();
          expect(drawer, findsNothing);
        }
      },
    );
  }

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

  test(
    'drawer geometry accounts for asymmetric insets and clamps progress',
    () {
      final left = PanelGeometry.forViewport(
        viewport: const Size(360, 760),
        safeInsets: const EdgeInsets.fromLTRB(20, 0, 40, 0),
        details: true,
      );
      final right = PanelGeometry.forViewport(
        viewport: const Size(360, 760),
        safeInsets: const EdgeInsets.fromLTRB(20, 0, 40, 0),
        details: false,
      );
      expect(left.width, closeTo(270, .001));
      expect(left.height, closeTo(699.2, .001));
      expect(left.travel, closeTo(298, .001));
      expect(right.travel, closeTo(318, .001));
      expect(left.translation(details: true, progress: 0), closeTo(-298, .001));
      expect(left.translation(details: true, progress: 1), 0);
      expect(left.translation(details: true, progress: 2), 0);
      expect(
        right.translation(details: false, progress: -1),
        closeTo(318, .001),
      );
    },
  );

  testWidgets('disabled animations settle both sides immediately', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final key = GlobalKey<PanelSwipeState>();
    var actions = 0;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: PanelSwipe(
          key: key,
          onAction: (_) => actions++,
          child: const Scaffold(body: Text('Chat')),
        ),
      ),
    );
    key.currentState!.open(false);
    await tester.pump();
    expect(drawer, findsOneWidget);
    expect(tester.getTopRight(drawer).dx, closeTo(352, 1));
    key.currentState!.close();
    await tester.pump();
    expect(drawer, findsNothing);
    expect(actions, 0);
    expect(tester.takeException(), isNull);
  });
}

class _FailingSessionStore extends ChatSessionStore {
  bool failWrites = false;

  @override
  Future<void> saveSession(ChatSession session) {
    if (failWrites) throw StateError('test write failure');
    return super.saveSession(session);
  }
}
