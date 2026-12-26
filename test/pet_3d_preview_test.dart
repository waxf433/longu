import 'dart:convert';

import 'package:dragonbone/pet/pet_3d_preview.dart';
import 'package:dragonbone/pet/pet_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

const _pet = MethodChannel('com.longu.ll/pet');
const _viewType = 'com.longu.ll/pet3d';
final _mode = find.byKey(const ValueKey('pet-render-mode'));
final _yaw = find.byKey(const ValueKey('pet-3d-yaw'));
final _sprite = find.byKey(const ValueKey('pet-preview-sprite'));

// Exercise the real AndroidView and StandardMessageCodec without Android, GL
// or an overlay permission. The mock captures what a native renderer receives.
class _Native {
  PetState state = const PetState(supports3d: true, builtin3d: true);
  Object rendererReady = true;
  late MethodChannel preview;
  bool modeFailed = false;
  final modes = <Object?>[];
  final actions = <String>[];
  final created = <Map>[];
  final updates = <Map>[];
  final unexpected = <String>[];
  int disposed = 0;

  Future<void> signal(String method) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    await messenger.handlePlatformMessage(
      preview.name,
      preview.codec.encodeMethodCall(MethodCall(method)),
      null,
    );
  }

  void install() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final channels = [_pet, SystemChannels.platform_views];
    addTearDown(() {
      for (final channel in channels) {
        messenger.setMockMethodCallHandler(channel, null);
      }
    });
    messenger.setMockMethodCallHandler(_pet, (call) async {
      switch (call.method) {
        case 'getPetState':
          return state.toMap();
        case 'setPet3D':
          modes.add(call.arguments);
          if (modeFailed) throw PlatformException(code: 'save_failed');
          state = state.copyWith(builtin3d: call.arguments['enabled'] as bool);
          return state.toMap();
        case 'interactWithPet':
          actions.add(call.arguments['action'] as String);
          return state.toMap();
        case 'petLearningState':
          return {'enabled': false};
        case 'getPetPackLibrary':
          return [];
        default:
          unexpected.add(call.method);
          throw MissingPluginException();
      }
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
      call,
    ) async {
      final args = call.arguments as Map;
      if (call.method == 'create') {
        expect(args['viewType'], _viewType);
        final channel = MethodChannel('$_viewType/${args['id']}');
        preview = channel;
        channels.add(channel);
        final bytes = args['params'] as Uint8List;
        created.add(
          const StandardMessageCodec().decodeMessage(
            ByteData.sublistView(bytes),
          ) as Map,
        );
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'update');
          updates.add(call.arguments as Map);
          return rendererReady;
        });
        return 41;
      }
      if (call.method == 'resize') return args;
      if (call.method == 'dispose') disposed++;
      return null;
    });
  }
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  late _Native native;
  setUp(() {
    native = _Native()..install();
  });

  testWidgets('3D state roundtrips and is opt-in for older platforms', (
    tester,
  ) async {
    final legacy = PetState.fromMap({'usingDefaultImage': true});
    expect(legacy.supports3d, isFalse);
    expect(legacy.builtin3d, isFalse);
    final state = PetState.fromMap(native.state.copyWith(size: 96).toMap());
    expect(state.builtin3d && state.supports3d, isTrue);
    for (final candidate in [
      legacy,
      state.copyWith(usingDefaultImage: false),
      state.copyWith(petPack: {'name': '旧角色'}),
    ]) {
      native.state = candidate;
      await tester.pumpWidget(
        MaterialApp(home: PetSettingsScreen(key: UniqueKey())),
      );
      await tester.pumpAndSettle();
      expect(_mode, findsNothing);
      expect(find.byType(AndroidView), findsNothing);
      expect(_yaw, findsNothing);
    }
    expect(native.modes, isEmpty);
    expect(native.created, isEmpty);
  });

  testWidgets(
    'narrow room uses native default, rotates locally and keeps unsaved size',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(const MaterialApp(home: PetSettingsScreen()));
      await tester.pumpAndSettle();
      expect(find.text('大肥鱼 · 3D 测试'), findsOneWidget);
      expect(native.created.single, {
        'yaw': 0.0,
        'paused': false,
        'action': 'idle',
        'sequence': 0,
      });
      final slider = tester.widget<Slider>(_yaw);
      expect((slider.min, slider.max, slider.value), (-180.0, 180.0, 0.0));
      slider.onChanged!(-84);
      await tester.pumpAndSettle();
      expect(native.updates.last['yaw'], -84.0);
      await _tap(tester, find.text('回正'));
      expect(native.updates.last['yaw'], 0.0);
      expect(native.created, hasLength(1));
      expect(native.modes, isEmpty);
      final size = find.byWidgetPredicate((w) => w is Slider && w.min == 48);
      tester.widget<Slider>(size).onChanged!(112);
      await tester.pumpAndSettle();
      await _tap(tester, find.text('2D'));
      expect(_yaw, findsNothing);
      expect(native.disposed, 1);
      expect(find.text('大小：112'), findsOneWidget);
      await _tap(tester, find.text('3D 测试'));
      expect(native.modes, [
        {'enabled': false},
        {'enabled': true},
      ]);
      expect(native.created.length, 2);
      expect(find.text('大小：112'), findsOneWidget);
      expect(native.state.size, 80);
      expect(native.unexpected, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'tap, double tap, drag release and feeding use one view without overlay',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(480, 1150));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(const MaterialApp(home: PetSettingsScreen()));
      await tester.pumpAndSettle();
      // AndroidView ignores pointers; the surrounding stage handles the gesture.
      await tester.tapAt(tester.getCenter(_sprite));
      await tester.pump(const Duration(milliseconds: 340));
      await tester.pumpAndSettle();
      expect(native.updates.last['action'], 'pet');
      expect(native.updates.last['sequence'], 1);
      tester.widget<Slider>(_yaw).onChanged!(70);
      await tester.pumpAndSettle();
      expect(native.updates.last['sequence'], 1);
      await tester.tapAt(tester.getCenter(_sprite));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(tester.getCenter(_sprite));
      await tester.pumpAndSettle();
      expect(native.updates.last['action'], 'play');
      final gesture = await tester.startGesture(tester.getCenter(_sprite));
      await gesture.moveBy(const Offset(68, -4));
      await tester.pump();
      expect(native.updates.last['action'], 'drag');
      await gesture.up();
      await tester.pumpAndSettle();
      expect(native.updates.last['action'], 'idle');
      expect(native.updates.last['sequence'], 0);
      await _tap(tester, find.text('喂食'));
      expect(native.updates.last['action'], 'feed');
      expect(native.actions, ['pet', 'play', 'feed']);
      expect(native.unexpected, isEmpty);
      expect(native.created, hasLength(1));
    },
  );

  testWidgets(
    'scroll, reduced motion, lifecycle and ticker all gate playback',
    (tester) async {
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      Widget page({bool ticker = true, bool reduce = false}) => MaterialApp(
        home: SingleChildScrollView(
          controller: scroll,
          child: Column(
            children: [
              MediaQuery(
                data: MediaQueryData(disableAnimations: reduce),
                child: TickerMode(
                  enabled: ticker,
                  child: const SizedBox.square(
                    dimension: 120,
                    child: Pet3DPreview(
                      yaw: 0,
                      cue: null,
                      fallback: SizedBox(),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 1500),
            ],
          ),
        ),
      );
      await tester.pumpWidget(page());
      await tester.pumpAndSettle();
      scroll.jumpTo(1000);
      await tester.pumpAndSettle();
      expect(native.updates.last['paused'], isTrue);
      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      expect(native.updates.last['paused'], isFalse);
      await tester.pumpWidget(page(ticker: false));
      expect(native.updates.last['paused'], isTrue);
      await tester.pumpWidget(page(reduce: true));
      expect(native.updates.last['paused'], isTrue);
      expect(native.updates.last['still'], isTrue);
      scroll.jumpTo(1000);
      await tester.pumpAndSettle();
      expect(native.updates.last['paused'], isTrue);
      expect(native.updates.last.containsKey('still'), isFalse);
      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      expect(native.updates.last['still'], isTrue);
      await tester.pumpWidget(page());
      expect(native.updates.last['paused'], isFalse);
      expect(native.updates.last.containsKey('still'), isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(native.updates.last['paused'], isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(native.updates.last['paused'], isFalse);
      expect(native.created, hasLength(1));
    },
  );

  testWidgets(
    'failed native preview falls back locally, mode error does not retry',
    (tester) async {
      native.rendererReady = false;
      native.modeFailed = true;
      await tester.pumpWidget(const MaterialApp(home: PetSettingsScreen()));
      await tester.pumpAndSettle();
      expect(find.textContaining('已显示 2D 预览'), findsOneWidget);
      expect(find.byType(AndroidView), findsNothing);
      expect(
        find.descendant(of: _sprite, matching: find.byType(Image)),
        findsOneWidget,
      );
      expect(_yaw, findsNothing);
      expect(native.modes, isEmpty);
      await _tap(tester, find.text('2D'));
      expect(find.textContaining('未能确认显示模式'), findsOneWidget);
      expect(native.modes, [
        {'enabled': false},
      ]);
      expect(native.created, hasLength(1));
    },
  );

  testWidgets(
    'still covers startup and a later render failure releases the native preview',
    (tester) async {
      native.rendererReady = 'pending';
      await tester.pumpWidget(const MaterialApp(home: PetSettingsScreen()));
      await tester.pumpAndSettle();
      final still = find.descendant(of: _sprite, matching: find.byType(Image));
      expect(still, findsOneWidget);
      expect(find.byType(AndroidView), findsOneWidget);
      await native.signal('ready');
      await tester.pumpAndSettle();
      expect(still, findsNothing);
      await native.signal('unavailable');
      await tester.pumpAndSettle();
      expect(still, findsOneWidget);
      expect(native.disposed, 1);
      expect(_yaw, findsNothing);
      expect(find.text('立体模型'), findsNothing);
      expect(native.modes, isEmpty);
      expect(native.created, hasLength(1));
    },
  );

  testWidgets('pending image hides the 3D switch and cancel restores it', (
    tester,
  ) async {
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PetSettingsScreen(
          pickImage: () async =>
              XFile.fromData(png, name: 'preview.png', path: 'preview.png'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.text('导入图片'));
    expect(find.text('确认导入'), findsOneWidget);
    expect(_mode, findsNothing);
    expect(find.byType(AndroidView), findsNothing);
    await _tap(tester, find.text('取消导入'));
    expect(_mode, findsOneWidget);
    expect(_yaw, findsOneWidget);
    expect(native.modes, isEmpty);
    expect(native.unexpected, isEmpty);
  });
}
