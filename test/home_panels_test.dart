import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dragonbone/chat/chat_history_store.dart';
import 'package:dragonbone/chat/chat_session_store.dart';
import 'package:dragonbone/home/home_panels.dart';
import 'package:dragonbone/home/runtime_dashboard.dart';
import 'package:dragonbone/linux/terminal_card.dart';
import 'package:dragonbone/main.dart';
import 'package:dragonbone/models/model_profile_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  Future<void> open(
    WidgetTester tester, {
    ChatSessionStore sessionStore = const ChatSessionStore(),
    Future<List<XFile>> Function()? pickImages,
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
          pickImages: pickImages,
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
      await tap(tester, find.byKey(ValueKey('conversation-${previous.id}')));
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
      expect(find.text('本机对话'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('home-drawer')),
          matching: find.byType(TextField),
        ),
        findsOneWidget,
      );
      expect(find.text('桌宠与互动'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('home-drawer')),
          matching: find.text('新对话'),
        ),
        findsOneWidget,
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
      // scrollUntilVisible 最后一次定位后要等布局更新，不能读取缓存区的旧坐标。
      await tester.pumpAndSettle();
      expect(panel.hitTestable(), findsOneWidget);
      final position = tester.getCenter(panel);
      final bounds = tester.getRect(find.byKey(const ValueKey('home-drawer')));
      expect(position.dy, greaterThan(bounds.bottom - 90));
      expect(position.dy, lessThan(bounds.bottom));
      expect(prefs.getString('chat.history.v1'), '{"version":1,"messages":[]}');
      await tester.tap(panel);
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  Future<void> openStatusCards(WidgetTester tester) async {
    await swipe(tester, -145);
    expect(find.byType(RuntimeDashboard), findsNothing);
    expect(find.byType(TerminalCard), findsNothing);
    final panel = find.byKey(const ValueKey('home-drawer'));
    final action = find.descendant(of: panel, matching: find.text('状态卡片'));
    await tester.scrollUntilVisible(
      action,
      150,
      scrollable: find.descendant(of: panel, matching: find.byType(Scrollable)),
    );
    await tap(tester, action);
    expect(panel, findsNothing);
    expect(find.text('添加或管理卡片'), findsOneWidget);
  }

  testWidgets('status cards load only on demand and preserve legacy choices', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('home.visibleCards.v1', ['model']);
    await open(tester);
    await swipe(tester, 145);
    expect(find.text('搜索对话'), findsOneWidget);
    expect(find.byType(RuntimeDashboard), findsNothing);
    expect(find.byType(TerminalCard), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await openStatusCards(tester);
    expect(find.text('模型连接'), findsOneWidget);
    expect(find.byKey(const ValueKey('home-pet-settings')), findsOneWidget);
    expect(find.byType(TerminalCard), findsNothing);
    expect(prefs.containsKey('home.visibleCards.v2'), isFalse);
    await tap(tester, find.byTooltip('移出模型连接'));
    expect(prefs.getStringList('home.visibleCards.v2'), ['pet']);
    await tap(tester, find.text('添加或管理卡片'));
    await tap(tester, find.widgetWithText(CheckboxListTile, '终端'));
    await tap(tester, find.text('保存布局'));
    expect(prefs.getStringList('home.visibleCards.v2'), ['pet', 'terminal']);
    expect(prefs.getStringList('home.visibleCards.v1'), ['model']);
    expect(find.byType(TerminalCard), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(RuntimeDashboard), findsNothing);
    await openStatusCards(tester);
    expect(find.byType(TerminalCard), findsOneWidget);
    expect(find.text('模型连接'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty status cards stay empty and cancelling does not write', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('home.visibleCards.v2', []);
    await open(tester);
    await openStatusCards(tester);
    expect(find.text('暂无状态卡片，可在上方添加。'), findsOneWidget);
    await tap(tester, find.text('添加或管理卡片'));
    await tap(tester, find.widgetWithText(CheckboxListTile, '运行状态'));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(RuntimeDashboard), findsNothing);
    expect(prefs.getStringList('home.visibleCards.v2'), isEmpty);
  });

  testWidgets('left drawer searches the complete local conversation list', (
    tester,
  ) async {
    const store = ChatSessionStore();
    final first = await store.create();
    await store.saveSession(
      first.copyWith(
        messages: const [ChatHistoryMessage(text: 'Alpha 对话', isUser: true)],
      ),
    );
    final second = await store.create();
    await store.saveSession(
      second.copyWith(
        messages: const [ChatHistoryMessage(text: 'Beta 对话', isUser: true)],
      ),
    );
    await open(tester, sessionStore: store);
    await swipe(tester, 145);
    final drawer = find.byKey(const ValueKey('home-drawer'));
    expect(
      find.descendant(of: drawer, matching: find.text('搜索对话')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: drawer, matching: find.text('Alpha 对话')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: drawer, matching: find.text('Beta 对话')),
      findsOneWidget,
    );
    final search = find.descendant(
      of: drawer,
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(search).autofocus, isFalse);
    await tester.enterText(search, 'Alpha');
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: drawer, matching: find.text('Alpha 对话')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: drawer, matching: find.text('Beta 对话')),
      findsNothing,
    );
    await tester.enterText(search, '没有此会话');
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: drawer, matching: find.text('没有找到对话')),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: drawer, matching: find.text('Alpha 对话')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: drawer, matching: find.text('Beta 对话')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(ValueKey('conversation-${first.id}')));
    await tester.pumpAndSettle();
    expect((await store.load()).currentId, first.id);
    final composer = find.byWidgetPredicate(
      (widget) =>
          widget is TextField && widget.decoration?.hintText == '发消息给龙骨',
    );
    await tester.enterText(composer, 'Alpha 草稿');
    await swipe(tester, 145);
    await tester.tap(find.byKey(ValueKey('conversation-${second.id}')));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(composer).controller!.text, isEmpty);
    await swipe(tester, 145);
    await tester.tap(find.byKey(ValueKey('conversation-${first.id}')));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(composer).controller!.text, 'Alpha 草稿');
    expect(tester.takeException(), isNull);
  });

  group('left drawer image drafts', () {
    const store = ChatSessionStore();
    final chips = find.byType(InputChip);
    final addImages = find.byTooltip('添加图片');
    final composer = find.byType(TextField);
    final sample = Uint8List.fromList(utf8.encode('in-memory-draft-image'));
    XFile image() => XFile.fromData(sample, mimeType: 'image/png');

    Future<void> select(WidgetTester tester, ChatSession session) async {
      await swipe(tester, 145);
      await tap(tester, find.byKey(ValueKey('conversation-${session.id}')));
      expect(find.byKey(const ValueKey('home-drawer')), findsNothing);
      expect((await store.load()).currentId, session.id);
    }

    testWidgets('same-title chats restore independent unsent images by ID', (
      tester,
    ) async {
      final a = await store.create();
      final b = await store.create();
      expect(a.title, b.title);
      var picks = 0;
      await open(
        tester,
        pickImages: () async {
          picks++;
          return [image(), if (picks == 1) image()];
        },
      );
      await tester.enterText(composer, '乙的草稿');
      await tap(tester, addImages);
      expect(chips, findsNWidgets(2));

      await select(tester, a);
      expect(chips, findsNothing);
      expect(tester.widget<TextField>(composer).controller!.text, isEmpty);
      await tap(tester, addImages);
      expect(chips, findsOneWidget);

      await select(tester, b);
      expect(chips, findsNWidgets(2));
      expect(tester.widget<TextField>(composer).controller!.text, '乙的草稿');
      await select(tester, a);
      expect(chips, findsOneWidget);
      expect(tester.widget<TextField>(composer).controller!.text, isEmpty);
      tester.widget<InputChip>(chips).onDeleted!();
      await tester.pumpAndSettle();
      await select(tester, b);
      expect(chips, findsNWidgets(2));
      await select(tester, a);
      expect(chips, findsNothing);
      expect(picks, 2);
      final sessions = (await store.load()).sessions;
      expect(sessions, hasLength(2));
      expect(
        sessions.map((session) => session.messages),
        everyElement(isEmpty),
      );
      final prefs = await SharedPreferences.getInstance();
      final history = prefs.getString(ChatSessionStore.storageKey)!;
      expect(history, isNot(contains(base64Encode(sample))));
      expect(history, isNot(contains('乙的草稿')));
    });

    testWidgets('a failed switch keeps the current image draft editable', (
      tester,
    ) async {
      final failing = _FailingSessionStore();
      final target = await failing.create();
      final source = await failing.create();
      await open(
        tester,
        sessionStore: failing,
        pickImages: () async => [image()],
      );
      await tap(tester, addImages);
      failing.failWrites = true;
      await swipe(tester, 145);
      await tap(tester, find.byKey(ValueKey('conversation-${target.id}')));
      expect(find.text('本机会话保存失败，请检查设备存储空间'), findsOneWidget);
      expect((await failing.load()).currentId, source.id);
      expect(chips, findsOneWidget);
      await tap(tester, addImages);
      expect(chips, findsNWidgets(2));
      failing.failWrites = false;
      await select(tester, target);
      expect(chips, findsNothing);
      await select(tester, source);
      expect(chips, findsNWidgets(2));
    });

    testWidgets('a late picker result is not read for the next chat', (
      tester,
    ) async {
      final target = await store.create();
      final source = await store.create();
      final choice = Completer<List<XFile>>();
      final file = _DeferredImage();
      var opened = false;
      await open(
        tester,
        pickImages: () {
          opened = true;
          return choice.future;
        },
      );
      await tap(tester, addImages);
      expect(opened, isTrue);
      await select(tester, target);
      choice.complete([file]);
      await tester.pumpAndSettle();
      expect(file.reads, 0);
      expect(chips, findsNothing);
      await select(tester, source);
      expect(chips, findsNothing);
    });

    for (final returnToSource in [false, true]) {
      testWidgets(
        'a late read cannot attach after switching (return: $returnToSource)',
        (tester) async {
          final target = await store.create();
          final source = await store.create();
          final file = _DeferredImage();
          await open(tester, pickImages: () async => [image(), file]);
          await tap(tester, addImages);
          expect(chips, findsOneWidget);
          expect(file.reads, 1);
          await select(tester, target);
          if (returnToSource) await select(tester, source);
          file.bytes.complete(sample);
          await tester.pumpAndSettle();
          expect(chips, findsNWidgets(returnToSource ? 1 : 0));
          if (!returnToSource) await select(tester, source);
          expect(chips, findsOneWidget);
        },
      );
    }

    testWidgets('only the current chat shows image read errors', (
      tester,
    ) async {
      final target = await store.create();
      await store.create();
      final file = _DeferredImage();
      await open(tester, pickImages: () async => [file]);
      await tap(tester, addImages);
      expect(file.reads, 1);
      await select(tester, target);
      file.bytes.completeError(StateError('old read failed'));
      await tester.pumpAndSettle();
      final notice = find.text('无法打开图片选择器，请稍后重试');
      expect(notice, findsNothing);
      await tap(tester, addImages);
      expect(notice, findsOneWidget);
      expect(chips, findsNothing);
    });
  });

  Future<GlobalKey<PanelSwipeState>> surface(
    WidgetTester tester, {
    Size size = const Size(360, 760),
    EdgeInsets safeInsets = EdgeInsets.zero,
    double textScale = 1,
    ChatSessionSnapshot? snapshot,
    ValueChanged<String>? onSelect,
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
          sessionSnapshot: () => snapshot,
          onSelectSession: onSelect,
          petCard: const SizedBox(height: 72, child: Text('桌宠内容')),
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
  group('left drawer long list', () {
    final snapshot = ChatSessionSnapshot(
      currentId: '0',
      sessions: List.generate(
        40,
        (i) => ChatSession(
          id: '$i',
          title: i == 39
              ? '项目 39 这是一条需要换行显示的很长的会话标题'
              : '项目 $i ${i.isEven ? '周报' : '记录'}',
          messages: const [],
          updatedAt: 10000 - i,
        ),
      ),
    );
    final search = find.descendant(
      of: drawer,
      matching: find.byType(TextField),
    );
    final list = find.descendant(of: drawer, matching: find.byType(ListView));
    final scrollable = find.descendant(
      of: list,
      matching: find.byType(Scrollable),
    );
    double offset(WidgetTester tester) =>
        tester.state<ScrollableState>(scrollable).position.pixels;

    testWidgets('no matches then clear returns to the pre-search offset', (
      tester,
    ) async {
      final key = await surface(tester, snapshot: snapshot);
      key.currentState!.open(true);
      await tester.pumpAndSettle();
      await tester.drag(list, const Offset(0, -430));
      await tester.pumpAndSettle();
      final before = offset(tester);
      expect(before, greaterThan(300));
      await tester.enterText(search, '项目 39');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('conversation-39')).hitTestable(),
        findsOneWidget,
      );
      await tester.enterText(search, '不存在的标题');
      await tester.pumpAndSettle();
      expect(find.text('没有找到对话'), findsOneWidget);
      await tap(tester, find.byTooltip('清空搜索'));
      expect(offset(tester), closeTo(before, .1));
    });

    testWidgets(
      'scrolling hits and deleting the query keeps the full list offset',
      (tester) async {
        final key = await surface(tester, snapshot: snapshot);
        key.currentState!.open(true);
        await tester.pumpAndSettle();
        await tester.drag(list, const Offset(0, -420));
        await tester.pumpAndSettle();
        final before = offset(tester);
        expect(before, greaterThan(300));
        await tester.enterText(search, '周报');
        await tester.pumpAndSettle();
        expect(offset(tester), 0);
        await tester.drag(list, const Offset(0, -180));
        await tester.pumpAndSettle();
        expect(offset(tester), greaterThan(0));
        await tester.enterText(search, '');
        await tester.pumpAndSettle();
        expect(offset(tester), closeTo(before, .1));
      },
    );

    for (final scale in [1.0, 2.0]) {
      testWidgets(
        'last result stays tappable above the keyboard at 320dp, text $scale',
        (tester) async {
          const size = Size(320, 568);
          const keyboard = 264.0;
          final selected = <String>[];
          final key = await surface(
            tester,
            size: size,
            safeInsets: const EdgeInsets.only(top: 24),
            textScale: scale,
            snapshot: snapshot,
            onSelect: selected.add,
          );
          key.currentState!.open(true);
          await tester.pumpAndSettle();
          await tester.enterText(search, '项目');
          addTearDown(tester.view.resetViewInsets);
          tester.view.viewInsets = FakeViewPadding(
            bottom: keyboard * tester.view.devicePixelRatio,
          );
          await tester.pumpAndSettle();
          final fieldRect = tester.getRect(search);
          final last = find.byKey(const ValueKey('conversation-39'));
          await tester.scrollUntilVisible(last, 200, scrollable: scrollable);
          await tester.pumpAndSettle();
          expect(tester.getRect(search), fieldRect);
          expect(tester.widget<TextField>(search).controller!.text, '项目');
          expect(
            tester.getRect(last).top,
            greaterThanOrEqualTo(fieldRect.bottom),
          );
          expect(
            tester.getRect(last).bottom,
            lessThanOrEqualTo(size.height - keyboard),
          );
          expect(last.hitTestable(), findsOneWidget);
          await tester.tap(last);
          await tester.pumpAndSettle();
          expect(selected, ['39']);
          expect(drawer, findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  testWidgets('team opens from both the model capsule and the right drawer', (
    tester,
  ) async {
    await ModelProfileStore().saveProfile(
      const ModelProfile(
        id: 'primary',
        label: '模型',
        protocol: 'openai',
        endpoint: 'https://example.org/v1',
        model: 'assistant',
      ),
    );
    await open(tester);
    final button = find.byKey(const ValueKey('chat-agents'));
    expect(
      tester.getRect(find.byTooltip('切换模型')).contains(tester.getCenter(button)),
      isTrue,
    );
    await tap(tester, button);
    expect(find.text('子代理团队'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await swipe(tester, -145);
    final shortcut = find.descendant(of: drawer, matching: find.text('子代理'));
    await tester.scrollUntilVisible(
      shortcut,
      125,
      scrollable: find
          .descendant(of: drawer, matching: find.byType(Scrollable))
          .first,
    );
    await tap(tester, shortcut);
    expect(find.text('子代理团队'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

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
      find.descendant(of: drawer, matching: find.text('本机对话')),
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
            closeTo(
              (safeRect.width * (details ? .78 : .90)).clamp(0, 460),
              .01,
            ),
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
          final scrollables = find.descendant(
            of: drawer,
            matching: find.byType(Scrollable),
          );
          if (scrollables.evaluate().isNotEmpty) {
            final scrollable = scrollables.first;
            final position = tester.state<ScrollableState>(scrollable).position;
            // The content panel should remain independently scrollable on short screens.
            if (position.maxScrollExtent > 0) {
              await tester.drag(scrollable, const Offset(0, -120));
              await tester.pumpAndSettle();
              expect(position.pixels, greaterThan(0));
            }
          }
          expect(drawer, findsOneWidget);
          final footer = details
              ? find.descendant(of: drawer, matching: find.byType(TextField))
              : find.descendant(of: drawer, matching: find.text('设置'));
          if (!details && scrollables.evaluate().isNotEmpty) {
            await tester.scrollUntilVisible(
              footer,
              100,
              scrollable: scrollables.first,
            );
            await tester.pumpAndSettle();
          }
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
      expect(left.width, closeTo(234, .001));
      expect(left.height, closeTo(699.2, .001));
      expect(left.travel, closeTo(262, .001));
      expect(right.travel, closeTo(318, .001));
      expect(left.translation(details: true, progress: 0), closeTo(-262, .001));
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

class _DeferredImage extends XFile {
  _DeferredImage() : super('deferred.png', mimeType: 'image/png');

  final bytes = Completer<Uint8List>();
  int reads = 0;

  @override
  Future<Uint8List> readAsBytes() {
    reads++;
    return bytes.future;
  }
}

class _FailingSessionStore extends ChatSessionStore {
  bool failWrites = false;

  @override
  Future<void> saveSession(ChatSession session) {
    if (failWrites) throw StateError('test write failure');
    return super.saveSession(session);
  }
}
