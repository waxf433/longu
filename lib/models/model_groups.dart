import 'package:flutter/material.dart';

import 'model_profile_store.dart';
import '../settings/settings_ui.dart';

/// The pair, not the model name alone, determines the credential namespace.
typedef ModelChoice = (String, String);

/// Shared by the home shortcut and the conversation header.
Future<ModelChoice?> pickModel(
  BuildContext context,
  List<ModelProfile> profiles,
  String? activeId,
) => showModalBottomSheet<ModelChoice>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: Theme.of(context).colorScheme.surface,
  builder: (context) => Theme(
    data: settingsTheme(Theme.of(context)),
    child: SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .88,
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 12, 12),
                child: Row(
                  children: [
                    CircleAvatar(
                      backgroundColor: Theme.of(context)
                          .colorScheme
                          .primaryContainer,
                      foregroundColor: Theme.of(context)
                          .colorScheme
                          .onPrimaryContainer,
                      child: const Icon(Icons.hub_rounded),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '选择模型',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          Text(
                            '为当前对话选择服务与型号',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭模型选择',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              if (activeId != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: _activeModelCard(context, profiles, activeId),
                ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  children: [
                    ModelGroups(
                      profiles: profiles,
                      activeId: activeId ?? '',
                      busy: false,
                      onSelect: (choice) => Navigator.pop(context, choice),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () => Navigator.pop(context, ('', '')),
                    icon: const Icon(Icons.settings_outlined),
                    label: const Text('管理模型渠道'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  ),
);

Widget _activeModelCard(
  BuildContext context,
  List<ModelProfile> profiles,
  String activeId,
) {
  final profile = profiles.where((item) => item.id == activeId).firstOrNull;
  if (profile == null) return const SizedBox.shrink();
  final colors = Theme.of(context).colorScheme;
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    decoration: BoxDecoration(
      color: colors.primaryContainer.withValues(alpha: .48),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: colors.primary.withValues(alpha: .35)),
    ),
    child: Row(
      children: [
        Icon(Icons.check_circle_rounded, color: colors.primary),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '当前使用',
                style: Theme.of(context).textTheme.labelSmall
                    ?.copyWith(color: colors.onSurfaceVariant),
              ),
              const SizedBox(height: 2),
              Text(
                profile.model.isEmpty ? '尚未选择型号' : profile.model,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              Text(
                '${profile.label} · ${profile.protocol}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// Compact protocol name shown on each channel row in the model list.
String modelProtocolLabel(String protocol) => switch (protocol) {
  'openai' => 'OpenAI 兼容',
  'anthropic' => 'Anthropic 兼容',
  'responses' => 'Responses',
  'gemini' => 'Gemini 兼容',
  'ollama' => 'Ollama 本地',
  _ => protocol.trim().isEmpty ? '自定义协议' : protocol,
};

String _initialOf(String label) {
  final trimmed = label.trim();
  if (trimmed.isEmpty) return '?';
  return String.fromCharCode(trimmed.runes.first).toUpperCase();
}

class ModelGroups extends StatefulWidget {
  const ModelGroups({
    super.key,
    required this.profiles,
    required this.activeId,
    required this.busy,
    required this.onSelect,
    this.onEdit,
    this.onGroup,
    this.title = '我的模型',
    this.initiallyCollapsed = false,
  });

  final List<ModelProfile> profiles;
  final String activeId;
  final bool busy;
  final ValueChanged<ModelChoice> onSelect;
  final ValueChanged<String>? onEdit;
  final void Function(ModelProfile, String)? onGroup;
  final String title;
  final bool initiallyCollapsed;

  @override
  State<ModelGroups> createState() => _ModelGroupsState();
}

class _ModelGroupsState extends State<ModelGroups> {
  final _collapsed = <(bool, String)>{};
  final _expanded = <(bool, String)>{};
  final _open = <(bool, String)>{};
  bool _searching = false;
  String _query = '';
  bool _byService = false;

  Widget _channelHeader(
    BuildContext context, {
    required ColorScheme colors,
    required bool isFolder,
    required String label,
    required bool activeChannel,
    required List<(ModelProfile, String)> rows,
    required (ModelProfile, String)? current,
    required String protocol,
    required bool folded,
    required bool queryEmpty,
    required VoidCallback? onTap,
    required VoidCallback? onFold,
    required bool editable,
    required Key? toggleKey,
  }) {
    final tile = ListTile(
      contentPadding: const EdgeInsets.only(left: 14, right: 6),
      leading: isFolder
          ? CircleAvatar(
              radius: 17,
              backgroundColor: colors.primary.withValues(alpha: .1),
              child: Icon(
                Icons.folder_outlined,
                color: colors.primary,
                size: 18,
              ),
            )
          : CircleAvatar(
              radius: 17,
              backgroundColor: colors.primary.withValues(alpha: .12),
              foregroundColor: colors.primary,
              child: Text(
                _initialOf(label),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
      dense: true,
      horizontalTitleGap: 10,
      title: Text(
        label,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      subtitle: Text(
        isFolder
            ? '${rows.length} 个模型${current == null ? '' : ' · 使用中'}'
            : '${modelProtocolLabel(protocol)} · ${rows.length} 个模型',
        style: TextStyle(
          fontSize: 12,
          color: isFolder && current != null
              ? colors.primary
              : colors.onSurfaceVariant,
        ),
      ),
      onTap: onTap,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!isFolder) ...[
            Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: activeChannel ? colors.primary : colors.outline,
              ),
            ),
            const SizedBox(width: 2),
          ],
          if (queryEmpty)
            IconButton(
              key: toggleKey,
              tooltip: folded ? '展开分组' : '收起分组',
              visualDensity: VisualDensity.compact,
              icon: AnimatedRotation(
                turns: folded ? 0 : .25,
                duration: const Duration(milliseconds: 150),
                child: const Icon(Icons.chevron_right_rounded),
              ),
              onPressed: onFold,
            ),
        ],
      ),
    );
    return editable ? Tooltip(message: '编辑渠道', child: tile) : tile;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final groups = <(bool, String), List<(ModelProfile, String)>>{};
    final labels = <(bool, String), String>{};
    ModelChoice? active;
    var count = 0;
    final query = _query.trim().toLowerCase();
    final hasFolders = widget.profiles.any((p) => p.modelGroups.isNotEmpty);
    for (final p in widget.profiles) {
      final models = p.availableModels;
      if (p.id == widget.activeId) active = (p.id, p.model);
      if (models.isEmpty && p.label.toLowerCase().contains(query)) {
        groups[(false, p.id)] = [];
        labels[(false, p.id)] = p.label;
      }
      for (final id in models) {
        final folder = p.modelGroups[id];
        if (query.isNotEmpty &&
            ![
              p.label,
              p.protocol,
              id,
              folder ?? '',
            ].any((s) => s.toLowerCase().contains(query))) {
          continue;
        }
        final name = _byService ? null : folder;
        final group = (name != null, name ?? p.id);
        labels[group] = name ?? p.label;
        (groups[group] ??= []).add((p, id));
        count++;
      }
    }
    final allExpanded = widget.initiallyCollapsed
        ? groups.keys.every(_open.contains)
        : _collapsed.isEmpty;
    return RadioGroup<ModelChoice>(
      groupValue: active,
      onChanged: (value) {
        if (!widget.busy && value != null && value != active) {
          widget.onSelect(value);
        }
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              Text(
                '$count 个',
                style: Theme.of(context).textTheme.labelMedium
                    ?.copyWith(color: colors.onSurfaceVariant),
              ),
              if (widget.profiles.isNotEmpty) ...[
                IconButton(
                  tooltip: _searching ? '关闭搜索' : '搜索模型',
                  icon: Icon(_searching ? Icons.close : Icons.search_rounded),
                  onPressed: () => setState(() {
                    _searching = !_searching;
                    _query = '';
                  }),
                ),
                IconButton(
                  tooltip: allExpanded ? '全部收起' : '全部展开',
                  icon: Icon(
                    allExpanded
                        ? Icons.unfold_less_rounded
                        : Icons.unfold_more_rounded,
                  ),
                  onPressed: query.isNotEmpty
                      ? null
                      : () => setState(() {
                          if (widget.initiallyCollapsed) {
                            if (allExpanded) {
                              _open.removeWhere(groups.containsKey);
                            } else {
                              _open.addAll(groups.keys);
                            }
                          } else if (_collapsed.isEmpty) {
                            _collapsed.addAll(groups.keys);
                          } else {
                            _collapsed.clear();
                          }
                        }),
                ),
              ],
            ],
          ),
          if (_searching)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: TextField(
                autofocus: true,
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search_rounded),
                  hintText: '搜索模型、分组或渠道',
                  isDense: true,
                ),
                onChanged: (value) => setState(() => _query = value),
              ),
            ),
          if (hasFolders)
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final item in const [(false, '按分组'), (true, '按渠道')])
                  ChoiceChip(
                    label: Text(item.$2),
                    showCheckmark: false,
                    selected: item.$1 == _byService,
                    onSelected: (_) => setState(() {
                      _byService = item.$1;
                      _collapsed.clear();
                      _open.clear();
                    }),
                  ),
              ],
            ),
          if (groups.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Text(
                query.isEmpty ? '还没有模型，添加渠道后即可选择。' : '没有匹配的模型，请换个关键词。',
                textAlign: TextAlign.center,
              ),
            ),
          for (final entry in groups.entries)
            Builder(
              builder: (context) {
                final key = entry.key;
                final rows = entry.value;
                final folded =
                    query.isEmpty &&
                    (widget.initiallyCollapsed
                        ? !_open.contains(key)
                        : _collapsed.contains(key));
                final showAll = _expanded.contains(key);
                final visible = rows.take(showAll ? rows.length : 5).toList();
                final current = rows
                    .where((r) => (r.$1.id, r.$2) == active)
                    .firstOrNull;
                if (current != null && !visible.contains(current)) {
                  visible.last = current;
                }
                final isFolder = key.$1;
                final profile = isFolder
                    ? null
                    : widget.profiles
                          .where((item) => item.id == key.$2)
                          .firstOrNull;
                final activeChannel =
                    !isFolder && profile?.id == widget.activeId;
                final label = labels[key] ?? '';
                void fold() => setState(() {
                  if (widget.initiallyCollapsed) {
                    if (!_open.add(key)) _open.remove(key);
                  } else if (!_collapsed.add(key)) {
                    _collapsed.remove(key);
                  }
                });
                return Card(
                  margin: const EdgeInsets.only(top: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                    side: BorderSide(
                      color: current == null
                          ? colors.outlineVariant
                          : colors.primary.withValues(alpha: .5),
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      _channelHeader(
                        context,
                        colors: colors,
                        isFolder: isFolder,
                        label: label,
                        activeChannel: activeChannel,
                        rows: rows,
                        current: current,
                        protocol: profile?.protocol ?? '',
                        folded: folded,
                        queryEmpty: query.isEmpty,
                        onTap: widget.busy
                            ? null
                            : (!isFolder && widget.onEdit != null
                                  ? () => widget.onEdit!(key.$2)
                                  : fold),
                        onFold: widget.busy ? null : fold,
                        editable: !isFolder && widget.onEdit != null,
                        toggleKey: ValueKey(('group-toggle', key.$1, key.$2)),
                      ),
                      if (!folded) ...[
                        const Divider(height: 1),
                        for (final (p, id) in visible)
                          RadioListTile<ModelChoice>(
                            dense: true,
                            visualDensity: const VisualDensity(vertical: -1),
                            key: ValueKey((p.id, id)),
                            value: (p.id, id),
                            enabled: !widget.busy,
                            selected: (p.id, id) == active,
                            selectedTileColor: colors.primary.withValues(
                              alpha: .09,
                            ),
                            contentPadding: const EdgeInsets.only(
                              left: 6,
                              right: 6,
                            ),
                            title: Text(
                              id,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: (p.id, id) == active
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: key.$1
                                ? Text(p.label)
                                : (_byService && p.modelGroups[id] != null
                                      ? Text(p.modelGroups[id]!)
                                      : null),
                            secondary: widget.onGroup == null
                                ? null
                                : PopupMenuButton<String>(
                                    tooltip: '管理 $id',
                                    enabled: !widget.busy,
                                    itemBuilder: (_) => const [
                                      PopupMenuItem(
                                        value: 'group',
                                        child: Text('移动到分组'),
                                      ),
                                      PopupMenuItem(
                                        value: 'edit',
                                        child: Text('编辑所属渠道'),
                                      ),
                                    ],
                                    onSelected: (value) {
                                      if (value == 'group') {
                                        widget.onGroup!(p, id);
                                      } else {
                                        widget.onEdit?.call(p.id);
                                      }
                                    },
                                  ),
                          ),
                        if (rows.length > 5)
                          TextButton(
                            onPressed: () => setState(() {
                              if (!_expanded.add(key)) _expanded.remove(key);
                            }),
                            child: Text(
                              showAll ? '收起更多' : '查看全部 ${rows.length} 个模型',
                            ),
                          ),
                      ],
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

class ModelGroupDialog extends StatefulWidget {
  const ModelGroupDialog({
    super.key,
    required this.names,
    required this.initial,
  });
  final Iterable<String> names;
  final String initial;
  @override
  State<ModelGroupDialog> createState() => _ModelGroupDialogState();
}

class _ModelGroupDialogState extends State<ModelGroupDialog> {
  late final _name = TextEditingController(text: widget.initial);
  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('移动到分组'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _name,
          autofocus: true,
          maxLength: 32,
          decoration: const InputDecoration(
            labelText: '分组名称',
            hintText: '例如：日常、编程',
          ),
        ),
        Wrap(
          spacing: 6,
          children: [
            for (final name in widget.names)
              ActionChip(label: Text(name), onPressed: () => _name.text = name),
          ],
        ),
        const Text('留空则按所属渠道分组。'),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _name.text.trim()),
        child: const Text('确定'),
      ),
    ],
  );
}
