import 'package:dragonbone/extensions/harness_hosts.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const channel = MethodChannel('com.longu.ll/harness');
  final calls = <MethodCall>[];
  Future<void> open(WidgetTester tester) async {
    calls.clear();
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'remote') throw PlatformException(code: 'unavailable');
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(const MaterialApp(home: HarnessHostsScreen()));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
  }

  testWidgets('Go links only navigate on tap and never send data or retry', (
    tester,
  ) async {
    await open(tester);
    for (final title in ['插件市场与已安装', '本机引擎', '远程主机']) {
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
    }
    expect(calls.map((call) => call.method), ['plugins', 'engine', 'remote']);
    expect(calls.every((call) => call.arguments == null), isTrue);
    await tester.scrollUntilVisible(
      find.textContaining('无法打开 DSH Go'),
      160,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('无法打开 DSH Go'), findsOneWidget);
  });

  testWidgets('web handoff accepts bare roots only', (tester) async {
    await open(tester);
    final button = find.text('在浏览器打开');
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    for (final address in [
      'https://example.org/?x',
      'http://example.org',
      'https://a@example.org/',
      'https://example.org/#abc',
      'https://example.org/path',
      'https://example.org:99999',
    ]) {
      await tester.enterText(find.byType(TextField), address);
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
    }
    await tester.enterText(find.byType(TextField), 'https://example.org/');
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(calls.single.method, 'web');
    expect(calls.single.arguments, 'https://example.org/');
  });

  testWidgets(
    'built-in market browses locally then hands off a listed source',
    (tester) async {
      await open(tester);
      await tester.tap(find.text('内置插件市场'));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      await tester.enterText(find.byType(TextField), 'yetone/magpie');
      await tester.pumpAndSettle();
      expect(find.text('Magpie'), findsOneWidget);
      final source = find.text('查看来源 · GitHub');
      await tester.ensureVisible(source);
      await tester.tap(source);
      await tester.pumpAndSettle();
      expect(calls.single.method, 'marketLink');
      expect(calls.single.arguments, 'https://github.com/yetone/magpie');
    },
  );
}
