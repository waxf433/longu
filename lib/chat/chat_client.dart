import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/model_request_payload.dart';
import 'call_options.dart';

@immutable
class ChatImage {
  const ChatImage({required this.mimeType, required this.base64Data});

  final String mimeType;
  final String base64Data;
}

class ChatRequestException implements Exception {
  const ChatRequestException(this.message);

  final String message;

  @override
  String toString() => message;
}

class ChatRequestCancelled extends ChatRequestException {
  const ChatRequestCancelled() : super('请求已取消');
}

/// Cancellation is idempotent and may be observed by multiple consumers.
class ChatCancellation {
  final Completer<void> _cancelled = Completer<void>();
  final Set<void Function()> _listeners = {};

  bool get isCancelled => _cancelled.isCompleted;
  Future<void> get whenCancelled => _cancelled.future;

  void cancel() {
    if (isCancelled) return;
    _cancelled.complete();
    for (final listener in _listeners.toList()) {
      listener();
    }
    _listeners.clear();
  }
}

abstract interface class ChatClient {
  Future<String> complete(Uri uri, String apiKey, Map<String, Object> body);
}

abstract interface class StreamingChatClient implements ChatClient {
  /// Each event is new text, rather than an accumulated response.
  Stream<String> stream(
    Uri uri,
    String apiKey,
    Map<String, Object> body, {
    required ChatCancellation cancellation,
  });
}

/// Token counts reported by the provider for a single HTTP request. Null means
/// unreported; in particular a missing total is not reconstructed from parts.
@immutable
class ChatUsage {
  const ChatUsage({
    this.inputTokens,
    this.outputTokens,
    this.totalTokens,
    this.cachedInputTokens,
  });

  final int? inputTokens;
  final int? outputTokens;
  final int? totalTokens;
  final int? cachedInputTokens;

  bool get hasCounts =>
      inputTokens != null ||
      outputTokens != null ||
      totalTokens != null ||
      cachedInputTokens != null;
}

class DefaultChatClient implements StreamingChatClient {
  const DefaultChatClient({this.clientFactory, this.onThinking, this.onUsage});

  final http.Client Function()? clientFactory;
  final ValueChanged<String>? onThinking;

  /// At most once per attempt, after a valid terminal response frame. No
  /// estimate is emitted for interruption or when usage fields are absent.
  final ValueChanged<ChatUsage>? onUsage;

  static const _limit = 1024 * 1024;
  static const _wait = Duration(seconds: 45);
  static const _total = Duration(minutes: 5);
  static const _usageTrailerWait = Duration(milliseconds: 750);

  @override
  Future<String> complete(
    Uri uri,
    String apiKey,
    Map<String, Object> body,
  ) async {
    final text = StringBuffer();
    await for (final delta in stream(
      uri,
      apiKey,
      body,
      cancellation: ChatCancellation(),
    )) {
      text.write(delta);
    }
    return text.toString().trim();
  }

