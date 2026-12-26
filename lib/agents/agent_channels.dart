import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/chat_client.dart';
import '../models/model_profile_store.dart';
import '../models/model_routes.dart';

/// A named route is not evidence that an external runtime is installed.
enum AgentSlot {
  claude('Claude Agent'),
  codex('Codex', cli: 'codex'),
  antigravity('Antigravity'),
  pi('Pi'),
  gemini('Gemini CLI', cli: 'gemini-cli'),
  openCode('OpenCode'),
  qwen('Qwen Code');

  const AgentSlot(this.label, {this.cli});
  final String label;
  final String? cli;

  static const bridgeId = 'dragonbone-local-cli-v1';
  static const bridgeUrl = 'http://127.0.0.1:3436/v1';

  String get _key => 'agent.route.v1.$name';

  /// Only store references. In particular, never copy credentials or endpoints
  /// into route settings, nor fall back to another provider on deletion.
  Future<void> bind(ModelProfile? profile) async {
    final prefs = await SharedPreferences.getInstance();
    if (profile != null && !accepts(profile)) {
      throw ArgumentError('渠道与 Agent 不匹配');
    }
    final ok = profile == null
        ? await prefs.remove(_key)
        : await prefs.setStringList(_key, [profile.id, profile.model]);
    if (!ok) throw StateError('未保存 Agent 渠道');
  }

  bool accepts(ModelProfile profile) =>
      profile.id != bridgeId ||
      (cli == profile.model && validBridgeProfile(profile));

  static bool validBridgeProfile(ModelProfile profile) =>
      profile.id == bridgeId &&
      profile.protocol == 'openai' &&
      profile.endpoint == bridgeUrl &&
      values.any((slot) => slot.cli == profile.model);

  static Future<Map<AgentSlot, ModelProfile>> routes(
    List<ModelProfile> profiles,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final result = <AgentSlot, ModelProfile>{};
    for (final slot in values) {
      final ref = prefs.get(slot._key);
      if (ref is! List || ref.length != 2 || ref[1] is! String) continue;
      final profile = profiles.where((p) => p.id == ref[0]).firstOrNull;
      if (profile == null || !profile.availableModels.contains(ref[1])) {
        continue;
      }
      final selected = profile.copyWith(model: ref[1] as String);
      if (slot.accepts(selected)) result[slot] = selected;
    }
    return result;
  }

  static Future<void> unbindProfile(String id) async {
    final prefs = await SharedPreferences.getInstance();
    for (final slot in values) {
      final ref = prefs.get(slot._key);
      if (ref is List && ref.firstOrNull == id) await slot.bind(null);
    }
  }
}

class AgentTarget {
  const AgentTarget(this.slot, this.profile);
  final AgentSlot? slot;
  final ModelProfile profile;
  String get alias => slot?.name ?? 'current';
  String get label =>
      '${slot?.label ?? '跟随主对话'} · ${profile.label} · ${profile.model} · ${Uri.tryParse(profile.endpoint)?.host ?? ''}';

  // Persist a fingerprint only: a continuation must never silently send an
  // old child conversation to a newly selected endpoint or model.
  String get identity => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            alias,
            profile.id,
            profile.model,
            profile.protocol,
            profile.endpoint,
          ]),
        ),
      )
      .toString();

  static Future<List<AgentTarget>> load(ModelProfile? current) async {
    final profiles = await (await ModelProfileStore.open()).loadProfiles();
    final routes = await AgentSlot.routes(profiles);
    return [
      if (current != null &&
          profiles.any(
            (p) =>
                p.id == current.id &&
                p.protocol == current.protocol &&
                p.endpoint == current.endpoint &&
                p.availableModels.contains(current.model),
          ))
        AgentTarget(null, current),
      for (final entry in routes.entries) AgentTarget(entry.key, entry.value),
    ];
  }

  /// Only the branch messages and a fixed instruction are ever forwarded.
  /// No parent transcript, persona, attachments, or Linux tool loop.
  Stream<String> run(
    ChatClient client,
    String apiKey,
    List<Map<String, Object>> messages,
    ChatCancellation cancellation,
  ) async* {
    if (cancellation.isCancelled) throw const ChatRequestCancelled();
    final uri = Uri.tryParse(profile.endpoint);
    if (uri == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        !(uri.scheme == 'https' ||
            (uri.scheme == 'http' && uri.host == '127.0.0.1')) ||
        (profile.id == AgentSlot.bridgeId &&
            !AgentSlot.validBridgeProfile(profile))) {
      throw const ChatRequestException('子代理渠道地址无效，需要 HTTPS 或本机回环地址');
    }
    if (apiKey.isEmpty && profile.protocol != 'ollama') {
      throw const ChatRequestException('请先配置该渠道的密钥或配对码');
    }
    final url = ModelRoutes(uri, profile.protocol).chat(profile.model);
    final body = <String, Object>{
      'protocol': profile.protocol,
      'model': profile.model,
      'system': '你是龙骨的独立子代理。仅根据本分支的文字完成任务。不要再委派任务，不要调用工具，也不要声称已执行未经验证的操作。',
      'messages': [
        for (final m in messages)
          {
            'role': m['role'] == 'assistant' ? 'assistant' : 'user',
            'content': m['content'] as String,
          },
      ],
    };
    if (client is StreamingChatClient) {
      yield* client.stream(url, apiKey, body, cancellation: cancellation);
    } else {
      final reply = await client.complete(url, apiKey, body);
      if (cancellation.isCancelled) throw const ChatRequestCancelled();
      yield reply;
    }
  }
}

String agentDelegationPrompt(List<AgentTarget> targets) => targets.isEmpty
    ? ''
    : '仅当用户要求分工时，可单独输出一个子代理请求：\n'
          '[[DRAGONBONE_DELEGATE]]\n{"agent":"${targets.first.alias}","task":"完整的独立任务"}\n[[/DRAGONBONE_DELEGATE]]\n'
          '可用 agent：${targets.map((t) => t.alias).join('、')}。只请求一项；任务不得含密钥或私人信息。'
          '用户确认后才会派出，不会自动返回结果，不得假设已执行。';

({AgentTarget target, String task})? parseDelegation(
  String text,
  List<AgentTarget> targets,
) {
  const start = '[[DRAGONBONE_DELEGATE]]';
  const end = '[[/DRAGONBONE_DELEGATE]]';
  final raw = text.trim();
  if (!raw.startsWith(start)) return null;
  if (raw.endsWith(end) &&
      raw.length <= 16384 &&
      !raw.contains('[[DRAGONBONE_TOOL]]')) {
    final value = jsonDecode(
      raw.substring(start.length, raw.length - end.length),
    );
    if (value is Map && value.length == 2 && value['task'] is String) {
      final target = targets
          .where((t) => t.alias == value['agent'])
          .firstOrNull;
      final task = (value['task'] as String).trim();
      if (target != null && task.isNotEmpty && task.length <= 2000) {
        return (target: target, task: task);
      }
    }
  }
  throw const FormatException('无效的子代理请求');
}
