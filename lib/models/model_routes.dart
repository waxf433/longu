/// Accept a base URL or a pasted endpoint without duplicating path segments.
/// Preserve the gateway prefix, port and query (including repeated parameters).
class ModelRoutes {
  ModelRoutes(this.base, this.protocol);

  final Uri base;
  final String protocol;

  String get _root {
    var path = base.path.replaceFirst(RegExp(r'/+$'), '');
    switch (protocol) {
      case 'anthropic':
        path = path.replaceFirst(RegExp(r'/(messages|models)$'), '');
        return path.endsWith('/v1') ? path : '$path/v1';
      case 'ollama':
        path = path.replaceFirst(RegExp(r'/api/(chat|tags)$'), '/api');
        return path.endsWith('/api') ? path : '$path/api';
      case 'gemini':
        path = path.replaceFirst(
          RegExp(
            r'/models(?:/[^/]+:(?:streamGenerateContent|generateContent))?$',
          ),
          '',
        );
        if (path.isEmpty && base.host == 'generativelanguage.googleapis.com') {
          return '/v1beta';
        }
        return path;
      case 'responses':
        path = path.replaceFirst(RegExp(r'/(responses|models)$'), '');
        if (path.isEmpty && base.host == 'api.openai.com') return '/v1';
        return path;
      default:
        path = path.replaceFirst(RegExp(r'/(chat/completions|models)$'), '');
        if (path.isEmpty && base.host == 'api.openai.com') return '/v1';
        return path;
    }
  }

  Uri get catalog =>
      base.replace(path: '$_root/${protocol == 'ollama' ? 'tags' : 'models'}');

  Uri chat(String model) {
    final action = switch (protocol) {
      'anthropic' => 'messages',
      'ollama' => 'chat',
      'gemini' =>
        'models/${Uri.encodeComponent(model.replaceFirst(RegExp(r'^models/'), ''))}:generateContent',
      'responses' => 'responses',
      _ => 'chat/completions',
    };
    return base.replace(path: '$_root/$action');
  }
}