  @override
  Stream<String> stream(
    Uri uri,
    String apiKey,
    Map<String, Object> body, {
    required ChatCancellation cancellation,
  }) {
    late final StreamController<String> output;
    http.Client? client;
    StreamIterator<List<int>>? input;
    ChatRequestException? interrupted;
    void Function(ChatRequestException)? abortPending;
    var consumerCancelled = false;
    var clientClosed = false;

    void closeClient() {
      if (clientClosed || client == null) return;
      clientClosed = true;
      client!.close();
    }

    void interrupt(ChatRequestException error) {
      interrupted ??= error;
      abortPending?.call(error);
      closeClient();
    }

    void cancel() => interrupt(const ChatRequestCancelled());

    Future<T> race<T>(Future<T> operation, {Duration wait = _wait}) {
      final result = Completer<T>();
      final timer = Timer(wait, () {
        if (!result.isCompleted) result.completeError(TimeoutException(''));
      });
      void abort(ChatRequestException error) {
        if (!result.isCompleted) result.completeError(error);
      }

      abortPending = abort;
      final error = interrupted;
      if (error != null) abort(error);
      operation.then(
        (value) {
          if (!result.isCompleted) result.complete(value);
        },
        onError: (Object error, StackTrace stack) {
          if (!result.isCompleted) result.completeError(error, stack);
        },
      );
      return result.future.whenComplete(() {
        timer.cancel();
        if (identical(abortPending, abort)) abortPending = null;
      });
    }

    Future<void> pump() async {
      Timer? deadline;
      try {
        if (cancellation.isCancelled || consumerCancelled) {
          throw const ChatRequestCancelled();
        }
        cancellation._listeners.add(cancel);
        deadline = Timer(_total, () {
          interrupt(const ChatRequestException('模型响应超过总时限，请稍后重试'));
        });
        final protocol = body['protocol'] as String? ?? 'openai';
        final request = _request(uri, apiKey, body, protocol);
        client = (clientFactory ?? http.Client.new)();
        final response = await race(client!.send(request));
        if (response.statusCode == 401 || response.statusCode == 403) {
          throw const ChatRequestException('模型服务拒绝了 API Key，请检查密钥和权限');
        }
        if (response.statusCode < 200 || response.statusCode >= 300) {
          final hint = switch (response.statusCode) {
            400 || 422 => '，请核对协议、模型名称、输入长度及图片支持',
            404 || 405 => '，请核对接口地址、协议及模型名称',
            413 => '，请缩短对话或减少图片',
            429 => '，请求过多或额度不足，请检查配额',
            _ => '',
          };
          throw ChatRequestException('模型服务返回 HTTP ${response.statusCode}$hint');
        }
        input = StreamIterator(response.stream);
        final parser = _ResponseParser(
          protocol,
          onThinking,
          collectUsage: onUsage != null,
        );
        var outputBytes = 0;
        var hasText = false;
        void publish(Iterable<String> deltas) {
          for (final delta in deltas) {
            if (interrupted != null) throw interrupted!;
            outputBytes += utf8.encode(delta).length;
            if (outputBytes > _limit) {
              throw const ChatRequestException('模型返回的文字超过大小限制');
            }
            if (delta.trim().isNotEmpty) hasText = true;
            if (delta.isNotEmpty && !consumerCancelled) output.add(delta);
          }
        }

        while (!parser.finished && await race(input!.moveNext())) {
          if (interrupted != null) throw interrupted!;
          publish(parser.add(input!.current));
        }
        if (interrupted != null) throw interrupted!;
        if (!parser.finished) publish(parser.end());
        if (!parser.finished) {
          if (parser.terminalError != null) throw parser.terminalError!;
          throw const ChatRequestException('模型响应意外中断，已保留收到的内容');
        }
        // Some SSE servers append a separate usage frame after finishing the
        // text. Never wait for the normal body timeout or accept additional
        // text from this trailer.
        deadline.cancel();
        if (parser.expectsUsageTrailer) {
          final clock = Stopwatch()..start();
          while (parser.expectsUsageTrailer) {
            final wait = _usageTrailerWait - clock.elapsed;
            if (wait <= Duration.zero) break;
            try {
              if (!await race(input!.moveNext(), wait: wait)) break;
              if (interrupted != null) throw interrupted!;
              parser.addUsageTrailer(input!.current);
            } catch (_) {
              if (interrupted != null) throw interrupted!;
              // A malformed/missing optional trailer cannot invalidate text
              // already completed by the provider's finish marker.
              break;
            }
          }
        }
        if (interrupted != null) throw interrupted!;
        final usage = parser.usage;
        if (usage.hasCounts) onUsage?.call(usage);
        if (parser.terminalError != null) throw parser.terminalError!;
        if (!hasText) {
          throw const ChatRequestException('模型服务没有返回文字内容');
        }
      } catch (error, stack) {
        if (!consumerCancelled) {
          final safeError = switch (error) {
            ChatRequestException() => error,
            TimeoutException() => const ChatRequestException('模型响应超时，请稍后重试'),
            FormatException() => const ChatRequestException('模型服务返回了无法识别的响应'),
            _ => const ChatRequestException('无法连接模型服务，请检查网络和服务配置'),
          };
          output.addError(safeError, stack);
        }
      } finally {
        deadline?.cancel();
        cancellation._listeners.remove(cancel);
        closeClient();
        // Do not await source cancellation: custom transports may wait for the
        // reader, and StreamController.onCancel must never await this pump.
        final source = input;
        if (source != null) {
          unawaited(source.cancel().catchError((Object _) {}));
        }
        unawaited(output.close());
      }
    }

    output = StreamController<String>(
      sync: true,
      onListen: () => scheduleMicrotask(() => unawaited(pump())),
      onCancel: () {
        consumerCancelled = true;
        cancel();
      },
    );
    return output.stream;
  }

