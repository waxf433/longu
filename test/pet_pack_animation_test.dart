import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dragonbone/pet/pet_pack_animation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4nGNgAAAAAgAB5SfUogAAAABJRU5ErkJggg==',
);

// Generate a real non-square PNG using the engine that also decodes it.
Future<Uint8List> _widePng() async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(const Color(0xff1e64c8), ui.BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(192, 96);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}

Map<String, Object?> _map({int frameCount = 2, int imageCount = 1}) => {
  'action': 'idle',
  'images': List.generate(imageCount, (_) => Uint8List.fromList([1])),
  'frames': List.generate(
    frameCount,
    (index) => {'image': index % imageCount, 'durationMs': 50},
  ),
  'totalFrames': frameCount,
  'truncated': false,
};

PetPackAnimation _animation(String action, {int duration = 100}) =>
    PetPackAnimation(
      action: action,
      images: [_png],
      frames: [
        PetPackAnimationFrame(image: 0, durationMs: duration),
        PetPackAnimationFrame(image: 0, durationMs: duration * 2),
      ],
      totalFrames: 2,
      truncated: false,
    );

Widget _screen({
  required Future<PetPackAnimation> Function(String, bool) load,
  Uint8List? fallbackBytes,
  Map<String, int> actions = const {'idle': 2, 'walk': 2, 'jump': 2},
  bool ticker = true,
  double scale = 1,
}) => MaterialApp(
  home: Builder(
    builder: (context) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(scale)),
      child: Scaffold(
        body: TickerMode(
          enabled: ticker,
          child: PetPackAnimationPreview(
            fallbackBytes: fallbackBytes ?? _png,
            actions: actions,
            load: load,
          ),
        ),
      ),
    ),
  ),
);

