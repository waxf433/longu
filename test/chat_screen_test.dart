import 'dart:async';

import 'package:dragonbone/chat/chat_call_ui.dart' show CallDetails;
import 'package:dragonbone/chat/chat_history_store.dart';
import 'package:dragonbone/chat/chat_session_store.dart';
import 'package:dragonbone/main.dart';
import 'package:dragonbone/models/model_profile_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'model.endpoint': 'https://example.com/v1',
      'model.name': 'test-model',
      'persona.name': '小龙',
    });
  });

  Future<void> open(
    WidgetTester tester,
    ChatClient client,
    _History history, {
    ApiKeyStore? keys,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ChatScreen(
          client: client,
          historyStore: history,
          keyStore: keys ?? _Keys(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> send(WidgetTester tester, [String text = '你好']) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
  }

  testWidgets('stream deltas appear immediately without saving each token', (
    tester,
  ) async {
    final client = _StreamClient();
    final history = _History();
    await open(tester, client, history);
    await send(tester);
    expect(history.saves, hasLength(1));
    client.controllers.single.add('第一');
    await tester.pumpAndSettle();
    expect(find.text('第一'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).readOnly, isTrue);
    client.controllers.single.add('段回复');
    await tester.pumpAndSettle();
    expect(find.text('第一段回复'), findsOneWidget);
    expect(history.saves, hasLength(1));
    client.controllers.single.close();
    await tester.pumpAndSettle();
    expect(history.messages.last.text, '第一段回复');
    expect(history.saves, hasLength(2));
    expect(find.byTooltip('发送'), findsOneWidget);
  });

  testWidgets(
    'historical session model is used without changing global default',
    (tester) async {
      final modelStore = await ModelProfileStore.open();
      await modelStore.saveProfile(
        const ModelProfile(
          id: 'default-one',
          label: '默认渠道',
          protocol: 'openai',
          endpoint: 'https://one.example/v1',
          model: 'alpha',
        ),
      );
      await modelStore.saveProfile(
        const ModelProfile(
          id: 'session-two',
          label: '会话渠道',
          protocol: 'openai',
          endpoint: 'https://two.example/v1',
          model: 'beta',
        ),
      );
      const sessions = ChatSessionStore();
      await sessions.create(profileId: 'session-two', model: 'beta');
      final client = _CaptureClient();
      await tester.pumpWidget(
        MaterialApp(
          home: ChatScreen(
            client: client,
            historyStore: _History(),
            sessionStore: sessions,
            keyStore: _Keys(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await send(tester, '会话自己的请求');
      expect(client.uri!.host, 'two.example');
      expect(client.body!['model'], 'beta');
      expect(await modelStore.loadActiveId(), 'default');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('stop before text cancels and restores outgoing draft', (
    tester,
  ) async {
    final client = _StreamClient();
    final history = _History();
    await open(tester, client, history);
    await send(tester, '恢复草稿');
    await tester.tap(find.byTooltip('停止生成'));
    await tester.pumpAndSettle();
    expect(client.tokens.single.isCancelled, isTrue);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '恢复草稿',
    );
    expect(find.byType(SelectableText), findsNothing);
    expect(history.messages, isEmpty);
    client.controllers.single.add('迟到回复');
    await tester.pumpAndSettle();
    expect(find.text('迟到回复'), findsNothing);
    client.controllers.single.close();
  });

  testWidgets(
    'partial stop keeps user and interrupted response; new send works',
    (tester) async {
      final client = _StreamClient();
      final history = _History();
      await open(tester, client, history);
      await send(tester);
      client.controllers[0].add('未完');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('停止生成'));
      await tester.pumpAndSettle();
      expect(find.text('未完'), findsOneWidget);
      expect(find.text('回复中断'), findsOneWidget);
      expect(history.messages.last.interrupted, isTrue);
      expect(history.messages.first.text, '你好');
      await send(tester, '继续');
      client.controllers[0].add('旧回复');
      client.controllers[1].add('新回复');
      await tester.pumpAndSettle();
      expect(find.text('旧回复'), findsNothing);
      expect(find.text('新回复'), findsOneWidget);
      client.controllers[0].close();
      client.controllers[1].close();
      await tester.pumpAndSettle();
      expect(history.messages.last.text, '新回复');
    },
  );

  testWidgets(
    'partial network failure retains text and interruption metadata',
    (tester) async {
      final client = _StreamClient();
      final history = _History();
      await open(tester, client, history);
      await send(tester);
      client.controllers.single.add('已经收到');
      await tester.pumpAndSettle();
      client.controllers.single.addError(
        const ChatRequestException('网络中断（测试）'),
      );
      await tester.pumpAndSettle();
      expect(find.text('已经收到'), findsOneWidget);
      expect(find.text('回复中断'), findsOneWidget);
      expect(find.text('网络中断（测试）'), findsWidgets);
      expect(find.text('确认后重试'), findsOneWidget);
      expect(history.messages, hasLength(2));
      expect(history.messages.last.interrupted, isTrue);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
    },
  );

  for (final partial in [false, true]) {
    testWidgets('retry belongs to latest failure only (partial=$partial)', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 960));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final client = _StreamClient();
      await open(tester, client, _History());
      await send(tester, '上个问题');
      client.controllers.first
        ..add('上次的部分回复')
        ..addError(const ChatRequestException('上次失败'));
      await tester.pumpAndSettle();
      final retry = find.text('确认后重试');
      expect(retry, findsOneWidget);
      final oldRetry = tester
          .widget<CallDetails>(find.byType(CallDetails))
          .onRetry!;

      await tester.drag(find.byType(SnackBar), const Offset(0, 100));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      await send(tester, '本次问题');
      expect(client.bodies, hasLength(2));
      expect(retry, findsNothing);
      if (partial) client.controllers.last.add('本次的部分回复');
      client.controllers.last.addError(const ChatRequestException('本次失败'));
      await tester.pumpAndSettle();
      expect(find.text('上次的部分回复'), findsOneWidget);
      expect(find.text('请求未完成'), partial ? findsNothing : findsOneWidget);
      expect(retry, findsOneWidget);
      final details = find.ancestor(
        of: retry,
        matching: find.byType(CallDetails),
      );
      expect(tester.widget<CallDetails>(details).error, '本次失败');
      oldRetry();
      await tester.pumpAndSettle();
      expect(find.text('再次发送请求？'), findsNothing);
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(find.textContaining('可能重复计费'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(client.bodies, hasLength(2));
      expect(retry, findsOneWidget);
    });
  }

  testWidgets(
    'a burst followed by failure before vsync keeps every chunk once',
    (tester) async {
      final client = _StreamClient();
      final history = _History();
      await open(tester, client, history);
      await send(tester);
      final chunks = List.generate(30, (i) => '$i·');
      for (final chunk in chunks) {
        client.controllers.single.add(chunk);
      }
      client.controllers.single.addError(const ChatRequestException('中途断线'));
      await tester.pumpAndSettle();
      expect(history.messages, hasLength(2));
      expect(history.messages.last.text, chunks.join());
      expect(history.messages.last.interrupted, isTrue);
      expect(find.text(chunks.join()), findsOneWidget);
      client.controllers.single.close();
    },
  );

  testWidgets(
    'stop before next frame saves buffered text without late chunks',
    (tester) async {
      final client = _StreamClient();
      final history = _History();
      await open(tester, client, history);
      await send(tester);
      client.controllers.single
        ..add('收到')
        ..add('末段');
      await tester.idle();
      await tester.tap(find.byTooltip('停止生成'));
      client.controllers.single.add('迟到');
      await tester.pumpAndSettle();
      expect(history.messages.map((m) => m.text), ['你好', '收到末段']);
      expect(history.messages.last.interrupted, isTrue);
      expect(find.text('收到末段'), findsOneWidget);
      client.controllers.single.close();
    },
  );

  testWidgets('legacy response after cancel cannot overwrite a newer turn', (
    tester,
  ) async {
    final client = _LegacyClient();
    final history = _History();
    await open(tester, client, history);
    await send(tester, '旧问题');
    await tester.tap(find.byTooltip('停止生成'));
    await tester.pumpAndSettle();
    await send(tester, '新问题');
    client.replies[0].complete('旧答案');
    await tester.pumpAndSettle();
    expect(find.byTooltip('停止生成'), findsOneWidget);
    client.replies[1].complete('新答案');
    await tester.pumpAndSettle();
    expect(find.text('旧答案'), findsNothing);
    expect(find.text('新答案'), findsOneWidget);
    expect(history.messages.map((m) => m.text), ['新问题', '新答案']);
  });

  testWidgets(
    'restored image metadata is visible and never becomes visual input',
    (tester) async {
      final history = _History(
        messages: const [
          ChatHistoryMessage(text: '', isUser: true, imageCount: 2),
          ChatHistoryMessage(text: '先前回复', isUser: false, interrupted: true),
        ],
      );
      final client = _StreamClient();
      await open(tester, client, history);
      expect(find.text('图片未保存（2 张）'), findsOneWidget);
      expect(find.text('回复中断'), findsOneWidget);
      expect(find.textContaining('恢复的图片不会重新发送'), findsOneWidget);
      await send(tester);
      final turns = client.bodies.single['messages'] as List;
      expect(turns.first['content'], '[之前附带2张图片，附件未保存]');
      expect(turns.first['images'], isEmpty);
      final metadata = history.messages.first.toJson();
      expect(
        metadata.keys,
        unorderedEquals(['text', 'isUser', 'interrupted', 'imageCount']),
      );
      expect(metadata['imageCount'], 2);
      await tester.tap(find.byTooltip('停止生成'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('history loading gates send and damaged history is explained', (
    tester,
  ) async {
    final history = _History()..loading = Completer<ChatHistorySnapshot>();
    final client = _StreamClient();
    await tester.pumpWidget(
      MaterialApp(
        home: ChatScreen(
          client: client,
          keyStore: _Keys(),
          historyStore: history,
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), '等待加载');
    expect(
      tester
          .widget<IconButton>(
            find.widgetWithIcon(IconButton, Icons.send_rounded),
          )
          .onPressed,
      isNull,
    );
    history.loading!.complete(const ChatHistorySnapshot(recovered: true));
    await tester.pumpAndSettle();
    expect(find.text('本机会话记录损坏，已恢复为空会话'), findsOneWidget);
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(client.controllers, hasLength(1));
    await tester.tap(find.byTooltip('停止生成'));
    await tester.pumpAndSettle();
  });

  testWidgets('clear confirms and preserves persona model and draft', (
    tester,
  ) async {
    final history = _History(
      messages: const [ChatHistoryMessage(text: '历史消息', isUser: true)],
    );
    await open(tester, _StreamClient(), history);
    await tester.enterText(find.byType(TextField), '未发草稿');
    await tester.tap(find.byTooltip('清空当前会话'));
    await tester.pumpAndSettle();
    expect(find.textContaining('人格、模型设置和输入草稿会保留'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('历史消息'), findsOneWidget);
    await tester.tap(find.byTooltip('清空当前会话'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清空会话'));
    await tester.pumpAndSettle();
    expect(find.text('历史消息'), findsNothing);
    expect(history.messages, isEmpty);
    expect(history.clears, 1);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '未发草稿',
    );
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('persona.name'), '小龙');
    expect(prefs.getString('model.name'), 'test-model');
  });

  testWidgets('clear waits behind saves and rejects late network callbacks', (
    tester,
  ) async {
    final history = _History()..saving = Completer<void>();
    final client = _StreamClient();
    await open(tester, client, history);
    await send(tester);
    client.controllers.single.add('部分');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('清空当前会话'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清空会话'));
    await tester.pumpAndSettle();
    expect(client.tokens.single.isCancelled, isTrue);
    client.controllers.single.add('迟到');
    history.saving!.complete();
    await tester.pumpAndSettle();
    expect(history.messages, isEmpty);
    expect(history.clears, 1);
    expect(find.text('部分'), findsNothing);
    expect(find.text('部分迟到'), findsNothing);
  });

  testWidgets('clear during configuration prevents request from starting', (
    tester,
  ) async {
    final history = _History();
    final keys = _Keys()..readGate = Completer<String?>();
    final client = _StreamClient();
    await open(tester, client, history, keys: keys);
    await send(tester);
    await tester.tap(find.byTooltip('清空当前会话'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清空会话'));
    await tester.pumpAndSettle();
    keys.readGate!.complete('key');
    await tester.pumpAndSettle();
    expect(client.controllers, isEmpty);
    expect(history.messages, isEmpty);
    expect(find.byTooltip('发送'), findsOneWidget);
  });

  testWidgets(
    'dispose cancels and saves partial without setState after dispose',
    (tester) async {
      final history = _History();
      final client = _StreamClient();
      await open(tester, client, history);
      await send(tester);
      client.controllers.single.add('离开时的部分');
      await tester.pumpAndSettle();
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pumpAndSettle();
      expect(client.tokens.single.isCancelled, isTrue);
      expect(history.messages.last.text, '离开时的部分');
      expect(history.messages.last.interrupted, isTrue);
      client.controllers.single.add('离开后迟到');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('persistence failure remains visible without exposing errors', (
    tester,
  ) async {
    final history = _History()..failSave = true;
    final client = _StreamClient();
    await open(tester, client, history);
    await send(tester);
    expect(find.text('本机会话保存失败，请检查设备存储空间'), findsOneWidget);
    expect(find.textContaining('secret'), findsNothing);
    await tester.tap(find.byTooltip('停止生成'));
    await tester.pumpAndSettle();
  });

  testWidgets('immediately reopening observes the dispose partial save', (
    tester,
  ) async {
    final history = _History();
    final client = _StreamClient();
    await open(tester, client, history);
    await send(tester);
    client.controllers.single.add('最新部分');
    await tester.pumpAndSettle();
    history.saving = Completer<void>();
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pumpWidget(
      MaterialApp(
        home: ChatScreen(
          client: _StreamClient(),
          keyStore: _Keys(),
          historyStore: history,
        ),
      ),
    );
    history.saving!.complete();
    await tester.pumpAndSettle();
    expect(find.text('最新部分'), findsOneWidget);
    expect(find.text('回复中断'), findsOneWidget);
  });
}

class _History extends ChatHistoryStore {
  _History({List<ChatHistoryMessage> messages = const []})
    : messages = List.of(messages);
  List<ChatHistoryMessage> messages;
  final saves = <List<ChatHistoryMessage>>[];
  Completer<ChatHistorySnapshot>? loading;
  Completer<void>? saving;
  bool failSave = false;
  int clears = 0;
  Future<void> _tail = Future.value();

  Future<T> _queued<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  @override
  Future<ChatHistorySnapshot> load() => _queued(
    () async => loading != null
        ? loading!.future
        : ChatHistorySnapshot(messages: List.of(messages)),
  );

  @override
  Future<void> save(List<ChatHistoryMessage> value) {
    final copy = List<ChatHistoryMessage>.of(value);
    saves.add(copy);
    return _queued(() async {
      if (saving != null) await saving!.future;
      if (failSave) throw StateError('secret');
      messages = copy;
    });
  }

  @override
  Future<void> clear() => _queued(() async {
    clears++;
    messages = [];
  });
}

class _Keys implements ApiKeyStore {
  Completer<String?>? readGate;
  @override
  Future<String?> read({String profileId = 'default'}) async =>
      readGate != null ? readGate!.future : 'test-key';
  @override
  Future<void> write(String value, {String profileId = 'default'}) async {}
  @override
  Future<void> delete({String profileId = 'default'}) async {}
}

class _StreamClient implements StreamingChatClient {
  final controllers = <StreamController<String>>[];
  final tokens = <ChatCancellation>[];
  final bodies = <Map<String, Object>>[];

  @override
  Stream<String> stream(
    Uri uri,
    String apiKey,
    Map<String, Object> body, {
    required ChatCancellation cancellation,
  }) {
    final controller = StreamController<String>();
    controllers.add(controller);
    tokens.add(cancellation);
    bodies.add(body);
    return controller.stream;
  }

  @override
  Future<String> complete(Uri uri, String apiKey, Map<String, Object> body) =>
      throw UnimplementedError();
}

class _LegacyClient implements ChatClient {
  final replies = <Completer<String>>[];
  @override
  Future<String> complete(Uri uri, String apiKey, Map<String, Object> body) {
    final reply = Completer<String>();
    replies.add(reply);
    return reply.future;
  }
}

class _CaptureClient implements ChatClient {
  Uri? uri;
  Map<String, Object>? body;

  @override
  Future<String> complete(
    Uri value,
    String key,
    Map<String, Object> payload,
  ) async {
    uri = value;
    body = payload;
    return '已收到';
  }
}
