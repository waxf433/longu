part of '../main.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    this.client = const DefaultChatClient(),
    this.keyStore = const SecureApiKeyStore(),
    this.historyStore = const ChatHistoryStore(),
    this.sessionStore,
    this.pickImages,
    this.voiceController,
    this.floating = false,
    this.homePanel,
    this.closeHomePanel,
    this.welcome,
    this.onModelChanged,
    this.callAvatar,
    this.linuxTasks,
  });

  final ChatClient client;
  final ApiKeyStore keyStore;
  final ChatHistoryStore historyStore;
  final ChatSessionStore? sessionStore;
  final Future<List<XFile>> Function()? pickImages;
  final VoiceController? voiceController;
  final bool floating;
  final ValueChanged<bool>? homePanel;
  final VoidCallback? closeHomePanel;
  final Widget? welcome;
  final Widget? callAvatar;
  final ValueChanged<ModelProfile?>? onModelChanged;
  final LinuxTaskController? linuxTasks;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _LinuxToolExecution {
  const _LinuxToolExecution({
    required this.task,
    required this.recipient,
    required this.resultBlock,
  });

  final LinuxTask task;
  final String recipient;
  final String resultBlock;
}

class _ChatScreenState extends State<ChatScreen>
    with WidgetsBindingObserver, RouteAware {
  final _input = TextEditingController();
  final _focus = FocusNode();
  bool _inCall = false;
  final _scroll = ScrollController();
  final _messages = <_ChatMessage>[];
  final Map<String, _SessionDraft> _sessionDrafts = {};
  final _picker = ImagePicker();
  final _pendingImages = <ChatImage>[];
  bool _sending = false;
  bool _historyReady = false;
  bool _followLatest = true;
  bool _disposed = false;
  int _requestEpoch = 0;
  int _historyEpoch = 0;
  ChatCancellation? _cancellation;
  _ChatMessage? _outgoing;
  _ChatMessage? _partial;
  final _pendingStreamText = StringBuffer();
  int? _streamFrame;
  String? _historyStatus;
  late final VoiceController _voice;
  late final SpeechPlayback _speech;
  PageRoute<void>? _route;
  bool _recognizing = false;
  bool _voiceUsed = false;
  int _recognitionEpoch = 0;
  String? _lastSpeechError;
  ModelProfile? _currentModel;
  ChatSessionSnapshot? _sessionSnapshot;
  String? _sessionId;
  ChatPreferences _options = defaultChatPreferences;
  CallTrace? _trace;
  CallTrace? _latestIslandTrace;
  _FailedAttempt? _failedAttempt;
  late AgentTeamController _team = AgentTeamController(run: _runBranch);

  Stream<String> _runBranch(
    String id,
    List<Map<String, Object>> messages,
    ChatCancellation cancellation,
  ) async* {
    final targets = await AgentTarget.load(_currentModel);
    final target = targets.where((t) => t.identity == id).firstOrNull;
    if (target == null) throw const ChatRequestException('原渠道已变更');
    if (cancellation.isCancelled || !mounted) {
      throw const ChatRequestCancelled();
    }
    final key = await widget.keyStore.read(profileId: target.profile.id) ?? '';
    if (cancellation.isCancelled || !mounted) {
      throw const ChatRequestCancelled();
    }
    yield* target.run(widget.client, key, messages, cancellation);
  }

  Future<AgentTeamController> _restoreTeam(String id) async {
    final controller = AgentTeamController(run: _runBranch);
    try {
      final data = await widget.sessionStore!.loadTeam(id);
      if (data != null) controller.restore(data);
    } catch (_) {
      if (mounted) _notice('无法恢复子代理记录，主会话不受影响');
    }
    controller.addListener(() => _persistTeam(id, controller));
    return controller;
  }

  void _persistTeam(String id, AgentTeamController team) {
    final data = team.count == 0 ? null : team.snapshot();
    unawaited(
      widget.sessionStore!.saveTeam(id, data).catchError((Object _) {
        if (mounted && !_disposed && _sessionId == id) {
          _notice('未能保存子代理记录，可能已超过 512 KiB。请移除不需要的分支。');
        }
      }),
    );
  }

  void _replaceTeam(AgentTeamController next) {
    if (_team.runningCount > 0) _team.stopAll();
    _team.dispose();
    _team = next;
  }

  Future<void> _openTeam() async {
    if (!_historyReady ||
        _switching ||
        _changingSession ||
        _recognizing ||
        _sending) {
      return;
    }
    final team = _team;
    _focus.unfocus();
    try {
      final targets = await AgentTarget.load(_currentModel);
      if (!mounted || _team != team || _sending) return;
      if (targets.isEmpty && team.count == 0) {
        await _manageModels();
        return;
      }
      final result = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => AgentTeamPage(
            controller: team,
            agents: {
              for (final target in targets) target.identity: target.label,
            },
          ),
        ),
      );
      if (mounted && _team == team && result != null && !_sending) {
        _appendDraft(result);
      }
    } catch (_) {
      if (mounted) _notice('请检查已保存的子代理渠道');
    }
  }

  Widget _teamButton() => ListenableBuilder(
    listenable: _team,
    builder: (context, _) => IconButton(
      key: const ValueKey('chat-agents'),
      tooltip: '子代理',
      onPressed: _sending || _recognizing || _switching || !_historyReady
          ? null
          : _openTeam,
      icon: Badge(
        isLabelVisible: _team.count > 0,
        backgroundColor: _team.runningCount > 0
            ? Theme.of(context).colorScheme.primary
            : Theme.of(context).colorScheme.secondary,
        label: Text(
          '${_team.runningCount > 0 ? _team.runningCount : _team.count}',
        ),
        child: const Icon(Icons.groups_outlined),
      ),
    ),
  );

  Future<bool> _approveDelegation(AgentTarget target, String task) async =>
      await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('主模型请求派出子代理'),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('接收方：${target.label}'),
                const SizedBox(height: 12),
                SelectableText(task),
                const SizedBox(height: 12),
                const Text('只发送上面的任务和固定指令，可能另行计费。分支文字保存在本机，结果不自动发回。'),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('拒绝委派'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('确认派出'),
            ),
          ],
        ),
      ) ??
      false;

  void _setChatModel(ModelProfile? profile) {
    if (_currentModel?.id != profile?.id ||
        _currentModel?.model != profile?.model ||
        _currentModel?.protocol != profile?.protocol) {
      _options = (
        thinking: ThinkingMode.automatic,
        history: _options.history,
        persona: _options.persona,
      );
    }
    _currentModel = profile;
    widget.onModelChanged?.call(profile);
  }

  Future<void> _callOptions() async {
    if (_sending || _switching || _recognizing) return;
    FocusScope.of(context).unfocus();
    var choose = false;
    final result = await showModalBottomSheet<ChatPreferences>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheet) => CallOptionsSheet(
        profile: _currentModel,
        initial: _options,
        onPick: () {
          choose = true;
          Navigator.pop(sheet);
        },
      ),
    );
    if (!mounted) return;
    if (choose) {
      await _chooseModel();
    } else if (result != null) {
      setState(() => _options = result);
    }
  }

  bool _switching = false;
  bool _changingSession = false;
  bool _expanded = false;
  double _vertical = .45;
  bool get _usesSessions => widget.sessionStore != null;

  @override
  void initState() {
    super.initState();
    _voice = widget.voiceController ?? MethodChannelVoiceController();
    _speech = SpeechPlayback(_voice)..addListener(_speechChanged);
    WidgetsBinding.instance.addObserver(this);
    _loadHistory();
    _refreshModel();
  }

  Future<void> _refreshModel() async {
    final epoch = _historyEpoch;
    final sessionId = _sessionId;
    bool isCurrent() =>
        mounted && epoch == _historyEpoch && sessionId == _sessionId;
    try {
      if (_usesSessions && _sessionSnapshot?.current != null) {
        final current = _sessionSnapshot!.current!;
        if (current.profileId != null) {
          final profiles = await ModelProfileStore.open().then(
            (store) => store.loadProfiles(),
          );
          final profile = profiles
              .where((item) => item.id == current.profileId)
              .firstOrNull;
          if (isCurrent()) {
            setState(
              () => _setChatModel(
                profile == null
                    ? null
                    : current.model == null
                    ? profile
                    : profile.copyWith(model: current.model),
              ),
            );
          }
          return;
        }
      }
      final current = await ModelProfileStore().loadActiveProfile();
      if (isCurrent()) setState(() => _setChatModel(current));
    } catch (_) {
      if (isCurrent()) _notice('读取模型配置失败，请重新打开模型设置');
    }
  }

  Future<void> _manageModels() async {
    if (_sending || _recognizing) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ModelSettingsScreen(keyStore: widget.keyStore),
      ),
    );
    if (mounted) await _refreshModel();
  }

  Future<void> _chooseModel() async {
    if (_sending || _recognizing || _switching || _changingSession) return;
    FocusScope.of(context).unfocus();
    setState(() => _switching = true);
    try {
      final store = await ModelProfileStore.open();
      final profiles = await store.loadProfiles();
      var active = await store.loadActiveId();
      final session = _usesSessions
          ? _sessionSnapshot?.sessions
                .where((item) => item.id == _sessionId)
                .firstOrNull
          : null;
      if (session?.profileId != null) active = session!.profileId;
      final pickerProfiles =
          session?.profileId == null || session?.model == null
          ? profiles
          : profiles
                .map(
                  (item) => item.id == session!.profileId
                      ? item.copyWith(model: session.model)
                      : item,
                )
                .toList();
      if (!mounted) return;
      if (profiles.isEmpty) {
        await _manageModels();
        return;
      }
      final choice = await pickModel(context, pickerProfiles, active);
      if (!mounted || choice == null) return;
      if (choice.$1.isEmpty) {
        await _manageModels();
      } else {
        final profile = profiles
            .where((item) => item.id == choice.$1)
            .firstOrNull;
        if (profile == null) throw StateError('Model profile no longer exists');
        final selected = profile.copyWith(model: choice.$2);
        if (_usesSessions && _sessionId != null) {
          await _updateSessionBinding(selected);
        } else {
          final activated = await store.activateModel(choice.$1, choice.$2);
          if (mounted) setState(() => _setChatModel(activated));
        }
      }
    } catch (_) {
      if (mounted) _notice('切换模型失败，请检查已保存的模型');
    } finally {
      if (mounted) setState(() => _switching = false);
    }
  }

  Future<void> _updateSessionBinding(ModelProfile profile) async {
    final id = _sessionId;
    final store = widget.sessionStore;
    if (id == null || store == null) return;
    final current = _sessionSnapshot?.sessions
        .where((session) => session.id == id)
        .firstOrNull;
    if (current == null) return;
    final updated = current.copyWith(
      profileId: profile.id,
      model: profile.model,
    );
    await store.saveSession(updated);
    if (!mounted) return;
    final sessions = [...?_sessionSnapshot?.sessions];
    final index = sessions.indexWhere((session) => session.id == id);
    if (index >= 0) sessions[index] = updated;
    setState(() {
      _sessionSnapshot = ChatSessionSnapshot(
        sessions: sessions,
        currentId: id,
        recovered: _sessionSnapshot?.recovered ?? false,
      );
      _setChatModel(profile);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final modalRoute = ModalRoute.of(context);
    final route = modalRoute is PageRoute<void> ? modalRoute : null;
    if (_route != route) {
      if (_route != null) _voiceRouteObserver.unsubscribe(this);
      _route = route;
      if (route != null) _voiceRouteObserver.subscribe(this, route);
    }
  }

  @override
  void didPushNext() {
    // The observer only includes PageRoutes, so local dialogs keep playing.
    unawaited(_speech.stop());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      unawaited(_speech.stop());
      if (_team.runningCount > 0 && _sessionId != null) {
        _persistTeam(_sessionId!, _team);
      }
    }
    // Opening Android's visible recognition Activity pauses Flutter too;
    // recognition remains pending until its result or explicit cancellation.
  }

  void _speechChanged() {
    if (!mounted || _disposed) return;
    if (_inCall) return;
    setState(() {});
    if (_speech.error != null && _speech.error != _lastSpeechError) {
      _lastSpeechError = _speech.error;
      _notice(_speech.error!);
    }
    if (_speech.error == null) _lastSpeechError = null;
  }

  Future<void> _recognize() async {
    if (_sending || _recognizing || !_historyReady) return;
    final epoch = ++_recognitionEpoch;
    setState(() => _recognizing = true);
    unawaited(_speech.stop());
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('使用系统语音输入？'),
        content: const Text('将打开系统语音识别界面，系统服务可能联网；结果只填入草稿，点发送才发给已配置模型。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('打开系统识别'),
          ),
        ],
      ),
    );
    if (!mounted || _disposed || epoch != _recognitionEpoch) return;
    if (confirmed != true) {
      setState(() => _recognizing = false);
      return;
    }
    _voiceUsed = true;
    try {
      final capabilities = await _voice.capabilities().timeout(
        const Duration(seconds: 10),
      );
      if (!mounted || _disposed || epoch != _recognitionEpoch) return;
      if (!capabilities.recognitionAvailable) {
        throw const VoiceFailure('当前设备或平台没有可用的系统语音识别服务，请使用文字输入');
      }
      final result = await _voice.recognize().timeout(
        const Duration(minutes: 2),
      );
      if (!mounted || _disposed || epoch != _recognitionEpoch) return;
      final text = result?.trim() ?? '';
      if (text.isNotEmpty) {
        final current = _input.text;
        _input.text = current.isEmpty ? text : '$current\n$text';
        _input.selection = TextSelection.collapsed(offset: _input.text.length);
      }
    } catch (error) {
      if (mounted && !_disposed && epoch == _recognitionEpoch) {
        _notice(error is VoiceFailure ? error.message : '语音识别未能完成，请重试或使用文字输入');
        unawaited(_cancelNativeRecognition());
      }
    } finally {
      if (mounted && !_disposed && epoch == _recognitionEpoch) {
        setState(() => _recognizing = false);
      }
    }
  }

  Future<void> _cancelNativeRecognition() async {
    try {
      await _voice.cancelRecognition().timeout(const Duration(seconds: 2));
    } catch (_) {}
  }

  void _cancelRecognition() {
    ++_recognitionEpoch;
    setState(() => _recognizing = false);
    if (_voiceUsed) unawaited(_cancelNativeRecognition());
  }

  Future<void> _loadHistory() async {
    final epoch = _historyEpoch;
    try {
      if (_usesSessions) {
        final snapshot = await widget.sessionStore!.load();
        if (!mounted || epoch != _historyEpoch) return;
        var current = snapshot.current;
        if (current == null) {
          final active = await ModelProfileStore().loadActiveProfile();
          current = await widget.sessionStore!.create(
            profileId: active?.id,
            model: active?.model,
          );
          final refreshed = await widget.sessionStore!.load();
          current = refreshed.current ?? current;
          _sessionSnapshot = refreshed;
        } else {
          _sessionSnapshot = snapshot;
          if (current.profileId == null) {
            final active = await ModelProfileStore().loadActiveProfile();
            if (active != null) {
              current = current.copyWith(
                profileId: active.id,
                model: active.model,
              );
              await widget.sessionStore!.saveSession(current);
              _sessionSnapshot = await widget.sessionStore!.load();
            }
          }
        }
        final profile = await _profileForSession(current);
        if (!mounted || epoch != _historyEpoch) return;
        final team = await _restoreTeam(current.id);
        if (!mounted || epoch != _historyEpoch) {
          team.dispose();
          return;
        }
        setState(() {
          _replaceTeam(team);
          _sessionId = current!.id;
          _messages
            ..clear()
            ..addAll(current.messages.map(_fromHistoryMessage));
          _setChatModel(profile);
          _historyReady = true;
          if (snapshot.recovered) {
            _historyStatus = '本机会话记录损坏，已恢复为空会话';
          }
        });
        _scrollToLatest();
        return;
      }
      final snapshot = await widget.historyStore.load();
      if (!mounted || epoch != _historyEpoch) return;
      setState(() {
        _messages.addAll(
          snapshot.messages.map(
            (message) => _ChatMessage(
              message.text,
              message.isUser,
              imageCount: message.imageCount,
              interrupted: message.interrupted,
            ),
          ),
        );
        _historyReady = true;
        if (snapshot.recovered) {
          _historyStatus = '本机会话记录损坏，已恢复为空会话';
        }
      });
      _scrollToLatest();
    } catch (_) {
      if (!mounted || epoch != _historyEpoch) return;
      setState(() {
        _historyReady = true;
        _historyStatus = '无法读取本机会话记录；仍可聊天，但记录可能无法保存';
      });
    }
  }

  _ChatMessage _fromHistoryMessage(ChatHistoryMessage message) => _ChatMessage(
    message.text,
    message.isUser,
    imageCount: message.imageCount,
    interrupted: message.interrupted,
  );

  Future<ModelProfile?> _profileForSession(ChatSession session) async {
    final store = await ModelProfileStore.open();
    final profiles = await store.loadProfiles();
    if (session.profileId == null) return store.loadActiveProfile();
    final profile = profiles
        .where((item) => item.id == session.profileId)
        .firstOrNull;
    if (profile == null) return null;
    if (session.model == null || session.model!.isEmpty) return profile;
    if (!profile.availableModels.contains(session.model)) return null;
    return profile.copyWith(model: session.model);
  }

  List<ChatHistoryMessage> _historySnapshot() => [
    for (final message in _messages)
      ChatHistoryMessage(
        text: message.text,
        isUser: message.isUser,
        interrupted: message.interrupted,
        imageCount: message.imageCount,
      ),
  ];

  String _sessionTitle(List<ChatHistoryMessage> messages) {
    final first = messages
        .where((message) => message.isUser && message.text.trim().isNotEmpty)
        .firstOrNull
        ?.text
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (first == null || first.isEmpty) return '新对话';
    return first.length > 24 ? '${first.substring(0, 24)}…' : first;
  }

  Future<bool> _saveHistory() async {
    if (!_historyReady) return true;
    final epoch = _historyEpoch;
    final snapshot = _historySnapshot();
    // Enqueue immediately in the store's cross-instance queue. Deferring this
    // call can let a reopened screen load before dispose's final partial save.
    try {
      if (_usesSessions && _sessionId != null) {
        final current = _sessionSnapshot?.sessions
            .where((session) => session.id == _sessionId)
            .firstOrNull;
        if (current != null) {
          final updated = current.copyWith(
            messages: snapshot,
            title: current.title == '新对话'
                ? _sessionTitle(snapshot)
                : current.title,
          );
          await widget.sessionStore!.saveSession(updated);
          if (mounted && epoch == _historyEpoch) {
            final sessions = [...?_sessionSnapshot?.sessions];
            final index = sessions.indexWhere((item) => item.id == updated.id);
            if (index >= 0) sessions[index] = updated;
            _sessionSnapshot = ChatSessionSnapshot(
              sessions: sessions,
              currentId: updated.id,
              recovered: _sessionSnapshot?.recovered ?? false,
            );
          }
        }
      } else {
        await widget.historyStore.save(snapshot);
      }
      return true;
    } catch (_) {
      if (mounted && !_disposed && epoch == _historyEpoch) {
        setState(() => _historyStatus = '本机会话保存失败，请检查设备存储空间');
      }
      return false;
    }
  }

  bool _isCurrent(int epoch) => mounted && !_disposed && epoch == _requestEpoch;

  @override
  void dispose() {
    _disposed = true;
    if (_team.runningCount > 0) _team.stopAll();
    _team.dispose();
    ++_recognitionEpoch;
    WidgetsBinding.instance.removeObserver(this);
    _voiceRouteObserver.unsubscribe(this);
    _speech.removeListener(_speechChanged);
    _speech.dispose();
    if (_voiceUsed) unawaited(_cancelNativeRecognition());
    _requestEpoch++;
    _cancellation?.cancel();
    final hadActiveTurn = _outgoing != null || _partial != null;
    _settleInterruptedTurn(restoreDraft: false);
    if (hadActiveTurn) unawaited(_saveHistory());
    _input.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _scrollToLatest({bool force = false}) {
    if (!force && !_followLatest) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || (!force && !_followLatest)) return;
      final target = _scroll.position.maxScrollExtent;
      if ((_scroll.position.pixels - target).abs() > 0.5) {
        _scroll.jumpTo(target);
      }
    });
  }

  /// Coalesce token deltas to one UI update per frame so fast model streams do
  /// not rebuild the whole chat for every chunk.
  void _scheduleStreamFlush(int epoch, CallTrace trace) {
    _streamFrame ??= SchedulerBinding.instance.scheduleFrameCallback((_) {
      _streamFrame = null;
      _flushStreamText(epoch, trace);
    });
  }

  void _cancelStreamFrame() {
    final id = _streamFrame;
    if (id != null) SchedulerBinding.instance.cancelFrameCallbackWithId(id);
    _streamFrame = null;
  }

  void _mergePendingStreamText({CallTrace? trace}) {
    if (_pendingStreamText.isEmpty) return;
    final delta = _pendingStreamText.toString();
    _pendingStreamText.clear();
    final previous = _partial;
    final next = _ChatMessage(
      '${previous?.text ?? ''}$delta',
      false,
      trace: trace ?? previous?.trace,
    );
    if (previous != null && identical(_messages.lastOrNull, previous)) {
      _messages.removeLast();
    }
    _partial = next;
    _messages.add(next);
  }

  void _flushStreamText(int epoch, CallTrace trace) {
    if (!_isCurrent(epoch)) return;
    _cancelStreamFrame();
    if (_pendingStreamText.isEmpty) return;
    setState(() => _mergePendingStreamText(trace: trace));
    _scrollToLatest();
  }

  Future<void> _openVoiceCall() async {
    if (_inCall || _sending || _recognizing || _switching || !_historyReady) {
      return;
    }
    _focus.unfocus();
    final profile = _currentModel;
    if (profile == null || profile.model.isEmpty) {
      _modelError('请先选择对话模型');
      return;
    }
    _inCall = true;
    try {
      await _speech.stop();
      if (!mounted) return;
      await Navigator.push<void>(
        context,
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => VoiceCall(
            voice: _voice,
            speech: _speech,
            avatar:
                widget.callAvatar ??
                const Icon(Icons.pets_rounded, size: 90, color: Colors.white),
            destination:
                '${profile.label} · ${profile.model} · ${Uri.tryParse(profile.endpoint)?.host ?? ''}',
            cancel: _stop,
            send: (words) async {
              String? reply;
              await _send(
                voiceText: words,
                expected: profile,
                onReply: (text) => reply = text,
              );
              return reply;
            },
          ),
        ),
      );
    } finally {
      _inCall = false;
      if (mounted) _scrollToLatest();
    }
  }

  Future<void> _send({
    String? voiceText,
    ModelProfile? expected,
    ValueChanged<String>? onReply,
  }) async {
    final text = voiceText ?? _input.text.trim();
    if (!_historyReady ||
        _changingSession ||
        _switching ||
        _sending ||
        _recognizing ||
        (text.isEmpty && _pendingImages.isEmpty)) {
      return;
    }
    // Lock the composer before any configuration reads can yield.
    final epoch = ++_requestEpoch;
    unawaited(_speech.stop());
    final cancellation = ChatCancellation();
    _cancellation = cancellation;
    setState(() => _sending = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!_isCurrent(epoch)) return;
      final profileStore = await ModelProfileStore.open();
      ModelProfile? profile;
      if (_usesSessions && _sessionId != null) {
        final session = _sessionSnapshot?.sessions
            .where((item) => item.id == _sessionId)
            .firstOrNull;
        profile = session == null ? null : await _profileForSession(session);
        if (session?.profileId != null && profile == null) {
          _modelError('当前会话绑定的模型已失效，请重新选择模型');
          return;
        }
      } else {
        profile = await profileStore.loadActiveProfile();
      }
      if (!_isCurrent(epoch)) return;
      if (expected != null && profile != expected) return;
      if (profile != _currentModel) setState(() => _setChatModel(profile));
      final options = _options;
      final activeId = profile?.id ?? 'default';
      final endpoint =
          profile?.endpoint ?? prefs.getString('model.endpoint') ?? '';
      final model = profile?.model ?? prefs.getString('model.name') ?? '';
      final protocol =
          profile?.protocol ?? prefs.getString('model.protocol') ?? 'openai';
      var key = '';
      try {
        key = await widget.keyStore.read(profileId: activeId) ?? '';
      } catch (_) {
        if (!_isCurrent(epoch)) return;
        if (protocol != 'ollama') {
          _modelError('无法读取当前渠道的 API Key，请回到模型设置检查');
          return;
        }
      }
      if (!_isCurrent(epoch)) return;
      if (endpoint.isEmpty ||
          model.isEmpty ||
          (protocol != 'ollama' && key.isEmpty)) {
        _modelError('请先到设置 → 在线模型填写服务地址、模型名和 API Key');
        return;
      }
      final uri = Uri.tryParse(endpoint);
      if (uri == null ||
          !uri.hasAuthority ||
          !{'http', 'https'}.contains(uri.scheme)) {
        _modelError('在线模型服务地址无效，请回到设置检查');
        return;
      }
      final requestUri = ModelRoutes(uri, protocol).chat(model);
      final bridge = activeId == AgentSlot.bridgeId;
      if (bridge &&
          (profile == null || !AgentSlot.validBridgeProfile(profile))) {
        _modelError('本机 CLI 配置异常，请重新配对');
        return;
      }
      if (bridge &&
          ((voiceText == null && _pendingImages.isNotEmpty) ||
              (options.history && _messages.any((m) => m.images.isNotEmpty)))) {
        _modelError('本机 CLI 仅支持文字，请移除图片或关闭带图历史');
        return;
      }
      final targets = voiceText == null
          ? await AgentTarget.load(profile)
          : const <AgentTarget>[];
      if (!_isCurrent(epoch)) return;
      final name = prefs.getString('persona.name') ?? '龙骨';
      final personality = prefs.getString('persona.personality') ?? '';
      final address = prefs.getString('persona.address') ?? '';
      final memory = prefs.getString('persona.memory') ?? '';
      final systemPrompt = [
        '你是$name。',
        if (address.isNotEmpty) '你称呼用户为：$address。',
        if (personality.isNotEmpty) '你的性格与表达方式：$personality',
        if (memory.isNotEmpty) '需要记住的用户背景：$memory',
      ].join('\n');
      final outgoing = _ChatMessage(
        text,
        true,
        images: voiceText == null
            ? List<ChatImage>.of(_pendingImages)
            : const [],
        imageCount: voiceText == null ? _pendingImages.length : 0,
      );
      final conversation = [
        for (final message in [if (options.history) ..._messages, outgoing])
          <String, Object>{
            'role': message.isUser ? 'user' : 'assistant',
            'content':
                message.text.isEmpty &&
                    message.imageCount > 0 &&
                    message.images.isEmpty
                ? '[之前附带${message.imageCount}张图片，附件未保存]'
                : message.text,
            'images': message.images,
          },
      ];
      final trace = CallTrace(model, options);
      _pendingStreamText.clear();
      setState(() {
        _trace = trace;
        _latestIslandTrace = trace;
        _failedAttempt = null;
        _outgoing = outgoing;
        _partial = null;
        _messages.add(outgoing);
        if (voiceText == null) {
          _input.clear();
          _pendingImages.clear();
        }
        _followLatest = true;
      });
      unawaited(_saveHistory());
      _scrollToLatest(force: true);
      final baseSystem = options.persona ? systemPrompt : '';
      final systemForRequest = [
        baseSystem,
        if (!bridge) linuxToolPrompt,
        agentDelegationPrompt(targets),
      ].where((part) => part.isNotEmpty).join('\n\n');
      var requestMessages = conversation;
      final original = widget.client;
      final client = original is DefaultChatClient
          ? DefaultChatClient(
              clientFactory: original.clientFactory,
              onThinking: (text) {
                if (!_isCurrent(epoch)) return;
                setState(() => trace.add(text));
              },
              onUsage: (usage) {
                if (!_isCurrent(epoch)) return;
                trace.recordUsage(usage);
                original.onUsage?.call(usage);
              },
            )
          : original;
      const maxToolRounds = 4;
      var toolRounds = 0;
      while (true) {
        if (!_isCurrent(epoch)) return;
        if (cancellation.isCancelled) throw const ChatRequestCancelled();
        final body = <String, Object>{
          'model': model,
          'messages': requestMessages,
          'system': systemForRequest,
          if (options.thinking != ThinkingMode.automatic)
            'thinkingMode': options.thinking,
          'protocol': protocol,
        };
        final roundText = StringBuffer();
        trace.beginRequest();
        if (client is StreamingChatClient) {
          await for (final delta in client.stream(
            requestUri,
            key,
            body,
            cancellation: cancellation,
          )) {
            if (!_isCurrent(epoch)) return;
            if (delta.isEmpty) continue;
            if (!trace.isReplying) trace.markReplying();
            roundText.write(delta);
            _pendingStreamText.write(delta);
            _scheduleStreamFlush(epoch, trace);
          }
          _flushStreamText(epoch, trace);
        } else {
          final answer = await client.complete(requestUri, key, body);
          if (!_isCurrent(epoch)) return;
          roundText.write(answer);
          if (answer.trim().isNotEmpty) {
            trace.markReplying();
            setState(() {
              _partial = _ChatMessage(answer, false, trace: trace);
              _messages.add(_partial!);
            });
          }
        }
        if (!_isCurrent(epoch)) return;
        if (cancellation.isCancelled) throw const ChatRequestCancelled();
        trace.endRequest();
        final raw = roundText.toString();
        if (targets.isNotEmpty &&
            raw.trimLeft().startsWith('[[DRAGONBONE_DELEGATE]]')) {
          String status;
          try {
            final proposal = parseDelegation(raw, targets)!;
            final allow = await _approveDelegation(
              proposal.target,
              proposal.task,
            );
            if (!_isCurrent(epoch) || cancellation.isCancelled) return;
            if (allow) {
              await _team.delegate(proposal.target.identity, proposal.task);
              status = '已将任务加入子代理队列。点顶栏的子代理查看结果。';
            } else {
              status = '已拒绝委派，未向子代理发送任务。';
            }
          } on FormatException {
            status = '子代理请求格式无效，未派出任务。';
          } catch (_) {
            status = '无法加入子代理队列，请检查分支数量和任务长度。';
          }
          if (!_isCurrent(epoch)) return;
          setState(() {
            if (_partial != null) _messages.remove(_partial);
            _partial = _ChatMessage(status, false, trace: trace);
            _messages.add(_partial!);
          });
          break;
        }
        // CLI output may propose a confirmed text-only delegation, but it
        // never enters Dragonbone's local Linux tool loop.
        if (bridge) break;
        LinuxToolRequest? request;
        try {
          request = parseLinuxToolRequest(raw);
        } on FormatException catch (error) {
          throw ChatRequestException('模型返回了无效的工具请求：${error.message}');
        }
        if (request == null) break;
        if (toolRounds >= maxToolRounds) {
          throw const ChatRequestException('模型工具调用次数超过上限');
        }
        toolRounds++;
        final partial = _partial;
        if (partial != null) {
          setState(() {
            _messages.remove(partial);
            _partial = null;
          });
        }
        // A rebuilt chat may point at a different executor. Neither approval
        // transfers to it, even when both return the same native task ID.
        final taskSource = widget.linuxTasks;
        final allowed = await _confirmToolCommand(request);
        if (!_isCurrent(epoch)) return;
        if (cancellation.isCancelled) throw const ChatRequestCancelled();
        final String resultBlock;
        if (allowed) {
          if (!identical(taskSource, widget.linuxTasks)) {
            _showLocalToolMessage('Linux 任务来源已切换，未执行命令。', trace);
            break;
          }
          final controller = taskSource ?? LinuxTaskHub.instance.controller;
          final execution = await _executeToolCommand(
            controller,
            request,
            requestUri,
            cancellation,
          );
          if (!_isCurrent(epoch)) return;
          bool resultIsCurrent() =>
              identical(taskSource, widget.linuxTasks) &&
              controller.isCurrentResult(execution.task);
          if (!resultIsCurrent()) {
            _showLocalToolMessage('工具任务状态已变化，结果仅保留在本机，未发送给在线模型。', trace);
            break;
          }
          if (!await _confirmToolResult(request, execution)) {
            if (!_isCurrent(epoch)) return;
            _showLocalToolMessage('命令已在本机执行；工具结果按你的选择仅保留在本机，未发送给在线模型。', trace);
            break;
          }
          if (!_isCurrent(epoch) || cancellation.isCancelled) return;
          if (!resultIsCurrent()) {
            _showLocalToolMessage('工具任务已被其他任务取代，结果仅保留在本机，未发送给在线模型。', trace);
            break;
          }
          resultBlock = execution.resultBlock;
        } else {
          resultBlock = buildLinuxToolResultMessage(
            status: 'denied',
            message: '用户拒绝执行该命令',
            workingDirectory: request.workingDirectory,
            denied: true,
          );
        }
        if (!_isCurrent(epoch)) return;
        // “仅发送本次” authorizes one follow-up, not the rest of the loop.
        // Never append to a list already handed to the client.
        requestMessages = [
          ...conversation,
          {'role': 'assistant', 'content': raw, 'images': const <ChatImage>[]},
          {
            'role': 'user',
            'content': resultBlock,
            'images': const <ChatImage>[],
          },
        ];
      }
      if (!_isCurrent(epoch)) return;
      if (_partial == null) {
        throw const ChatRequestException('模型服务没有返回文字内容');
      }
      trace.finish();
      onReply?.call(_partial!.text);
      _trace = null;
      _outgoing = null;
      _partial = null;
      unawaited(_saveHistory());
      _scrollToLatest();
    } catch (error) {
      if (!_isCurrent(epoch)) return;
      final failure = error is ChatRequestCancelled
          ? null
          : error is ChatRequestException
          ? error.message
          : '请求未完成，请检查网络和模型服务设置';
      final trace = _trace;
      final outgoing = _outgoing;
      setState(
        () => _settleInterruptedTurn(
          restoreDraft: voiceText == null,
          error: failure,
          trace: trace,
          outgoing: outgoing,
          voiceText: voiceText,
        ),
      );
      unawaited(_saveHistory());
      if (failure != null) _modelError(failure);
    } finally {
      if (_isCurrent(epoch)) {
        setState(() => _sending = false);
        _cancellation = null;
      }
    }
  }

  Future<bool> _confirmToolCommand(LinuxToolRequest request) async {
    if (!mounted) return false;
    final risk = assessCommand(request.command);
    final absolute =
        '/home/dragon/projects${request.workingDirectory == '.' ? '' : '/${request.workingDirectory}'}';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('模型请求运行 Linux 命令'),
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
                request.command,
                style: const TextStyle(fontFamily: 'monospace'),
              ),
              const SizedBox(height: 12),
              const Text(
                '• Ubuntu 24.04 chroot：Root 仅用于最小挂载和启动；命令在 chroot 内以应用 UID 运行，不使用 Root 身份。',
              ),
              const Text(
                '• 可选 Node.js：仅使用 rootfs 中已经存在的 node/npm；不会自动安装软件或联网。',
              ),
              const Text('• 非交互执行：没有 PTY 或 stdin；需要交互输入、无限等待或守护进程的命令不要运行。'),
              for (final mount in linuxChrootMounts) Text('• 挂载：$mount'),
              for (final reason in risk.reasons) Text('• 风险：$reason'),
              const Text(
                '• 工作目录只能在 /home/dragon/projects 下；命令和输出有长度上限，不是安全沙箱。',
              ),
              const Text('• 执行结果不会自动发送；完成后会另行展示接收方与完整内容，只有再次确认才会发送给在线模型。'),
              const Text('• 不挂载 Android 用户目录；取消、错误或未知结果不会自动重放。'),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('拒绝'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('允许并运行'),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<bool> _confirmToolResult(
    LinuxToolRequest request,
    _LinuxToolExecution execution,
  ) async {
    if (!mounted) return false;
    final recipientUri = Uri.tryParse(execution.recipient);
    final recipient = recipientUri?.host.isNotEmpty == true
        ? recipientUri!.host
        : execution.recipient.isNotEmpty
        ? execution.recipient
        : '当前在线模型服务';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('发送本次工具结果？'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('接收方：$recipient'),
              Text('任务 ID：${execution.task.id}'),
              Text('状态：${linuxTaskStatusLabel(execution.task.status)}'),
              Text('命令：${request.command}'),
              Text('工作目录：${request.workingDirectory}'),
              const SizedBox(height: 8),
              const Text('以下工具结果只随下一次请求发送给上述接收方，后续工具请求不会再次附带：'),
              const SizedBox(height: 6),
              SelectableText(
                execution.resultBlock,
                style: const TextStyle(fontFamily: 'monospace'),
              ),
              const SizedBox(height: 8),
              const Text('拒绝或关闭只保留在本机，不会重放命令。'),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('仅保留在本机'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('仅发送本次'),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  void _showLocalToolMessage(String message, CallTrace trace) {
    if (!mounted || _disposed) return;
    setState(() {
      _partial = _ChatMessage(message, false, trace: trace);
      _messages.add(_partial!);
    });
  }

  Future<_LinuxToolExecution> _executeToolCommand(
    LinuxTaskController controller,
    LinuxToolRequest request,
    Uri recipientUri,
    ChatCancellation cancellation,
  ) async {
    if (controller.busy) {
      throw const ChatRequestException('已有 Linux 任务在运行，请稍后重试');
    }
    try {
      final task = await controller.runToCompletion(
        command: request.command,
        workingDirectory: request.workingDirectory,
        cancelWhen: cancellation.whenCancelled,
      );
      if (task == null || cancellation.isCancelled) {
        throw const ChatRequestCancelled();
      }
      if (task.id.isEmpty) {
        throw const ChatRequestException('Linux 任务未取得任务 ID，未发送结果');
      }
      return _LinuxToolExecution(
        task: task,
        recipient: recipientUri.toString(),
        resultBlock: buildLinuxToolResultFromTask(task),
      );
    } on ChatRequestCancelled {
      rethrow;
    } on FormatException catch (error) {
      if (cancellation.isCancelled) throw const ChatRequestCancelled();
      throw ChatRequestException('Linux 工具参数无效：${error.message}');
    } on PlatformException catch (error) {
      if (cancellation.isCancelled) throw const ChatRequestCancelled();
      throw ChatRequestException(error.message ?? '无法启动 Linux 任务');
    } on StateError catch (error) {
      if (cancellation.isCancelled) throw const ChatRequestCancelled();
      throw ChatRequestException(error.message.toString());
    } catch (error) {
      if (cancellation.isCancelled) throw const ChatRequestCancelled();
      if (error is ChatRequestException) rethrow;
      throw const ChatRequestException('无法启动 Linux 任务；结果未知，不会自动重放');
    }
  }

  void _restoreFailedTurn(_ChatMessage message) {
    _messages.remove(message);
    if (_input.text.isEmpty) {
      _input.text = message.text;
    } else if (message.text.isNotEmpty) {
      _input.text = '${message.text}\n${_input.text}';
    }
    _pendingImages.insertAll(0, message.images);
  }

  void _settleInterruptedTurn({
    required bool restoreDraft,
    String? error,
    CallTrace? trace,
    _ChatMessage? outgoing,
    String? voiceText,
  }) {
    final activeTrace = trace ?? _trace;
    // An error, stop or dispose can precede the next display frame.
    _cancelStreamFrame();
    _mergePendingStreamText(trace: activeTrace);
    activeTrace?.finish();
    _trace = null;
    final partial = _partial;
    final activeOutgoing = outgoing ?? _outgoing;
    if (partial != null) {
      final index = _messages.indexOf(partial);
      if (index >= 0) _messages[index] = partial.asInterrupted(error: error);
    } else if (activeOutgoing != null) {
      _messages.remove(activeOutgoing);
      if (restoreDraft) _restoreFailedTurn(activeOutgoing);
    }
    _failedAttempt =
        error != null && activeTrace != null && activeOutgoing != null
        ? _FailedAttempt(
            outgoing: activeOutgoing,
            trace: activeTrace,
            error: error,
            voiceText: voiceText,
          )
        : null;
    _outgoing = null;
    _partial = null;
  }

  Future<void> _retryFailedAttempt(_FailedAttempt attempt) async {
    if (!identical(_failedAttempt, attempt) || _sending || _recognizing) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('再次发送请求？'),
        content: const Text(
          '这会创建一笔新的模型请求。服务端可能已经处理上次请求，因此可能重复计费。将使用当前模型和调用设置。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认重试'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || !identical(_failedAttempt, attempt)) {
      return;
    }
    _messages.removeWhere(
      (message) =>
          identical(message, attempt.outgoing) ||
          identical(message.trace, attempt.trace),
    );
    setState(() {
      _failedAttempt = null;
      if (attempt.voiceText == null) {
        _input.text = attempt.outgoing.text;
        _pendingImages
          ..clear()
          ..addAll(attempt.outgoing.images);
      }
    });
    await _send(voiceText: attempt.voiceText);
  }

  void _stop() {
    if (!_sending) return;
    ++_requestEpoch;
    _cancellation?.cancel();
    _cancellation = null;
    setState(() {
      _settleInterruptedTurn(restoreDraft: !_inCall);
      _sending = false;
    });
    unawaited(_saveHistory());
  }

  Future<void> _createSession() async {
    final store = widget.sessionStore;
    if (store == null || _changingSession) return;
    _changingSession = true;
    try {
      if (_sending) _stop();
      if (_recognizing) _cancelRecognition();
      _stashDraft(_sessionId);
      if (!await _saveHistory()) return;
      if (!mounted) return;
      _focus.unfocus();
      ++_requestEpoch;
      ++_historyEpoch;
      _cancellation?.cancel();
      _cancellation = null;
      _settleInterruptedTurn(restoreDraft: false);
      _failedAttempt = null;
      final newSessionModel = await _newSessionModel();
      if (!mounted) return;
      final created = await store.create(
        profileId: newSessionModel?.id,
        model: newSessionModel?.model,
      );
      if (!mounted) return;
      final snapshot = await store.load();
      if (!mounted) return;
      final team = await _restoreTeam(created.id);
      if (!mounted) {
        team.dispose();
        return;
      }
      setState(() {
        _replaceTeam(team);
        _sessionSnapshot = snapshot;
        _sessionId = created.id;
        _latestIslandTrace = null;
        _setChatModel(newSessionModel);
        _messages.clear();
        _restoreDraft(created.id);
        _historyReady = true;
        _historyStatus = null;
        _sending = false;
      });
      _focus.requestFocus();
    } catch (_) {
      if (mounted) {
        setState(() => _historyStatus = '新建会话失败，当前内容已保留，请重试');
      }
    } finally {
      _changingSession = false;
    }
  }

  Future<ModelProfile?> _newSessionModel() async {
    final preferences = await SharedPreferences.getInstance();
    if (preferences.getString('model.newConversationMode') != 'fixed') {
      return _currentModel;
    }
    final profileId = preferences.getString('model.newConversationProfileId');
    final model = preferences.getString('model.newConversationModel');
    if (profileId == null) return _currentModel;
    final store = await ModelProfileStore.open();
    final profiles = await store.loadProfiles();
    final profile = profiles.where((item) => item.id == profileId).firstOrNull;
    if (profile == null) return _currentModel;
    if (model == null || !profile.availableModels.contains(model)) {
      return profile;
    }
    return profile.copyWith(model: model);
  }

  Future<void> _switchSession(String id) async {
    final store = widget.sessionStore;
    if (store == null || id == _sessionId || _changingSession) return;
    final target = _sessionSnapshot?.sessions
        .where((session) => session.id == id)
        .firstOrNull;
    if (target == null) return;
    _changingSession = true;
    final epoch = ++_historyEpoch;
    try {
      if (_sending) _stop();
      if (_recognizing) _cancelRecognition();
      _stashDraft(_sessionId);
      _focus.unfocus();
      if (!await _saveHistory()) return;
      if (!mounted || epoch != _historyEpoch) return;
      setState(() => _historyReady = false);
      final profile = await _profileForSession(target);
      if (!mounted || epoch != _historyEpoch) return;
      await store.select(id);
      if (!mounted || epoch != _historyEpoch) return;
      final team = await _restoreTeam(id);
      if (!mounted || epoch != _historyEpoch) {
        team.dispose();
        return;
      }
      setState(() {
        _replaceTeam(team);
        _failedAttempt = null;
        _sessionId = target.id;
        _latestIslandTrace = null;
        _messages
          ..clear()
          ..addAll(target.messages.map(_fromHistoryMessage));
        _restoreDraft(target.id);
        _setChatModel(profile);
        _sessionSnapshot = ChatSessionSnapshot(
          sessions: _sessionSnapshot!.sessions,
          currentId: id,
          recovered: _sessionSnapshot!.recovered,
        );
        _historyReady = true;
        _historyStatus = profile == null && target.profileId != null
            ? '当前会话的模型已失效，请重新选择模型'
            : null;
      });
      _scrollToLatest(force: true);
    } catch (_) {
      if (mounted && epoch == _historyEpoch) {
        setState(() => _historyStatus = '切换会话失败，当前内容已保留，请重试');
      }
    } finally {
      if (mounted && !_historyReady) {
        setState(() => _historyReady = true);
      }
      _changingSession = false;
    }
  }

  void _stashDraft(String? id) {
    if (!_usesSessions || id == null) return;
    _sessionDrafts[id] = _SessionDraft(
      _input.text,
      List<ChatImage>.unmodifiable(_pendingImages),
    );
  }

  void _restoreDraft(String id) {
    final draft = _sessionDrafts[id];
    _input.value = TextEditingValue(
      text: draft?.text ?? '',
      selection: TextSelection.collapsed(offset: draft?.text.length ?? 0),
    );
    _pendingImages
      ..clear()
      ..addAll(draft?.images ?? const []);
  }

  Future<void> _openSessionDetails() async {
    if (!_usesSessions) return;
    final snapshot = _sessionSnapshot ?? await widget.sessionStore!.load();
    if (!mounted) return;
    _sessionSnapshot ??= snapshot;
    final expanded = <String>{?_sessionId};
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, update) => SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(sheet).height * .72,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              children: [
                Text('对话详情', style: Theme.of(sheet).textTheme.titleLarge),
                const SizedBox(height: 8),
                Text(
                  '每个新对话独立保存，可随时切换模型继续历史内容。',
                  style: Theme.of(sheet).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                for (final (index, session) in snapshot.sessions.indexed)
                  Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        ListTile(
                          key: ValueKey('session-${session.id}'),
                          leading: Icon(
                            session.id == _sessionId
                                ? Icons.radio_button_checked_rounded
                                : Icons.chat_bubble_outline_rounded,
                          ),
                          title: Text(
                            session.title == '新对话'
                                ? '新对话 ${index + 1}'
                                : session.title,
                          ),
                          subtitle: Text(
                            '${session.messages.length} 条消息 · ${session.model ?? '未选择模型'}',
                          ),
                          trailing: IconButton(
                            tooltip: expanded.contains(session.id)
                                ? '收起会话详情'
                                : '展开会话详情',
                            onPressed: () => update(() {
                              if (expanded.contains(session.id)) {
                                expanded.remove(session.id);
                              } else {
                                expanded.add(session.id);
                              }
                            }),
                            icon: Icon(
                              expanded.contains(session.id)
                                  ? Icons.expand_less_rounded
                                  : Icons.expand_more_rounded,
                            ),
                          ),
                          onTap: () async {
                            Navigator.pop(sheet);
                            widget.closeHomePanel?.call();
                            await _switchSession(session.id);
                          },
                        ),
                        if (expanded.contains(session.id))
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text('模型：${session.model ?? '未选择'}'),
                                for (final message in session.messages.take(4))
                                  Padding(
                                    padding: const EdgeInsets.only(top: 5),
                                    child: Text(
                                      '${message.isUser ? '你' : '龙骨'}：${message.text.isEmpty ? '（图片消息）' : message.text}',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(sheet)
                                          .textTheme
                                          .bodySmall,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _confirmClear({bool newChat = false}) async {
    if (newChat && !_usesSessions && _messages.isEmpty && !_sending) {
      _focus.requestFocus();
      return;
    }
    if (newChat && _usesSessions) {
      await _createSession();
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(newChat ? '开始新对话？' : '清空当前会话？'),
        content: const Text('将停止生成并清除当前会话及其子代理记录。人格、模型设置和输入草稿会保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(newChat ? '清空并新建' : '清空会话'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    unawaited(_speech.stop());
    if (_recognizing) _cancelRecognition();
    ++_requestEpoch;
    final epoch = ++_historyEpoch;
    _cancellation?.cancel();
    _cancellation = null;
    _team.dispose();
    _team = AgentTeamController(run: _runBranch);
    final clearedTeam = _team;
    final id = _sessionId;
    if (id != null) {
      clearedTeam.addListener(() => _persistTeam(id, clearedTeam));
    }
    setState(() {
      // Preserve an unsent outgoing draft when clearing before any reply.
      _cancelStreamFrame();
      _pendingStreamText.clear();
      if (_partial == null && _outgoing != null) _restoreFailedTurn(_outgoing!);
      _trace?.finish();
      _trace = null;
      _latestIslandTrace = null;
      _outgoing = null;
      _partial = null;
      _failedAttempt = null;
      _messages.clear();
      _sending = false;
      _historyReady = true;
      _historyStatus = null;
    });
    try {
      if (_usesSessions && _sessionId != null) {
        final current = _sessionSnapshot?.sessions
            .where((session) => session.id == _sessionId)
            .firstOrNull;
        if (current != null) {
          final cleared = current.copyWith(messages: const []);
          await widget.sessionStore!.saveSession(cleared);
          await widget.sessionStore!.saveTeam(current.id, null);
          final sessions = [...?_sessionSnapshot?.sessions];
          final index = sessions.indexWhere((item) => item.id == cleared.id);
          if (index >= 0) sessions[index] = cleared;
          _sessionSnapshot = ChatSessionSnapshot(
            sessions: sessions,
            currentId: cleared.id,
            recovered: _sessionSnapshot?.recovered ?? false,
          );
        }
      } else {
        await widget.historyStore.clear();
      }
    } catch (_) {
      if (mounted && !_disposed && epoch == _historyEpoch) {
        setState(() => _historyStatus = '本机会话清除失败，请稍后重试');
      }
    }
  }

  bool get _canPickImages => _historyReady && !_changingSession && !_sending;

  Future<void> _pickImages() async {
    if (!_canPickImages) return;
    final epoch = _requestEpoch;
    // 切换历史会话不一定发起请求；即使切回同一 ID，旧选图也不能更新草稿。
    final historyEpoch = _historyEpoch;
    bool stillCurrent() =>
        _isCurrent(epoch) && _historyEpoch == historyEpoch && _canPickImages;

    try {
      final files =
          await (widget.pickImages?.call() ??
              _picker.pickMultiImage(
                imageQuality: 82,
                maxWidth: 1600,
                maxHeight: 1600,
              ));
      for (final file in files) {
        if (!stillCurrent()) return;
        final bytes = await file.readAsBytes();
        if (!stillCurrent()) return;
        if (bytes.isEmpty) continue;
        final mimeType = file.mimeType ?? _mimeFromName(file.name);
        if (!mimeType.startsWith('image/')) continue;
        setState(
          () => _pendingImages.add(
            ChatImage(mimeType: mimeType, base64Data: base64Encode(bytes)),
          ),
        );
      }
    } catch (_) {
      if (stillCurrent()) _notice('无法打开图片选择器，请稍后重试');
    }
  }

  String _mimeFromName(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.gif')) return 'image/gif';
    return 'image/jpeg';
  }

  void _notice(String text) {
    if (!mounted || _disposed) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  void _modelError(String text) {
    if (!mounted || _disposed) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          duration: const Duration(seconds: 8),
          action: SnackBarAction(label: '模型设置', onPressed: _manageModels),
        ),
      );
  }

  bool get _showFailedAttempt =>
      _failedAttempt != null &&
      !_messages.any(
        (message) => identical(message.trace, _failedAttempt!.trace),
      );

  bool _isReading(_ChatMessage message) =>
      identical(_speech.owner, message) && _speech.active;

  void _toggleSpeech(_ChatMessage message) {
    if (_isReading(message)) {
      unawaited(_speech.stop());
    } else {
      unawaited(_speech.play(message, message.text));
    }
  }

  Widget _messageListItem(BuildContext context, int index) {
    if (index < _messages.length) {
      final message = _messages[index];
      final attempt = _failedAttempt;
      return ChatMessageBubble(
        text: message.text,
        isUser: message.isUser,
        images: message.images,
        imageCount: message.imageCount,
        interrupted: message.interrupted,
        trace: message.trace,
        error: message.error,
        onRetry: attempt != null && identical(message.trace, attempt.trace)
            ? () => _retryFailedAttempt(attempt)
            : null,
        speechPhase: _isReading(message) ? _speech.phase : SpeechPhase.idle,
        onToggleSpeech: _sending || _recognizing
            ? null
            : () => _toggleSpeech(message),
      );
    }
    final trace = _trace;
    if (trace != null && _partial == null) {
      return CallDetails(key: ObjectKey(trace), trace: trace, waiting: true);
    }
    final attempt = _failedAttempt!;
    return FailedAttemptBubble(
      trace: attempt.trace,
      error: attempt.error,
      onRetry: () => _retryFailedAttempt(attempt),
    );
  }

  @override
  Widget build(BuildContext context) {
    final chat = _chatScaffold(context);
    if (!widget.floating) return chat;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final full =
        _expanded || keyboard > 0 || MediaQuery.sizeOf(context).height < 540;
    return SafeArea(
      child: LayoutBuilder(
        builder: (context, bounds) {
          final gap = full ? 0.0 : bounds.maxHeight * .14;
          return Align(
            alignment: Alignment(0, full ? 0 : _vertical),
            child: SizedBox(
              height: bounds.maxHeight - gap,
              width: full
                  ? bounds.maxWidth
                  : (bounds.maxWidth - 20).clamp(0, 640).toDouble(),
              child: Material(
                elevation: full ? 0 : 16,
                color: Theme.of(context).scaffoldBackgroundColor,
                borderRadius: BorderRadius.circular(full ? 0 : 26),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    SizedBox(
                      height: full ? 0 : 24,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onVerticalDragUpdate: (details) {
                          if (gap > 0) {
                            setState(
                              () => _vertical =
                                  (_vertical + 2 * details.delta.dy / gap)
                                      .clamp(-1, 1),
                            );
                          }
                        },
                        child: Center(
                          child: Container(
                            width: 38,
                            height: 4,
                            decoration: BoxDecoration(
                              color: Theme.of(context)
                                  .colorScheme
                                  .outlineVariant,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(child: chat),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _openShortcuts() async {
    if (_sending || _recognizing || !_historyReady || _changingSession) return;
    final session = _sessionId;
    _focus.unfocus();
    final prompt = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(builder: (_) => const ShortcutPluginsScreen()),
    );
    if (!mounted ||
        prompt == null ||
        session != _sessionId ||
        _sending ||
        _recognizing ||
        _changingSession ||
        !_historyReady) {
      return;
    }
    _appendDraft(prompt);
  }

  void _appendDraft(String prompt) {
    final draft = _input.text.isEmpty ? prompt : '${_input.text}\n$prompt';
    _input.value = TextEditingValue(
      text: draft,
      selection: TextSelection.collapsed(offset: draft.length),
    );
    _focus.requestFocus();
  }

  Future<void> _openTasks() => Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => TaskActivityScreen(controller: widget.linuxTasks),
    ),
  );

  Widget _homeWelcome(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(23),
                border: Border.all(color: theme.colorScheme.outlineVariant),
              ),
              child: const Padding(
                padding: EdgeInsets.all(5),
                child: _DragonboneBrandMark(size: 56),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '今天想做点什么？',
              style: theme.textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 18),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 10,
              runSpacing: 8,
              children: [
                ActionChip(
                  avatar: const Icon(Icons.forum_outlined),
                  label: const Text('最近会话'),
                  onPressed: () => widget.homePanel!(true),
                ),
                ActionChip(
                  avatar: const Icon(Icons.terminal_rounded),
                  label: const Text('查看任务'),
                  onPressed: _openTasks,
                ),
                ActionChip(
                  avatar: const Icon(Icons.bolt_rounded),
                  label: const Text('指令库'),
                  onPressed: _openShortcuts,
                ),
                ActionChip(
                  avatar: const Icon(Icons.tune_rounded),
                  label: const Text('会话面板'),
                  onPressed: () => widget.homePanel!(false),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  AppBar _homeBar(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget action(String tooltip, IconData icon, VoidCallback? callback) =>
        IconButton(
          tooltip: tooltip,
          icon: Icon(icon, size: 21),
          onPressed: callback,
          style: IconButton.styleFrom(
            backgroundColor: colors.surfaceContainerLow,
            side: BorderSide(color: colors.outlineVariant),
            minimumSize: const Size.square(40),
          ),
        );
    final title =
        _messages
            .where((m) => m.isUser && m.text.trim().isNotEmpty)
            .firstOrNull
            ?.text
            .replaceAll('\n', ' ') ??
        '新对话';
    return AppBar(
      automaticallyImplyLeading: false,
      titleSpacing: 8,
      toolbarHeight: 66,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      surfaceTintColor: Colors.transparent,
      title: Row(
        children: [
          Expanded(
            child: Material(
              color: colors.surfaceContainerLow,
              clipBehavior: Clip.antiAlias,
              shape: StadiumBorder(
                side: BorderSide(color: colors.outlineVariant),
              ),
              child: InkWell(
                onTap: _sending || _recognizing || _switching
                    ? null
                    : _chooseModel,
                child: Tooltip(
                  message: '切换模型',
                  child: Row(
                    children: [
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
                          child: MediaQuery.withClampedTextScaling(
                            maxScaleFactor: 1.25,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: colors.onSurface,
                                  ),
                                ),
                                Row(
                                  children: [
                                    Container(
                                      width: 6,
                                      height: 6,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: _sending
                                            ? colors.primary
                                            : colors.outline,
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                    Expanded(
                                      child: Text(
                                        _sending
                                            ? '正在回复…'
                                            : _currentModel?.model ?? '选择模型',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: colors.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      SizedBox(
                        height: 22,
                        child: VerticalDivider(
                          width: 1,
                          color: colors.outlineVariant,
                        ),
                      ),
                      _teamButton(),
                      const SizedBox(width: 4),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          action(
            '语音对话',
            Icons.phone_outlined,
            _sending || _recognizing || _switching ? null : _openVoiceCall,
          ),
          action(
            '新对话',
            Icons.edit_square,
            _changingSession ? null : () => _confirmClear(newChat: true),
          ),
        ],
      ),
    );
  }

  Widget _chatScaffold(BuildContext context) => Scaffold(
    appBar: widget.homePanel != null
        ? _homeBar(context)
        : AppBar(
            backgroundColor: Theme.of(context).scaffoldBackgroundColor,
            titleSpacing: 4,
            title: Tooltip(
              message: '切换模型',
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: _sending || _recognizing || _switching
                    ? null
                    : _chooseModel,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          _currentModel?.model.isNotEmpty == true
                              ? _currentModel!.model
                              : '选择模型',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                      const Icon(Icons.keyboard_arrow_down_rounded, size: 20),
                    ],
                  ),
                ),
              ),
            ),
            actions: [
              _teamButton(),
              if (widget.floating)
                IconButton(
                  tooltip: _expanded ? '恢复悬浮' : '展开聊天',
                  onPressed: () => setState(() => _expanded = !_expanded),
                  icon: Icon(
                    _expanded
                        ? Icons.fullscreen_exit_rounded
                        : Icons.fullscreen_rounded,
                  ),
                ),
              IconButton(
                onPressed: _confirmClear,
                tooltip: '清空当前会话',
                icon: const Icon(Icons.delete_outline_rounded),
              ),
            ],
          ),
    body: Column(
      children: [
        if (widget.homePanel == null &&
            MediaQuery.viewInsetsOf(context).bottom == 0 &&
            MediaQuery.sizeOf(context).height > 480)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
              _currentModel == null
                  ? '点击顶部选择模型'
                  : '${_currentModel!.label} · ${_options.history ? "携带上下文" : "仅本次消息"} · ${_options.thinking.label}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
          ),
        if (_historyStatus != null)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              _historyStatus!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        Expanded(
          child: !_historyReady
              ? const Center(child: CircularProgressIndicator())
              : _messages.isEmpty && !_showFailedAttempt
              ? widget.welcome ??
                    (widget.homePanel != null
                        ? _homeWelcome(context)
                        : const Center(
                            child: SingleChildScrollView(
                              padding: EdgeInsets.all(28),
                              child: Text(
                                '和龙骨聊聊\n\n仅保存本机文字记录，图片不落盘。',
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ))
              : NotificationListener<ScrollNotification>(
                  onNotification: (notification) {
                    if (notification is ScrollUpdateNotification &&
                        notification.dragDetails != null) {
                      _followLatest = notification.metrics.extentAfter < 80;
                    }
                    return false;
                  },
                  child: ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.all(16),
                    itemCount:
                        _messages.length +
                        (_trace != null && _partial == null ? 1 : 0) +
                        (_showFailedAttempt && _trace == null ? 1 : 0),
                    itemBuilder: _messageListItem,
                  ),
                ),
        ),
        if (_recognizing)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text('正在等待系统语音识别，可继续编辑草稿或取消'),
          ),
        BuiltinIslandStrip(trace: _latestIslandTrace),
        SafeArea(
          top: false,
          child: Container(
            key: const ValueKey('floating-composer'),
            margin: const EdgeInsets.fromLTRB(12, 6, 12, 12),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainer,
              border: Border.all(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
              borderRadius: BorderRadius.circular(28),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x23000000),
                  offset: Offset(0, 5),
                  blurRadius: 18,
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_pendingImages.isNotEmpty)
                  SizedBox(
                    height: 72,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _pendingImages.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (_, index) => InputChip(
                        avatar: const Icon(Icons.image_outlined, size: 18),
                        label: Text('图片 ${index + 1}'),
                        onDeleted: _sending
                            ? null
                            : () => setState(
                                () => _pendingImages.removeAt(index),
                              ),
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  child: TextField(
                    controller: _input,
                    focusNode: _focus,
                    readOnly: _sending,
                    minLines: 1,
                    maxLines: MediaQuery.viewInsetsOf(context).bottom > 0
                        ? 2
                        : 4,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _send(),
                    decoration: const InputDecoration(
                      hintText: '发消息给龙骨',
                      border: InputBorder.none,
                      isDense: true,
                      hintMaxLines: 1,
                    ),
                  ),
                ),
                Row(
                  children: [
                    IconButton(
                      onPressed: _canPickImages ? _pickImages : null,
                      tooltip: '添加图片',
                      icon: const Icon(Icons.add_photo_alternate_outlined),
                    ),
                    IconButton(
                      onPressed: _recognizing
                          ? _cancelRecognition
                          : (_sending || !_historyReady ? null : _recognize),
                      tooltip: _recognizing ? '取消语音识别' : '语音输入',
                      icon: Icon(
                        _recognizing
                            ? Icons.mic_off_outlined
                            : Icons.mic_none_rounded,
                      ),
                    ),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Tooltip(
                          message: '调用设置',
                          child: TextButton(
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              backgroundColor: Theme.of(context)
                                  .colorScheme
                                  .primary
                                  .withValues(alpha: .09),
                            ),
                            onPressed: _sending || _switching || _recognizing
                                ? null
                                : _callOptions,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.tune_rounded, size: 16),
                                const SizedBox(width: 5),
                                Flexible(
                                  child: Text(
                                    [
                                      _currentModel?.model ?? '选模型',
                                      if (_options.thinking !=
                                          ThinkingMode.automatic)
                                        '思考${_options.thinking.label}',
                                    ].join(' · '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (widget.homePanel != null &&
                        MediaQuery.sizeOf(context).width >= 320)
                      IconButton(
                        tooltip: '插入快捷指令',
                        onPressed: _sending || _recognizing || !_historyReady
                            ? null
                            : _openShortcuts,
                        icon: const Icon(Icons.bolt_outlined),
                      ),
                    IconButton.filled(
                      onPressed: _sending
                          ? _stop
                          : (_historyReady && !_recognizing ? _send : null),
                      icon: Icon(
                        _sending ? Icons.stop_rounded : Icons.send_rounded,
                      ),
                      tooltip: _sending ? '停止生成' : '发送',
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

class _SessionDraft {
  const _SessionDraft(this.text, this.images);

  final String text;
  final List<ChatImage> images;
}

class _ChatMessage {
  const _ChatMessage(
    this.text,
    this.isUser, {
    this.images = const [],
    this.imageCount = 0,
    this.interrupted = false,
    this.trace,
    this.error,
  });

  final String text;
  final bool isUser;
  final List<ChatImage> images;
  final int imageCount;
  final bool interrupted;
  final CallTrace? trace;
  final String? error;

  _ChatMessage asInterrupted({String? error}) => _ChatMessage(
    text,
    isUser,
    images: images,
    imageCount: imageCount,
    interrupted: true,
    trace: trace,
    error: error,
  );
}

class _FailedAttempt {
  const _FailedAttempt({
    required this.outgoing,
    required this.trace,
    required this.error,
    required this.voiceText,
  });
  final _ChatMessage outgoing;
  final CallTrace trace;
  final String error;
  final String? voiceText;
}
