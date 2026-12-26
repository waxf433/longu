import 'package:dragonbone/pet/pet_learning_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const channel = MethodChannel('test/pet_learning');
  testWidgets('learning is opt-in, and clearance always needs confirmation', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    var enabled = false;
    var learned = false;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'setPetLearningEnabled':
          enabled = call.arguments as bool;
          if (!enabled) learned = false;
        case 'resetPetLearning':
          learned = false;
      }
      return {
        'enabled': enabled,
        'hasLearned': learned,
        'preferredAction': learned ? 'play' : '',
      };
    });

    Future<void> show(Object token) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PetLearningCard(channel: channel, refreshToken: token),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await show(1);
    expect(calls, ['petLearningState']);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    await tap(find.byType(Switch));
    expect(enabled, isTrue);
    expect(find.text('还没有形成稳定偏好'), findsOneWidget);

    learned = true;
    await show(2);
    expect(find.text('更爱玩耍：平时稍多跳动'), findsOneWidget);
    await tap(find.text('清除学习记录'));
    await tap(find.text('取消'));
    expect(learned, isTrue);
    expect(calls, isNot(contains('resetPetLearning')));
    await tap(find.text('清除学习记录'));
    await tap(find.text('确认清除'));
    expect(enabled, isTrue);
    expect(learned, isFalse);

    await tap(find.byType(Switch));
    expect(enabled, isTrue);
    await tap(find.text('确认清除'));
    expect(enabled, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a missing Android channel cannot enable learning', (
    tester,
  ) async {
    const unavailable = MethodChannel('test/pet_learning_unavailable');
    final messenger = tester.binding.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(unavailable, null));
    messenger.setMockMethodCallHandler(unavailable, (_) async {
      throw MissingPluginException('Not implemented');
    });
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: PetLearningCard(channel: unavailable)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('当前环境不支持本机学习。'), findsOneWidget);
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).onChanged,
      isNull,
    );
  });
}
