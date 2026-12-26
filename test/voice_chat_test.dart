import 'dart:async';

import 'package:dragonbone/chat/chat_bubbles.dart';
import 'package:dragonbone/chat/chat_history_store.dart';
import 'package:dragonbone/main.dart';
import 'package:dragonbone/voice/voice_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Voice implements VoiceController {
  final stream = StreamController<VoiceEvent>.broadcast(sync: true);
  final recognition = <Completer<String?>>[];
  final speechIds = <String>[];
  int cancels = 0;
  int stops = 0;
  @override
  Future<VoiceCapabilities> capabilities() async =>
      const VoiceCapabilities(recognitionAvailable: true, ttsAvailable: true);
  @override
  Future<String?> recognize() {
    final pending = Completer<String?>();
    recognition.add(pending);
    return pending.future;
  }

  @override
  Future<void> cancelRecognition() async {
    cancels++;
  }

  @override
  Stream<VoiceEvent> get events => stream.stream;
  @override
  Future<void> speak({
    required String id,
    required String text,
    double rate = 1,
  }) async {
    speechIds.add(id);
  }

  @override
  Future<void> stop() async {
    stops++;
  }
}

class _History extends ChatHistoryStore {
  const _History();
  @override
  Future<ChatHistorySnapshot> load() async => const ChatHistorySnapshot(
    messages: [ChatHistoryMessage(text: '已完成回复', isUser: false)],
  );
  @override
  Future<void> save(List<ChatHistoryMessage> messages) async {}
  @override
  Future<void> clear() async {}
}

class _Client implements ChatClient {
  int sends = 0;
  Map<String, Object>? lastBody;
  @override
  Future<String> complete(
    Uri uri,
    String apiKey,
    Map<String, Object> body,
  ) async {
    sends++;
    lastBody = body;
    return '新的回复';
  }
}

class _Keys implements ApiKeyStore {
  @override
  Future<String?> read({String profileId = 'default'}) async => 'test-key';
  @override
  Future<void> write(String value, {String profileId = 'default'}) async {}
  @override
  Future<void> delete({String profileId = 'default'}) async {}
}

