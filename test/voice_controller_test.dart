import 'dart:async';

import 'package:dragonbone/voice/voice_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Voice implements VoiceController {
  final stream = StreamController<VoiceEvent>.broadcast(sync: true);
  final spoken = <({String id, String text, double rate})>[];
  int stops = 0;
  bool fail = false;
  bool completeBeforeAcceptance = false;
  Completer<void>? acceptance;

  @override
  Future<VoiceCapabilities> capabilities() async =>
      const VoiceCapabilities(recognitionAvailable: true, ttsAvailable: false);
  @override
  Future<String?> recognize() async => null;
  @override
  Future<void> cancelRecognition() async {}
  @override
  Stream<VoiceEvent> get events => stream.stream;
  @override
  Future<void> speak({
    required String id,
    required String text,
    double rate = 1,
  }) async {
    spoken.add((id: id, text: text, rate: rate));
    if (fail) {
      throw PlatformException(code: 'private', message: 'secret diagnostic');
    }
    if (completeBeforeAcceptance) stream.add(VoiceEvent(id, 'completed'));
    await acceptance?.future;
  }

  @override
  Future<void> stop() async {
    stops++;
  }
}

Future<void> _flush() => Future<void>.delayed(Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'chunks preserve sentence boundaries, surrogate pairs, and all text',
    () {
      final text = '${'甲' * 2000}。${'乙' * 1497}😀${'丙' * 4000}';
      final parts = splitSpeechText(text);
      expect(parts.first, '${'甲' * 2000}。');
      expect(parts.join(), text);
      expect(parts.every((part) => part.length <= speechChunkLength), isTrue);
      final surrogateEdge = '${'甲' * 3499}😀尾';
      final edgeParts = splitSpeechText(surrogateEdge);
      expect(edgeParts.first.length, 3499);
      expect(edgeParts.last, '😀尾');
      expect(
        () => splitSpeechText('甲' * (maxSpeechLength + 1)),
        throwsA(isA<VoiceFailure>()),
      );
    },
  );

  test(
    'acceptance stays preparing; actual events advance chunks and finish',
    () async {
      final voice = _Voice();
      final playback = SpeechPlayback(voice);
      final text = '甲' * 3501;
      final result = playback.play('message', text);
      await _flush();
      expect(voice.spoken, hasLength(1));
      expect(voice.spoken.single.rate, 1);
      expect(playback.phase, SpeechPhase.preparing);
      voice.stream.add(VoiceEvent(voice.spoken.first.id, 'started'));
      expect(playback.phase, SpeechPhase.speaking);
      voice.stream.add(VoiceEvent(voice.spoken.first.id, 'completed'));
      await _flush();
      expect(voice.spoken, hasLength(2));
      expect(playback.phase, SpeechPhase.preparing);
      // A completed first chunk cannot complete the second one.
      voice.stream.add(VoiceEvent(voice.spoken.first.id, 'completed'));
      await _flush();
      expect(playback.active, isTrue);
      voice.stream.add(VoiceEvent(voice.spoken.last.id, 'completed'));
      await result;
      expect(playback.phase, SpeechPhase.idle);
      expect(voice.spoken.map((item) => item.text).join(), text);
      playback.dispose();
      await voice.stream.close();
    },
  );

  test(
    'synchronous completed before invoke accepted still advances once',
    () async {
      final voice = _Voice()..completeBeforeAcceptance = true;
      final playback = SpeechPlayback(voice);
      await playback.play('message', '甲' * 3501);
      expect(voice.spoken, hasLength(2));
      expect(playback.active, isFalse);
      playback.dispose();
      await voice.stream.close();
    },
  );

  test('stop and switching reject all old IDs', () async {
    final voice = _Voice();
    final playback = SpeechPlayback(voice);
    final first = playback.play('first', '旧消息');
    await _flush();
    final old = voice.spoken.single.id;
    final second = playback.play('second', '新消息');
    await _flush();
    voice.stream.add(VoiceEvent(old, 'started'));
    voice.stream.add(VoiceEvent(old, 'error'));
    expect(playback.owner, 'second');
    expect(playback.phase, SpeechPhase.preparing);
    await playback.stop();
    voice.stream.add(VoiceEvent(voice.spoken.last.id, 'started'));
    await Future.wait([first, second]);
    expect(playback.phase, SpeechPhase.idle);
    expect(voice.stops, greaterThanOrEqualTo(2));
    playback.dispose();
    await voice.stream.close();
  });

  test(
    'first error stops the whole queue and never exposes platform details',
    () async {
      final voice = _Voice()..fail = true;
      final playback = SpeechPlayback(voice);
      await playback.play('message', '甲' * 3501);
      expect(voice.spoken, hasLength(1));
      expect(voice.stops, 1);
      expect(playback.error, isNot(contains('secret')));
      expect(playback.phase, SpeechPhase.idle);
      playback.dispose();
      await voice.stream.close();
    },
  );

  testWidgets(
    'missing started or completed times out and stops native speech',
    (tester) async {
      final voice = _Voice();
      final playback = SpeechPlayback(
        voice,
        initializationTimeout: const Duration(seconds: 1),
      );
      final first = playback.play('message', '超时');
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await first;
      expect(playback.error, contains('超时'));
      final second = playback.play('second', '超时');
      await tester.pump();
      voice.stream.add(VoiceEvent(voice.spoken.last.id, 'started'));
      await tester.pump(const Duration(seconds: 32));
      await second;
      expect(playback.error, contains('超时'));
      expect(playback.active, isFalse);
      playback.dispose();
      await voice.stream.close();
    },
  );

  testWidgets(
    'a normal long Chinese segment remains active beyond 120 seconds',
    (tester) async {
      final voice = _Voice();
      final playback = SpeechPlayback(voice);
      final result = playback.play('long', '中' * 3500);
      await tester.pump();
      voice.stream.add(VoiceEvent(voice.spoken.single.id, 'started'));
      await tester.pump(const Duration(seconds: 121));
      expect(playback.phase, SpeechPhase.speaking);
      expect(voice.stops, 0);
      voice.stream.add(VoiceEvent(voice.spoken.single.id, 'completed'));
      await result;
      playback.dispose();
      await voice.stream.close();
    },
  );

  test('web and missing method channels give safe fallbacks', () async {
    final web = MethodChannelVoiceController(isWeb: true);
    expect((await web.capabilities()).recognitionAvailable, isFalse);
    await expectLater(web.recognize(), throwsA(isA<VoiceFailure>()));
    await web.cancelRecognition();
    await web.stop();
    final native = MethodChannelVoiceController(isWeb: false);
    expect((await native.capabilities()).ttsAvailable, isFalse);
    await expectLater(native.recognize(), throwsA(isA<VoiceFailure>()));
    // In particular, EventChannel's missing listen must not report an
    // unhandled global FlutterError on old native builds.
    final playback = SpeechPlayback(native);
    await playback.play('message', '你好');
    expect(playback.active, isFalse);
    expect(playback.error, isNotNull);
    playback.dispose();
    await _flush();
  });

  test(
    'native method payload follows voice contract and sanitizes errors',
    () async {
      const channel = MethodChannel('com.longu.ll/voice');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (call.method == 'getCapabilities') {
              return {'recognitionAvailable': true, 'ttsAvailable': true};
            }
            if (call.method == 'recognize') return '识别结果';
            if (call.method == 'speak') {
              throw PlatformException(
                code: 'tts_unavailable',
                message: 'secret',
              );
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final voice = MethodChannelVoiceController(isWeb: false);
      expect((await voice.capabilities()).ttsAvailable, isTrue);
      expect(await voice.recognize(), '识别结果');
      await expectLater(
        voice.speak(id: 'id-1', text: '你好'),
        throwsA(
          isA<VoiceFailure>().having(
            (failure) => failure.message,
            'message',
            contains('离线中文'),
          ),
        ),
      );
      expect(calls.last.arguments, {'id': 'id-1', 'text': '你好', 'rate': 1.0});
      await voice.stop();
      await voice.cancelRecognition();
      expect(calls.map((call) => call.method), [
        'getCapabilities',
        'recognize',
        'speak',
        'stop',
        'cancelRecognition',
      ]);
    },
  );
}
