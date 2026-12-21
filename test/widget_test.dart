import 'package:flutter/material.dart';
import 'package:dragonbone/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('home screen presents the pet and honest capability states', (
    tester,
  ) async {
    await tester.pumpWidget(const DragonboneApp());

    expect(find.text('龙骨'), findsWidgets);
    expect(find.text('启用悬浮桌宠'), findsOneWidget);
    expect(find.text('语音唤醒'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Root / Sui'), 240);
    expect(find.text('Linux 环境'), findsOneWidget);
    expect(find.text('Root / Sui'), findsOneWidget);
    expect(find.text('未授权'), findsOneWidget);
  });

  testWidgets('glass settings button opens grouped settings', (tester) async {
    await tester.pumpWidget(const DragonboneApp());

    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();

    expect(find.text('在线模型'), findsOneWidget);
    expect(find.text('人格与记忆'), findsOneWidget);
    expect(find.text('未配置'), findsOneWidget);
    expect(find.text('自动'), findsOneWidget);
    expect(find.text('亮色'), findsOneWidget);
    expect(find.text('暗色'), findsOneWidget);

    await tester.tap(find.text('暗色'));
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(find.byType(SettingsScreen))).brightness,
      Brightness.dark,
    );

    await tester.scrollUntilVisible(find.text('关于'), 220);
    expect(find.text('关于'), findsOneWidget);
  });
}
