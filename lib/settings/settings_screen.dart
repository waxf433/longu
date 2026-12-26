part of '../main.dart';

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
