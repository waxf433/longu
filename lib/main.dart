import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_client.dart';
import 'chat_call_ui.dart';
import 'builtin_island.dart';
import 'call_options.dart';
import 'chat_history_store.dart';
import 'chat_session_store.dart';

export 'chat_client.dart';

import 'model_catalog.dart';
import 'model_groups.dart';
import 'model_routes.dart';
import 'model_profile_store.dart';
import 'pet_settings.dart';
import 'permission_settings.dart';
import 'home_panels.dart';
import 'harness_hosts.dart';
import 'shortcut_plugins.dart';
import 'task_activity.dart';
import 'root_settings.dart';
import 'linux_settings.dart';
import 'linux_environment.dart';
import 'linux_agent_tools.dart';
import 'linux_tasks.dart';
import 'terminal_card.dart';
import 'settings_ui.dart';
import 'voice_controller.dart';
import 'voice_call.dart';

final _voiceRouteObserver = RouteObserver<PageRoute<void>>();
const _dragonboneBrandImage = 'assets/images/dragonbone_icon.jpg';

const _appVersion = String.fromEnvironment(
  'DRAGONBONE_VERSION_NAME',
  defaultValue: '1.0.0-dev',
);
const _appBuildNumber = String.fromEnvironment(
  'DRAGONBONE_BUILD_NUMBER',
  defaultValue: 'local',
);

void main() {
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      '大肥鱼桌宠 · 1190fasheqi/dafeiyu-pet',
    ], await rootBundle.loadString('assets/pets/dafeiyu/LICENSE'));
    yield LicenseEntryWithLineBreaks([
      '大肥鱼灵动动作 · PC2005-cloud/dsh-pet',
    ], await rootBundle.loadString('assets/pets/dafeiyu/MOTION_NOTICE.txt'));
    yield LicenseEntryWithLineBreaks([
      '灵动岛 · dsh-island-go',
    ], await rootBundle.loadString('docs/licenses/dsh-island-go.txt'));
  });
  runApp(const DragonboneApp());
}

class DragonboneApp extends StatefulWidget {
  const DragonboneApp({super.key});

  @override
  State<DragonboneApp> createState() => _DragonboneAppState();
}

class _DragonboneAppState extends State<DragonboneApp> {
  ThemeMode _themeMode = ThemeMode.system;
  bool _ready = false;
  bool _onboardingComplete = false;

  @override
  void initState() {
    super.initState();
    _restoreThemeMode();
  }

  Future<void> _restoreThemeMode() async {
    final preferences = await SharedPreferences.getInstance();
    final saved = preferences.getString('themeMode');
    final onboardingComplete =
        preferences.getBool('onboardingComplete') ?? false;
    if (onboardingComplete) {
      // Warm the local stores while the shell is still starting. This removes
      // the first-message disk/configuration hitch without starting a root
      // process or making a network request behind the user's back.
      unawaited(
        Future.wait<void>([
          ModelProfileStore(preferences).loadProfiles().then<void>((_) {}),
          const ChatSessionStore(preferences: null).load().then<void>((_) {}),
        ]).then<void>((_) {}, onError: (Object _) {}),
      );
      _prepareBundledLinuxAfterFrame();
    }
    if (!mounted) return;
    setState(() {
      if (saved != null) {
        _themeMode = ThemeMode.values.firstWhere(
          (mode) => mode.name == saved,
          orElse: () => ThemeMode.system,
        );
      }
      _onboardingComplete = onboardingComplete;
      _ready = true;
    });
  }

  Future<void> _setThemeMode(ThemeMode mode) async {
    setState(() => _themeMode = mode);
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString('themeMode', mode.name);
  }

