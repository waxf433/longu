import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() => runApp(const DragonboneApp());

class DragonboneApp extends StatefulWidget {
  const DragonboneApp({super.key});

  @override
  State<DragonboneApp> createState() => _DragonboneAppState();
}

class _DragonboneAppState extends State<DragonboneApp> {
  ThemeMode _themeMode = ThemeMode.system;

  @override
  void initState() {
    super.initState();
    _restoreThemeMode();
  }

  Future<void> _restoreThemeMode() async {
    final preferences = await SharedPreferences.getInstance();
    final saved = preferences.getString('themeMode');
    if (!mounted || saved == null) return;
    setState(() {
      _themeMode = ThemeMode.values.firstWhere(
        (mode) => mode.name == saved,
        orElse: () => ThemeMode.system,
      );
    });
  }

  Future<void> _setThemeMode(ThemeMode mode) async {
    setState(() => _themeMode = mode);
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString('themeMode', mode.name);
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
        surface: light ? const Color(0xFFF5F6FA) : const Color(0xFF151923),
      ),
      scaffoldBackgroundColor: light
          ? const Color(0xFFF5F6FA)
          : const Color(0xFF151923),
      textTheme: base.textTheme.apply(
        bodyColor: light ? const Color(0xFF202431) : const Color(0xFFF1F2F7),
        displayColor: light ? const Color(0xFF202431) : const Color(0xFFF1F2F7),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: '龙骨',
    debugShowCheckedModeBanner: false,
    themeMode: _themeMode,
    theme: _buildTheme(Brightness.light),
    darkTheme: _buildTheme(Brightness.dark),
    home: HomeScreen(themeMode: _themeMode, onThemeModeChanged: _setThemeMode),
  );
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.themeMode,
    required this.onThemeModeChanged,
  });

  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const _petChannel = MethodChannel('com.longu.ll/pet');
  bool _petEnabled = false;
  bool _busy = false;
  String? _status;

  Future<void> _togglePet() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      if (_petEnabled) {
        await _petChannel.invokeMethod<void>('stopFloatingPet');
        if (mounted) setState(() => _petEnabled = false);
      } else {
        final started = await _petChannel.invokeMethod<bool>(
          'startFloatingPet',
        );
        if (mounted && started == true) {
          setState(() => _petEnabled = true);
        } else if (mounted) {
          setState(() => _status = '请在系统页面允许“显示在其他应用上层”，再回来启用。');
        }
      }
    } on MissingPluginException {
      if (mounted) setState(() => _status = '当前是预览环境；悬浮桌宠需要在 Android 应用中运行。');
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() => _status = error.message ?? '悬浮桌宠启动失败，请检查系统授权。');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 30),
              children: [
                Row(
                  children: [
                    Text(
                      '龙骨',
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.6,
                      ),
                    ),
                    const Spacer(),
                    const _StatusPill(
                      label: '本机运行',
                      icon: Icons.phone_android_rounded,
                    ),
                    const SizedBox(width: 9),
                    _GlassSettingsButton(
                      onTap: () {
                        Navigator.of(context).push<void>(
                          MaterialPageRoute<void>(
                            builder: (_) => SettingsScreen(
                              themeMode: widget.themeMode,
                              onThemeModeChanged: widget.onThemeModeChanged,
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 22),
                Text(
                  '你好，今天也在这里陪你。',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  '你的私人 AI 桌宠',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 20),
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: dark
                          ? const [Color(0xFF292D48), Color(0xFF202B3A)]
                          : const [Color(0xFFEDEBFF), Color(0xFFEAF3FF)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(30),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x105A6EAE),
                        blurRadius: 24,
                        offset: Offset(0, 10),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const _StatusPill(
                                  label: '桌宠',
                                  icon: Icons.auto_awesome_rounded,
                                ),
                                const SizedBox(height: 14),
                                Text(
                                  '龙骨',
                                  style: theme.textTheme.headlineMedium
                                      ?.copyWith(fontWeight: FontWeight.w800),
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  _petEnabled ? '已经来到桌面啦' : '安静待命，等你唤醒',
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          const _DragonboneAvatar(size: 112),
                        ],
                      ),
                      const SizedBox(height: 20),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: _busy ? null : _togglePet,
                          icon: Icon(
                            _petEnabled
                                ? Icons.visibility_off_rounded
                                : Icons.open_in_new_rounded,
                          ),
                          label: Text(
                            _busy
                                ? '正在处理…'
                                : _petEnabled
                                ? '关闭悬浮桌宠'
                                : '启用悬浮桌宠',
                          ),
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF5476E8),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 15),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(17),
                            ),
                          ),
                        ),
                      ),
                      if (_status != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _status!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: const Color(0xFF7B5134),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 22),
                Text(
                  '能力状态',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 12),
                const _InfoCard(
                  icon: Icons.mic_none_rounded,
                  title: '语音唤醒',
                  detail: '尚未启用麦克风服务',
                  tag: '后续开放',
                ),
                const SizedBox(height: 10),
                const _InfoCard(
                  icon: Icons.terminal_rounded,
                  title: 'Linux 环境',
                  detail: '本机 chroot 与 Git 工具尚未连接',
                  tag: '未连接',
                ),
                const SizedBox(height: 10),
                const _InfoCard(
                  icon: Icons.shield_outlined,
                  title: 'Root / Sui',
                  detail: '系统工具按操作逐次授权',
                  tag: '未授权',
                ),
                const SizedBox(height: 18),
                Text(
                  '原创轻柔卡片风格 · 灵感来自 ColorOS 的清晰层级',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.label, required this.icon});

  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(18),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: const Color(0xFF52786B)),
        const SizedBox(width: 5),
        Text(label, style: Theme.of(context).textTheme.labelMedium),
      ],
    ),
  );
}

