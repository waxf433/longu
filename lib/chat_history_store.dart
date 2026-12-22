import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class ChatHistoryMessage {
  const ChatHistoryMessage({
    required this.text,
    required this.isUser,
    this.interrupted = false,
    this.imageCount = 0,
  });

  final String text;
  final bool isUser;
  final bool interrupted;
  final int imageCount;

  Map<String, Object> toJson() => {
    'text': text,
    'isUser': isUser,
    'interrupted': interrupted,
    'imageCount': imageCount.clamp(0, 100),
  };
}

class ChatHistorySnapshot {
  const ChatHistorySnapshot({this.messages = const [], this.recovered = false});

  final List<ChatHistoryMessage> messages;
  final bool recovered;
}

/// One local text conversation. Images, credentials and model settings are never stored here.
class ChatHistoryStore {
  const ChatHistoryStore({this.preferences});

  final Future<SharedPreferences> Function()? preferences;
  static const storageKey = 'chat.history.v1';
  static const maxBytes = 512 * 1024;
  static const maxMessages = 200;
  static Future<void>? _tail;

  Future<T> _queued<T>(Future<T> Function() action) {
    final result = (_tail ?? Future<void>.value()).then((_) => action());
    // Keep ordering across screens but do not retain an idle caller's Zone.
    late final Future<void> pending;
    void done() {
      if (identical(_tail, pending)) _tail = null;
    }

    pending = result.then<void>(
      (_) => done(),
      onError: (Object _, StackTrace _) => done(),
    );
    _tail = pending;
    return result;
  }

  Future<SharedPreferences> _preferences() =>
      preferences?.call() ?? SharedPreferences.getInstance();

  Future<ChatHistorySnapshot> load() => _queued(() async {
    final prefs = await _preferences();
    try {
      final raw = prefs.getString(storageKey);
      if (raw == null) return const ChatHistorySnapshot();
      if (utf8.encode(raw).length > maxBytes) {
        return const ChatHistorySnapshot(recovered: true);
      }
      final data = jsonDecode(raw);
      if (data is! Map || data['version'] != 1 || data['messages'] is! List) {
        return const ChatHistorySnapshot(recovered: true);
      }
      final items = data['messages'] as List;
      if (items.length > maxMessages) {
        return const ChatHistorySnapshot(recovered: true);
      }
      final messages = <ChatHistoryMessage>[];
      for (final item in items) {
        if (item is! Map ||
            item['text'] is! String ||
            item['isUser'] is! bool ||
            item['interrupted'] is! bool ||
            item['imageCount'] is! int ||
            (item['imageCount'] as int) < 0 ||
            (item['imageCount'] as int) > 100) {
          return const ChatHistorySnapshot(recovered: true);
        }
        messages.add(
          ChatHistoryMessage(
            text: item['text'] as String,
            isUser: item['isUser'] as bool,
            interrupted: item['interrupted'] as bool,
            imageCount: item['imageCount'] as int,
          ),
        );
      }
      if (messages.isNotEmpty && !messages.first.isUser) {
        return const ChatHistorySnapshot(recovered: true);
      }
      return ChatHistorySnapshot(messages: List.unmodifiable(messages));
    } on FormatException {
      return const ChatHistorySnapshot(recovered: true);
    } on TypeError {
      return const ChatHistorySnapshot(recovered: true);
    }
  });

  Future<void> save(List<ChatHistoryMessage> messages) {
    // Capture at invocation time: callers may mutate their message list before IO runs.
    final snapshot = List<ChatHistoryMessage>.of(messages);
    return _queued(() async {
      final retained = List<ChatHistoryMessage>.of(snapshot);
      while (retained.isNotEmpty && !retained.first.isUser) {
        retained.removeAt(0);
      }
      String encode() => jsonEncode({
        'version': 1,
        'messages': retained.map((message) => message.toJson()).toList(),
      });
      var encoded = encode();
      // Remove whole oldest user turns, including their replies. Never leave an orphan reply.
      while (retained.isNotEmpty &&
          (retained.length > maxMessages ||
              utf8.encode(encoded).length > maxBytes)) {
        final nextTurn = retained.indexWhere((message) => message.isUser, 1);
        if (nextTurn < 0) {
          // A single oversize turn is explicitly refused rather than silently losing text.
          throw const FormatException('当前对话过长，无法保存到本机');
        }
        retained.removeRange(0, nextTurn);
        encoded = encode();
      }
      final prefs = await _preferences();
      if (!await prefs.setString(storageKey, encoded)) {
        throw StateError('无法保存本机对话');
      }
    });
  }

  Future<void> clear() => _queued(() async {
    final prefs = await _preferences();
    if (!await prefs.remove(storageKey)) throw StateError('无法清空本机对话');
  });
}
