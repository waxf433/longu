import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../chat/chat_session_store.dart';
import '../models/model_profile_store.dart';
import '../settings/settings_ui.dart';

enum HomeAction {
  models,
  settings,
  sessions,
  statusCards,
  callOptions,
  permissions,
  linux,
  petSettings,
  tasks,
  agents,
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
    // The conversation drawer follows the 2.0 left-hand design and leaves
    // enough of the chat visible behind the scrim.  The management drawer on
    // the right keeps the wider, information-dense layout for now.
    final width = (availableWidth * (details ? .78 : .90)).clamp(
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
    this.sessionSnapshot,
    this.onSelectSession,
  });
  final ChatSessionSnapshot? Function()? sessionSnapshot;
  final ValueChanged<String>? onSelectSession;
  final Widget child;
  final ModelProfile? model;
  final Widget? petCard;
  final ValueChanged<HomeAction> onAction;
  @override
  PanelSwipeState createState() => PanelSwipeState();
}

enum _PanelSide { conversations, shortcuts }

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
  bool get _details => _side == _PanelSide.conversations;
  double get _direction => _details ? 1 : -1;

  static bool _wasTargetingOpen(_PanelPhase phase) =>
      phase == _PanelPhase.open || phase == _PanelPhase.settlingOpen;

  void open(bool details) {
    if (_isVisible) return;
    setState(() {
      _side = details ? _PanelSide.conversations : _PanelSide.shortcuts;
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
        _side = dx > 0 ? _PanelSide.conversations : _PanelSide.shortcuts;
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
    // 抽屉与聊天 Scaffold 同级，搜索键盘不会自动收缩抽屉。
    final keyboardInset = details
        ? MediaQuery.viewInsetsOf(context).bottom
        : 0.0;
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
                minimum: EdgeInsets.only(bottom: keyboardInset),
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
                                  if (keyboardInset == 0)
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
                                              details ? '本机对话' : '会话信息',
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
                                            icon: const Icon(
                                              Icons.close_rounded,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  Expanded(
                                    child: details
                                        ? _ConversationDrawer(
                                            snapshot: widget.sessionSnapshot
                                                ?.call(),
                                            onSelect: (id) => _animateTo(
                                              false,
                                              sessionId: id,
                                            ),
                                          )
                                        : _ShortcutPanel(
                                            snapshot: widget.sessionSnapshot
                                                ?.call(),
                                            model: widget.model,
                                            petCard: widget.petCard,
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
    this.petCard,
    required this.onAction,
  });
  final ValueChanged<HomeAction> onAction;
  final ChatSessionSnapshot? snapshot;
  final ModelProfile? model;
  final Widget? petCard;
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
        if (petCard != null) ...[petCard!, const SizedBox(height: 12)],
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
              icon: Icons.groups_outlined,
              title: '子代理',
              value: '成员与进度',
              onTap: () => onAction(HomeAction.agents),
            ),
            _InfoRow(
              icon: Icons.tune_rounded,
              title: '思考与上下文',
              value: '本次调用',
              onTap: () => onAction(HomeAction.callOptions),
            ),
            _InfoRow(
              icon: Icons.shield_outlined,
              title: '权限管理',
              value: '按需授权',
              onTap: () => onAction(HomeAction.permissions),
            ),
            _InfoRow(
              icon: Icons.terminal_rounded,
              title: 'Linux 环境',
              value: '本机',
              onTap: () => onAction(HomeAction.linux),
            ),
            _InfoRow(
              icon: Icons.pets_outlined,
              title: '桌宠',
              value: '外观与互动',
              onTap: () => onAction(HomeAction.petSettings),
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
              icon: Icons.dashboard_outlined,
              title: '状态卡片',
              onTap: () => onAction(HomeAction.statusCards),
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

/// Left drawer for the 2.0 local-only conversation navigation.
///
/// The drawer deliberately has no status cards or secondary actions.  It only
/// filters the persisted session titles and hands the stable session id back to
/// the chat screen, which keeps drafts, attachments and task ownership in the
/// existing ChatScreen state.
class _ConversationDrawer extends StatefulWidget {
  const _ConversationDrawer({required this.snapshot, required this.onSelect});

  final ChatSessionSnapshot? snapshot;
  final ValueChanged<String> onSelect;

  @override
  State<_ConversationDrawer> createState() => _ConversationDrawerState();
}

class _ConversationDrawerState extends State<_ConversationDrawer> {
  final _query = TextEditingController();
  // 只在本次打开期间保留完整列表的位置，不保存搜索词或各次筛选的偏移。
  final _scrollBucket = PageStorageBucket();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  String _dateLabel(ChatSession session, DateTime now) {
    final updated = session.updatedAt > 0
        ? DateTime.fromMillisecondsSinceEpoch(session.updatedAt)
        : DateTime.fromMillisecondsSinceEpoch(0);
    if (DateUtils.isSameDay(updated, now)) return '今天';
    final yesterday = now.subtract(const Duration(days: 1));
    if (DateUtils.isSameDay(updated, yesterday)) return '昨天';
    return '更早';
  }

  @override
  Widget build(BuildContext context) {
    // Opening the drawer must remain non-blocking even while the chat screen
    // is still loading its snapshot.  An empty, non-animated state avoids
    // trapping callers in `pumpAndSettle` and does not invent a session.
    final snapshot = widget.snapshot ?? const ChatSessionSnapshot();

    final query = _query.text.trim().toLowerCase();
    final sessions = snapshot.sessions.toList()
      ..sort((a, b) {
        final byActivity = b.updatedAt.compareTo(a.updatedAt);
        return byActivity != 0 ? byActivity : b.id.compareTo(a.id);
      });
    final filtered = query.isEmpty
        ? sessions
        : sessions
              .where((session) => session.title.toLowerCase().contains(query))
              .toList();
    final now = DateTime.now();
    final rows = <Widget>[];
    String? previousLabel;
    for (final session in filtered) {
      final label = _dateLabel(session, now);
      if (label != previousLabel) {
        rows.add(
          Padding(
            padding: EdgeInsets.only(top: rows.isEmpty ? 8 : 18, bottom: 6),
            child: Text(
              label,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        );
        previousLabel = label;
      }
      final selected = session.id == snapshot.currentId;
      rows.add(
        Material(
          color: selected
              ? Theme.of(context).colorScheme.primaryContainer
                    .withValues(alpha: .72)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          child: ListTile(
            key: ValueKey('conversation-${session.id}'),
            dense: false,
            contentPadding: const EdgeInsets.symmetric(horizontal: 14),
            title: Text(
              session.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
            onTap: () => widget.onSelect(session.id),
          ),
        ),
      );
    }

    final empty = filtered.isEmpty;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: TextField(
            controller: _query,
            autofocus: false,
            onChanged: (_) => setState(() {}),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: '搜索对话',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _query.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '清空搜索',
                      onPressed: () {
                        _query.clear();
                        setState(() {});
                      },
                      icon: const Icon(Icons.clear_rounded),
                    ),
            ),
          ),
        ),
        Expanded(
          child: empty
              ? Center(
                  child: Text(
                    query.isEmpty ? '暂无对话' : '没有找到对话',
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                )
              : PageStorage(
                  bucket: _scrollBucket,
                  child: ListView(
                    key: query.isEmpty
                        ? const PageStorageKey('all-conversations')
                        : ValueKey(query),
                    primary: false,
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                    children: rows,
                  ),
                ),
        ),
      ],
    );
  }
}
