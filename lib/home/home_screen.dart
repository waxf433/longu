part of '../main.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.themeMode,
    required this.onThemeModeChanged,
    this.sessionStore = const ChatSessionStore(),
    this.pickImages,
  });

  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;
  final ChatSessionStore sessionStore;
  final Future<List<XFile>> Function()? pickImages;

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
      case HomeAction.statusCards:
        await Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => StatusCardsScreen(
              profileLoader: () async {
                // 检查前重新解析会话绑定，不能把失效的渠道替换成全局默认。
                final chat = _chat.currentState;
                final session = chat?._sessionSnapshot?.current;
                if (chat == null || session == null) return null;
                return chat._profileForSession(session);
              },
              onManageModels: () => _chat.currentState?._manageModels(),
              onManageLinux: _openLinuxSettings,
              petCard: _livePetCard(),
            ),
          ),
        );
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
      case HomeAction.agents:
        await _chat.currentState?._openTeam();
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
    petCard: _livePetCard(),
    child: ChatScreen(
      key: _chat,
      sessionStore: widget.sessionStore,
      pickImages: widget.pickImages,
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

  Widget _livePetCard() => ValueListenableBuilder<int>(
    valueListenable: _petRevision,
    builder: (context, _, _) => _petCard(context),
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
