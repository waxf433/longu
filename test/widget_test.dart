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
    expect(find.text('Linux 环境'), findsOneWidget);
    expect(find.text('Root / Sui'), findsOneWidget);
    expect(find.text('未授权'), findsOneWidget);
  });
}
