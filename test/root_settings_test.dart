import 'dart:async';

import 'package:dragonbone/root_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _environment = RootEnvironment(
  androidRelease: '15',
  sdkInt: 35,
  abis: ['arm64-v8a', 'armeabi-v7a'],
  kernel: '5.15.123',
  appUid: 10234,
  managers: [
    RootManagerInfo(
      id: 'kernelsu',
      name: 'KernelSU',
      packageName: 'me.weishu.kernelsu',
      installed: true,
      version: '1.0.7',
    ),
    RootManagerInfo(
      id: 'magisk',
      name: 'Magisk',
      packageName: 'com.topjohnwu.magisk',
      installed: false,
    ),
  ],
  probeCommand: rootProbeCommand,
  probeTimeoutMs: 60000,
);

const _granted = RootProbeResult(
  status: RootProbeStatus.granted,
  command: rootProbeCommand,
  uid: 0,
  machine: 'aarch64',
  exitCode: 0,
  output: '0\naarch64',
  message: '已获得 Root，固定只读检查返回 UID 0。',
);

const _timeout = RootProbeResult(
  status: RootProbeStatus.timeout,
  command: rootProbeCommand,
  message: '等待 Root 授权超时，结果未知。请先在 Root 管理器查看授权提示，确认后再手动重试；不会自动重试。',
);

class _FakeBridge extends RootBridge {
  _FakeBridge({
    RootEnvironment? environment,
    RootProbeResult? probe,
    this.environmentError,
    this.probeError,
  }) : environment = environment ?? _environment,
       probe = probe ?? _granted;

  RootEnvironment environment;
  RootProbeResult probe;
  Object? environmentError;
  Object? probeError;
  Completer<RootProbeResult>? completer;
  int environmentCalls = 0;
  int probeCalls = 0;

  @override
  Future<RootEnvironment> getEnvironment() async {
    environmentCalls++;
    if (environmentError != null) throw environmentError!;
    return environment;
  }

  @override
  Future<RootProbeResult> probeRootIdentity() async {
    probeCalls++;
    if (probeError != null) throw probeError!;
    if (completer != null) return completer!.future;
    return probe;
  }
}

Future<void> _openProbeDialog(WidgetTester tester) async {
  final button = find.widgetWithText(FilledButton, '检查 Root 授权');
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
}

Future<void> _confirmProbe(WidgetTester tester) async {
  final confirm = find.widgetWithText(FilledButton, '继续检查');
  await tester.ensureVisible(confirm);
  await tester.pumpAndSettle();
  await tester.tap(confirm);
  await tester.pumpAndSettle();
}