  http.Request _request(
    Uri uri,
    String apiKey,
    Map<String, Object> body,
    String protocol,
  ) {
    final model = body['model'] as String;
    final system = body['system'] as String? ?? '';
    final turns = (body['messages'] as List).map((turn) {
      final message = turn as Map;
      return ModelRequestMessage(
        role: message['role'] as String,
        text: message['content'] as String,
        images: (message['images'] as List? ?? const <ChatImage>[])
            .cast<ChatImage>()
            .map(
              (image) => ModelImage(
                mimeType: image.mimeType,
                base64Data: image.base64Data,
              ),
            )
            .toList(),
      );
    }).toList();
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': protocol == 'ollama'
          ? 'application/x-ndjson'
          : 'text/event-stream',
    };
    late final Map<String, Object?> payload;
    switch (protocol) {
      case 'anthropic':
        headers['x-api-key'] = apiKey;
        headers['anthropic-version'] = '2023-06-01';
        payload = buildAnthropicRequest(
          model: model,
          messages: turns,
          system: system,
        );
      case 'gemini':
        headers['x-goog-api-key'] = apiKey;
        uri = uri.replace(
          path: uri.path.replaceFirst(
            RegExp(r':generateContent$'),
            ':streamGenerateContent',
          ),
          queryParameters: {
            ...uri.queryParametersAll,
            'alt': ['sse'],
          },
        );
        payload = buildGeminiRequest(messages: turns, system: system);
      case 'ollama':
        if (apiKey.isNotEmpty) headers['Authorization'] = 'Bearer $apiKey';
        payload = buildOllamaRequest(
          model: model,
          messages: [
            ModelRequestMessage(role: 'system', text: system),
            ...turns,
          ],
          stream: true,
        );
      case 'responses':
        headers['Authorization'] = 'Bearer $apiKey';
        payload = {
          'model': model,
          'input': [
            for (final message in turns)
              {
                'role': message.role,
                'content': message.images.isEmpty
                    ? message.text
                    : [
                        if (message.text.isNotEmpty)
                          {'type': 'input_text', 'text': message.text},
                        for (final image in message.images)
                          {
                            'type': 'input_image',
                            'image_url':
                                'data:${image.mimeType};base64,${image.base64Data}',
                          },
                      ],
              },
          ],
          if (system.isNotEmpty) 'instructions': system,
          'stream': true,
        };
      default:
        headers['Authorization'] = 'Bearer $apiKey';
        payload = buildOpenAiCompatibleRequest(
          model: model,
          messages: turns,
          system: system,
        );
    }
    final mode = body['thinkingMode'];
    if (mode is ThinkingMode) {
      ThinkingApi.forModel(protocol, model).apply(payload, mode);
    }
    if (protocol != 'gemini') payload['stream'] = true;
    return http.Request('POST', uri)
      ..followRedirects = false
      ..headers.addAll(headers)
      ..body = jsonEncode(payload);
  }
}

/// Byte-oriented framing keeps split UTF-8 code points intact and bounds memory
/// before decoding. SSE uses blank lines; Ollama uses individual JSON lines.
class _ResponseParser {
  _ResponseParser(this.protocol, this.onThinking, {required this.collectUsage});

  final String protocol;
  final ValueChanged<String>? onThinking;
  final bool collectUsage;
  ChatUsage usage = const ChatUsage();
  bool expectsUsageTrailer = false;
  int _trailerBytes = 0;

  // Use only plain nonnegative integers representable across native and Web
  // builds. Do not coerce strings or retain arbitrary provider metadata.
  int? _count(Object? value) =>
      value is int && value >= 0 && value <= 9007199254740991 ? value : null;

