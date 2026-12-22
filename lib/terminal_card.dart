import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'linux_environment.dart';
import 'linux_tasks.dart';

/// Full manual terminal card for the home left drawer. It shares the task
/// controller with the Linux settings page and model tool calls, so running or
/// cancelling a task is visible everywhere.
class TerminalCard extends StatefulWidget {
  const TerminalCard({super.key, this.controller, this.bridge, this.onOpen});

  final LinuxTaskController? controller;
  final LinuxBridge? bridge;
  final VoidCallback? onOpen;

  @override
  State<TerminalCard> createState() => _TerminalCardState();
}

class _TerminalCardState extends State<TerminalCard> {
  late final LinuxTaskController _tasks;
  late final LinuxBridge _bridge;
  final _command = TextEditingController();
  final _workdir = TextEditingController(text: '.');
  LinuxEnvironment? _environment;
  bool _loadingEnv = true;
  String? _environmentError;
  String? _notice;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _tasks = widget.controller ?? LinuxTaskHub.instance.controller;
    _bridge = widget.bridge ?? LinuxTaskHub.instance.bridge;
    _tasks.addListener(_onChange);
    unawaited(_loadEnvironment());
  }

  @override
  void dispose() {
    ++_generation;
    _tasks.removeListener(_onChange);
    _command.dispose();
    _workdir.dispose();
    super.dispose();
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  bool get _installed => _environment?.rootfs.installed == true;

  Future<void> _loadEnvironment() async {
    final generation = ++_generation;
    if (mounted) {
      setState(() {
        _loadingEnv = true;
        _environmentError = null;
      });
    }
    try {
      final environment = await _bridge.getEnvironment();
      if (!mounted || generation != _generation) return;
      setState(() {
        _environment = environment;
        _loadingEnv = false;
      });
    } on MissingPluginException {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loadingEnv = false;
        _environmentError = '需要在 Android 应用中使用';
      });
    } on PlatformException catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loadingEnv = false;
        _environmentError = error.message ?? '无法读取 Linux 环境状态';
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loadingEnv = false;
        _environmentError = '无法读取 Linux 环境状态';
      });
    }
  }

  String get _subtitle {
    if (_loadingEnv && _environment == null) return '正在读取 Linux 环境…';
    if (_environmentError != null) return _environmentError!;
    final environment = _environment;
    if (environment == null) return '尚未读取到 Linux 环境状态';
    if (!environment.rootfs.installed) return 'Ubuntu rootfs 未安装';
    final version = environment.rootfs.version ?? '已安装';
    return 'Ubuntu $version · ${_tasks.busy ? '运行中' : '空闲'}';
  }

  Future<bool> _confirmRun(
    String command,
    String workdir,
    List<String> risks,
  ) async {
    final absolute =
        '/home/dragon/projects${workdir == '.' ? '' : '/$workdir'}';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('运行 Linux 命令'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('工作目录：$absolute'),
              const SizedBox(height: 8),
              const Text('完整命令：'),
              const SizedBox(height: 6),
              SelectableText(
                command,
                style: const TextStyle(fontFamily: 'monospace'),
              ),
              const SizedBox(height: 12),
              const Text(
                '• 通过 su 启动 chroot（Root 仅用于最小挂载和 chroot 启动）；命令在 chroot 内以应用 UID 运行，不使用 Root 身份。',
              ),
              for (final mount in linuxChrootMounts) Text('• 挂载：$mount'),
              for (final risk in risks) Text('• 风险：$risk'),
              const Text('• 不会挂载 Android 用户目录；chroot 不是安全沙箱。'),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('继续运行'),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> _run() async {
    if (_tasks.busy) {
      setState(() => _notice = '已有 Linux 任务在运行，请等待或取消。');
      return;
    }
    if (!_installed) {
      setState(() => _notice = '请先在 Linux 环境页安装 Ubuntu rootfs。');
      return;
    }
    final command = _command.text.trim();
    if (command.isEmpty) {
      setState(() => _notice = '请输入命令。');
      return;
    }
    final String workdir;
    try {
      workdir = validateRelativeWorkdir(_workdir.text);
    } on FormatException catch (error) {
      setState(() => _notice = error.message);
      return;
    }
    final risk = assessCommand(command);
    final confirmed = await _confirmRun(command, workdir, risk.reasons);
    if (!confirmed || !mounted) return;
    setState(() => _notice = null);
    try {
      await _tasks.run(command: command, workingDirectory: workdir);
    } on FormatException catch (error) {
      if (mounted) setState(() => _notice = error.message);
    } on PlatformException catch (error) {
      if (mounted) setState(() => _notice = error.message ?? '无法启动 Linux 任务');
    } on StateError catch (error) {
      if (mounted) setState(() => _notice = error.message);
    } catch (_) {
      if (mounted) setState(() => _notice = '无法启动 Linux 任务');
    }
  }

  Future<void> _cancel() async {
    await _tasks.cancel();
  }

  IconData _taskIcon(LinuxTaskStatus status) {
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final task = _tasks.current;
    final environment = _environment;
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      child: ExpansionTile(
        leading: const Icon(Icons.code_rounded),
        title: const Text('终端'),
        subtitle: Text(_subtitle),
        shape: const Border(),
        collapsedShape: const Border(),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        onExpansionChanged: (expanded) {
          if (expanded) unawaited(_loadEnvironment());
        },
        children: [
          if (_environmentError != null) Text(_environmentError!),
          if (_loadingEnv && environment == null) const Text('正在读取 Linux 环境…'),
          if (environment != null && !_installed)
            const Text('Ubuntu rootfs 未安装，请先在 Linux 环境页安装。'),
          TextField(
            controller: _workdir,
            decoration: const InputDecoration(
              labelText: '工作目录（相对 /home/dragon/projects）',
              helperText: '例如 .、demo 或 demo/src',
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _command,
            minLines: 2,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: '命令',
              hintText: '例如：ls -la',
            ),
            style: const TextStyle(fontFamily: 'monospace'),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.icon(
                onPressed: _installed && !_tasks.busy ? _run : null,
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('运行'),
              ),
              if (task != null && task.status == LinuxTaskStatus.running)
                OutlinedButton.icon(
                  onPressed: task.message.startsWith('正在取消') ? null : _cancel,
                  icon: const Icon(Icons.stop_rounded),
                  label: const Text('取消任务'),
                ),
              if (widget.onOpen != null)
                TextButton.icon(
                  onPressed: widget.onOpen,
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  label: const Text('打开 Linux 环境'),
                ),
            ],
          ),
          if (_notice != null) ...[
            const SizedBox(height: 6),
            Text(_notice!, style: theme.textTheme.bodySmall),
          ],
          if (task != null) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Chip(
                  avatar: Icon(_taskIcon(task.status), size: 18),
                  label: Text(linuxTaskStatusLabel(task.status)),
                ),
                if (task.exitCode != null) Text('退出码：${task.exitCode}'),
              ],
            ),
            const SizedBox(height: 4),
            SelectableText(
              task.command,
              style: theme.textTheme.bodySmall?.copyWith(
                fontFamily: 'monospace',
              ),
            ),
            Text(
              '工作目录：/home/dragon/projects${task.workingDirectory == '.' ? '' : '/${task.workingDirectory}'}',
            ),
            Text(
              'Root：${task.rootUsed ? '启动 chroot 经过 Root；命令以应用 UID 运行' : '未经过 Root'}',
            ),
            if (task.message.isNotEmpty) Text(task.message),
            if (task.output.isNotEmpty) ...[
              const SizedBox(height: 6),
              _TerminalOutput(label: '标准输出', text: task.output),
            ],
            if (task.errorOutput.isNotEmpty) ...[
              const SizedBox(height: 6),
              _TerminalOutput(label: '标准错误', text: task.errorOutput),
            ],
          ],
        ],
      ),
    );
  }
}

class _TerminalOutput extends StatelessWidget {
  const _TerminalOutput({required this.label, required this.text});

  final String label;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: theme.textTheme.bodySmall),
        const SizedBox(height: 4),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: theme.colorScheme.outlineVariant),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 180),
            child: SingleChildScrollView(
              child: SelectableText(
                text,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontFamily: 'monospace',
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
