import 'package:flutter/material.dart';

enum MarketEntryType {
  plugin('插件', Icons.extension_outlined),
  skill('技能', Icons.auto_stories_outlined),
  mcp('MCP', Icons.cable_outlined),
  external('独立工具', Icons.dns_outlined);

  const MarketEntryType(this.label, this.icon);

  final String label;
  final IconData icon;
}

class MarketEntry {
  const MarketEntry._({
    required this.type,
    required this.name,
    required this.id,
    required this.summary,
    required this.runtime,
    required this.source,
    this.keywords = '',
  });

  final MarketEntryType type;
  final String name;
  final String id;
  final String summary;
  final String runtime;
  final String source;
  final String keywords;
}

/// Dragonbone-authored summaries of a small set of named projects. Market Pro
/// inspired the three catalog types; no upstream catalog, code, assets, or
/// executable instructions are bundled. Links point to public project docs.
abstract final class BuiltinMarketCatalog {
  static const upstreamCommit = '9d35a503de12f15402251be7ff961d1b69e57162';
  static const upstreamSource =
      'https://github.com/bruc3van/dsh-market-pro/tree/$upstreamCommit';
  static const webDirectory = 'https://dsh-market-pro.com/';

  static const entries = [
    // Project docs checked against 17157d8a1b366048c75bfecefed2661e416c1fd7.
    MarketEntry._(
      type: MarketEntryType.plugin,
      name: '灵动岛 · DSH Go',
      id: 'dsh-island-go',
      summary: '在 DSH Go 对话中显示任务状态、上下文占用、Token 用量与费用估算。',
      runtime: '需要 DSH Go 的原生插件桥及受支持的本机 Harness 引擎；不是龙骨插件。',
      source: 'https://github.com/a961282799-crypto/dsh-island-go',
      keywords: 'Island 原生面板 状态条 账单',
    ),
    MarketEntry._(
      type: MarketEntryType.plugin,
      name: 'DSH Market Pro',
      id: 'dsh-market-pro',
      summary: '在 Harness 主机内发现插件、Agent 技能和 MCP 服务，并在主机中管理它们。',
      runtime: '原版依赖兼容的 DeepSeek Harness / Cordis Web 主机，不能作为龙骨插件运行。',
      source: 'https://github.com/bruc3van/dsh-market-pro',
      keywords: '插件市场 商店 目录 市集',
    ),
    // Project already documented in Dragonbone; this is the external plugin,
    // not Dragonbone's own desktop pet or the source of its bundled frames.
    MarketEntry._(
      type: MarketEntryType.plugin,
      name: '大肥鱼桌宠 · Harness Web',
      id: '@luweiyabo/dsh-whale-pet',
      summary: '为 Harness 网页界面添加会随会话事件变化的浮动桌宠。',
      runtime: '需要兼容的 Harness Web 主机；与龙骨内置桌宠分别运行。',
      source: 'https://github.com/luweiyabo/dsh-whale-pet',
      keywords: '宠物 鲸鱼 companion',
    ),
    // Project docs checked against 4c7a49d0b1686d099a21f2d9926b7522a0243a73.
    MarketEntry._(
      type: MarketEntryType.external,
      name: 'Magpie',
      id: 'yetone/magpie',
      summary: '把多个模型服务接到同一个网关，供不同 Agent 使用。',
      runtime: '独立网关工具；需自行部署和配置。目录不会连接网关或改写龙骨的模型设置。',
      source: 'https://github.com/yetone/magpie',
      keywords: '模型网关 模型路由 供应商 gateway provider',
    ),
    MarketEntry._(
      type: MarketEntryType.skill,
      name: 'Find Skills',
      id: 'vercel-labs/skills/find-skills',
      summary: '按任务需要发现和比较可用的 Agent 技能。',
      runtime: '需在支持 Agent Skills 的外部主机中使用。',
      source:
          'https://github.com/vercel-labs/skills/tree/HEAD/skills/find-skills',
      keywords: '技能发现 搜索技能 skills.sh',
    ),
    MarketEntry._(
      type: MarketEntryType.skill,
      name: 'Web Design Guidelines',
      id: 'vercel-labs/agent-skills/web-design-guidelines',
      summary: '按网页设计规范检查界面代码，包括无障碍与交互问题。',
      runtime: '需在支持 Agent Skills 的外部主机中使用。',
      source: 'https://github.com/vercel-labs/agent-skills/tree/HEAD/skills/web-design-guidelines',
      keywords: '界面审查 可访问性 a11y UX Vercel',
    ),
    MarketEntry._(
      type: MarketEntryType.skill,
      name: 'PDF',
      id: 'anthropics/skills/pdf',
      summary: '为 Agent 提供读取、生成和整理 PDF 的工作流。',
      runtime: '需在支持 Agent Skills 的外部主机中使用；部分操作依赖额外工具。',
      source: 'https://github.com/anthropics/skills/tree/HEAD/skills/pdf',
      keywords: '文档 文字提取 表单 合并 拆分 Anthropic',
    ),
    MarketEntry._(
      type: MarketEntryType.mcp,
      name: 'Context7',
      id: 'upstash/context7',
      summary: '将开发库对应版本的文档与示例提供给 Agent。',
      runtime: '需要支持 MCP 的外部客户端与可访问的 Context7 服务。',
      source: 'https://github.com/upstash/context7',
      keywords: '开发文档 框架 API 示例 Upstash',
    ),
    MarketEntry._(
      type: MarketEntryType.mcp,
      name: 'GitHub MCP Server',
      id: 'github/github-mcp-server',
      summary: '让 MCP 客户端使用 GitHub 仓库、议题和拉取请求等工具。',
      runtime: '需要兼容的外部 MCP 客户端，并按 GitHub 要求单独授权。',
      source: 'https://github.com/github/github-mcp-server',
      keywords: '代码托管 仓库 Issue Pull Request PR',
    ),
    MarketEntry._(
      type: MarketEntryType.mcp,
      name: 'Notion MCP Server · 自托管版',
      id: 'makenotion/notion-mcp-server',
      summary: '为 Agent 提供访问 Notion 页面、内容块和数据库的工具。',
      runtime: '需外部 MCP 客户端及 Notion 授权。此仓库不再活跃维护，项目说明另有官方托管版。',
      source: 'https://github.com/makenotion/notion-mcp-server',
      keywords: '知识库 工作区 笔记 协作',
    ),
  ];

