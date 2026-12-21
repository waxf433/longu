import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class VoiceCapabilities {
  const VoiceCapabilities({
    required this.recognitionAvailable,
    required this.ttsAvailable,
  });

  final bool recognitionAvailable;
  final bool ttsAvailable;
}

class VoiceFailure implements Exception {
  const VoiceFailure(this.message);
  final String message;
}

class VoiceEvent {
  const VoiceEvent(this.id, this.type);
  final String id;
  final String type;
}

abstract interface class VoiceController {
  Future<VoiceCapabilities> capabilities();
  Future<String?> recognize();
  Future<void> cancelRecognition();
  Stream<VoiceEvent> get events;
  Future<void> speak({
    required String id,
    required String text,
    double rate = 1,
  });
  Future<void> stop();
}

/// No microphone permission or background service is requested by this bridge.
class MethodChannelVoiceController implements VoiceController {
  MethodChannelVoiceController({bool? isWeb}) : _isWeb = isWeb ?? kIsWeb;

  final bool _isWeb;
  static const _channel = MethodChannel('com.longu.ll/voice');
  static const _eventChannel = MethodChannel('com.longu.ll/voice/events');
  Stream<VoiceEvent>? _eventStream;
  static const unavailable = '当前设备或平台暂不支持此语音功能';

  Future<T?> _invoke<T>(String method, [Object? arguments]) async {
    if (_isWeb) throw const VoiceFailure('网页版暂不支持语音，请在 Android 应用中使用');
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      throw const VoiceFailure(unavailable);
    } on PlatformException catch (error) {
      // Platform messages may contain engine diagnostics or recognizer data.
      if (error.code == 'tts_unavailable') {
        throw const VoiceFailure('没有可用的系统离线中文语音，请先在系统设置中安装；不会自动下载');
      }
      throw const VoiceFailure('语音服务未能完成，请检查系统语音服务及离线中文语音');
    }
  }

  @override
  Future<VoiceCapabilities> capabilities() async {
    if (_isWeb) {
      return const VoiceCapabilities(
        recognitionAvailable: false,
        ttsAvailable: false,
      );
    }
    try {
      final result = await _invoke<Map<Object?, Object?>>('getCapabilities');
      return VoiceCapabilities(
        recognitionAvailable: result?['recognitionAvailable'] == true,
        ttsAvailable: result?['ttsAvailable'] == true,
      );
    } on VoiceFailure {
      return const VoiceCapabilities(
        recognitionAvailable: false,
        ttsAvailable: false,
      );
    }
  }

  @override
  Future<String?> recognize() => _invoke<String>('recognize');

  @override
  Future<void> cancelRecognition() async {
    if (_isWeb) return;
    try {
      await _invoke<void>('cancelRecognition');
    } on VoiceFailure {
      // Cancellation also works when the platform implementation is absent.
    }
  }

  @override
  Stream<VoiceEvent> get events {
    if (_isWeb) return const Stream<VoiceEvent>.empty();
    return _eventStream ??= _safeEventStream();
  }

  Stream<VoiceEvent> _safeEventStream() {
    // Same EventChannel wire protocol, but subscription failures enter the
    // stream instead of EventChannel's global FlutterError handler. This keeps
    // desktop/web and old native installations safe on the first use.
    late final StreamController<VoiceEvent> stream;
    const codec = StandardMethodCodec();
    stream = StreamController<VoiceEvent>.broadcast(
      onListen: () async {
        _eventChannel.binaryMessenger.setMessageHandler(_eventChannel.name, (
          data,
        ) async {
          if (data == null) return null;
          try {
            final value = codec.decodeEnvelope(data);
            if (value is Map &&
                value['id'] is String &&
                value['type'] is String) {
              stream.add(
                VoiceEvent(value['id'] as String, value['type'] as String),
              );
            }
          } catch (_) {
            stream.addError(const VoiceFailure('语音事件服务不可用'));
          }
          return null;
        });
        try {
          await _eventChannel.invokeMethod<void>('listen');
        } catch (_) {
          if (stream.hasListener) {
            stream.addError(const VoiceFailure('语音事件服务不可用'));
          }
        }
      },
      onCancel: () async {
        _eventChannel.binaryMessenger.setMessageHandler(
          _eventChannel.name,
          null,
        );
        try {
          await _eventChannel.invokeMethod<void>('cancel');
        } catch (_) {
          // Missing implementations require no native cancellation.
        }
      },
    );
    return stream.stream;
  }

  @override
  Future<void> speak({
    required String id,
    required String text,
    double rate = 1,
  }) async {
    await _invoke<void>('speak', {'id': id, 'text': text, 'rate': rate});
  }

  @override
  Future<void> stop() async {
    if (_isWeb) return;
    try {
      await _invoke<void>('stop');
    } on VoiceFailure {
      // Safe during route disposal and on platforms without the channel.
    }
  }
}

/// Bounds are UTF-16 code units, matching Android TextToSpeech's input limit.
/// A whole reply is rejected above this limit; no content is silently omitted.
const maxSpeechLength = 60000;
const speechChunkLength = 3500;

