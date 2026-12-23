import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'model_profile_store.dart';
import 'runtime_dashboard.dart';
import 'chroot_status_card.dart';
import 'settings_ui.dart';
import 'chat_session_store.dart';

enum HomeAction {
  models,
  settings,
  sessions,
  newChat,
  callOptions,
  permissions,
  linux,
  petSettings,
  tasks,
  harness,
  shortcuts,
}

@immutable
class PanelGeometry {
  const PanelGeometry({
    required this.width,
    required this.height,
    required this.travel,
  });

  factory PanelGeometry.forViewport({
    required Size viewport,
    required EdgeInsets safeInsets,
    required bool details,
  }) {
    final availableWidth = (viewport.width - safeInsets.horizontal).clamp(
      0.0,
      double.infinity,
    );
    final availableHeight = (viewport.height - safeInsets.vertical).clamp(
      0.0,
      double.infinity,
    );
    final width = (availableWidth * .90).clamp(
      0.0,
      (availableWidth - 20).clamp(0.0, 460.0),
    );
    final height = (availableHeight * .92).clamp(
      0.0,
      (availableHeight - 20).clamp(0.0, 840.0),
    );
    return PanelGeometry(
      width: width,
      height: height,
      travel: width + 8 + (details ? safeInsets.left : safeInsets.right),
    );
  }

  final double width;
  final double height;
  final double travel;

  double translation({required bool details, required double progress}) =>
      (details ? -1 : 1) * travel * (1 - progress.clamp(0.0, 1.0).toDouble());
}

/// Keep the original pointer sequence on the same surface until release.
class PanelSwipe extends StatefulWidget {
  const PanelSwipe({
    super.key,
    required this.child,
    required this.onAction,
    this.model,
    this.petCard,
    this.chrootLoader,
    this.onManageChroot,
    this.terminalCard,
    this.sessionSnapshot,
    this.onSelectSession,
  });
  final ChatSessionSnapshot? Function()? sessionSnapshot;
  final ValueChanged<String>? onSelectSession;
  final Widget child;
  final ModelProfile? model;
  final Widget? petCard;
  final ChrootEnvironmentLoader? chrootLoader;
  final VoidCallback? onManageChroot;
  final Widget? terminalCard;
  final ValueChanged<HomeAction> onAction;
  @override
  PanelSwipeState createState() => PanelSwipeState();
}

enum _PanelSide { status, shortcuts }

enum _PanelPhase { closed, dragging, settlingOpen, settlingClosed, open }

