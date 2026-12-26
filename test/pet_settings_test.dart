import 'dart:async';
import 'dart:ui' show SemanticsAction;

import 'package:dragonbone/pet/pet_pack_animation.dart';
import 'package:dragonbone/pet/pet_preview_stage.dart';
import 'package:dragonbone/pet/pet_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

class _FakeController extends PetController {
  _FakeController({
    this.state = const PetState(),
    this.saveError,
    this.saveGate,
  });

  PetState state;
  Object? saveError;
  Object? readError;
  Completer<PetState>? initial;
  Completer<void>? saveGate;
  Map<String, Object?>? lastSave;
  int reads = 0;
  int saves = 0;
  int starts = 0;
  int stops = 0;
  bool canStart = true;
  final List<String> interactions = <String>[];

  @override
  Future<PetState> getPetState() async {
    reads++;
    if (readError != null) throw readError!;
    if (initial != null) return initial!.future;
    return state;
  }

  @override
  Future<PetState> savePetAppearance({
    Uint8List? imageBytes,
    bool? resetImage,
    required int size,
    required String fit,
    required bool longPressMenu,
    required bool freeMovement,
    int frameRate = 60,
  }) async {
    saves++;
    lastSave = <String, Object?>{
      'imageBytes': imageBytes,
      'resetImage': resetImage,
      'size': size,
      'fit': fit,
      'longPressMenu': longPressMenu,
      'freeMovement': freeMovement,
      'frameRate': frameRate,
    };
    if (saveGate != null) await saveGate!.future;
    if (saveError != null) throw saveError!;
    state = state.copyWith(
      imageBytes: imageBytes,
      clearImage: resetImage == true,
      clearPetPack: imageBytes != null || resetImage == true,
      usingDefaultImage: resetImage == true
          ? true
          : imageBytes != null
          ? false
          : null,
      size: size,
      fit: fit,
      longPressMenu: longPressMenu,
      freeMovement: freeMovement,
      frameRate: frameRate,
    );
    if (imageBytes != null) {
      state = state.copyWith(
        petPack: {'token': 'image-new', 'name': '自定义图片', 'format': 'image'},
      );
    }
    return state;
  }

  @override
  Future<PetState> interactWithPet(String action) async {
    interactions.add(action);
    state = state.copyWith(
      petCount: state.petCount + (action == 'pet' ? 1 : 0),
      feedCount: state.feedCount + (action == 'feed' ? 1 : 0),
      message: '$action 完成',
    );
    return state;
  }

  @override
  Future<bool> startFloatingPet() async {
    starts++;
    return canStart;
  }

  @override
  Future<void> stopFloatingPet() async {
    stops++;
  }
}

class _DelayedOverlayController extends _FakeController {
  final probes = <Completer<bool?>>[];

  @override
  Future<bool?> isFloatingPetRunning() {
    final probe = Completer<bool?>();
    probes.add(probe);
    return probe.future;
  }
}

class _FakePackController extends PetPackController {
  _FakePackController(this.pet, {this.preview, this.error, this.pickFuture});

  final _FakeController pet;
  final PetPackPreview? preview;
  Object? error;
  final Future<PetPackPreview?>? pickFuture;
  int picks = 0;
  int removals = 0;
  final confirmed = <String>[];
  final cancelled = <String>[];
  Future<PetPackAnimation>? animationFuture;
  final animationRequests = <String>[];
  List<PetPackLibraryEntry> library = [];
  final activated = <String>[];
  final deleted = <String>[];
  final libraryEvents = <String>[];
  Completer<void>? activateGate;
  Object? libraryError;

  @override
  Future<List<PetPackLibraryEntry>> getPetPackLibrary() async {
    if (libraryError != null) throw libraryError!;
    return library
        .map(
          (entry) => PetPackLibraryEntry(
            token: entry.token,
            name: entry.name,
            author: entry.author,
            format: entry.format,
            bytes: entry.bytes,
            active: pet.state.petPack?['token'] == entry.token,
          ),
        )
        .toList();
  }

  @override
  Future<PetState> activatePetPack(String token) async {
    activated.add(token);
    libraryEvents.add('activate:$token');
    if (activateGate != null) await activateGate!.future;
    if (error != null) throw error!;
    final entry = library.singleWhere((entry) => entry.token == token);
    pet.state = pet.state.copyWith(
      petPack: {'token': token, 'name': entry.name, 'format': entry.format},
    );
    return pet.state;
  }

  @override
  Future<void> deletePetPack(String token) async {
    libraryEvents.add('delete:$token');
    if (pet.state.petPack?['token'] == token) throw StateError('active pet');
    deleted.add(token);
    library.removeWhere((entry) => entry.token == token);
  }

  @override
  Future<PetPackAnimation> getPetPackPreview(
    String token,
    String action,
    bool facingLeft,
  ) async {
    animationRequests.add('$token:$action:$facingLeft');
    return animationFuture != null
        ? await animationFuture!
        : PetPackAnimation(
            images: [Uint8List.fromList(_png)],
            frames: const [PetPackAnimationFrame(image: 0, durationMs: 100)],
            action: action,
            totalFrames: 1,
            truncated: false,
          );
  }

  @override
  Future<PetPackPreview?> pickPetPack() async {
    picks++;
    return pickFuture != null ? await pickFuture! : preview;
  }

  @override
  Future<PetState> confirmPetPack(String token) async {
    confirmed.add(token);
    if (error != null) throw error!;
    pet.state = pet.state.copyWith(
      petPack: {
        'name': preview!.name,
        'author': preview!.author,
        'license': preview!.license,
        'format': preview!.format,
        'animations': preview!.animations,
      },
    );
    return pet.state;
  }

  @override
  Future<void> cancelPetPack(String token) async => cancelled.add(token);

  @override
  Future<PetState> removePetPack() async {
    removals++;
    libraryEvents.add('deactivate');
    if (error != null) throw error!;
    pet.state = pet.state.copyWith(clearPetPack: true);
    return pet.state;
  }
}

class _FakePicker extends PetImagePicker {
  _FakePicker(this.file);

  final XFile? file;

  @override
  Future<XFile?> pickImage() async => file;
}

const _png = <int>[
  0x89,
  0x50,
  0x4e,
  0x47,
  0x0d,
  0x0a,
  0x1a,
  0x0a,
  0x00,
  0x00,
  0x00,
  0x0d,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1f,
  0x15,
  0xc4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0a,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9c,
  0x63,
  0x60,
  0x00,
  0x00,
  0x00,
  0x02,
  0x00,
  0x01,
  0xe5,
  0x27,
  0xd4,
  0xa2,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4e,
  0x44,
  0xae,
  0x42,
  0x60,
  0x82,
];

PetPackPreview _packPreview() => PetPackPreview(
  token: 'stage-1',
  name: '云朵龙',
  animations: const {'idle': 4, 'walk': 8},
  warnings: const ['忽略不支持的 sound 字段'],
  previewBytes: Uint8List.fromList(_png),
);

Widget _screen({
  required PetController controller,
  PetImagePicker? picker,
  PetPackController? packController,
}) {
  return MaterialApp(
    home: PetSettingsScreen(
      controller: controller,
      imagePicker: picker,
      packController: packController,
    ),
  );
}

