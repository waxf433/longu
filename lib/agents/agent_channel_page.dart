import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'agent_channels.dart';
import '../models/model_groups.dart';
import '../models/model_profile_store.dart';
import '../settings/settings_ui.dart';

typedef AgentSetup = ({AgentSlot? slot, bool bridge});

class AgentChannelPage extends StatefulWidget {
  const AgentChannelPage({
    super.key,
    required this.profiles,
    required this.routes,
  });

  final List<ModelProfile> profiles;
  final Map<AgentSlot, ModelProfile> routes;

  @override
  State<AgentChannelPage> createState() => _AgentChannelPageState();
}

class _AgentChannelPageState extends State<AgentChannelPage> {
  late final _routes = {...widget.routes};
  bool _busy = false;

  Future<void> _openDsh() async {
    try {
      await const MethodChannel('com.longu.ll/harness')
          .invokeMethod<void>('models');
    } on PlatformException {
      _notice('无法打开 DSH 的模型页，请检查 DSH Go 是否已安装。');
    } on MissingPluginException {
      _notice('请在 Android 版龙骨中打开。');
    }
  }

  void _notice(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _choose(AgentSlot slot) async {
    final selected = _routes[slot];
    final options = [
      for (final p in widget.profiles)
        if (p.id != AgentSlot.bridgeId)
          for (final model in p.availableModels) p.copyWith(model: model),
    ];
    final choice = await showModalBottomSheet<Object>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheet) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheet).height * .78,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              Text(slot.label, style: Theme.of(sheet).textTheme.titleLarge),
              const SizedBox(height: 8),
              const Text('选择 API 渠道时，由龙骨直接调用所选模型，不会启动同名外部程序。'),
              if (slot.cli != null) ...[
                const SizedBox(height: 12),
                ListTile(
                  key: const ValueKey('agent-use-cli'),
                  leading: const Icon(Icons.terminal_rounded),
                  title: const Text('使用本机 CLI · 官方登录'),
                  subtitle: const Text('在终端登录，通过本机桥配对；不会读取账号凭据'),
                  onTap: () => Navigator.pop(sheet, (slot: slot, bridge: true)),
                ),
              ],
              ListTile(
                key: const ValueKey('agent-new-api'),
                leading: const Icon(Icons.add_circle_outline),
                title: Text(switch (slot) {
                  AgentSlot.codex => '新建 OpenAI Responses 渠道',
                  AgentSlot.gemini => '新建 Google Gemini 渠道',
                  AgentSlot.claude => '新建 Anthropic 渠道',
                  _ => '新建 API 渠道',
                }),
                onTap: () => Navigator.pop(sheet, (slot: slot, bridge: false)),
              ),
              if (options.isNotEmpty) const Divider(),
              for (final p in options)
                ListTile(
                  leading: Icon(
                    selected?.id == p.id && selected?.model == p.model
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                  ),
                  title: Text(
                    p.model,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${p.label} · ${modelProtocolLabel(p.protocol)} · ${Uri.tryParse(p.endpoint)?.host ?? ''}',
                  ),
                  onTap: () => Navigator.pop(sheet, p),
                ),
              if (selected != null)
                TextButton.icon(
                  onPressed: () => Navigator.pop(sheet, false),
                  icon: const Icon(Icons.link_off_rounded),
                  label: const Text('解除关联，保留渠道'),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice is AgentSetup) {
      Navigator.pop(context, choice);
      return;
    }
    setState(() => _busy = true);
    try {
      final model = choice == false ? null : choice as ModelProfile;
      await slot.bind(model);
      if (!mounted) return;
      setState(() {
        if (model == null) {
          _routes.remove(slot);
        } else {
          _routes[slot] = model;
        }
      });
    } catch (_) {
      _notice('未能保存关联，请重新打开模型渠道确认。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    const icons = [
      Icons.auto_awesome,
      Icons.code,
      Icons.rocket_launch_outlined,
      Icons.functions,
      Icons.diamond_outlined,
      Icons.terminal,
      Icons.hub_outlined,
    ];
    return Scaffold(
      appBar: AppBar(),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 28),
          children: [
            Text(
              '模型渠道',
              style: theme.textTheme.headlineLarge?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Key 只填一次，能用它的 Agent 共用',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 24),
            SettingsGroup(
              title: 'API 渠道',
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.add_circle_outline_rounded),
                  title: const Text('添加渠道'),
                  subtitle: const Text('填一个服务商的 Key，或自己的地址和 Key'),
                  onTap: _busy
                      ? null
                      : () => Navigator.pop<AgentSetup>(context, (
                          slot: null,
                          bridge: false,
                        )),
                ),
              ],
            ),
            const SizedBox(height: 16),
            SettingsGroup(
              title: '各 Agent 走哪条路',
              children: [
                for (final slot in AgentSlot.values) ...[
                  ListTile(
                    key: ValueKey('agent-route-${slot.name}'),
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(
                      radius: 18,
                      backgroundColor: [
                        colors.primaryContainer,
                        colors.secondaryContainer,
                        colors.tertiaryContainer,
                      ][slot.index % 3],
                      foregroundColor: colors.onSurface,
                      child: Icon(icons[slot.index], size: 19),
                    ),
                    title: Text(slot.label),
                    subtitle: Text(
                      switch (_routes[slot]) {
                        null => '未配置',
                        final p when p.id == AgentSlot.bridgeId =>
                          '本机 CLI · 已配对，登录由终端管理',
                        final p => 'API · ${p.label} · ${p.model}',
                      },
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: _busy ? null : () => _choose(slot),
                  ),
                  const Divider(height: 1),
                ],
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const CircleAvatar(
                    radius: 18,
                    child: Icon(Icons.open_in_new_rounded, size: 18),
                  ),
                  title: const Text('DSH'),
                  subtitle: const Text('打开 DSH 自己的渠道和订阅'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: _busy ? null : _openDsh,
                ),
              ],
            ),
            const SizedBox(height: 14),
            const Text('在聊天顶栏的「子代理」中选择已关联的 Agent。配置路由不会把 Key 交给别的应用。'),
          ],
        ),
      ),
    );
  }
}
