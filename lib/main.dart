import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void main() => runApp(const DragonboneApp());

class DragonboneApp extends StatelessWidget {
  const DragonboneApp({super.key});

  @override
  Widget build(BuildContext context) {
    const ink = Color(0xFF202431);
    const blue = Color(0xFF5577E8);
    return MaterialApp(
      title: '龙骨',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: blue,
          brightness: Brightness.light,
          surface: const Color(0xFFF5F6FA),
        ),
        scaffoldBackgroundColor: const Color(0xFFF5F6FA),
        textTheme: ThemeData.light().textTheme.apply(bodyColor: ink),
      ),
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const _petChannel = MethodChannel('app.dragonbone/pet');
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
                    color: const Color(0xFF7A8190),
                  ),
                ),
                const SizedBox(height: 20),
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFFEDEBFF), Color(0xFFEAF3FF)],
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
                                    color: const Color(0xFF687184),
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
                    color: const Color(0xFF969BA7),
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
      color: Colors.white,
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

class _DragonboneAvatar extends StatelessWidget {
  const _DragonboneAvatar({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: Colors.white,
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