  void _usage(
    Object? raw, {
    required String input,
    required String output,
    String? total,
    Object? cached,
  }) {
    if (!collectUsage || raw is! Map) return;
    // Streaming metadata (notably Anthropic) may be cumulative, and may
    // arrive with only a subset of fields. Replace, never add, per request.
    usage = ChatUsage(
      inputTokens: _count(raw[input]) ?? usage.inputTokens,
      outputTokens: _count(raw[output]) ?? usage.outputTokens,
      totalTokens:
          (total == null ? null : _count(raw[total])) ?? usage.totalTokens,
      cachedInputTokens: _count(cached) ?? usage.cachedInputTokens,
    );
  }

  void _openAiUsage(Object? raw) {
    final details = raw is Map ? raw['prompt_tokens_details'] : null;
    _usage(
      raw,
      input: 'prompt_tokens',
      output: 'completion_tokens',
      total: 'total_tokens',
      cached:
          _count(details is Map ? details['cached_tokens'] : null) ??
          (raw is Map ? raw['prompt_cache_hit_tokens'] : null),
    );
  }

  void _geminiUsage(Object? raw) {
    _usage(
      raw,
      input: 'promptTokenCount',
      output: 'candidatesTokenCount',
      total: 'totalTokenCount',
      cached: raw is Map ? raw['cachedContentTokenCount'] : null,
    );
  }

  void _responsesUsage(Object? response) {
    final raw = response is Map ? response['usage'] : null;
    final details = raw is Map ? raw['input_tokens_details'] : null;
    _usage(
      raw,
      input: 'input_tokens',
      output: 'output_tokens',
      total: 'total_tokens',
      cached: details is Map ? details['cached_tokens'] : null,
    );
  }

  void addUsageTrailer(List<int> bytes) {
    // Iterating is required to run the parser's synchronous generator. The
    // trailer decoder never yields text and cannot clear the finish flag.
    add(bytes).forEach((_) {});
  }

  void _thought(Object? text) {
    if (text is String && text.isNotEmpty) onThinking?.call(text);
  }

  List<String> _textParts(Object? value) {
    if (value is String) return [value];
    if (value is! List) return const [];
    return value
        .whereType<Map>()
        .where((part) => part['type'] == null || part['type'] == 'text')
        .map((part) => part['text'])
        .whereType<String>()
        .toList(growable: false);
  }

  final List<int> _line = [];
  final List<String> _data = [];
  String _event = '';
  int _eventBytes = 0;
  bool _skipLf = false;
  bool _firstLine = true;
  bool? _plainJson;
  final _document = StringBuffer();
  bool finished = false;
  ChatRequestException? terminalError;

  void _finish(Object? reason, {required Set<String> successful}) {
    if (reason is! String || reason.isEmpty) return;
    finished = true;
    if (successful.contains(reason)) return;
    terminalError =
        reason == 'length' || reason == 'MAX_TOKENS' || reason == 'max_tokens'
        ? const ChatRequestException('模型输出达到长度上限，已保留收到的内容')
        : const ChatRequestException('模型服务提前结束了回复，已保留收到的内容');
  }

  Iterable<String> add(List<int> bytes) sync* {
    for (final byte in bytes) {
      if (finished &&
          (!expectsUsageTrailer ||
              ++_trailerBytes > DefaultChatClient._limit)) {
        expectsUsageTrailer = false;
        break;
      }
      if (_skipLf) {
        _skipLf = false;
        if (byte == 10) continue;
      }
      if (byte == 10 || byte == 13) {
        if (finished) {
          try {
            _acceptLine();
          } on FormatException {
            expectsUsageTrailer = false;
          } on ChatRequestException {
            expectsUsageTrailer = false;
          }
        } else {
          yield* _acceptLine();
        }
        _skipLf = byte == 13;
      } else {
        _line.add(byte);
        if (_line.length > DefaultChatClient._limit) {
          throw const ChatRequestException('模型响应行超过大小限制');
        }
      }
    }
  }

  List<String> end() {
    final deltas = <String>[];
    if (_line.isNotEmpty) deltas.addAll(_acceptLine());
    if (_plainJson == true) {
      deltas.addAll(_decode(_document.toString(), document: true));
    }
    // An SSE frame without its blank-line delimiter is incomplete.
    return deltas;
  }

