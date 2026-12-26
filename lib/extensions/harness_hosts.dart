import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'builtin_market.dart';

/// A browser handoff is not a signed-in Dragonbone session. Keep credentials,
/// pairing, plugin installation and build-script approvals on the target host.
class HarnessHostsScreen extends StatefulWidget {
  const HarnessHostsScreen({super.key});

  @override
  State<HarnessHostsScreen> createState() => _HarnessHostsScreenState();
}

class _HarnessHostsScreenState extends State<HarnessHostsScreen> {
  static const _channel = MethodChannel('com.longu.ll/harness');
  final _address = TextEditingController(text: 'http://127.0.0.1:3080/');
  bool _opening = false;
  String? _notice;

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  Future<void> _open(String page) async {
    if (_opening) return;
    final web = page == 'web';
    final value = web ? _address.text.trim() : null;
    if (value != null) {
      final uri = Uri.tryParse(value);
      if (uri == null ||
          uri.host.isEmpty ||
          !(uri.scheme == 'https' ||
              (uri.scheme == 'http' && uri.host == '127.0.0.1')) ||
          !RegExp(r'^https?://[a-zA-Z0-9.-]+(:[0-9]{1,5})?/?$')
              .hasMatch(value) ||
          uri.port < 1 ||
          uri.port > 65535) {
        setState(
          () => _notice =
              '请只填 HTTPS 主机根地址，或本机 http://127.0.0.1:端口/，不要带登录信息、路径或参数。',
        );
        return;
      }
    }
    setState(() {
      _opening = true;
      _notice = null;
    });
    try {
      await _channel.invokeMethod<void>(page, value);
    } on MissingPluginException {
      _notice = '请在 Android 版龙骨中打开。';
    } on PlatformException catch (e) {
      _notice = e.code == 'invalid_destination'
          ? '不支持此地址，请检查主机名和端口。'
          : web
          ? '未能打开浏览器，请检查系统默认应用。'
          : '无法打开 DSH Go，请确认已安装支持该入口的版本。';
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Harness 主机与插件')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 36),
        children: [
          const Text('在外部主机使用 Harness。龙骨不会同步对话、密钥或任务，插件也不会安装到龙骨。'),
          const SizedBox(height: 20),
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              leading: const Icon(Icons.storefront_outlined),
              title: const Text('内置插件市场'),
              subtitle: const Text('离线查找精选插件、技能和 MCP；不执行代码'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      BuiltinMarketPage(openExternal: _openMarketLink),
                ),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text('DSH Go', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Card(
            margin: EdgeInsets.zero,
            child: Column(
              children: [
                for (final link in const [
                  ('plugins', '插件市场与已安装', Icons.extension_outlined),
                  ('engine', '本机引擎', Icons.memory_rounded),
                  ('remote', '远程主机', Icons.dns_outlined),
                ])
                  ListTile(
                    leading: Icon(link.$3),
                    title: Text(link.$2),
                    trailing: const Icon(Icons.open_in_new_rounded, size: 19),
                    onTap: _opening ? null : () => _open(link.$1),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          const Text('可在 DSH Go 市场或社区目录选插件。插件代码能在目标主机运行，请核对来源、版本和安装位置后再批准。'),
          const SizedBox(height: 24),
          Text('Harness Web', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          const Text('仅打开你信任的主机，在浏览器中配对。多源索引在网页版「插件 → 实验性插件 → 自定义插件索引」配置。'),
          const SizedBox(height: 16),
          TextField(
            controller: _address,
            keyboardType: TextInputType.url,
            maxLength: 512,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: '主机根地址（不保存）',
              counterText: '',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _opening ? null : () => _open('web'),
            icon: const Icon(Icons.open_in_browser),
            label: const Text('在浏览器打开'),
          ),
          if (_notice != null)
            Semantics(
              liveRegion: true,
              child: Text(
                _notice!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
    ),
  );

  static Future<bool> _openMarketLink(Uri uri) async {
    try {
      await _channel.invokeMethod<void>('marketLink', uri.toString());
      return true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}