List<String> splitSpeechText(String text) {
  if (text.length > maxSpeechLength) {
    throw const VoiceFailure('这条回复超过朗读上限（60000 个 UTF-16 字符单位），请分段后朗读');
  }
  final parts = <String>[];
  var start = 0;
  while (start < text.length) {
    var end = (start + speechChunkLength).clamp(0, text.length);
    if (end < text.length) {
      final last = text.codeUnitAt(end - 1);
      if (last >= 0xd800 && last <= 0xdbff) end--;
      // Prefer a sentence boundary, without creating tiny fragments.
      for (var i = end - 1; i >= start + speechChunkLength ~/ 2; i--) {
        if ('。！？.!?\n'.contains(text[i])) {
          end = i + 1;
          break;
        }
      }
    }
    parts.add(text.substring(start, end));
    start = end;
  }
  return parts;
}

enum SpeechPhase { idle, preparing, speaking }

/// Only native events establish speaking/completion. Method acceptance alone
/// leaves the UI preparing. Each chunk gets a fresh ID to reject stale events.
class SpeechPlayback extends ChangeNotifier {
  SpeechPlayback(
    this.controller, {
    this.initializationTimeout = const Duration(seconds: 15),
  });

  final VoiceController controller;
  final Duration initializationTimeout;
  SpeechPhase phase = SpeechPhase.idle;
  Object? owner;
  String? error;
  bool get active => phase != SpeechPhase.idle;
  bool _disposed = false;
  bool _used = false;
  int _epoch = 0;
  int _serial = 0;
  String? _id;
  StreamSubscription<VoiceEvent>? _subscription;
  Timer? _timer;
  Completer<void>? _finished;
  String? _segmentError;
  Duration _segmentTimeout = const Duration(seconds: 120);
  bool _started = false;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _finish([String? failure]) {
    _segmentError = failure;
    _timer?.cancel();
    final finished = _finished;
    if (finished != null && !finished.isCompleted) finished.complete();
  }

  Future<void> _nativeStop() async {
    try {
      await controller.stop().timeout(const Duration(seconds: 2));
    } catch (_) {
      // UI teardown must not surface platform exceptions.
    }
  }

  Future<void> stop() async {
    ++_epoch;
    _id = null;
    _finish();
    owner = null;
    phase = SpeechPhase.idle;
    _notify();
    if (_used) await _nativeStop();
  }

  Future<void> play(Object message, String text) async {
    if (_disposed || text.trim().isEmpty) return;
    final wasUsed = _used;
    final epoch = ++_epoch;
    _id = null;
    _finish();
    error = null;
    owner = message;
    phase = SpeechPhase.preparing;
    _used = true;
    _notify();
    try {
      final parts = splitSpeechText(text);
      if (wasUsed) await _nativeStop();
      if (_disposed || epoch != _epoch) return;
      _subscription ??= controller.events.listen(
        (event) {
          if (_disposed || event.id != _id || _finished?.isCompleted == true) {
            return;
          }
          switch (event.type) {
            case 'started':
              if (!_started) {
                _started = true;
                _timer?.cancel();
                _timer = Timer(_segmentTimeout, () => _finish('朗读等待超时，请重试'));
              }
              phase = SpeechPhase.speaking;
              _notify();
            case 'completed':
              _finish();
            case 'stopped':
              _finish('朗读已停止');
            case 'error':
              _finish('朗读失败，请检查系统离线中文语音');
          }
        },
        onError: (Object _) {
          _finish('语音事件服务不可用，请在 Android 应用中检查系统语音');
        },
      );
      for (final part in parts) {
        if (_disposed || epoch != _epoch) return;
        final id = 'voice-${identityHashCode(this)}-${++_serial}';
        _id = id;
        _segmentError = null;
        _finished = Completer<void>();
        _started = false;
        phase = SpeechPhase.preparing;
        _notify();
        // Both missing started and missing completion are bounded. Repeated
        // started events cannot extend this timer indefinitely.
        // Standard Chinese TTS can need many minutes for a 3500-unit chunk.
        // Allow a conservative two UTF-16 units per second, plus setup slack.
        final seconds = (part.length ~/ 2 + 30).clamp(30, 2000);
        _segmentTimeout = Duration(seconds: seconds);
        _timer = Timer(initializationTimeout, () => _finish('朗读启动超时，请重试'));
        await controller
            .speak(id: id, text: part)
            .timeout(initializationTimeout);
        if (_disposed || epoch != _epoch) return;
        await _finished!.future;
        if (_disposed || epoch != _epoch) return;
        if (_segmentError != null) throw VoiceFailure(_segmentError!);
        _id = null;
      }
      owner = null;
      phase = SpeechPhase.idle;
      _notify();
    } catch (failure) {
      if (_disposed || epoch != _epoch) return;
      _id = null;
      _timer?.cancel();
      await _nativeStop();
      if (_disposed || epoch != _epoch) return;
      error = failure is VoiceFailure
          ? failure.message
          : '朗读未能完成，请检查系统离线中文语音后重试';
      owner = null;
      phase = SpeechPhase.idle;
      _notify();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    ++_epoch;
    _id = null;
    _finish();
    _subscription?.cancel();
    if (_used) unawaited(_nativeStop());
    super.dispose();
  }
}
