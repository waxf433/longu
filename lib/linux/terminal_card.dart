import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'linux_environment.dart';
import 'linux_tasks.dart';
import 'terminal_ui.dart';

/// 右栏状态页的手动终端，与 Linux 环境页和模型工具共享同一任务控制器。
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
  bool _interactive = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _tasks = widget.controller ?? LinuxTaskHub.instance.controller;
    _bridge = widget.bridge ?? LinuxTaskHub.instance.bridge;
    _tasks.addListener(_onChange);
    unawaited(_tasks.loadHistory());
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
    final node = environment.nodeInstalled
        ? 'Node.js ${environment.nodeVersion ?? '已就绪'}'
        : 'Node.js 未就绪';
    final task = _tasks.current;
    if (task == null) return 'Ubuntu $version · $node · 空闲';
    return 'Ubuntu $version · ${linuxTaskStatusLabel(task.status)} · '
        '$node · ${terminalWorkingDirectory(task.workingDirectory)}';
  }

  Future<bool> _confirmRun(
    String command,
    String workdir,
    List<String> risks,
    bool interactive,
  ) async {
    final absolute = terminalWorkingDirectory(workdir);
    final mounts = interactive ? linuxPtyMounts : linuxChrootMounts;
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
              for (final mount in mounts) Text('• 挂载：$mount'),
              if (interactive)
                const Text('• 手动 PTY：会话内输入将直接发送到当前进程；这是非密码输入框，请勿输入敏感数据。'),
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
    final commandError = terminalCommandError(command);
    if (commandError != null) {
      setState(() => _notice = commandError);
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
    final interactive = _interactive;
    final confirmed = await _confirmRun(
      command,
      workdir,
      risk.reasons,
      interactive,
    );
    if (!confirmed || !mounted) return;
    setState(() => _notice = null);
    try {
      await _tasks.run(
        command: command,
        workingDirectory: workdir,
        interactive: interactive,
      );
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

  Future<void> _showTask(LinuxTask task) async {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('历史任务 · ${linuxTaskStatusLabel(task.status)}'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              TerminalTaskStatusRow(task: task, compact: true),
              const SizedBox(height: 8),
              TerminalTaskSummary(task: task, compact: true),
              if (task.output.isNotEmpty) ...[
                const SizedBox(height: 8),
                TerminalOutputView(label: '标准输出', text: task.output),
              ],
              if (task.errorOutput.isNotEmpty) ...[
                const SizedBox(height: 8),
                TerminalOutputView(label: '标准错误', text: task.errorOutput),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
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
          if (environment != null && _installed) ...[
            Builder(
              builder: (context) {
                final nodeInstalled = environment.nodeInstalled;
                final nodeVersion = environment.nodeVersion;
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  leading: Icon(
                    nodeInstalled
                        ? Icons.check_circle_outline_rounded
                        : Icons.info_outline_rounded,
                    color: nodeInstalled
                        ? Theme.of(context).colorScheme.primary
                        : Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                  title: Text(
                    nodeInstalled ? 'Node.js 文件已就绪' : 'Node.js 文件未就绪',
                  ),
                  subtitle: Text(
                    nodeInstalled
                        ? '版本：${nodeVersion?.isNotEmpty == true ? nodeVersion : '已就绪'}'
                        : '请前往 Linux 环境页手动准备，终端卡片不会自动检测或安装。',
                  ),
                  onTap: nodeInstalled ? null : widget.onOpen,
                );
              },
            ),
          ],
          if (task != null) ...[
            TerminalTaskStatusRow(
              task: task,
              compact: true,
              onCancel: task.status == LinuxTaskStatus.running ? _cancel : null,
              cancelling: _tasks.cancelling,
            ),
            const SizedBox(height: 6),
            TerminalTaskSummary(task: task, compact: true),
            if (task.output.isNotEmpty) ...[
              const SizedBox(height: 8),
              TerminalOutputView(
                label: '标准输出',
                text: task.output,
                maxCharacters: 4096,
                maxHeight: 150,
                compact: true,
              ),
            ],
            if (task.errorOutput.isNotEmpty) ...[
              const SizedBox(height: 8),
              TerminalOutputView(
                label: '标准错误',
                text: task.errorOutput,
                maxCharacters: 4096,
                maxHeight: 150,
                compact: true,
              ),
            ],
            if (_tasks.canWriteInput)
              TerminalInteractiveInput(
                controller: _tasks,
                taskId: task.id,
                compact: true,
              ),
          ],
          if (_tasks.history.any((item) => item.id != task?.id)) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '最近任务',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => unawaited(_tasks.clearHistory()),
                  child: const Text('清空'),
                ),
              ],
            ),
            for (final item
                in _tasks.history.where((item) => item.id != task?.id).take(3))
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(
                  item.command,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${linuxTaskStatusLabel(item.status)} · ${item.workingDirectory}',
                ),
                trailing: Icon(terminalTaskIcon(item.status), size: 18),
                onTap: () => _showTask(item),
              ),
          ],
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
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _interactive,
            onChanged: _tasks.busy
                ? null
                : (value) => setState(() => _interactive = value),
            title: const Text('手动 PTY 模式'),
            subtitle: const Text('默认单次命令。开启后会挂载额外 PTY 支持，会话输入直接发送；不要输入密码或令牌。'),
          ),
          const SizedBox(height: 4),
          TerminalCommandSuggestions(
            compact: true,
            onSelected: (command) {
              _command.value = TextEditingValue(
                text: command,
                selection: TextSelection.collapsed(offset: command.length),
              );
            },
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
              if (widget.onOpen != null)
                Semantics(
                  button: true,
                  label: '打开完整终端',
                  child: Tooltip(
                    message: '打开完整终端',
                    child: TextButton.icon(
                      onPressed: widget.onOpen,
                      icon: const Icon(Icons.open_in_new_rounded, size: 18),
                      // Keep the established label for existing callers while
                      // the semantics and tooltip make the destination clear.
                      label: const Text('打开 Linux 环境'),
                    ),
                  ),
                ),
            ],
          ),
          if (_notice != null) ...[
            const SizedBox(height: 6),
            Text(_notice!, style: theme.textTheme.bodySmall),
          ],
        ],
      ),
    );
  }
}