void main() {
  test('root environment and probe result parse native maps safely', () {
    final environment = RootEnvironment.fromMap({
      'androidRelease': '15',
      'sdkInt': 35,
      'abis': ['arm64-v8a'],
      'kernel': '5.15.123',
      'appUid': 10234,
      'managers': [
        {
          'id': 'kernelsu',
          'name': 'KernelSU',
          'packageName': 'me.weishu.kernelsu',
          'installed': true,
          'version': '1.0.7',
        },
      ],
      'probeCommand': rootProbeCommand,
      'probeTimeoutMs': 60000,
    });
    expect(environment.androidRelease, '15');
    expect(environment.abis, ['arm64-v8a']);
    expect(environment.managers.single.installed, isTrue);
    expect(environment.managers.single.version, '1.0.7');
    expect(environment.probeCommand, rootProbeCommand);

    final granted = RootProbeResult.fromMap({
      'status': 'granted',
      'uid': 0,
      'machine': 'aarch64',
      'exitCode': 0,
      'output': '0\naarch64',
      'message': '已获得 Root',
    });
    expect(granted.status, RootProbeStatus.granted);
    expect(granted.label, '已获得 Root');
    expect(granted.uid, 0);

    final unknown = RootProbeResult.fromMap({'status': 'unexpected'});
    expect(unknown.status, RootProbeStatus.error);
    expect(unknown.uid, isNull);
    expect(unknown.command, rootProbeCommand);

    final timeout = RootProbeResult.fromMap({'status': 'timeout'});
    expect(timeout.status, RootProbeStatus.timeout);
    expect(timeout.label, '结果未知（超时）');
  });

  testWidgets(
    'environment loads without root and probe requires confirmation',
    (tester) async {
      final bridge = _FakeBridge();
      await tester.pumpWidget(
        MaterialApp(home: RootSettingsScreen(bridge: bridge)),
      );
      await tester.pumpAndSettle();
      expect(bridge.environmentCalls, 1);
      expect(bridge.probeCalls, 0);
      expect(find.text('KernelSU 1.0.7'), findsOneWidget);
      expect(find.text('me.weishu.kernelsu'), findsOneWidget);
      expect(find.text('已安装'), findsOneWidget);
      expect(find.text('未检测到'), findsOneWidget);
      expect(find.text('未检查'), findsOneWidget);
      expect(find.text(rootProbeCommand), findsNothing);

      await _openProbeDialog(tester);
      expect(bridge.probeCalls, 0);
      expect(find.text(rootProbeCommand), findsOneWidget);
      expect(find.textContaining('不会读取或修改文件'), findsOneWidget);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(bridge.probeCalls, 0);
      expect(find.text(rootProbeCommand), findsNothing);

      await _openProbeDialog(tester);
      await _confirmProbe(tester);
      expect(bridge.probeCalls, 1);
      expect(find.text('已获得 Root'), findsOneWidget);
      expect(find.text('aarch64'), findsOneWidget);
      expect(find.text('UID'), findsOneWidget);
    },
  );

  testWidgets('timeout is shown as unknown and never retried automatically', (
    tester,
  ) async {
    final bridge = _FakeBridge(probe: _timeout);
    await tester.pumpWidget(
      MaterialApp(home: RootSettingsScreen(bridge: bridge)),
    );
    await tester.pumpAndSettle();
    await _openProbeDialog(tester);
    await _confirmProbe(tester);
    expect(bridge.probeCalls, 1);
    expect(find.text('结果未知（超时）'), findsOneWidget);
    expect(find.textContaining('结果未知'), findsWidgets);
    await tester.pump(const Duration(seconds: 65));
    await tester.pumpAndSettle();
    expect(bridge.probeCalls, 1);
  });

  testWidgets('missing native channel explains and disables probing', (
    tester,
  ) async {
    final bridge = _FakeBridge(environmentError: MissingPluginException());
    await tester.pumpWidget(
      MaterialApp(home: RootSettingsScreen(bridge: bridge)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Root 检测需要在 Android 应用中使用。'), findsOneWidget);
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '检查 Root 授权'),
    );
    expect(button.onPressed, isNull);
    expect(bridge.probeCalls, 0);
  });

  testWidgets('probing state disables the action until the result arrives', (
    tester,
  ) async {
    final bridge = _FakeBridge();
    bridge.completer = Completer<RootProbeResult>();
    await tester.pumpWidget(
      MaterialApp(home: RootSettingsScreen(bridge: bridge)),
    );
    await tester.pumpAndSettle();
    await _openProbeDialog(tester);
    await _confirmProbe(tester);
    expect(bridge.probeCalls, 1);
    expect(find.text('等待 Root 授权…'), findsOneWidget);
    expect(find.text('等待授权'), findsOneWidget);
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '等待 Root 授权…'),
    );
    expect(button.onPressed, isNull);
    bridge.completer!.complete(_granted);
    await tester.pumpAndSettle();
    expect(find.text('已获得 Root'), findsOneWidget);
  });

  testWidgets('busy platform error does not retry and stays visible', (
    tester,
  ) async {
    final bridge = _FakeBridge(
      probeError: PlatformException(code: 'probe_busy'),
    );
    await tester.pumpWidget(
      MaterialApp(home: RootSettingsScreen(bridge: bridge)),
    );
    await tester.pumpAndSettle();
    await _openProbeDialog(tester);
    await _confirmProbe(tester);
    expect(bridge.probeCalls, 1);
    expect(find.textContaining('已有 Root 检查正在进行'), findsOneWidget);
    expect(find.text('未检查'), findsOneWidget);
  });

  testWidgets('narrow large-text root page has no overflow', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final bridge = _FakeBridge();
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.8)),
          child: child!,
        ),
        home: RootSettingsScreen(bridge: bridge),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
