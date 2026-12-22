import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_history_store.dart';
import 'model_profile_store.dart';
import 'runtime_dashboard.dart';
import 'settings_ui.dart';

enum HomeAction { chat, models, settings, newChat, pet }

/// Keep the original pointer sequence on the same surface until release.
class PanelSwipe extends StatefulWidget {
  const PanelSwipe({
    super.key,
    required this.child,
    required this.onAction,
    this.model,
  });
  final Widget child;
  final ModelProfile? model;
  final ValueChanged<HomeAction> onAction;
  @override
  PanelSwipeState createState() => PanelSwipeState();
}

class PanelSwipeState extends State<PanelSwipe>
    with SingleTickerProviderStateMixin {
  late final _progress = AnimationController(vsync: this);
  static const _spring = SpringDescription(
    mass: 1,
    stiffness: 784,
    damping: 56,
  );
  bool? _details;
  bool _targetOpen = false;
  bool _dragging = false;
  double _travel = 1;
  double get _direction => _details == true ? -1 : 1;

  void open(bool details) {
    if (_details != null) return;
    setState(() => _details = details);
    _settle(true);
  }

  Future<void> _settle(
    bool open, {
    double velocity = 0,
    HomeAction? action,
  }) async {
    if (_details == null) return;
    _dragging = false;
    _targetOpen = open;
    final end = open ? 1.0 : 0.0;
    final start = _progress.value;
    _progress.stop();
    if ((end - start).abs() > .001 &&
        !MediaQuery.disableAnimationsOf(context)) {
      // Preserve velocity at lift-off without bouncing past either edge.
      final limit = (end - start).abs() * 28;
      final speed = open
          ? velocity.clamp(0.0, limit)
          : velocity.clamp(-limit, 0.0);
      try {
        await _progress
            .animateWith(
              SpringSimulation(
                _spring,
                start,
                end,
                speed,
                tolerance: const Tolerance(distance: .001, velocity: .04),
              ),
            )
            .orCancel;
      } on TickerCanceled {
        // A new drag owns the animation, or the home page was disposed.
        return;
      }
    }
    if (!mounted) return;
    _progress.value = end;
    if (!open) {
      setState(() => _details = null);
      if (action != null) widget.onAction(action);
    }
  }

  void _start(DragStartDetails _) {
    _progress.stop();
    _dragging = true;
  }

  void _update(DragUpdateDetails event) {
    final dx = event.delta.dx;
    if (!_dragging || dx == 0) return;
    if (_details == null) setState(() => _details = dx < 0);
    _progress.value = (_progress.value + dx * _direction / _travel).clamp(
      0.0,
      1.0,
    );
  }

  void _end(DragEndDetails event) {
    if (!_dragging) return;
    _dragging = false;
    final speed = (event.primaryVelocity ?? 0) * _direction;
    final threshold = _targetOpen ? .68 : .32;
    final open = speed.abs() >= 480 ? speed > 0 : _progress.value >= threshold;
    _settle(open, velocity: speed / _travel);
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final details = _details;
    final insets = MediaQuery.paddingOf(context);
    final width = (MediaQuery.sizeOf(context).width - insets.horizontal - 38)
        .clamp(1.0, 420.0);
    _travel = width + 8 + (details == true ? insets.right : insets.left);
    return PopScope(
      canPop: details == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _details != null) _settle(false);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        dragStartBehavior: DragStartBehavior.down,
        onHorizontalDragStart: _start,
        onHorizontalDragUpdate: _update,
        onHorizontalDragEnd: _end,
        onHorizontalDragCancel: () {
          if (_dragging) _settle(_targetOpen);
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            ExcludeFocus(
              excluding: details != null,
              child: RepaintBoundary(child: widget.child),
            ),
            if (details != null) ...[
              FadeTransition(
                opacity: _progress,
                child: ModalBarrier(
                  color: const Color(0x70060A10),
                  semanticsLabel: '关闭侧栏',
                  onDismiss: () => _settle(false),
                ),
              ),
              SafeArea(
                child: Align(
                  alignment: details
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: AnimatedBuilder(
                      animation: _progress,
                      builder: (_, child) => Transform.translate(
                        offset: Offset(
                          -_direction * _travel * (1 - _progress.value),
                          0,
                        ),
                        child: child,
                      ),
                      child: RepaintBoundary(
                        child: SizedBox(
                          key: const ValueKey('home-drawer'),
                          width: width,
                          child: Theme(
                            data: settingsTheme(Theme.of(context)),
                            child: Material(
                              color: Theme.of(context).scaffoldBackgroundColor,
                              borderRadius: BorderRadius.circular(26),
                              clipBehavior: Clip.antiAlias,
                              elevation: 12,
                              child: Column(
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      18,
                                      8,
                                      6,
                                      4,
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            details ? '状态详情' : '快捷功能',
                                            style: Theme.of(context)
                                                .textTheme
                                                .titleLarge
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w700,
                                                ),
                                          ),
                                        ),
                                        IconButton(
                                          tooltip: '关闭面板',
                                          onPressed: () => _settle(false),
                                          icon: const Icon(Icons.close_rounded),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Expanded(
                                    child: details
                                        ? _DetailsPanel(
                                            onModels: () => _settle(
                                              false,
                                              action: HomeAction.models,
                                            ),
                                          )
                                        : _ShortcutPanel(
                                            model: widget.model,
                                            onAction: (action) =>
                                                _settle(false, action: action),
                                          ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

enum ShellPreview {
  conversation('新对话', Icons.add_comment_outlined, '独立会话还未接入，当前对话会保留。'),
  plan('计划模式', Icons.checklist_rounded, '先拟定计划，再确认执行。此处仅预览界面，不会改变模型调用。'),
  progress('进度', Icons.timeline_rounded, '暂无任务进度'),
  background('后台', Icons.layers_outlined, '暂无后台任务'),
  agents('子代理', Icons.account_tree_outlined, '暂无子代理');

  const ShellPreview(this.title, this.icon, this.message);
  final String title;
  final IconData icon;
  final String message;
}

Future<void> showShellPreview(BuildContext context, ShellPreview item) =>
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Icon(
                item.icon,
                size: 36,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(height: 12),
              Text(
                item.title,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 10),
              Text(item.message, textAlign: TextAlign.center),
              if (item == ShellPreview.plan) ...[
                const SizedBox(height: 16),
                for (final step in const ['梳理需求', '确认计划', '执行与验证'].indexed)
                  ListTile(
                    leading: CircleAvatar(
                      radius: 14,
                      child: Text('${step.$1 + 1}'),
                    ),
                    title: Text(step.$2),
                  ),
              ],
              const SizedBox(height: 16),
              Text(
                '界面预览 · 功能尚未启用',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 16),
              FilledButton.tonal(
                onPressed: () => Navigator.pop(context),
                child: const Text('返回'),
              ),
            ],
          ),
        ),
      ),
    );

class _ShortcutPanel extends StatelessWidget {
  const _ShortcutPanel({this.model, required this.onAction});
  final ValueChanged<HomeAction> onAction;
  final ModelProfile? model;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget preview(ShellPreview item) => ListTile(
      leading: Icon(item.icon),
      title: Text(item.title),
      trailing: Text(
        '预览',
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: colors.onSurfaceVariant),
      ),
      onTap: () => showShellPreview(context, item),
    );
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              FilledButton.tonalIcon(
                onPressed: () => onAction(HomeAction.newChat),
                icon: const Icon(Icons.add_rounded),
                label: const Text('新对话'),
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.chat_bubble_outline_rounded),
                      title: const Text('继续对话'),
                      subtitle: Text(
                        model?.model ?? '选择模型',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () => onAction(HomeAction.chat),
                    ),
                    const Divider(height: 1, indent: 52),
                    ListTile(
                      leading: const Icon(Icons.notes_rounded),
                      title: const Text('对话详情'),
                      onTap: () => showModalBottomSheet<void>(
                        context: context,
                        showDragHandle: true,
                        isScrollControlled: true,
                        builder: (context) => SafeArea(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  '对话详情',
                                  style: Theme.of(context).textTheme.titleLarge,
                                ),
                                const SizedBox(height: 16),
                                Text('当前渠道：${model?.label ?? "未配置"}'),
                                Text('当前模型：${model?.model ?? "未选择"}'),
                                FutureBuilder<ChatHistorySnapshot>(
                                  future: const ChatHistoryStore().load(),
                                  builder: (_, snapshot) => Text(
                                    snapshot.hasError ||
                                            snapshot.data?.recovered == true
                                        ? '本机记录暂不可用'
                                        : snapshot.hasData
                                        ? '本机已保存 ${snapshot.data!.messages.length} 条消息'
                                        : '正在读取本机记录…',
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    ListTile(
                      leading: const Icon(Icons.hub_outlined),
                      title: const Text('我的模型'),
                      onTap: () => onAction(HomeAction.models),
                    ),
                    ListTile(
                      leading: const Icon(Icons.pets_rounded),
                      title: const Text('桌宠与互动'),
                      onTap: () => onAction(HomeAction.pet),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (final item in ShellPreview.values.skip(1))
                      preview(item),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
          child: Material(
            color: colors.surfaceContainerHigh,
            elevation: 4,
            shadowColor: Colors.black26,
            clipBehavior: Clip.antiAlias,
            shape: StadiumBorder(
              side: BorderSide(color: colors.outlineVariant),
            ),
            child: ListTile(
              leading: Icon(Icons.settings_outlined, color: colors.primary),
              title: const Text('设置'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => onAction(HomeAction.settings),
            ),
          ),
        ),
      ],
    );
  }
}

class _DetailsPanel extends StatefulWidget {
  const _DetailsPanel({required this.onModels});
  final VoidCallback onModels;
  @override
  State<_DetailsPanel> createState() => _DetailsPanelState();
}

class _DetailsPanelState extends State<_DetailsPanel> {
  static const _key = 'home.visibleCards.v1';
  List<DashboardCard>? _cards;
  bool _saving = false;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    List<DashboardCard> cards = const [
      DashboardCard.model,
      DashboardCard.runtime,
      DashboardCard.chroot,
    ];
    try {
      final names = (await SharedPreferences.getInstance()).getStringList(_key);
      if (names != null) {
        cards = names
            .map(
              (name) =>
                  DashboardCard.values.where((c) => c.name == name).firstOrNull,
            )
            .whereType<DashboardCard>()
            .toSet()
            .toList();
      }
    } catch (_) {
      /* Use defaults if preferences are temporarily unavailable. */
    }
    if (mounted) setState(() => _cards = cards);
  }

  Future<void> _save(List<DashboardCard> cards) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final ok = await (await SharedPreferences.getInstance()).setStringList(
        _key,
        cards.map((c) => c.name).toList(),
      );
      if (!ok) throw StateError('Save failed');
      if (mounted) setState(() => _cards = cards);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('卡片布局暂时无法保存')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _manage() async {
    final selected = [..._cards!];
    final result = await showModalBottomSheet<List<DashboardCard>>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('管理卡片', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                for (final card in DashboardCard.values)
                  CheckboxListTile(
                    secondary: Icon(card.icon),
                    title: Text(card.label),
                    checkboxShape: const CircleBorder(),
                    value: selected.contains(card),
                    onChanged: (value) => update(() {
                      if (value == true) {
                        selected.add(card);
                      } else {
                        selected.remove(card);
                      }
                    }),
                  ),
                const SizedBox(height: 10),
                FilledButton(
                  onPressed: () => Navigator.pop(context, selected),
                  child: const Text('保存布局'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (mounted && result != null) await _save(result);
  }

  @override
  Widget build(BuildContext context) {
    final cards = _cards;
    if (cards == null) return const Center(child: CircularProgressIndicator());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              if (cards.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('还没有状态卡片，点击下方添加。', textAlign: TextAlign.center),
                )
              else
                RuntimeDashboard(
                  cards: cards,
                  onManageModels: widget.onModels,
                  onRemove: (card) => _save([...cards]..remove(card)),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
          child: OutlinedButton.icon(
            onPressed: _saving ? null : _manage,
            icon: const Icon(Icons.dashboard_customize_outlined),
            label: const Text('添加或管理卡片'),
          ),
        ),
      ],
    );
  }
}
