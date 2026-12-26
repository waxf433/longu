import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import 'chat_history_store.dart';

/// A persisted, independent Dragonbone conversation.
class ChatSession {
  const ChatSession({
    required this.id,
    required this.title,
    required this.messages,
    this.profileId,
    this.model,
    this.updatedAt = 0,
  });

  final String id;
  final String title;
  final List<ChatHistoryMessage> messages;
  final String? profileId;
  final String? model;
  final int updatedAt;

  ChatSession copyWith({
    String? title,
    List<ChatHistoryMessage>? messages,
    String? profileId,
    String? model,
    int? updatedAt,
    bool clearModel = false,
  }) => ChatSession(
    id: id,
    title: title ?? this.title,
    messages: messages ?? this.messages,
    profileId: profileId ?? this.profileId,
    model: clearModel ? null : model ?? this.model,
    updatedAt: updatedAt ?? this.updatedAt,
  );
}

class ChatSessionSnapshot {
  const ChatSessionSnapshot({
    this.sessions = const [],
    this.currentId,
    this.recovered = false,
  });

  final List<ChatSession> sessions;
  final String? currentId;
  final bool recovered;

  ChatSession? get current =>
      sessions.where((session) => session.id == currentId).firstOrNull;
}

/// Stores multiple independent conversations in one versioned preference.
/// The legacy single-history key is only read during first migration and is
/// never removed, so a failed v2 write cannot destroy an existing conversation.
class ChatSessionStore {
  const ChatSessionStore({this.preferences});

  static const storageKey = 'chat.sessions.v2';
  static const _teamPrefix = 'chat.team.v1.';
  static const maxTeamBytes = 512 * 1024;
  static const legacyKey = ChatHistoryStore.storageKey;
  static const maxSessions = 50;
  static const maxBytes = 2 * 1024 * 1024;
  static const maxMessages = ChatHistoryStore.maxMessages;
  static Future<void>? _tail;

  final Future<SharedPreferences> Function()? preferences;

  Future<SharedPreferences> _preferences() =>
      preferences?.call() ?? SharedPreferences.getInstance();

