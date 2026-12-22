import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'settings_ui.dart';

/// Fixed command shown to the user before any Root probe. The native side
/// ignores Dart arguments and runs only this same fixed read-only command.
const rootProbeCommand = "su -c 'id -u; uname -m'";

class RootManagerInfo {
  const RootManagerInfo({
    required this.id,
    required this.name,
    required this.packageName,
    required this.installed,
    this.version,
  });

  final String id;
  final String name;
  final String packageName;
  final bool installed;
  final String? version;

  factory RootManagerInfo.fromMap(Map<dynamic, dynamic> map) => RootManagerInfo(
    id: map['id'] as String? ?? '',
    name: map['name'] as String? ?? '',
    packageName: map['packageName'] as String? ?? '',
    installed: map['installed'] == true,
    version: map['version'] as String?,
  );
}

/// Non-root information about the device and installed Root managers.
class RootEnvironment {
  const RootEnvironment({
    required this.androidRelease,
    required this.sdkInt,
    required this.abis,
    required this.kernel,
    required this.appUid,
    required this.managers,
    required this.probeCommand,
    required this.probeTimeoutMs,
  });

  final String androidRelease;
  final int sdkInt;
  final List<String> abis;
  final String kernel;
  final int appUid;
  final List<RootManagerInfo> managers;
  final String probeCommand;
  final int probeTimeoutMs;

  factory RootEnvironment.fromMap(Map<dynamic, dynamic> map) => RootEnvironment(
    androidRelease: map['androidRelease'] as String? ?? '',
    sdkInt: (map['sdkInt'] as num?)?.toInt() ?? 0,
    abis:
        (map['abis'] as List?)?.whereType<String>().toList(growable: false) ??
        const [],
    kernel: map['kernel'] as String? ?? '',
    appUid: (map['appUid'] as num?)?.toInt() ?? -1,
    managers:
        (map['managers'] as List?)
            ?.whereType<Map>()
            .map(RootManagerInfo.fromMap)
            .toList(growable: false) ??
        const [],
    probeCommand: map['probeCommand'] as String? ?? rootProbeCommand,
    probeTimeoutMs: (map['probeTimeoutMs'] as num?)?.toInt() ?? 60000,
  );
}

enum RootProbeStatus { granted, notRoot, denied, unavailable, timeout, error }

RootProbeStatus _parseRootProbeStatus(String? value) {
  switch (value) {
    case 'granted':
      return RootProbeStatus.granted;
    case 'notRoot':
      return RootProbeStatus.notRoot;
    case 'denied':
      return RootProbeStatus.denied;
    case 'unavailable':
      return RootProbeStatus.unavailable;
    case 'timeout':
      return RootProbeStatus.timeout;
    default:
      return RootProbeStatus.error;
  }
}

class RootProbeResult {
  const RootProbeResult({
    required this.status,
    required this.command,
    this.uid,
    this.machine,
    this.exitCode,
    this.output = '',
    required this.message,
  });

  final RootProbeStatus status;
  final String command;
  final int? uid;
  final String? machine;
  final int? exitCode;
  final String output;
  final String message;

  factory RootProbeResult.fromMap(Map<dynamic, dynamic> map) => RootProbeResult(
    status: _parseRootProbeStatus(map['status'] as String?),
    command: map['command'] as String? ?? rootProbeCommand,
    uid: (map['uid'] as num?)?.toInt(),
    machine: map['machine'] as String?,
    exitCode: (map['exitCode'] as num?)?.toInt(),
    output: map['output'] as String? ?? '',
    message: map['message'] as String? ?? 'Root 检查未返回可读结果。',
  );

  String get label {
    switch (status) {
      case RootProbeStatus.granted:
        return '已获得 Root';
      case RootProbeStatus.notRoot:
        return '未获得 Root';
      case RootProbeStatus.denied:
        return '被拒绝或失败';
      case RootProbeStatus.unavailable:
        return 'su 不可用';
      case RootProbeStatus.timeout:
        return '结果未知（超时）';
      case RootProbeStatus.error:
        return '检查失败';
    }
  }
}

/// Method-channel bridge to the minimal native Root broker.
class RootBridge {
  const RootBridge({this.channel = const MethodChannel('com.longu.ll/root')});

  final MethodChannel channel;