class _GlassSettingsButton extends StatelessWidget {
  const _GlassSettingsButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: '设置',
    child: ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        child: Material(
          color: Colors.white.withValues(alpha: 0.56),
          child: InkWell(
            onTap: onTap,
            child: Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xBFFFFFFF), Color(0x70E9EEFF)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                border: Border.all(color: Colors.white.withValues(alpha: 0.8)),
                borderRadius: BorderRadius.circular(16),
              ),
              child: const Icon(
                Icons.tune_rounded,
                color: Color(0xFF4F66A8),
                size: 21,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({
    super.key,
    required this.themeMode,
    required this.onThemeModeChanged,
  });

  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('设置'),
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
    ),
    body: SafeArea(
      top: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
            children: [
              Text(
                '把龙骨调成你喜欢的样子',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 20),
              _ThemeModeCard(
                themeMode: themeMode,
                onChanged: onThemeModeChanged,
              ),
              const SizedBox(height: 20),
              _SettingsSection(
                title: 'AI 与个性',
                rows: [
                  _SettingsEntry(
                    icon: Icons.auto_awesome_rounded,
                    title: '在线模型',
                    subtitle: '服务地址、模型名称与密钥',
                    status: '未配置',
                    onTap: () => _openDetail(context, '在线模型'),
                  ),
                  _SettingsEntry(
                    icon: Icons.face_6_outlined,
                    title: '人格与记忆',
                    subtitle: '名字、性格、称呼与长期记忆',
                    status: '尚未设置',
                    onTap: () => _openDetail(context, '人格与记忆'),
                  ),
                ],
              ),
              const SizedBox(height: 15),
              _SettingsSection(
                title: '桌宠与语音',
                rows: [
                  _SettingsEntry(
                    icon: Icons.mic_none_rounded,
                    title: '语音唤醒',
                    subtitle: '唤醒词与后台聆听',
                    status: '未开启',
                    onTap: () => _openDetail(context, '语音唤醒'),
                  ),
                  _SettingsEntry(
                    icon: Icons.pets_rounded,
                    title: '悬浮桌宠',
                    subtitle: '显示权限、大小与位置',
                    status: '可设置',
                    onTap: () => _openDetail(context, '悬浮桌宠'),
                  ),
                ],
              ),
              const SizedBox(height: 15),
              _SettingsSection(
                title: '手机与环境',
                rows: [
                  _SettingsEntry(
                    icon: Icons.shield_outlined,
                    title: 'Root / Sui',
                    subtitle: '查看身份与授权状态',
                    status: '未连接',
                    onTap: () => _openDetail(context, 'Root / Sui'),
                  ),
                  _SettingsEntry(
                    icon: Icons.terminal_rounded,
                    title: 'Linux 环境',
                    subtitle: '本机 chroot 与手动挂载目录',
                    status: '未安装',
                    onTap: () => _openDetail(context, 'Linux 环境'),
                  ),
                ],
              ),
              const SizedBox(height: 15),
              _SettingsSection(
                title: '其他',
                rows: [
                  _SettingsEntry(
                    icon: Icons.info_outline_rounded,
                    title: '关于',
                    subtitle: '版本、许可与项目信息',
                    status: '1.0.0',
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

  void _openDetail(BuildContext context, String title) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => SettingsDetailScreen(title: title),
      ),
    );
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
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(23),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: const Color(0xFFEEF1FF),
                borderRadius: BorderRadius.circular(13),
              ),
              child: const Icon(
                Icons.brightness_6_rounded,
                color: Color(0xFF5577E8),
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '亮色与暗色',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                Text(
                  '外观模式',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 14),
        SegmentedButton<ThemeMode>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(
              value: ThemeMode.system,
              label: Text('自动'),
              icon: Icon(Icons.settings_suggest_outlined),
            ),
            ButtonSegment(
              value: ThemeMode.light,
              label: Text('亮色'),
              icon: Icon(Icons.light_mode_outlined),
            ),
            ButtonSegment(
              value: ThemeMode.dark,
              label: Text('暗色'),
              icon: Icon(Icons.dark_mode_outlined),
            ),
          ],
          selected: {_selected},
          onSelectionChanged: (selection) {
            final mode = selection.first;
            setState(() => _selected = mode);
            widget.onChanged(mode);
          },
        ),
      ],
    ),
  );
}