  /// Search only the bundled text. Whitespace-separated terms all must match;
  /// words can match different fields, and English is case-insensitive.
  static List<MarketEntry> search(String query, {MarketEntryType? type}) {
    final terms = query.toLowerCase().trim().split(RegExp(r'[\s\u3000]+'));
    return [
      for (final entry in entries)
        if ((type == null || entry.type == type) && _matches(entry, terms))
          entry,
    ];
  }

  static bool _matches(MarketEntry entry, List<String> terms) {
    final words = [
      entry.name,
      entry.id,
      entry.type.label,
      entry.summary,
      entry.runtime,
      entry.keywords,
    ].join(' ').toLowerCase();
    return terms.every(words.contains);
  }

  static final _externalAllowlist = <String>{
    upstreamSource,
    webDirectory,
    for (final entry in entries) entry.source,
  };

  /// Check exact, self-contained documentation destinations; neither search
  /// input nor anything loaded from a browser can contribute a destination.
  static Uri? approvedExternalDestination(String candidate) {
    if (!_externalAllowlist.contains(candidate)) return null;
    final uri = Uri.tryParse(candidate);
    if (uri == null ||
        uri.toString() != candidate ||
        uri.scheme != 'https' ||
        (uri.host != 'github.com' && uri.host != 'dsh-market-pro.com') ||
        uri.hasPort ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      return null;
    }
    return uri;
  }
}

/// Offline discovery only. [openExternal] hands a checked URL to the platform
/// on a button press; it must not connect to a runtime, install, or authorize.
class BuiltinMarketPage extends StatefulWidget {
  const BuiltinMarketPage({super.key, required this.openExternal});

  final Future<bool> Function(Uri) openExternal;

  @override
  State<BuiltinMarketPage> createState() => _BuiltinMarketPageState();
}

class _BuiltinMarketPageState extends State<BuiltinMarketPage> {
  final _search = TextEditingController();
  MarketEntryType? _type;
  bool _openingLink = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _open(String destination) async {
    if (_openingLink) return;
    final uri = BuiltinMarketCatalog.approvedExternalDestination(destination);
    if (uri == null) return;
    setState(() => _openingLink = true);
    var launched = false;
    try {
      launched = await widget.openExternal(uri);
    } catch (_) {
      // The callback may be unavailable; never repeat the handoff on failure.
    }
    if (!mounted) return;
    setState(() => _openingLink = false);
    if (!launched) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('未能打开外部页面。')));
    }
  }

  Widget _link(String label, String destination) => TextButton.icon(
    icon: const Icon(Icons.open_in_new, size: 18),
    label: Text(label),
    onPressed: _openingLink ? null : () => _open(destination),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final results = BuiltinMarketCatalog.search(_search.text, type: _type);
    return Scaffold(
      appBar: AppBar(title: const Text('插件市场')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
          children: [
            Card.filled(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('内置离线目录', style: theme.textTheme.titleLarge),
                    const SizedBox(height: 6),
                    const Text(
                      '无需联网或连接 DSH 即可搜索。这里不安装、不授权，也不检查兼容性；使用条目需要相应的外部环境。',
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _search,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.search,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: '搜索目录',
                hintText: '名称、项目 ID 或用途',
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: '清空搜索',
                        onPressed: () => setState(_search.clear),
                        icon: const Icon(Icons.clear),
                      ),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final type in [null, ...MarketEntryType.values])
                  ChoiceChip(
                    label: Text(type?.label ?? '全部'),
                    selected: type == _type,
                    onSelected: (selected) {
                      if (selected) setState(() => _type = type);
                    },
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Semantics(
              liveRegion: true,
              child: Text('本机目录 · ${results.length} 项'),
            ),
            if (results.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Text('没有匹配的条目。请换关键词或选择「全部」。'),
              ),
            for (final entry in results) ...[
              const SizedBox(height: 8),
              Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 14, 14, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            entry.type.icon,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              entry.name,
                              style: theme.textTheme.titleMedium,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${entry.type.label} · ${entry.id}',
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      Text(entry.summary),
                      const SizedBox(height: 6),
                      Text(entry.runtime, style: theme.textTheme.bodySmall),
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: _link('查看来源 · GitHub', entry.source),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const Divider(height: 36),
            Text('目录来源', style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            const Text(
              '龙骨手选条目，参考 bruc3van 的 DSH Market Pro（MIT，提交 '
              '${BuiltinMarketCatalog.upstreamCommit}）。不包含上游代码或完整目录。',
            ),
            Wrap(
              spacing: 8,
              children: [
                _link('查看参考提交', BuiltinMarketCatalog.upstreamSource),
                _link('打开上游网站', BuiltinMarketCatalog.webDirectory),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
