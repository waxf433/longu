import 'dart:async';
import 'dart:convert';

import 'package:dragonbone/chat/chat_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

class _Client extends http.BaseClient {
  _Client(this.respond);

  final Future<http.StreamedResponse> Function(http.BaseRequest) respond;
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      respond(request);

  @override
  void close() => closed = true;
}

Map<String, Object> _body([String protocol = 'openai']) => {
  'protocol': protocol,
  'model': 'test-model',
  'system': 'system prompt',
  'messages': <Map<String, Object>>[
    {'role': 'user', 'content': '你好'},
  ],
};

String _openAi(String text, {String? finish}) => jsonEncode({
  'choices': [
    {
      'delta': {'content': text},
      'finish_reason': ?finish,
    },
  ],
});

String _sse(String data) => 'data: $data\n\n';

final _uri = Uri.parse('https://model.example/v1/chat/completions');

DefaultChatClient _textClient(
  String text, {
  int status = 200,
  void Function(ChatUsage)? onUsage,
}) => DefaultChatClient(
  onUsage: onUsage,
  clientFactory: () => _Client(
    (_) async => http.StreamedResponse(Stream.value(utf8.encode(text)), status),
  ),
);

Future<List<String>> _read(
  DefaultChatClient client, {
  String protocol = 'openai',
  ChatCancellation? cancellation,
}) => client
    .stream(
      _uri,
      'secret-key',
      _body(protocol),
      cancellation: cancellation ?? ChatCancellation(),
    )
    .toList();