  Future<void> _completeOnboarding() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool('onboardingComplete', true);
    if (mounted) {
      setState(() => _onboardingComplete = true);
      _prepareBundledLinuxAfterFrame();
    }
  }

  void _prepareBundledLinuxAfterFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(warmBundledLinuxRootfs());
    });
  }

  ThemeData _buildTheme(Brightness brightness) {
    const blue = Color(0xFF5577E8);
    final light = brightness == Brightness.light;
    final base = ThemeData(brightness: brightness);
    return ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: blue,
        brightness: brightness,
        surface: light ? const Color(0xFFF5F6FA) : const Color(0xFF1B1E26),
        surfaceContainerLow: light ? null : const Color(0xFF20242E),
        surfaceContainer: light ? null : const Color(0xFF252A35),
        surfaceContainerHigh: light ? null : const Color(0xFF2A303D),
        primary: light ? null : const Color(0xFFB2C6FF),
        primaryContainer: light ? null : const Color(0xFF304570),
        onPrimaryContainer: light ? null : const Color(0xFFE5ECFF),
        onSurfaceVariant: light ? null : const Color(0xFFC0C6D5),
        outlineVariant: light ? null : const Color(0xFF404754),
      ),
      scaffoldBackgroundColor: light
          ? const Color(0xFFF5F6FA)
          : const Color(0xFF12151B),
      textTheme: base.textTheme.apply(
        bodyColor: light ? const Color(0xFF202431) : const Color(0xFFF1F2F7),
        displayColor: light ? const Color(0xFF202431) : const Color(0xFFF1F2F7),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: '龙骨',
    navigatorObservers: [_voiceRouteObserver],
    debugShowCheckedModeBanner: false,
    themeMode: _themeMode,
    theme: _buildTheme(Brightness.light),
    darkTheme: _buildTheme(Brightness.dark),
    home: !_ready
        ? const Scaffold(body: Center(child: _DragonboneBrandMark(size: 84)))
        : _onboardingComplete
        ? HomeScreen(themeMode: _themeMode, onThemeModeChanged: _setThemeMode)
        : OnboardingScreen(onComplete: _completeOnboarding),
  );
}

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, required this.onComplete});

  final Future<void> Function() onComplete;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    this.client = const DefaultChatClient(),
    this.keyStore = const SecureApiKeyStore(),
    this.historyStore = const ChatHistoryStore(),
    this.sessionStore,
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
        setState(() {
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
        linuxToolPrompt,
      ].where((part) => part.isNotEmpty).join('\n\n');
      final toolConversation = <Map<String, Object>>[
        for (final message in conversation) Map<String, Object>.of(message),
      ];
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
          'messages': toolConversation,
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
        final allowed = await _confirmToolCommand(request);
        if (!_isCurrent(epoch)) return;
        if (cancellation.isCancelled) throw const ChatRequestCancelled();
        final resultBlock = allowed
            ? await _executeToolCommand(request, cancellation)
            : buildLinuxToolResultMessage(
                status: 'denied',
                message: '用户拒绝执行该命令',
                workingDirectory: request.workingDirectory,
                denied: true,
              );
        if (!_isCurrent(epoch)) return;
        if (allowed &&
            !await _confirmToolResult(request, resultBlock, requestUri)) {
          if (!_isCurrent(epoch)) return;
          setState(() {
            _partial = _ChatMessage(
              '命令已在本机执行；工具结果按你的选择仅保留在本机，未发送给在线模型。',
              false,
              trace: trace,
            );
            _messages.add(_partial!);
          });
          break;
        }
        if (!_isCurrent(epoch)) return;
        toolConversation.add({
          'role': 'assistant',
          'content': raw,
          'images': const <ChatImage>[],
        });
        toolConversation.add({
          'role': 'user',
          'content': resultBlock,
          'images': const <ChatImage>[],
        });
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
                '• 通过 su 启动 chroot（Root 仅用于最小挂载和 chroot 启动）；命令在 chroot 内以应用 UID 运行，不使用 Root 身份。',
              ),
              for (final mount in linuxChrootMounts) Text('• 挂载：$mount'),
              for (final reason in risk.reasons) Text('• 风险：$reason'),
              const Text('• 执行结果不会自动发送；完成后会另行展示接收方与完整内容，只有再次确认才会发送给在线模型。'),
              const Text('• 不挂载 Android 用户目录；chroot 不是安全沙箱。'),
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
    String resultBlock,
    Uri recipientUri,
  ) async {
    if (!mounted) return false;
    final recipient = recipientUri.host.isNotEmpty
        ? recipientUri.host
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
              Text('命令：${request.command}'),
              Text('工作目录：${request.workingDirectory}'),
              const SizedBox(height: 8),
              const Text('以下完整内容将发送给该模型服务：'),
              const SizedBox(height: 6),
              SelectableText(
                resultBlock,
                style: const TextStyle(fontFamily: 'monospace'),
              ),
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

  Future<String> _executeToolCommand(
    LinuxToolRequest request,
    ChatCancellation cancellation,
  ) async {
    final controller = widget.linuxTasks ?? LinuxTaskHub.instance.controller;
    if (controller.busy) {
      return buildLinuxToolResultMessage(
        status: 'error',
        message: '已有 Linux 任务在运行，请稍后重试',
        workingDirectory: request.workingDirectory,
      );
    }
    final completer = Completer<LinuxTask>();
    void listener() {
      final task = controller.current;
      if (task != null &&
          task.status != LinuxTaskStatus.running &&
          !completer.isCompleted) {
        completer.complete(task);
      }
    }

    controller.addListener(listener);
    try {
      await controller.run(
        command: request.command,
        workingDirectory: request.workingDirectory,
      );
      final task = await Future.any<LinuxTask?>([
        completer.future,
        cancellation.whenCancelled.then<LinuxTask?>((_) => null),
      ]);
      if (task == null) {
        unawaited(controller.cancel());
        throw const ChatRequestCancelled();
      }
      return buildLinuxToolResultFromTask(task);
    } on ChatRequestCancelled {
      rethrow;
    } on FormatException catch (error) {
      return buildLinuxToolResultMessage(
        status: 'error',
        message: error.message,
        workingDirectory: request.workingDirectory,
      );
    } on PlatformException catch (error) {
      return buildLinuxToolResultMessage(
        status: 'error',
        message: error.message ?? '无法启动 Linux 任务',
        workingDirectory: request.workingDirectory,
      );
    } on StateError catch (error) {
      return buildLinuxToolResultMessage(
        status: 'error',
        message: error.message,
        workingDirectory: request.workingDirectory,
      );
    } catch (_) {
      return buildLinuxToolResultMessage(
        status: 'error',
        message: '无法启动 Linux 任务',
        workingDirectory: request.workingDirectory,
      );
    } finally {
      controller.removeListener(listener);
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

  Future<void> _retryFailedAttempt() async {
    final attempt = _failedAttempt;
    if (attempt == null || _sending || _recognizing) return;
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
      setState(() {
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
      setState(() {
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
        content: const Text('将停止生成并删除本机保存的当前会话。人格、模型设置和输入草稿会保留，其他数据不受影响。'),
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

  Future<void> _pickImages() async {
    if (_sending) return;
    final epoch = _requestEpoch;
    try {
      final files = await _picker.pickMultiImage(
        imageQuality: 82,
        maxWidth: 1600,
        maxHeight: 1600,
      );
      for (final file in files) {
        final bytes = await file.readAsBytes();
        if (!_isCurrent(epoch) || _sending) return;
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
      if (mounted) _notice('无法打开图片选择器，请稍后重试');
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

  Widget _failedAttemptBubble() {
    final attempt = _failedAttempt!;
    final scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 340),
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
        decoration: BoxDecoration(
          color: scheme.errorContainer.withValues(alpha: .45),
          border: Border.all(color: scheme.error.withValues(alpha: .35)),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('请求未完成'),
            const SizedBox(height: 4),
            Text(attempt.error, style: TextStyle(color: scheme.error)),
            CallDetails(
              key: ObjectKey(attempt.trace),
              trace: attempt.trace,
              waiting: false,
              error: attempt.error,
              onRetry: _retryFailedAttempt,
            ),
          ],
        ),
      ),
    );
  }

  Widget _messageBubble(_ChatMessage message) {
    final scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: message.isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 340),
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
        decoration: BoxDecoration(
          color: message.isUser
              ? scheme.primaryContainer
              : scheme.surfaceContainerLow,
          border: Border.all(
            color: scheme.outlineVariant.withValues(alpha: .45),
          ),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (message.trace != null)
              CallDetails(
                key: ObjectKey(message.trace),
                trace: message.trace!,
                waiting: false,
                error: message.error,
                onRetry: message.error != null && _failedAttempt != null
                    ? _retryFailedAttempt
                    : null,
              ),
            if (message.images.isNotEmpty)
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final image in message.images)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.memory(
                        base64Decode(image.base64Data),
                        width: 88,
                        height: 88,
                        fit: BoxFit.cover,
                      ),
                    ),
                ],
              ),
            if (message.imageCount > 0 && message.images.isEmpty)
              Text(
                '图片未保存（${message.imageCount} 张）',
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            if (message.imageCount > 0 && message.images.isEmpty)
              Text('恢复的图片不会重新发送', style: Theme.of(context).textTheme.bodySmall),
            if (message.text.isNotEmpty) ...[
              if (message.imageCount > 0) const SizedBox(height: 7),
              SelectableText(message.text),
            ],
            if (message.interrupted) ...[
              const SizedBox(height: 6),
              Text(
                '回复中断',
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
              ),
            ],
            if (!message.isUser && message.text.trim().isNotEmpty)
              TextButton.icon(
                onPressed: _sending || _recognizing
                    ? null
                    : () {
                        if (identical(_speech.owner, message) &&
                            _speech.active) {
                          unawaited(_speech.stop());
                        } else {
                          unawaited(_speech.play(message, message.text));
                        }
                      },
                icon: Icon(
                  identical(_speech.owner, message) && _speech.active
                      ? Icons.stop_rounded
                      : Icons.volume_up_outlined,
                  size: 18,
                ),
                label: Text(
                  identical(_speech.owner, message) && _speech.active
                      ? (_speech.phase == SpeechPhase.speaking
                            ? '正在朗读 · 停止'
                            : '准备朗读 · 停止')
                      : '朗读',
                ),
              ),
          ],
        ),
      ),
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
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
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
                    itemBuilder: (_, index) {
                      if (index < _messages.length) {
                        return _messageBubble(_messages[index]);
                      }
                      if (_trace != null && _partial == null) {
                        return CallDetails(
                          key: ObjectKey(_trace),
                          trace: _trace!,
                          waiting: true,
                        );
                      }
                      return _failedAttemptBubble();
                    },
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
                      onPressed: _sending ? null : _pickImages,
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

class VoiceInfoScreen extends StatelessWidget {
  const VoiceInfoScreen({super.key});

  @override
  Widget build(BuildContext context) => const SettingsPageFrame(
    title: '语音输入与朗读',
    children: [
      SettingsGroup(
        title: '手动语音输入',
        icon: Icons.mic_none_rounded,
        children: [
          Text(
            '在聊天页点麦克风，每次确认后打开系统语音识别界面。系统服务可能联网；识别结果只追加到草稿，点发送才会发给已配置模型。取消不改变草稿。',
          ),
        ],
      ),
      SizedBox(height: 16),
      SettingsGroup(
        title: '手动离线朗读',
        icon: Icons.volume_up_outlined,
        children: [
          Text(
            '在已完成或中断的回复下点“朗读”，使用系统已安装的离线中文语音，语速为标准速度。没有可用语音时会提示，不会自动下载。系统引擎的实际可用性需要设备确认；网页版暂不支持。',
          ),
          SizedBox(height: 12),
          Text(
            '长回复按句末优先分段，每段完成后才继续。单条回复最多 60000 个 UTF-16 字符单位，超过会提示，内容不会被静默截断。发送、识别、清空会话、离开聊天页或应用进入后台时停止朗读。',
          ),
        ],
      ),
      SizedBox(height: 16),
      SettingsGroup(
        title: 'AI 语音对话',
        icon: Icons.phone_outlined,
        children: [
          Text(
            '主页顶栏电话按钮打开语音对话。点说话后使用系统识别（可能联网），确认识别结果再发送给当前模型并朗读完整回复；不包含输入框草稿或待发图片。这不是拨号或持续实时监听。',
          ),
          SizedBox(height: 12),
          Text(
            '免提/听筒会请求切换 Android 通信音频输出，不支持或被占用时提示失败。挂断、离开或后台会停止朗读并释放输出设置，不自动恢复。实际输出受设备和系统语音引擎限制，需要真机验证。',
          ),
        ],
      ),
      SizedBox(height: 16),
      SettingsGroup(
        title: '后台唤醒未实现',
        icon: Icons.privacy_tip_outlined,
        children: [Text('没有唤醒词、后台聆听或持续麦克风服务。应用不新增麦克风权限；系统识别服务自行处理它需要的权限。')],
      ),
    ],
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

class _OnboardingScreenState extends State<OnboardingScreen> {
  int _page = 0;

  static const _items = [
    (
      Icons.auto_awesome_rounded,
      '先认识龙骨',
      '龙骨的基础页面和设置都能离线打开。在线对话需要你自行填写模型服务地址、模型名和 API Key。',
    ),
    (
      Icons.face_6_outlined,
      '再设置陪伴方式',
      '你可以编辑龙骨的名字、性格、称呼和长期记忆。这些资料保存在本机，可随时修改或清空。',
    ),
    (
      Icons.shield_outlined,
      '权限在需要时再开启',
      '在设置的“权限管理”中开启悬浮窗权限，桌宠授权后默认显示；手动关闭会记住选择。语音输入每次确认后才打开系统识别界面，后台唤醒未实现。',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final item = _items[_page];
    final last = _page == _items.length - 1;
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Padding(
              padding: const EdgeInsets.all(26),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Spacer(),
                  Container(
                    width: 66,
                    height: 66,
                    decoration: BoxDecoration(
                      color: colors.primaryContainer,
                      borderRadius: BorderRadius.circular(22),
                    ),
                    child: _page == 0
                        ? const _DragonboneBrandMark(size: 66)
                        : Icon(
                            item.$1,
                            color: colors.onPrimaryContainer,
                            size: 31,
                          ),
                  ),
                  const SizedBox(height: 28),
                  Text(
                    '龙骨 · 初次设置',
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: colors.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    item.$2,
                    style: Theme.of(context).textTheme.headlineSmall
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    item.$3,
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      height: 1.55,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 26),
                  Row(
                    children: List.generate(
                      _items.length,
                      (index) => AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        width: index == _page ? 24 : 8,
                        height: 8,
                        margin: const EdgeInsets.only(right: 6),
                        decoration: BoxDecoration(
                          color: index == _page
                              ? colors.primary
                              : colors.outlineVariant,
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
                  const Spacer(),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () async {
                        if (last) {
                          await widget.onComplete();
                        } else {
                          setState(() => _page++);
                        }
                      },
                      child: Text(last ? '进入龙骨' : '继续'),
                    ),
                  ),
                  if (!last)
                    Align(
                      alignment: Alignment.center,
                      child: TextButton(
                        onPressed: widget.onComplete,
                        child: const Text('稍后再看'),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.themeMode,
    required this.onThemeModeChanged,
    this.sessionStore = const ChatSessionStore(),
  });

  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;
  final ChatSessionStore sessionStore;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  static const _petChannel = MethodChannel('com.longu.ll/pet');
  bool _petEnabled = false;
  String? _status;
  Uint8List? _petImage;
  String _petName = '龙骨';
  bool _refreshingPet = false;
  final _chat = GlobalKey<_ChatScreenState>();
  ModelProfile? _homeModel;
  final ValueNotifier<int> _petRevision = ValueNotifier(0);

  void _updatePet(VoidCallback update) {
    if (!mounted) return;
    update();
    _petRevision.value++;
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => SettingsScreen(
          themeMode: widget.themeMode,
          onThemeModeChanged: widget.onThemeModeChanged,
          onOpenSessions: () async {
            if (mounted) await _chat.currentState?._openSessionDetails();
          },
        ),
      ),
    );
    if (mounted) {
      await _chat.currentState?._refreshModel();
      await _refreshPet();
    }
  }

  final _drawers = GlobalKey<PanelSwipeState>();
  void _panel(bool details) {
    FocusScope.of(context).unfocus();
    _drawers.currentState?.open(details);
  }

  void _closePanel() => _drawers.currentState?.close();

  Future<void> _openLinuxSettings() async {
    _closePanel();
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const LinuxSettingsScreen()),
    );
  }

  Future<void> _openPermissions() async {
    _closePanel();
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const PermissionSettingsScreen()),
    );
  }

  Future<void> _onPanelAction(HomeAction action) async {
    switch (action) {
      case HomeAction.models:
        await _chat.currentState?._chooseModel();
      case HomeAction.settings:
        await _openSettings();
      case HomeAction.sessions:
        await _chat.currentState?._openSessionDetails();
      case HomeAction.newChat:
        await _chat.currentState?._confirmClear(newChat: true);
      case HomeAction.callOptions:
        await _chat.currentState?._callOptions();
      case HomeAction.permissions:
        await _openPermissions();
      case HomeAction.linux:
        await _openLinuxSettings();
      case HomeAction.petSettings:
        await _openPetSettings();
      case HomeAction.tasks:
        await _chat.currentState?._openTasks();
      case HomeAction.shortcuts:
        await _chat.currentState?._openShortcuts();
      case HomeAction.harness:
        await Navigator.of(context).push<void>(
          MaterialPageRoute<void>(builder: (_) => const HarnessHostsScreen()),
        );
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _petChannel.setMethodCallHandler((call) async {
      if (call.method == 'openChat') await _consumePetAction();
    });
    _refreshPet();
    WidgetsBinding.instance.addPostFrameCallback((_) => _consumePetAction());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // The permission page handles its own resume and checks the actual grant.
      if (ModalRoute.of(context)?.isCurrent == true) _refreshPet();
      _consumePetAction();
    }
  }

  Future<void> _consumePetAction() async {
    try {
      final action = await _petChannel.invokeMethod<String>(
        'consumePendingPetAction',
      );
      if (action == 'chat' &&
          mounted &&
          ModalRoute.of(context)?.isCurrent == true) {
        _chat.currentState?._focus.requestFocus();
      }
    } on MissingPluginException {
      // The Web preview has no Android overlay service.
    } on PlatformException {
      // A pending shortcut must not prevent the home screen from opening.
    }
  }

  void _applyPetState(Map<dynamic, dynamic> state) {
    if (!mounted) return;
    final pet = PetState.fromMap(state);
    final name = pet.petPack?['name'] as String?;
    _updatePet(() {
      _petEnabled = pet.enabled;
      _status = null;
      _petImage = pet.imageBytes;
      _petName = name == null || name.trim().isEmpty ? '龙骨' : name.trim();
    });
  }

  Future<void> _refreshPet() async {
    if (_refreshingPet) return;
    _refreshingPet = true;
    try {
      final preferences = await SharedPreferences.getInstance();
      var state = await _petChannel.invokeMapMethod<dynamic, dynamic>(
        'getPetState',
      );
      if (!mounted) return;
      if (state?['manuallyClosed'] == true) {
        await preferences.setBool('pet.autoShow', false);
      }
      if ((preferences.getBool('pet.autoShow') ?? true) &&
          state?['manuallyClosed'] != true &&
          state?['enabled'] != true) {
        final allowed = await _petChannel.invokeMethod<bool>('canDrawOverlays');
        if (!mounted) return;
        if (allowed == true) {
          await _petChannel.invokeMethod<bool>('startFloatingPet');
          state = await _petChannel.invokeMapMethod<dynamic, dynamic>(
            'getPetState',
          );
        }
      }
      if (state != null) _applyPetState(state);
    } on MissingPluginException {
      // Keep the default avatar in non-Android previews.
    } on PlatformException catch (error) {
      _updatePet(() => _status = error.message ?? '暂时无法读取桌宠状态');
    } finally {
      _refreshingPet = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _petChannel.setMethodCallHandler(null);
    _petRevision.dispose();
    super.dispose();
  }

  Future<void> _openPetSettings() async {
    _closePanel();
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const PetSettingsScreen()),
    );
    if (mounted) await _refreshPet();
  }

  @override
  Widget build(BuildContext context) => PanelSwipe(
    key: _drawers,
    model: _homeModel,
    onAction: _onPanelAction,
    sessionSnapshot: () => _chat.currentState?._sessionSnapshot,
    onSelectSession: (id) => _chat.currentState?._switchSession(id),
    chrootLoader: () => const LinuxBridge().getEnvironment(),
    onManageChroot: _openLinuxSettings,
    terminalCard: TerminalCard(onOpen: _openLinuxSettings),
    petCard: ValueListenableBuilder<int>(
      valueListenable: _petRevision,
      builder: (context, _, _) => _petCard(context),
    ),
    child: ChatScreen(
      key: _chat,
      sessionStore: widget.sessionStore,
      homePanel: _panel,
      closeHomePanel: _closePanel,
      onModelChanged: (profile) {
        if (mounted && _homeModel != profile) {
          setState(() => _homeModel = profile);
        }
      },
      callAvatar: ValueListenableBuilder<int>(
        valueListenable: _petRevision,
        builder: (context, _, _) =>
            _DragonboneAvatar(size: 104, imageBytes: _petImage),
      ),
    ),
  );

  Widget _petCard(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      key: const ValueKey('home-pet-settings'),
      color: colors.surfaceContainerHigh,
      elevation: 4,
      shadowColor: Colors.black26,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        leading: ExcludeSemantics(
          child: _DragonboneAvatar(size: 36, imageBytes: _petImage),
        ),
        title: const Text('悬浮桌宠', maxLines: 1),
        subtitle: Text(
          '$_petName · ${_status ?? (_petEnabled ? '桌面陪伴中' : '未显示')}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: _openPetSettings,
      ),
    );
  }
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.themeMode,
    required this.onThemeModeChanged,
    this.onOpenSessions,
  });

  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;
  final Future<void> Function()? onOpenSessions;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  String _modelStatus = '读取中';
  String _personaStatus = '读取中';
  String _sessionStatus = '读取中';
  bool _search = false;
  String _query = '';
  bool _matches(String value) => value.toLowerCase().contains(_query);

  @override
  void initState() {
    super.initState();
    _loadStatuses();
  }

  Future<void> _loadStatuses() async {
    final prefs = await SharedPreferences.getInstance();
    final profile = await ModelProfileStore(prefs).loadActiveProfile();
    final sessions = await const ChatSessionStore().load();
    if (!mounted) return;
    setState(() {
      _modelStatus = profile != null && profile.model.isNotEmpty
          ? profile.model
          : '未配置';
      _personaStatus =
          (prefs.getString('persona.name')?.isNotEmpty ?? false) ||
              (prefs.getString('persona.memory')?.isNotEmpty ?? false)
          ? '已设置'
          : '尚未设置';
      _sessionStatus = '${sessions.sessions.length} 个本地会话';
    });
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: settingsTheme(Theme.of(context)),
    child: Builder(
      builder: (context) {
        final colors = Theme.of(context).colorScheme;
        final showTheme = _matches('外观主题亮色暗色自动夜间');
        return Scaffold(
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
                  children: [
                    Row(
                      children: [
                        _SettingsHeaderButton(
                          icon: Icons.arrow_back_rounded,
                          tooltip: '返回',
                          onPressed: () => Navigator.of(context).maybePop(),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: !_search
                              ? Text(
                                  '设置',
                                  style: Theme.of(context)
                                      .textTheme
                                      .headlineMedium
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                )
                              : TextField(
                                  autofocus: true,
                                  decoration: const InputDecoration(
                                    hintText: '搜索设置',
                                    isDense: true,
                                    border: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                    contentPadding: EdgeInsets.symmetric(
                                      vertical: 8,
                                    ),
                                  ),
                                  onChanged: (value) => setState(
                                    () => _query = value.trim().toLowerCase(),
                                  ),
                                ),
                        ),
                        const SizedBox(width: 8),
                        _SettingsHeaderButton(
                          icon: _search
                              ? Icons.close_rounded
                              : Icons.search_rounded,
                          tooltip: _search ? '结束搜索' : '搜索设置',
                          onPressed: () => setState(() {
                            _search = !_search;
                            _query = '';
                          }),
                        ),
                      ],
                    ),
                    if (_query.isNotEmpty &&
                        ![
                          '外观主题亮色暗色自动夜间',
                          '在线模型我的模型自定义分组渠道默认模型服务密钥api key',
                          '人格与记忆名字称呼',
                          '会话与历史对话记忆独立模型',
                          '语音输入与朗读',
                          '悬浮桌宠宠物外观互动刷新帧率',
                          '权限管理悬浮窗 root / sui shizuku',
                          'linux 环境chroot',
                          '关于版本许可',
                        ].any(_matches))
                      const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text('没有匹配的设置', textAlign: TextAlign.center),
                      ),
                    _SettingsSection(
                      title: 'AI',
                      rows: [
                        if (_matches('在线模型我的模型自定义分组渠道默认模型服务密钥api key'))
                          _SettingsEntry(
                            icon: Icons.auto_awesome_rounded,
                            accent: colors.primary,
                            title: '模型',
                            status: _modelStatus,
                            onTap: () => _openDetail(context, '在线模型'),
                          ),
                        if (_matches('人格与记忆名字称呼'))
                          _SettingsEntry(
                            icon: Icons.face_6_outlined,
                            accent: colors.tertiary,
                            title: '人格与记忆',
                            status: _personaStatus,
                            onTap: () => _openDetail(context, '人格与记忆'),
                          ),
                        if (_matches('会话与历史对话记忆独立模型'))
                          _SettingsEntry(
                            icon: Icons.forum_outlined,
                            accent: colors.secondary,
                            title: '会话与历史',
                            status: _sessionStatus,
                            onTap: () async {
                              Navigator.pop(context);
                              await widget.onOpenSessions?.call();
                            },
                          ),
                      ],
                    ),
                    _SettingsSection(
                      title: '手机',
                      rows: [
                        if (_matches('权限管理悬浮窗 root / sui shizuku'))
                          _SettingsEntry(
                            icon: Icons.admin_panel_settings_outlined,
                            accent: colors.tertiary,
                            title: '权限管理',
                            status: '按需开启',
                            onTap: () => Navigator.of(context).push<void>(
                              MaterialPageRoute<void>(
                                builder: (_) =>
                                    const PermissionSettingsScreen(),
                              ),
                            ),
                          ),
                      ],
                    ),
                    _SettingsSection(
                      title: '外观与声音',
                      rows: [
                        if (_matches('悬浮桌宠宠物外观互动刷新帧率'))
                          _SettingsEntry(
                            icon: Icons.pets_rounded,
                            accent: colors.secondary,
                            title: '宠物',
                            status: '可设置',
                            onTap: () => Navigator.of(context).push<void>(
                              MaterialPageRoute<void>(
                                builder: (_) => const PetSettingsScreen(),
                              ),
                            ),
                          ),
                        if (_matches('语音输入与朗读'))
                          _SettingsEntry(
                            icon: Icons.mic_none_rounded,
                            accent: colors.primary,
                            title: '语音',
                            status: '手动使用',
                            onTap: () => Navigator.of(context).push<void>(
                              MaterialPageRoute<void>(
                                builder: (_) => const VoiceInfoScreen(),
                              ),
                            ),
                          ),
                      ],
                      footer: showTheme
                          ? _ThemeModeCard(
                              themeMode: widget.themeMode,
                              onChanged: widget.onThemeModeChanged,
                            )
                          : null,
                    ),
                    _SettingsSection(
                      title: '系统',
                      rows: [
                        if (_matches('linux 环境chroot'))
                          _SettingsEntry(
                            icon: Icons.terminal_rounded,
                            accent: colors.tertiary,
                            title: 'Linux 环境',
                            status: '可管理',
                            onTap: () => _openDetail(context, 'Linux 环境'),
                          ),
                        if (_matches('关于版本许可'))
                          _SettingsEntry(
                            icon: Icons.info_outline_rounded,
                            accent: colors.secondary,
                            title: '关于',
                            status: _appVersion,
                            onTap: () => _openDetail(context, '关于'),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    ),
  );

  Future<void> _openDetail(BuildContext context, String title) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => SettingsDetailScreen(title: title),
      ),
    );
    await _loadStatuses();
  }
}

class _ThemeModeCard extends StatefulWidget {
  const _ThemeModeCard({required this.themeMode, required this.onChanged});

  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onChanged;

  @override
  State<_ThemeModeCard> createState() => _ThemeModeCardState();
}

class _ThemeModeCardState extends State<_ThemeModeCard> {
  late ThemeMode _selected = widget.themeMode;

  @override
  void didUpdateWidget(covariant _ThemeModeCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _selected = widget.themeMode;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _SettingsIcon(
                icon: Icons.palette_outlined,
                color: colors.tertiary,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '主题',
                  style: Theme.of(context).textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            alignment: WrapAlignment.start,
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final item in const [
                (ThemeMode.system, '自动', Icons.settings_suggest_outlined),
                (ThemeMode.light, '亮色', Icons.light_mode_outlined),
                (ThemeMode.dark, '暗色', Icons.dark_mode_outlined),
              ])
                ChoiceChip(
                  side: BorderSide.none,
                  backgroundColor: colors.surfaceContainerLow,
                  selectedColor: colors.primaryContainer,
                  labelPadding: const EdgeInsets.symmetric(horizontal: 5),
                  avatar: Icon(item.$3, size: 18),
                  label: Text(item.$2),
                  selected: _selected == item.$1,
                  showCheckmark: false,
                  onSelected: (_) {
                    setState(() => _selected = item.$1);
                    widget.onChanged(item.$1);
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SettingsSection extends StatelessWidget {
  const _SettingsSection({
    required this.title,
    required this.rows,
    this.footer,
  });

  final String title;
  final List<_SettingsEntry> rows;
  final Widget? footer;

  @override
  Widget build(BuildContext context) => rows.isEmpty && footer == null
      ? const SizedBox.shrink()
      : Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 20, 8, 8),
              child: Text(
                title,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (var i = 0; i < rows.length; i++) ...[
                    if (i > 0)
                      const Divider(height: 1, indent: 62, endIndent: 14),
                    rows[i],
                  ],
                  if (footer != null) ...[
                    if (rows.isNotEmpty)
                      const Divider(height: 1, indent: 62, endIndent: 14),
                    footer!,
                  ],
                ],
              ),
            ),
          ],
        );
}

