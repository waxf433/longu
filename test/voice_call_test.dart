import 'dart:async';

import 'package:dragonbone/voice/voice_call.dart';
import 'package:dragonbone/voice/voice_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Voice implements VoiceController {
  final stream = StreamController<VoiceEvent>.broadcast(sync: true);
  final recognition = <Completer<String?>>[];
  final speechIds = <String>[];
  final speechText = <String>[];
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
  Future<void> cancelRecognition() async => cancels++;
  @override
  Stream<VoiceEvent> get events => stream.stream;
  @override
  Future<void> speak({
    required String id,
    required String text,
    double rate = 1,
  }) async {
    speechIds.add(id);
    speechText.add(text);
  }

  @override
  Future<void> stop() async => stops++;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.longu.ll/voice');
  late _Voice voice;
  late SpeechPlayback speech;
  late List<MethodCall> calls;
  late List<String> sends;
  late Completer<String?> response;
  late bool routeOk;
  late int cancellations;

  setUp(() {
    voice = _Voice();
    speech = SpeechPlayback(voice);
    calls = [];
    sends = [];
    response = Completer<String?>();
    routeOk = true;
    cancellations = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return call.method == 'setCallOutput' ? routeOk : null;
        });
  });
  tearDown(() async {
    speech.dispose();
    await voice.stream.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Future<void> open(WidgetTester tester, {double scale = 1}) async {
    response = Completer<String?>();
    await tester.binding.setSurfaceSize(const Size(360, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push<void>(
                context,
                MaterialPageRoute(
                  builder: (_) => VoiceCall(
                    voice: voice,
                    speech: speech,
                    send: (text) {
                      sends.add(text);
                      return response.future;
                    },
                    cancel: () => cancellations++,
                    avatar: const SizedBox(width: 136, height: 136),
                    destination: '测试模型 · example.com',
                  ),
                ),
              ),
              child: const Text('进入'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('进入'));
    await tester.pumpAndSettle();
  }

  Future<void> recognized(WidgetTester tester) async {
    await tester.tap(find.byTooltip('说话'));
    await tester.pumpAndSettle();
    voice.recognition.last.complete('  语音提问  ');
    await tester.pumpAndSettle();
  }

  testWidgets(
    'recognition requires confirmation and reply releases real route',
    (tester) async {
      await open(tester);
      expect(find.textContaining('确认后才发送'), findsOneWidget);
      await recognized(tester);
      expect(sends, isEmpty);
      expect(voice.speechText, isEmpty);
      expect(find.text('语音提问'), findsOneWidget);
      await tester.tap(find.text('发送并朗读'));
      await tester.pumpAndSettle();
      expect(sends, ['语音提问']);
      response.complete('模型回复');
      await tester.pumpAndSettle();
      expect(voice.speechText, ['模型回复']);
      expect(calls.where((c) => c.method == 'setCallOutput').single.arguments, {
        'speaker': true,
      });
      voice.stream.add(VoiceEvent(voice.speechIds.single, 'started'));
      await tester.pump();
      expect(find.textContaining('正在朗读'), findsOneWidget);
      final releases = calls
          .where((c) => c.method == 'releaseCallOutput')
          .length;
      voice.stream.add(VoiceEvent(voice.speechIds.single, 'completed'));
      await tester.pumpAndSettle();
      expect(speech.active, isFalse);
      expect(
        calls.where((c) => c.method == 'releaseCallOutput').length,
        greaterThan(releases),
      );
      await tester.tap(find.byTooltip('挂断'));
      await tester.pumpAndSettle();
      expect(find.text('进入'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('route switch only updates selection on native success', (
    tester,
  ) async {
    await open(tester);
    routeOk = false;
    await tester.tap(find.byTooltip('免提'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('免提'), findsOneWidget);
    expect(find.textContaining('无法切换到听筒'), findsOneWidget);
    expect(calls.last.method, 'releaseCallOutput');
    routeOk = true;
    await tester.tap(find.byTooltip('免提'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('听筒'), findsOneWidget);
    expect(calls.where((c) => c.method == 'setCallOutput').last.arguments, {
      'speaker': false,
    });
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(calls.last.method, 'releaseCallOutput');
  });

  testWidgets('hangup cancels recognition and ignores late results', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.byTooltip('说话'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('挂断'));
    await tester.pumpAndSettle();
    expect(voice.cancels, 1);
    voice.recognition.single.complete('迟到的识别');
    await tester.pumpAndSettle();
    expect(sends, isEmpty);
    expect(voice.speechIds, isEmpty);
    expect(find.text('进入'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('hangup cancels model and never plays its late reply', (
    tester,
  ) async {
    await open(tester);
    await recognized(tester);
    await tester.tap(find.text('发送并朗读'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('挂断'));
    await tester.pumpAndSettle();
    expect(cancellations, 1);
    response.complete('迟到的回答');
    await tester.pumpAndSettle();
    expect(voice.speechText, isEmpty);
    expect(calls.where((c) => c.method == 'setCallOutput'), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('background releases audio and does not resume playback', (
    tester,
  ) async {
    await open(tester);
    await recognized(tester);
    await tester.tap(find.text('发送并朗读'));
    await tester.pumpAndSettle();
    response.complete('朗读内容');
    await tester.pumpAndSettle();
    final releases = calls.where((c) => c.method == 'releaseCallOutput').length;
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    expect(speech.active, isFalse);
    expect(
      calls.where((c) => c.method == 'releaseCallOutput').length,
      greaterThan(releases),
    );
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
    expect(voice.speechText, ['朗读内容']);
    await tester.tap(find.byTooltip('挂断'));
    await tester.pumpAndSettle();
  });

  testWidgets(
    'failed route shows answer but never falls back to wrong output',
    (tester) async {
      await open(tester, scale: 1.6);
      await recognized(tester);
      routeOk = false;
      await tester.tap(find.text('发送并朗读'));
      await tester.pumpAndSettle();
      response.complete('保留文字回答');
      await tester.pumpAndSettle();
      expect(find.text('保留文字回答'), findsOneWidget);
      expect(voice.speechText, isEmpty);
      await tester.scrollUntilVisible(
        find.textContaining('无法切换到免提'),
        100,
        scrollable: find.descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        ),
      );
      expect(find.textContaining('无法切换到免提'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('挂断'));
      await tester.pumpAndSettle();
    },
  );
}
