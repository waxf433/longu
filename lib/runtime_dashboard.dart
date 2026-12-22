import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'chat_client.dart';
import 'model_catalog.dart';
import 'model_routes.dart';
import 'model_profile_store.dart';
import 'settings_ui.dart';

typedef RuntimeStatusLoader = Future<Map<String, dynamic>?> Function();
typedef DashboardProfileLoader = Future<ModelProfile?> Function();
typedef DashboardKeyLoader = Future<String?> Function(String profileId);
typedef DashboardCatalogLoader = Future<List<AvailableModel>> Function(
  ModelProfile profile,
  String apiKey,
  http.Client client,
);

enum DashboardCard {
  runtime('运行状态', Icons.monitor_heart_outlined),
  model('模型连接', Icons.hub_outlined),
  chroot('chroot', Icons.terminal_rounded),
  pet('桌宠与互动', Icons.pets_rounded);

  const DashboardCard(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// Live information about this app. Credentials leave storage only on a tap.
class RuntimeDashboard extends StatefulWidget {
  const RuntimeDashboard({
    super.key,
    this.runtimeLoader,
    this.profileLoader,
    this.keyLoader,
    this.catalogLoader,
    this.chatClient,
    this.onManageModels,
    this.selection,
    this.cards = DashboardCard.values,
    this.onRemove,
    this.petCard,
  });

  final RuntimeStatusLoader? runtimeLoader;
  final DashboardProfileLoader? profileLoader;
  final DashboardKeyLoader? keyLoader;
  final DashboardCatalogLoader? catalogLoader;
  final StreamingChatClient? chatClient;
  final VoidCallback? onManageModels;
  final ModelProfile? selection;
  final List<DashboardCard> cards;
  final ValueChanged<DashboardCard>? onRemove;
  final Widget? petCard;

  @override
  State<RuntimeDashboard> createState() => _RuntimeDashboardState();
}

class _RuntimeDashboardState extends State<RuntimeDashboard>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('com.longu.ll/runtime');
  static const _storage = FlutterSecureStorage();
  final _profiles = ModelProfileStore();
  Timer? _timer;
  bool _foreground = true;
  bool _visible = false;
  int _generation = 0;
  int? _runtimePending;
  int? _profilePending;
  Map<String, dynamic>? _runtime;
  Map<String, dynamic>? _baseline;
  double? _cpu;
  bool _runtimeUnavailable = false;
  ModelProfile? _profile;
  bool _profileLoaded = false;
  String? _connection;
  DateTime? _checkedAt;
  bool _checking = false;
  int _checkGeneration = 0;
  http.Client? _client;
  ChatCancellation? _probe;

  bool get _routeCurrent => ModalRoute.of(context)?.isCurrent ?? true;
  bool get _active => mounted && _foreground && _visible && _routeCurrent;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
  }

