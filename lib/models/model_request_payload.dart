/// An image already encoded as base64 for a model request.
class ModelImage {
  const ModelImage({required this.mimeType, required this.base64Data});

  final String mimeType;
  final String base64Data;
}

/// A role-tagged chat message before it is encoded for a model provider.
class ModelRequestMessage {
  const ModelRequestMessage({
    required this.role,
    this.text = '',
    this.images = const [],
  });

  /// Expected values are `user` and `assistant`.
  final String role;
  final String text;
  final List<ModelImage> images;
}

/// Builds an OpenAI-compatible chat completion request body.
///
/// Text-only messages keep `content` as a string. Messages with images use the
/// multimodal content array, with each image represented by a data URL.
Map<String, Object?> buildOpenAiCompatibleRequest({
  required String model,
  required List<ModelRequestMessage> messages,
  String? system,
}) => {
  'model': model,
  'messages': [
    if (system != null && system.isNotEmpty)
      {'role': 'system', 'content': system},
    for (final message in messages) _openAiMessage(message),
  ],
};

Map<String, Object?> _openAiMessage(ModelRequestMessage message) {
  if (message.images.isEmpty) {
    return {'role': _openAiRole(message.role), 'content': message.text};
  }
  return {
    'role': _openAiRole(message.role),
    'content': [
      if (message.text.isNotEmpty) {'type': 'text', 'text': message.text},
      for (final image in message.images)
        {
          'type': 'image_url',
          'image_url': {
            'url': 'data:${image.mimeType};base64,${image.base64Data}',
          },
        },
    ],
  };
}

/// Builds an Anthropic Messages request body.
Map<String, Object?> buildAnthropicRequest({
  required String model,
  required List<ModelRequestMessage> messages,
  String? system,
  int maxTokens = 1024,
}) => {
  'model': model,
  'max_tokens': maxTokens,
  if (system != null && system.isNotEmpty) 'system': system,
  'messages': [for (final message in messages) _anthropicMessage(message)],
};

Map<String, Object?> _anthropicMessage(ModelRequestMessage message) => {
  'role': _anthropicRole(message.role),
  'content': [
    if (message.text.isNotEmpty) {'type': 'text', 'text': message.text},
    for (final image in message.images)
      {
        'type': 'image',
        'source': {
          'type': 'base64',
          'media_type': image.mimeType,
          'data': image.base64Data,
        },
      },
  ],
};

/// Builds a Gemini `generateContent` request body.
///
/// Gemini names assistant-authored content `model`; user content stays `user`.
Map<String, Object?> buildGeminiRequest({
  required List<ModelRequestMessage> messages,
  String? system,
}) => {
  if (system != null && system.isNotEmpty)
    'systemInstruction': {
      'parts': [
        {'text': system},
      ],
    },
  'contents': [for (final message in messages) _geminiMessage(message)],
};

Map<String, Object?> _geminiMessage(ModelRequestMessage message) => {
  'role': _geminiRole(message.role),
  'parts': [
    if (message.text.isNotEmpty) {'text': message.text},
    for (final image in message.images)
      {
        'inlineData': {'mimeType': image.mimeType, 'data': image.base64Data},
      },
  ],
};

/// Builds an Ollama `/api/chat` request body using native image fields.
Map<String, Object?> buildOllamaRequest({
  required String model,
  required List<ModelRequestMessage> messages,
  bool stream = false,
}) => {
  'model': model,
  'messages': [for (final message in messages) _ollamaMessage(message)],
  'stream': stream,
};

Map<String, Object?> _ollamaMessage(ModelRequestMessage message) => {
  'role': _openAiRole(message.role),
  'content': message.text,
  if (message.images.isNotEmpty)
    'images': [for (final image in message.images) image.base64Data],
};

String _openAiRole(String role) => role == 'assistant' ? 'assistant' : role;

String _anthropicRole(String role) => role == 'assistant' ? 'assistant' : role;

String _geminiRole(String role) => role == 'assistant' ? 'model' : 'user';
