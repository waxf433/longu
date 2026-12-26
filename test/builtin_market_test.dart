import 'dart:async';

import 'package:dragonbone/extensions/builtin_market.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('bundled entries support local bilingual search and typed filters', () {
    final all = BuiltinMarketCatalog.search('　 ');
    expect(all, hasLength(10));
    expect(all.map((entry) => entry.id).toSet(), hasLength(all.length));
    for (final type in MarketEntryType.values) {
      final matching = BuiltinMarketCatalog.search('', type: type);
      expect(matching, isNotEmpty);
      expect(matching.every((entry) => entry.type == type), isTrue);
    }
    expect(
      BuiltinMarketCatalog.search('dsh-island　费用').single.id,
      'dsh-island-go',
    );
    expect(
      BuiltinMarketCatalog.search('MAGPIE 网关').single.type,
      MarketEntryType.external,
    );
    expect(
      BuiltinMarketCatalog.search('无障碍 Vercel').single.type,
      MarketEntryType.skill,
    );
    expect(
      BuiltinMarketCatalog.search('GITHUB issue').single.type,
      MarketEntryType.mcp,
    );
    expect(
      BuiltinMarketCatalog.search('Context7', type: MarketEntryType.skill),
      isEmpty,
    );
    expect(BuiltinMarketCatalog.search('not in this catalog'), isEmpty);
  });

  test('only exact bundled HTTPS documentation URLs pass validation', () {
    final bundled = [
      BuiltinMarketCatalog.upstreamSource,
      BuiltinMarketCatalog.webDirectory,
      for (final entry in BuiltinMarketCatalog.entries) entry.source,
    ];
    for (final url in bundled) {
      final uri = BuiltinMarketCatalog.approvedExternalDestination(url);
      expect(uri?.toString(), url);
    }
    const repo = 'https://github.com/yetone/magpie';
    for (final url in [
      'http://github.com/yetone/magpie',
      'https://github.com:443/yetone/magpie',
      'https://github.com:8080/yetone/magpie',
      'https://GitHub.com/yetone/magpie',
      'https://github.com./yetone/magpie',
      'https://github.com.evil.org/yetone/magpie',
      'https://github.com@evil.org/yetone/magpie',
      'https://user:password@github.com/yetone/magpie',
      'https://github.com/yetone/%6Dagpie',
      'https://github.com/yetone/other/../magpie',
      '$repo?next=https://example.org',
      '$repo#readme',
      '$repo/releases/latest',
      '$repo ',
      'https://github.com/unlisted/repo',
      'https://dsh-market-pro.com/other',
      'https://127.0.0.1:3080',
      'file:///etc/hosts',
      'javascript:alert(1)',
    ]) {
      expect(
        BuiltinMarketCatalog.approvedExternalDestination(url),
        isNull,
        reason: url,
      );
    }
  });

  testWidgets('browse, filter, search and clear locally without a handoff', (
    tester,
  ) async {
    final calls = <Uri>[];
    await _openPage(tester, (uri) async {
      calls.add(uri);
      return true;
    });
    expect(find.text('内置离线目录'), findsOneWidget);
    expect(find.text('本机目录 · 10 项'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'MCP'));
    await tester.pumpAndSettle();
    expect(find.text('本机目录 · 3 项'), findsOneWidget);
    expect(find.text('Context7'), findsOneWidget);
    expect(find.text('DSH Market Pro'), findsNothing);

    await tester.enterText(find.byType(TextField), 'vercel');
    await tester.pumpAndSettle();
    expect(find.text('本机目录 · 0 项'), findsOneWidget);
    expect(find.textContaining('没有匹配'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, '技能'));
    await tester.pumpAndSettle();
    expect(find.text('本机目录 · 2 项'), findsOneWidget);
    expect(find.text('Find Skills'), findsOneWidget);
    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pumpAndSettle();
    expect(find.text('本机目录 · 3 项'), findsOneWidget);
    expect(calls, isEmpty);
  });

  testWidgets(
    'repository handoff is explicit and single-flight; false is not retried',
    (tester) async {
      final calls = <Uri>[];
      final response = Completer<bool>();
      await _openPage(tester, (uri) {
        calls.add(uri);
        return response.future;
      });
      await tester.enterText(find.byType(TextField), 'Magpie');
      await tester.pumpAndSettle();
      expect(find.text('独立工具 · yetone/magpie'), findsOneWidget);
      expect(find.textContaining('独立网关工具'), findsOneWidget);
      expect(calls, isEmpty);
      final link = find.text('查看来源 · GitHub');
      await tester.ensureVisible(link);
      await tester.tap(link);
      await tester.pump();
      await tester.tap(link);
      await tester.pump();
      expect(calls, [Uri.parse('https://github.com/yetone/magpie')]);
      response.complete(false);
      await tester.pumpAndSettle();
      expect(find.text('未能打开外部页面。'), findsOneWidget);
      expect(calls, hasLength(1));
    },
  );

  testWidgets(
    'provenance pin and upstream website are separate explicit handoffs',
    (tester) async {
      final calls = <Uri>[];
      await _openPage(tester, (uri) async {
        calls.add(uri);
        return true;
      });
      await tester.enterText(find.byType(TextField), 'no matches');
      await tester.pumpAndSettle();
      expect(
        find.textContaining(BuiltinMarketCatalog.upstreamCommit),
        findsOneWidget,
      );
      expect(calls, isEmpty);
      for (final label in ['查看参考提交', '打开上游网站']) {
        final link = find.text(label);
        await tester.ensureVisible(link);
        await tester.tap(link);
        await tester.pumpAndSettle();
      }
      expect(calls.map((uri) => uri.toString()), [
        BuiltinMarketCatalog.upstreamSource,
        BuiltinMarketCatalog.webDirectory,
      ]);
    },
  );

  testWidgets(
    'callback exception gets a generic notice without a retry or leak',
    (tester) async {
      var count = 0;
      await _openPage(tester, (_) async {
        count++;
        throw StateError('external callback details');
      });
      await tester.enterText(find.byType(TextField), 'island');
      await tester.pumpAndSettle();
      final link = find.text('查看来源 · GitHub');
      await tester.ensureVisible(link);
      await tester.tap(link);
      await tester.pumpAndSettle();
      expect(count, 1);
      expect(find.text('未能打开外部页面。'), findsOneWidget);
      expect(find.textContaining('external callback details'), findsNothing);
    },
  );

  testWidgets('filters and catalog remain usable on a narrow enlarged screen', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _openPage(tester, (_) async => false, scale: 1.8);
    final filter = find.widgetWithText(ChoiceChip, '独立工具');
    await tester.ensureVisible(filter);
    await tester.tap(filter);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Magpie'),
      140,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Magpie'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _openPage(
  WidgetTester tester,
  Future<bool> Function(Uri) openExternal, {
  double scale = 1,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: BuiltinMarketPage(openExternal: openExternal),
    ),
  );
  await tester.pumpAndSettle();
}
