import 'dart:convert';

import 'package:dragonbone/extensions/shortcut_plugins.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _key = ShortcutPluginsScreen.storageKey;
const _prompt = '请提炼以下内容的要点，保留引用 "x:y" 和反斜线 \\ 📚：';
const _shortcut = {'title': '提炼', 'prompt': _prompt};
const _pack = {
  'version': 1,
  'id': 'example.notes',
  'name': '笔记',
  'shortcuts': [_shortcut],
};
final _json = jsonEncode(_pack);

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.scrollUntilVisible(
    target,
    150,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _paste(WidgetTester tester, String raw) async {
  await _tap(tester, find.text('粘贴第三方 JSON'));
  await tester.enterText(find.byType(TextField), raw);
  await _tap(tester, find.text('检查并预览'));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('accepts only v1 plain text, with unique and exact fields', () {
    final plugin = ShortcutPlugin.parse(_json);
    expect(plugin.id, 'example.notes');
    expect(plugin.name, '笔记');
    expect(plugin.shortcuts.single.prompt, _prompt);
    for (final raw in [
      'not json',
      '[]',
      _json.replaceFirst('{', '{"id":"other",'),
      _json.replaceFirst('"title"', r'"\u0074itle":"x","title"'),
      for (final patch in [
        {'version': '1'},
        {'version': 2},
        {'id': 'dragonbone.writing'},
        {'id': 'A/b'},
        {'name': '  '},
        {'name': 'a' * 41},
        {'id': 'a' * 49},
        {'script': 'code'},
        {'shortcuts': []},
        {
          'shortcuts': [_shortcut, _shortcut],
        },
        {
          'shortcuts': List.generate(9, (i) => {..._shortcut, 'title': '$i'}),
        },
        for (final change in [
          {'title': 'x\u202ey'},
          {'title': 'x' * 41},
          {'prompt': 123},
          {'prompt': 'x' * 2001},
          {'prompt': 'a\nb'},
          {'prompt': 'a\u0000b'},
          {'prompt': 'a\u0085b'},
          {'prompt': 'a\u200bb'},
          {'prompt': 'a\u2028b'},
          {'prompt': 'a\ud800b'},
          {'command': 'tool'},
          {'args': []},
        ])
          {
            'shortcuts': [
              {..._shortcut, ...change},
            ],
          },
      ])
        jsonEncode({..._pack, ...patch}),
    ]) {
      expect(
        () => ShortcutPlugin.parse(raw),
        throwsFormatException,
        reason: raw,
      );
    }
  });

  test('measures UTF-8 before decoding and allows exactly 16 KiB', () {
    final padded = _json.padRight(
      _json.length + 16384 - utf8.encode(_json).length,
    );
    expect(ShortcutPlugin.parse(padded).shortcuts.single.prompt, _prompt);
    expect(() => ShortcutPlugin.parse('$padded '), throwsFormatException);
  });

  testWidgets(
    'paste, preview, confirm, reopen and explicitly return only the draft',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final results = <String?>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  results.add(
                    await Navigator.push<String>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const ShortcutPluginsScreen(),
                      ),
                    ),
                  );
                },
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      expect(find.textContaining('还没有插件'), findsOneWidget);
      await _paste(tester, '{');
      expect(find.textContaining('JSON 格式错误'), findsOneWidget);
      await tester.enterText(find.byType(TextField), _json);
      await _tap(tester, find.text('检查并预览'));
      expect(find.text(_prompt), findsOneWidget);
      expect(find.text('填入草稿'), findsNothing);
      expect(prefs.containsKey(_key), isFalse);
      await _tap(tester, find.text('确认安装'));
      expect(prefs.getStringList(_key), [_json]);
      expect(results, isEmpty);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(results, [null]);
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      await _tap(tester, find.text('填入草稿'));
      expect(results, [null, _prompt]);
    },
  );

  testWidgets(
    'built-in is optional; preview and removal can be cancelled on narrow screens',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(1.6)),
            child: child!,
          ),
          home: const ShortcutPluginsScreen(),
        ),
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.text('内置 · 日常写作'));
      expect(find.textContaining('请精简以下文字'), findsOneWidget);
      expect(find.textContaining('请将以下内容'), findsOneWidget);
      await _tap(tester, find.text('取消'));
      expect(prefs.containsKey(_key), isFalse);
      await _tap(tester, find.text('内置 · 日常写作'));
      await _tap(tester, find.text('确认安装'));
      await _tap(tester, find.byTooltip('移除插件'));
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(prefs.getStringList(_key), hasLength(1));
      await _tap(tester, find.byTooltip('移除插件'));
      await tester.tap(find.text('确认移除'));
      await tester.pumpAndSettle();
      expect(prefs.getStringList(_key), isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('duplicate id cannot replace an installed package', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      _key: [_json],
    });
    await tester.pumpWidget(const MaterialApp(home: ShortcutPluginsScreen()));
    await tester.pumpAndSettle();
    await _paste(tester, _json.replaceFirst('笔记', '覆盖'));
    expect(find.textContaining('该 ID 已安装'), findsOneWidget);
    expect(find.text('确认安装'), findsNothing);
    expect((await SharedPreferences.getInstance()).getStringList(_key), [
      _json,
    ]);
  });

  testWidgets('a stale preview cannot overwrite a newer installed list', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(const MaterialApp(home: ShortcutPluginsScreen()));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('内置 · 学习笔记'));
    await prefs.setStringList(_key, [_json]);
    await _tap(tester, find.text('确认安装'));
    expect(find.textContaining('插件列表已变化'), findsOneWidget);
    expect(prefs.getStringList(_key), [_json]);
    await _tap(tester, find.text('重新读取'));
    expect(find.text(_prompt), findsOneWidget);
  });

  testWidgets('at most twelve packs and damaged storage is not overwritten', (
    tester,
  ) async {
    final entries = List.generate(
      12,
      (i) => _json.replaceFirst('example', 'a$i'),
    );
    SharedPreferences.setMockInitialValues({_key: entries});
    await tester.pumpWidget(const MaterialApp(home: ShortcutPluginsScreen()));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('内置 · 学习笔记'));
    expect(find.textContaining('最多安装 12'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList(_key), entries);
    await tester.pumpWidget(const SizedBox());
    await prefs.setStringList(_key, [_json, 'invalid']);
    await tester.pumpWidget(const MaterialApp(home: ShortcutPluginsScreen()));
    await tester.pumpAndSettle();
    expect(find.textContaining('无法读取插件列表'), findsOneWidget);
    expect(find.text('填入草稿'), findsNothing);
    expect(find.text('粘贴第三方 JSON'), findsNothing);
    expect(prefs.getStringList(_key), [_json, 'invalid']);
    await prefs.setStringList(_key, [_json]);
    await _tap(tester, find.text('重新读取'));
    expect(find.text(_prompt), findsOneWidget);
  });
}
