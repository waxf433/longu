import 'package:dragonbone/models/model_request_payload.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const image = ModelImage(mimeType: 'image/webp', base64Data: 'd2VicA==');

  test('OpenAI-compatible request uses multimodal content and data URL', () {
    final request = buildOpenAiCompatibleRequest(
      model: 'vision-model',
      messages: [
        const ModelRequestMessage(role: 'user', text: '看看这张图', images: [image]),
        const ModelRequestMessage(role: 'assistant', text: '好的'),
      ],
      system: '你是助手',
    );

    expect(request['model'], 'vision-model');
    final messages = request['messages'] as List;
    expect(messages.first, {'role': 'system', 'content': '你是助手'});
    expect(messages[1], {
      'role': 'user',
      'content': [
        {'type': 'text', 'text': '看看这张图'},
        {
          'type': 'image_url',
          'image_url': {'url': 'data:image/webp;base64,d2VicA=='},
        },
      ],
    });
    expect(messages[2], {'role': 'assistant', 'content': '好的'});
  });

  test('Anthropic request encodes base64 source and preserves MIME type', () {
    final request = buildAnthropicRequest(
      model: 'claude-test',
      messages: [
        const ModelRequestMessage(role: 'user', text: '描述', images: [image]),
      ],
    );

    expect(request['max_tokens'], 1024);
    expect(request['messages'], [
      {
        'role': 'user',
        'content': [
          {'type': 'text', 'text': '描述'},
          {
            'type': 'image',
            'source': {
              'type': 'base64',
              'media_type': 'image/webp',
              'data': 'd2VicA==',
            },
          },
        ],
      },
    ]);
  });

  test('Gemini maps assistant to model and uses inlineData', () {
    final request = buildGeminiRequest(
      messages: [
        const ModelRequestMessage(role: 'assistant', text: '先前回答'),
        const ModelRequestMessage(role: 'user', images: [image]),
      ],
    );

    expect(request['contents'], [
      {
        'role': 'model',
        'parts': [
          {'text': '先前回答'},
        ],
      },
      {
        'role': 'user',
        'parts': [
          {
            'inlineData': {'mimeType': 'image/webp', 'data': 'd2VicA=='},
          },
        ],
      },
    ]);
  });

  test('Ollama uses native content and base64 images fields', () {
    final request = buildOllamaRequest(
      model: 'llava-test',
      messages: [
        const ModelRequestMessage(role: 'user', text: '识别', images: [image]),
        const ModelRequestMessage(role: 'assistant', text: '一张图'),
      ],
    );

    expect(request['messages'], [
      {
        'role': 'user',
        'content': '识别',
        'images': ['d2VicA=='],
      },
      {'role': 'assistant', 'content': '一张图'},
    ]);
    expect(request['stream'], isFalse);
  });

  test('text-only messages remain simple text in each protocol', () {
    const message = ModelRequestMessage(role: 'user', text: '你好');

    expect(
      (buildOpenAiCompatibleRequest(model: 'm', messages: [message])['messages']
              as List)
          .single['content'],
      '你好',
    );
    expect(
      ((buildAnthropicRequest(model: 'm', messages: [message])['messages']
                  as List)
              .single['content']
          as List),
      [
        {'type': 'text', 'text': '你好'},
      ],
    );
    expect(
      ((buildGeminiRequest(messages: [message])['contents'] as List)
              .single['parts']
          as List),
      [
        {'text': '你好'},
      ],
    );
    expect(
      (buildOllamaRequest(model: 'm', messages: [message])['messages'] as List)
          .single,
      {'role': 'user', 'content': '你好'},
    );
  });
}