  Future<T> _queued<T>(Future<T> Function() action) {
    final result = (_tail ?? Future<void>.value()).then((_) => action());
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

  Future<ChatSessionSnapshot> load() => _queued(() async {
    final prefs = await _preferences();
    final raw = prefs.getString(storageKey);
    if (raw != null) return _decode(raw);
    final legacy = await _loadLegacy(prefs);
    if (legacy == null) return const ChatSessionSnapshot();
    final now = DateTime.now().millisecondsSinceEpoch;
    final session = ChatSession(
      id: _id(),
      title: _title(legacy.messages),
      messages: legacy.messages,
      updatedAt: now,
    );
    final snapshot = ChatSessionSnapshot(
      sessions: [session],
      currentId: session.id,
      recovered: legacy.recovered,
    );
    await _write(prefs, snapshot);
    if (!legacy.recovered) await prefs.remove(legacyKey);
    return snapshot;
  });

  Future<ChatHistorySnapshot?> _loadLegacy(SharedPreferences prefs) async {
    final raw = prefs.getString(legacyKey);
    if (raw == null) return null;
    if (utf8.encode(raw).length > ChatHistoryStore.maxBytes) {
      return const ChatHistorySnapshot(recovered: true);
    }
    try {
      final data = jsonDecode(raw);
      if (data is! Map || data['version'] != 1 || data['messages'] is! List) {
        return const ChatHistorySnapshot(recovered: true);
      }
      final items = data['messages'] as List;
      if (items.length > ChatHistoryStore.maxMessages) {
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
  }

  ChatSessionSnapshot _decode(String raw) {
    if (utf8.encode(raw).length > maxBytes) {
      return const ChatSessionSnapshot(recovered: true);
    }
    try {
      final data = jsonDecode(raw);
      if (data is! Map || data['version'] != 2 || data['sessions'] is! List) {
        return const ChatSessionSnapshot(recovered: true);
      }
      if ((data['sessions'] as List).length > maxSessions) {
        return const ChatSessionSnapshot(recovered: true);
      }
      final sessions = <ChatSession>[];
      for (final item in (data['sessions'] as List).take(maxSessions)) {
        if (item is! Map ||
            item['id'] is! String ||
            item['messages'] is! List) {
          return const ChatSessionSnapshot(recovered: true);
        }
        final messages = _decodeMessages(item['messages'] as List);
        if (messages == null) return const ChatSessionSnapshot(recovered: true);
        sessions.add(
          ChatSession(
            id: item['id'] as String,
            title:
                item['title'] is String && (item['title'] as String).isNotEmpty
                ? item['title'] as String
                : _title(messages),
            messages: List.unmodifiable(messages),
            profileId: item['profileId'] is String
                ? item['profileId'] as String
                : null,
            model: item['model'] is String ? item['model'] as String : null,
            updatedAt: item['updatedAt'] is int ? item['updatedAt'] as int : 0,
          ),
        );
      }
      if (sessions.isEmpty) return const ChatSessionSnapshot();
      final saved = data['currentSessionId'];
      final current = saved is String && sessions.any((s) => s.id == saved)
          ? saved
          : sessions.first.id;
      return ChatSessionSnapshot(
        sessions: List.unmodifiable(sessions),
        currentId: current,
      );
    } on FormatException {
      return const ChatSessionSnapshot(recovered: true);
    } on TypeError {
      return const ChatSessionSnapshot(recovered: true);
    }
  }

  List<ChatHistoryMessage>? _decodeMessages(List items) {
    if (items.length > maxMessages) return null;
    final result = <ChatHistoryMessage>[];
    for (final item in items) {
      if (item is! Map ||
          item['text'] is! String ||
          item['isUser'] is! bool ||
          item['interrupted'] is! bool ||
          item['imageCount'] is! int ||
          (item['imageCount'] as int) < 0 ||
          (item['imageCount'] as int) > 100) {
        return null;
      }
      result.add(
        ChatHistoryMessage(
          text: item['text'] as String,
          isUser: item['isUser'] as bool,
          interrupted: item['interrupted'] as bool,
          imageCount: item['imageCount'] as int,
        ),
      );
    }
    if (result.isNotEmpty && !result.first.isUser) return null;
    return result;
  }

  // Separate budgets: a long branch must never block the parent's next save.
  Future<Object?> loadTeam(String sessionId) => _queued(() async {
    final raw = (await _preferences()).getString('$_teamPrefix$sessionId');
    if (raw == null) return null;
    if (utf8.encode(raw).length > maxTeamBytes) {
      throw const FormatException('子代理记录过大');
    }
    return jsonDecode(raw);
  });

  Future<void> saveTeam(String sessionId, Map<String, Object>? data) =>
      _queued(() async {
        final prefs = await _preferences();
        final key = '$_teamPrefix$sessionId';
        if (data == null) {
          if (prefs.containsKey(key) && !await prefs.remove(key)) {
            throw StateError('无法清除子代理记录');
          }
          return;
        }
        final snapshot = await _loadQueued(prefs);
        if (!snapshot.sessions.any((s) => s.id == sessionId)) return;
        final raw = jsonEncode(data);
        if (utf8.encode(raw).length > maxTeamBytes ||
            !await prefs.setString(key, raw)) {
          throw StateError('无法保存子代理记录');
        }
      });

  Future<void> _write(
    SharedPreferences prefs,
    ChatSessionSnapshot snapshot,
  ) async {
    final sessions = snapshot.sessions.toList();
    if (sessions.length > maxSessions) {
      sessions.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    }
    final retained = sessions.take(maxSessions).toList();
    final encoded = jsonEncode({
      'version': 2,
      'currentSessionId': snapshot.currentId,
      'sessions': retained
          .map(
            (session) => {
              'id': session.id,
              'title': session.title,
              'updatedAt': session.updatedAt,
              if (session.profileId != null) 'profileId': session.profileId,
              if (session.model != null) 'model': session.model,
              'messages': _trimMessages(session.messages)
                  .map((message) => message.toJson())
                  .toList(),
            },
          )
          .toList(),
    });
    if (utf8.encode(encoded).length > maxBytes) {
      throw const FormatException('本机会话总量过大，无法保存');
    }
    if (!await prefs.setString(storageKey, encoded)) {
      throw StateError('无法保存本机会话');
    }
    for (final removed in sessions.skip(maxSessions)) {
      await prefs.remove('$_teamPrefix${removed.id}');
    }
  }

  List<ChatHistoryMessage> _trimMessages(List<ChatHistoryMessage> source) {
    final messages = List<ChatHistoryMessage>.of(source);
    while (messages.isNotEmpty && !messages.first.isUser) {
      messages.removeAt(0);
    }
    String encode() =>
        jsonEncode(messages.map((item) => item.toJson()).toList());
    while (messages.length > maxMessages ||
        utf8.encode(encode()).length > ChatHistoryStore.maxBytes) {
      final nextTurn = messages.indexWhere((message) => message.isUser, 1);
      if (nextTurn < 0) {
        throw const FormatException('当前会话过长，无法保存到本机');
      }
      messages.removeRange(0, nextTurn);
    }
    return messages;
  }

  Future<ChatSession> create({String? profileId, String? model}) =>
      _queued(() async {
        final prefs = await _preferences();
        final snapshot = await _loadQueued(prefs);
        final session = ChatSession(
          id: _id(),
          title: '新对话',
          messages: const [],
          profileId: profileId,
          model: model,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        );
        await _write(
          prefs,
          ChatSessionSnapshot(
            sessions: [...snapshot.sessions, session],
            currentId: session.id,
          ),
        );
        return session;
      });

  Future<ChatSessionSnapshot> _loadQueued(SharedPreferences prefs) async {
    final raw = prefs.getString(storageKey);
    if (raw != null) return _decode(raw);
    final legacy = await _loadLegacy(prefs);
    if (legacy == null) return const ChatSessionSnapshot();
    final migrated = ChatSession(
      id: _id(),
      title: _title(legacy.messages),
      messages: legacy.messages,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    final result = ChatSessionSnapshot(
      sessions: [migrated],
      currentId: migrated.id,
      recovered: legacy.recovered,
    );
    await _write(prefs, result);
    if (!legacy.recovered) await prefs.remove(legacyKey);
    return result;
  }

  Future<void> saveSession(ChatSession session) => _queued(() async {
    final prefs = await _preferences();
    final snapshot = await _loadQueued(prefs);
    final updated = session.copyWith(
      title: session.title == '新对话' ? _title(session.messages) : session.title,
      messages: List.unmodifiable(session.messages),
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    final sessions = [...snapshot.sessions];
    final index = sessions.indexWhere((item) => item.id == session.id);
    if (index < 0) {
      sessions.add(updated);
    } else {
      sessions[index] = updated;
    }
    await _write(
      prefs,
      ChatSessionSnapshot(
        sessions: sessions,
        currentId: snapshot.currentId ?? session.id,
      ),
    );
  });

  Future<void> select(String id) => _queued(() async {
    final prefs = await _preferences();
    final snapshot = await _loadQueued(prefs);
    if (!snapshot.sessions.any((session) => session.id == id)) return;
    await _write(
      prefs,
      ChatSessionSnapshot(sessions: snapshot.sessions, currentId: id),
    );
  });

  static String _id() =>
      '${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(1 << 20)}';

  static String _title(List<ChatHistoryMessage> messages) {
    final text = messages
        .firstWhere(
          (m) => m.isUser && m.text.trim().isNotEmpty,
          orElse: () => const ChatHistoryMessage(text: '新对话', isUser: true),
        )
        .text;
    final compact = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return compact.isEmpty
        ? '新对话'
        : compact.length > 24
        ? '${compact.substring(0, 24)}…'
        : compact;
  }
}
