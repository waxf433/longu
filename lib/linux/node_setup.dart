import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'linux_environment.dart';
import 'linux_tasks.dart';

/// Explicitly-confirmed, app-private Node.js preparation for the chroot.
/// Nothing is downloaded from this card until the user confirms the pinned
/// official release and the native bridge accepts the request.
class NodeSetupCard extends StatefulWidget {
  const NodeSetupCard({
    super.key,
    required this.environment,
    required this.bridge,
    required this.tasks,
    required this.onRefresh,
    this.blocked = false,
  });

  final LinuxEnvironment? environment;
  final LinuxBridge bridge;
  final LinuxTaskController tasks;
  final VoidCallback onRefresh;
  final bool blocked;

  @override
  State<NodeSetupCard> createState() => _NodeSetupCardState();
}

class _NodeSetupCardState extends State<NodeSetupCard> {
  bool _installing = false;
  String? _error;

  Future<void> _install() async {
    final environment = widget.environment;
    if (_installing ||
        widget.blocked ||
        widget.tasks.busy ||
        environment == null) {
      return;
    }
    final release = environment.nodeRelease ?? '24.24.0';
    final size = environment.nodeSizeBytes == null
        ? '官方固定大小'
        : formatBytes(environment.nodeSizeBytes!);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('准备 Node.js？'),
        content: Text(
          '将从 nodejs.org 下载并校验固定的 Node.js $release ARM64 归档（$size），安装到 Ubuntu 用户目录。不会使用 Root 运行 Node，也不会覆盖已有 .local/node。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('确认下载并安装'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _installing = true;
      _error = null;
    });
    try {
      await widget.bridge.installNode();
      if (mounted) widget.onRefresh();
    } on PlatformException catch (error) {
      if (mounted) setState(() => _error = error.message ?? 'Node.js 准备失败');
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Node.js 准备失败；不会自动重试。');
    } finally {
      if (mounted) setState(() => _installing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final environment = widget.environment;
    final theme = Theme.of(context);
    final installed = environment?.nodeInstalled == true;
    final blockedReason = environment?.nodeBlockedReason;
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Node.js 工具环境', style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              environment == null
                  ? '正在读取 Linux 环境…'
                  : !environment.rootfs.installed
                  ? '请先安装 Ubuntu rootfs。'
                  : installed
                  ? 'Node.js ${environment.nodeVersion ?? environment.nodeRelease ?? '已就绪'} 已安装到用户目录。'
                  : blockedReason ?? '可选：为本机 Agent 终端准备 Node.js。',
            ),
            if (_error != null) ...[
              const SizedBox(height: 6),
              Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
            ],
            if (!installed && environment?.rootfs.installed == true) ...[
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  onPressed: widget.blocked || _installing ? null : _install,
                  icon: const Icon(Icons.download_rounded),
                  label: Text(_installing ? '准备中…' : '准备 Node.js'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