class PanelSwipeState extends State<PanelSwipe>
    with SingleTickerProviderStateMixin {
  late final AnimationController _progress = AnimationController(vsync: this);
  static const _spring = SpringDescription(
    mass: 1,
    stiffness: 784,
    damping: 56,
  );
  _PanelSide? _side;
  _PanelPhase _phase = _PanelPhase.closed;
  _PanelPhase _phaseBeforeDrag = _PanelPhase.closed;
  double _travel = 1;
  int _motionEpoch = 0;

  bool get _isVisible => _side != null;
  bool get _details => _side == _PanelSide.status;
  double get _direction => _details ? 1 : -1;

  static bool _wasTargetingOpen(_PanelPhase phase) =>
      phase == _PanelPhase.open || phase == _PanelPhase.settlingOpen;

  void open(bool details) {
    if (_isVisible) return;
    setState(() {
      _side = details ? _PanelSide.status : _PanelSide.shortcuts;
      _phase = _PanelPhase.settlingOpen;
    });
    _animateTo(true);
  }

  void close() => _animateTo(false);

  Future<void> _animateTo(
    bool open, {
    double velocity = 0,
    HomeAction? action,
    String? sessionId,
  }) async {
    if (_side == null) return;
    final epoch = ++_motionEpoch;
    _phase = open ? _PanelPhase.settlingOpen : _PanelPhase.settlingClosed;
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
    if (!mounted || epoch != _motionEpoch) return;
    _progress.value = end;
    if (open) {
      _phase = _PanelPhase.open;
    } else {
      setState(() {
        _phase = _PanelPhase.closed;
        _side = null;
      });
      if (action != null && mounted) widget.onAction(action);
      if (sessionId != null && mounted) widget.onSelectSession?.call(sessionId);
    }
  }

  void _start(DragStartDetails _) {
    ++_motionEpoch;
    _phaseBeforeDrag = _phase;
    _progress.stop();
    _phase = _PanelPhase.dragging;
  }

  void _update(DragUpdateDetails event) {
    final dx = event.delta.dx;
    if (_phase != _PanelPhase.dragging || dx == 0) return;
    if (_side == null) {
      setState(() {
        _side = dx > 0 ? _PanelSide.status : _PanelSide.shortcuts;
      });
    }
    _progress.value = (_progress.value + dx * _direction / _travel).clamp(
      0.0,
      1.0,
    );
  }

  void _end(DragEndDetails event) {
    if (_phase != _PanelPhase.dragging) return;
    if (_side == null) {
      _phase = _PanelPhase.closed;
      return;
    }
    final speed = (event.primaryVelocity ?? 0) * _direction;
    final threshold = _wasTargetingOpen(_phaseBeforeDrag) ? .68 : .32;
    final open = speed.abs() >= 480 ? speed > 0 : _progress.value >= threshold;
    _animateTo(open, velocity: speed / _travel);
  }

  void _cancelDrag() {
    if (_phase != _PanelPhase.dragging) return;
    if (_side == null) {
      _phase = _PanelPhase.closed;
      return;
    }
    _animateTo(_wasTargetingOpen(_phaseBeforeDrag));
  }

  @override
  void dispose() {
    ++_motionEpoch;
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final details = _details;
    final insets = MediaQuery.paddingOf(context);
    final geometry = PanelGeometry.forViewport(
      viewport: MediaQuery.sizeOf(context),
      safeInsets: insets,
      details: details,
    );
    _travel = geometry.travel;
    return PopScope(
      canPop: !_isVisible,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _isVisible) _animateTo(false);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        dragStartBehavior: DragStartBehavior.down,
        onHorizontalDragStart: _start,
        onHorizontalDragUpdate: _update,
        onHorizontalDragEnd: _end,
        onHorizontalDragCancel: _cancelDrag,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ExcludeFocus(
              excluding: _isVisible,
              child: RepaintBoundary(child: widget.child),
            ),
            if (_isVisible) ...[
              FadeTransition(
                opacity: _progress,
                child: ModalBarrier(
                  color: const Color(0x70060A10),
                  semanticsLabel: '关闭侧栏',
                  onDismiss: close,
                ),
              ),
              SafeArea(
                child: Align(
                  alignment: details
                      ? Alignment.centerLeft
                      : Alignment.centerRight,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: AnimatedBuilder(
                      animation: _progress,
                      builder: (_, child) => Transform.translate(
                        offset: Offset(
                          geometry.translation(
                            details: details,
                            progress: _progress.value,
                          ),
                          0,
                        ),
                        child: child,
                      ),
                      child: RepaintBoundary(
                        child: SizedBox(
                          key: const ValueKey('home-drawer'),
                          width: geometry.width,
                          height: geometry.height,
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
                                            details ? '状态详情' : '会话信息',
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
                                          onPressed: close,
                                          icon: const Icon(Icons.close_rounded),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Expanded(
                                    child: details
                                        ? _DetailsPanel(
                                            snapshot: widget.sessionSnapshot
                                                ?.call(),
                                            onSelect: (id) => _animateTo(
                                              false,
                                              sessionId: id,
                                            ),
                                            onSessions: () => _animateTo(
                                              false,
                                              action: HomeAction.sessions,
                                            ),
                                            petCard: widget.petCard,
                                            chrootLoader: widget.chrootLoader,
                                            onManageChroot:
                                                widget.onManageChroot,
                                            terminalCard: widget.terminalCard,
                                            onModels: () => _animateTo(
                                              false,
                                              action: HomeAction.models,
                                            ),
                                          )
                                        : _ShortcutPanel(
                                            snapshot: widget.sessionSnapshot
                                                ?.call(),
                                            model: widget.model,
                                            onCallOptions: () => _animateTo(
                                              false,
                                              action: HomeAction.callOptions,
                                            ),
                                            onPermissions: () => _animateTo(
                                              false,
                                              action: HomeAction.permissions,
                                            ),
                                            onLinux: () => _animateTo(
                                              false,
                                              action: HomeAction.linux,
                                            ),
                                            onPetSettings: () => _animateTo(
                                              false,
                                              action: HomeAction.petSettings,
                                            ),
                                            onAction: (action) => _animateTo(
                                              false,
                                              action: action,
                                            ),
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

class _ShortcutPanel extends StatelessWidget {
  const _ShortcutPanel({
    this.snapshot,
    this.model,
    required this.onAction,
    this.onCallOptions,
    this.onPermissions,
    this.onLinux,
    this.onPetSettings,
  });
  final ValueChanged<HomeAction> onAction;
  final ChatSessionSnapshot? snapshot;
  final ModelProfile? model;
  final VoidCallback? onCallOptions;
  final VoidCallback? onPermissions;
  final VoidCallback? onLinux;
  final VoidCallback? onPetSettings;
  @override
  Widget build(BuildContext context) {
    return _SessionInfoPanel(
      children: [
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 16, 12, 22),
          child: Text(
            '当前聊天 · Dragonbone',
            style: Theme.of(context).textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        _ConversationStatsCard(snapshot: snapshot),
        _InfoCard(
          children: [
            _InfoRow(
              icon: Icons.folder_outlined,
              title: '对话详情',
              value: '本机保存',
              onTap: () => onAction(HomeAction.sessions),
            ),
            _InfoRow(
              icon: Icons.memory_outlined,
              title: '我的模型',
              value: model?.model ?? '未选择',
              onTap: () => onAction(HomeAction.models),
            ),
            _InfoRow(
              icon: Icons.tune_rounded,
              title: '思考与上下文',
              value: '本次调用',
              onTap: onCallOptions,
            ),
            _InfoRow(
              icon: Icons.shield_outlined,
              title: '权限管理',
              value: '按需授权',
              onTap: onPermissions,
            ),
            _InfoRow(
              icon: Icons.terminal_rounded,
              title: 'Linux 环境',
              value: '本机',
              onTap: onLinux,
            ),
            _InfoRow(
              icon: Icons.pets_outlined,
              title: '桌宠',
              value: '外观与互动',
              onTap: onPetSettings,
            ),
          ],
        ),
        _InfoCard(
          children: [
            _InfoRow(
              icon: Icons.checklist_rounded,
              title: '任务与工具记录',
              onTap: () => onAction(HomeAction.tasks),
            ),
            _InfoRow(
              icon: Icons.bolt_outlined,
              title: '快捷指令插件',
              onTap: () => onAction(HomeAction.shortcuts),
            ),
            _InfoRow(
              icon: Icons.extension_outlined,
              title: 'Harness 主机与插件',
              onTap: () => onAction(HomeAction.harness),
            ),
          ],
        ),
        _InfoCard(
          children: [
            _InfoRow(
              icon: Icons.settings_outlined,
              title: '设置',
              onTap: () => onAction(HomeAction.settings),
            ),
          ],
        ),
        const SizedBox(height: 18),
      ],
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.title,
    this.value,
    this.onTap,
  });
  final IconData icon;
  final String title;
  final String? value;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      child: ListTile(
        minVerticalPadding: 13,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        leading: Icon(icon, color: colors.onSurfaceVariant, size: 26),
        title: Text(title),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (value != null)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 150),
                child: Text(
                  value!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall
                      ?.copyWith(color: colors.onSurfaceVariant),
                ),
              ),
            if (onTap != null) ...[
              const SizedBox(width: 8),
              Icon(Icons.chevron_right_rounded, color: colors.onSurfaceVariant),
            ],
          ],
        ),
        onTap: onTap,
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 18),
      color: colors.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(26),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(children: children),
      ),
    );
  }
}

class _SessionInfoPanel extends StatelessWidget {
  const _SessionInfoPanel({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
    children: children,
  );
}

class _ConversationStatsCard extends StatefulWidget {
  const _ConversationStatsCard({this.snapshot});
  final ChatSessionSnapshot? snapshot;
  @override
  State<_ConversationStatsCard> createState() => _ConversationStatsCardState();
}

class _ConversationStatsCardState extends State<_ConversationStatsCard> {
  late final Future<ChatSessionSnapshot>? _snapshot = widget.snapshot == null
      ? const ChatSessionStore().load()
      : null;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 18),
      color: colors.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(26),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 24, 22, 24),
        child: FutureBuilder<ChatSessionSnapshot>(
          future: _snapshot,
          builder: (context, state) {
            final snapshot = widget.snapshot ?? state.data;
            final current = snapshot?.current;
            final values = [
              ('${current?.messages.length ?? 0}', '本地消息'),
              ('${snapshot?.sessions.length ?? 0}', '会话'),
              (
                current?.model?.isNotEmpty == true ? current!.model! : '自动',
                '当前模型',
              ),
            ];
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    for (final item in values.indexed)
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(right: item.$1 == 2 ? 0 : 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.$2.$1,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleLarge?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 5),
                              Text(
                                item.$2.$2,
                                style: theme.textTheme.labelLarge?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 20),
                Text(
                  '会话状态',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                const SizedBox(height: 7),
                Row(
                  children: [
                    Icon(
                      Icons.lock_outline_rounded,
                      size: 18,
                      color: colors.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '会话保存在本机 · Token 用量由模型服务管理',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Let the footer join the scroll content when landscape or large text leaves
/// too little room for a useful viewport above a pinned footer.
class _PanelContent extends StatelessWidget {
  const _PanelContent({required this.children, required this.footer});

  final List<Widget> children;
  final Widget footer;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (constraints.maxHeight < MediaQuery.textScalerOf(context).scale(180)) {
        return ListView(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          children: [...children, footer],
        );
      }
      return Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: children,
            ),
          ),
          footer,
        ],
      );
    },
  );
}

class _DetailsPanel extends StatefulWidget {
  const _DetailsPanel({
    required this.snapshot,
    required this.onSelect,
    required this.onSessions,
    required this.onModels,
    this.petCard,
    this.chrootLoader,
    this.onManageChroot,
    this.terminalCard,
  });
  final VoidCallback onModels;
  final ChatSessionSnapshot? snapshot;
  final ValueChanged<String> onSelect;
  final VoidCallback onSessions;
  final Widget? petCard;
  final ChrootEnvironmentLoader? chrootLoader;
  final VoidCallback? onManageChroot;
  final Widget? terminalCard;
  @override
  State<_DetailsPanel> createState() => _DetailsPanelState();
}

class _DetailsPanelState extends State<_DetailsPanel> {
  static const _key = 'home.visibleCards.v2';
  static const _legacyKey = 'home.visibleCards.v1';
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
      DashboardCard.terminal,
      DashboardCard.pet,
    ];
    try {
      final prefs = await SharedPreferences.getInstance();
      final names =
          prefs.getStringList(_key) ?? prefs.getStringList(_legacyKey);
      if (names != null) {
        cards = names
            .map(
              (name) =>
                  DashboardCard.values.where((c) => c.name == name).firstOrNull,
            )
            .whereType<DashboardCard>()
            .toSet()
            .toList();
        if (prefs.getStringList(_key) == null &&
            !cards.contains(DashboardCard.pet)) {
          cards.add(DashboardCard.pet);
        }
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
    final recent =
        (widget.snapshot?.sessions ?? const <ChatSession>[])
            .where((session) => session.id != widget.snapshot?.currentId)
            .toList()
          ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return _PanelContent(
      footer: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (cards.contains(DashboardCard.pet) &&
                widget.petCard != null) ...[
              widget.petCard!,
              const SizedBox(height: 8),
            ],
            OutlinedButton.icon(
              onPressed: _saving ? null : _manage,
              icon: const Icon(Icons.dashboard_customize_outlined),
              label: const Text('添加或管理卡片'),
            ),
          ],
        ),
      ),
      children: [
        if (widget.snapshot != null)
          Card(
            margin: const EdgeInsets.only(bottom: 12),
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.forum_outlined),
                  title: const Text('本机会话'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: widget.onSessions,
                ),
                for (final session in recent.take(3))
                  ListTile(
                    key: ValueKey('recent-${session.id}'),
                    leading: const Icon(
                      Icons.chat_bubble_outline_rounded,
                      size: 19,
                    ),
                    title: Text(
                      session.title == '新对话' ? '未命名会话' : session.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      '${session.messages.length} 条消息 · ${session.model ?? '自动'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => widget.onSelect(session.id),
                  ),
              ],
            ),
          ),
        if (cards.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text('还没有状态卡片，点击下方添加。', textAlign: TextAlign.center),
          )
        else
          RuntimeDashboard(
            cards: cards.where((card) => card != DashboardCard.pet).toList(),
            chrootLoader: widget.chrootLoader,
            onManageChroot: widget.onManageChroot,
            terminalCard: widget.terminalCard,
            onManageModels: widget.onModels,
            onRemove: (card) => _save([...cards]..remove(card)),
          ),
      ],
    );
  }
}