  List<String> _acceptLine() {
    final size = _line.length;
    var line = utf8.decode(_line);
    _line.clear();
    if (_firstLine) {
      _firstLine = false;
      if (line.startsWith('\uFEFF')) line = line.substring(1);
    }
    if (protocol == 'ollama') {
      if (line.trim().isEmpty) return [];
      return _decode(line);
    }
    // Not all compatible gateways honor stream:true or set Content-Type.
    // Decide once from the first non-blank line. Never retry a billable POST.
    if (_plainJson == null && line.trim().isNotEmpty) {
      _plainJson = line.trimLeft().startsWith('{');
    }
    if (_plainJson == true) {
      _eventBytes += size + 1;
      if (_eventBytes > DefaultChatClient._limit) {
        throw const ChatRequestException('模型响应超过大小限制');
      }
      _document.writeln(line);
      return [];
    }
    if (line.isEmpty) {
      final data = _data.join('\n');
      final event = _event;
      _data.clear();
      _event = '';
      _eventBytes = 0;
      if (event == 'error') {
        throw const ChatRequestException('模型服务返回错误，已保留收到的内容');
      }
      if (data.isEmpty) return [];
      return _decode(data, event: event);
    }
    _eventBytes += size + 1;
    if (_eventBytes > DefaultChatClient._limit) {
      throw const ChatRequestException('模型响应事件超过大小限制');
    }
    if (line.startsWith(':')) return [];
    final colon = line.indexOf(':');
    final field = colon < 0 ? line : line.substring(0, colon);
    var value = colon < 0 ? '' : line.substring(colon + 1);
    if (value.startsWith(' ')) value = value.substring(1);
    if (field == 'data') _data.add(value);
    if (field == 'event') _event = value;
    return [];
  }

