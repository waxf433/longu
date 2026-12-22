import 'dart:async';

import 'package:dragonbone/main.dart';
import 'package:dragonbone/model_catalog.dart';
import 'package:dragonbone/model_profile_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _catalog = [
  AvailableModel(id: 'alpha', displayName: 'Alpha'),
  AvailableModel(id: 'beta', displayName: 'Beta'),
  AvailableModel(id: 'gamma', displayName: 'Gamma'),
  AvailableModel(id: ' alpha ', displayName: 'Duplicate'),
  AvailableModel(id: ' '),
];

class _Keys implements ApiKeyStore {
  final values = <String, String>{};

  @override
  Future<String?> read({String profileId = 'default'}) async =>
      values[profileId];

  @override
  Future<void> write(String value, {String profileId = 'default'}) async =>
      values[profileId] = value;

  @override
  Future<void> delete({String profileId = 'default'}) async =>
      values.remove(profileId);
}

Finder get _fields => find.byType(TextField);
String _current(WidgetTester tester) => tester
    .widget<TextField>(find.byKey(const ValueKey('channel-current-model')))
    .controller!
    .text;

Future<void> _show(WidgetTester tester, _Keys keys) async {
  await tester.pumpWidget(
    MaterialApp(
      home: ModelSettingsScreen(
        keyStore: keys,
        modelLoader:
            ({required protocol, required baseUri, required apiKey}) async {
              expect(protocol, 'openai');
              expect(baseUri.toString(), 'https://example.com/v1');
              expect(apiKey, 'secret');
              return _catalog;
            },
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _visibleTap(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      finder,
      160,
      scrollable: find.byType(Scrollable).first,
    );
  } else {
    await tester.ensureVisible(finder);
  }
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _readModels(WidgetTester tester) async {
  await _visibleTap(tester, find.text('读取服务端模型列表'));
  expect(find.text('本次读取 3 个 · 已选 0 个'), findsOneWidget);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('name is the first editor item and rounded borders stay local', (
    tester,
  ) async {
    await _show(tester, _Keys());
    final catalogTheme = Theme.of(tester.element(find.text('添加渠道')));
    final shape = catalogTheme.cardTheme.shape! as RoundedRectangleBorder;
    expect(shape.borderRadius, BorderRadius.circular(24));
    expect(shape.side.style, BorderStyle.solid);
    await tester.tap(find.text('添加渠道'));
    await tester.pumpAndSettle();
    expect(find.text('渠道信息'), findsOneWidget);
    expect(find.text('服务连接'), findsOneWidget);
    expect(find.textContaining('订阅'), findsNothing);
    expect(_fields, findsNWidgets(3));
    expect(find.byTooltip('删除当前渠道'), findsNothing);
    expect(find.text('连接在线或本地模型'), findsNothing);
    final nameRect = tester.getRect(_fields.first);
    final protocolRect = tester.getRect(
      find.byType(DropdownButtonFormField<String>),
    );
    expect(nameRect.top, lessThan(protocolRect.top));
    expect(nameRect.top, lessThan(tester.getTopLeft(_fields.at(1)).dy));
    expect(
      nameRect.top,
      greaterThan(tester.getBottomLeft(find.byType(AppBar)).dy),
    );
    await tester.scrollUntilVisible(
      find.text('模型列表'),
      140,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('模型列表'), findsOneWidget);
    expect(
      find.text('API Key 单独保存在 Android 安全存储；Ollama 本地服务可留空。'),
      findsOneWidget,
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('channel-current-model')),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    expect(_fields, findsNWidgets(4));
    final theme = Theme.of(tester.element(_fields.first));
    final border =
        theme.inputDecorationTheme.enabledBorder! as OutlineInputBorder;
    expect(border.borderRadius, BorderRadius.circular(20));
    final button = theme.filledButtonTheme.style!;
    expect(button.shape!.resolve({}), isA<StadiumBorder>());
    expect(button.side!.resolve({})!.style, BorderStyle.solid);
    expect(
      Theme.of(tester.element(find.byType(ModelSettingsScreen)))
          .inputDecorationTheme
          .enabledBorder,
      isNull,
    );
  });

  testWidgets(
    'new conversation default mode is saved without login catalog UI',
    (tester) async {
      final store = await ModelProfileStore.open();
      await store.saveProfile(
        const ModelProfile(
          id: 'primary',
          label: '我的服务',
          protocol: 'openai',
          endpoint: 'https://example.com/v1',
          model: 'alpha',
          models: ['alpha', 'beta'],
        ),
      );
      await _show(tester, _Keys()..values['primary'] = 'secret');
      expect(find.textContaining('1 个渠道 · 2 个可用型号'), findsOneWidget);
      expect(find.text('沿用上次'), findsOneWidget);
      expect(find.text('固定默认'), findsOneWidget);
      expect(find.text('官方'), findsNothing);
      expect(find.text('订阅'), findsNothing);

      await tester.tap(find.text('固定默认'));
      await tester.pumpAndSettle();
      final preferences = await SharedPreferences.getInstance();
      expect(preferences.getString('model.newConversationMode'), 'fixed');
      expect(
        preferences.getString('model.newConversationProfileId'),
        'primary',
      );
      expect(preferences.getString('model.newConversationModel'), 'alpha');

      await tester.tap(find.text('沿用上次'));
      await tester.pumpAndSettle();
      expect(preferences.getString('model.newConversationMode'), 'last');
    },
  );

  testWidgets(
    'select all merges models once and persists a switched current model',
    (tester) async {
      final store = await ModelProfileStore.open();
      await store.saveProfile(
        const ModelProfile(
          id: 'channel',
          label: '我的服务',
          protocol: 'openai',
          endpoint: 'https://example.com/v1',
          model: 'legacy',
          models: ['legacy', 'offline'],
        ),
      );
      final keys = _Keys()..values['channel'] = 'secret';
      await _show(tester, keys);
      await _visibleTap(tester, find.text('我的服务'));
      await _readModels(tester);
      expect(
        tester
            .widget<CheckboxListTile>(find.byType(CheckboxListTile).first)
            .checkboxShape,
        isA<CircleBorder>(),
      );
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '添加 0 个模型'))
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();
      expect(find.text('本次读取 3 个 · 已选 3 个'), findsOneWidget);
      await tester.tap(find.text('取消全选'));
      await tester.pumpAndSettle();
      expect(find.text('添加 0 个模型'), findsOneWidget);
      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加 3 个模型'));
      await tester.pumpAndSettle();
      expect(_current(tester), 'legacy');
      expect(find.text('已添加 5 个模型'), findsOneWidget);
      await _visibleTap(tester, find.text('读取服务端模型列表'));
      expect(find.text('本次读取 3 个 · 已选 3 个'), findsOneWidget);
      await tester.tap(find.text('添加 3 个模型'));
      await tester.pumpAndSettle();
      expect(find.text('已添加 5 个模型'), findsOneWidget);
      await _visibleTap(tester, find.byKey(const ValueKey('added-model-beta')));
      expect(_current(tester), 'beta');
      final prefs = await SharedPreferences.getInstance();
      expect((await store.loadActiveProfile())!.model, 'legacy');
      await _visibleTap(tester, find.text('保存配置'));
      expect(prefs.getString('model.name'), 'beta');
      expect(await store.loadProfiles(), hasLength(1));
      expect(keys.values, {'channel': 'secret'});
      final saved = (await store.loadActiveProfile())!;
      expect(saved.model, 'beta');
      expect(saved.availableModels, [
        'legacy',
        'offline',
        'alpha',
        'beta',
        'gamma',
      ]);
    },
  );

  testWidgets(
    'cancel keeps the draft and removing current selects remaining model',
    (tester) async {
      final store = await ModelProfileStore.open();
      await store.saveProfile(
        const ModelProfile(
          id: 'channel',
          label: '我的服务',
          protocol: 'openai',
          endpoint: 'https://example.com/v1',
          model: 'legacy',
          models: ['legacy', 'offline'],
        ),
      );
      await _show(tester, _Keys()..values['channel'] = 'secret');
      await _visibleTap(tester, find.text('我的服务'));
      await _readModels(tester);
      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('取消选择模型'));
      await tester.pumpAndSettle();
      expect(_current(tester), 'legacy');
      expect(find.text('已添加 2 个模型'), findsOneWidget);
      final chip = tester.widget<InputChip>(
        find.byKey(const ValueKey('added-model-legacy')),
      );
      chip.onDeleted!();
      await tester.pumpAndSettle();
      expect(_current(tester), 'offline');
      await tester.enterText(
        find.byKey(const ValueKey('channel-current-model')),
        ' manual ',
      );
      await _visibleTap(tester, find.text('保存配置'));
      expect((await store.loadActiveProfile())!.availableModels, [
        'offline',
        'manual',
      ]);
    },
  );

  testWidgets(
    'empty current gets first selection and narrow large text does not overflow',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.8)),
            child: child!,
          ),
          home: ModelSettingsScreen(
            keyStore: _Keys(),
            modelLoader: ({
              required protocol,
              required baseUri,
              required apiKey,
            }) async => _catalog,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加渠道'));
      await tester.pumpAndSettle();
      await tester.enterText(_fields.at(0), '窄屏');
      await tester.enterText(_fields.at(1), 'https://example.com/v1');
      await tester.enterText(
        find.byKey(const ValueKey('channel-api-key')),
        'secret',
      );
      await _readModels(tester);
      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加 3 个模型'));
      await tester.pumpAndSettle();
      expect(_current(tester), 'alpha');
      await _visibleTap(tester, find.text('保存配置'));
      expect(tester.takeException(), isNull);
      expect(
        (await (await ModelProfileStore.open()).loadActiveProfile())!
            .availableModels,
        ['alpha', 'beta', 'gamma'],
      );
    },
  );

  testWidgets(
    'initial key load blocks creating a draft until initialization finishes',
    (tester) async {
      final pending = Completer<String?>();
      await tester.pumpWidget(
        MaterialApp(
          home: ModelSettingsScreen(keyStore: _PendingKeys(pending.future)),
        ),
      );
      await tester.pump();
      expect(find.text('添加渠道'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      pending.complete(null);
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加渠道'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(_fields.first).controller!.text, isEmpty);
    },
  );
}

class _PendingKeys extends _Keys {
  _PendingKeys(this.pending);
  final Future<String?> pending;

  @override
  Future<String?> read({String profileId = 'default'}) => pending;
}
