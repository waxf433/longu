/// Optional provider parameters. Automatic mode leaves existing requests intact.
enum ThinkingMode {
  automatic('跟随模型'),
  off('关闭'),
  on('开启'),
  low('低'),
  medium('中'),
  high('高');

  const ThinkingMode(this.label);
  final String label;
}

enum ThinkingApi {
  automatic,
  effort,
  deepSeek,
  ollama,
  geminiBudget,
  geminiLevel,
  anthropic,
  adaptive;

  static ThinkingApi forModel(String protocol, String id) {
    final model = id.split('/').last.toLowerCase();
    switch (protocol) {
      case 'ollama':
        return ollama;
      case 'gemini':
        if (model.startsWith('gemini-2.5-')) return geminiBudget;
        if (model.startsWith('gemini-3')) return geminiLevel;
      case 'anthropic':
        if (RegExp(r'^claude-(opus|sonnet)-4-[6-9]').hasMatch(model)) {
          return adaptive;
        }
        if (RegExp(r'^claude-(3-7|opus-4|sonnet-4|haiku-4)').hasMatch(model)) {
          return anthropic;
        }
      case 'openai' || 'responses':
        if (model.startsWith('deepseek-v4') ||
            model.startsWith('deepseek-v3.2') ||
            model == 'deepseek-chat') {
          return deepSeek;
        }
        if (RegExp(r'^(o[134](-|$)|gpt-5)').hasMatch(model)) return effort;
    }
    return automatic;
  }

  List<ThinkingMode> get modes => switch (this) {
    automatic => const [ThinkingMode.automatic],
    effort => const [
      ThinkingMode.automatic,
      ThinkingMode.low,
      ThinkingMode.medium,
      ThinkingMode.high,
    ],
    geminiLevel || geminiBudget => const [
      ThinkingMode.automatic,
      ThinkingMode.low,
      ThinkingMode.high,
    ],
    _ => const [ThinkingMode.automatic, ThinkingMode.on, ThinkingMode.off],
  };

  void apply(Map<String, Object?> payload, ThinkingMode mode) {
    if (mode == ThinkingMode.automatic || !modes.contains(mode)) return;
    final enabled = mode == ThinkingMode.on;
    switch (this) {
      case automatic:
        return;
      case effort:
        payload['reasoning_effort'] = mode.name;
      case deepSeek:
        payload['thinking'] = {'type': enabled ? 'enabled' : 'disabled'};
      case ollama:
        payload['think'] = enabled;
      case geminiLevel || geminiBudget:
        payload['generationConfig'] = {
          'thinkingConfig': {
            'includeThoughts': true,
            if (this == geminiLevel)
              'thinkingLevel': mode.name.toUpperCase()
            else
              'thinkingBudget': mode == ThinkingMode.low ? 1024 : 8192,
          },
        };
      case adaptive || anthropic:
        payload['thinking'] = !enabled
            ? {'type': 'disabled'}
            : this == adaptive
            ? {'type': 'adaptive'}
            : {'type': 'enabled', 'budget_tokens': 1024};
        if (enabled) payload['max_tokens'] = 4096;
    }
  }
}