  List<String> _decode(
    String data, {
    String event = '',
    bool document = false,
  }) {
    if (finished && expectsUsageTrailer) {
      if (data == '[DONE]') {
        expectsUsageTrailer = false;
        return [];
      }
      final trailer = jsonDecode(data);
      if (trailer is! Map || trailer.containsKey('error')) {
        expectsUsageTrailer = false;
        return [];
      }
      if (protocol == 'gemini') {
        final candidates = trailer['candidates'];
        if (candidates == null || (candidates is List && candidates.isEmpty)) {
          _geminiUsage(trailer['usageMetadata']);
        }
      } else {
        final choices = trailer['choices'];
        if (choices == null || (choices is List && choices.isEmpty)) {
          _openAiUsage(trailer['usage']);
        }
      }
      if (usage.totalTokens != null) expectsUsageTrailer = false;
      return [];
    }
    if (data == '[DONE]' && protocol != 'ollama') {
      if (protocol != 'anthropic' && protocol != 'gemini') {
        finished = true;
        return [];
      }
    }
    final decoded = jsonDecode(data);
    if (decoded is! Map) throw const FormatException();
    if ((decoded.containsKey('error') &&
            (protocol != 'responses' || decoded['error'] != null)) ||
        decoded['type'] == 'error') {
      throw const ChatRequestException('模型服务返回错误，已保留收到的内容');
    }
    switch (protocol) {
      case 'anthropic':
        final type = decoded['type'] ?? event;
        final message = decoded['message'];
        final raw = type == 'message_start' && message is Map
            ? message['usage']
            : decoded['usage'];
        if (document || type == 'message_start' || type == 'message_delta') {
          _usage(
            raw,
            input: 'input_tokens',
            output: 'output_tokens',
            cached: raw is Map ? raw['cache_read_input_tokens'] : null,
          );
        }
        if (document && decoded['content'] is List) {
          for (final block in (decoded['content'] as List).whereType<Map>()) {
            if (block['type'] == 'thinking') _thought(block['thinking']);
          }
          finished = true;
          _finish(
            decoded['stop_reason'],
            successful: const {'end_turn', 'stop_sequence'},
          );
          return (decoded['content'] as List)
              .whereType<Map>()
              .where((block) => block['type'] == 'text')
              .map((block) => block['text'])
              .whereType<String>()
              .toList();
        }
        if (decoded['type'] == 'message_stop' || event == 'message_stop') {
          finished = true;
          return [];
        }
        final delta = decoded['delta'];
        if (delta is Map && delta['type'] == 'thinking_delta') {
          _thought(delta['thinking']);
        }
        if ((decoded['type'] == 'message_delta' || event == 'message_delta') &&
            delta is Map) {
          _finish(
            delta['stop_reason'],
            successful: const {'end_turn', 'stop_sequence'},
          );
          // Anthropic completes only after message_stop, even when its
          // preceding message_delta announces the stop reason.
          finished = false;
          return [];
        }
        if ((decoded['type'] == 'content_block_delta' ||
                event == 'content_block_delta') &&
            delta is Map &&
            delta['type'] == 'text_delta') {
          final text = delta['text'];
          return text is String ? [text] : [];
        }
        return [];
      case 'gemini':
        final feedback = decoded['promptFeedback'];
        if (feedback is Map && feedback['blockReason'] != null) {
          throw const ChatRequestException('模型服务拒绝了本次请求');
        }
        _geminiUsage(decoded['usageMetadata']);
        final candidates = decoded['candidates'];
        if (candidates is! List || candidates.isEmpty) return [];
        final candidate = candidates.first;
        if (candidate is! Map) throw const FormatException();
        if (document) finished = true;
        _finish(candidate['finishReason'], successful: const {'STOP'});
        _expectUsageTrailer(document: document);
        final content = candidate['content'];
        final parts = content is Map ? content['parts'] : null;
        if (parts is! List) return [];
        for (final part in parts.whereType<Map>()) {
          if (part['thought'] == true) _thought(part['text']);
        }
        return parts
            .whereType<Map>()
            .where((part) => part['thought'] != true)
            .map((part) => part['text'])
            .whereType<String>()
            .toList();
      case 'ollama':
        if (decoded['done'] == true) {
          finished = true;
          _usage(decoded, input: 'prompt_eval_count', output: 'eval_count');
        }
        final message = decoded['message'];
        if (message is Map) _thought(message['thinking']);
        final text = message is Map ? message['content'] : null;
        return text is String ? [text] : [];
      case 'responses':
        final type = decoded['type'] ?? event;
        if (document) {
          finished = true;
          _responsesUsage(decoded);
          if (decoded['status'] is String && decoded['status'] != 'completed') {
            terminalError = const ChatRequestException(
              '模型回复未完整完成，请检查输出长度和模型状态',
            );
            return [];
          }
          if (decoded['error'] != null) {
            throw const ChatRequestException('模型服务未能完成本次回复');
          }
          final direct = decoded['output_text'];
          if (direct is String) return [direct];
          final output = decoded['output'];
          if (output is List) {
            final texts = <String>[];
            for (final item in output.whereType<Map>()) {
              final content = item['content'];
              if (content is List) {
                for (final part in content.whereType<Map>()) {
                  final text = part['text'];
                  if (text is String) texts.add(text);
                  final refusal = part['refusal'];
                  if (refusal is String) texts.add(refusal);
                }
              }
            }
            return texts;
          }
          return [];
        }
        if (type == 'response.completed' || type == 'response.done') {
          finished = true;
          _responsesUsage(decoded['response']);
          return [];
        }
        if (type == 'response.incomplete' || type == 'response.failed') {
          finished = true;
          _responsesUsage(decoded['response']);
          terminalError = const ChatRequestException('模型回复未完整完成，请检查输出长度和模型状态');
          return [];
        }
        if (type == 'response.output_text.delta' ||
            type == 'response.refusal.delta') {
          final delta = decoded['delta'];
          return delta is String ? [delta] : [];
        }
        return [];
      default:
        _openAiUsage(decoded['usage']);
        final choices = decoded['choices'];
        if (choices is! List || choices.isEmpty) return [];
        final choice = choices.first;
        if (choice is! Map) throw const FormatException();
        _finish(
          choice['finish_reason'],
          successful: const {'stop', 'tool_calls', 'function_call'},
        );
        _expectUsageTrailer(document: document);
        final message = choice['message'];
        final update = choice['delta'] ?? message;
        if (update is Map) {
          _thought(update['reasoning_content'] ?? update['reasoning']);
        }
        if (message is Map && choice['delta'] == null) {
          if (document) finished = true;
          final content = message['content'];
          return _textParts(content);
        }
        final delta = choice['delta'];
        final text = delta is Map ? delta['content'] : null;
        return _textParts(text);
    }
  }

  void _expectUsageTrailer({required bool document}) {
    expectsUsageTrailer =
        collectUsage &&
        finished &&
        !document &&
        terminalError == null &&
        usage.totalTokens == null;
  }
}
