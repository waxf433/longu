import 'dart:convert';

import 'package:dragonbone/chat/chat_history_store.dart';
import 'package:dragonbone/chat/chat_session_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('migrates the legacy history into one independent session', () async {
    SharedPreferences.setMockInitialValues({
      ChatHistoryStore.storageKey: jsonEncode({
        'version': 1,
        'messages': [
          {
            'text': '旧问题',
            'isUser': true,
            'interrupted': false,
            'imageCount': 0,
          },
          {
            'text': '旧回答',
            'isUser': false,
            'interrupted': true,
            'imageCount': 0,
          },
        ],
      }),
    });
    final snapshot = await const ChatSessionStore().load();
    expect(snapshot.sessions, hasLength(1));
    expect(snapshot.current!.messages.last.interrupted, isTrue);
    expect(snapshot.current!.title, '旧问题');
    expect(
      (await SharedPreferences.getInstance()).getString(
        ChatSessionStore.storageKey,
      ),
      contains('"version":2'),
    );
    expect(
      (await SharedPreferences.getInstance()).getString(
        ChatHistoryStore.storageKey,
      ),
      isNull,
    );
  });

  test('sessions keep messages and model bindings isolated', () async {
    const store = ChatSessionStore();
    final first = await store.create(profileId: 'one', model: 'alpha');
    await store.saveSession(
      first.copyWith(
        messages: const [ChatHistoryMessage(text: '甲', isUser: true)],
      ),
    );
    final second = await store.create(profileId: 'two', model: 'beta');
    await store.saveSession(
      second.copyWith(
        messages: const [ChatHistoryMessage(text: '乙', isUser: true)],
      ),
    );
    await store.select(first.id);
    final snapshot = await store.load();
    expect(snapshot.currentId, first.id);
    expect(
      snapshot.sessions.where((s) => s.id == first.id).single.model,
      'alpha',
    );
    expect(
      snapshot.sessions
          .where((s) => s.id == first.id)
          .single
          .messages
          .single
          .text,
      '甲',
    );
    expect(
      snapshot.sessions.where((s) => s.id == second.id).single.model,
      'beta',
    );
    expect(
      snapshot.sessions
          .where((s) => s.id == second.id)
          .single
          .messages
          .single
          .text,
      '乙',
    );
  });

  test('saving a failed migration leaves the legacy key intact', () async {
    SharedPreferences.setMockInitialValues({
      ChatHistoryStore.storageKey: '{broken',
    });
    final snapshot = await const ChatSessionStore().load();
    expect(snapshot.recovered, isTrue);
    expect(
      (await SharedPreferences.getInstance()).getString(
        ChatHistoryStore.storageKey,
      ),
      '{broken',
    );
  });
}