void main() {
  setUp(
    () => SharedPreferences.setMockInitialValues({
      'model.endpoint': 'https://example.com/v1',
      'model.name': 'test-model',
    }),
  );

  Future<void> open(
    WidgetTester tester,
    _Voice voice,
    _Client client, {
    bool home = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ChatScreen(
          voiceController: voice,
          client: client,
          historyStore: const _History(),
          keyStore: _Keys(),
          homePanel: home ? (_) {} : null,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> recognize(WidgetTester tester) async {
    await tester.tap(find.byTooltip('语音输入'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开系统识别'));
    await tester.pumpAndSettle();
  }

  String draft(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).controller!.text;

  testWidgets(
    'each recognition explains disclosure and cancel changes nothing',
    (tester) async {
      final voice = _Voice();
      final client = _Client();
      await open(tester, voice, client);
      await tester.enterText(find.byType(TextField), '草稿');
      await tester.tap(find.byTooltip('语音输入'));
      await tester.pumpAndSettle();
      expect(find.textContaining('系统服务可能联网'), findsOneWidget);
      expect(voice.recognition, isEmpty);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(draft(tester), '草稿');
      expect(voice.recognition, isEmpty);
      expect(client.sends, 0);
    },
  );

  testWidgets(
    'recognition appends to current edits without automatic model send',
    (tester) async {
      final voice = _Voice();
      final client = _Client();
      await open(tester, voice, client);
      await tester.enterText(find.byType(TextField), '原草稿');
      await recognize(tester);
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.send_rounded),
            )
            .onPressed,
        isNull,
      );
      await tester.enterText(find.byType(TextField), '识别期间编辑');
      voice.recognition.single.complete('  你好  ');
      await tester.pumpAndSettle();
      expect(draft(tester), '识别期间编辑\n你好');
      expect(client.sends, 0);
      await tester.tap(find.byTooltip('语音输入'));
      await tester.pumpAndSettle();
      expect(find.text('使用系统语音输入？'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('cancel and dispose ignore late recognition results', (
    tester,
  ) async {
    final voice = _Voice();
    await open(tester, voice, _Client());
    await tester.enterText(find.byType(TextField), '保留');
    await recognize(tester);
    await tester.tap(find.byTooltip('取消语音识别'));
    await tester.pumpAndSettle();
    expect(voice.cancels, 1);
    await recognize(tester);
    voice.recognition.first.complete('旧的迟到');
    await tester.pumpAndSettle();
    expect(draft(tester), '保留');
    voice.recognition.last.complete(null);
    await tester.pumpAndSettle();
    expect(draft(tester), '保留');
    await recognize(tester);
    await tester.pumpWidget(const SizedBox());
    voice.recognition.last.complete('关闭后迟到');
    await tester.pumpAndSettle();
    expect(voice.cancels, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'manual speech uses real started state; send and dispose stop it',
    (tester) async {
      final voice = _Voice();
      final client = _Client();
      await open(tester, voice, client);
      expect(voice.speechIds, isEmpty);
      await tester.tap(find.text('朗读'));
      await tester.pumpAndSettle();
      expect(find.text('准备朗读 · 停止'), findsOneWidget);
      voice.stream.add(VoiceEvent(voice.speechIds.single, 'started'));
      await tester.pumpAndSettle();
      expect(find.text('正在朗读 · 停止'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '发给模型');
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      expect(voice.stops, 1);
      expect(client.sends, 1);
      await tester.tap(find.text('朗读').first);
      await tester.pumpAndSettle();
      final stops = voice.stops;
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(voice.stops, stops + 1);
    },
  );

  testWidgets('identical replies keep separate speech controls', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final voice = _Voice();
    await open(tester, voice, _Client());
    for (final question in ['第一问', '第二问']) {
      await tester.enterText(find.byType(TextField), question);
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
    }
    final replies = find.widgetWithText(ChatMessageBubble, '新的回复');
    expect(replies, findsNWidgets(2));
    Finder action(int index, String label) =>
        find.descendant(of: replies.at(index), matching: find.text(label));
    await tester.tap(action(0, '朗读'));
    await tester.pumpAndSettle();
    final firstId = voice.speechIds.single;
    expect(action(0, '准备朗读 · 停止'), findsOneWidget);
    await tester.tap(action(1, '朗读'));
    await tester.pumpAndSettle();
    expect(voice.speechIds, hasLength(2));
    voice.stream.add(VoiceEvent(firstId, 'started'));
    await tester.pumpAndSettle();
    expect(action(0, '朗读'), findsOneWidget);
    expect(action(1, '准备朗读 · 停止'), findsOneWidget);
    voice.stream.add(VoiceEvent(voice.speechIds.last, 'started'));
    await tester.pumpAndSettle();
    await tester.tap(action(1, '正在朗读 · 停止'));
    await tester.pumpAndSettle();
    expect(voice.stops, 2);
    expect(action(1, '朗读'), findsOneWidget);
    expect(voice.speechIds, hasLength(2));
  });

  testWidgets(
    'system recognizer pause keeps pending result while TTS stops on inactive',
    (tester) async {
      final voice = _Voice();
      await open(tester, voice, _Client());
      await tester.tap(find.text('朗读'));
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pumpAndSettle();
      expect(voice.stops, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await recognize(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      expect(voice.cancels, 0);
      voice.recognition.single.complete('系统返回');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(draft(tester), '系统返回');
    },
  );

  testWidgets(
    'web fallback explains unavailability without plugin exceptions',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: ChatScreen(
            voiceController: MethodChannelVoiceController(isWeb: true),
            historyStore: const _History(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('朗读'));
      await tester.pumpAndSettle();
      expect(find.textContaining('网页版暂不支持语音'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await recognize(tester);
      expect(find.textContaining('没有可用的系统语音识别服务'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'home composer sends directly and new chat confirms before clearing',
    (tester) async {
      final client = _Client();
      await open(tester, _Voice(), client, home: true);
      expect(find.byTooltip('设置'), findsNothing);
      expect(find.byType(ChatScreen), findsOneWidget);
      await tester.enterText(find.byType(TextField), '主页直接发送');
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      expect(client.sends, 1);
      expect(find.text('新的回复'), findsOneWidget);
      expect(find.byType(ChatScreen), findsOneWidget);
      await tester.enterText(find.byType(TextField), '保留的草稿');
      await tester.tap(find.byTooltip('新对话'));
      await tester.pumpAndSettle();
      expect(find.text('开始新对话？'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text('新的回复'), findsOneWidget);
      await tester.tap(find.byTooltip('新对话'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('清空并新建'));
      await tester.pumpAndSettle();
      expect(find.text('新的回复'), findsNothing);
      expect(draft(tester), '保留的草稿');
      expect(client.sends, 1);
    },
  );

  testWidgets(
    'voice call shares current history but never sends or replaces composer draft',
    (tester) async {
      const audio = MethodChannel('com.longu.ll/voice');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            audio,
            (call) async => call.method == 'setCallOutput' ? false : null,
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(audio, null),
      );
      final client = _Client();
      final voice = _Voice();
      await open(tester, voice, client, home: true);
      await tester.enterText(find.byType(TextField), '不能发送的草稿');
      await tester.tap(find.byTooltip('语音对话'));
      await tester.pumpAndSettle();
      expect(find.text('AI 语音对话'), findsOneWidget);
      await tester.tap(find.byTooltip('说话'));
      await tester.pumpAndSettle();
      expect(voice.recognition, hasLength(1));
      voice.recognition.single.complete('确认后的语音内容');
      await tester.pumpAndSettle();
      expect(client.sends, 0);
      await tester.tap(find.text('发送并朗读'));
      await tester.pumpAndSettle();
      expect(client.sends, 1);
      final messages = client.lastBody!['messages']! as List;
      expect((messages.first as Map)['content'], '已完成回复');
      expect((messages.last as Map)['content'], '确认后的语音内容');
      expect((messages.last as Map)['images'], isEmpty);
      expect(messages.toString(), isNot(contains('不能发送的草稿')));
      await tester.tap(find.byTooltip('挂断'));
      await tester.pumpAndSettle();
      expect(draft(tester), '不能发送的草稿');
      expect(find.text('新的回复'), findsOneWidget);
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