class _SettingsSection extends StatelessWidget {
  const _SettingsSection({required this.title, required this.rows});

  final String title;
  final List<_SettingsEntry> rows;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 8),
        child: Text(
          title,
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
            color: const Color(0xFF778093),
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      Container(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(23),
        ),
        child: Column(
          children: [
            for (var i = 0; i < rows.length; i++) ...[
              rows[i],
              if (i != rows.length - 1)
                const Padding(
                  padding: EdgeInsets.only(left: 58),
                  child: Divider(height: 1, color: Color(0xFFF0F1F5)),
                ),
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
    required this.subtitle,
    required this.status,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String status;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    child: ListTile(
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
      leading: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: const Color(0xFFEEF1FF),
          borderRadius: BorderRadius.circular(13),
        ),
        child: Icon(icon, color: const Color(0xFF5577E8), size: 20),
      ),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(subtitle),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            status,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 5),
          const Icon(Icons.chevron_right_rounded, color: Color(0xFFA0A6B2)),
        ],
      ),
    ),
  );
}

class SettingsDetailScreen extends StatelessWidget {
  const SettingsDetailScreen({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final isModel = title == '在线模型';
    final isAbout = title == '关于';
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: dark
                      ? const [Color(0xFF292D48), Color(0xFF202B3A)]
                      : const [Color(0xFFEDEBFF), Color(0xFFEAF3FF)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(26),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    isModel
                        ? Icons.auto_awesome_rounded
                        : isAbout
                        ? Icons.info_outline_rounded
                        : Icons.tune_rounded,
                    color: const Color(0xFF5577E8),
                    size: 25,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    isModel
                        ? '在线模型尚未配置'
                        : isAbout
                        ? '龙骨 · Dragonbone'
                        : '$title尚未接入',
                    style: Theme.of(context).textTheme.titleLarge
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    isModel
                        ? '后续可设置 OpenAI 兼容服务地址和模型名称。API Key 会单独加密保存，不写入普通设置。'
                        : isAbout
                        ? '独立的 Android 桌宠与语音 AI 助手。'
                        : '这是首阶段的界面占位；对应功能尚未启用。',
                    style: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(color: const Color(0xFF697286), height: 1.5),
                  ),
                ],
              ),
            ),
            if (isModel) ...[
              const SizedBox(height: 18),
              const _InfoCard(
                icon: Icons.link_rounded,
                title: '服务地址',
                detail: '尚未配置',
                tag: '未配置',
              ),
              const SizedBox(height: 10),
              const _InfoCard(
                icon: Icons.model_training_outlined,
                title: '模型名称',
                detail: '尚未配置',
                tag: '未配置',
              ),
              const SizedBox(height: 10),
              const _InfoCard(
                icon: Icons.key_outlined,
                title: 'API Key',
                detail: '安全存储尚未接入；当前不会收集密钥。',
                tag: '未保存',
              ),
            ] else if (isAbout) ...[
              const SizedBox(height: 18),
              const _InfoCard(
                icon: Icons.tag_rounded,
                title: '版本',
                detail: '1.0.0 · Android ARM64',
                tag: '阶段 A',
              ),
              const SizedBox(height: 10),
              const _InfoCard(
                icon: Icons.shield_outlined,
                title: '权限原则',
                detail: 'Root 与系统操作逐次展示并确认。',
                tag: '本机控制',
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _DragonboneAvatar extends StatelessWidget {
  const _DragonboneAvatar({required this.size});

  final double size;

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
    child: Image.asset('assets/images/dragonbone_icon.jpg', fit: BoxFit.cover),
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
      color: Colors.white,
      borderRadius: BorderRadius.circular(23),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: const Color(0xFFEEF1FF),
            borderRadius: BorderRadius.circular(13),
          ),
          child: Icon(icon, color: const Color(0xFF5577E8), size: 21),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  Text(
                    tag,
                    style: Theme.of(context).textTheme.labelSmall
                        ?.copyWith(color: const Color(0xFF68746C)),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                detail,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(height: 1.4, color: const Color(0xFF68746C)),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
