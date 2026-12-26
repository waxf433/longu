import 'package:dragonbone/chat/chat_bubbles.dart';
import 'package:dragonbone/chat/chat_call_ui.dart';
import 'package:dragonbone/chat/chat_client.dart';
import 'package:dragonbone/voice/voice_controller.dart' show SpeechPhase;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> show(WidgetTester tester, Widget bubble) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ListView(children: [bubble])),
      ),
    );
  }

  testWidgets('user images and selectable caption replace history hints', (
    tester,
  ) async {
    const image = ChatImage(
      mimeType: 'image/png',
      base64Data: 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4nGNgAAAAAgAB5SfUogAAAABJRU5ErkJggg==',
    );
    await show(
      tester,
      const ChatMessageBubble(
        isUser: true,
        images: [image, image],
        imageCount: 2,
        text: '看这两张图',
      ),
    );
    expect(find.byType(Image), findsNWidgets(2));
    expect(tester.getSize(find.byType(Image).first), const Size.square(88));
    expect(
      tester.widget<SelectableText>(find.byType(SelectableText)).data,
      '看这两张图',
    );
    expect(find.textContaining('图片未保存'), findsNothing);
    expect(find.text('恢复的图片不会重新发送'), findsNothing);
    expect(find.text('朗读'), findsNothing);
  });

  testWidgets('image-only history and blank replies have no speech action', (
    tester,
  ) async {
    await show(
      tester,
      const ChatMessageBubble(text: '', isUser: true, imageCount: 2),
    );
    expect(find.text('图片未保存（2 张）'), findsOneWidget);
    expect(find.text('恢复的图片不会重新发送'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(find.byType(SelectableText), findsNothing);
    await show(
      tester,
      ChatMessageBubble(text: '  \n ', isUser: false, onToggleSpeech: () {}),
    );
    expect(find.text('朗读'), findsNothing);
  });

  testWidgets('speech control follows the supplied phase and callback', (
    tester,
  ) async {
    var toggles = 0;
    await show(tester, const ChatMessageBubble(text: '回复', isUser: false));
    final button = find.ancestor(
      of: find.text('朗读'),
      matching: find.bySubtype<TextButton>(),
    );
    expect(tester.widget<TextButton>(button).onPressed, isNull);
    for (final (phase, label) in [
      (SpeechPhase.idle, '朗读'),
      (SpeechPhase.preparing, '准备朗读 · 停止'),
      (SpeechPhase.speaking, '正在朗读 · 停止'),
    ]) {
      await show(
        tester,
        ChatMessageBubble(
          text: '回复',
          isUser: false,
          speechPhase: phase,
          onToggleSpeech: () => toggles++,
        ),
      );
      final icon = phase == SpeechPhase.idle
          ? Icons.volume_up_outlined
          : Icons.stop_rounded;
      expect(find.byIcon(icon), findsOneWidget);
      final before = toggles;
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(toggles, before + 1);
      expect(find.text(label), findsOneWidget);
    }
  });

  testWidgets('details stay expanded for the same call but not the next', (
    tester,
  ) async {
    final trace = CallTrace('模型', defaultChatPreferences)..beginRequest();
    await show(
      tester,
      ChatMessageBubble(text: '正在', isUser: false, trace: trace),
    );
    await tester.tap(find.textContaining('正在回复'));
    await tester.pumpAndSettle();
    expect(find.textContaining('上下文：'), findsOneWidget);
    trace.finish();
    await show(
      tester,
      ChatMessageBubble(
        text: '正在生成的正文',
        isUser: false,
        trace: trace,
        interrupted: true,
        error: '断线',
      ),
    );
    expect(find.text('正在生成的正文'), findsOneWidget);
    expect(find.text('回复中断'), findsOneWidget);
    expect(find.text('断线'), findsOneWidget);
    expect(find.text('请求未完成'), findsNothing);
    expect(find.text('确认后重试'), findsNothing);
    await show(
      tester,
      ChatMessageBubble(
        text: '下一次',
        isUser: false,
        trace: CallTrace('模型', defaultChatPreferences)..finish(),
      ),
    );
    expect(find.textContaining('上下文：'), findsNothing);
    expect(find.text('回复中断'), findsNothing);
  });

  testWidgets(
    'a failed attempt shows the error and delegates retry only on tap',
    (tester) async {
      var retries = 0;
      final trace = CallTrace('模型', defaultChatPreferences)..finish();
      await show(
        tester,
        FailedAttemptBubble(
          trace: trace,
          error: '服务不可用',
          onRetry: () => retries++,
        ),
      );
      expect(find.text('请求未完成'), findsOneWidget);
      expect(find.text('服务不可用'), findsOneWidget);
      expect(find.text('朗读'), findsNothing);
      expect(find.byKey(ObjectKey(trace)), findsOneWidget);
      expect(retries, 0);
      await tester.tap(find.text('确认后重试'));
      await tester.pumpAndSettle();
      expect(retries, 1);
    },
  );
}
