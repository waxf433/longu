import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'linux_environment.dart';

typedef ChrootEnvironmentLoader = Future<LinuxEnvironment?> Function();

/// Status card shown in the home left drawer. It reads the same Linux
/// environment/task interface as the Linux settings page and can open that
/// page for management.
class ChrootStatusCard extends StatefulWidget {
  const ChrootStatusCard({super.key, this.loader, this.onOpen, this.trailing});

  final ChrootEnvironmentLoader? loader;
  final VoidCallback? onOpen;
  final Widget? trailing;

  @override
  State<ChrootStatusCard> createState() => _ChrootStatusCardState();
}

class _ChrootStatusCardState extends State<ChrootStatusCard> {
  LinuxEnvironment? _environment;
  bool _loading = false;
  String? _error;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant ChrootStatusCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.loader != widget.loader) _load();
  }

  @override
  void dispose() {
    ++_generation;
    super.dispose();
  }

  Future<void> _load({bool refresh = false}) async {
    if (refresh) {
      const LinuxBridge().access.record('linuxEnvironment', null);
    }
    final loader = widget.loader;
    final generation = ++_generation;
    if (loader == null) {
      if (mounted) {
        setState(() {
          _loading = false;
          _environment = null;
          _error = null;
        });
      }
      return;
    }
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final environment = await loader();
      if (!mounted || generation != _generation) return;
      setState(() {
        _environment = environment;
        _loading = false;
      });
    } on MissingPluginException {
      if (!mounted || generation != _generation) return;
      setState(() {
        _environment = null;
        _loading = false;
        _error = '需要在 Android 应用中使用';
      });
    } on PlatformException catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _environment = null;
        _loading = false;
        _error = error.message ?? '无法读取 Linux 环境状态';
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _environment = null;
        _loading = false;
        _error = '无法读取 Linux 环境状态';
      });
    }
  }

  String get _subtitle {
    if (_loading) return '正在读取 Linux 环境…';
    if (_error != null) return _error!;
    final environment = _environment;
    if (environment == null) return '尚未读取到 Linux 环境状态';
    if (!environment.rootfs.installed) return 'Ubuntu rootfs 未安装';
    return 'Ubuntu ${environment.rootfs.version ?? '已安装'} · ${formatBytes(environment.rootfsBytes)}';
  }

  @override
  Widget build(BuildContext context) {
    final environment = _environment;
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: ExpansionTile(
        leading: const Icon(Icons.terminal_rounded),
        title: const Text('chroot'),
        subtitle: Text(_subtitle),
        trailing: widget.trailing,
        shape: const Border(),
        collapsedShape: const Border(),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        onExpansionChanged: (expanded) {
          if (expanded && _environment == null && !_loading) _load();
        },
        children: [
          if (_loading) const Text('正在读取 Linux 环境…'),
          if (_error != null) Text(_error!),
          if (environment != null) ...[
            Text(
              'rootfs：${environment.rootfs.installed ? 'Ubuntu ${environment.rootfs.version ?? '未知版本'} · ${formatBytes(environment.rootfsBytes)}' : '未安装'}',
            ),
            Text(
              '项目：${environment.projectCount} 个 · ${formatBytes(environment.projectsBytes)}',
            ),
            Text('下载缓存：${formatBytes(environment.downloadsBytes)}'),
            Text(
              '可用存储：${formatBytes(environment.freeBytes)} / ${formatBytes(environment.totalBytes)}',
            ),
            Text(
              '架构：${environment.supported ? 'ARM64（${environment.abis.join(' / ')}）' : '不支持（${environment.abis.join(' / ')}）'}',
            ),
            Text(
              '终端任务：${environment.taskRunning ? '运行中${environment.taskCommand != null && environment.taskCommand!.isNotEmpty ? ' · ${environment.taskCommand}' : ''}${environment.taskWorkingDirectory != null ? '（${environment.taskWorkingDirectory}）' : ''}' : '空闲'}',
            ),
            const SizedBox(height: 6),
            const Text('chroot 不是安全沙箱；当前不挂载 Android 用户目录。'),
          ],
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (widget.loader != null)
                TextButton.icon(
                  onPressed: _loading ? null : () => _load(refresh: true),
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('刷新'),
                ),
              if (widget.onOpen != null)
                FilledButton.tonalIcon(
                  onPressed: widget.onOpen,
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  label: const Text('打开 Linux 环境'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
