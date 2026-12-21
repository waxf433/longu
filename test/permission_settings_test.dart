import 'package:dragonbone/permission_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.longu.ll/pet');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  testWidgets(
    'permission only opens on explicit action and refresh reads actual grant',
    (tester) async {
      var allowed = false;
      var starts = 0;
      var opens = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'canDrawOverlays':
            return allowed;
          case 'openOverlayPermission':
            opens++;
            return null;
          case 'startFloatingPet':
            starts++;
            return true;
        }
        return null;
      });
      await tester.pumpWidget(
        const MaterialApp(home: PermissionSettingsScreen()),
      );
      await tester.pumpAndSettle();
      expect(find.text('未授权'), findsOneWidget);
      expect(opens, 0);
      expect(starts, 0);
      await tester.tap(find.text('开启悬浮窗权限'));
      await tester.pumpAndSettle();
      expect(opens, 1);
      expect(find.text('未授权'), findsOneWidget);
      expect(starts, 0);
      allowed = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('已授权'), findsOneWidget);
      expect(starts, 1);
      expect(opens, 1);
    },
  );

  testWidgets('remembered off is respected and large text has no overflow', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'pet.autoShow': false});
    var starts = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'canDrawOverlays') return true;
      if (call.method == 'startFloatingPet') {
        starts++;
        return true;
      }
      return null;
    });
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.8)),
          child: child!,
        ),
        home: const PermissionSettingsScreen(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('已授权'), findsOneWidget);
    expect(starts, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('missing platform reports unavailable and cannot open settings', (
    tester,
  ) async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw MissingPluginException(),
    );
    await tester.pumpWidget(
      const MaterialApp(home: PermissionSettingsScreen()),
    );
    await tester.pumpAndSettle();
    expect(find.text('权限管理需要在 Android 应用中使用。'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '开启悬浮窗权限'))
          .onPressed,
      isNull,
    );
    expect(tester.takeException(), isNull);
  });
}