Future<void> _select(WidgetTester tester, String label) async {
  await tester.tap(find.byType(DropdownButtonFormField<String>));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

Future<void> _expectDecodedSize(
  ImageProvider provider,
  int width,
  int height,
) async {
  final stream = provider.resolve(ImageConfiguration.empty);
  final decoded = Completer<ImageInfo>();
  final listener = ImageStreamListener(
    (info, synchronousCall) => decoded.complete(info),
    onError: decoded.completeError,
  );
  stream.addListener(listener);
  try {
    final info = await decoded.future;
    expect(info.image.width, width);
    expect(info.image.height, height);
    info.dispose();
  } finally {
    stream.removeListener(listener);
  }
}

void main() {
  group('PetPackAnimation.fromMap', () {
    test('parses native bytes and accepts every advertised action', () {
      for (final action in [
        'idle',
        'walk',
        'jump',
        'fall',
        'climb',
        'fly',
        'drag',
        'pet',
        'feed',
        'play',
      ]) {
        final result = PetPackAnimation.fromMap(_map()..['action'] = action);
        expect(result.action, action);
        expect(result.images.single, [1]);
        expect(result.frames.first.image, 0);
        expect(result.frames.first.durationMs, 50);
        expect(result.totalFrames, 2);
        expect(result.truncated, isFalse);
        expect(() => result.frames.clear(), throwsUnsupportedError);
      }
    });

    test('accepts exact frame, image, total byte and duration limits', () {
      final value = _map(frameCount: 64, imageCount: 64);
      value['images'] = List.generate(64, (_) => Uint8List(32 * 1024));
      value['frames'] = List.generate(
        64,
        (i) => {'image': i, 'durationMs': i.isEven ? 17 : 60000},
      );
      value['totalFrames'] = 256;
      value['truncated'] = true;
      expect(PetPackAnimation.fromMap(value).frames, hasLength(64));
      final single = _map(frameCount: 1);
      single['images'] = [Uint8List(64 * 1024)];
      expect(PetPackAnimation.fromMap(single).images.single, hasLength(65536));
    });

    test('rejects malformed root and required fields', () {
      for (final value in [null, 1, 'idle', [], <String, Object?>{}]) {
        expect(() => PetPackAnimation.fromMap(value), throwsFormatException);
      }
      for (final entry in <String, List<Object?>>{
        'action': [null, 1, '', 'unknown', 'IDLE'],
        'images': [
          null,
          'bytes',
          [],
          [
            [1],
          ],
          [Uint8List(0)],
        ],
        'frames': [
          null,
          [],
          [null],
          ['frame'],
          [{}],
        ],
        'totalFrames': [null, '2', 2.0, 2.5, double.nan, double.infinity],
        'truncated': [null, 0, 'false'],
      }.entries) {
        for (final value in entry.value) {
          expect(
            () => PetPackAnimation.fromMap(_map()..[entry.key] = value),
            throwsFormatException,
            reason: '${entry.key}: $value',
          );
        }
      }
    });

    test('rejects frame index and duration types and ranges', () {
      for (final entry in <String, List<Object?>>{
        'image': [null, -1, 1, '0', 0.0, 0.5, double.nan, double.infinity],
        'durationMs': [
          null,
          -1,
          0,
          16,
          60001,
          '50',
          50.0,
          50.5,
          double.nan,
          double.infinity,
        ],
      }.entries) {
        for (final value in entry.value) {
          final frame = <String, Object?>{'image': 0, 'durationMs': 50};
          frame[entry.key] = value;
          expect(
            () => PetPackAnimation.fromMap(_map()..['frames'] = [frame]),
            throwsFormatException,
            reason: '${entry.key}: $value',
          );
        }
      }
    });

    test('rejects image, frame and byte budget overflow', () {
      final oversized = _map()..['images'] = [Uint8List(65537)];
      final totalOversized = _map(frameCount: 33, imageCount: 33)
        ..['images'] = List.generate(33, (_) => Uint8List(65536));
      final tooManyImages = _map(frameCount: 64, imageCount: 65);
      final tooManyFrames = _map(frameCount: 65);
      final moreImagesThanFrames = _map(frameCount: 1, imageCount: 2);
      for (final value in [
        oversized,
        totalOversized,
        tooManyImages,
        tooManyFrames,
        moreImagesThanFrames,
      ]) {
        expect(() => PetPackAnimation.fromMap(value), throwsFormatException);
      }
    });

    test('requires consistent totalFrames and truncation', () {
      for (final total in [-1, 0, 1, 257]) {
        expect(
          () => PetPackAnimation.fromMap(_map()..['totalFrames'] = total),
          throwsFormatException,
        );
      }
      expect(
        () => PetPackAnimation.fromMap(_map()..['truncated'] = true),
        throwsFormatException,
      );
      expect(
        () => PetPackAnimation.fromMap(_map()..['totalFrames'] = 3),
        throwsFormatException,
      );
      expect(
        PetPackAnimation.fromMap(
          _map()
            ..['totalFrames'] = 3
            ..['truncated'] = true,
        ).truncated,
        isTrue,
      );
    });
  });

  testWidgets(
    'rectangular fallback and timeline decode with their aspect ratio',
    (tester) async {
      final widePng = (await tester.runAsync(_widePng))!;
      final gate = Completer<PetPackAnimation>();
      await tester.pumpWidget(
        _screen(fallbackBytes: widePng, load: (action, left) => gate.future),
      );
      await tester.runAsync(
        () => _expectDecodedSize(MemoryImage(widePng), 192, 96),
      );
      Future<void> checkPreview() async {
        final image = tester.widget<Image>(find.byType(Image));
        final provider = image.image as ResizeImage;
        expect(provider.policy, ResizeImagePolicy.fit);
        expect(provider.width, 96);
        expect(provider.height, 96);
        expect((provider.imageProvider as MemoryImage).bytes, same(widePng));
        await tester.runAsync(() => _expectDecodedSize(provider, 96, 48));
      }

      await checkPreview();
      gate.complete(
        PetPackAnimation(
          images: [widePng],
          frames: const [PetPackAnimationFrame(image: 0, durationMs: 50)],
          action: 'idle',
          totalFrames: 1,
          truncated: false,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('第 1 / 1 帧'), findsOneWidget);
      await checkPreview();
    },
  );

  testWidgets('loads idle and stays paused until explicitly played', (
    tester,
  ) async {
    final requests = <(String, bool)>[];
    await tester.pumpWidget(
      _screen(
        load: (action, left) async {
          requests.add((action, left));
          return _animation(action);
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(requests, [('idle', false)]);
    expect(find.text('播放'), findsOneWidget);
    expect(find.text('第 1 / 2 帧'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('第 1 / 2 帧'), findsOneWidget);
    await tester.tap(find.text('播放'));
    await tester.pump(const Duration(milliseconds: 99));
    expect(find.text('第 1 / 2 帧'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.text('第 2 / 2 帧'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 199));
    expect(find.text('第 2 / 2 帧'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.text('第 1 / 2 帧'), findsOneWidget);
    await tester.tap(find.text('暂停'));
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('第 1 / 2 帧'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('only real actions appear and selection preserves play intent', (
    tester,
  ) async {
    final requests = <(String, bool)>[];
    final gates = <Completer<PetPackAnimation>>[];
    await tester.pumpWidget(
      _screen(
        actions: const {'idle': 2, 'walk': 3, 'jump': 0, 'alien': 2},
        load: (action, left) {
          requests.add((action, left));
          final gate = Completer<PetPackAnimation>();
          gates.add(gate);
          return gate.future;
        },
      ),
    );
    gates.first.complete(_animation('idle'));
    await tester.pumpAndSettle();
    final dropdown = tester.widget<DropdownButtonFormField<String>>(
      find.byType(DropdownButtonFormField<String>),
    );
    // The menu contains exactly the two actions with positive native counts.
    expect(dropdown.initialValue, 'idle');
    await tester.tap(find.text('播放'));
    await _select(tester, '走路');
    expect(requests.last, ('walk', false));
    expect(find.text('暂停'), findsOneWidget);
    expect(find.text('第 1 / 2 帧'), findsNothing);
    gates.last.complete(_animation('walk'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('第 2 / 2 帧'), findsOneWidget);
    await tester.tap(find.text('向左'));
    await tester.pump();
    expect(requests.last, ('walk', true));
    gates.last.complete(_animation('walk'));
    await tester.pump();
    await tester.tap(find.text('暂停'));
    await tester.pumpAndSettle();
  });

  testWidgets('coalesces requests and ignores late success and late failure', (
    tester,
  ) async {
    final requests = <(String, bool)>[];
    final gates = <Completer<PetPackAnimation>>[];
    await tester.pumpWidget(
      _screen(
        load: (action, left) {
          requests.add((action, left));
          final gate = Completer<PetPackAnimation>();
          gates.add(gate);
          return gate.future;
        },
      ),
    );
    await tester.pumpAndSettle();
    await _select(tester, '走路');
    await _select(tester, '跳跃');
    await tester.tap(find.text('向左'));
    await tester.pumpAndSettle();
    expect(requests, [('idle', false)]);
    gates.first.complete(_animation('idle'));
    await tester.pumpAndSettle();
    expect(requests, [('idle', false), ('jump', true)]);
    expect(find.text('第 1 / 2 帧'), findsNothing);
    await _select(tester, '走路');
    gates[1].completeError(StateError('stale native error'));
    await tester.pumpAndSettle();
    expect(requests.last, ('walk', true));
    expect(requests.length, 3);
    expect(find.textContaining('加载失败'), findsNothing);
    gates.last.complete(_animation('walk'));
    await tester.pumpAndSettle();
    expect(find.text('第 1 / 2 帧'), findsOneWidget);
  });

  testWidgets('lifecycle pauses and background load cannot start playback', (
    tester,
  ) async {
    final gate = Completer<PetPackAnimation>();
    await tester.pumpWidget(_screen(load: (action, left) => gate.future));
    await tester.tap(find.text('播放'));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    gate.complete(_animation('idle'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('第 1 / 2 帧'), findsOneWidget);
    expect(find.text('播放'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('第 1 / 2 帧'), findsOneWidget);
    await tester.tap(find.text('播放'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('第 2 / 2 帧'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('第 2 / 2 帧'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'TickerMode stops a playing preview and dispose drops callbacks',
    (tester) async {
      Future<PetPackAnimation> load(String action, bool left) async =>
          _animation(action);
      await tester.pumpWidget(_screen(load: load));
      await tester.pumpAndSettle();
      await tester.tap(find.text('播放'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpWidget(_screen(load: load, ticker: false));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('第 2 / 2 帧'), findsOneWidget);
      expect(find.text('播放'), findsOneWidget);
      await tester.pumpWidget(_screen(load: load));
      await tester.tap(find.text('播放'));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      final gate = Completer<PetPackAnimation>();
      await tester.pumpWidget(_screen(load: (action, left) => gate.future));
      await tester.pumpWidget(const SizedBox());
      gate.complete(_animation('idle'));
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('load failure is local and retry loads the latest selection', (
    tester,
  ) async {
    var count = 0;
    await tester.pumpWidget(
      _screen(
        load: (action, left) async {
          if (count++ == 0) throw StateError('decode failed');
          return _animation(action);
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('动画预览加载失败，请重试'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(count, 2);
    expect(find.text('第 1 / 2 帧'), findsOneWidget);
    expect(find.text('动画预览加载失败，请重试'), findsNothing);
  });

  testWidgets(
    '320x640 with double text scale remains scrollable without overflow',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        _screen(scale: 2, load: (action, left) async => _animation(action)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('向左'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(SingleChildScrollView), findsOneWidget);
    },
  );

  testWidgets(
    'narrow dialog keeps confirmation available after preview error',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2)),
              child: AlertDialog(
                title: const Text('预览动画角色包'),
                content: SizedBox(
                  width: 360,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        PetPackAnimationPreview(
                          fallbackBytes: _png,
                          actions: const {'idle': 2, 'walk': 2},
                          load: (action, left) async =>
                              throw StateError('failed'),
                        ),
                        const Text('名称：云朵龙'),
                        const Text('兼容说明及素材许可'),
                      ],
                    ),
                  ),
                ),
                actions: [
                  TextButton(onPressed: () {}, child: const Text('取消')),
                  FilledButton(onPressed: () {}, child: const Text('确认使用角色包')),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('动画预览加载失败，请重试'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNotNull,
      );
      await tester.tap(find.text('确认使用角色包'));
      expect(tester.takeException(), isNull);
    },
  );
}
