import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'model_profile_store.dart';
import 'runtime_dashboard.dart';
import 'chroot_status_card.dart';
import 'settings_ui.dart';

enum HomeAction { models, settings, sessions, newChat }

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
    final width = (availableWidth * .82).clamp(
      0.0,
      (availableWidth - 16).clamp(0.0, 320.0),
    );
    final height = (availableHeight * .78).clamp(
      0.0,
      (availableHeight - 16).clamp(0.0, 640.0),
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
  });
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
                                          onPressed: close,
                                          icon: const Icon(Icons.close_rounded),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Expanded(
                                    child: details
                                        ? _DetailsPanel(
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
                                            model: widget.model,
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

enum ShellPreview {
  plan('计划模式', Icons.checklist_rounded, '此功能目前仅提供界面预览，不会改变模型调用。'),
  progress('进度', Icons.timeline_rounded, '暂无任务进度'),
  background('后台', Icons.layers_outlined, '暂无后台任务'),
  agents('子代理', Icons.account_tree_outlined, '暂无子代理');

  const ShellPreview(this.title, this.icon, this.message);
  final String title;
  final IconData icon;
  final String message;
}

class _ShortcutPanel extends StatelessWidget {
  const _ShortcutPanel({this.model, required this.onAction});
  final ValueChanged<HomeAction> onAction;
  final ModelProfile? model;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget bar({
      required IconData icon,
      required String title,
      String? subtitle,
      required VoidCallback onTap,
    }) => Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        leading: Icon(icon, color: colors.primary),
        title: Text(title),
        subtitle: subtitle == null ? null : Text(subtitle),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: onTap,
      ),
    );
    Widget expandable(ShellPreview item) => Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        leading: Icon(item.icon, color: colors.primary),
        title: Text(item.title),
        subtitle: Text(item.message),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        children: [
          if (item == ShellPreview.plan)
            for (final step in const ['梳理需求', '确认计划', '执行与验证'].indexed)
              ListTile(
                dense: true,
                leading: CircleAvatar(
                  radius: 12,
                  child: Text('${step.$1 + 1}'),
                ),
                title: Text(step.$2),
                subtitle: Text(step.$1 == 0 ? '等待启用计划模式' : '等待前序阶段'),
              ),
          if (item == ShellPreview.plan)
            const Align(
              alignment: Alignment.centerLeft,
              child: Text('仅预览 · 尚未连接计划执行器'),
            ),
          if (item != ShellPreview.plan)
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                item == ShellPreview.progress
                    ? '当前无可展开的运行进度。'
                    : item == ShellPreview.background
                    ? '当前无后台任务；应用不会伪造运行状态。'
                    : '当前无子代理任务；子代理执行后可在这里查看详情。',
              ),
            ),
        ],
      ),
    );
    return _PanelContent(
      footer: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
        child: Material(
          color: colors.surfaceContainerHigh,
          elevation: 4,
          shadowColor: Colors.black26,
          clipBehavior: Clip.antiAlias,
          shape: StadiumBorder(side: BorderSide(color: colors.outlineVariant)),
          child: ListTile(
            leading: Icon(Icons.settings_outlined, color: colors.primary),
            title: const Text('设置'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => onAction(HomeAction.settings),
          ),
        ),
      ),
      children: [
        bar(
          icon: Icons.add_comment_outlined,
          title: '对话详情',
          subtitle: '独立会话与历史记录',
          onTap: () => onAction(HomeAction.sessions),
        ),
        bar(
          icon: Icons.hub_outlined,
          title: '我的模型',
          subtitle: '当前会话：${model?.model ?? '选择模型'}',
          onTap: () => onAction(HomeAction.models),
        ),
        for (final item in ShellPreview.values) expandable(item),
        const SizedBox(height: 10),
      ],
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
    required this.onModels,
    this.petCard,
    this.chrootLoader,
    this.onManageChroot,
    this.terminalCard,
  });
  final VoidCallback onModels;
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
    return _PanelContent(
      footer: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (cards.contains(DashboardCard.pet) && widget.petCard != null) ...[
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
