import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../linux/linux_environment.dart';
import '../linux/terminal_card.dart';
import '../settings/settings_ui.dart';
import 'runtime_dashboard.dart';

/// 只有用户主动打开此页才挂载监测器和终端，普通会话导航不读取运行指标。
class StatusCardsScreen extends StatefulWidget {
  const StatusCardsScreen({
    super.key,
    required this.profileLoader,
    required this.onManageModels,
    required this.onManageLinux,
    required this.petCard,
  });

  final DashboardProfileLoader profileLoader;
  final VoidCallback onManageModels;
  final VoidCallback onManageLinux;
  final Widget petCard;

  @override
  State<StatusCardsScreen> createState() => _StatusCardsScreenState();
}

class _StatusCardsScreenState extends State<StatusCardsScreen> {
  static const _key = 'home.visibleCards.v2';
  static const _legacyKey = 'home.visibleCards.v1';
  List<DashboardCard>? _cards;
  bool _saving = false;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    List<DashboardCard> cards = const [
      DashboardCard.model,
      DashboardCard.runtime,
      DashboardCard.chroot,
      DashboardCard.terminal,
      DashboardCard.pet,
    ];
    try {
      final prefs = await SharedPreferences.getInstance();
      final names =
          prefs.getStringList(_key) ?? prefs.getStringList(_legacyKey);
      if (names != null) {
        cards = names
            .map(
              (name) =>
                  DashboardCard.values.where((c) => c.name == name).firstOrNull,
            )
            .whereType<DashboardCard>()
            .toSet()
            .toList();
        if (prefs.getStringList(_key) == null &&
            !cards.contains(DashboardCard.pet)) {
          cards.add(DashboardCard.pet);
        }
      }
    } catch (_) {
      /* Use defaults if preferences are temporarily unavailable. */
    }
    if (mounted) setState(() => _cards = cards);
  }

  Future<void> _save(List<DashboardCard> cards) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final ok = await (await SharedPreferences.getInstance()).setStringList(
        _key,
        cards.map((c) => c.name).toList(),
      );
      if (!ok) throw StateError('Save failed');
      if (mounted) setState(() => _cards = cards);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('卡片布局暂时无法保存')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _manage() async {
    final selected = [..._cards!];
    final result = await showModalBottomSheet<List<DashboardCard>>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('管理卡片', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                for (final card in DashboardCard.values)
                  CheckboxListTile(
                    secondary: Icon(card.icon),
                    title: Text(card.label),
                    checkboxShape: const CircleBorder(),
                    value: selected.contains(card),
                    onChanged: (value) => update(() {
                      if (value == true) {
                        selected.add(card);
                      } else {
                        selected.remove(card);
                      }
                    }),
                  ),
                const SizedBox(height: 10),
                FilledButton(
                  onPressed: () => Navigator.pop(context, selected),
                  child: const Text('保存布局'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (mounted && result != null) await _save(result);
  }

  @override
  Widget build(BuildContext context) {
    final cards = _cards;
    return SettingsPageFrame(
      title: '状态卡片',
      children: [
        if (cards == null)
          const Center(child: CircularProgressIndicator())
        else ...[
          OutlinedButton.icon(
            onPressed: _saving ? null : _manage,
            icon: const Icon(Icons.dashboard_customize_outlined),
            label: const Text('添加或管理卡片'),
          ),
          const SizedBox(height: 12),
          if (cards.isEmpty)
            const Text('暂无状态卡片，可在上方添加。', textAlign: TextAlign.center)
          else
            RuntimeDashboard(
              cards: cards,
              petCard: widget.petCard,
              profileLoader: widget.profileLoader,
              onManageModels: widget.onManageModels,
              chrootLoader: const LinuxBridge().getEnvironment,
              onManageChroot: widget.onManageLinux,
              terminalCard: TerminalCard(onOpen: widget.onManageLinux),
              onRemove: (card) => _save([...cards]..remove(card)),
            ),
        ],
      ],
    );
  }
}