  @override
  void didUpdateWidget(RuntimeDashboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.cards.contains(DashboardCard.model) && _checking) {
      _cancelCheck();
    }
    if (!widget.cards.contains(DashboardCard.runtime)) {
      _baseline = null;
      _cpu = null;
      _runtime = null;
    }
    if (!identical(oldWidget.cards, widget.cards)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _tick();
      });
    }
    if (widget.selection != oldWidget.selection) {
      _acceptProfile(widget.selection);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _startTimer();
      _tick();
    });
  }

  void _startTimer() {
    if (!_foreground || _timer != null) return;
    // While covered, this timer only probes route visibility; it does no I/O.
    _timer = Timer.periodic(const Duration(seconds: 3), (_) => _tick());
  }

  void _tick() {
    if (!mounted || !_foreground) return;
    if (!_routeCurrent) {
      if (_visible) _suspend();
      return;
    }
    if (!_visible) {
      _visible = true;
      _baseline = null;
      _cpu = null;
    }
    if (widget.cards.contains(DashboardCard.runtime)) {
      unawaited(_sampleRuntime());
    }
    if (widget.cards.contains(DashboardCard.model)) unawaited(_loadProfile());
  }

  void _cancelCheck() {
    _checkGeneration++;
    _probe?.cancel();
    _probe = null;
    _client?.close();
    _client = null;
    _checking = false;
  }

  void _suspend() {
    _visible = false;
    _generation++;
    _baseline = null;
    _cpu = null;
    _cancelCheck();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) {
      _timer?.cancel();
      _timer = null;
      _suspend();
    } else {
      _startTimer();
      _tick();
    }
    if (mounted) setState(() {});
  }

  bool _valid(int generation) => _active && generation == _generation;

  Future<void> _sampleRuntime() async {
    if (!_active || _runtimePending != null) return;
    final generation = _generation;
    _runtimePending = generation;
    try {
      final data =
          await (widget.runtimeLoader?.call() ??
              _channel.invokeMapMethod<String, dynamic>('getRuntimeStatus'));
      if (!_valid(generation) ||
          !widget.cards.contains(DashboardCard.runtime)) {
        return;
      }
      if (data == null ||
          ![
            'pssKb',
            'cpuTimeMs',
            'elapsedMs',
            'processors',
            'uptimeMs',
          ].every((key) => data[key] is int && (data[key] as int) >= 0)) {
        throw const FormatException('Invalid runtime metrics');
      }
      final previous = _baseline;
      double? cpu;
      if (previous != null) {
        final wall =
            (data['elapsedMs'] as int) - (previous['elapsedMs'] as int);
        final used =
            (data['cpuTimeMs'] as int) - (previous['cpuTimeMs'] as int);
        if (wall > 0 && used >= 0) cpu = used / wall * 100;
      }
      setState(() {
        _runtime = data;
        _baseline = data;
        _cpu = cpu;
        _runtimeUnavailable = false;
      });
    } catch (_) {
      if (!_valid(generation)) return;
      setState(() {
        _runtime = null;
        _baseline = null;
        _cpu = null;
        _runtimeUnavailable = true;
      });
    } finally {
      if (_runtimePending == generation) _runtimePending = null;
    }
  }

  Future<ModelProfile?> _readProfile() =>
      widget.profileLoader?.call() ?? _profiles.loadActiveProfile();

  static bool _sameProfile(ModelProfile? a, ModelProfile? b) =>
      a?.id == b?.id &&
      a?.protocol == b?.protocol &&
      a?.endpoint == b?.endpoint &&
      a?.model == b?.model;

  void _acceptProfile(ModelProfile? profile) {
    if (!_sameProfile(profile, _profile)) {
      _cancelCheck();
      _connection = null;
      _checkedAt = null;
    }
    _profile = profile;
    _profileLoaded = true;
  }

  Future<void> _loadProfile() async {
    if (!_active || _profilePending != null) return;
    final generation = _generation;
    _profilePending = generation;
    try {
      final profile = await _readProfile();
      if (!_valid(generation)) return;
      setState(() => _acceptProfile(profile));
    } catch (_) {
      if (!_valid(generation)) return;
      setState(() {
        _acceptProfile(null);
        _connection = '无法读取模型配置';
      });
    } finally {
      if (_profilePending == generation) _profilePending = null;
    }
  }

  Future<String?> _readKey(String id) async {
    if (widget.keyLoader != null) return widget.keyLoader!(id);
    final key = await _storage.read(key: 'model.apiKey.$id');
    if (key != null || id != 'default') return key;
    return _storage.read(key: 'model.apiKey');
  }

  static const _testText = '请只回复：你好';

  Future<void> _confirmChat(ModelProfile target) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('测试模型对话？'),
        scrollable: true,
        content: Text(
          '向 ${_host(target.endpoint)} 的 ${target.model} 发送一条测试消息：“$_testText”。不附带对话、图片或人格资料。服务商可能按用量计费。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('发送测试'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || !_foreground || !_routeCurrent) return;
    if (!_visible) _tick();
    if (_sameProfile(target, _profile)) await _checkConnection(chat: true);
  }

  Future<void> _checkConnection({bool chat = false}) async {
    if (!_active || _checking) return;
    final profile = _profile;
    if (profile == null) return;
    final generation = _generation;
    final check = ++_checkGeneration;
    final client = http.Client();
    _client = client;
    setState(() {
      _checking = true;
      _connection = null;
      _checkedAt = null;
    });
    bool valid() =>
        _valid(generation) &&
        check == _checkGeneration &&
        _sameProfile(profile, _profile);
    String result;
    try {
      // Do not send a newly saved key to an endpoint from a previous frame.
      final current = await _readProfile();
      if (!valid()) return;
      if (!_sameProfile(profile, current)) {
        setState(() => _acceptProfile(current));
        return;
      }
      final key = await _readKey(profile.id) ?? '';
      if (!valid()) throw StateError('Check cancelled');
      final uri = Uri.tryParse(profile.endpoint);
      if (uri == null ||
          !['https', 'http'].contains(uri.scheme) ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty) {
        throw const FormatException('Invalid endpoint');
      }
      if (chat) {
        if (key.isEmpty && profile.protocol != 'ollama') {
          throw const ChatRequestException('请在模型设置中填写 API Key');
        }
        final cancel = _probe = ChatCancellation();
        final transport =
            widget.chatClient ?? DefaultChatClient(clientFactory: () => client);
        final response = await transport
            .stream(
              ModelRoutes(uri, profile.protocol).chat(profile.model),
              key,
              {
                'model': profile.model,
                'protocol': profile.protocol,
                'system': '',
                'messages': const [
                  {'role': 'user', 'content': _testText},
                ],
              },
              cancellation: cancel,
            )
            .join()
            .timeout(
              const Duration(seconds: 45),
              onTimeout: () {
                cancel.cancel();
                throw const ChatRequestException('测试对话超时，请检查服务地址和模型');
              },
            );
        result = response.trim().isEmpty ? '测试未收到文字回复' : '对话已接通 · 当前模型已返回文字';
      } else {
        final models =
            await (widget.catalogLoader?.call(profile, key, client) ??
                ModelCatalogService(client: client).listModels(
                  protocol: profile.protocol,
                  baseUri: uri,
                  apiKey: key,
                ));
        result = models.isEmpty
            ? '服务已响应，但模型列表为空；无法确认推理可用'
            : '服务可达 · 模型目录返回 ${models.length} 个\n'
                  '${models.any((m) => m.id == profile.model) ? '当前型号在目录中' : '当前型号未在目录中'}；仅供参考，未验证推理';
      }
    } on ChatRequestException catch (error) {
      result = '对话测试失败 · ${error.message}';
    } on ModelCatalogException catch (error) {
      final code = error.statusCode;
      result = switch (code) {
        401 || 403 => '服务已响应 · 请检查密钥或访问权限（HTTP $code）',
        int() => '服务已响应 · 读取模型目录失败（HTTP $code）',
        _ => '连接失败或模型目录不可用，请检查配置和网络',
      };
    } catch (_) {
      result = chat ? '对话测试失败，请检查地址、协议和密钥' : '不可达或模型列表不可用，请检查配置、网络和服务';
    }
    try {
      if (!valid()) return;
      // Re-read before publishing: settings may have changed during the request.
      final latest = await _readProfile();
      if (!valid()) return;
      if (!_sameProfile(profile, latest)) {
        setState(() => _acceptProfile(latest));
        return;
      }
      setState(() {
        _connection = result;
        _checkedAt = DateTime.now();
      });
    } catch (_) {
      if (valid()) {
        setState(() => _connection = '无法读取模型配置，请重新检查');
      }
    } finally {
      client.close();
      if (check == _checkGeneration) {
        _client = null;
        _probe = null;
        if (mounted) setState(() => _checking = false);
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _suspend();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  String _host(String endpoint) {
    final uri = Uri.tryParse(endpoint);
    return uri != null && uri.hasAuthority && uri.host.isNotEmpty
        ? uri.host
        : '地址未配置或无效';
  }

  String _uptime(int milliseconds) {
    final duration = Duration(milliseconds: milliseconds);
    return '${duration.inHours} 小时 ${duration.inMinutes % 60} 分 '
        '${duration.inSeconds % 60} 秒';
  }

  String _time(DateTime time) => [
    time.hour,
    time.minute,
    time.second,
  ].map((part) => part.toString().padLeft(2, '0')).join(':');

  Widget _detail(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 3,
      children: [
        Text(
          label,
          style: Theme.of(context).textTheme.labelMedium
              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w600)),
      ],
    ),
  );

  Widget _metric(String label, String value) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer.withValues(alpha: .36),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: theme.textTheme.labelMedium),
            const SizedBox(height: 4),
            Text(
              value,
              style: theme.textTheme.titleMedium?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final runtime = _runtime;
    final profile = _profile;
    final configured = profile != null && profile.endpoint.trim().isNotEmpty;
    Widget? remove(DashboardCard card) => widget.onRemove == null
        ? null
        : IconButton(
            tooltip: '移出${card.label}',
            onPressed: () => widget.onRemove!(card),
            icon: const Icon(Icons.remove_circle_outline_rounded, size: 19),
          );
    Widget card(DashboardCard type) => switch (type) {
      DashboardCard.runtime => SettingsGroup(
        title: '运行状态',
        trailing: remove(type),
        icon: Icons.monitor_heart_outlined,
        children: [
          if (runtime == null)
            Text(_runtimeUnavailable ? '运行指标仅 Android 可用' : '正在读取运行指标…')
          else ...[
            LayoutBuilder(
              builder: (context, constraints) {
                final wide =
                    constraints.maxWidth >=
                    MediaQuery.textScalerOf(context).scale(260);
                final width = wide
                    ? (constraints.maxWidth - 10) / 2
                    : constraints.maxWidth;
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    SizedBox(
                      width: width,
                      child: _metric(
                        '内存 · PSS',
                        '${((runtime['pssKb'] as int) / 1024).toStringAsFixed(1)} MiB',
                      ),
                    ),
                    SizedBox(
                      width: width,
                      child: _metric(
                        'CPU 占用',
                        _cpu == null ? '采样中…' : '${_cpu!.toStringAsFixed(1)}%',
                      ),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 12),
            _detail('进程运行时长', _uptime(runtime['uptimeMs'] as int)),
            Text(
              '龙骨进程 · 3 秒刷新 · CPU 以单核基准计',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ],
      ),
      DashboardCard.model => SettingsGroup(
        title: '模型连接',
        trailing: remove(type),
        icon: Icons.hub_outlined,
        children: [
          Text(
            _checking
                ? '检查中…'
                : _connection ??
                      (!_profileLoaded
                          ? '正在读取模型配置…'
                          : configured
                          ? '已配置 · 尚未检查'
                          : '尚未配置模型服务'),
          ),
          if (profile != null) ...[
            const SizedBox(height: 12),
            _detail(
              profile.label.isEmpty ? '未命名渠道' : profile.label,
              profile.model.isEmpty ? '未选择' : profile.model,
            ),
            _detail(profile.protocol, _host(profile.endpoint)),
          ],
          if (_checkedAt != null) Text('检查时间 ${_time(_checkedAt!)}'),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (!configured && widget.onManageModels != null)
                FilledButton.tonalIcon(
                  onPressed: widget.onManageModels,
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('添加模型'),
                )
              else
                OutlinedButton.icon(
                  onPressed: configured && !_checking ? _checkConnection : null,
                  icon: const Icon(Icons.network_check),
                  label: const Text('检查连接'),
                ),
              if (configured && profile.model.isNotEmpty)
                FilledButton.tonalIcon(
                  onPressed: _checking ? null : () => _confirmChat(profile),
                  icon: const Icon(Icons.chat_outlined),
                  label: const Text('测试对话'),
                ),
            ],
          ),
          if (configured) ...[
            const SizedBox(height: 8),
            Text(
              '检查目录不计入对话，测试对话需确认发送。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ],
      ),
      DashboardCard.chroot => Card(
        margin: EdgeInsets.zero,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        ),
        child: ExpansionTile(
          leading: const Icon(Icons.terminal_rounded),
          title: const Text('chroot'),
          subtitle: const Text('尚未接入'),
          trailing: remove(type),
          shape: const Border(),
          collapsedShape: const Border(),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
          children: const [Text('龙骨暂不管理 chroot，无法判断外部环境是否在运行。')],
        ),
      ),
      DashboardCard.pet =>
        widget.petCard == null
            ? const SizedBox.shrink()
            : Card(
                margin: EdgeInsets.zero,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                  side: BorderSide(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ListTile(
                      leading: const Icon(Icons.pets_rounded),
                      title: const Text('桌宠与互动'),
                      trailing: remove(type),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
                      child: widget.petCard,
                    ),
                  ],
                ),
              ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final type in widget.cards)
          Padding(
            key: ValueKey(type),
            padding: const EdgeInsets.only(bottom: 12),
            child: card(type),
          ),
      ],
    );
  }
}
