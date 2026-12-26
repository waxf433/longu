part of 'agent_team.dart';

/// In-memory sub-agent workbench for one main conversation. It deliberately
/// does not know how to discover, authenticate or send to a model channel.
class AgentTeamPage extends StatefulWidget {
  const AgentTeamPage({
    super.key,
    required this.controller,
    required this.agents,
  });

  final AgentTeamController controller;
  final Map<String, String> agents;

  @override
  State<AgentTeamPage> createState() => _AgentTeamPageState();
}

class _AgentTeamPageState extends State<AgentTeamPage> {
  String? _selectedAgent;
  final _prompt = TextEditingController();
  // A follow-up replaces the visible reply, not the user's selection.
  final _selectedResults = <_Turn>{};

  AgentTeamController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_changed);
  }

  @override
  void didUpdateWidget(AgentTeamPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_changed);
      _selectedResults.clear();
      _controller.addListener(_changed);
    }
    if (_selectedAgent != null && !widget.agents.containsKey(_selectedAgent)) {
      _selectedAgent = null;
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_changed);
    _prompt.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  String _label(_Branch branch) => widget.agents[branch.agentId] ?? '原渠道已变更';

  bool _available(_Branch branch) => widget.agents.containsKey(branch.agentId);

  Future<void> _delegate() async {
    final agent = _selectedAgent;
    final task = _prompt.text.trim();
    if (agent == null || task.isEmpty) {
      _notice('请选择一个可用成员并填写任务。');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('确认委派？'),
        content: Text(
          '接收方：${widget.agents[agent] ?? '原渠道已变更'}\n\n'
          '完整待发任务：\n$task\n\n'
          '上下文：仅复用所选渠道的安全存储凭据和该子会话纯文本历史，'
          '主会话文字不自动回传。\n'
          '可能费用：由所选渠道计费，实际额度和价格以渠道为准。\n'
          '并发上限：3；切换主会话将停止运行。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('team-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认委派'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    try {
      await _controller.delegate(agent, task);
      if (!mounted) return;
      _prompt.clear();
      _notice('已加入子代理队列。');
    } catch (error) {
      if (mounted) _notice(_safeError(error));
    }
  }

  String _safeError(Object error) => switch (error) {
    ArgumentError() => '请选择成员并填写有效任务。',
    StateError(message: final message) when message == '会话已关闭' => '子代理会话已关闭。',
    StateError() => '暂时无法委派，请先停止或移除已结束的子会话。',
    _ => '无法加入子代理队列，不会自动重试。',
  };

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _toggleResult(_Turn turn, bool selected) {
    setState(() {
      if (selected) {
        _selectedResults.add(turn);
      } else {
        _selectedResults.remove(turn);
      }
    });
  }

  String _draft() {
    final selected = [
      for (final branch in _controller._branches)
        if (_selectedResults.contains(branch.latest) &&
            branch.latest.stage == _Stage.done &&
            branch.latest.value.trim().isNotEmpty)
          branch,
    ];
    if (selected.isEmpty) return '';
    final body = selected
        .map((branch) => '【${_label(branch)}】\n${branch.latest.value.trim()}')
        .join('\n\n');
    return selected.length == 1 ? body : '子代理合并结果\n\n$body';
  }

  void _returnDraft() {
    final result = _draft();
    if (result.isEmpty) {
      _notice('请先选择至少一个已完成的结果。');
      return;
    }
    Navigator.pop<String>(context, result);
  }

  Future<void> _openBranch(_Branch branch) async {
    final prompt = TextEditingController();
    try {
      await showDialog<void>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, setDialogState) => AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              final turn = branch.latest;
              return AlertDialog(
                title: Text(_label(branch)),
                content: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 430),
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '子会话 ${branch.number} · ${turn.stage.label}',
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                        const SizedBox(height: 8),
                        for (
                          var index = 0;
                          index < branch.turns.length;
                          index++
                        ) ...[
                          _turnDetail(branch.turns[index], index + 1),
                          if (index + 1 < branch.turns.length)
                            const Divider(height: 24),
                        ],
                        if (!_available(branch)) ...[
                          const SizedBox(height: 12),
                          const Text('原渠道已变更，保留结果但不可续发。'),
                        ],
                        if (turn.active) ...[
                          const SizedBox(height: 12),
                          const LinearProgressIndicator(),
                        ],
                        const SizedBox(height: 16),
                        if (_available(branch) && !turn.active)
                          TextField(
                            key: const ValueKey('team-follow-up-input'),
                            controller: prompt,
                            maxLines: 3,
                            maxLength: AgentTeamController.maxTaskLength,
                            decoration: const InputDecoration(
                              labelText: '追问此子代理',
                              hintText: '只会发送该子会话的纯文本历史',
                              border: OutlineInputBorder(),
                            ),
                            onChanged: (_) => setDialogState(() {}),
                          ),
                      ],
                    ),
                  ),
                ),
                actions: [
                  if (turn.active)
                    TextButton(
                      onPressed: () {
                        _controller._stop(branch);
                        Navigator.pop(context);
                      },
                      child: const Text('停止此任务'),
                    ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('关闭'),
                  ),
                  if (_available(branch) && !turn.active)
                    FilledButton(
                      key: const ValueKey('team-follow-up'),
                      onPressed: prompt.text.trim().isEmpty
                          ? null
                          : () {
                              try {
                                _controller._enqueue(
                                  [branch.agentId],
                                  prompt.text.trim(),
                                  followUp: branch,
                                );
                                _selectedResults.remove(turn);
                                Navigator.pop(context);
                                _notice('追问已加入队列。');
                              } catch (error) {
                                _notice(_safeError(error));
                              }
                            },
                      child: const Text('发送追问'),
                    ),
                ],
              );
            },
          ),
        ),
      );
    } finally {
      prompt.dispose();
    }
  }

  Widget _turnDetail(_Turn turn, int number) => ValueListenableBuilder<String>(
    valueListenable: turn,
    builder: (context, output, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('第 $number 轮 · ${turn.stage.label}'),
        const SizedBox(height: 4),
        Text('任务：${turn.prompt}'),
        const SizedBox(height: 8),
        SelectableText(output.isEmpty ? '暂无输出。' : output),
      ],
    ),
  );

  Widget _memberPicker(ThemeData theme) {
    if (widget.agents.isEmpty) {
      return const Text('没有可用的子代理。请先在模型渠道中配置并确认。');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('选择成员', style: theme.textTheme.titleMedium),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final entry in widget.agents.entries)
              ChoiceChip(
                key: ValueKey(
                  'team-member-${widget.agents.keys.toList().indexOf(entry.key)}',
                ),
                label: Text(entry.value),
                selected: _selectedAgent == entry.key,
                onSelected: (_) => setState(() => _selectedAgent = entry.key),
              ),
          ],
        ),
      ],
    );
  }

  Widget _branchCard(_Branch branch, ThemeData theme) {
    final turn = branch.latest;
    final selectable =
        turn.stage == _Stage.done && turn.value.trim().isNotEmpty;
    final selected = _selectedResults.contains(turn);
    return Card(
      key: ValueKey('team-branch-${branch.number}'),
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _label(branch),
                    style: theme.textTheme.titleMedium,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(turn.stage.label),
                if (selectable)
                  Checkbox(
                    key: ValueKey('team-select-${branch.number}'),
                    value: selected,
                    onChanged: (value) => _toggleResult(turn, value == true),
                  ),
              ],
            ),
            Text(
              '任务：${turn.prompt}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 8),
            ValueListenableBuilder<String>(
              valueListenable: turn,
              builder: (context, text, _) => Text(
                text.isEmpty ? '等待模型输出…' : text,
                maxLines: 8,
                overflow: TextOverflow.fade,
              ),
            ),
            if (!_available(branch))
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('原渠道已变更，结果仍可带回但不可续发。'),
              ),
            const SizedBox(height: 2),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (turn.active)
                  TextButton(
                    onPressed: () => _controller._stop(branch),
                    child: const Text('停止'),
                  ),
                TextButton(
                  key: ValueKey('team-open-${branch.number}'),
                  onPressed: () => _openBranch(branch),
                  child: const Text('打开子会话'),
                ),
                if (!turn.active)
                  TextButton(
                    onPressed: () {
                      _controller._remove(branch);
                      _selectedResults.remove(turn);
                    },
                    child: const Text('移除'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final branches = _controller._branches;
    return Scaffold(
      appBar: AppBar(
        title: const Text('子代理团队'),
        actions: [
          if (_controller.runningCount > 0 || _controller.queuedCount > 0)
            TextButton(
              key: const ValueKey('team-stop-all'),
              onPressed: () {
                _controller.stopAll();
                _notice('已停止全部子代理任务。');
              },
              child: const Text('停止全部'),
            ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            Card.filled(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '本会话团队 · ${_controller.runningCount}/3 运行中',
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      '仅复用所选渠道的安全存储凭据，子代理文字随主会话存于本机，'
                      '不自动回传。切换主会话将停止运行。\n'
                      '模型上下文、额度与计费由所选渠道决定。',
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            _memberPicker(theme),
            const SizedBox(height: 10),
            TextField(
              key: const ValueKey('team-prompt'),
              controller: _prompt,
              minLines: 2,
              maxLines: 5,
              maxLength: AgentTeamController.maxTaskLength,
              decoration: const InputDecoration(
                labelText: '委派任务',
                hintText: '例如：审阅这段需求，列出风险与测试点',
                border: OutlineInputBorder(),
              ),
            ),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: FilledButton.icon(
                key: const ValueKey('team-delegate'),
                onPressed: _delegate,
                icon: const Icon(Icons.outgoing_mail),
                label: const Text('委派任务'),
              ),
            ),
            const SizedBox(height: 14),
            if (branches.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 30),
                child: Center(child: Text('还没有子代理任务。')),
              )
            else ...[
              Text('成员与进度', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              for (final branch in branches) _branchCard(branch, theme),
            ],
            const SizedBox(height: 4),
            OutlinedButton.icon(
              key: const ValueKey('team-draft'),
              onPressed: _returnDraft,
              icon: const Icon(Icons.note_add_outlined),
              label: const Text('带回所选结果到主聊草稿'),
            ),
            const SizedBox(height: 6),
            Text(
              '带回后只会填入草稿，不会自动发送。选择多个结果时会按成员标签合并。',
              style: theme.textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
