import 'package:dragonbone/chat/builtin_island.dart';
import 'package:dragonbone/chat/chat_call_ui.dart';
import 'package:dragonbone/chat/chat_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'same request replaces usage; separate requests sum reported fields',
    () {
      final trace = CallTrace('the-requested-model', defaultChatPreferences);
      trace.beginRequest();
      trace.recordUsage(const ChatUsage(inputTokens: 3, totalTokens: 3));
      trace.recordUsage(
        const ChatUsage(inputTokens: 7, totalTokens: 9, cachedInputTokens: 2),
      );
      expect(trace.requestCount, 1);
      expect(trace.reportedRequests, 1);
      expect(trace.usage.totalTokens, 9);

      trace.beginRequest();
      expect(trace.reportedRequests, 1);
      expect(trace.usage.totalTokens, isNull);
      trace.recordUsage(
        const ChatUsage(inputTokens: 11, outputTokens: 2, totalTokens: 13),
      );
      expect(trace.requestCount, 2);
      expect(trace.reportedRequests, 2);
      expect(trace.usage.totalTokens, 22);
      expect(trace.usage.inputTokens, 18);
      expect(trace.usage.outputTokens, isNull);
      expect(trace.usage.cachedInputTokens, isNull);

      trace.beginRequest();
      trace.finish();
      expect(trace.requestCount, 3);
      expect(trace.reportedRequests, 2);
      expect(trace.usage.hasCounts, isFalse);
    },
  );

  testWidgets('strip shows actual state and summary updates while open', (
    tester,
  ) async {
    final trace = CallTrace('my-real-model', defaultChatPreferences)
      ..beginRequest();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: BuiltinIslandStrip(trace: trace)),
      ),
    );
    expect(find.text('请求进行中 · 用量未知 · my-real-model'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('builtin-island-strip')));
    await tester.pumpAndSettle();
    expect(find.text('用量摘要'), findsOneWidget);
    expect(find.text('0 / 1 次'), findsOneWidget);

    trace.markReplying();
    await tester.pump();
    expect(find.text('正在回复 · my-real-model'), findsOneWidget);
    trace.recordUsage(
      const ChatUsage(inputTokens: 12, outputTokens: 0, totalTokens: 12),
    );
    trace.endRequest();
    await tester.pump();
    expect(find.text('本轮处理中 · my-real-model'), findsOneWidget);
    trace.finish();
    await tester.pump();
    expect(find.text('最近请求 · my-real-model'), findsOneWidget);
    expect(find.text('1 / 1 次'), findsOneWidget);
    expect(find.text('12'), findsNWidgets(2));
    expect(find.text('0'), findsOneWidget);
    expect(find.text('未知'), findsNWidgets(3)); // No cache, context or price.
    expect(find.textContaining('¥'), findsNothing);
    expect(find.textContaining('%'), findsNothing);
  });

  testWidgets('long model and enlarged text remain usable on a narrow screen', (
    tester,
  ) async {
    final trace = CallTrace('namespace/${'a' * 200}', defaultChatPreferences)
      ..beginRequest()
      ..finish();
    await tester.binding.setSurfaceSize(const Size(280, 520));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.6)),
          child: child!,
        ),
        home: Scaffold(body: BuiltinIslandStrip(trace: trace)),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('builtin-island-strip')));
    await tester.pumpAndSettle();
    expect(find.text('用量摘要'), findsOneWidget);
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -600),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