  Future<RootEnvironment> getEnvironment() async {
    final map = await channel.invokeMapMethod<dynamic, dynamic>(
      'getEnvironment',
    );
    if (map == null) throw const FormatException('empty root environment');
    return RootEnvironment.fromMap(map);
  }

  Future<RootProbeResult> probeRootIdentity() async {
    final map = await channel.invokeMapMethod<dynamic, dynamic>(
      'probeRootIdentity',
    );
    if (map == null) throw const FormatException('empty root probe result');
    return RootProbeResult.fromMap(map);
  }
}

class RootSettingsScreen extends StatefulWidget {
  const RootSettingsScreen({super.key, this.bridge = const RootBridge()});

  final RootBridge bridge;

  @override
  State<RootSettingsScreen> createState() => _RootSettingsScreenState();
}

class _RootSettingsScreenState extends State<RootSettingsScreen> {
  RootEnvironment? _environment;
  bool _loading = true;
  bool _available = true;
  String? _environmentNotice;
  RootProbeResult? _probe;
  bool _probing = false;
  String? _probeNotice;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _loadEnvironment();
  }

  @override
  void dispose() {
    ++_generation;
    super.dispose();
  }

  Future<void> _loadEnvironment() async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _environmentNotice = null;
    });
    try {
      final environment = await widget.bridge.getEnvironment();
      if (!mounted || generation != _generation) return;
      setState(() {
        _environment = environment;
        _available = true;
        _loading = false;
      });
    } on MissingPluginException {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _available = false;
        _environment = null;
        _environmentNotice = 'Root 检测需要在 Android 应用中使用。';
      });
    } on PlatformException {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _environmentNotice = '暂时无法读取设备环境，请刷新重试。';
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _environmentNotice = '暂时无法读取设备环境，请刷新重试。';
      });
    }
  }

  Future<void> _confirmAndProbe() async {
    if (_probing || !_available) return;
    final command = _environment?.probeCommand ?? rootProbeCommand;
    final timeoutMs = _environment?.probeTimeoutMs ?? 60000;
    final seconds = (timeoutMs / 1000).round();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('检查 Root 授权'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('将要运行固定只读命令：'),
              const SizedBox(height: 8),
              SelectableText(
                command,
                style: const TextStyle(fontFamily: 'monospace'),
              ),
              const SizedBox(height: 12),
              Text(
                'Root 管理器可能弹出授权请求，最长等待约 $seconds 秒。'
                '批准后以 Root 身份运行 id -u 和 uname -m，并读取输出。',
              ),
              const SizedBox(height: 8),
              const Text(
                '不会读取或修改文件、系统设置、启动项，不会安装模块，'
                '不联网，也不会把结果发送给模型。可以拒绝，拒绝不影响其他功能。',
              ),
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
            child: const Text('继续检查'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _probing = true;
      _probe = null;
      _probeNotice = null;
    });
    try {
      final result = await widget.bridge.probeRootIdentity();
      if (!mounted) return;
      setState(() {
        _probe = result;
        _probing = false;
      });
    } on MissingPluginException {
      if (!mounted) return;
      setState(() {
        _probing = false;
        _available = false;
        _probeNotice = 'Root 检测需要在 Android 应用中使用。';
      });
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() {
        _probing = false;
        _probeNotice = error.code == 'probe_busy'
            ? '已有 Root 检查正在进行，请等待当前检查结束。'
            : 'Root 检查未能完成，结果未知；请先查看 Root 管理器，再手动重试。';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _probing = false;
        _probeNotice = 'Root 检查未能完成，结果未知；请先查看 Root 管理器，再手动重试。';
      });
    }
  }

  IconData get _probeIcon {
    switch (_probe?.status) {
      case RootProbeStatus.granted:
        return Icons.check_circle_outline_rounded;
      case RootProbeStatus.denied:
      case RootProbeStatus.notRoot:
        return Icons.block_rounded;
      case RootProbeStatus.timeout:
      case RootProbeStatus.error:
        return Icons.help_outline_rounded;
      case RootProbeStatus.unavailable:
      case null:
        return Icons.info_outline_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final environment = _environment;
    final probe = _probe;
    return SettingsPageFrame(
      title: 'Root / Sui',
      children: [
        SettingsGroup(
          title: '设备与 Root 管理器',
          icon: Icons.phone_android_rounded,
          trailing: TextButton.icon(
            onPressed: _loading ? null : _loadEnvironment,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: Text(_loading ? '读取中' : '刷新'),
          ),
          children: [
            if (_environmentNotice != null) ...[
              Text(_environmentNotice!, style: theme.textTheme.bodyMedium),
              const SizedBox(height: 12),
            ],
            if (environment != null) ...[
              _InfoRow(
                label: 'Android',
                value:
                    '${environment.androidRelease}（API ${environment.sdkInt}）',
              ),
              _InfoRow(
                label: 'ABI',
                value: environment.abis.isEmpty
                    ? '未知'
                    : environment.abis.join(' / '),
              ),
              _InfoRow(
                label: '内核',
                value: environment.kernel.isEmpty ? '未知' : environment.kernel,
              ),
              _InfoRow(
                label: '应用 UID',
                value: environment.appUid >= 0 ? '${environment.appUid}' : '未知',
              ),
              const SizedBox(height: 8),
              for (final manager in environment.managers) ...[
                Row(
                  children: [
                    Icon(
                      manager.installed
                          ? Icons.check_circle_outline_rounded
                          : Icons.remove_circle_outline_rounded,
                      size: 18,
                      color: manager.installed
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        manager.version != null && manager.version!.isNotEmpty
                            ? '${manager.name} ${manager.version}'
                            : manager.name,
                      ),
                    ),
                    Text(
                      manager.installed ? '已安装' : '未检测到',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 26, bottom: 6),
                  child: Text(
                    manager.packageName,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Text(
                '检测到管理器应用不等于已获得 Root；管理器可能隐藏或更名，'
                '未检测到也不证明设备没有 Root。',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ],
        ),
        const SizedBox(height: 16),
        SettingsGroup(
          title: 'Root 检查',
          icon: Icons.shield_outlined,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Chip(
                  avatar: Icon(_probeIcon, size: 18),
                  label: Text(_probing ? '等待授权' : probe?.label ?? '未检查'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              '只读检查：运行固定命令并确认 su 返回的 UID。'
              'Root 授权由 Root 管理器决定；每次点击都会重新请求，不会自动重试。',
              style: theme.textTheme.bodyMedium,
            ),
            if (probe != null) ...[
              const SizedBox(height: 12),
              Text(probe.message, style: theme.textTheme.bodyMedium),
              if (probe.uid != null ||
                  probe.machine != null ||
                  probe.exitCode != null) ...[
                const SizedBox(height: 8),
                _InfoRow(label: 'UID', value: probe.uid?.toString() ?? '未返回'),
                _InfoRow(label: '架构', value: probe.machine ?? '未返回'),
                _InfoRow(
                  label: '退出码',
                  value: probe.exitCode?.toString() ?? '无',
                ),
              ],
              if (probe.output.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text('命令输出（截断）：', style: theme.textTheme.bodySmall),
                const SizedBox(height: 4),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: theme.colorScheme.outlineVariant),
                  ),
                  child: SelectableText(
                    probe.output,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
              ],
            ],
            if (_probeNotice != null) ...[
              const SizedBox(height: 12),
              Text(_probeNotice!, style: theme.textTheme.bodyMedium),
            ],
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                onPressed: _probing || !_available ? null : _confirmAndProbe,
                icon: const Icon(Icons.lock_open_rounded),
                label: Text(_probing ? '等待 Root 授权…' : '检查 Root 授权'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        const SettingsGroup(
          title: 'Sui / Shizuku（阶段 F）',
          icon: Icons.extension_outlined,
          children: [
            Text(
              'Sui/Shizuku 与 Root 是分开的通道，当前未接入、不会探测或请求授权；'
              '即使 Root 已授权，也不会用 Sui 或 Root 代替对方的授权。',
            ),
          ],
        ),
        const SizedBox(height: 16),
        const SettingsGroup(
          title: '权限边界',
          icon: Icons.policy_outlined,
          children: [
            Text(
              '当前 Root broker 只提供这一项固定只读检查，不接受任意命令、路径或 shell 参数，'
              '聊天模型无法调用。后续 Root 操作会逐项展示对象和影响并再次确认；'
              'Linux chroot 和挂载管理仍未接入。',
            ),
          ],
        ),
      ],
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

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
