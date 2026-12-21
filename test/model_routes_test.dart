import 'dart:convert';
import 'dart:io';

import 'package:dragonbone/chat_client.dart';
import 'package:dragonbone/model_routes.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, Object> _request(String protocol) => {
  'protocol': protocol,
  'model': 'unit',
  'system': '你是龙骨。',
  'messages': const [
    {'role': 'user', 'content': '你好'},
  ],
};

void main() {
  test(
    'pasted API endpoints keep prefixes without duplicating their suffix',
    () {
      for (final (protocol, input, chat, catalog) in [
        (
          'anthropic',
          '/proxy/v1/messages',
          '/proxy/v1/messages',
          '/proxy/v1/models',
        ),
        ('anthropic', '/v1/', '/v1/messages', '/v1/models'),
        (
          'openai',
          '/v1/chat/completions/',
          '/v1/chat/completions',
          '/v1/models',
        ),
        ('openai', '/proxy/models', '/proxy/chat/completions', '/proxy/models'),
        ('ollama', '/local/api/chat', '/local/api/chat', '/local/api/tags'),
        ('ollama', '/api', '/api/chat', '/api/tags'),
        (
          'gemini',
          '/v1beta/models/old:streamGenerateContent',
          '/v1beta/models/unit:generateContent',
          '/v1beta/models',
        ),
      ]) {
        final routes = ModelRoutes(
          Uri.parse('https://example.com:8443$input?a=1&a=2'),
          protocol,
        );
        expect(routes.chat('models/unit').path, chat);
        expect(routes.catalog.path, catalog);
        expect(routes.catalog.port, 8443);
        expect(routes.chat('models/unit').queryParametersAll['a'], ['1', '2']);
      }
    },
  );

  test('loopback HTTP transport sends a single UTF8 chat POST and accepts a plain JSON response', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var count = 0;
    final calls = <(String, String, String?, String)>[];
    server.listen((incoming) async {
      count++;
      calls.add((
        incoming.method,
        incoming.uri.path,
        incoming.headers.value('authorization'),
        await utf8.decoder.bind(incoming).join(),
      ));
      incoming.response.headers.contentType = ContentType.json;
      final bytes = utf8.encode(
        '{\n "choices":[{"message":{"content":"你好，龙骨"},"finish_reason":"stop"}]\n}',
      );
      incoming.response.add(bytes.take(21).toList());
      await incoming.response.flush();
      incoming.response.add(bytes.skip(21).toList());
      await incoming.response.close();
    });
    final base = Uri.parse(
      'http://127.0.0.1:${server.port}/v1/chat/completions',
    );
    final text = await const DefaultChatClient().complete(
      ModelRoutes(base, 'openai').chat('unit'),
      'local-test',
      _request('openai'),
    );
    expect(text, '你好，龙骨');
    expect(count, 1);
    expect(calls.single.$1, 'POST');
    expect(calls.single.$2, '/v1/chat/completions');
    expect(calls.single.$3, 'Bearer local-test');
    expect(jsonDecode(calls.single.$4)['messages'].last['content'], '你好');
  });

  for (final (protocol, reply) in [
    (
      'openai',
      '{"choices":[{"message":{"content":[{"type":"text","text":"成功"}]}}]}',
    ),
    (
      'anthropic',
      '{"content":[{"type":"thinking","text":"hidden"},{"type":"text","text":"成功"}],"stop_reason":"end_turn"}',
    ),
    (
      'gemini',
      '{"candidates":[{"content":{"parts":[{"text":"成功"}]},"finishReason":"STOP"}]}',
    ),
    ('ollama', '{"message":{"content":"成功"},"done":true}'),
  ]) {
    test(
      '$protocol accepts a single non-streaming reply even without a content-type',
      () async {
        final client = DefaultChatClient(
          clientFactory: () => MockClient(
            (_) async => http.Response.bytes(utf8.encode(reply), 200),
          ),
        );
        expect(
          await client.complete(
            Uri.parse('https://example.com'),
            'test',
            _request(protocol),
          ),
          '成功',
        );
      },
    );
  }

  test(
    'a truncated JSON reply is not retried and does not print its contents',
    () async {
      var posts = 0;
      final client = DefaultChatClient(
        clientFactory: () => MockClient((_) async {
          posts++;
          return http.Response(
            '{"choices":[{"message":{"content":"sensitive"}',
            200,
          );
        }),
      );
      await expectLater(
        client.complete(
          Uri.parse('https://example.com'),
          'test',
          _request('openai'),
        ),
        throwsA(
          isA<ChatRequestException>().having(
            (e) => e.message,
            'message',
            isNot(contains('sensitive')),
          ),
        ),
      );
      expect(posts, 1);
    },
  );
}
