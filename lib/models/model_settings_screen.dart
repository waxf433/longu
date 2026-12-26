part of '../main.dart';

class ModelSettingsScreen extends StatefulWidget {
  const ModelSettingsScreen({
    super.key,
    this.keyStore = const SecureApiKeyStore(),
    this.connectionProbe = _defaultModelConnectionProbe,
    this.modelLoader,
  });

  final ApiKeyStore keyStore;
  final ModelConnectionProbe connectionProbe;
  final Future<List<AvailableModel>> Function({
    required String protocol,
    required Uri baseUri,
    required String apiKey,
  })?
  modelLoader;

  @override
  State<ModelSettingsScreen> createState() => _ModelSettingsScreenState();
}

class _ModelSettingsScreenState extends State<ModelSettingsScreen> {
  final _provider = TextEditingController(text: 'OpenAI 兼容');
  final _endpoint = TextEditingController();
  final _model = TextEditingController();
  final _apiKey = TextEditingController();
  bool _hasSavedKey = false;
  bool _saving = false;
  bool _checking = false;
  bool _loadingModels = false;
  bool _selectingModels = false;
  bool _initializing = true;
  String? _storageWarning;
  String _protocol = 'openai';
  String _activeProfileId = 'default';
  String _editingProfileId = 'default';
  List<ModelProfile> _profiles = const [];
  List<String> _selectedModels = [];
  bool _expandModels = false;
  bool _showEditor = false;
  AgentSlot? _agentDraft;
  bool get _bridgeEditor => _editingProfileId == AgentSlot.bridgeId;
  String _newSessionMode = 'last';

  bool get _busy => _initializing || _saving || _checking || _loadingModels;