Future<void> _scrollTo(WidgetTester tester, Finder finder, double delta) async {
  await tester.scrollUntilVisible(finder, delta);
  // A grouped card can build its controls before they enter the viewport.
  // Let the final ensureVisible jump complete layout before tapping them.
  await tester.pumpAndSettle();
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

Future<void> _openPack(WidgetTester tester) async {
  await _scrollTo(tester, find.text('导入 ZIP 角色包'), 160);
  await tester.ensureVisible(find.text('导入 ZIP 角色包'));
  await tester.tap(find.text('导入 ZIP 角色包'));
  await tester.pumpAndSettle();
}

final _sprite = find.byKey(const ValueKey('pet-preview-sprite'));

class _PreviewBundle extends CachingAssetBundle {
  _PreviewBundle(this.manifest);

  final String manifest;

  @override
  Future<String> loadString(String key, {bool cache = true}) =>
      key == 'assets/pets/dafeiyu_motion/manifest.json'
      ? Future.value(manifest)
      : rootBundle.loadString(key, cache: cache);

  @override
  Future<ByteData> load(String key) => rootBundle.load(key);
}

Future<void> _doubleTapSprite(WidgetTester tester, Finder sprite) async {
  await tester.tap(sprite);
  await tester.pump(const Duration(milliseconds: 50));
  await tester.tap(sprite);
  await tester.pump();
}

void main() {
  test(
    'native default choice survives state edits without replacing custom pets',
    () {
      final builtIn = PetState.fromMap({'usingDefaultImage': true});
      expect(builtIn.copyWith(size: 96).usingDefaultImage, isTrue);
      final custom = PetState.fromMap({
        'usingDefaultImage': false,
        'imageBytes': Uint8List(1),
      });
      expect(
        PetState.fromMap(custom.copyWith(frameRate: 90).toMap())
            .usingDefaultImage,
        isFalse,
      );
      final imported = PetState.fromMap({
        'usingDefaultImage': false,
        'petPack': {'name': '我的角色'},
      });
      expect(imported.petPack?['name'], '我的角色');
      expect(imported.usingDefaultImage, isFalse);
    },
  );

  test(
    'builtin motion metadata roundtrips and stays tied to the built-in pet',
    () {
      final motion = PetState.fromMap({
        'usingDefaultImage': true,
        'builtinMotion': true,
      });
      expect(motion.builtinMotion, isTrue);
      expect(PetState.fromMap(motion.toMap()).builtinMotion, isTrue);
      expect(motion.copyWith(size: 100).builtinMotion, isTrue);
      final custom = motion.copyWith(
        usingDefaultImage: false,
        imageBytes: Uint8List(1),
      );
      expect(custom.copyWith(clearImage: true).builtinMotion, isTrue);
      expect(const PetState().builtinMotion, isFalse);
    },
  );

  testWidgets('builtin motion is named and credited in the pet room', (
    tester,
  ) async {
    final pet = _FakeController(state: const PetState(builtinMotion: true));
    await tester.pumpWidget(_screen(controller: pet));
    await tester.pumpAndSettle();
    expect(find.text('DeepSeek 大肥鱼 · 灵动版'), findsOneWidget);
    expect(find.text('灵动逐帧'), findsOneWidget);
    expect(find.textContaining('CC BY-NC-SA 4.0'), findsOneWidget);
  });

  testWidgets('room previews wave, play and feed with the overlay off', (
    tester,
  ) async {
    final manifest = await tester.runAsync(
      () => rootBundle.loadString(
        'assets/pets/dafeiyu_motion/manifest.json',
        cache: false,
      ),
    );
    final pet = _FakeController(
      state: PetState.fromMap({
        'usingDefaultImage': true,
        'builtinMotion': true,
        'imageBytes': Uint8List.fromList(_png),
        'size': 97,
        'fit': 'cover',
      }),
    );
    await tester.pumpWidget(
      DefaultAssetBundle(
        bundle: _PreviewBundle(manifest!),
        child: _screen(controller: pet),
      ),
    );
    await tester.pumpAndSettle();
    final semantics = tester.ensureSemantics();
    try {
      await tester.pump();
      final stage = find.bySemanticsLabel('角色预览舞台');
      expect(stage, findsOneWidget);
      expect(
        tester
            .getSemantics(stage)
            .getSemanticsData()
            .hasAction(SemanticsAction.tap),
        isTrue,
      );
    } finally {
      semantics.dispose();
    }

    final spriteImage = find.descendant(
      of: _sprite,
      matching: find.byType(Image),
    );
    String file() {
      final image = tester.widget<Image>(spriteImage);
      expect(image.fit, BoxFit.cover);
      expect(tester.getSize(_sprite), const Size.square(129));
      return (image.image as AssetImage).assetName.split('/').last;
    }

    expect(file(), startsWith('idle-'));
    await tester.tap(_sprite);
    await tester.pump(const Duration(milliseconds: 300));
    final wave = file();
    expect(wave, startsWith('wave-'));
    await tester.pump(const Duration(milliseconds: 180));
    expect(file(), allOf(startsWith('wave-'), isNot(wave)));
    await _doubleTapSprite(tester, _sprite);
    expect(file(), startsWith('play-'));

    await _scrollTo(tester, find.text('喂食'), 140);
    await tester.tap(find.text('喂食'));
    await tester.pump();
    expect(file(), startsWith('feed-'));
    expect(pet.interactions, ['pet', 'play', 'feed']);
    expect(pet.state.petCount, 1);
    expect(pet.state.feedCount, 1);
    expect(pet.state.enabled, isFalse);
    expect(pet.starts, 0);
    expect(pet.saves, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('dragging stays in the stage and returns without recording', (
    tester,
  ) async {
    final pet = _FakeController();
    await tester.pumpWidget(_screen(controller: pet));
    await tester.pumpAndSettle();
    final stage = tester.getRect(find.byType(PetPreviewStage));
    final start = tester.getCenter(_sprite);
    final gesture = await tester.startGesture(start);
    await gesture.moveBy(const Offset(40, -30));
    await gesture.moveBy(const Offset(1600, -1600));
    await tester.pump();
    final dragged = tester.getRect(_sprite);
    expect(dragged.center.dx, greaterThan(start.dx));
    expect(dragged.center.dy, lessThan(start.dy));
    expect(dragged.top, greaterThanOrEqualTo(stage.top));
    expect(dragged.right, lessThanOrEqualTo(stage.right));
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final returning = tester.getCenter(_sprite);
    expect(returning.dx, inExclusiveRange(start.dx, dragged.center.dx));
    await tester.pumpAndSettle();
    expect(tester.getCenter(_sprite), start);
    expect(pet.interactions, isEmpty);
    expect(pet.saves, 0);
  });

  testWidgets('fresh pet settings show the bundled fat-fish identity', (
    tester,
  ) async {
    await tester.pumpWidget(_screen(controller: _FakeController()));
    await tester.pumpAndSettle();
    expect(find.text('DeepSeek 大肥鱼'), findsOneWidget);
    expect(find.text('内置三视图'), findsOneWidget);
    final image = await tester.runAsync(() async {
      final data = await rootBundle.load('assets/pets/dafeiyu/front.png');
      return decodeImageFromList(data.buffer.asUint8List());
    });
    expect(image!.width, 229);
    expect(image.height, 306);
    image.dispose();
  });

  test(
    'library channel preserves opaque identities and image source',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('test/pet-library');
      final calls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'getPetPackLibrary') {
          return [
            {
              'token': 'opaque-a',
              'name': '小云',
              'format': 'image',
              'author': '本地导入',
              'active': true,
              'bytes': 123,
            },
            {
              'token': 'opaque-b',
              'name': '小芽',
              'format': 'shimeji',
              'active': false,
            },
          ];
        }
        if (call.method == 'activatePetPack') {
          return {
            'petPack': {'token': 'opaque-b', 'name': '小芽'},
          };
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      const controller = MethodChannelPetPackController(channel: channel);
      final library = await controller.getPetPackLibrary();
      expect(library.map((entry) => entry.token), ['opaque-a', 'opaque-b']);
      expect(library.first.format, 'image');
      expect(library.first.bytes, 123);
      expect(library.first.active, true);
      expect(
        (await controller.activatePetPack('opaque-b')).petPack!['token'],
        'opaque-b',
      );
      await controller.deletePetPack('opaque-a');
      expect(calls.map((call) => call.method), [
        'getPetPackLibrary',
        'activatePetPack',
        'deletePetPack',
      ]);
      expect(calls[1].arguments, {'token': 'opaque-b'});
      expect(calls[2].arguments, {'token': 'opaque-a'});
    },
  );

  testWidgets(
    'saved image and animation switch back without importing or changing counters',
    (tester) async {
      final pet = _FakeController(
        state: const PetState(
          frameRate: 90,
          petCount: 4,
          petPack: {'token': 'a', 'name': '旧图片', 'format': 'image'},
        ),
      );
      final pack = _FakePackController(pet)
        ..library = [
          const PetPackLibraryEntry(
            token: 'a',
            name: '旧图片',
            format: 'image',
            author: '本地导入',
          ),
          const PetPackLibraryEntry(token: 'b', name: '动画龙', format: 'shimeji'),
        ];
      await tester.pumpWidget(_screen(controller: pet, packController: pack));
      await tester.pumpAndSettle();
      final useB = find.byKey(const ValueKey('library-use-b'));
      await _scrollTo(tester, useB, 180);
      expect(find.text('来源：单张图片 · 本地导入'), findsOneWidget);
      expect(find.text('当前使用'), findsOneWidget);
      await tester.tap(useB);
      await tester.pumpAndSettle();
      final useA = find.byKey(const ValueKey('library-use-a'));
      await _scrollTo(tester, useA, -140);
      await tester.tap(useA);
      await tester.pumpAndSettle();
      expect(pack.activated, ['b', 'a']);
      expect(pack.picks, 0);
      expect(pack.deleted, isEmpty);
      expect(pet.state.petPack!['token'], 'a');
      expect(pet.state.petCount, 4);
      expect(pet.state.frameRate, 90);
    },
  );

  testWidgets(
    'library switch prevents duplicate taps and restores controls after failure',
    (tester) async {
      final pet = _FakeController(
        state: const PetState(petPack: {'token': 'a', 'name': '旧角色'}),
      );
      final gate = Completer<void>();
      final pack = _FakePackController(pet, error: StateError('read failed'))
        ..activateGate = gate
        ..library = [const PetPackLibraryEntry(token: 'b', name: '新角色')];
      await tester.pumpWidget(_screen(controller: pet, packController: pack));
      await tester.pumpAndSettle();
      final use = find.byKey(const ValueKey('library-use-b'));
      await _scrollTo(tester, use, 180);
      final callback = tester.widget<OutlinedButton>(use).onPressed!;
      callback();
      callback();
      await tester.pump();
      expect(pack.activated, ['b']);
      expect(tester.widget<OutlinedButton>(use).onPressed, isNull);
      gate.complete();
      await tester.pumpAndSettle();
      expect(pet.state.petPack!['token'], 'a');
      expect(find.textContaining('切换失败'), findsOneWidget);
      expect(tester.widget<OutlinedButton>(use).onPressed, isNotNull);
    },
  );

  testWidgets(
    'library deletion cancels safely then deactivates active pet before explicit deletion',
    (tester) async {
      final pet = _FakeController(
        state: const PetState(
          petPack: {'token': 'a', 'name': '旧图片', 'format': 'image'},
          feedCount: 5,
        ),
      );
      final pack = _FakePackController(pet)
        ..library = [
          const PetPackLibraryEntry(token: 'a', name: '旧图片', format: 'image'),
        ];
      await tester.pumpWidget(_screen(controller: pet, packController: pack));
      await tester.pumpAndSettle();
      final delete = find.byKey(const ValueKey('library-delete-a'));
      await _scrollTo(tester, delete, 180);
      await tester.tap(delete);
      await tester.pumpAndSettle();
      expect(find.textContaining('当前角色会先停用'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(pack.libraryEvents, isEmpty);
      await tester.tap(delete);
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除素材'));
      await tester.pumpAndSettle();
      expect(pack.libraryEvents, ['deactivate', 'delete:a']);
      expect(pack.deleted, ['a']);
      expect(pet.state.petPack, isNull);
      expect(pet.state.feedCount, 5);
      expect(find.byKey(const ValueKey('library-name-a')), findsNothing);
    },
  );

  testWidgets(
    'capacity rejection retains stage until explicit cancel and preserves original pet',
    (tester) async {
      final pet = _FakeController(
        state: const PetState(petPack: {'name': '旧角色'}),
      );
      final pack = _FakePackController(
        pet,
        preview: _packPreview(),
        error: PlatformException(
          code: 'library_full',
          message: '角色库最多保存 12 个角色包',
        ),
      );
      await tester.pumpWidget(_screen(controller: pet, packController: pack));
      await tester.pumpAndSettle();
      await _openPack(tester);
      await tester.tap(find.text('确认使用角色包'));
      await tester.pumpAndSettle();
      expect(find.text('角色库已满'), findsOneWidget);
      expect(pack.cancelled, isEmpty);
      expect(pet.state.petPack!['name'], '旧角色');
      await tester.tap(find.text('取消本次导入'));
      await tester.pumpAndSettle();
      expect(pack.cancelled, ['stage-1']);
    },
  );

  testWidgets('library read failure leaves current pet visible and can retry', (
    tester,
  ) async {
    final pet = _FakeController(
      state: const PetState(petPack: {'token': 'a', 'name': '旧角色'}),
    );
    final pack = _FakePackController(pet)
      ..libraryError = StateError('read failed');
    await tester.pumpWidget(_screen(controller: pet, packController: pack));
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.text('重新读取角色库'), 180);
    expect(find.textContaining('暂时无法读取角色库'), findsOneWidget);
    expect(pet.state.petPack!['token'], 'a');
    pack.libraryError = null;
    pack.library = [const PetPackLibraryEntry(token: 'a', name: '旧角色')];
    await tester.tap(find.text('重新读取角色库'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('library-name-a')), findsOneWidget);
    expect(find.text('当前使用'), findsOneWidget);
    expect(pack.activated, isEmpty);
    expect(pack.deleted, isEmpty);
  });

  testWidgets('narrow pet settings keep all groups and actions reachable', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final pet = _FakeController();
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.8)),
          child: child!,
        ),
        home: PetSettingsScreen(controller: pet),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('宠物小窝'), findsOneWidget);
    for (final text in [
      '角色预览',
      '玩耍',
      '动画角色包',
      '填满裁切',
      '自由活动',
      '长按菜单',
      '保存外观设置',
    ]) {
      await _scrollTo(tester, find.text(text), 200);
      expect(find.text(text).hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    await _scrollTo(tester, find.text('玩耍'), -200);
    await tester.tap(find.text('玩耍'));
    await tester.pumpAndSettle();
    expect(pet.interactions, ['play']);
  });

  testWidgets('room shortcuts reach library and preserve appearance drafts', (
    tester,
  ) async {
    final pet = _FakeController();
    await tester.pumpWidget(_screen(controller: pet));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ActionChip, '陪伴'), findsOneWidget);
    await tester.tap(find.widgetWithText(ActionChip, '角色库'));
    await tester.pumpAndSettle();
    expect(find.text('动画角色包').hitTestable(), findsOneWidget);
    await _scrollTo(tester, find.text('填满裁切'), 200);
    await tester.tap(find.text('填满裁切'));
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.text('动作偏好'), -200);
    await tester.tap(find.widgetWithText(ActionChip, '动作偏好'));
    await tester.pumpAndSettle();
    expect(find.text('本机动作学习').hitTestable(), findsOneWidget);
    expect(pet.lastSave, isNull);
    await _scrollTo(tester, find.text('保存外观设置'), -200);
    await tester.tap(find.text('保存外观设置'));
    await tester.pumpAndSettle();
    expect(pet.lastSave?['fit'], 'cover');
  });

  test('frame rate defaults, clamps, copies and roundtrips', () {
    expect(const PetState().frameRate, 60);
    expect(PetState.fromMap(null).frameRate, 60);
    expect(PetState.fromMap({}).frameRate, 60);
    expect(PetState.fromMap({'frameRate': '120'}).frameRate, 60);
    for (final entry in <int, int>{
      -1: 15,
      15: 15,
      77: 77,
      120: 120,
      999: 120,
    }.entries) {
      final state = PetState(frameRate: entry.key);
      expect(state.frameRate, entry.value);
      expect(PetState.fromMap({'frameRate': entry.key}).frameRate, entry.value);
      expect(
        const PetState().copyWith(frameRate: entry.key).frameRate,
        entry.value,
      );
      expect(PetState.fromMap(state.toMap()).frameRate, entry.value);
      expect(state.copyWith(size: 100, petCount: 4).frameRate, entry.value);
    }
  });

  test('appearance channel sends default and clamped frame rates', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('test/pet-frame-rate');
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.arguments;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const controller = MethodChannelPetController(channel: channel);
    final initial = await controller.savePetAppearance(
      size: 80,
      fit: 'contain',
      longPressMenu: false,
      freeMovement: true,
    );
    expect(initial.frameRate, 60);
    expect(calls.single.method, 'savePetAppearance');
    expect(calls.single.arguments, {
      'size': 80,
      'fit': 'contain',
      'longPressMenu': false,
      'freeMovement': true,
      'frameRate': 60,
    });
    for (final entry in <int, int>{10: 15, 120: 120, 200: 120}.entries) {
      final saved = await controller.savePetAppearance(
        size: 80,
        fit: 'contain',
        longPressMenu: false,
        freeMovement: true,
        frameRate: entry.key,
      );
      expect((calls.last.arguments as Map)['frameRate'], entry.value);
      expect(saved.frameRate, entry.value);
    }
  });

  testWidgets(
    'custom slider saves only on release and retains character pack',
    (tester) async {
      const pack = <String, Object?>{'name': '旧角色'};
      final pet = _FakeController(state: const PetState(petPack: pack));
      await tester.pumpWidget(_screen(controller: pet));
      await tester.pumpAndSettle();
      final sliderFinder = find.byKey(const ValueKey('pet-frame-rate'));
      await _scrollTo(tester, sliderFinder, 160);
      var slider = tester.widget<Slider>(sliderFinder);
      expect(slider.min, 15);
      expect(slider.max, 120);
      expect(slider.divisions, 105);
      slider.onChanged!(77);
      await tester.pump();
      expect(pet.saves, 0);
      expect(find.text('运动刷新率：77 Hz'), findsOneWidget);
      slider = tester.widget<Slider>(sliderFinder);
      slider.onChangeEnd!(77);
      await tester.pumpAndSettle();
      expect(pet.lastSave!['frameRate'], 77);
      expect(pet.state.frameRate, 77);
      expect(pet.state.petPack, pack);
      expect(find.text('运动刷新率：77 Hz'), findsOneWidget);
    },
  );

  testWidgets('120 Hz preset saves once and disables controls while busy', (
    tester,
  ) async {
    final gate = Completer<void>();
    final pet = _FakeController(saveGate: gate);
    await tester.pumpWidget(_screen(controller: pet));
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.text('120 Hz'), 160);
    await tester.ensureVisible(find.text('120 Hz'));
    final select = tester
        .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '120 Hz'))
        .onSelected!;
    select(true);
    select(true);
    await tester.pump();
    expect(pet.saves, 1);
    expect(pet.lastSave!['frameRate'], 120);
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '90 Hz'))
          .onSelected,
      isNull,
    );
    final slider = tester.widget<Slider>(
      find.byKey(const ValueKey('pet-frame-rate')),
    );
    expect(slider.onChanged, isNull);
    expect(slider.onChangeEnd, isNull);
    gate.complete();
    await tester.pumpAndSettle();
    expect(pet.state.frameRate, 120);
    expect(find.text('运动刷新率：120 Hz'), findsOneWidget);
  });

  for (final readFails in [false, true]) {
    testWidgets(
      'failed frame rate save restores ${readFails ? 'last saved state' : 'native state'}',
      (tester) async {
        final pet = _FakeController(
          state: const PetState(frameRate: 90, petPack: {'name': '旧角色'}),
          saveError: StateError('offline'),
        );
        await tester.pumpWidget(_screen(controller: pet));
        await tester.pumpAndSettle();
        if (readFails) pet.readError = StateError('read offline');
        await _scrollTo(tester, find.text('120 Hz'), 160);
        await tester.ensureVisible(find.text('120 Hz'));
        await tester.tap(find.text('120 Hz'));
        await tester.pumpAndSettle();
        expect(pet.lastSave!['frameRate'], 120);
        expect(pet.reads, 2);
        expect(pet.state.frameRate, 90);
        expect(pet.state.petPack!['name'], '旧角色');
        expect(find.text('运动刷新率：90 Hz'), findsOneWidget);
        expect(
          tester
              .widget<Slider>(find.byKey(const ValueKey('pet-frame-rate')))
              .value,
          90,
        );
        await _scrollTo(tester, find.textContaining('保存失败'), 160);
        expect(find.textContaining('保存失败'), findsOneWidget);
        expect(find.text('外观设置已保存'), findsNothing);
      },
    );
  }

  test(
    'PetState roundtrips pack metadata and preserves it in normal edits',
    () {
      final state = PetState.fromMap({
        'petPack': {
          'name': '小龙',
          'author': '',
          'license': 'CC0',
          'animations': {'idle': 3, 'walk': 6},
        },
        'petCount': 5,
      });
      final edited = state.copyWith(size: 100, fit: 'cover');
      expect(edited.petPack, state.petPack);
      expect(PetState.fromMap(edited.toMap()).petPack, state.petPack);
      expect(edited.copyWith(clearPetPack: true).petPack, isNull);
      expect(edited.copyWith(clearPetPack: true).petCount, 5);
    },
  );

  test('pack channel uses native picker and stage token contract', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('test/pet-pack');
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'pickPetPack') {
        return {
          'token': 'stage-1',
          'name': '云朵龙',
          'animations': {'idle': 4},
          'warnings': <String>[],
          'previewBytes': Uint8List.fromList(_png),
        };
      }
      if (call.method == 'confirmPetPack') {
        return {
          'petPack': {
            'name': '云朵龙',
            'animations': {'idle': 4},
          },
        };
      }
      if (call.method == 'getPetPackPreview') {
        return {
          'action': 'idle',
          'images': [Uint8List.fromList(_png)],
          'frames': [
            {'image': 0, 'durationMs': 100},
          ],
          'totalFrames': 1,
          'truncated': false,
        };
      }
      return <String, Object?>{};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const controller = MethodChannelPetPackController(channel: channel);
    final preview = await controller.pickPetPack();
    expect(preview!.token, 'stage-1');
    expect(preview.animations, {'idle': 4});
    expect(preview.previewBytes, Uint8List.fromList(_png));
    final state = await controller.confirmPetPack(preview.token);
    expect(state.petPack!['name'], '云朵龙');
    await controller.cancelPetPack(preview.token);
    expect((await controller.removePetPack()).petPack, isNull);
    expect(calls.map((call) => call.method), [
      'pickPetPack',
      'confirmPetPack',
      'cancelPetPack',
      'removePetPack',
    ]);
    expect(calls[0].arguments, isNull);
    expect(calls[1].arguments, {'token': 'stage-1'});
    expect(calls[2].arguments, {'token': 'stage-1'});
    expect(calls[3].arguments, isNull);
    final animation = await controller.getPetPackPreview(
      'stage-1',
      'idle',
      true,
    );
    expect(animation.frames.single.durationMs, 100);
    expect(calls.last.method, 'getPetPackPreview');
    expect(calls.last.arguments, {
      'token': 'stage-1',
      'action': 'idle',
      'facingLeft': true,
    });
  });

  testWidgets('confirmation waits for preview read before committing stage', (
    tester,
  ) async {
    final pet = _FakeController();
    final gate = Completer<PetPackAnimation>();
    final pack = _FakePackController(pet, preview: _packPreview())
      ..animationFuture = gate.future;
    await tester.pumpWidget(_screen(controller: pet, packController: pack));
    await tester.pumpAndSettle();
    await _openPack(tester);
    expect(pack.animationRequests, ['stage-1:idle:false']);
    await tester.tap(find.text('确认使用角色包'));
    await tester.pumpAndSettle();
    expect(pack.confirmed, isEmpty);
    gate.completeError(StateError('preview unavailable'));
    await tester.pumpAndSettle();
    expect(pack.confirmed, ['stage-1']);
    expect(pack.cancelled, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('closing settings waits for preview read then cancels stage', (
    tester,
  ) async {
    final pet = _FakeController();
    final gate = Completer<PetPackAnimation>();
    final pack = _FakePackController(pet, preview: _packPreview())
      ..animationFuture = gate.future;
    await tester.pumpWidget(_screen(controller: pet, packController: pack));
    await tester.pumpAndSettle();
    await _openPack(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(pack.cancelled, isEmpty);
    gate.completeError(StateError('preview unavailable'));
    await tester.pumpAndSettle();
    expect(pack.cancelled, ['stage-1']);
    expect(pack.confirmed, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'leaving while confirmation waits cancels instead of activating',
    (tester) async {
      final pet = _FakeController();
      final gate = Completer<PetPackAnimation>();
      final pack = _FakePackController(pet, preview: _packPreview())
        ..animationFuture = gate.future;
      await tester.pumpWidget(_screen(controller: pet, packController: pack));
      await tester.pumpAndSettle();
      await _openPack(tester);
      await tester.tap(find.text('确认使用角色包'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      gate.completeError(StateError('preview unavailable'));
      await tester.pumpAndSettle();
      expect(pack.cancelled, ['stage-1']);
      expect(pack.confirmed, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  test('Shimeji metadata survives channel conversion with climb frames', () {
    final raw = <String, Object?>{
      'token': 'shimeji-stage',
      'name': '蘑菇小人',
      'format': 'shimeji',
      'animations': {'idle': 2, 'walk': 4, 'climb': 3},
      'previewBytes': Uint8List.fromList(_png),
    };
    final preview = PetPackPreview.fromMap(raw);
    expect(preview.format, 'shimeji');
    expect(preview.animations['climb'], 3);
    final state = PetState.fromMap({'petPack': raw});
    expect(state.petPack!['format'], 'shimeji');
    expect(PetState.fromMap(state.toMap()).petPack, state.petPack);
    expect(
      PetPackPreview.fromMap({...raw, 'format': null}).format,
      'dragonbone',
    );
  });

  testWidgets('resuming after an external stop updates only the overlay', (
    tester,
  ) async {
    const channel = MethodChannel('test/pet-overlay');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'getPetState' => const PetState().toMap(),
        'startFloatingPet' => true,
        'isFloatingPetRunning' => false,
        _ => throw MissingPluginException(),
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      _screen(controller: const MethodChannelPetController(channel: channel)),
    );
    await tester.pumpAndSettle();
    final toggle = find.widgetWithText(SwitchListTile, '显示悬浮桌宠');
    await _scrollTo(tester, toggle, 100);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    final size = find.byWidgetPredicate((w) => w is Slider && w.min == 48);
    tester.widget<Slider>(size).onChanged!(112);
    await tester.pump();

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(calls, ['getPetState', 'startFloatingPet']);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    expect(find.text('桌宠已开启'), findsNothing);
    expect(find.text('桌宠未开启'), findsOneWidget);
    expect(find.text('大小：112'), findsOneWidget);
    expect(calls, ['getPetState', 'startFloatingPet', 'isFloatingPetRunning']);
  });

  testWidgets(
    'overlay resume during initial load checks the latest flag once',
    (tester) async {
      final initial = Completer<PetState>();
      final pet = _DelayedOverlayController()..initial = initial;
      await tester.pumpWidget(_screen(controller: pet));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      for (var i = 0; i < 2; i++) {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      }
      expect(pet.probes, isEmpty);
      initial.complete(const PetState(enabled: true, size: 112));
      await tester.pumpAndSettle();
      expect(pet.probes, hasLength(1));
      pet.probes.single.complete(false);
      await tester.pumpAndSettle();
      final toggle = find.widgetWithText(SwitchListTile, '显示悬浮桌宠');
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
      expect(find.text('大小：112'), findsOneWidget);
      expect((pet.reads, pet.starts, pet.stops, pet.saves), (1, 0, 0, 0));
    },
  );

  testWidgets('a superseded resume does not start a background overlay read', (
    tester,
  ) async {
    final initial = Completer<PetState>();
    final pet = _DelayedOverlayController()..initial = initial;
    await tester.pumpWidget(_screen(controller: pet));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    initial.complete(const PetState(enabled: true));
    await tester.pumpAndSettle();
    expect(pet.probes, isEmpty);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    pet.probes.single.complete(false);
    await tester.pumpAndSettle();
    expect(find.text('桌宠未开启'), findsOneWidget);
  });

  testWidgets(
    'interaction reporting an external stop drops stale overlay feedback',
    (tester) async {
      final pet = _FakeController();
      await tester.pumpWidget(_screen(controller: pet));
      await tester.pumpAndSettle();
      final toggle = find.widgetWithText(SwitchListTile, '显示悬浮桌宠');
      await _scrollTo(tester, toggle, 100);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(toggle).value, isTrue);

      // The floating menu can close the service without pausing this page.
      pet.state = pet.state.copyWith(enabled: false);
      await _scrollTo(tester, find.text('喂食'), -140);
      await tester.tap(find.text('喂食'));
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
      expect(find.text('桌宠已开启'), findsNothing);
      expect(find.text('摸摸 0 次 · 喂食 1 次'), findsOneWidget);
      expect((pet.starts, pet.stops, pet.saves), (1, 0, 0));
    },
  );

  testWidgets('late or unknown overlay reads cannot undo a newer decision', (
    tester,
  ) async {
    final pet = _DelayedOverlayController();
    await tester.pumpWidget(_screen(controller: pet));
    await tester.pumpAndSettle();
    final toggle = find.widgetWithText(SwitchListTile, '显示悬浮桌宠');
    await _scrollTo(tester, toggle, 100);
    bool enabled() => tester.widget<SwitchListTile>(toggle).value;
    Completer<bool?> resume() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      return pet.probes.last;
    }

    final beforeTap = resume();
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    beforeTap.complete(false);
    await tester.pumpAndSettle();
    expect(enabled(), isTrue);

    final older = resume();
    resume().complete(true);
    await tester.pumpAndSettle();
    older.complete(false);
    await tester.pumpAndSettle();
    expect(enabled(), isTrue);
    resume().complete(null);
    await tester.pumpAndSettle();
    resume().completeError(PlatformException(code: 'unavailable'));
    await tester.pumpAndSettle();
    expect(enabled(), isTrue);
    expect((pet.reads, pet.starts, pet.stops, pet.saves), (1, 1, 0, 0));

    final afterExit = resume();
    await tester.pumpWidget(const SizedBox.shrink());
    afterExit.complete(false);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(pet.probes, hasLength(6));
  });

  testWidgets('floating pet toggle reports refusal and preserves the package', (
    tester,
  ) async {
    final pet = _FakeController(
      state: const PetState(petPack: {'name': '小芽龙', 'format': 'shimeji'}),
    )..canStart = false;
    await tester.pumpWidget(_screen(controller: pet));
    await tester.pumpAndSettle();
    final toggle = find.widgetWithText(SwitchListTile, '显示悬浮桌宠');
    await _scrollTo(tester, toggle, 100);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(pet.starts, 1);
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    expect(find.textContaining('未能开启桌宠'), findsOneWidget);
    pet.canStart = true;
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(pet.stops, 1);
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    expect(pet.saves, 0);
    expect(pet.state.petPack!['format'], 'shimeji');
  });

  testWidgets(
    'Shimeji import previews format and supported actions before use',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final pet = _FakeController();
      final pack = _FakePackController(
        pet,
        preview: PetPackPreview(
          token: 'shimeji-stage',
          name: '蘑菇小人',
          format: 'shimeji',
          animations: const {'idle': 2, 'climb': 3},
          warnings: const ['已跳过动态表达式'],
          previewBytes: Uint8List.fromList(_png),
        ),
      );
      await tester.pumpWidget(_screen(controller: pet, packController: pack));
      await tester.pumpAndSettle();
      await _openPack(tester);
      expect(find.text('Shimeji 角色包'), findsOneWidget);
      expect(find.text('climb：3 帧'), findsOneWidget);
      expect(find.text('• 已跳过动态表达式'), findsOneWidget);
      expect(find.textContaining('动态表达式、桌面窗口交互'), findsOneWidget);
      expect(pack.confirmed, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('确认使用角色包'));
      await tester.pumpAndSettle();
      expect(pack.confirmed, ['shimeji-stage']);
      expect(pet.state.petPack!['format'], 'shimeji');
      await _scrollTo(tester, find.text('攀爬 3 帧'), -100);
      expect(find.text('攀爬 3 帧'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('cancelled system picker never confirms or changes active pack', (
    tester,
  ) async {
    const oldPack = <String, Object?>{'name': '旧角色'};
    final pet = _FakeController(state: const PetState(petPack: oldPack));
    final pack = _FakePackController(pet);
    await tester.pumpWidget(_screen(controller: pet, packController: pack));
    await tester.pumpAndSettle();
    await _openPack(tester);
    expect(pack.picks, 1);
    expect(pack.confirmed, isEmpty);
    expect(pack.cancelled, isEmpty);
    expect(pet.state.petPack, oldPack);
    expect(find.text('预览动画角色包'), findsNothing);
  });

  testWidgets('pack preview shows credits and mappings without activation', (
    tester,
  ) async {
    final pet = _FakeController();
    final pack = _FakePackController(pet, preview: _packPreview());
    await tester.pumpWidget(_screen(controller: pet, packController: pack));
    await tester.pumpAndSettle();
    await _openPack(tester);
    expect(pet.state.petPack, isNull);
    expect(pack.confirmed, isEmpty);
    expect(find.text('名称：云朵龙'), findsOneWidget);
    expect(find.text('作者：未注明'), findsOneWidget);
    expect(find.text('许可：未注明'), findsOneWidget);
    expect(find.text('idle：4 帧'), findsOneWidget);
    expect(find.text('walk：8 帧'), findsOneWidget);
    expect(find.text('fly → idle（缺省）'), findsOneWidget);
    expect(find.text('• 忽略不支持的 sound 字段'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(pack.cancelled, ['stage-1']);
    expect(pack.confirmed, isEmpty);
    expect(pet.state.petPack, isNull);
  });

  testWidgets('stage trial actions read only the ZIP token until confirmed', (
    tester,
  ) async {
    const original = PetState(petCount: 5, feedCount: 3);
    final pet = _FakeController(state: original);
    final pack = _FakePackController(
      pet,
      preview: PetPackPreview(
        token: 'trial',
        name: '新角色',
        animations: const {'idle': 2, 'pet': 2, 'play': 2, 'feed': 2},
        previewBytes: Uint8List.fromList(_png),
      ),
    );
    await tester.pumpWidget(_screen(controller: pet, packController: pack));
    await tester.pumpAndSettle();
    await _openPack(tester);
    final sprite = find.descendant(
      of: find.byType(PetPackAnimationPreview),
      matching: _sprite,
    );
    await tester.tap(sprite);
    await tester.pump(const Duration(milliseconds: 300));
    await _doubleTapSprite(tester, sprite);
    expect(find.text('暂停'), findsOneWidget);
    await tester.ensureVisible(find.text('试试喂食'));
    await tester.tap(find.text('试试喂食'));
    await tester.pumpAndSettle();
    expect(pack.animationRequests, [
      'trial:idle:false',
      'trial:pet:false',
      'trial:play:false',
      'trial:feed:false',
    ]);
    expect(pack.confirmed, isEmpty);
    expect(pack.activated, isEmpty);
    expect(pack.library, isEmpty);
    expect(pet.interactions, isEmpty);
    expect(pet.saves, 0);
    expect(pet.starts, 0);
    expect(pet.state, same(original));

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(pack.cancelled, ['trial']);
    expect(pet.state, same(original));
  });

  testWidgets('back from pack preview cancels the stage', (tester) async {
    final pet = _FakeController();
    final pack = _FakePackController(pet, preview: _packPreview());
    await tester.pumpWidget(_screen(controller: pet, packController: pack));
    await tester.pumpAndSettle();
    await _openPack(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(pack.cancelled, ['stage-1']);
    expect(pack.confirmed, isEmpty);
  });

  testWidgets('pack confirmation saves and refreshes current state', (
    tester,
  ) async {
    final pet = _FakeController(
      state: const PetState(frameRate: 120, petCount: 7, feedCount: 2),
    );
    final pack = _FakePackController(pet, preview: _packPreview());
    await tester.pumpWidget(_screen(controller: pet, packController: pack));
    await tester.pumpAndSettle();
    await _openPack(tester);
    await tester.tap(find.text('确认使用角色包'));
    await tester.pumpAndSettle();
    expect(pack.confirmed, ['stage-1']);
    expect(pack.cancelled, isEmpty);
    expect(pet.reads, 2);
    await _scrollTo(tester, find.text('当前角色包：云朵龙'), -120);
    expect(find.text('当前角色包：云朵龙'), findsOneWidget);
    expect(pet.state.petCount, 7);
    expect(pet.state.feedCount, 2);
    expect(pet.state.frameRate, 120);
  });

  testWidgets('rapid confirmation only commits once and keeps settings route', (
    tester,
  ) async {
    final pet = _FakeController();
    final pack = _FakePackController(pet, preview: _packPreview());
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) =>
                    PetSettingsScreen(controller: pet, packController: pack),
              ),
            ),
            child: const Text('打开设置'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开设置'));
    await tester.pumpAndSettle();
    await _openPack(tester);
    final confirm = tester
        .widget<FilledButton>(find.widgetWithText(FilledButton, '确认使用角色包'))
        .onPressed!;
    confirm();
    confirm();
    await tester.pumpAndSettle();
    expect(pack.confirmed, ['stage-1']);
    expect(find.byType(PetSettingsScreen), findsOneWidget);
    expect(find.text('预览动画角色包'), findsNothing);
  });

  testWidgets(
    'pack confirmation failure retains old character and cancels stage',
    (tester) async {
      const oldPack = <String, Object?>{'name': '旧角色'};
      final pet = _FakeController(state: const PetState(petPack: oldPack));
      final pack = _FakePackController(
        pet,
        preview: _packPreview(),
        error: StateError('storage full'),
      );
      await tester.pumpWidget(_screen(controller: pet, packController: pack));
      await tester.pumpAndSettle();
      await _openPack(tester);
      await tester.tap(find.text('确认使用角色包'));
      await tester.pumpAndSettle();
      expect(pet.state.petPack, oldPack);
      expect(pack.cancelled, ['stage-1']);
      await _scrollTo(tester, find.text('当前角色包：旧角色'), -120);
      expect(find.text('当前角色包：旧角色'), findsOneWidget);
      await _scrollTo(tester, find.textContaining('角色包导入失败'), 200);
      expect(find.textContaining('角色包导入失败'), findsOneWidget);
    },
  );

  testWidgets('disposing a preview cancels stage without confirmation', (
    tester,
  ) async {
    final pet = _FakeController();
    final pack = _FakePackController(pet, preview: _packPreview());
    await tester.pumpWidget(_screen(controller: pet, packController: pack));
    await tester.pumpAndSettle();
    await _openPack(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(pack.cancelled, ['stage-1']);
    expect(pack.confirmed, isEmpty);
  });

  testWidgets(
    'busy picker blocks repeat clicks and late result cancels on dispose',
    (tester) async {
      final pet = _FakeController();
      final result = Completer<PetPackPreview?>();
      final pack = _FakePackController(pet, pickFuture: result.future);
      await tester.pumpWidget(_screen(controller: pet, packController: pack));
      await tester.pumpAndSettle();
      await _openPack(tester);
      await tester.tap(find.text('导入 ZIP 角色包'));
      await tester.pump();
      expect(pack.picks, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      result.complete(_packPreview());
      await tester.pumpAndSettle();
      expect(pack.cancelled, ['stage-1']);
      expect(pack.confirmed, isEmpty);
    },
  );

  testWidgets('normal appearance save retains pack and remove keeps counters', (
    tester,
  ) async {
    const oldPack = <String, Object?>{'name': '旧角色'};
    final pet = _FakeController(
      state: const PetState(
        frameRate: 120,
        petPack: oldPack,
        petCount: 7,
        feedCount: 3,
      ),
    );
    final pack = _FakePackController(pet);
    await tester.pumpWidget(_screen(controller: pet, packController: pack));
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.text('保存外观设置'), 200);
    await tester.tap(find.text('保存外观设置'));
    await tester.pumpAndSettle();
    expect(pet.lastSave!['resetImage'], isNull);
    expect(pet.lastSave!['imageBytes'], isNull);
    expect(pet.state.petPack, oldPack);
    expect(pet.lastSave!['frameRate'], 120);
    await _scrollTo(tester, find.text('停用当前角色，保留素材'), -160);
    await tester.ensureVisible(find.text('停用当前角色，保留素材'));
    await tester.tap(find.text('停用当前角色，保留素材'));
    await tester.pumpAndSettle();
    expect(pack.removals, 1);
    expect(pet.state.petPack, isNull);
    expect(pet.state.petCount, 7);
    expect(pet.state.feedCount, 3);
    expect(pet.state.frameRate, 120);
    await _scrollTo(tester, find.text('当前使用内置 DeepSeek 大肥鱼'), -120);
    expect(find.text('当前使用内置 DeepSeek 大肥鱼'), findsOneWidget);
  });

  for (final reset in [false, true]) {
    testWidgets(
      reset
          ? 'reset exits active pet'
          : 'single image import becomes saved image pet',
      (tester) async {
        final pet = _FakeController(
          state: const PetState(
            frameRate: 120,
            petPack: {'name': '旧角色'},
            petCount: 7,
          ),
        );
        await tester.pumpWidget(
          _screen(
            controller: pet,
            picker: _FakePicker(
              XFile.fromData(
                Uint8List.fromList(_png),
                name: 'pet.png',
                path: 'pet.png',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final action = find.text(reset ? '恢复默认' : '导入图片');
        await _scrollTo(tester, action, 160);
        await tester.tap(action);
        await tester.pumpAndSettle();
        if (!reset) {
          expect(pet.state.petPack, isNotNull);
          await tester.ensureVisible(find.text('确认导入'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('确认导入'));
          await tester.pumpAndSettle();
        }
        if (reset) {
          expect(pet.state.petPack, isNull);
        } else {
          expect(pet.state.petPack!['format'], 'image');
        }
        expect(pet.state.petCount, 7);
        expect(pet.lastSave!['frameRate'], 120);
        expect(pet.state.frameRate, 120);
        final current = find.text(
          reset ? '当前使用内置 DeepSeek 大肥鱼' : '当前角色包：自定义图片',
        );
        await _scrollTo(tester, current, 120);
        expect(current, findsOneWidget);
      },
    );
  }

  testWidgets('cancelled gallery import leaves the old image unchanged', (
    tester,
  ) async {
    final old = Uint8List.fromList([1, 2, 3]);
    final controller = _FakeController(state: PetState(imageBytes: old));
    await tester.pumpWidget(
      _screen(controller: controller, picker: _FakePicker(null)),
    );
    await tester.pumpAndSettle();

    await _scrollTo(tester, find.text('导入图片'), 160);
    await tester.tap(find.text('导入图片'));
    await tester.pumpAndSettle();

    expect(controller.lastSave, isNull);
    expect(controller.state.imageBytes, same(old));
    expect(find.text('确认导入'), findsNothing);
  });

  testWidgets('failed save keeps old image and reports the failure', (
    tester,
  ) async {
    final old = Uint8List.fromList([1, 2, 3]);
    final controller = _FakeController(
      state: PetState(imageBytes: old),
      saveError: StateError('offline'),
    );
    await tester.pumpWidget(_screen(controller: controller));
    await tester.pumpAndSettle();

    await _scrollTo(tester, find.text('保存外观设置'), 200);
    await tester.tap(find.text('保存外观设置'));
    await tester.pumpAndSettle();

    expect(controller.state.imageBytes, same(old));
    expect(find.textContaining('保存失败'), findsOneWidget);
  });

  testWidgets(
    'appearance save sends all fields and interaction updates message',
    (tester) async {
      final controller = _FakeController(state: const PetState(frameRate: 120));
      await tester.pumpWidget(_screen(controller: controller));
      await tester.pumpAndSettle();

      await _scrollTo(tester, find.text('完整显示'), 160);
      await tester.tap(find.text('完整显示'));
      await _scrollTo(tester, find.text('自由活动'), 160);
      await tester.tap(find.text('自由活动'));
      await _scrollTo(tester, find.text('长按菜单'), 160);
      await tester.ensureVisible(find.text('长按菜单'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('长按菜单'));
      await _scrollTo(tester, find.text('保存外观设置'), 160);
      await tester.tap(find.text('保存外观设置'));
      await tester.pumpAndSettle();

      expect(controller.lastSave, isNotNull);
      expect(controller.lastSave!['size'], 80);
      expect(controller.lastSave!['fit'], 'contain');
      expect(controller.lastSave!['longPressMenu'], true);
      expect(controller.lastSave!['freeMovement'], false);
      expect(controller.lastSave!['frameRate'], 120);

      await _scrollTo(tester, find.text('喂食'), -160);
      await tester.tap(find.text('喂食'));
      await tester.pumpAndSettle();
      expect(controller.interactions, ['feed']);
      expect(controller.state.frameRate, 120);
      expect(find.text('feed 完成'), findsOneWidget);
      expect(find.text('摸摸 0 次 · 喂食 1 次'), findsOneWidget);
    },
  );

  testWidgets('gallery image is previewed before confirmation', (tester) async {
    final controller = _FakeController();
    final file = XFile.fromData(
      Uint8List.fromList(_png),
      name: 'pet.png',
      path: 'pet.png',
    );
    await tester.pumpWidget(
      _screen(controller: controller, picker: _FakePicker(file)),
    );
    await tester.pumpAndSettle();

    await _scrollTo(tester, find.text('导入图片'), 160);
    await tester.tap(find.text('导入图片'));
    await tester.pumpAndSettle();
    expect(find.text('确认导入'), findsOneWidget);
    expect(controller.lastSave, isNull);

    await tester.ensureVisible(find.text('确认导入'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认导入'));
    await tester.pumpAndSettle();
    expect(controller.lastSave!['imageBytes'], isA<Uint8List>());
  });

  testWidgets(
    'pending image trial reacts locally without changing the old pet',
    (tester) async {
      final original = PetState(
        imageBytes: Uint8List.fromList(_png),
        usingDefaultImage: false,
        petCount: 4,
        feedCount: 2,
      );
      final pet = _FakeController(state: original);
      final file = XFile.fromData(
        Uint8List.fromList(_png),
        name: 'pet.png',
        path: 'pet.png',
      );
      await tester.pumpWidget(
        _screen(controller: pet, picker: _FakePicker(file)),
      );
      await tester.pumpAndSettle();
      await _scrollTo(tester, find.text('导入图片'), 160);
      await tester.tap(find.text('导入图片'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(_sprite);
      await tester.pumpAndSettle();
      final staticImage = find.descendant(
        of: _sprite,
        matching: find.byType(Image),
      );
      expect(TickerMode.valuesOf(tester.element(staticImage)).enabled, isFalse);
      await tester.tap(_sprite);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);
      await _doubleTapSprite(tester, _sprite);
      expect(find.byIcon(Icons.auto_awesome_rounded), findsOneWidget);
      expect(pet.interactions, isEmpty);
      expect(pet.saves, 0);
      expect(pet.state, same(original));

      await _scrollTo(tester, find.text('取消导入'), 140);
      await tester.tap(find.text('取消导入'));
      await tester.pumpAndSettle();
      expect(find.text('摸摸 4 次 · 喂食 2 次'), findsOneWidget);
      expect(pet.state, same(original));
    },
  );

  testWidgets(
    'failed image import keeps original image and preview for retry',
    (tester) async {
      final old = Uint8List.fromList([1, 2, 3]);
      final controller = _FakeController(
        state: PetState(imageBytes: old),
        saveError: StateError('storage full'),
      );
      final file = XFile.fromData(
        Uint8List.fromList(_png),
        name: 'pet.png',
        path: 'pet.png',
      );
      await tester.pumpWidget(
        _screen(controller: controller, picker: _FakePicker(file)),
      );
      await tester.pumpAndSettle();
      await _scrollTo(tester, find.text('导入图片'), 160);
      await tester.tap(find.text('导入图片'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('确认导入'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认导入'));
      await tester.pumpAndSettle();

      expect(controller.state.imageBytes, same(old));
      expect(find.text('确认导入'), findsOneWidget);
      await _scrollTo(tester, find.textContaining('保存失败'), 160);
      expect(find.textContaining('保存失败'), findsOneWidget);
    },
  );
}
