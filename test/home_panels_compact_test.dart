import 'package:dragonbone/main.dart';
import 'package:dragonbone/pet_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final scenario in [
    (size: const Size(320, 568), scale: 2.5),
    (size: const Size(760, 360), scale: 2.0),
  ]) {
    testWidgets(
      'pet settings bar remains reachable at ${scenario.size}, text ${scenario.scale}',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        const channel = MethodChannel('com.longu.ll/pet');
        final calls = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              calls.add(call.method);
              if (call.method == 'canDrawOverlays') return false;
              if (call.method == 'consumePendingPetAction') return null;
              return <String, Object>{
                'enabled': false,
                'petPack': <String, Object>{
                  'name': '一只名字很长很长的月光小龙',
                },
              };
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null),
        );
        await tester.binding.setSurfaceSize(scenario.size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(scenario.scale),
              ),
              child: child!,
            ),
            home: HomeScreen(
              themeMode: ThemeMode.system,
              onThemeModeChanged: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.dragFrom(
          Offset(scenario.size.width / 2, scenario.size.height / 2),
          const Offset(150, 0),
        );
        await tester.pumpAndSettle();

        final drawer = find.byKey(const ValueKey('home-drawer'));
        final bar = find.byKey(const ValueKey('home-pet-settings'));
        final scrollable = find
            .descendant(of: drawer, matching: find.byType(Scrollable))
            .first;
        await tester.scrollUntilVisible(bar, 120, scrollable: scrollable);
        await tester.pumpAndSettle();
        expect(bar.hitTestable(), findsOneWidget);
        expect(tester.getSize(bar).height, lessThan(150));
        final barRect = tester.getRect(bar);
        final drawerRect = tester.getRect(drawer);
        expect(barRect.left, greaterThan(drawerRect.left));
        expect(barRect.right, lessThan(drawerRect.right));
        expect(tester.takeException(), isNull);
        await tester.tap(bar);
        await tester.pumpAndSettle();
        expect(find.byType(PetSettingsScreen), findsOneWidget);
        expect(calls, isNot(contains('interactWithPet')));
        expect(tester.takeException(), isNull);
      },
    );
  }
}
