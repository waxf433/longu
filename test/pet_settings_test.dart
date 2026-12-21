import 'dart:typed_data';

import 'package:dragonbone/pet_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

class _FakeController extends PetController {
  _FakeController({this.state = const PetState(), this.saveError});

  PetState state;
  Object? saveError;
  Map<String, Object?>? lastSave;
  final List<String> interactions = <String>[];

  @override
  Future<PetState> getPetState() async => state;

  @override
  Future<PetState> savePetAppearance({
    Uint8List? imageBytes,
    bool? resetImage,
    required int size,
    required String fit,
    required bool longPressMenu,
    required bool freeMovement,
  }) async {
    lastSave = <String, Object?>{
      'imageBytes': imageBytes,
      'resetImage': resetImage,
      'size': size,
      'fit': fit,
      'longPressMenu': longPressMenu,
      'freeMovement': freeMovement,
    };
    if (saveError != null) throw saveError!;
    state = state.copyWith(
      imageBytes: imageBytes,
      clearImage: resetImage == true,
      size: size,
      fit: fit,
      longPressMenu: longPressMenu,
      freeMovement: freeMovement,
    );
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
  Future<bool> startFloatingPet() async => true;

  @override
  Future<void> stopFloatingPet() async {}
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

Widget _screen({required PetController controller, PetImagePicker? picker}) {
  return MaterialApp(
    home: PetSettingsScreen(controller: controller, imagePicker: picker),
  );
}

void main() {
  testWidgets('cancelled gallery import leaves the old image unchanged', (
    tester,
  ) async {
    final old = Uint8List.fromList([1, 2, 3]);
    final controller = _FakeController(state: PetState(imageBytes: old));
    await tester.pumpWidget(
      _screen(controller: controller, picker: _FakePicker(null)),
    );
    await tester.pumpAndSettle();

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

    await tester.scrollUntilVisible(find.text('保存外观设置'), 200);
    await tester.tap(find.text('保存外观设置'));
    await tester.pumpAndSettle();

    expect(controller.state.imageBytes, same(old));
    expect(find.textContaining('保存失败'), findsOneWidget);
  });

  testWidgets(
    'appearance save sends all fields and interaction updates message',
    (tester) async {
      final controller = _FakeController();
      await tester.pumpWidget(_screen(controller: controller));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(find.text('完整显示'), 160);
      await tester.tap(find.text('完整显示'));
      await tester.scrollUntilVisible(find.text('自由活动'), 160);
      await tester.tap(find.text('自由活动'));
      await tester.scrollUntilVisible(find.text('长按菜单'), 160);
      await tester.ensureVisible(find.text('长按菜单'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('长按菜单'));
      await tester.scrollUntilVisible(find.text('保存外观设置'), 160);
      await tester.tap(find.text('保存外观设置'));
      await tester.pumpAndSettle();

      expect(controller.lastSave, isNotNull);
      expect(controller.lastSave!['size'], 80);
      expect(controller.lastSave!['fit'], 'contain');
      expect(controller.lastSave!['longPressMenu'], true);
      expect(controller.lastSave!['freeMovement'], false);

      await tester.scrollUntilVisible(find.text('喂食'), 160);
      await tester.tap(find.text('喂食'));
      await tester.pumpAndSettle();
      expect(controller.interactions, ['feed']);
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

    await tester.tap(find.text('导入图片'));
    await tester.pumpAndSettle();
    expect(find.text('确认导入'), findsOneWidget);
    expect(controller.lastSave, isNull);

    await tester.tap(find.text('确认导入'));
    await tester.pumpAndSettle();
    expect(controller.lastSave!['imageBytes'], isA<Uint8List>());
  });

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
      await tester.tap(find.text('导入图片'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认导入'));
      await tester.pumpAndSettle();

      expect(controller.state.imageBytes, same(old));
      expect(find.text('确认导入'), findsOneWidget);
      await tester.scrollUntilVisible(find.textContaining('保存失败'), 160);
      expect(find.textContaining('保存失败'), findsOneWidget);
    },
  );
}
