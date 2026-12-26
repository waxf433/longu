import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../settings/settings_ui.dart';

const _examples = [
  '{"version":1,"id":"dragonbone.writing","name":"日常写作","shortcuts":['
      '{"title":"精简文字","prompt":"请精简以下文字，保留原意、数字和必要细节："},'
      '{"title":"润色邮件","prompt":"请将以下内容整理为简短、礼貌的邮件，附一个主题："}]}',
  '{"version":1,"id":"dragonbone.notes","name":"学习笔记","shortcuts":['
      '{"title":"整理笔记","prompt":"请把以下笔记分成核心结论、支持证据和待核实问题："},'
      '{"title":"生成自测题","prompt":"请根据以下材料出五道自测题，最后单列参考答案和解析："}]}',
];

typedef ShortcutPrompt = ({String title, String prompt});

/// This is a text bundle, not a script or a tool descriptor. Keep exactly the
/// validated bytes for storage; installation never re-reads the paste field.
class ShortcutPlugin {
  ShortcutPlugin._(this._json, this.id, this.name, this.shortcuts);

  final String _json;
  final String id;
  final String name;
  final List<ShortcutPrompt> shortcuts;
  bool get _builtIn => _examples.contains(_json);

  static const _maxBytes = 16 * 1024;
  static final _id = RegExp(r'^[a-z][a-z0-9._-]{0,47}$');
  static final _unsafe = RegExp(
    r'[\p{Cc}\p{Cf}\p{Cs}\p{Zl}\p{Zp}]',
    unicode: true,
  );

  static String _text(Object? value, int limit) {
    if (value is! String ||
        value.length > limit ||
        value.trim().isEmpty ||
        _unsafe.hasMatch(value)) {
      throw FormatException('文本须为 1–$limit 个字符，不能含换行、控制或格式字符。');
    }
    return value;
  }

  factory ShortcutPlugin.parse(String source) => _decode(source, local: false);

  static ShortcutPlugin _decode(String source, {required bool local}) {
    if (source.length > _maxBytes || utf8.encode(source).length > _maxBytes) {
      throw const FormatException('每个插件包不能超过 16 KiB。');
    }
    final Object? data;
    try {
      data = jsonDecode(source);
    } on FormatException {
      throw const FormatException('JSON 格式错误，请检查引号和括号。');
    }
    if (data is! Map ||
        data.length != 4 ||
        data['version'] is! int ||
        data['version'] != 1 ||
        data['shortcuts'] is! List) {
      throw const FormatException('仅支持龙骨 v1 格式，请对照示例检查字段。');
    }
    final id = data['id'];
    if (id is! String ||
        !_id.hasMatch(id) ||
        (!local && id.startsWith('dragonbone.'))) {
      throw const FormatException(
        'ID 须以小写字母开头，限 48 位小写字母、数字、点、横线或下划线，不能用 dragonbone. 前缀。',
      );
    }
    final name = _text(data['name'], 40);
    final items = data['shortcuts'] as List;
    if (items.isEmpty || items.length > 8) {
      throw const FormatException('每个插件包须包含 1–8 条快捷指令。');
    }
    // jsonDecode collapses duplicate keys. Count field separators outside
    // strings in the valid JSON so even escaped duplicate names are rejected.
    final fields = RegExp(r'"(?:[^"\\]|\\.)*"|:')
        .allMatches(source)
        .where((m) => m[0] == ':')
        .length;
    if (fields != 4 + items.length * 2) {
      throw const FormatException('不能使用重复或额外字段。');
    }
    final titles = <String>{};
    final shortcuts = <ShortcutPrompt>[];
    for (final item in items) {
      if (item is! Map || item.length != 2) {
        throw const FormatException('指令只允许 title 和 prompt 两个字段。');
      }
      final title = _text(item['title'], 40);
      if (!titles.add(title.trim())) {
        throw const FormatException('同一包内的指令标题不能重复。');
      }
      shortcuts.add((title: title, prompt: _text(item['prompt'], 2000)));
    }
    return ShortcutPlugin._(source, id, name, List.unmodifiable(shortcuts));
  }
}

final _templates = [
  for (final source in _examples) ShortcutPlugin._decode(source, local: true),
];

/// Push as a String route. Only a deliberate draft selection returns text.
class ShortcutPluginsScreen extends StatefulWidget {
  const ShortcutPluginsScreen({super.key});

  static const storageKey = 'plugins.shortcuts.v1';

  @override
  State<ShortcutPluginsScreen> createState() => _ShortcutPluginsScreenState();
}

