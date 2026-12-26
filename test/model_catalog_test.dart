import 'dart:convert';

import 'package:dragonbone/models/model_catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;

void main() {
  test(
    'reads OpenAI-compatible model ids with bearer authentication',
    () async {
      http.BaseRequest? request;
      final service = ModelCatalogService(
        client: MockClient((incoming) async {
          request = incoming;
          return http.Response(
            jsonEncode({
              'data': [
                {'id': 'gpt-test'},
              ],
            }),
            200,
          );
        }),
      );

      final models = await service.listModels(
        protocol: 'openai',
        baseUri: Uri.parse('https://api.example/v1'),
        apiKey: 'secret',
      );
      expect(request?.url.path, '/v1/models');
      expect(request?.headers['Authorization'], 'Bearer secret');
      expect(models, [const AvailableModel(id: 'gpt-test')]);
    },
  );

  test('reads Anthropic model ids with required version header', () async {
    http.BaseRequest? request;
    final service = ModelCatalogService(
      client: MockClient((incoming) async {
        request = incoming;
        return http.Response(
          jsonEncode({
            'data': [
              {'id': 'claude-test'},
            ],
          }),
          200,
        );
      }),
    );

    final models = await service.listModels(
      protocol: 'anthropic',
      baseUri: Uri.parse('https://api.anthropic.com'),
      apiKey: 'secret',
    );
    expect(request?.url.path, '/v1/models');
    expect(request?.headers['x-api-key'], 'secret');
    expect(request?.headers['anthropic-version'], '2023-06-01');
    expect(models.single.id, 'claude-test');
  });

  test('filters Gemini models without generateContent', () async {
    http.BaseRequest? request;
    final service = ModelCatalogService(
      client: MockClient((incoming) async {
        request = incoming;
        return http.Response(
          jsonEncode({
            'models': [
              {
                'name': 'models/gemini-text',
                'supportedGenerationMethods': ['generateContent'],
              },
              {
                'name': 'models/gemini-embedding',
                'supportedGenerationMethods': ['embedContent'],
              },
            ],
          }),
          200,
        );
      }),
    );

    final models = await service.listModels(
      protocol: 'gemini',
      baseUri: Uri.parse('https://generativelanguage.googleapis.com/v1beta'),
      apiKey: 'secret',
    );
    expect(request?.url.path, '/v1beta/models');
    expect(request?.headers['x-goog-api-key'], 'secret');
    expect(models.map((model) => model.id), ['gemini-text']);
  });

  test('reads Ollama tags without authentication', () async {
    http.BaseRequest? request;
    final service = ModelCatalogService(
      client: MockClient((incoming) async {
        request = incoming;
        return http.Response(
          jsonEncode({
            'models': [
              {'name': 'qwen3:8b'},
            ],
          }),
          200,
        );
      }),
    );

    final models = await service.listModels(
      protocol: 'ollama',
      baseUri: Uri.parse('http://127.0.0.1:11434'),
      apiKey: '',
    );
    expect(request?.url.path, '/api/tags');
    expect(request?.headers.containsKey('Authorization'), isFalse);
    expect(models.single.id, 'qwen3:8b');
  });

  test('reports HTTP failures without exposing credentials', () async {
    final service = ModelCatalogService(
      client: MockClient((_) async => http.Response('denied', 401)),
    );

    await expectLater(
      service.listModels(
        protocol: 'openai',
        baseUri: Uri.parse('https://api.example/v1'),
        apiKey: 'do-not-log-this',
      ),
      throwsA(
        isA<ModelCatalogException>().having(
          (error) => error.statusCode,
          'status',
          401,
        ),
      ),
    );
  });
}
