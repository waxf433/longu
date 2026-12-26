part of '../main.dart';

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, required this.onComplete});

  final Future<void> Function() onComplete;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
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