class _ShortcutPluginsScreenState extends State<ShortcutPluginsScreen> {
  static const _limit = 12;
  static const _key = ShortcutPluginsScreen.storageKey;
  late SharedPreferences _prefs;
  List<ShortcutPlugin> _installed = [];
  bool _busy = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      _prefs = await SharedPreferences.getInstance();
      final entries = _prefs.getStringList(_key) ?? [];
      if (entries.length > _limit) throw const FormatException();
      final ids = <String>{};
      final plugins = <ShortcutPlugin>[];
      for (final entry in entries) {
        final plugin = ShortcutPlugin._decode(entry, local: true);
        if (!ids.add(plugin.id)) throw const FormatException();
        plugins.add(plugin);
      }
      _installed = plugins;
    } catch (_) {
      _error = '无法读取插件列表，可能存在损坏或不兼容的包。原数据未覆盖。';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save(List<ShortcutPlugin> next) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final original = _installed.map((p) => p._json).toList();
      if (!listEquals(_prefs.getStringList(_key) ?? [], original)) {
        _error = '插件列表已变化，请重新读取。';
        return;
      }
      if (!await _prefs.setStringList(
        _key,
        next.map((p) => p._json).toList(),
      )) {
        throw StateError('Preference write failed');
      }
      _installed = next;
    } catch (_) {
      _error = '保存结果未确认，请重新读取后检查。';
      // Legacy SharedPreferences updates its cache before the write finishes.
      try {
        await _prefs.reload();
      } catch (_) {
        _error = '保存结果未确认，暂时无法读取本机存储。';
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _install([ShortcutPlugin? template]) async {
    final plugin =
        template ??
        await Navigator.push<ShortcutPlugin>(
          context,
          MaterialPageRoute(builder: (_) => const _PasteScreen()),
        );
    if (plugin == null || !mounted) return;
    final duplicate = _installed.any((p) => p.id == plugin.id);
    if (duplicate || _installed.length >= _limit) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            duplicate ? '该 ID 已安装，请先移除原包。' : '最多安装 $_limit 个包，请先移除一个。',
          ),
        ),
      );
      return;
    }
    final confirmed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (context) => SettingsPageFrame(
          title: '安装预览',
          children: [
            const Text('请核对所有指令。只将文本保存在本机，不执行、不联网。请勿存储密码或密钥。'),
            const SizedBox(height: 16),
            _card(plugin, preview: true),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('确认安装'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
          ],
        ),
      ),
    );
    if (mounted && confirmed == true) await _save([plugin, ..._installed]);
  }

  Future<void> _remove(ShortcutPlugin plugin) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('移除这个插件？'),
        content: Text(
          '${plugin.name}\n${plugin.id}\n将从本机移除全部 ${plugin.shortcuts.length} 条指令。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认移除'),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) {
      await _save([..._installed]..remove(plugin));
    }
  }

  Widget _card(ShortcutPlugin plugin, {bool preview = false}) => SettingsGroup(
    title: plugin.name,
    trailing: preview
        ? null
        : IconButton(
            tooltip: '移除插件',
            icon: const Icon(Icons.delete_outline),
            onPressed: () => _remove(plugin),
          ),
    children: [
      Text('${plugin._builtIn ? '内置模板' : '导入的 JSON'} · ${plugin.id}'),
      for (final shortcut in plugin.shortcuts) ...[
        const Divider(height: 24),
        Text(shortcut.title, style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 6),
        Text(shortcut.prompt),
        if (!preview)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => Navigator.pop(context, shortcut.prompt),
              child: const Text('填入草稿'),
            ),
          ),
      ],
    ],
  );

  @override
  Widget build(BuildContext context) => SettingsPageFrame(
    title: '快捷指令插件',
    children: [
      if (_busy)
        const LinearProgressIndicator()
      else if (_error != null) ...[
        Text(_error!),
        OutlinedButton(onPressed: _load, child: const Text('重新读取')),
      ] else ...[
        const Text('只填入聊天草稿，不自动发送或执行。不支持 DSH 代码插件。'),
        const SizedBox(height: 16),
        SettingsGroup(
          title: '添加插件',
          icon: Icons.extension_outlined,
          children: [
            for (final template in _templates)
              if (!_installed.any((p) => p.id == template.id))
                OutlinedButton(
                  onPressed: () => _install(template),
                  child: Text('内置 · ${template.name}'),
                ),
            FilledButton(onPressed: _install, child: const Text('粘贴第三方 JSON')),
          ],
        ),
        const SizedBox(height: 20),
        Text(
          '已安装 ${_installed.length}/$_limit',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (_installed.isEmpty) const Text('还没有插件，选择上方来源预览并安装。'),
        for (final plugin in _installed) ...[
          const SizedBox(height: 12),
          _card(plugin),
        ],
      ],
    ],
  );
}

class _PasteScreen extends StatefulWidget {
  const _PasteScreen();

  @override
  State<_PasteScreen> createState() => _PasteScreenState();
}

class _PasteScreenState extends State<_PasteScreen> {
  String _source = '';
  String? _error;

  void _preview() {
    try {
      Navigator.pop(context, ShortcutPlugin.parse(_source));
    } on FormatException catch (e) {
      setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) => SettingsPageFrame(
    title: '导入快捷指令',
    children: [
      const Text('仅粘贴信任的龙骨 JSON 文本包（最多 16 KiB，1–8 条指令）。'),
      const SizedBox(height: 16),
      TextField(
        minLines: 4,
        maxLines: 7,
        autocorrect: false,
        enableSuggestions: false,
        onChanged: (value) => _source = value,
        decoration: const InputDecoration(hintText: '在此粘贴 JSON'),
      ),
      if (_error != null)
        Text(
          _error!,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      const SizedBox(height: 12),
      FilledButton(onPressed: _preview, child: const Text('检查并预览')),
      const SizedBox(height: 16),
      const SettingsGroup(
        title: '格式示例',
        children: [
          SelectableText(
            '{"version":1,"id":"example.notes","name":"笔记",'
            '"shortcuts":[{"title":"提炼","prompt":"请提炼以下内容的要点："}]}',
          ),
        ],
      ),
    ],
  );
}