class _SettingsEntry extends StatelessWidget {
  const _SettingsEntry({
    required this.icon,
    required this.title,
    required this.onTap,
    this.status = '',
    this.accent,
  });

  final IconData icon;
  final String title;
  final String status;
  final VoidCallback onTap;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final accentColor = accent ?? colors.primary;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _SettingsIcon(icon: icon, color: accentColor),
              const SizedBox(width: 12),
              Expanded(
                flex: 3,
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              if (status.isNotEmpty) ...[
                const SizedBox(width: 8),
                Flexible(
                  flex: 2,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Text(
                      status,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
                      style: Theme.of(context).textTheme.labelSmall
                          ?.copyWith(color: colors.onSurfaceVariant),
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 4),
              Icon(Icons.chevron_right_rounded, color: colors.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

class _SettingsIcon extends StatelessWidget {
  const _SettingsIcon({required this.icon, required this.color});

  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 38,
    height: 38,
    decoration: BoxDecoration(
      color: color.withValues(alpha: .14),
      shape: BoxShape.circle,
    ),
    child: Icon(icon, color: color, size: 20),
  );
}

class _SettingsHeaderButton extends StatelessWidget {
  const _SettingsHeaderButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    onPressed: onPressed,
    icon: Icon(icon),
    style: IconButton.styleFrom(
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh,
      foregroundColor: Theme.of(context).colorScheme.onSurface,
      minimumSize: const Size(44, 44),
      padding: EdgeInsets.zero,
      shape: const CircleBorder(),
    ),
  );
}

class SettingsDetailScreen extends StatelessWidget {
  const SettingsDetailScreen({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    if (title == '在线模型') return const ModelSettingsScreen();
    if (title == '人格与记忆') return const PersonaSettingsScreen();
    if (title == 'Root / Sui') return const RootSettingsScreen();
    if (title == 'Linux 环境') return const LinuxSettingsScreen();
    final isAbout = title == '关于';
    return SettingsPageFrame(
      title: title,
      children: [
        SettingsGroup(
          title: isAbout ? '龙骨 · Dragonbone' : '$title尚未接入',
          icon: isAbout ? Icons.info_outline_rounded : Icons.tune_rounded,
          children: [
            Text(isAbout ? '独立的 Android 桌宠与 AI 助手。' : '该功能尚未启用；不会在后台索取相关权限。'),
          ],
        ),
        if (isAbout) ...[
          const SizedBox(height: 18),
          const _InfoCard(
            icon: Icons.tag_rounded,
            title: '版本',
            detail: '$_appVersion ($_appBuildNumber) · Android ARM64',
            tag: '阶段 D',
          ),
          const SizedBox(height: 10),
          const _InfoCard(
            icon: Icons.shield_outlined,
            title: '权限原则',
            detail: '在设置的权限管理中按需开启悬浮窗；其他权限按功能使用时处理',
            tag: '按需授权',
          ),
          const SizedBox(height: 10),
          const Text(
            '默认形象：DeepSeek 大肥鱼（社区二创）\n素材来源：1190fasheqi/dafeiyu-pet · MIT\n非 DeepSeek 官方产品或授权背书。',
          ),
          TextButton.icon(
            onPressed: () =>
                showLicensePage(context: context, applicationName: '龙骨'),
            icon: const Icon(Icons.description_outlined),
            label: const Text('开源许可'),
          ),
        ],
      ],
    );
  }
}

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

  void _openNewProfile({bool magpie = false}) {
    if (_busy) return;
    setState(() {
      _editingProfileId = 'channel-${DateTime.now().microsecondsSinceEpoch}';
      _provider.clear();
      _protocol = 'openai';
      _endpoint.clear();
      if (magpie) {
        _provider.text = 'Magpie 网关';
        _endpoint.text = 'http://127.0.0.1:3425/v1';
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
    setState(() => _saving = true);
    try {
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
                      label: Text(_saving ? '正在保存…' : '保存配置'),
                    ),
                  ),
                )
              : null,
        ),
      ),
    ),
  );

  Widget _buildEditor(BuildContext context) {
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
          '支持 OpenAI 兼容、Anthropic、Google Gemini 和 Ollama 协议。连接列表只验证服务端模型目录可达，不代表已验证对话推理。',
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
  final response = await http
      .get(uri, headers: headers)
      .timeout(const Duration(seconds: 15));
  return response.statusCode;
}

abstract interface class ApiKeyStore {
  Future<String?> read({String profileId = 'default'});
  Future<void> write(String value, {String profileId = 'default'});
  Future<void> delete({String profileId = 'default'});
}

class SecureApiKeyStore implements ApiKeyStore {
  const SecureApiKeyStore();

  static const _storage = FlutterSecureStorage();

  @override
  Future<String?> read({String profileId = 'default'}) async {
    final key = await _storage.read(key: 'model.apiKey.$profileId');
    if (key != null || profileId != 'default') return key;
    return _storage.read(key: 'model.apiKey');
  }

  @override
  Future<void> write(String value, {String profileId = 'default'}) =>
      _storage.write(key: 'model.apiKey.$profileId', value: value);

  @override
  Future<void> delete({String profileId = 'default'}) async {
    await _storage.delete(key: 'model.apiKey.$profileId');
    if (profileId == 'default') {
      await _storage.delete(key: 'model.apiKey');
    }
  }
}

class PersonaSettingsScreen extends StatefulWidget {
  const PersonaSettingsScreen({super.key});

  @override
  State<PersonaSettingsScreen> createState() => _PersonaSettingsScreenState();
}

class _PersonaSettingsScreenState extends State<PersonaSettingsScreen> {
  final _name = TextEditingController();
  final _personality = TextEditingController();
  final _address = TextEditingController();
  final _memory = TextEditingController();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _name.text = prefs.getString('persona.name') ?? '龙骨';
      _personality.text = prefs.getString('persona.personality') ?? '';
      _address.text = prefs.getString('persona.address') ?? '';
      _memory.text = prefs.getString('persona.memory') ?? '';
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('persona.name', _name.text.trim());
    await prefs.setString('persona.personality', _personality.text.trim());
    await prefs.setString('persona.address', _address.text.trim());
    await prefs.setString('persona.memory', _memory.text.trim());
    if (mounted) {
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('人格与记忆已保存在本机')));
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _personality.dispose();
    _address.dispose();
    _memory.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SettingsPageFrame(
    title: '人格与记忆',
    bottomNavigationBar: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
        child: FilledButton.icon(
          onPressed: _saving ? null : _save,
          icon: const Icon(Icons.save_outlined),
          label: Text(_saving ? '正在保存…' : '保存人格与记忆'),
        ),
      ),
    ),
    children: [
      const _FormIntro(
        icon: Icons.face_6_outlined,
        title: '定义你熟悉的龙骨',
        detail: '以下资料仅保存在这台设备。你可以留空，也可以随时回来修改。',
      ),
      const SizedBox(height: 18),
      SettingsGroup(
        title: '人格资料',
        icon: Icons.badge_outlined,
        children: [
          TextField(
            controller: _name,
            decoration: const InputDecoration(labelText: '名字'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _personality,
            minLines: 2,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: '性格与表达方式',
              hintText: '例如：温柔、直接，喜欢用简短的句子',
              hintMaxLines: 3,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _address,
            decoration: const InputDecoration(
              labelText: '对你的称呼',
              hintText: '例如：小伙伴',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _memory,
            minLines: 3,
            maxLines: 8,
            decoration: const InputDecoration(
              labelText: '长期记忆',
              hintText: '记录希望龙骨记住的偏好或背景',
              alignLabelWithHint: true,
              hintMaxLines: 3,
            ),
          ),
        ],
      ),
    ],
  );
}

class _FormIntro extends StatelessWidget {
  const _FormIntro({
    required this.icon,
    required this.title,
    required this.detail,
  });

