import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'linux_tasks.dart';

/// 状态页终端卡与 Linux 环境页共用展示组件，任务仍由 [LinuxTaskController] 管理。

const terminalOutputPreviewLimit = 8 * 1024;

/// Strip the small ANSI subset commonly emitted by shells. This is a text
/// viewer, not a terminal emulator, so cursor movement and title sequences are
/// intentionally ignored rather than interpreted.
String terminalDisplayText(String text) {
  final withoutAnsi = text.replaceAll(
    RegExp(r'\x1B(?:\[[0-?]*[ -/]*[@-~]|\][^\x07]*(?:\x07|\x1B\\))'),
    '',
  );
  return withoutAnsi
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceAll('\u0000', '�');
}

String terminalWorkingDirectory(String workingDirectory) =>
    '/home/dragon/projects${workingDirectory == '.' ? '' : '/$workingDirectory'}';

/// Validate the bits of a command that can be checked before the authorization
/// dialog is shown.  The controller validates again before starting, so this
/// is only a fast, user-facing error and never a replacement for the task API.
String? terminalCommandError(String raw) {
  if (raw.trim().isEmpty) return '请输入命令。';
  if (raw.length > 32768) return '命令过长';
  if (raw.contains('\u0000')) return '命令包含非法字符';
  return null;
}

IconData terminalTaskIcon(LinuxTaskStatus status) {
  switch (status) {
    case LinuxTaskStatus.running:
      return Icons.hourglass_top_rounded;
    case LinuxTaskStatus.succeeded:
      return Icons.check_circle_outline_rounded;
    case LinuxTaskStatus.failed:
      return Icons.error_outline_rounded;
    case LinuxTaskStatus.cancelled:
      return Icons.block_rounded;
    case LinuxTaskStatus.unknown:
      return Icons.help_outline_rounded;
  }
}

class TerminalTaskStatusRow extends StatelessWidget {
  const TerminalTaskStatusRow({
    super.key,
    required this.task,
    this.onCancel,
    this.compact = false,
    this.cancelling = false,
  });

  final LinuxTask task;
  final VoidCallback? onCancel;
  final bool compact;
  final bool cancelling;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isCancelling = cancelling || task.message.startsWith('正在取消');
    return Wrap(
      spacing: compact ? 6 : 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Chip(
          visualDensity: compact
              ? const VisualDensity(horizontal: -2, vertical: -2)
              : null,
          avatar: Icon(terminalTaskIcon(task.status), size: 18),
          label: Text(linuxTaskStatusLabel(task.status)),
        ),
        if (task.exitCode != null)
          Text('退出码：${task.exitCode}', style: theme.textTheme.bodySmall),
        if (task.status == LinuxTaskStatus.running && onCancel != null)
          Semantics(
            button: true,
            label: isCancelling ? '正在停止当前任务' : '停止当前任务',
            child: Tooltip(
              message: isCancelling ? '正在停止当前任务' : '停止当前任务',
              child: OutlinedButton.icon(
                onPressed: isCancelling ? null : onCancel,
                icon: const Icon(Icons.stop_rounded, size: 18),
                label: const Text('取消任务'),
              ),
            ),
          ),
      ],
    );
  }
}

class TerminalTaskSummary extends StatelessWidget {
  const TerminalTaskSummary({
    super.key,
    required this.task,
    this.compact = false,
    this.showCommand = true,
  });

  final LinuxTask task;
  final bool compact;
  final bool showCommand;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showCommand) ...[
          SelectableText(
            task.command,
            maxLines: compact ? 2 : null,
            style: theme.textTheme.bodySmall?.copyWith(
              fontFamily: 'monospace',
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
        ],
        Text(
          '工作目录：${terminalWorkingDirectory(task.workingDirectory)}',
          maxLines: compact ? 2 : null,
          overflow: compact ? TextOverflow.ellipsis : null,
          style: theme.textTheme.bodySmall,
        ),
        if (!compact)
          Text(
            task.rootUsed ? 'Root：仅用于启动 chroot；命令以应用 UID 运行' : 'Root：未经过 Root',
            style: theme.textTheme.bodySmall,
          ),
        Text(
          task.interactive ? '模式：手动 PTY 交互' : '模式：单次命令',
          style: theme.textTheme.bodySmall,
        ),
        if (task.mounts.isNotEmpty && !compact)
          Text('挂载：${task.mounts.join('；')}', style: theme.textTheme.bodySmall),
        if (task.message.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(task.message),
        ],
      ],
    );
  }
}

