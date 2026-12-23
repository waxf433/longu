import 'dart:async';

import 'package:flutter/material.dart';

import 'linux_tasks.dart';

/// Observes the same Linux runtime as the terminal, Git and chat tools. Tasks
/// have no chat ID or source field, so this is deliberately a device-wide view.
class TaskActivityScreen extends StatefulWidget {
  const TaskActivityScreen({super.key, this.controller});

  final LinuxTaskController? controller;

  @override
  State<TaskActivityScreen> createState() => _TaskActivityScreenState();
}

class _TaskActivityScreenState extends State<TaskActivityScreen> {
  late LinuxTaskController _tasks;
  late List<LinuxTask> _history;

  @override
  void initState() {
    super.initState();
    _bind();
  }

  @override
  void didUpdateWidget(TaskActivityScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller == oldWidget.controller) return;
    _tasks.removeListener(_historyChanged);
    _bind();
  }

  void _bind() {
    _tasks = widget.controller ?? LinuxTaskHub.instance.controller;
    _history = _tasks.history;
    _tasks.addListener(_historyChanged);
    unawaited(_tasks.loadHistory());
  }

  // Load, finish and clear replace the list. Streaming output only needs to
  // rebuild the active card, not reformat every expanded history entry.
  void _historyChanged() {
    if (identical(_history, _tasks.history)) return;
    setState(() => _history = _tasks.history);
  }

  @override
  void dispose() {
    _tasks.removeListener(_historyChanged);
    super.dispose();
  }

  bool _canStop(LinuxTask task) =>
      task.status == LinuxTaskStatus.running &&
      task.id.isNotEmpty &&
      !task.message.startsWith('正在取消');

  Future<void> _confirmStop(LinuxTask task) async {
    final tasks = _tasks;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('停止这项 Linux 任务？'),
        scrollable: true,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(_directory(task)),
            const SizedBox(height: 8),
            _Code(text: task.command),
            const SizedBox(height: 12),
            const Text('停止不会撤销已发生的更改，也不会自动重试。'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('继续运行'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认停止'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    // Output events replace the task object. Check the run, not the snapshot:
    // cancel() targets whichever task is current when called.
    final current = tasks.current;
    if (tasks != _tasks ||
        current == null ||
        current.id != task.id ||
        current.startedAt != task.startedAt ||
        !_canStop(current)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('任务状态已变化，未发送停止请求。')));
      return;
    }
    await tasks.cancel();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('任务与工具记录')),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                Text(
                  '本机 Linux · 包含终端、Git 和模型工具的命令，不按会话区分。',
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 16),
                ListenableBuilder(
                  listenable: _tasks,
                  builder: (context, _) {
                    final active = _tasks.busy ? _tasks.current : null;
                    return Card(
                      margin: EdgeInsets.zero,
                      elevation: 0,
                      color: theme.colorScheme.surfaceContainerLow,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: active == null
                            ? const Row(
                                children: [
                                  Icon(Icons.terminal_rounded),
                                  SizedBox(width: 12),
                                  Expanded(child: Text('当前没有运行中的 Linux 任务')),
                                ],
                              )
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Wrap(
                                    spacing: 12,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      _Status(task: active),
                                      _Elapsed(startedAt: active.startedAt),
                                      OutlinedButton.icon(
                                        onPressed: _canStop(active)
                                            ? () => _confirmStop(active)
                                            : null,
                                        icon: const Icon(Icons.stop_rounded),
                                        label: const Text('停止任务'),
                                      ),
                                    ],
                                  ),
                                  _TaskDetails(task: active),
                                ],
                              ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 24),
                Text(
                  '历史记录 · ${_history.length}',
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  '历史输出可能已截断。本页不会发送结果，可在 Linux 环境页清空记录。',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                if (_history.isEmpty) const Text('暂无任务记录'),
                // Finished tasks are already in history. Don't show the
                // controller's retained current snapshot a second time.
                for (final task in _history)
                  _HistoryCard(
                    key: ObjectKey(task),
                    task: task,
                    expanded: identical(task, _tasks.current),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Elapsed extends StatefulWidget {
  const _Elapsed({required this.startedAt});

  final int startedAt;

  @override
  State<_Elapsed> createState() => _ElapsedState();
}

class _ElapsedState extends State<_Elapsed> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ms = DateTime.now().millisecondsSinceEpoch - widget.startedAt;
    return Text('已用 ${ms < 0 ? 0 : ms ~/ 1000} 秒');
  }
}

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({super.key, required this.task, required this.expanded});

  final LinuxTask task;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final time = task.startedAt;
    return Card.outlined(
      margin: const EdgeInsets.only(top: 8),
      child: ExpansionTile(
        shape: const Border(),
        collapsedShape: const Border(),
        initiallyExpanded: expanded,
        title: Text(
          redactCredentialUrls(task.command),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontFamily: 'monospace'),
        ),
        subtitle: Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _Status(task: task),
            if (time > 0 && time <= 8640000000000000)
              Text(
                DateTime.fromMillisecondsSinceEpoch(time)
                    .toString()
                    .split('.')
                    .first,
              ),
          ],
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [_TaskDetails(task: task)],
      ),
    );
  }
}

class _Status extends StatelessWidget {
  const _Status({required this.task});

  final LinuxTask task;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (icon, color) = switch (task.status) {
      LinuxTaskStatus.running => (Icons.timelapse_rounded, colors.primary),
      LinuxTaskStatus.succeeded => (Icons.check_circle_outline, colors.primary),
      LinuxTaskStatus.failed => (Icons.error_outline, colors.error),
      LinuxTaskStatus.cancelled => (
        Icons.block_rounded,
        colors.onSurfaceVariant,
      ),
      LinuxTaskStatus.unknown => (Icons.help_outline, colors.onSurfaceVariant),
    };
    return Wrap(
      spacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Icon(icon, size: 18, color: color),
        Text(linuxTaskStatusLabel(task.status), style: TextStyle(color: color)),
        if (task.exitCode != null) Text('退出码：${task.exitCode}'),
      ],
    );
  }
}

String _directory(LinuxTask task) =>
    '工作目录：${redactCredentialUrls(task.workingDirectory)}';

class _TaskDetails extends StatelessWidget {
  const _TaskDetails({required this.task});

  final LinuxTask task;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        Text(_directory(task), style: style),
        if (task.message.isNotEmpty) Text(redactCredentialUrls(task.message)),
        for (final (label, text) in [
          ('命令', task.command),
          ('标准输出', task.output),
          ('标准错误', task.errorOutput),
        ])
          if (text.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(label, style: style),
            const SizedBox(height: 4),
            _Code(text: text),
          ],
      ],
    );
  }
}

class _Code extends StatelessWidget {
  const _Code({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: SelectableText(
        redactCredentialUrls(text),
        minLines: 1,
        maxLines: 10,
        style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
      ),
    );
  }
}