  final IconData icon;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(24),
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 5),
              Text(
                detail,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(height: 1.45),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _DragonboneBrandMark extends StatelessWidget {
  const _DragonboneBrandMark({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(size / 4),
    child: Image.asset(
      _dragonboneBrandImage,
      width: size,
      height: size,
      excludeFromSemantics: true,
    ),
  );
}

class _DragonboneAvatar extends StatelessWidget {
  const _DragonboneAvatar({required this.size, this.imageBytes});

  final double size;
  final Uint8List? imageBytes;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(34),
      boxShadow: const [
        BoxShadow(
          color: Color(0x183D4C75),
          blurRadius: 20,
          offset: Offset(0, 7),
        ),
      ],
    ),
    clipBehavior: Clip.antiAlias,
    child: imageBytes == null
        ? Image.asset('assets/pets/dafeiyu/front.png', fit: BoxFit.contain)
        : Image.memory(
            imageBytes!,
            fit: BoxFit.contain,
            errorBuilder: (_, error, stack) =>
                Image.asset('assets/pets/dafeiyu/front.png'),
          ),
  );
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({
    required this.icon,
    required this.title,
    required this.detail,
    required this.tag,
  });

  final IconData icon;
  final String title;
  final String detail;
  final String tag;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(24),
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primaryContainer,
            shape: BoxShape.circle,
            border: Border.all(
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
          child: Icon(
            icon,
            color: Theme.of(context).colorScheme.onPrimaryContainer,
            size: 21,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 5),
              Wrap(
                children: [
                  Text(
                    tag,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                detail,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  height: 1.4,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
