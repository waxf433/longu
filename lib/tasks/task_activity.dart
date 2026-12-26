import 'dart:async';

import 'package:flutter/material.dart';

import '../linux/linux_environment.dart';
import '../linux/linux_tasks.dart';
import 'project_check_bookmarks.dart';

// This workflow deliberately does not accept free-form commands. Check the
// resolved directory inside chroot and do not discover a parent repository.
// A status command may invoke configured filters. Skip system/global config,
// reject repository filters (including included config), avoid lazy fetches
// and suppress optional writes. These are precautions for a trusted project,
// not isolation from untrusted repositories or a modified rootfs.
const _projectStatusCommand = r'''project_dir="$(pwd -P)" || exit 1
case "$project_dir" in /home/dragon/projects/*) ;;
*) printf "%s\n" "项目不在工作区内" >&2; exit 1;; esac
[ -d .git ] && [ ! -L .git ] ||
{ printf "%s\n" "请选择含 .git 目录的仓库根目录" >&2; exit 1; }
[ -x /usr/bin/git ] ||
{ printf "%s\n" "当前 Ubuntu 未安装 Git；龙骨不会自动安装" >&2; exit 1; }
export GIT_OPTIONAL_LOCKS=0 GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
export GIT_NO_LAZY_FETCH=1 GIT_ALLOW_PROTOCOL= GIT_TERMINAL_PROMPT=0
config_keys="$(/usr/bin/git --git-dir=.git --work-tree=. config --includes --name-only --list)" ||
{ printf "%s\n" "无法读取 Git 配置，检查已停止" >&2; exit 1; }
case "
$config_keys" in *"
filter."*) printf "%s\n" "检测到 Git filter 配置，检查已停止" >&2; exit 1;; esac
exec /usr/bin/git --git-dir=.git --work-tree=. \
-c core.fsmonitor=false -c core.hooksPath=/dev/null \
status --short --branch --ignore-submodules=all''';

bool _isProjectCheck(LinuxTask task) => task.command == _projectStatusCommand;

