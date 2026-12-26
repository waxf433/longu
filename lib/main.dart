import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'agents/agent_channel_page.dart';
import 'agents/agent_channels.dart';
import 'agents/agent_team.dart';
import 'chat/builtin_island.dart';
import 'chat/call_options.dart';
import 'chat/chat_bubbles.dart';
import 'chat/chat_call_ui.dart';
import 'chat/chat_client.dart';
import 'chat/chat_history_store.dart';
import 'chat/chat_session_store.dart';
import 'extensions/harness_hosts.dart';
import 'extensions/shortcut_plugins.dart';
import 'home/home_panels.dart';
import 'home/status_cards_screen.dart';
import 'linux/linux_agent_tools.dart';
import 'linux/linux_environment.dart';
import 'linux/linux_settings.dart';
import 'linux/linux_tasks.dart';
import 'models/api_key_store.dart';
import 'models/model_catalog.dart';
import 'models/model_groups.dart';
import 'models/model_profile_store.dart';
import 'models/model_routes.dart';
import 'pet/pet_settings.dart';
import 'settings/permission_settings.dart';
import 'settings/root_settings.dart';
import 'settings/settings_ui.dart';
import 'tasks/task_activity.dart';
import 'voice/voice_call.dart';
import 'voice/voice_controller.dart';

export 'chat/chat_client.dart';
export 'models/api_key_store.dart';

part 'app/onboarding_screen.dart';
part 'app/shared_widgets.dart';
part 'chat/chat_screen.dart';
part 'home/home_screen.dart';
part 'models/model_settings_screen.dart';
part 'settings/persona_settings_screen.dart';
part 'settings/settings_screen.dart';
part 'voice/voice_info_screen.dart';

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
