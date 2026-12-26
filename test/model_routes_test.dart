import 'dart:convert';
import 'dart:io';

import 'package:dragonbone/chat/chat_client.dart';
import 'package:dragonbone/models/model_routes.dart';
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
        ('responses', '/v1/responses', '/v1/responses', '/v1/models'),
        ('responses', '/v1/models', '/v1/responses', '/v1/models'),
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
    ('responses', '{"output_text":"成功"}'),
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

  test(
    'Responses API uses the responses route and parses streamed text',
    () async {
      http.Request? request;
      final client = DefaultChatClient(
        clientFactory: () => MockClient((value) async {
          request = value;
          return http.Response.bytes(
            utf8.encode(
              'event: response.output_text.delta\ndata: {"type":"response.output_text.delta","delta":"Hi"}\n\n'
              'event: response.completed\ndata: {"type":"response.completed"}\n\n',
            ),
            200,
            headers: {'content-type': 'text/event-stream'},
          );
        }),
      );
      final body = _request('responses');
      final response = await client.complete(
        ModelRoutes(
          Uri.parse('https://example.com/v1'),
          'responses',
        ).chat('unit'),
        'private-test-key',
        body,
      );
      expect(response, 'Hi');
      expect(request!.url.path, '/v1/responses');
      expect(request!.headers['authorization'], 'Bearer private-test-key');
      final payload = jsonDecode(request!.body) as Map;
      expect(payload['model'], 'unit');
      expect((payload['input'] as List).single['content'], '你好');
    },
  );

  test('Responses incomplete events fail after output_text.done', () async {
    final client = DefaultChatClient(
      clientFactory: () => MockClient(
        (_) async => http.Response.bytes(
          utf8.encode(
            'event: response.output_text.delta\ndata: {"type":"response.output_text.delta","delta":"partial"}\n\n'
            'event: response.output_text.done\ndata: {"type":"response.output_text.done","text":"partial"}\n\n'
            'event: response.incomplete\ndata: {"type":"response.incomplete","response":{"status":"incomplete"}}\n\n',
          ),
          200,
          headers: {'content-type': 'text/event-stream'},
        ),
      ),
    );
    await expectLater(
      client.complete(
        Uri.parse('https://example.com/v1/responses'),
        'test',
        _request('responses'),
      ),
      throwsA(isA<ChatRequestException>()),
    );
  });

  test('Responses non-streaming incomplete JSON is not success', () async {
    final client = DefaultChatClient(
      clientFactory: () => MockClient(
        (_) async => http.Response(
          '{"status":"incomplete","output_text":"只回答了一半"}',
          200,
        ),
      ),
    );
    await expectLater(
      client.complete(
        Uri.parse('https://example.com/v1/responses'),
        'test',
        _request('responses'),
      ),
      throwsA(isA<ChatRequestException>()),
    );
  });

  test('Responses refusal deltas are shown to the user', () async {
    final client = DefaultChatClient(
      clientFactory: () => MockClient(
        (_) async => http.Response.bytes(
          utf8.encode(
            'event: response.refusal.delta\ndata: {"type":"response.refusal.delta","delta":"我不能帮助这个请求"}\n\n'
            'event: response.completed\ndata: {"type":"response.completed"}\n\n',
          ),
          200,
          headers: {'content-type': 'text/event-stream'},
        ),
      ),
    );
    expect(
      await client.complete(
        Uri.parse('https://example.com/v1/responses'),
        'test',
        _request('responses'),
      ),
      '我不能帮助这个请求',
    );
  });
}