  List<String> get _modelsInDraft => {
    for (final model in [..._selectedModels, _model.text])
      if (model.trim().isNotEmpty) model.trim(),
  }.toList();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) setState(() => _initializing = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      final store = await ModelProfileStore.open();
      final profiles = await store.loadProfiles();
      final profile = await store.loadActiveProfile();
      final activeId = profile?.id ?? 'default';
      String? key;
      try {
        key = await widget.keyStore.read(profileId: activeId);
      } catch (_) {
        key = null;
        _storageWarning = '安全存储暂不可用；已有 API Key 未被更改。';
      }
      if (!mounted) return;
      setState(() {
        _profiles = profiles;
        _activeProfileId = activeId;
        _editingProfileId = activeId;
        _provider.text =
            profile?.label ?? prefs.getString('model.provider') ?? '默认渠道';
        _protocol =
            profile?.protocol ?? prefs.getString('model.protocol') ?? 'openai';
        _endpoint.text =
            profile?.endpoint ?? prefs.getString('model.endpoint') ?? '';
        _model.text = profile?.model ?? prefs.getString('model.name') ?? '';
        _selectedModels =
            profile?.availableModels.toList() ??
            [if (_model.text.trim().isNotEmpty) _model.text.trim()];
        _expandModels = false;
        _hasSavedKey = key?.isNotEmpty ?? false;
        _newSessionMode =
            prefs.getString('model.newConversationMode') == 'fixed'
            ? 'fixed'
            : 'last';
      });
    } catch (_) {
      _notice('无法读取渠道配置，请稍后重试');
    } finally {
      if (mounted) setState(() => _initializing = false);
    }
  }

  Future<void> _selectProfile(String id) async {
    if (_busy) return;
    final profile = _profiles.where((item) => item.id == id).firstOrNull;
    if (profile == null) return;
    setState(() => _initializing = true);
    try {
      String? key;
      String? storageWarning;
      try {
        key = await widget.keyStore.read(profileId: id);
      } catch (_) {
        storageWarning = '安全存储暂不可用；已有 API Key 未被更改，可重新输入后保存。';
      }
      if (!mounted) return;
      setState(() {
        _editingProfileId = id;
        _agentDraft = null;
        _provider.text = profile.label;
        _protocol = profile.protocol;
        _endpoint.text = profile.endpoint;
        _model.text = profile.model;
        _selectedModels = profile.availableModels.toList();
        _expandModels = false;
        _apiKey.clear();
        _hasSavedKey = key?.isNotEmpty ?? false;
        _storageWarning = storageWarning;
        _showEditor = true;
      });
    } finally {
      if (mounted) setState(() => _initializing = false);
    }
  }

  Future<void> _openMagpieSetup() async {
    if (_busy) return;
    final usePreset = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('接入已有 Magpie 网关'),
        content: const Text(
          '此入口只预填 OpenAI 兼容渠道。需要你先自行运行 Magpie 并配置模型。'
          '龙骨不会安装或启动网关、读取其他应用的订阅凭据，也不会替你发送请求。'
          '在下一页核对地址、填写模型及网关要求的 API Key 后再保存。'
          '默认地址指本机；访问其他设备时请填写你信任的 HTTPS 地址。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('预填渠道'),
          ),
        ],
      ),
    );
    if (mounted && usePreset == true) _openNewProfile(magpie: true);
  }

  Future<void> _agentChannels() async {
    if (_busy) return;
    final routes = await AgentSlot.routes(_profiles);
    if (!mounted || _busy) return;
    final setup = await Navigator.push<AgentSetup>(
      context,
      MaterialPageRoute(
        builder: (context) => Theme(
          data: settingsTheme(Theme.of(context)),
          child: AgentChannelPage(profiles: _profiles, routes: routes),
        ),
      ),
    );
    if (setup == null || !mounted || _busy) return;
    if (setup.bridge) {
      final existing = _profiles
          .where((p) => p.id == AgentSlot.bridgeId)
          .firstOrNull;
      if (existing != null) {
        await _selectProfile(existing.id);
        if (!mounted || !_showEditor) return;
      } else {
        _openNewProfile();
      }
      setState(() {
        _agentDraft = setup.slot;
        _editingProfileId = AgentSlot.bridgeId;
        _provider.text = '本机 CLI';
        _protocol = 'openai';
        _endpoint.text = AgentSlot.bridgeUrl;
        _model.text = setup.slot!.cli!;
      });
    } else {
      _openNewProfile(agent: setup.slot);
    }
  }

  void _openNewProfile({bool magpie = false, AgentSlot? agent}) {
    if (_busy) return;
    setState(() {
      _agentDraft = agent;
      _editingProfileId = 'channel-${DateTime.now().microsecondsSinceEpoch}';
      _provider.clear();
      _protocol = 'openai';
      _endpoint.clear();
      if (magpie) {
        _provider.text = 'Magpie 网关';
        _endpoint.text = 'http://127.0.0.1:3425/v1';
      } else if (agent != null) {
        _provider.text = '${agent.label} · API';
        final (protocol, endpoint) = switch (agent) {
          AgentSlot.codex => ('responses', 'https://api.openai.com/v1'),
          AgentSlot.gemini => (
            'gemini',
            'https://generativelanguage.googleapis.com/v1beta',
          ),
          AgentSlot.claude => ('anthropic', 'https://api.anthropic.com/v1'),
          _ => ('openai', ''),
        };
        _protocol = protocol;
        _endpoint.text = endpoint;
      }
      _model.clear();
      _selectedModels = [];
      _expandModels = false;
      _apiKey.clear();
      _hasSavedKey = false;
      _storageWarning = null;
      _showEditor = true;
    });
  }

  Future<void> _activate(ModelChoice choice) async {
    if (_busy) return;
    setState(() => _saving = true);
    try {
      final store = await ModelProfileStore.open();
      final selected = await store.activateModel(choice.$1, choice.$2);
      final profiles = await store.loadProfiles();
      if (_newSessionMode == 'fixed') {
        await _saveFixedDefault(selected);
      }
      if (!mounted) return;
      setState(() {
        _profiles = profiles;
        _activeProfileId = selected.id;
      });
    } catch (_) {
      _notice('无法切换模型，请重新打开模型列表');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveFixedDefault(ModelProfile profile) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString('model.newConversationProfileId', profile.id);
    await preferences.setString('model.newConversationModel', profile.model);
  }

  Future<void> _pickDefaultModel() async {
    if (_busy || _profiles.isEmpty) return;
    final choice = await pickModel(context, _profiles, _activeProfileId);
    if (!mounted || _busy || choice == null) return;
    if (choice.$1.isEmpty || choice.$2.isEmpty) return;
    await _activate(choice);
  }

  Future<void> _setNewSessionMode(String mode) async {
    if (_busy || !{'last', 'fixed'}.contains(mode)) return;
    final previous = _newSessionMode;
    setState(() => _newSessionMode = mode);
    try {
      final preferences = await SharedPreferences.getInstance();
      if (mode == 'fixed') {
        final profile = _profiles
            .where((item) => item.id == _activeProfileId)
            .firstOrNull;
        if (profile != null) await _saveFixedDefault(profile);
      }
      if (!await preferences.setString('model.newConversationMode', mode)) {
        throw StateError('Unable to save new conversation model mode');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _newSessionMode = previous);
        _notice('新对话默认模型设置未能保存');
      }
    }
  }

  Future<void> _moveModel(ModelProfile profile, String model) async {
    if (_busy) return;
    final name = await showDialog<String>(
      context: context,
      builder: (_) => ModelGroupDialog(
        names: _profiles.expand((p) => p.modelGroups.values).toSet(),
        initial: profile.modelGroups[model] ?? '',
      ),
    );
    if (!mounted || name == null || _busy) return;
    final groups = {...profile.modelGroups}..remove(model);
    if (name.isNotEmpty) groups[model] = name;
    setState(() => _saving = true);
    try {
      final store = await ModelProfileStore.open();
      await store.saveProfile(profile.copyWith(modelGroups: groups));
      final profiles = await store.loadProfiles();
      if (mounted) setState(() => _profiles = profiles);
    } catch (_) {
      _notice('无法保存分组，请重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _backToChannels() {
    if (_busy) return;
    _apiKey.clear();
    FocusScope.of(context).unfocus();
    setState(() => _showEditor = false);
  }

  Future<void> _deleteProfile() async {
    if (_busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这个渠道？'),
        content: Text('“${_provider.text}”的配置和安全存储密钥都会删除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _saving = true);
    try {
      await widget.keyStore.delete(profileId: _editingProfileId);
      final store = await ModelProfileStore.open();
      await store.deleteProfile(_editingProfileId);
      await AgentSlot.unbindProfile(_editingProfileId);
      final remaining = await store.loadProfiles();
      if (remaining.isEmpty) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('model.provider');
        await prefs.remove('model.protocol');
        await prefs.remove('model.endpoint');
        await prefs.remove('model.name');
      }
      _apiKey.clear();
      if (mounted) setState(() => _showEditor = false);
      await _load();
    } catch (_) {
      _notice('删除失败，请检查安全存储后重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    final endpoint = _endpoint.text.trim();
    final model = _model.text.trim();
    final uri = Uri.tryParse(endpoint);
    if (uri == null ||
        !uri.hasAuthority ||
        !{'http', 'https'}.contains(uri.scheme)) {
      _notice('请输入完整的 HTTP 或 HTTPS 服务地址');
      return;
    }
    if (model.isEmpty) {
      _notice('请填写模型名称');
      return;
    }
    if (_agentDraft != null &&
        !_bridgeEditor &&
        _protocol != 'ollama' &&
        _apiKey.text.trim().isEmpty) {
      _notice('请填写 API Key');
      return;
    }
    if (_agentDraft != null &&
        (uri.userInfo.isNotEmpty ||
            uri.host.isEmpty ||
            (uri.scheme != 'https' && uri.host != '127.0.0.1'))) {
      _notice('请使用 HTTPS 或本机回环地址，不要在地址内填写登录信息');
      return;
    }
    setState(() => _saving = true);
    try {
      if (_bridgeEditor && !await _verifyBridge()) return;
      if (!mounted) return;
      if (_apiKey.text.trim().isNotEmpty) {
        await widget.keyStore.write(
          _apiKey.text.trim(),
          profileId: _editingProfileId,
        );
      }
      final store = await ModelProfileStore.open();
      final profile = ModelProfile(
        id: _editingProfileId,
        label: _provider.text.trim().isEmpty ? '模型渠道' : _provider.text.trim(),
        protocol: _protocol,
        endpoint: endpoint,
        model: model,
        models: _modelsInDraft,
        modelGroups:
            _profiles
                .where((p) => p.id == _editingProfileId)
                .firstOrNull
                ?.modelGroups ??
            const {},
      );
      await store.saveProfile(profile);
      if (_agentDraft != null || _bridgeEditor) {
        await _agentDraft?.bind(profile);
        final profiles = await store.loadProfiles();
        final active = await store.loadActiveId();
        if (!mounted) return;
        setState(() {
          _profiles = profiles;
          _activeProfileId = active ?? 'default';
          _apiKey.clear();
          _showEditor = false;
        });
        _notice(
          _bridgeEditor
              ? '已核对本机 CLI 目录，登录状态请在终端确认'
              : '已保存并关联 ${_agentDraft!.label}',
        );
        return;
      }
      await store.selectProfile(_editingProfileId);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('model.provider', profile.label);
      await prefs.setString('model.protocol', _protocol);
      await prefs.setString('model.endpoint', endpoint);
      await prefs.setString('model.name', model);
      if (_newSessionMode == 'fixed') {
        await _saveFixedDefault(profile);
      }
      _profiles = await store.loadProfiles();
      if (!mounted) return;
      FocusScope.of(context).unfocus();
      setState(() {
        _activeProfileId = _editingProfileId;
        _showEditor = false;
        _hasSavedKey = _hasSavedKey || _apiKey.text.trim().isNotEmpty;
        _apiKey.clear();
      });
      _notice('配置已保存在本机');
    } catch (_) {
      _notice('保存失败，请检查设备安全存储状态后重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<String> _editorKey() async {
    if (_apiKey.text.trim().isNotEmpty) return _apiKey.text.trim();
    if (_protocol == 'ollama' && !_hasSavedKey) return '';
    return (await widget.keyStore.read(profileId: _editingProfileId) ?? '')
        .trim();
  }

  Future<bool> _verifyBridge() async {
    final token = await _editorKey();
    if (!RegExp(r'^[!-~]{32,256}$').hasMatch(token) ||
        token.codeUnits.toSet().length < 10) {
      _notice('请填写 32–256 位独立随机配对码，至少包含 10 种字符');
      return false;
    }
    final catalog = widget.modelLoader == null ? ModelCatalogService() : null;
    try {
      final models = await (widget.modelLoader ?? catalog!.listModels)(
        protocol: 'openai',
        baseUri: Uri.parse(AgentSlot.bridgeUrl),
        apiKey: token,
      );
      final ids = models.map((m) => m.id).toSet();
      if (!ids.contains(_model.text) ||
          _endpoint.text != AgentSlot.bridgeUrl ||
          _protocol != 'openai' ||
          !AgentSlot.values.any((s) => s.cli == _model.text)) {
        _notice('本机桥未找到所选 CLI，请检查安装与 PATH');
        return false;
      }
      return true;
    } on ModelCatalogException catch (e) {
      _notice(
        e.statusCode == 401 ? '配对码不匹配' : '未能读取本机 CLI 目录，请检查终端中的桥服务和 CLI 安装',
      );
      return false;
    } finally {
      catalog?.close();
    }
  }

  Future<void> _checkConnection() async {
    if (_busy) return;
    final endpoint = _endpoint.text.trim();
    final uri = Uri.tryParse(endpoint);
    if (uri == null ||
        !uri.hasAuthority ||
        !{'http', 'https'}.contains(uri.scheme)) {
      _notice('请先填写完整的 HTTP 或 HTTPS 服务地址');
      return;
    }
    if (_model.text.trim().isEmpty) {
      _notice('请先填写模型名称');
      return;
    }
    setState(() => _checking = true);
    try {
      final key = await _editorKey();
      if (_protocol != 'ollama' && key.isEmpty) {
        _notice('请填写 API Key');
        return;
      }
      final checkUri = ModelRoutes(uri, _protocol).catalog;
      final statusCode = await widget.connectionProbe(
        checkUri,
        key,
        protocol: _protocol,
      );
      if (statusCode >= 200 && statusCode < 300) {
        _notice('模型目录可达，尚未验证聊天回复');
      } else if (statusCode == 401 || statusCode == 403) {
        _notice('服务已响应，但 API Key 无效或没有访问权限');
      } else {
        _notice('服务返回 HTTP $statusCode；请检查地址和服务商文档');
      }
    } on http.ClientException {
      _notice('无法连接服务；请检查网络、地址和 HTTPS 证书');
    } catch (_) {
      _notice('连接失败或安全存储暂不可用，请检查地址、网络或重新输入 API Key');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _loadModels() async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    final uri = Uri.tryParse(_endpoint.text.trim());
    if (uri == null ||
        !uri.hasAuthority ||
        !{'http', 'https'}.contains(uri.scheme)) {
      _notice('请先填写完整的 HTTP 或 HTTPS 服务地址');
      return;
    }
    setState(() => _loadingModels = true);
    final catalog = widget.modelLoader == null ? ModelCatalogService() : null;
    try {
      final key = await _editorKey();
      if (_protocol != 'ollama' && key.isEmpty) {
        _notice('请先填写 API Key');
        return;
      }
      final fetched = await (widget.modelLoader ?? catalog!.listModels)(
        protocol: _protocol,
        baseUri: uri,
        apiKey: key,
      );
      if (!mounted) return;
      final byId = <String, AvailableModel>{};
      for (final model in fetched) {
        final id = model.id.trim();
        if (id.isNotEmpty) {
          byId.putIfAbsent(
            id,
            () => AvailableModel(id: id, displayName: model.displayName),
          );
        }
      }
      if (byId.isEmpty) {
        _notice('服务已响应，但未找到可用模型');
        return;
      }
      setState(() => _selectingModels = true);
      final selected = await showModalBottomSheet<Set<String>>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        builder: (context) => Theme(
          data: settingsTheme(Theme.of(context)),
          child: _ModelSelectionSheet(
            models: byId.values.toList(),
            initialSelection: _modelsInDraft.toSet(),
          ),
        ),
      );
      if (selected != null && selected.isNotEmpty && mounted) {
        setState(() {
          _selectedModels = {..._modelsInDraft, ...selected}.toList();
          if (_model.text.trim().isEmpty) _model.text = selected.first;
        });
      }
    } on ModelCatalogException catch (error) {
      _notice(error.message);
    } catch (_) {
      _notice('读取模型列表失败，请检查服务和安全存储状态');
    } finally {
      catalog?.close();
      if (mounted) {
        setState(() {
          _loadingModels = false;
          _selectingModels = false;
        });
      }
    }
  }

  void _notice(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  @override
  void dispose() {
    _provider.dispose();
    _endpoint.dispose();
    _model.dispose();
    _apiKey.dispose();
    super.dispose();
  }

  Widget _buildChannelCatalog(BuildContext context) {
    final active = _profiles.where((p) => p.id == _activeProfileId).firstOrNull;
    final colors = Theme.of(context).colorScheme;
    final modelCount = _profiles.fold<int>(
      0,
      (total, profile) => total + profile.availableModels.length,
    );
    final currentModel = active?.model.trim() ?? '';
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
      children: [
        Text(
          '${_profiles.length} 个渠道 · $modelCount 个可用',
          style: Theme.of(context).textTheme.labelLarge
              ?.copyWith(color: colors.onSurfaceVariant),
        ),
        const SizedBox(height: 10),
        Text(
          '新对话默认（${_newSessionMode == 'fixed' ? '固定默认' : '上次选择'}）',
          style: Theme.of(context).textTheme.titleMedium
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: colors.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<String>(
                expandedInsets: EdgeInsets.zero,
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: 'last',
                    label: Text(
                      '沿用上次',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  ButtonSegment(
                    value: 'fixed',
                    label: Text(
                      '固定默认',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
                selected: {_newSessionMode},
                onSelectionChanged: _profiles.isEmpty
                    ? null
                    : (selection) => _setNewSessionMode(selection.single),
              ),
              Material(
                color: Colors.transparent,
                child: InkWell(
                  key: const ValueKey('default-model-row'),
                  borderRadius: BorderRadius.circular(16),
                  onTap: active == null || _busy ? null : _pickDefaultModel,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 18,
                          backgroundColor: colors.primary.withValues(
                            alpha: .12,
                          ),
                          foregroundColor: colors.primary,
                          child: const Icon(
                            Icons.auto_awesome_rounded,
                            size: 18,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '当前使用',
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(color: colors.onSurfaceVariant),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                currentModel.isEmpty ? '尚未选择模型' : currentModel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Icon(
                          Icons.chevron_right_rounded,
                          color: colors.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '保存在当前主机。仅影响新对话的模型与思考深度。',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        ModelGroups(
          title: '自定义',
          initiallyCollapsed: true,
          profiles: _profiles,
          activeId: _activeProfileId,
          busy: _busy,
          onSelect: _activate,
          onEdit: _selectProfile,
          onGroup: _moveModel,
        ),
        if (_profiles.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            '每个渠道独立保存协议、服务地址与 API Key；配置只保存在这台设备。',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: colors.onSurfaceVariant),
          ),
        ],
        const SizedBox(height: 12),
        OutlinedButton.icon(
          key: const ValueKey('add-channel'),
          onPressed: _busy ? null : _openNewProfile,
          icon: const Icon(Icons.add_rounded),
          label: const Text('添加渠道'),
        ),
        TextButton.icon(
          key: const ValueKey('magpie-channel'),
          onPressed: _busy ? null : _openMagpieSetup,
          icon: const Icon(Icons.route_outlined),
          label: const Text('接入已有 Magpie 网关'),
        ),
        Card(
          child: ListTile(
            key: const ValueKey('agent-channels'),
            leading: const Icon(Icons.account_tree_outlined),
            title: const Text('模型渠道'),
            subtitle: const Text('Codex、Gemini CLI 与子代理 · 共用已保存的 Key'),
            onTap: _busy ? null : _agentChannels,
            trailing: const Icon(Icons.chevron_right_rounded),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: settingsTheme(Theme.of(context)),
    child: Builder(
      builder: (context) => PopScope(
        canPop: !_showEditor,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop && _showEditor) _backToChannels();
        },
        child: Scaffold(
          appBar: AppBar(
            title: Text(
              !_showEditor
                  ? '模型'
                  : _profiles.any((p) => p.id == _editingProfileId)
                  ? '配置模型渠道'
                  : '添加渠道',
            ),
            leading: _showEditor
                ? IconButton(
                    tooltip: '返回渠道列表',
                    onPressed: _busy ? null : _backToChannels,
                    icon: const Icon(Icons.arrow_back_rounded),
                  )
                : null,
            actions: [
              if (!_showEditor)
                IconButton(
                  tooltip: '模型渠道',
                  onPressed: _busy ? null : _agentChannels,
                  icon: const Icon(Icons.account_tree_outlined),
                ),
              if (_showEditor &&
                  _profiles.any((p) => p.id == _editingProfileId))
                IconButton(
                  tooltip: '删除当前渠道',
                  onPressed: _busy ? null : _deleteProfile,
                  icon: const Icon(Icons.delete_outline_rounded),
                ),
            ],
            backgroundColor: Colors.transparent,
          ),
          body: SafeArea(
            top: false,
            child: _initializing
                ? const Center(child: CircularProgressIndicator())
                : _showEditor
                ? AbsorbPointer(absorbing: _busy, child: _buildEditor(context))
                : _buildChannelCatalog(context),
          ),
          bottomNavigationBar: _showEditor
              ? SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                    child: FilledButton.icon(
                      onPressed: _busy ? null : _save,
                      icon: _saving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.save_outlined),
                      label: Text(
                        _saving
                            ? '正在保存…'
                            : _bridgeEditor
                            ? '验证本机桥并保存'
                            : '保存配置',
                      ),
                    ),
                  ),
                )
              : null,
        ),
      ),
    ),
  );

  Widget _buildEditor(BuildContext context) {
    if (_bridgeEditor) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SettingsGroup(
            title: '本机 CLI · ${_model.text}',
            icon: Icons.terminal,
            children: [
              const Text('1. 在同一台设备的终端中安装并登录 Codex 或 Gemini CLI。龙骨不会读取你的登录文件。'),
              const SizedBox(height: 12),
              const Text(
                '2. 在项目根目录设置独立的 DRAGONBONE_BRIDGE_TOKEN，再启动本机桥。保持终端打开，每次对话都需在终端确认。',
              ),
              const SizedBox(height: 8),
              const SelectableText('node tools/agent_bridge.mjs'),
              const SizedBox(height: 12),
              const Text(
                '3. 仅向 ${AgentSlot.bridgeUrl}/models 发送配对码核对安装。两个 CLI 共用此码，修改后两个渠道都受影响。不要填写账号令牌或 API Key。',
              ),
              const SizedBox(height: 14),
              TextField(
                key: const ValueKey('bridge-token'),
                controller: _apiKey,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: '本机桥配对码',
                  hintText: _hasSavedKey ? '留空复用已保存的配对码' : '至少 32 位随机字符',
                ),
              ),
              const SizedBox(height: 10),
              const Text('仅支持文字。核对目录不代表登录成功；主聊天可从模型列表直接选择，子代理从顶栏进入。'),
            ],
          ),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
      children: [
        SettingsGroup(
          title: '渠道信息',
          icon: Icons.hub_outlined,
          children: [
            TextField(
              key: const ValueKey('channel-label'),
              controller: _provider,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: '渠道名称',
                hintText: '例如：工作用 DeepSeek',
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: ValueKey(_editingProfileId),
              initialValue: _protocol,
              isExpanded: true,
              decoration: const InputDecoration(labelText: '模型协议'),
              items: const [
                DropdownMenuItem(
                  value: 'openai',
                  child: Text(
                    'OpenAI 兼容（DeepSeek、Qwen 等）',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                DropdownMenuItem(
                  value: 'anthropic',
                  child: Text(
                    'Anthropic Messages',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                DropdownMenuItem(
                  value: 'responses',
                  child: Text('OpenAI Responses API'),
                ),
                DropdownMenuItem(value: 'gemini', child: Text('Google Gemini')),
                DropdownMenuItem(value: 'ollama', child: Text('Ollama 本地服务')),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _protocol = value);
              },
            ),
          ],
        ),
        const SizedBox(height: 12),
        SettingsGroup(
          title: '服务连接',
          icon: Icons.link_rounded,
          children: [
            TextField(
              key: const ValueKey('channel-endpoint'),
              controller: _endpoint,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: 'API Base URL',
                hintText: switch (_protocol) {
                  'anthropic' => 'https://api.anthropic.com',
                  'responses' => 'https://api.openai.com/v1',
                  'gemini' =>
                    'https://generativelanguage.googleapis.com/v1beta',
                  'ollama' => 'http://127.0.0.1:11434',
                  _ => 'https://api.openai.com/v1',
                },
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('channel-api-key'),
              controller: _apiKey,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: _protocol == 'ollama' ? 'API Key（可选）' : 'API Key',
                hintText: _hasSavedKey
                    ? '已安全保存；留空则保持不变'
                    : _protocol == 'ollama'
                    ? '本地服务留空；Ollama Cloud 填写 Key'
                    : '粘贴服务商提供的 Key',
                prefixIcon: const Icon(Icons.key_rounded),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'API Key 单独保存在 Android 安全存储；Ollama 本地服务可留空。',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            if (_storageWarning != null) ...[
              const SizedBox(height: 10),
              Text(
                _storageWarning!,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _busy ? null : _checkConnection,
              icon: _checking
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.wifi_tethering_rounded),
              label: Text(_checking ? '正在检查连接…' : '测试连接'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SettingsGroup(
          title: '模型列表',
          icon: Icons.view_list_rounded,
          children: [
            TextField(
              key: const ValueKey('channel-current-model'),
              controller: _model,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: '当前模型名称',
                hintText: '例如 gpt-4o-mini',
                helperText: '发送对话时使用此渠道的当前模型',
              ),
            ),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _model,
              builder: (context, value, child) => _modelsInDraft.isEmpty
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: _buildDraftModels(context),
                    ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _busy ? null : _loadModels,
              icon: _loadingModels && !_selectingModels
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.cloud_download_outlined),
              label: Text(_loadingModels ? '正在读取模型…' : '读取服务端模型列表'),
            ),
          ],
        ),
        Text(
          '支持 OpenAI 兼容、Responses、Anthropic、Google Gemini 和 Ollama 协议。连接列表只验证服务端模型目录可达，不代表已验证对话推理。',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            height: 1.4,
          ),
        ),
      ],
    );
  }

  Widget _buildDraftModels(BuildContext context) {
    final models = _modelsInDraft;
    final visible = _expandModels ? models : models.take(6);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '已添加 ${models.length} 个模型',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            Text(
              '当前模型：${_model.text.trim().isEmpty ? '尚未选择' : _model.text.trim()}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            LayoutBuilder(
              builder: (context, constraints) => Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final model in visible)
                    InputChip(
                      key: ValueKey('added-model-$model'),
                      label: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: (constraints.maxWidth - 100).clamp(
                            40,
                            double.infinity,
                          ),
                        ),
                        child: Text(
                          model,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      selected: _model.text.trim() == model,
                      onSelected: (_) => setState(() => _model.text = model),
                      onDeleted: () => setState(() {
                        _selectedModels = models
                            .where((item) => item != model)
                            .toList();
                        if (_model.text.trim() == model) {
                          _model.text = _selectedModels.firstOrNull ?? '';
                        }
                      }),
                      deleteButtonTooltipMessage: '移除 $model',
                    ),
                ],
              ),
            ),
            if (models.length > 6)
              TextButton.icon(
                onPressed: () => setState(() => _expandModels = !_expandModels),
                icon: Icon(
                  _expandModels ? Icons.expand_less : Icons.expand_more,
                ),
                label: Text(
                  _expandModels ? '收起模型' : '展开全部 ${models.length} 个模型',
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ModelSelectionSheet extends StatefulWidget {
  const _ModelSelectionSheet({
    required this.models,
    required this.initialSelection,
  });

  final List<AvailableModel> models;
  final Set<String> initialSelection;

  @override
  State<_ModelSelectionSheet> createState() => _ModelSelectionSheetState();
}

class _ModelSelectionSheetState extends State<_ModelSelectionSheet> {
  late final Set<String> _selected = widget.models
      .map((model) => model.id)
      .where(widget.initialSelection.contains)
      .toSet();

  @override
  Widget build(BuildContext context) {
    final allSelected = _selected.length == widget.models.length;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .78,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '选择模型',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: '取消选择模型',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '本次读取 ${widget.models.length} 个 · 已选 ${_selected.length} 个',
                  ),
                  TextButton(
                    onPressed: () => setState(() {
                      if (allSelected) {
                        _selected.clear();
                      } else {
                        _selected.addAll(
                          widget.models.map((model) => model.id),
                        );
                      }
                    }),
                    child: Text(allSelected ? '取消全选' : '全选'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            const Divider(height: 1),
            Expanded(
              child: ListView.builder(
                itemCount: widget.models.length,
                itemBuilder: (context, index) {
                  final model = widget.models[index];
                  return CheckboxListTile(
                    key: ValueKey('catalog-model-${model.id}'),
                    value: _selected.contains(model.id),
                    controlAffinity: ListTileControlAffinity.leading,
                    checkboxShape: const CircleBorder(),
                    title: Text(model.displayName ?? model.id),
                    subtitle: model.displayName == null ? null : Text(model.id),
                    onChanged: (checked) => setState(() {
                      if (checked == true) {
                        _selected.add(model.id);
                      } else {
                        _selected.remove(model.id);
                      }
                    }),
                  );
                },
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton.icon(
                onPressed: _selected.isEmpty
                    ? null
                    : () => Navigator.pop(context, Set<String>.of(_selected)),
                icon: const Icon(Icons.add_rounded),
                label: Text('添加 ${_selected.length} 个模型'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

typedef ModelConnectionProbe = Future<int> Function(
  Uri uri,
  String apiKey, {
  required String protocol,
});

Future<int> _defaultModelConnectionProbe(
  Uri uri,
  String apiKey, {
  required String protocol,
}) async {
  final headers = <String, String>{'Accept': 'application/json'};
  if (protocol == 'anthropic') {
    headers['x-api-key'] = apiKey;
    headers['anthropic-version'] = '2023-06-01';
  } else if (protocol == 'gemini') {
    headers['x-goog-api-key'] = apiKey;
  } else if (protocol != 'ollama' || apiKey.isNotEmpty) {
    headers['Authorization'] = 'Bearer $apiKey';
  }
  final client = http.Client();
  try {
    final request = http.Request('GET', uri)
      ..followRedirects = false
      ..headers.addAll(headers);
    final response = await client
        .send(request)
        .timeout(const Duration(seconds: 15));
    return response.statusCode;
  } finally {
    client.close();
  }
}
