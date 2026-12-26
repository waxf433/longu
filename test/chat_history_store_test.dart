import 'dart:convert';

import 'package:dragonbone/chat/chat_history_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  const store = ChatHistoryStore();

  test(
    'round trips text and interruption without attachments or credentials',
    () async {
      await store.save(const [
        ChatHistoryMessage(text: '你好', isUser: true, imageCount: 2),
        ChatHistoryMessage(text: '正在回答', isUser: false, interrupted: true),
      ]);
      final snapshot = await const ChatHistoryStore().load();
      expect(snapshot.recovered, isFalse);
      expect(snapshot.messages[0].imageCount, 2);
      expect(snapshot.messages[1].interrupted, isTrue);
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(ChatHistoryStore.storageKey)!;
      final message = (jsonDecode(raw)['messages'] as List).first as Map;
      expect(
        message.keys,
        unorderedEquals(['text', 'isUser', 'imageCount', 'interrupted']),
      );
    },
  );

  test('save then clear is ordered across store instances', () async {
    final saved = store.save(const [
      ChatHistoryMessage(text: '旧对话', isUser: true),
    ]);
    final cleared = const ChatHistoryStore().clear();
    await Future.wait([saved, cleared]);
    expect((await store.load()).messages, isEmpty);
  });

  test('takes a copy before queued persistence', () async {
    final list = [const ChatHistoryMessage(text: '保留', isUser: true)];
    final writing = store.save(list);
    list.clear();
    await writing;
    expect((await store.load()).messages.single.text, '保留');
  });

  test(
    'corrupt and unknown history recovers without mutating other data',
    () async {
      for (final raw in [
        '{broken',
        '{"version":2,"messages":[]}',
        '{"version":1,"messages":[{}]}',
      ]) {
        SharedPreferences.setMockInitialValues({
          ChatHistoryStore.storageKey: raw,
          'persona.name': '龙骨',
        });
        expect((await store.load()).recovered, isTrue);
        expect(
          (await SharedPreferences.getInstance()).getString('persona.name'),
          '龙骨',
        );
      }
    },
  );

  test(
    'retains complete most recent turns within count and byte limits',
    () async {
      final messages = <ChatHistoryMessage>[];
      for (var i = 0; i < 130; i++) {
        messages.add(
          ChatHistoryMessage(text: '$i ${'字' * 1000}', isUser: true),
        );
        messages.add(const ChatHistoryMessage(text: '回复', isUser: false));
      }
      await store.save(messages);
      final saved = (await store.load()).messages;
      expect(saved.length, lessThanOrEqualTo(200));
      expect(saved.first.isUser, isTrue);
      expect(saved.last.text, '回复');
      expect(saved[saved.length - 2].text, startsWith('129 '));
      final raw = (await SharedPreferences.getInstance()).getString(
        ChatHistoryStore.storageKey,
      )!;
      expect(
        utf8.encode(raw).length,
        lessThanOrEqualTo(ChatHistoryStore.maxBytes),
      );
    },
  );

  test('oversize single turn fails without destroying saved history', () async {
    await store.save(const [ChatHistoryMessage(text: '之前的对话', isUser: true)]);
    await expectLater(
      store.save([ChatHistoryMessage(text: '字' * 200000, isUser: true)]),
      throwsFormatException,
    );
    expect((await store.load()).messages.single.text, '之前的对话');
    await store.clear();
    expect((await store.load()).messages, isEmpty);
  });
}
