part of '../main.dart';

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
