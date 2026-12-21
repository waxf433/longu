import 'package:flutter/material.dart';

import 'model_profile_store.dart';

/// The pair, not the model name alone, determines the credential namespace.
typedef ModelChoice = (String, String);

class ModelGroups extends StatefulWidget {
  const ModelGroups({
    super.key,
    required this.profiles,
    required this.activeId,
    required this.busy,
    required this.onSelect,
    this.onEdit,
    this.onGroup,
  });

  final List<ModelProfile> profiles;
  final String activeId;
  final bool busy;
  final ValueChanged<ModelChoice> onSelect;
  final ValueChanged<String>? onEdit;
  final void Function(ModelProfile, String)? onGroup;

  @override
  State<ModelGroups> createState() => _ModelGroupsState();
}

class _ModelGroupsState extends State<ModelGroups> {
  final _collapsed = <(bool, String)>{};
  final _expanded = <(bool, String)>{};

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final groups = <(bool, String), List<(ModelProfile, String)>>{};
    final labels = <(bool, String), String>{};
    ModelChoice? active;
    var count = 0;
    for (final p in widget.profiles) {
      final models = p.availableModels;
      if (p.id == widget.activeId) active = (p.id, p.model);
      if (models.isEmpty) {
        groups[(false, p.id)] = [];
        labels[(false, p.id)] = p.label;
      }
      for (final id in models) {
        final name = p.modelGroups[id];
        final group = (name != null, name ?? p.id);
        labels[group] = name ?? p.label;
        (groups[group] ??= []).add((p, id));
        count++;
      }
    }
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
                  '我的模型',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              Text('$count 个', style: Theme.of(context).textTheme.labelMedium),
            ],
          ),
          if (groups.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Text('还没有模型，添加渠道后即可选择。'),
            ),
          for (final entry in groups.entries)
            Builder(
              builder: (context) {
                final key = entry.key;
                final rows = entry.value;
                final folded = _collapsed.contains(key);
                final showAll = _expanded.contains(key);
                final visible = rows.take(showAll ? rows.length : 5).toList();
                final current = rows
                    .where((r) => (r.$1.id, r.$2) == active)
                    .firstOrNull;
                if (current != null && !visible.contains(current)) {
                  visible.last = current;
                }
                void fold() => setState(() {
                  if (!_collapsed.add(key)) _collapsed.remove(key);
                });
                return Card(
                  margin: const EdgeInsets.only(top: 12),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      ListTile(
                        contentPadding: const EdgeInsets.only(
                          left: 14,
                          right: 6,
                        ),
                        leading: Icon(
                          key.$1 ? Icons.folder_outlined : Icons.hub_outlined,
                          color: colors.primary,
                        ),
                        title: Text(
                          labels[key]!,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          '${rows.length} 个模型${current == null ? '' : ' · 使用中'}',
                        ),
                        onTap: widget.busy
                            ? null
                            : (!key.$1 && widget.onEdit != null
                                  ? () => widget.onEdit!(key.$2)
                                  : fold),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (!key.$1 && widget.onEdit != null)
                              IconButton(
                                tooltip: '编辑渠道',
                                icon: const Icon(Icons.tune_rounded),
                                onPressed: widget.busy
                                    ? null
                                    : () => widget.onEdit!(key.$2),
                              ),
                            IconButton(
                              tooltip: folded ? '展开分组' : '收起分组',
                              icon: Icon(
                                folded ? Icons.expand_more : Icons.expand_less,
                              ),
                              onPressed: fold,
                            ),
                          ],
                        ),
                      ),
                      if (!folded) ...[
                        const Divider(height: 1),
                        for (final (p, id) in visible)
                          RadioListTile<ModelChoice>(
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
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: key.$1 ? Text(p.label) : null,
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