String? _bookmarkCandidate(LinuxTask task) {
  if (!_isProjectCheck(task) ||
      task.status != LinuxTaskStatus.succeeded ||
      task.exitCode != 0 ||
      task.id.isEmpty) {
    return null;
  }
  final path = projectBookmarkPath(task.workingDirectory);
  return path == task.workingDirectory ? path : null;
}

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
  bool _checkingProject = false;
  final _bookmarks = ProjectCheckBookmarks.instance;
  List<String> _projects = const [];
  bool _projectStorageBusy = true;
  bool _projectStorageUnavailable = false;

  @override
  void initState() {
    super.initState();
    _bind();
    unawaited(_loadProjects());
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

  Future<void> _checkProject({String? savedProject}) async {
    final tasks = _tasks;
    if (_checkingProject) return;
    if (tasks.busy) {
      _showNotice('已有 Linux 任务在运行；本次检查未启动。');
      return;
    }
    if (savedProject != null && !_projects.contains(savedProject)) return;
    setState(() => _checkingProject = true);
    try {
      final project =
          savedProject ??
          await showDialog<String>(
            context: context,
            builder: (context) => const _ProjectDirectoryDialog(),
          );
      if (!mounted || project == null || tasks != _tasks) return;
      final approved = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('确认检查项目？'),
          scrollable: true,
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('工作目录：/home/dragon/projects/$project'),
              const SizedBox(height: 8),
              const _Code(text: _projectStatusCommand),
              const SizedBox(height: 12),
              const Text('仅检查 Git 状态（不检查子模块）。不构建、不提交、不推送，也不把结果发送给模型。'),
              const Text('需在 Ubuntu 中预先安装 Git；龙骨不会联网安装。'),
              const Text('仅检查你信任的仓库和 Linux 环境。忽略全局 Git 配置，遇到 filter 配置会停止检查。'),
              const Text('使用 su 启动 chroot，命令以应用 UID 运行；chroot 不是安全沙箱。'),
              for (final mount in linuxChrootMounts) Text('• 挂载：$mount'),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('确认检查'),
            ),
          ],
        ),
      );
      if (!mounted || approved != true || tasks != _tasks) return;
      if (savedProject != null && !_projects.contains(savedProject)) return;
      if (tasks.busy) {
        _showNotice('已有 Linux 任务在运行；本次检查未启动。');
        return;
      }
      await tasks.run(
        command: _projectStatusCommand,
        workingDirectory: project,
      );
    } catch (_) {
      if (mounted && tasks == _tasks) {
        _showNotice('无法确认检查已启动；请查看任务记录，不会自动重试。');
      }
    } finally {
      if (mounted) setState(() => _checkingProject = false);
    }
  }

  void _showNotice(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  Future<void> _loadProjects() async {
    try {
      final projects = await _bookmarks.load();
      if (mounted) {
        setState(() {
          _projects = projects;
          _projectStorageBusy = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _projectStorageUnavailable = true;
          _projectStorageBusy = false;
        });
      }
    }
  }

  Future<void> _remember(LinuxTask task) async {
    final project = _bookmarkCandidate(task);
    if (project == null || !_history.contains(task)) return;
    await _updateProjects(() => _bookmarks.remember(project));
  }

  Future<void> _forget(String project) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('移除已记项目？'),
        content: const Text('只移除本机的快捷入口，不删除项目文件或任务历史。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认移除'),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true && _projects.contains(project)) {
      await _updateProjects(() => _bookmarks.forget(project));
    }
  }

  Future<void> _updateProjects(Future<List<String>> Function() update) async {
    if (_projectStorageBusy || _projectStorageUnavailable) return;
    setState(() => _projectStorageBusy = true);
    try {
      final projects = await update();
      if (mounted) setState(() => _projects = projects);
    } on FormatException catch (error) {
      if (mounted) _showNotice(error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _projectStorageUnavailable = true);
        _showNotice('无法确认项目记录已保存；不会自动重试。');
      }
    } finally {
      if (mounted) setState(() => _projectStorageBusy = false);
    }
  }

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
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        OutlinedButton.icon(
                          onPressed: _tasks.busy || _checkingProject
                              ? null
                              : _checkProject,
                          icon: const Icon(Icons.folder_open_outlined),
                          label: const Text('检查本机项目'),
                        ),
                        Text(
                          '预览并确认固定的 Git 状态检查，结果只保留在本机。',
                          style: theme.textTheme.bodySmall,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 12),
                        Card(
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
                                      Expanded(
                                        child: Text('当前没有运行中的 Linux 任务'),
                                      ),
                                    ],
                                  )
                                : Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      if (_isProjectCheck(active)) ...[
                                        Text(
                                          '本机项目 · Git 状态',
                                          style: theme.textTheme.titleMedium,
                                        ),
                                        const SizedBox(height: 8),
                                      ],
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
                                            icon: const Icon(
                                              Icons.stop_rounded,
                                            ),
                                            label: const Text('停止任务'),
                                          ),
                                        ],
                                      ),
                                      _TaskDetails(task: active),
                                    ],
                                  ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
                if (_projects.isNotEmpty || _projectStorageUnavailable) ...[
                  const SizedBox(height: 24),
                  Text('已记项目', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(
                    _projectStorageUnavailable
                        ? '暂时无法确认本机项目记录，请重新打开此页。'
                        : '仅保存项目路径；每次检查仍需确认。',
                    style: theme.textTheme.bodySmall,
                  ),
                  for (final project in _projects)
                    Card.outlined(
                      margin: const EdgeInsets.only(top: 8),
                      child: ListTile(
                        leading: const Icon(Icons.folder_outlined),
                        title: Text(
                          project,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap:
                            _checkingProject ||
                                _projectStorageBusy ||
                                _projectStorageUnavailable
                            ? null
                            : () => _checkProject(savedProject: project),
                        trailing: IconButton(
                          onPressed:
                              _checkingProject ||
                                  _projectStorageBusy ||
                                  _projectStorageUnavailable
                              ? null
                              : () => _forget(project),
                          tooltip: '移除已记项目',
                          icon: const Icon(Icons.bookmark_remove_outlined),
                        ),
                      ),
                    ),
                ],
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
                    bookmarkAction: switch (_bookmarkCandidate(task)) {
                      final String path =>
                        _projects.contains(path)
                            ? const Text('此项目已记住')
                            : TextButton.icon(
                                onPressed:
                                    _projectStorageBusy ||
                                        _projectStorageUnavailable
                                    ? null
                                    : () => _remember(task),
                                icon: const Icon(Icons.bookmark_add_outlined),
                                label: const Text('记住项目'),
                              ),
                      null => null,
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ProjectDirectoryDialog extends StatefulWidget {
  const _ProjectDirectoryDialog();

  @override
  State<_ProjectDirectoryDialog> createState() =>
      _ProjectDirectoryDialogState();
}

class _ProjectDirectoryDialogState extends State<_ProjectDirectoryDialog> {
  final _form = GlobalKey<FormState>();
  String? _project;

  String? _validate(String? value) {
    _project = null;
    try {
      _project = validateProjectCheckDirectory(value ?? '');
      return null;
    } on FormatException catch (error) {
      return error.message;
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('选择本机项目'),
    scrollable: true,
    content: Form(
      key: _form,
      child: TextFormField(
        autocorrect: false,
        enableSuggestions: false,
        smartQuotesType: SmartQuotesType.disabled,
        smartDashesType: SmartDashesType.disabled,
        decoration: const InputDecoration(
          labelText: '项目相对路径',
          hintText: '例如：demo 或 examples/demo',
          helperText: '相对于 /home/dragon/projects，填写含 .git 目录的仓库根目录',
          helperMaxLines: 2,
          errorMaxLines: 2,
        ),
        validator: _validate,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () {
          if (_form.currentState!.validate()) Navigator.pop(context, _project);
        },
        child: const Text('查看命令'),
      ),
    ],
  );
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
  const _HistoryCard({
    super.key,
    required this.task,
    required this.expanded,
    this.bookmarkAction,
  });

  final LinuxTask task;
  final bool expanded;
  final Widget? bookmarkAction;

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
          _isProjectCheck(task)
              ? '本机项目 · Git 状态'
              : redactCredentialUrls(task.command),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: _isProjectCheck(task)
              ? null
              : const TextStyle(fontFamily: 'monospace'),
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
        children: [
          if (bookmarkAction case final action?)
            Align(alignment: Alignment.centerLeft, child: action),
          _TaskDetails(task: task),
        ],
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
