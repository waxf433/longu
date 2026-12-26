import 'dart:async';

import 'package:dragonbone/models/model_catalog.dart';
import 'package:dragonbone/models/model_profile_store.dart';
import 'package:dragonbone/home/runtime_dashboard.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

const _profile = ModelProfile(
  id: 'test',
  label: '测试渠道',
  protocol: 'openai',
  endpoint: 'https://user:password@api.example/v1?token=secret',
  model: 'test-model',
);

Map<String, dynamic> _metrics(int elapsed, int cpu) => {
  'pssKb': 153600,
  'cpuTimeMs': cpu,
  'elapsedMs': elapsed,
  'processors': 8,
  'uptimeMs': elapsed,
};

Widget _app(RuntimeDashboard dashboard, {double scale = 1}) => MaterialApp(
  home: Scaffold(
    body: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale)),
      child: SingleChildScrollView(
        child: Padding(padding: const EdgeInsets.all(16), child: dashboard),
      ),
    ),
  ),
);

Future<void> _flush(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

void main() {
  testWidgets('samples every 3 seconds with a single-core CPU baseline', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      _app(
        RuntimeDashboard(
          runtimeLoader: () async =>
              ++calls == 1 ? _metrics(10000, 1000) : _metrics(13000, 5500),
          profileLoader: () async => null,
        ),
      ),
    );
    await _flush(tester);
    expect(calls, 1);
    expect(find.text('150.0 MiB'), findsOneWidget);
    expect(find.text('采样中…'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 2999));
    expect(calls, 1);
    await tester.pump(const Duration(milliseconds: 1));
    await _flush(tester);
    expect(calls, 2);
    expect(find.text('150.0%'), findsOneWidget);
    expect(find.textContaining('单核基准'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('background stops sampling and discards pending CPU baseline', (
    tester,
  ) async {
    var calls = 0;
    final lateSample = Completer<Map<String, dynamic>?>();
    await tester.pumpWidget(
      _app(
        RuntimeDashboard(
          runtimeLoader: () {
            calls++;
            return calls == 2
                ? lateSample.future
                : Future.value(_metrics(calls * 3000, calls * 1000));
          },
          profileLoader: () async => null,
        ),
      ),
    );
    await _flush(tester);
    await tester.pump(const Duration(seconds: 3));
    expect(calls, 2);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    lateSample.complete(_metrics(6000, 5000));
    await _flush(tester);
    await tester.pump(const Duration(seconds: 9));
    expect(calls, 2);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _flush(tester);
    expect(calls, 3);
    expect(find.text('采样中…'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'configured profile is unchecked and displays only endpoint host',
    (tester) async {
      var keyReads = 0;
      var requests = 0;
      await tester.pumpWidget(
        _app(
          RuntimeDashboard(
            runtimeLoader: () async => _metrics(3000, 200),
            profileLoader: () async => _profile,
            keyLoader: (_) async {
              keyReads++;
              return 'secret';
            },
            catalogLoader: (_, _, _) async {
              requests++;
              return const [AvailableModel(id: 'test-model')];
            },
          ),
        ),
      );
      await _flush(tester);
      expect(find.text('已配置 · 尚未检查'), findsOneWidget);
      expect(find.text('api.example'), findsOneWidget);
      expect(find.textContaining('password'), findsNothing);
      expect(find.textContaining('secret'), findsNothing);
      expect(keyReads, 0);
      expect(requests, 0);
      expect(find.text('尚未读取到 Linux 环境状态'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('manual catalogue check reports scope and a timestamp', (
    tester,
  ) async {
    var requests = 0;
    var keys = 0;
    final profile = _profile.copyWith(endpoint: 'https://api.example/v1');
    await tester.pumpWidget(
      _app(
        RuntimeDashboard(
          runtimeLoader: () async => _metrics(3000, 200),
          profileLoader: () async => profile,
          keyLoader: (id) async {
            expect(id, 'test');
            keys++;
            return 'private-key';
          },
          catalogLoader: (snapshot, key, _) async {
            expect(snapshot, profile);
            expect(key, 'private-key');
            requests++;
            return const [AvailableModel(id: 'test-model')];
          },
        ),
      ),
    );
    await _flush(tester);
    await tester.ensureVisible(find.text('检查连接'));
    await tester.tap(find.text('检查连接'));
    await _flush(tester);
    expect(keys, 1);
    expect(requests, 1);
    expect(find.textContaining('服务可达 · 模型目录返回 1 个'), findsOneWidget);
    expect(find.textContaining('未验证推理'), findsOneWidget);
    expect(find.textContaining(RegExp(r'检查时间 \d\d:\d\d:\d\d')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('configuration change ignores an old manual check result', (
    tester,
  ) async {
    var profile = _profile.copyWith(endpoint: 'https://api.example/v1');
    final response = Completer<List<AvailableModel>>();
    await tester.pumpWidget(
      _app(
        RuntimeDashboard(
          runtimeLoader: () async => _metrics(3000, 200),
          profileLoader: () async => profile,
          keyLoader: (_) async => 'key',
          catalogLoader: (_, _, _) => response.future,
        ),
      ),
    );
    await _flush(tester);
    await tester.ensureVisible(find.text('检查连接'));
    await tester.tap(find.text('检查连接'));
    await _flush(tester);
    expect(find.text('检查中…'), findsOneWidget);
    profile = profile.copyWith(model: 'new-model');
    await tester.pump(const Duration(seconds: 3));
    await _flush(tester);
    response.complete(const [AvailableModel(id: 'test-model')]);
    await _flush(tester);
    expect(find.text('已配置 · 尚未检查'), findsOneWidget);
    expect(find.text('new-model'), findsOneWidget);
    expect(find.textContaining('服务可达 ·'), findsNothing);
    expect(find.textContaining('检查时间'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a changed endpoint before tap does not use the stale host', (
    tester,
  ) async {
    var profile = _profile.copyWith(endpoint: 'https://old.example/v1');
    var reads = 0;
    await tester.pumpWidget(
      _app(
        RuntimeDashboard(
          runtimeLoader: () async => _metrics(1000, 200),
          profileLoader: () async => profile,
          keyLoader: (_) async {
            reads++;
            return 'test';
          },
          catalogLoader: (_, _, _) async =>
              throw const ModelCatalogException('denied', statusCode: 401),
        ),
      ),
    );
    await _flush(tester);
    profile = profile.copyWith(endpoint: 'https://new.example/v1');
    await tester.ensureVisible(find.text('检查连接'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('检查连接'));
    await tester.pumpAndSettle();
    expect(reads, 0);
    expect(find.text('new.example'), findsOneWidget);
    await tester.tap(find.text('检查连接'));
    await tester.pumpAndSettle();
    expect(reads, 1);
    expect(find.textContaining('HTTP 401'), findsOneWidget);
    expect(find.textContaining('服务可达'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('covered route stops platform sampling and resumes fresh', (
    tester,
  ) async {
    var calls = 0;
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: Scaffold(
          body: SingleChildScrollView(
            child: RuntimeDashboard(
              runtimeLoader: () async => _metrics(++calls * 3000, calls * 500),
              profileLoader: () async => null,
            ),
          ),
        ),
      ),
    );
    await _flush(tester);
    expect(calls, 1);
    unawaited(
      navigator.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('覆盖页面')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 6));
    expect(calls, 1);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await _flush(tester);
    expect(calls, greaterThan(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('missing runtime is unavailable rather than fabricated zero', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        RuntimeDashboard(
          runtimeLoader: () async => throw MissingPluginException(),
          profileLoader: () async => null,
        ),
      ),
    );
    await _flush(tester);
    expect(find.text('运行指标仅 Android 可用'), findsOneWidget);
    expect(find.text('0.0 MiB'), findsNothing);
    expect(find.text('0.0%'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('pending work does not reenter and dispose closes check client', (
    tester,
  ) async {
    var samples = 0;
    var checks = 0;
    final sample = Completer<Map<String, dynamic>?>();
    final response = Completer<List<AvailableModel>>();
    late http.Client client;
    await tester.pumpWidget(
      _app(
        RuntimeDashboard(
          runtimeLoader: () {
            samples++;
            return sample.future;
          },
          profileLoader: () async =>
              _profile.copyWith(endpoint: 'https://api.example/v1'),
          keyLoader: (_) async => 'key',
          catalogLoader: (_, _, requestClient) {
            checks++;
            client = requestClient;
            return response.future;
          },
        ),
      ),
    );
    await _flush(tester);
    await tester.pump(const Duration(seconds: 9));
    expect(samples, 1);
    await tester.ensureVisible(find.text('检查连接'));
    await tester.tap(find.text('检查连接'));
    await _flush(tester);
    await tester.tap(find.text('检查连接'));
    await _flush(tester);
    expect(checks, 1);
    await tester.pumpWidget(const SizedBox());
    await expectLater(
      client.get(Uri.parse('https://api.example/v1/models')),
      throwsA(isA<http.ClientException>()),
    );
    sample.complete(_metrics(3000, 200));
    response.complete(const [AvailableModel(id: 'test-model')]);
    await _flush(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('360 wide with 1.8 text scale has no layout overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      _app(
        RuntimeDashboard(
          runtimeLoader: () async => _metrics(3000, 200),
          profileLoader: () async => _profile,
        ),
        scale: 1.8,
      ),
    );
    await _flush(tester);
    await tester.ensureVisible(find.text('尚未读取到 Linux 环境状态'));
    await _flush(tester);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