class TerminalOutputView extends StatefulWidget {
  const TerminalOutputView({
    super.key,
    required this.label,
    required this.text,
    this.maxCharacters = terminalOutputPreviewLimit,
    this.maxHeight = 180,
    this.compact = false,
  });

  final String label;
  final String text;
  final int maxCharacters;
  final double maxHeight;
  final bool compact;

  @override
  State<TerminalOutputView> createState() => _TerminalOutputViewState();
}

class _TerminalOutputViewState extends State<TerminalOutputView> {
  final _scrollController = ScrollController();
  bool _nearBottom = true;
  bool _copying = false;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant TerminalOutputView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text == widget.text || !_nearBottom) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
    });
  }

  bool get _taskTruncated => widget.text.contains('[输出过长，已截断]');

  bool get _truncated =>
      _taskTruncated || widget.text.length > widget.maxCharacters;

  String get _preview {
    final display = terminalDisplayText(widget.text);
    if (display.length <= widget.maxCharacters) return display;
    return '${display.substring(0, widget.maxCharacters)}\n\n… 输出过长，已截断；点击复制获取完整内容。';
  }

  Future<void> _copy() async {
    if (_copying) return;
    setState(() => _copying = true);
    final label = widget.label;
    String message;
    try {
      // Copy the whole bounded snapshot, not the ANSI-stripped preview.
      await Clipboard.setData(ClipboardData(text: widget.text))
          .timeout(const Duration(seconds: 5));
      message = '$label已复制';
    } on TimeoutException {
      message = '$label复制结果未知，请检查剪贴板';
    } catch (_) {
      message = '$label复制失败';
    }
    if (!mounted) return;
    setState(() => _copying = false);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final borderColor = theme.colorScheme.outlineVariant;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(widget.label, style: theme.textTheme.bodySmall),
            ),
            IconButton(
              visualDensity: widget.compact
                  ? const VisualDensity(horizontal: -2, vertical: -2)
                  : null,
              tooltip: '复制${widget.label}',
              onPressed: _copying ? null : _copy,
              icon: const Icon(Icons.copy_rounded, size: 18),
            ),
          ],
        ),
        Container(
          width: double.infinity,
          padding: EdgeInsets.all(widget.compact ? 8 : 10),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest.withValues(
              alpha: 0.42,
            ),
            borderRadius: BorderRadius.circular(widget.compact ? 10 : 12),
            border: Border.all(color: borderColor),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: widget.maxHeight),
            child: Scrollbar(
              controller: _scrollController,
              thumbVisibility: true,
              notificationPredicate: (notification) {
                if (notification.metrics.axis != Axis.vertical) return false;
                _nearBottom =
                    notification.metrics.maxScrollExtent -
                        notification.metrics.pixels <
                    24;
                return true;
              },
              child: SingleChildScrollView(
                controller: _scrollController,
                physics: const ClampingScrollPhysics(),
                child: SelectableText(
                  _preview,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontFamily: 'monospace',
                    height: 1.35,
                  ),
                ),
              ),
            ),
          ),
        ),
        if (_truncated) ...[
          const SizedBox(height: 4),
          Text(
            _taskTruncated
                ? '输出过长，已截断；复制按钮仍复制当前保存的完整上限内容。'
                : '当前仅显示前 ${widget.maxCharacters} 个字符；复制按钮可复制完整输出。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}

class TerminalCommandSuggestions extends StatelessWidget {
  const TerminalCommandSuggestions({
    super.key,
    required this.onSelected,
    this.compact = false,
  });

  final ValueChanged<String> onSelected;
  final bool compact;

  static const commands = <({String command, String description})>[
    (command: 'ls -la', description: '列出文件'),
    (command: 'pwd', description: '当前目录'),
    (command: 'git status --short --branch', description: 'Git 状态'),
    (command: 'node --version', description: 'Node.js 版本'),
    (command: 'npm --version', description: 'npm 版本'),
    (command: 'node -i', description: 'Node.js 交互解释器'),
    (command: 'npm run', description: '查看 npm scripts'),
  ];

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: compact ? 6 : 8,
    runSpacing: compact ? 4 : 6,
    children: [
      for (final item in commands)
        ActionChip(
          key: ValueKey('terminal-command-${item.command}'),
          visualDensity: compact
              ? const VisualDensity(horizontal: -2, vertical: -2)
              : null,
          label: Text(item.command),
          tooltip: '填入${item.description}命令，不会自动执行',
          onPressed: () => onSelected(item.command),
        ),
    ],
  );
}

/// Input row for a manually-enabled PTY task. The task ID is captured when the
/// row is built and checked again immediately before every write, preventing a
/// late tap from reaching a newer session. Text is intentionally never added
/// to task history; this is an interactive, non-password input surface.
class TerminalInteractiveInput extends StatefulWidget {
  const TerminalInteractiveInput({
    super.key,
    required this.controller,
    required this.taskId,
    this.compact = false,
  });

  final LinuxTaskController controller;
  final String taskId;
  final bool compact;

  @override
  State<TerminalInteractiveInput> createState() =>
      _TerminalInteractiveInputState();
}

class _TerminalInteractiveInputState extends State<TerminalInteractiveInput> {
  final _input = TextEditingController();
  bool _sending = false;
  String? _error;

  @override
  void didUpdateWidget(covariant TerminalInteractiveInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A previous task can finish and the next one start between two frames.
    if (widget.taskId != oldWidget.taskId ||
        widget.controller != oldWidget.controller) {
      _input.clear();
      _sending = false;
      _error = null;
    }
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  bool get _canWrite =>
      widget.controller.canWriteInput &&
      widget.controller.current?.id == widget.taskId;

  Future<void> _send(String text, {bool control = false}) async {
    if (_sending || !_canWrite) return;
    final controller = widget.controller;
    final id = widget.taskId;
    final draft = control ? null : _input.value;
    setState(() {
      _sending = true;
      _error = null;
    });
    String? error;
    try {
      await controller.writeInput(text).timeout(const Duration(seconds: 5));
    } on FormatException {
      error =
          '输入须为 1 至 ${LinuxTaskController.maxInteractiveInputChars} 个字符，不能包含 NUL。';
    } catch (_) {
      // A short native write may have delivered a prefix. Never replay it.
      error = 'PTY 写入结果未知，请先核对终端输出；不会自动重试。';
    }
    if (!mounted || widget.controller != controller || widget.taskId != id) {
      return;
    }
    if (error == null && identical(draft, _input.value)) _input.clear();
    setState(() {
      _sending = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_canWrite) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 10),
        TextField(
          controller: _input,
          minLines: 1,
          maxLines: widget.compact ? 2 : 4,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          textInputAction: TextInputAction.newline,
          decoration: InputDecoration(
            labelText: '会话输入（非密码）',
            helperText: '按原文发送，换行需自行输入。程序可能回显或记录，请勿输入密码或令牌。',
            helperMaxLines: 4,
            suffixIcon: IconButton(
              tooltip: '发送到当前 PTY',
              onPressed: _sending ? null : () => _send(_input.text),
              icon: const Icon(Icons.send_rounded),
            ),
          ),
          onSubmitted: (value) => _send('$value\n'),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            OutlinedButton.icon(
              onPressed: _sending ? null : () => _send('\u0003', control: true),
              icon: const Icon(Icons.stop_rounded, size: 18),
              label: const Text('Ctrl+C'),
            ),
            OutlinedButton.icon(
              onPressed: _sending ? null : () => _send('\u0004', control: true),
              icon: const Icon(Icons.input_rounded, size: 18),
              label: const Text('Ctrl+D'),
            ),
          ],
        ),
        if (_error != null) ...[
          const SizedBox(height: 4),
          Text(
            _error!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ],
      ],
    );
  }
}