void main() {
  test('OpenAI decodes Chinese split across every UTF-8 byte', () async {
    final bytes = utf8.encode('${_sse(_openAi('你好🐉'))}${_sse('[DONE]')}');
    late _Client transport;
    final client = DefaultChatClient(
      clientFactory: () => transport = _Client(
        (_) async => http.StreamedResponse(
          Stream.fromIterable(bytes.map((byte) => [byte])),
          200,
        ),
      ),
    );
    expect(await _read(client), ['你好🐉']);
    expect(transport.closed, isTrue);
  });

  test('SSE supports CRLF comments fields and multiline JSON data', () async {
    final client = _textClient(
      ': heartbeat\r\nid: 8\r\nevent: message\r\n'
      'data: {"choices": [\r\n'
      'data: {"delta": {"content": "hello"}}]}\r\n\r\n'
      'data: [DONE]\r\n\r\n',
    );
    expect(await _read(client), ['hello']);
  });

  test('OpenAI finish_reason is an explicit completion marker', () async {
    expect(await _read(_textClient(_sse(_openAi('done', finish: 'stop')))), [
      'done',
    ]);
  });

  test('OpenAI reads a separate usage trailer after finish_reason', () async {
    final reports = <ChatUsage>[];
    final client = DefaultChatClient(
      onUsage: reports.add,
      clientFactory: () => _Client(
        (_) async => http.StreamedResponse(
          Stream.fromIterable([
            utf8.encode(_sse(_openAi('done', finish: 'stop'))),
            utf8.encode('data: {"choices":[],"usage":{"prompt_tokens":34,'),
            utf8.encode(
              '"completion_tokens":8,"total_tokens":42,'
              '"prompt_tokens_details":{"cached_tokens":12}}}\n\n'
              '${_sse('[DONE]')}',
            ),
          ]),
          200,
        ),
      ),
    );
    expect(await _read(client), ['done']);
    final usage = reports.single;
    expect(usage.inputTokens, 34);
    expect(usage.outputTokens, 8);
    expect(usage.totalTokens, 42);
    expect(usage.cachedInputTokens, 12);
  });

  test('OpenAI malformed trailer cannot alter completed text', () async {
    final reports = <ChatUsage>[];
    final client = _textClient(
      '${_sse(_openAi('done', finish: 'stop'))}'
      '${_sse(_openAi('discard this trailer text'))}${_sse('bad trailer')}',
      onUsage: reports.add,
    );
    expect(await _read(client), ['done']);
    expect(reports, isEmpty);
  });

  testWidgets('missing usage trailer does not wait for the body timeout', (
    tester,
  ) async {
    final source = StreamController<List<int>>();
    final transport = _Client(
      (_) async => http.StreamedResponse(source.stream, 200),
    );
    final reports = <ChatUsage>[];
    final values = <String>[];
    var done = false;
    DefaultChatClient(clientFactory: () => transport, onUsage: reports.add)
        .stream(_uri, 'key', _body(), cancellation: ChatCancellation())
        .listen(values.add, onDone: () => done = true);
    await tester.pump();
    source.add(utf8.encode(_sse(_openAi('terminal', finish: 'stop'))));
    await tester.pump();
    expect(values, ['terminal']);
    expect(done, isFalse);
    await tester.pump(const Duration(seconds: 1));
    expect(done, isTrue);
    expect(transport.closed, isTrue);
    expect(reports, isEmpty);
    unawaited(source.close());
    await tester.pump();
  });

  test(
    'cancellation during usage trailer does not publish late counts',
    () async {
      final source = StreamController<List<int>>();
      final cancellation = ChatCancellation();
      final received = Completer<void>();
      final reports = <ChatUsage>[];
      final transport = _Client(
        (_) async => http.StreamedResponse(source.stream, 200),
      );
      final result =
          DefaultChatClient(
            clientFactory: () => transport,
            onUsage: reports.add,
          ).stream(_uri, 'key', _body(), cancellation: cancellation).map((
            value,
          ) {
            received.complete();
            return value;
          }).toList();
      final assertion = expectLater(
        result,
        throwsA(isA<ChatRequestCancelled>()),
      );
      source.add(utf8.encode(_sse(_openAi('terminal', finish: 'stop'))));
      await received.future;
      cancellation.cancel();
      source.add(
        utf8.encode(_sse('{"choices":[],"usage":{"total_tokens":42}}')),
      );
      await assertion;
      expect(reports, isEmpty);
      expect(transport.closed, isTrue);
      await source.close();
    },
  );

  test('Anthropic counts are cumulative per request, not deltas', () async {
    final reports = <ChatUsage>[];
    final client = _textClient(
      'event: message_start\n'
      'data: {"message":{"usage":{"input_tokens":18,"output_tokens":1,'
      '"cache_read_input_tokens":0}}}\n\n'
      '${_sse('{"type":"content_block_delta","delta":'
      '{"type":"text_delta","text":"reply"}}')}'
      '${_sse('{"type":"message_delta","usage":{"output_tokens":4}}')}'
      '${_sse('{"type":"message_delta","usage":{"output_tokens":7},'
      '"delta":{"stop_reason":"end_turn"}}')}'
      '${_sse('{"type":"message_stop"}')}',
      onUsage: reports.add,
    );
    expect(await _read(client, protocol: 'anthropic'), ['reply']);
    final usage = reports.single;
    expect(usage.inputTokens, 18);
    expect(usage.outputTokens, 7);
    expect(usage.cachedInputTokens, 0);
    expect(usage.totalTokens, isNull);
  });

  test('Gemini final usage can follow a terminating candidate', () async {
    final reports = <ChatUsage>[];
    final client = _textClient(
      '${_sse('{"candidates":[{"content":{"parts":[{"text":"reply"}]},'
      '"finishReason":"STOP"}]}')}'
      '${_sse('{"usageMetadata":{"promptTokenCount":24,'
      '"cachedContentTokenCount":5,"candidatesTokenCount":3,'
      '"totalTokenCount":32,"thoughtsTokenCount":5}}')}',
      onUsage: reports.add,
    );
    expect(await _read(client, protocol: 'gemini'), ['reply']);
    final usage = reports.single;
    expect(usage.inputTokens, 24);
    expect(usage.outputTokens, 3);
    expect(usage.cachedInputTokens, 5);
    expect(usage.totalTokens, 32);
  });

  test(
    'Ollama reports prompt and output counts without invented total',
    () async {
      final reports = <ChatUsage>[];
      final client = _textClient(
        '{"message":{"content":"reply"},"done":false}\n'
        '{"done":true,"prompt_eval_count":20,"eval_count":7}',
        onUsage: reports.add,
      );
      expect(await _read(client, protocol: 'ollama'), ['reply']);
      final usage = reports.single;
      expect(usage.inputTokens, 20);
      expect(usage.outputTokens, 7);
      expect(usage.cachedInputTokens, isNull);
      expect(usage.totalTokens, isNull);
    },
  );

  test('Responses reads usage from a terminal event or JSON document', () async {
    for (final streaming in [false, true]) {
      final reports = <ChatUsage>[];
      const usage =
          '"usage":{"input_tokens":10,"output_tokens":6,'
          '"total_tokens":16,"input_tokens_details":{"cached_tokens":4}}';
      final client = _textClient(
        streaming
            ? '${_sse('{"type":"response.output_text.delta","delta":"reply"}')}'
                  '${_sse('{"type":"response.completed","response":{$usage}}')}'
            : '{"status":"completed","error":null,"output_text":"reply",$usage}',
        onUsage: reports.add,
      );
      expect(await _read(client, protocol: 'responses'), ['reply']);
      expect(reports.single.inputTokens, 10);
      expect(reports.single.outputTokens, 6);
      expect(reports.single.totalTokens, 16);
      expect(reports.single.cachedInputTokens, 4);
    }
  });

  test(
    'OpenAI JSON preserves zero and rejects malformed or missing counts',
    () async {
      final reports = <ChatUsage>[];
      final client = _textClient(
        '{"usage":{"prompt_tokens":0,"completion_tokens":"7",'
        '"total_tokens":-1,"prompt_cache_hit_tokens":0},'
        '"choices":[{"message":{"content":"reply"}}]}',
        onUsage: reports.add,
      );
      expect(await _read(client), ['reply']);
      expect(reports.single.inputTokens, 0);
      expect(reports.single.outputTokens, isNull);
      expect(reports.single.totalTokens, isNull);
      expect(reports.single.cachedInputTokens, 0);
    },
  );

  test('complete collects text and preserves legacy trim semantics', () async {
    final client = _textClient(
      '${_sse(_openAi(' a'))}${_sse(_openAi(' b '))}${_sse('[DONE]')}',
    );
    expect(await client.complete(_uri, 'key', _body()), 'a b');
  });

  test('Anthropic emits text deltas and ignores thinking deltas', () async {
    final client = _textClient(
      'event: content_block_delta\n'
      'data: {"type":"content_block_delta","delta":'
      '{"type":"thinking_delta","thinking":"private"}}\n\n'
      'event: content_block_delta\n'
      'data: {"type":"content_block_delta","delta":'
      '{"type":"text_delta","text":"你好"}}\n\n'
      'event: message_stop\ndata: {"type":"message_stop"}\n\n',
    );
    expect(await _read(client, protocol: 'anthropic'), ['你好']);
  });

  test('Gemini emits candidate zero text and excludes thought parts', () async {
    final client = _textClient(
      _sse(
        jsonEncode({
          'candidates': [
            {
              'content': {
                'parts': [
                  {'text': 'hidden', 'thought': true},
                  {'text': 'visible'},
                  {'text': ' text'},
                ],
              },
              'finishReason': 'STOP',
            },
            {
              'content': {
                'parts': [
                  {'text': 'other candidate'},
                ],
              },
            },
          ],
        }),
      ),
    );
    expect(await _read(client, protocol: 'gemini'), ['visible', ' text']);
  });

  test('Ollama handles NDJSON and a final line without newline', () async {
    final client = _textClient(
      '{"message":{"content":"one"},"done":false}\r\n'
      '{"message":{"content":"two"},"done":true}',
    );
    expect(await _read(client, protocol: 'ollama'), ['one', 'two']);
  });

  test(
    'request payloads retain images and configure protocol headers',
    () async {
      for (final protocol in ['openai', 'anthropic', 'gemini', 'ollama']) {
        late http.Request sent;
        final client = DefaultChatClient(
          clientFactory: () => _Client((request) async {
            sent = request as http.Request;
            final response = switch (protocol) {
              'anthropic' =>
                'data: {"type":"content_block_delta","delta":'
                    '{"type":"text_delta","text":"x"}}\n\n'
                    'data: {"type":"message_stop"}\n\n',
              'gemini' =>
                'data: {"candidates":[{"content":{"parts":'
                    '[{"text":"x"}]},"finishReason":"STOP"}]}\n\n',
              'ollama' => '{"message":{"content":"x"},"done":true}\n',
              _ => '${_sse(_openAi('x'))}${_sse('[DONE]')}',
            };
            return http.StreamedResponse(
              Stream.value(utf8.encode(response)),
              200,
            );
          }),
        );
        final body = _body(protocol);
        body['messages'] = <Map<String, Object>>[
          {
            'role': 'user',
            'content': 'picture',
            'images': [
              const ChatImage(mimeType: 'image/png', base64Data: 'aGVsbG8='),
            ],
          },
        ];
        await client.complete(
          Uri.parse(
            'https://model.example/v1/models/m:generateContent?foo=a&foo=b&key=existing',
          ),
          'secret',
          body,
        );
        final payload = jsonDecode(sent.body) as Map;
        expect(sent.method, 'POST');
        expect(sent.headers['Content-Type'], contains('application/json'));
        expect(sent.body, contains('aGVsbG8='));
        expect(sent.body, isNot(contains('"protocol"')));
        if (protocol == 'gemini') {
          expect(sent.url.path, endsWith(':streamGenerateContent'));
          expect(sent.url.queryParametersAll['foo'], ['a', 'b']);
          expect(sent.url.queryParameters['key'], 'existing');
          expect(sent.url.queryParameters['alt'], 'sse');
          expect(sent.headers['x-goog-api-key'], 'secret');
          expect(payload.containsKey('stream'), isFalse);
        } else {
          expect(payload['stream'], isTrue);
        }
        if (protocol == 'anthropic') {
          expect(sent.headers['x-api-key'], 'secret');
          expect(sent.headers['anthropic-version'], '2023-06-01');
        }
      }
    },
  );

  test('each request gets an independently closed client', () async {
    final transports = <_Client>[];
    final client = DefaultChatClient(
      clientFactory: () {
        final transport = _Client(
          (_) async => http.StreamedResponse(
            Stream.value(utf8.encode('${_sse(_openAi('x'))}${_sse('[DONE]')}')),
            200,
          ),
        );
        transports.add(transport);
        return transport;
      },
    );
    await _read(client);
    await _read(client);
    expect(transports, hasLength(2));
    expect(transports.every((transport) => transport.closed), isTrue);
  });

  test('cancellation is idempotent and supports multiple listeners', () async {
    final cancellation = ChatCancellation();
    var count = 0;
    final one = cancellation.whenCancelled.then((_) => count++);
    final two = cancellation.whenCancelled.then((_) => count++);
    cancellation.cancel();
    cancellation.cancel();
    expect(cancellation.isCancelled, isTrue);
    await Future.wait([one, two]);
    expect(count, 2);
  });

  test('cancel before listen avoids creating a client', () async {
    final cancellation = ChatCancellation()..cancel();
    final client = DefaultChatClient(
      clientFactory: () => throw StateError('created'),
    );
    await expectLater(
      _read(client, cancellation: cancellation),
      throwsA(isA<ChatRequestCancelled>()),
    );
  });

  test(
    'cancel during headers closes transport and ignores late failures',
    () async {
      final headers = Completer<http.StreamedResponse>();
      final started = Completer<void>();
      final cancellation = ChatCancellation();
      final transport = _Client((_) {
        started.complete();
        return headers.future;
      });
      final result = _read(
        DefaultChatClient(clientFactory: () => transport),
        cancellation: cancellation,
      );
      final assertion = expectLater(
        result,
        throwsA(isA<ChatRequestCancelled>()),
      );
      await started.future;
      cancellation.cancel();
      expect(transport.closed, isTrue);
      await assertion.timeout(const Duration(seconds: 1));
      headers.completeError(StateError('late secret error'));
      await Future<void>.delayed(Duration.zero);
    },
  );

  test(
    'cancel during body retains emitted text and finishes promptly',
    () async {
      final source = StreamController<List<int>>();
      final cancellation = ChatCancellation();
      final transport = _Client(
        (_) async => http.StreamedResponse(source.stream, 200),
      );
      final values = <String>[];
      final done = Completer<void>();
      Object? failure;
      DefaultChatClient(clientFactory: () => transport)
          .stream(_uri, 'key', _body(), cancellation: cancellation)
          .listen(
            (value) {
              values.add(value);
              cancellation.cancel();
            },
            onError: (Object error) => failure = error,
            onDone: done.complete,
          );
      source.add(utf8.encode(_sse(_openAi('partial'))));
      await done.future.timeout(const Duration(seconds: 1));
      expect(values, ['partial']);
      expect(failure, isA<ChatRequestCancelled>());
      expect(transport.closed, isTrue);
      await source.close();
    },
  );

  test(
    'subscription cancellation does not wait for a stuck transport',
    () async {
      final source = StreamController<List<int>>();
      final transport = _Client(
        (_) async => http.StreamedResponse(source.stream, 200),
      );
      final received = Completer<void>();
      final subscription = DefaultChatClient(clientFactory: () => transport)
          .stream(_uri, 'key', _body(), cancellation: ChatCancellation())
          .listen((_) => received.complete());
      source.add(utf8.encode(_sse(_openAi('partial'))));
      await received.future;
      await subscription.cancel().timeout(const Duration(seconds: 1));
      expect(transport.closed, isTrue);
      await source.close();
    },
  );

  test(
    '401 and 403 have safe actionable errors without response content',
    () async {
      for (final status in [401, 403]) {
        await expectLater(
          _read(_textClient('secret-key full response', status: status)),
          throwsA(
            isA<ChatRequestException>().having(
              (error) => error.message,
              'message',
              allOf(contains('API Key'), isNot(contains('secret-key'))),
            ),
          ),
        );
      }
    },
  );

  test('other HTTP failures do not parse or expose response content', () async {
    await expectLater(
      _read(_textClient('server secret', status: 500)),
      throwsA(
        isA<ChatRequestException>().having(
          (error) => error.message,
          'message',
          '模型服务返回 HTTP 500',
        ),
      ),
    );
  });

  test('errors retain preceding delta from the same network chunk', () async {
    final values = <String>[];
    final client = _textClient(
      '${_sse(_openAi('partial'))}'
      'event: error\ndata: {"error":{"message":"secret"}}\n\n',
    );
    await expectLater(
      client.stream(_uri, 'key', _body(), cancellation: ChatCancellation()).map(
        (value) {
          values.add(value);
          return value;
        },
      ).toList(),
      throwsA(isA<ChatRequestException>()),
    );
    expect(values, ['partial']);
  });

  test('Ollama error records are failures even after partial output', () async {
    await expectLater(
      _read(
        _textClient('{"message":{"content":"partial"}}\n{"error":"secret"}\n'),
        protocol: 'ollama',
      ),
      throwsA(isA<ChatRequestException>()),
    );
  });

  test('empty explicitly completed streams fail for all protocols', () async {
    final fixtures = {
      'openai': _sse('[DONE]'),
      'anthropic': _sse('{"type":"message_stop"}'),
      'gemini': _sse('{"candidates":[{"finishReason":"STOP"}]}'),
      'ollama': '{"done":true}\n',
    };
    for (final entry in fixtures.entries) {
      await expectLater(
        _read(_textClient(entry.value), protocol: entry.key),
        throwsA(
          isA<ChatRequestException>().having(
            (e) => e.message,
            'message',
            contains('没有返回文字'),
          ),
        ),
      );
    }
  });

  test(
    'truncated streams fail after partial output for all protocols',
    () async {
      final fixtures = {
        'openai': _sse(_openAi('partial')),
        'anthropic': _sse(
          '{"type":"content_block_delta","delta":'
          '{"type":"text_delta","text":"partial"}}',
        ),
        'gemini': _sse(
          '{"candidates":[{"content":{"parts":'
          '[{"text":"partial"}]}}]}',
        ),
        'ollama': '{"message":{"content":"partial"},"done":false}\n',
      };
      for (final entry in fixtures.entries) {
        await expectLater(
          _read(_textClient(entry.value), protocol: entry.key),
          throwsA(
            isA<ChatRequestException>().having(
              (e) => e.message,
              'message',
              contains('意外中断'),
            ),
          ),
        );
      }
    },
  );

  test('undelimited SSE completion is treated as truncated', () async {
    await expectLater(
      _read(_textClient('${_sse(_openAi('x'))}data: [DONE]')),
      throwsA(isA<ChatRequestException>()),
    );
  });

  test('invalid UTF-8 and malformed JSON produce sanitized errors', () async {
    final invalidUtf8 = DefaultChatClient(
      clientFactory: () => _Client(
        (_) async => http.StreamedResponse(
          Stream.value([100, 97, 116, 97, 58, 32, 255, 10, 10]),
          200,
        ),
      ),
    );
    for (final client in [
      invalidUtf8,
      _textClient('data: secret invalid json\n\n'),
    ]) {
      await expectLater(
        _read(client),
        throwsA(
          isA<ChatRequestException>().having(
            (error) => error.message,
            'message',
            isNot(contains('secret')),
          ),
        ),
      );
    }
  });

  test('line size is bounded before decoding', () async {
    await expectLater(
      _read(_textClient('data: ${'x' * (1024 * 1024)}')),
      throwsA(
        isA<ChatRequestException>().having(
          (error) => error.message,
          'message',
          contains('响应行超过'),
        ),
      ),
    );
  });

  test('multiline SSE event size is bounded', () async {
    final lines = List.filled(1025, 'data: ${'x' * 1024}\n').join();
    await expectLater(
      _read(_textClient(lines)),
      throwsA(
        isA<ChatRequestException>().having(
          (error) => error.message,
          'message',
          contains('响应事件超过'),
        ),
      ),
    );
  });

  test('aggregate output size is bounded across small valid frames', () async {
    final frame = _sse(_openAi('中' * 10000));
    final client = _textClient(
      '${List.filled(35, frame).join()}${_sse('[DONE]')}',
    );
    await expectLater(
      _read(client),
      throwsA(
        isA<ChatRequestException>().having(
          (error) => error.message,
          'message',
          contains('文字超过'),
        ),
      ),
    );
  });

  test('network failures are sanitized and transport is closed', () async {
    final transport = _Client(
      (_) async => throw StateError(
        'https://secret.example/?key=secret-key response body',
      ),
    );
    await expectLater(
      _read(DefaultChatClient(clientFactory: () => transport)),
      throwsA(
        isA<ChatRequestException>().having(
          (error) => error.message,
          'message',
          allOf(isNot(contains('secret')), contains('无法连接')),
        ),
      ),
    );
    expect(transport.closed, isTrue);
  });

  test('SSE accepts an initial UTF-8 BOM and CR-only line endings', () async {
    expect(
      await _read(
        _textClient('\uFEFFdata: ${_openAi('ok')}\r\rdata: [DONE]\r\r'),
      ),
      ['ok'],
    );
  });

  test('cancelling on a delta stops later deltas in the same chunk', () async {
    final cancellation = ChatCancellation();
    final values = <String>[];
    final client = _textClient(
      '${_sse(_openAi('one'))}'
      '${_sse(_openAi('two'))}${_sse('[DONE]')}',
    );
    await expectLater(
      client.stream(_uri, 'key', _body(), cancellation: cancellation).map((
        text,
      ) {
        values.add(text);
        cancellation.cancel();
        return text;
      }).toList(),
      throwsA(isA<ChatRequestCancelled>()),
    );
    expect(values, ['one']);
  });

  test(
    'provider truncation and refusal markers preserve final-frame text',
    () async {
      final fixtures = <(String, String)>[
        ('openai', _sse(_openAi('partial', finish: 'length'))),
        ('openai', _sse(_openAi('partial', finish: 'content_filter'))),
        for (final reason in ['MAX_TOKENS', 'SAFETY', 'RECITATION'])
          (
            'gemini',
            _sse(
              jsonEncode({
                'candidates': [
                  {
                    'content': {
                      'parts': [
                        {'text': 'partial'},
                      ],
                    },
                    'finishReason': reason,
                  },
                ],
              }),
            ),
          ),
      ];
      for (final fixture in fixtures) {
        final values = <String>[];
        await expectLater(
          _textClient(fixture.$2)
              .stream(
                _uri,
                'key',
                _body(fixture.$1),
                cancellation: ChatCancellation(),
              )
              .map((text) {
                values.add(text);
                return text;
              })
              .toList(),
          throwsA(isA<ChatRequestException>()),
        );
        expect(values, ['partial']);
      }
    },
  );

  test('Gemini prompt blocking is reported without server details', () async {
    await expectLater(
      _read(
        _textClient(
          _sse('{"promptFeedback":{"blockReason":"SAFETY","detail":"secret"}}'),
        ),
        protocol: 'gemini',
      ),
      throwsA(
        isA<ChatRequestException>().having(
          (error) => error.message,
          'message',
          allOf(contains('拒绝'), isNot(contains('secret'))),
        ),
      ),
    );
  });

  test(
    'Anthropic stop reasons distinguish success from incomplete replies',
    () async {
      for (final reason in [
        'end_turn',
        'stop_sequence',
        'max_tokens',
        'refusal',
        'pause_turn',
        'tool_use',
      ]) {
        final values = <String>[];
        final result =
            _textClient(
                  '${_sse('{"type":"content_block_delta","delta":'
                  '{"type":"text_delta","text":"partial"}}')}'
                  '${_sse(jsonEncode({
                    'type': 'message_delta',
                    'delta': {'stop_reason': reason},
                  }))}'
                  '${_sse('{"type":"message_stop"}')}',
                )
                .stream(
                  _uri,
                  'key',
                  _body('anthropic'),
                  cancellation: ChatCancellation(),
                )
                .map((text) {
                  values.add(text);
                  return text;
                })
                .toList();
        if (reason == 'end_turn' || reason == 'stop_sequence') {
          expect(await result, ['partial']);
        } else {
          await expectLater(result, throwsA(isA<ChatRequestException>()));
        }
        expect(values, ['partial']);
      }
    },
  );

  testWidgets('headers timeout closes a client without retrying', (
    tester,
  ) async {
    var calls = 0;
    final transport = _Client((_) {
      calls++;
      return Completer<http.StreamedResponse>().future;
    });
    Object? failure;
    final subscription = DefaultChatClient(clientFactory: () => transport)
        .stream(_uri, 'key', _body(), cancellation: ChatCancellation())
        .listen((_) {}, onError: (Object error) => failure = error);
    await tester.pump();
    await tester.pump(const Duration(seconds: 46));
    expect(failure, isA<ChatRequestException>());
    expect((failure as ChatRequestException).message, contains('超时'));
    expect(transport.closed, isTrue);
    expect(calls, 1);
    unawaited(subscription.cancel());
    await tester.pump();
  });

  testWidgets('body idle timeout fails after partial text', (tester) async {
    final source = StreamController<List<int>>();
    final transport = _Client(
      (_) async => http.StreamedResponse(source.stream, 200),
    );
    Object? failure;
    final values = <String>[];
    final subscription = DefaultChatClient(clientFactory: () => transport)
        .stream(_uri, 'key', _body(), cancellation: ChatCancellation())
        .listen(values.add, onError: (Object error) => failure = error);
    await tester.pump();
    source.add(utf8.encode(_sse(_openAi('partial'))));
    await tester.pump();
    await tester.pump(const Duration(seconds: 46));
    expect(values, ['partial']);
    expect(failure, isA<ChatRequestException>());
    expect(transport.closed, isTrue);
    unawaited(subscription.cancel());
    unawaited(source.close());
    await tester.pump();
  });

  testWidgets('total timeout stops a stream kept alive by heartbeat comments', (
    tester,
  ) async {
    final source = StreamController<List<int>>();
    final transport = _Client(
      (_) async => http.StreamedResponse(source.stream, 200),
    );
    Object? failure;
    final subscription = DefaultChatClient(clientFactory: () => transport)
        .stream(_uri, 'key', _body(), cancellation: ChatCancellation())
        .listen((_) {}, onError: (Object error) => failure = error);
    await tester.pump();
    for (var i = 0; i < 9; i++) {
      await tester.pump(const Duration(seconds: 30));
      source.add(utf8.encode(': heartbeat\n\n'));
      await tester.pump();
      expect(failure, isNull);
    }
    await tester.pump(const Duration(seconds: 31));
    expect(failure, isA<ChatRequestException>());
    expect((failure as ChatRequestException).message, contains('总时限'));
    expect(transport.closed, isTrue);
    unawaited(subscription.cancel());
    unawaited(source.close());
    await tester.pump();
  });
}
