import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'linux_environment.dart';
import 'linux_tasks.dart';
import 'root_settings.dart';
import 'settings_ui.dart';

class LinuxSettingsScreen extends StatefulWidget {
  const LinuxSettingsScreen({
    super.key,
    this.bridge = const LinuxBridge(),
    this.executor,
    this.clientFactory,
    this.release = ubuntuRootfsRelease,
    this.manager,
  });

  final LinuxBridge bridge;
  final LinuxExecutor? executor;
  final http.Client Function()? clientFactory;
  final LinuxRootfsRelease release;
  final LinuxRootfsManager? manager;

  @override
  State<LinuxSettingsScreen> createState() => _LinuxSettingsScreenState();
}

class _LinuxSettingsScreenState extends State<LinuxSettingsScreen> {
  late final LinuxRootfsManager _manager;
  late final LinuxTaskController _tasks;
  late final bool _ownsManager;
  late final bool _ownsTasks;
  final _commandController = TextEditingController();
  final _workdirController = TextEditingController(text: '.');
  final _branchController = TextEditingController();
  final _commitController = TextEditingController();
  final _projectController = TextEditingController();

  ChrootSupportResult? _support;
  bool _checkingSupport = false;
  ChrootCleanupResult? _cleanup;
  bool _cleaning = false;
  String? _remoteOutput;
  bool _captureRemote = false;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _ownsManager = widget.manager == null;
    _manager =
        widget.manager ??
        LinuxRootfsManager(
          bridge: widget.bridge,
          release: widget.release,
          clientFactory: widget.clientFactory,
        );
    _ownsTasks = widget.executor != null;
    _tasks = widget.executor != null
        ? LinuxTaskController(executor: widget.executor!)
        : LinuxTaskHub.instance.controller;
    _manager.addListener(_onChange);
    _tasks.addListener(_onChange);
    widget.bridge.access.addListener(_onAccessChanged);
    _support = widget.bridge.lastSupport;
    unawaited(_manager.ensureLoaded());
    unawaited(_tasks.loadHistory());
  }

  @override
  void dispose() {
    _manager.removeListener(_onChange);
    _tasks.removeListener(_onChange);
    widget.bridge.access.removeListener(_onAccessChanged);
    if (_ownsManager) _manager.dispose();
    if (_ownsTasks) _tasks.dispose();
    _commandController.dispose();
    _workdirController.dispose();
    _branchController.dispose();
    _commitController.dispose();
    _projectController.dispose();
    super.dispose();
  }

  void _onChange() {
    if (!mounted) return;
    if (_captureRemote &&
        _tasks.current != null &&
        _tasks.current!.status != LinuxTaskStatus.running) {
      _captureRemote = false;
      if (_tasks.current!.status == LinuxTaskStatus.succeeded) {
        _remoteOutput = _tasks.current!.output.trim();
      } else {
        _remoteOutput = null;
      }
    }
    setState(() {});
  }

  void _onAccessChanged() {
    if (mounted) setState(() => _support = widget.bridge.lastSupport);
  }

  Future<bool> _confirm({
    required String title,
    required String command,
    String? workdir,
    List<String> impacts = const [],
    String confirmLabel = '继续',
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (workdir != null) ...[
                Text('工作目录：$workdir'),
                const SizedBox(height: 8),
              ],
              const Text('完整命令或操作：'),
              const SizedBox(height: 6),
              SelectableText(
                command,
                style: const TextStyle(fontFamily: 'monospace'),
              ),
              if (impacts.isNotEmpty) ...[
                const SizedBox(height: 12),
                for (final impact in impacts)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text('• $impact'),
                  ),
              ],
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
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> _startDownload() async {
    final release = _manager.release;
    final bundled = release.bundledAsset != null;
    final confirmed = await _confirm(
      title: bundled ? '安装内置 Ubuntu 环境' : '下载并安装 Linux 环境',
      command: bundled
          ? '从安装包解出 ${release.fileName}'
          : 'GET ${release.downloadUrl}',
      impacts: [
        '来源：${release.source}',
        '文件：${release.fileName}（${formatBytes(release.sizeBytes)}）',
        'SHA-256：${release.sha256}',
        bundled
            ? '使用安装包内置资源，不访问网络；校验 SHA-256 后解压为 ${release.name} ${release.version}（${release.arch}），不挂载 Android 用户目录。'
            : '下载到应用私有目录，校验 SHA-256 后解压为 ${release.name} ${release.version}（${release.arch}）；不会挂载 Android 用户目录。',
        bundled
            ? '不调用 Root；已保存的项目目录不会删除。'
            : '需要联网访问上述地址；不调用 Root；已保存的项目目录不会删除。',
      ],
      confirmLabel: bundled ? '安装' : '开始下载',
    );
    if (!confirmed || !mounted) return;
    await _manager.startDownload();
  }

  Future<void> _uninstall() async {
    final env = _manager.environment;
    if (env == null) return;
    var deleteProjects = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('卸载 Linux 环境'),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('将删除：'),
                const SizedBox(height: 6),
                SelectableText(
                  '• ${env.rootfsDir}\n• ${env.downloadsDir}'
                  '${deleteProjects ? '\n• ${env.projectsDir}' : ''}',
                  style: const TextStyle(fontFamily: 'monospace'),
                ),
                const SizedBox(height: 8),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: deleteProjects,
                  onChanged: (value) =>
                      setDialogState(() => deleteProjects = value ?? false),
                  title: const Text('同时删除项目文件'),
                  subtitle: Text(env.projectsDir),
                ),
                const SizedBox(height: 8),
                const Text('不会删除：对话、人格、记忆、模型配置和 Root 授权。'),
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
              child: const Text('确认卸载'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    await _manager.uninstall(deleteProjects: deleteProjects);
    if (!mounted) return;
    setState(() {
      _support = null;
      _cleanup = null;
      _remoteOutput = null;
    });
  }

  Future<void> _checkSupport() async {
    if (_checkingSupport) return;
    final confirmed = await _confirm(
      title: '检查 chroot 支持',
      command: linuxChrootSupportCommand,
      impacts: [
        '将通过 su 请求 Root 授权；只检查 UID、架构及 chroot、mount、umount、mknod 命令是否存在。',
        '不会挂载、修改文件或启动 chroot；超时或结果未知时不会自动重试。',
      ],
      confirmLabel: '继续检查',
    );
    if (!confirmed || !mounted) return;
    setState(() {
      _checkingSupport = true;
      _notice = null;
    });
    try {
      final result = await widget.bridge.checkSupport();
      if (!mounted) return;
      setState(() => _support = result);
    } on MissingPluginException {
      if (mounted) setState(() => _notice = 'chroot 检查需要在 Android 应用中使用。');
    } on PlatformException catch (error) {
      if (mounted) setState(() => _notice = error.message ?? 'chroot 检查失败');
    } catch (_) {
      if (mounted) setState(() => _notice = 'chroot 检查失败，结果未知。');
    } finally {
      if (mounted) setState(() => _checkingSupport = false);
    }
  }

  Future<void> _cleanupMounts() async {
    final env = _manager.environment;
    final rootfs = env?.rootfsDir ?? '';
    final confirmed = await _confirm(
      title: '清理 chroot 挂载',
      command:
          'su -c <固定清理脚本>\n'
          '将卸载：$rootfs/home/dragon/projects、$rootfs/dev/null、$rootfs/dev/zero、'
          '$rootfs/dev/random、$rootfs/dev/urandom（兼容旧版）、$rootfs/dev、$rootfs/tmp、$rootfs/proc',
      impacts: [
        '将通过 su 请求 Root 授权；只卸载本项目 chroot 的上述挂载点，不会卸载其他挂载。',
        '清理用于卸载 rootfs 前或取消任务后残留的挂载；不会修改项目文件。',
      ],
      confirmLabel: '清理',
    );
    if (!confirmed || !mounted) return;
    setState(() {
      _cleaning = true;
      _notice = null;
    });
    try {
      final result = await widget.bridge.cleanupChroot();
      if (!mounted) return;
      setState(() => _cleanup = result);
    } on MissingPluginException {
      if (mounted) setState(() => _notice = '清理挂载需要在 Android 应用中使用。');
    } on PlatformException catch (error) {
      widget.bridge.invalidateRoot();
      if (mounted) setState(() => _notice = error.message ?? '清理挂载失败');
    } catch (_) {
      widget.bridge.invalidateRoot();
      if (mounted) setState(() => _notice = '清理挂载失败，结果未知。');
    } finally {
      if (mounted) setState(() => _cleaning = false);
    }
  }

  Future<bool> _runCommand(String command, String workdir) async {
    try {
      await _tasks.run(command: command, workingDirectory: workdir);
      return true;
    } on FormatException catch (error) {
      if (mounted) setState(() => _notice = error.message);
    } on PlatformException catch (error) {
      widget.bridge.invalidateRoot();
      if (mounted) setState(() => _notice = error.message ?? '无法启动 Linux 任务');
    } on StateError catch (error) {
      if (mounted) setState(() => _notice = error.message);
    } catch (_) {
      if (mounted) setState(() => _notice = '无法启动 Linux 任务');
    }
    return false;
  }

  Future<void> _runTerminal() async {
    final env = _manager.environment;
    if (env == null || !env.rootfs.installed) {
      setState(() => _notice = '请先安装 Linux 环境。');
      return;
    }
    final command = _commandController.text.trim();
    if (command.isEmpty) {
      setState(() => _notice = '请输入命令。');
      return;
    }
    final String workdir;
    try {
      workdir = validateRelativeWorkdir(_workdirController.text);
    } on FormatException catch (error) {
      setState(() => _notice = error.message);
      return;
    }
    final risk = assessCommand(command);
    final absolute =
        '/home/dragon/projects${workdir == '.' ? '' : '/$workdir'}';
    final confirmed = await _confirm(
      title: '运行 Linux 命令',
      command: command,
      workdir: absolute,
      impacts: [
        '通过 su 启动 chroot（Root 仅用于最小挂载和 chroot 启动）；命令在 chroot 内以应用 UID 运行，不使用 Root 身份。',
        ...linuxChrootMounts.map((mount) => '挂载：$mount'),
        ...risk.reasons.map((reason) => '风险：$reason'),
        '不会挂载 Android 用户目录；chroot 不是安全沙箱。',
      ],
      confirmLabel: '继续运行',
    );
    if (!confirmed || !mounted) return;
    setState(() => _notice = null);
    await _runCommand(command, workdir);
  }

  Future<void> _runGit(
    String command, {
    required String title,
    bool captureRemote = false,
    String? extraImpact,
  }) async {
    final env = _manager.environment;
    if (env == null || !env.rootfs.installed) {
      setState(() => _notice = '请先安装 Linux 环境。');
      return;
    }
    if (_tasks.busy) {
      setState(() => _notice = '已有 Linux 任务在运行，请等待或取消。');
      return;
    }
    final String workdir;
    try {
      workdir = validateRelativeWorkdir(_workdirController.text);
    } on FormatException catch (error) {
      setState(() => _notice = error.message);
      return;
    }
    final risk = assessCommand(command);
    final absolute =
        '/home/dragon/projects${workdir == '.' ? '' : '/$workdir'}';
    final confirmed = await _confirm(
      title: title,
      command: command,
      workdir: absolute,
      impacts: [
        '通过 su 启动 chroot（Root 仅用于最小挂载和 chroot 启动）；命令在 chroot 内以应用 UID 运行。',
        ?extraImpact,
        ...risk.reasons.map((reason) => '风险：$reason'),
        '不挂载 Android 用户目录；chroot 不是安全沙箱。',
      ],
      confirmLabel: '继续',
    );
    if (!confirmed || !mounted) return;
    setState(() => _notice = null);
    _captureRemote = captureRemote;
    final started = await _runCommand(command, workdir);
    if (!started) _captureRemote = false;
  }

  Future<void> _createBranch() async {
    final String name;
    try {
      name = validateBranchName(_branchController.text);
    } on FormatException catch (error) {
      setState(() => _notice = error.message);
      return;
    }
    await _runGit(
      LinuxGitCommands.createBranch(name),
      title: '新建并切换到新分支',
      extraImpact: '将创建并切换到新分支 "$name"；若当前有未提交改动，git switch 会拒绝而不会自动丢弃。',
    );
  }

  Future<void> _switchBranch() async {
    final String name;
    try {
      name = validateBranchName(_branchController.text);
    } on FormatException catch (error) {
      setState(() => _notice = error.message);
      return;
    }
    await _runGit(
      LinuxGitCommands.switchBranch(name),
      title: '切换分支',
      extraImpact: '将切换到分支 "$name"；若工作区改动冲突，git 会拒绝。',
    );
  }

  Future<void> _commit() async {
    final String message;
    try {
      message = validateCommitMessage(_commitController.text);
    } on FormatException catch (error) {
      setState(() => _notice = error.message);
      return;
    }
    await _runGit(
      LinuxGitCommands.commit(message),
      title: '提交更改',
      extraImpact: '将暂存当前项目所有改动（git add -A）并提交；请确认不包含密钥或无关文件。',
    );
  }

  Future<void> _push() async {
    final remote = _remoteOutput;
    if (remote == null || remote.isEmpty) {
      setState(() => _notice = '请先点击“查看远程”，确认目标远程仓库后再推送。');
      return;
    }
    await _runGit(
      LinuxGitCommands.push,
      title: '推送到远程',
      extraImpact:
          '将连接远程仓库并上传当前分支提交。远程目标：\n$remote\n'
          'Git 凭据应由 chroot 内 Git 配置处理；不要在远程 URL 中嵌入令牌。',
    );
  }

  Future<void> _newProject() async {
    final String name;
    try {
      name = validateProjectName(_projectController.text);
    } on FormatException catch (error) {
      setState(() => _notice = error.message);
      return;
    }
    await _runGit(
      LinuxGitCommands.newProject(name),
      title: '新建 Git 项目',
      extraImpact:
          '将在 /home/dragon/projects 下创建目录 "$name" 并执行 git init；目录已存在时命令失败，不会覆盖现有目录。',
    );
  }

  Future<void> _cancelTask() async {
    await _tasks.cancel();
  }

  Future<void> _showTask(LinuxTask task) async {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(linuxTaskStatusLabel(task.status)),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              SelectableText(
                task.command,
                style: const TextStyle(fontFamily: 'monospace'),
              ),
              const SizedBox(height: 8),
              Text('工作目录：${task.workingDirectory}'),
              if (task.exitCode != null) Text('退出码：${task.exitCode}'),
              if (task.message.isNotEmpty) Text(task.message),
              if (task.output.isNotEmpty) ...[
                const SizedBox(height: 8),
                _OutputBox(label: '标准输出', text: task.output),
              ],
              if (task.errorOutput.isNotEmpty) ...[
                const SizedBox(height: 8),
                _OutputBox(label: '标准错误', text: task.errorOutput),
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

  IconData _supportIcon(ChrootSupportStatus? status) {
    switch (status) {
      case ChrootSupportStatus.granted:
        return Icons.check_circle_outline_rounded;
      case ChrootSupportStatus.denied:
      case ChrootSupportStatus.notRoot:
        return Icons.block_rounded;
      case ChrootSupportStatus.timeout:
      case ChrootSupportStatus.error:
        return Icons.help_outline_rounded;
      case ChrootSupportStatus.unavailable:
      case null:
        return Icons.info_outline_rounded;
    }
  }

  String _supportLabel(ChrootSupportStatus status) {
    switch (status) {
      case ChrootSupportStatus.granted:
        return 'Root 可用';
      case ChrootSupportStatus.notRoot:
        return '未获得 Root';
      case ChrootSupportStatus.denied:
        return '被拒绝或失败';
      case ChrootSupportStatus.unavailable:
        return 'su 不可用';
      case ChrootSupportStatus.timeout:
        return '结果未知（超时）';
      case ChrootSupportStatus.error:
        return '检查失败';
    }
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
    final env = _manager.environment;
    final installed = env?.rootfs.installed ?? false;
    final phase = _manager.phase;
    final release = _manager.release;
    final task = _tasks.current;
    final gitEnabled =
        installed && !_tasks.busy && !_checkingSupport && !_cleaning;
    final runEnabled =
        installed && !_tasks.busy && !_checkingSupport && !_cleaning;
    return SettingsPageFrame(
      title: 'Linux 环境',
      children: [
        SettingsGroup(
          title: 'Linux 环境状态',
          icon: Icons.terminal_rounded,
          trailing: TextButton.icon(
            onPressed: _manager.loading
                ? null
                : () => unawaited(_manager.refresh()),
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: Text(_manager.loading ? '读取中' : '刷新'),
          ),
          children: [
            if (_manager.loading && env == null) const Text('正在读取环境状态…'),
            if (env == null && !_manager.loading) const Text('尚未读取到环境状态。'),
            if (env != null) ...[
              _LinuxInfoRow(
                label: '架构',
                value: env.supported
                    ? 'ARM64（${env.abis.join(' / ')}）'
                    : '不支持（${env.abis.join(' / ')}）',
              ),
              _LinuxInfoRow(
                label: 'rootfs',
                value: env.rootfs.installed
                    ? '${env.rootfs.version ?? '未知版本'} · ${formatBytes(env.rootfsBytes)}'
                    : '未安装',
              ),
              _LinuxInfoRow(
                label: '项目',
                value:
                    '${env.projectCount} 个 · ${formatBytes(env.projectsBytes)}',
              ),
              _LinuxInfoRow(
                label: '下载缓存',
                value: formatBytes(env.downloadsBytes),
              ),
              _LinuxInfoRow(
                label: '存储',
                value:
                    '可用 ${formatBytes(env.freeBytes)} / 共 ${formatBytes(env.totalBytes)}',
              ),
              if (env.rootfs.source != null && env.rootfs.source!.isNotEmpty)
                _LinuxInfoRow(label: '来源', value: env.rootfs.source!),
            ],
            if (_manager.error != null) ...[
              const SizedBox(height: 8),
              Text(
                _manager.error!,
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ],
            const SizedBox(height: 12),
            if (phase == RootfsManagerPhase.preparing) ...[
              LinearProgressIndicator(
                value: _manager.totalBytes > 0
                    ? _manager.downloadedBytes / _manager.totalBytes
                    : null,
              ),
              const SizedBox(height: 8),
              Text(
                '正在准备内置 Ubuntu：${formatBytes(_manager.downloadedBytes)} / '
                '${formatBytes(_manager.totalBytes)}',
              ),
            ] else if (phase == RootfsManagerPhase.downloading) ...[
              LinearProgressIndicator(
                value: _manager.totalBytes > 0
                    ? _manager.downloadedBytes / _manager.totalBytes
                    : null,
              ),
              const SizedBox(height: 8),
              Text(
                '正在下载：${formatBytes(_manager.downloadedBytes)} / '
                '${formatBytes(_manager.totalBytes)}',
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  onPressed: _manager.pauseDownload,
                  icon: const Icon(Icons.pause_rounded),
                  label: const Text('暂停下载'),
                ),
              ),
            ] else if (phase == RootfsManagerPhase.paused) ...[
              Text(
                '已暂停：${formatBytes(_manager.downloadedBytes)} / '
                '${formatBytes(_manager.totalBytes)}',
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  onPressed: () => unawaited(_manager.resumeDownload()),
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('继续下载'),
                ),
              ),
            ] else if (phase == RootfsManagerPhase.installing) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 8),
              Text(
                release.bundledAsset != null
                    ? '正在校验 SHA-256 并安装内置 rootfs…'
                    : '正在校验 SHA-256 并安装 rootfs…',
              ),
            ] else if (phase == RootfsManagerPhase.failed) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  onPressed: _startDownload,
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(release.bundledAsset != null ? '重试安装' : '重试下载'),
                ),
              ),
            ] else ...[
              if (env == null)
                const Text('先读取环境状态。')
              else if (!env.rootfs.installed)
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.icon(
                    onPressed: env.supported ? _startDownload : null,
                    icon: Icon(
                      release.bundledAsset != null
                          ? Icons.inventory_2_outlined
                          : Icons.download_rounded,
                    ),
                    label: Text(
                      release.bundledAsset != null ? '安装内置 Ubuntu' : '下载并安装',
                    ),
                  ),
                )
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _manager.operationBusy ? null : _startDownload,
                      icon: const Icon(Icons.system_update_alt_rounded),
                      label: Text(
                        release.bundledAsset != null
                            ? '更新 / 重装内置 Ubuntu'
                            : '更新 / 重装',
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: _manager.operationBusy ? null : _uninstall,
                      icon: const Icon(Icons.delete_outline_rounded),
                      label: const Text('卸载'),
                    ),
                  ],
                ),
            ],
            if (_manager.message != null) ...[
              const SizedBox(height: 8),
              Text(_manager.message!, style: theme.textTheme.bodySmall),
            ],
            if (release.bundledAsset != null &&
                !installed &&
                phase != RootfsManagerPhase.preparing) ...[
              const SizedBox(height: 8),
              Text(
                '内置 ${release.name} ${release.version} · ${formatBytes(release.sizeBytes)}，无需手动下载。',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ],
        ),
        const SizedBox(height: 16),
        SettingsGroup(
          title: 'chroot 启动检查',
          icon: Icons.shield_outlined,
          children: [
            Text(
              '检查 Root、ARM64 与 chroot、mount、umount、mknod 是否可用；不会挂载或修改文件。',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (_support != null)
                  Chip(
                    avatar: Icon(_supportIcon(_support!.status), size: 18),
                    label: Text(_supportLabel(_support!.status)),
                  ),
                if (_support == null &&
                    widget.bridge.lastRoot?.status == RootProbeStatus.granted)
                  const Chip(label: Text('已获得 Root · chroot 支持尚未检查')),
                FilledButton.icon(
                  onPressed: _checkingSupport ? null : _checkSupport,
                  icon: const Icon(Icons.fact_check_outlined),
                  label: Text(
                    _checkingSupport
                        ? '检查中…'
                        : _support?.granted == true
                        ? '重新检查 chroot 支持'
                        : '检查 chroot 支持',
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: _cleaning ? null : _cleanupMounts,
                  icon: const Icon(Icons.cleaning_services_outlined),
                  label: Text(_cleaning ? '清理中…' : '清理挂载'),
                ),
              ],
            ),
            if (_support != null) ...[
              const SizedBox(height: 12),
              Text(_support!.message),
              if (_support!.uid != null || _support!.machine != null) ...[
                const SizedBox(height: 6),
                _LinuxInfoRow(
                  label: 'UID',
                  value: _support!.uid?.toString() ?? '未返回',
                ),
                _LinuxInfoRow(label: '架构', value: _support!.machine ?? '未返回'),
                _LinuxInfoRow(
                  label: 'chroot',
                  value: _support!.chrootPath ?? '未找到',
                ),
                _LinuxInfoRow(
                  label: 'mount',
                  value: _support!.mountPath ?? '未找到',
                ),
                _LinuxInfoRow(
                  label: 'umount',
                  value: _support!.umountPath ?? '未找到',
                ),
                _LinuxInfoRow(
                  label: 'mknod',
                  value: _support!.mknodPath ?? '未找到',
                ),
              ],
              if (_support!.output.isNotEmpty) ...[
                const SizedBox(height: 6),
                _OutputBox(label: '检查输出', text: _support!.output),
              ],
            ],
            if (_cleanup != null) ...[
              const SizedBox(height: 8),
              Text(_cleanup!.message),
              if (_cleanup!.output.isNotEmpty) ...[
                const SizedBox(height: 6),
                _OutputBox(label: '清理输出', text: _cleanup!.output),
              ],
            ],
          ],
        ),
        const SizedBox(height: 16),
        SettingsGroup(
          title: '终端任务',
          icon: Icons.terminal_rounded,
          children: [
            Text(
              '命令在 chroot 内以应用 UID 运行；每次运行都会先确认并调用 su 启动最小挂载的 chroot。',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _workdirController,
              decoration: const InputDecoration(
                labelText: '项目目录（相对 /home/dragon/projects）',
                helperText: '例如 .、demo 或 demo/src',
              ),
              onChanged: (_) {
                if (_remoteOutput != null) setState(() => _remoteOutput = null);
              },
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _commandController,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: '命令',
                hintText: '例如：ls -la',
              ),
              style: const TextStyle(fontFamily: 'monospace'),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: runEnabled ? _runTerminal : null,
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('运行'),
                ),
                if (task != null && task.status == LinuxTaskStatus.running)
                  OutlinedButton.icon(
                    onPressed: task.message.startsWith('正在取消')
                        ? null
                        : _cancelTask,
                    icon: const Icon(Icons.stop_rounded),
                    label: const Text('取消任务'),
                  ),
              ],
            ),
            if (!installed) ...[
              const SizedBox(height: 8),
              Text('请先安装 rootfs 后再运行命令。', style: theme.textTheme.bodySmall),
            ],
            if (_notice != null) ...[
              const SizedBox(height: 8),
              Text(_notice!, style: theme.textTheme.bodySmall),
            ],
            if (task != null) ...[
              const SizedBox(height: 12),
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
              const SizedBox(height: 6),
              SelectableText(
                task.command,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontFamily: 'monospace',
                ),
              ),
              _LinuxInfoRow(
                label: '工作目录',
                value:
                    '/home/dragon/projects${task.workingDirectory == '.' ? '' : '/${task.workingDirectory}'}',
              ),
              _LinuxInfoRow(
                label: 'Root',
                value: task.rootUsed
                    ? '启动 chroot 需要 Root；仅在准备成功并降权后才执行命令'
                    : '未经过 Root',
              ),
              if (task.mounts.isNotEmpty)
                _LinuxInfoRow(label: '计划挂载', value: task.mounts.join('；')),
              if (task.message.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(task.message),
              ],
              if (task.output.isNotEmpty) ...[
                const SizedBox(height: 8),
                _OutputBox(label: '标准输出', text: task.output),
              ],
              if (task.errorOutput.isNotEmpty) ...[
                const SizedBox(height: 8),
                _OutputBox(label: '标准错误', text: task.errorOutput),
              ],
            ],
          ],
        ),
        const SizedBox(height: 16),
        _CollapsibleSettingsGroup(
          toggleKey: const ValueKey('git-tools-toggle'),
          title: 'Git 工具',
          icon: Icons.merge_type_rounded,
          initiallyExpanded: false,
          children: [
            Text(
              '在所选项目目录运行 Git 命令；状态、差异、日志为只读，分支、提交、推送会先展示目标和影响并确认。',
              style: theme.textTheme.bodyMedium,
            ),
            if (_notice != null) ...[
              const SizedBox(height: 8),
              Text(_notice!, style: theme.textTheme.bodySmall),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  onPressed: gitEnabled
                      ? () => _runGit(LinuxGitCommands.status, title: 'Git 状态')
                      : null,
                  child: const Text('状态'),
                ),
                OutlinedButton(
                  onPressed: gitEnabled
                      ? () => _runGit(LinuxGitCommands.diff, title: 'Git 差异')
                      : null,
                  child: const Text('差异'),
                ),
                OutlinedButton(
                  onPressed: gitEnabled
                      ? () => _runGit(
                          LinuxGitCommands.diffStaged,
                          title: 'Git 暂存差异',
                        )
                      : null,
                  child: const Text('暂存差异'),
                ),
                OutlinedButton(
                  onPressed: gitEnabled
                      ? () => _runGit(LinuxGitCommands.log, title: 'Git 日志')
                      : null,
                  child: const Text('日志'),
                ),
                OutlinedButton(
                  onPressed: gitEnabled
                      ? () =>
                            _runGit(LinuxGitCommands.branches, title: 'Git 分支')
                      : null,
                  child: const Text('分支'),
                ),
                OutlinedButton(
                  onPressed: gitEnabled
                      ? () => _runGit(
                          LinuxGitCommands.remote,
                          title: 'Git 远程',
                          captureRemote: true,
                        )
                      : null,
                  child: const Text('查看远程'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _branchController,
              decoration: const InputDecoration(
                labelText: '分支名',
                hintText: 'feature/demo',
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  onPressed: gitEnabled ? _createBranch : null,
                  child: const Text('新建分支'),
                ),
                OutlinedButton(
                  onPressed: gitEnabled ? _switchBranch : null,
                  child: const Text('切换分支'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _commitController,
              minLines: 1,
              maxLines: 3,
              decoration: const InputDecoration(labelText: '提交说明'),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  onPressed: gitEnabled ? _commit : null,
                  child: const Text('提交'),
                ),
                OutlinedButton(
                  onPressed: gitEnabled ? _push : null,
                  child: const Text('推送'),
                ),
              ],
            ),
            if (_remoteOutput != null) ...[
              const SizedBox(height: 8),
              _OutputBox(label: '远程目标（git remote -v）', text: _remoteOutput!),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _projectController,
              decoration: const InputDecoration(
                labelText: '新项目名',
                hintText: 'demo',
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                onPressed: gitEnabled ? _newProject : null,
                child: const Text('新建 Git 项目'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        SettingsGroup(
          title: '任务记录',
          icon: Icons.history_rounded,
          trailing: _tasks.history.isEmpty
              ? null
              : TextButton(
                  onPressed: () => unawaited(_tasks.clearHistory()),
                  child: const Text('清空'),
                ),
          children: [
            if (_tasks.history.isEmpty) const Text('暂无任务记录。'),
            for (final item in _tasks.history.take(5))
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  item.command,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${linuxTaskStatusLabel(item.status)} · ${item.workingDirectory}',
                ),
                onTap: () => _showTask(item),
              ),
            const SizedBox(height: 4),
            Text(
              '任务记录保存在本机独立偏好中，不写入人格、对话或长期记忆，也不会自动发送给模型；可在此清空。',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
        const SizedBox(height: 16),
        const SettingsGroup(
          title: '权限与边界',
          icon: Icons.policy_outlined,
          children: [
            Text('当前只挂载最低限度的伪文件系统与应用内部项目目录：'),
            SizedBox(height: 6),
            Text(
              '• /proc（进程信息）\n'
              '• /tmp（tmpfs 临时文件）\n'
              '• /dev（临时 tmpfs，仅创建 null、zero、random、urandom 四个字符设备）\n'
              '• /home/dragon/projects（绑定应用内部项目目录）',
            ),
            SizedBox(height: 8),
            Text(
              '不挂载 Android 用户目录（阶段 E 才逐项手动添加）；Root 仅用于最小挂载与 chroot 启动，'
              '命令在 chroot 内以应用 UID 运行；chroot 不是安全沙箱。',
            ),
            SizedBox(height: 8),
            Text(
              'chroot 共享手机网络；/etc/resolv.conf 在安装时写入（优先使用 Android 的 net.dns1-4，'
              '取不到时使用 1.1.1.1 / 8.8.8.8），可在 rootfs 内手动修改。'
              'AI 发起的命令需先单次确认；执行结果会先展示，再单独确认是否发送给模型服务。本页也提供手动终端与 Git 操作。',
            ),
          ],
        ),
      ],
    );
  }
}

class _LinuxInfoRow extends StatelessWidget {
  const _LinuxInfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 84,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(child: Text(value)),
        ],
      ),
    );
  }
}

class _OutputBox extends StatelessWidget {
  const _OutputBox({required this.label, required this.text});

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
            constraints: const BoxConstraints(maxHeight: 260),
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

class _CollapsibleSettingsGroup extends StatefulWidget {
  const _CollapsibleSettingsGroup({
    required this.title,
    required this.children,
    this.icon,
    this.initiallyExpanded = false,
    this.toggleKey,
  });

  final String title;
  final IconData? icon;
  final List<Widget> children;
  final bool initiallyExpanded;
  final Key? toggleKey;

  @override
  State<_CollapsibleSettingsGroup> createState() =>
      _CollapsibleSettingsGroupState();
}

class _CollapsibleSettingsGroupState extends State<_CollapsibleSettingsGroup> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              button: true,
              expanded: _expanded,
              child: InkWell(
                key: widget.toggleKey,
                borderRadius: BorderRadius.circular(12),
                onTap: () => setState(() => _expanded = !_expanded),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      if (widget.icon != null) ...[
                        Icon(widget.icon, color: colors.primary),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        child: Text(
                          widget.title,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Icon(
                        _expanded
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
                        color: colors.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (_expanded) ...[const SizedBox(height: 16), ...widget.children],
          ],
        ),
      ),
    );
  }
}
