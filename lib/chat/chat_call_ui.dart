import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'call_options.dart';
import 'chat_client.dart';
import '../models/model_profile_store.dart';
import '../settings/settings_ui.dart';

typedef ChatPreferences = ({ThinkingMode thinking, bool history, bool persona});
const defaultChatPreferences = (
  thinking: ThinkingMode.automatic,
  history: true,
  persona: true,
);

class CallOptionsSheet extends StatefulWidget {
  const CallOptionsSheet({
    super.key,
    required this.profile,
    required this.initial,
    required this.onPick,
  });
  final ModelProfile? profile;
  final ChatPreferences initial;
  final VoidCallback onPick;
  @override
  State<CallOptionsSheet> createState() => _CallOptionsSheetState();
}

class _CallOptionsSheetState extends State<CallOptionsSheet> {
  late ThinkingMode _thinking = widget.initial.thinking;
  late bool _history = widget.initial.history;
  late bool _persona = widget.initial.persona;
  @override
  Widget build(BuildContext context) {
    final profile = widget.profile;
    final api = ThinkingApi.forModel(
      profile?.protocol ?? '',
      profile?.model ?? '',
    );
    final theme = Theme.of(context);
    return Theme(
      data: settingsTheme(theme),
      child: SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .86,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(18, 2, 18, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          CircleAvatar(
                            backgroundColor: theme.colorScheme.primaryContainer,
                            foregroundColor:
                                theme.colorScheme.onPrimaryContainer,
                            child: const Icon(Icons.tune_rounded),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('调用设置', style: theme.textTheme.titleLarge),
                                Text(
                                  '仅影响当前聊天窗口',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Card(
                        margin: EdgeInsets.zero,
                        clipBehavior: Clip.antiAlias,
                        child: ListTile(
                          leading: const Icon(Icons.hub_outlined),
                          title: Text(
                            profile?.model ?? '选择模型',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: profile == null
                              ? const Text('当前没有选中模型')
                              : Text('${profile.label} · ${profile.protocol}'),
                          trailing: const Icon(Icons.swap_horiz_rounded),
                          onTap: widget.onPick,
                        ),
                      ),
                      const SizedBox(height: 14),
                      _section(
                        context,
                        icon: Icons.psychology_alt_outlined,
                        title: '思考模式',
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                for (final mode in api.modes)
                                  ChoiceChip(
                                    label: Text(mode.label),
                                    selected: _thinking == mode,
                                    onSelected: (_) =>
                                        setState(() => _thinking = mode),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              api == ThinkingApi.automatic
                                  ? '该型号没有可识别的调节参数，将沿用服务端默认行为。'
                                  : '具体参数受服务商实现影响；更高思考级别可能增加耗时和费用。',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      _section(
                        context,
                        icon: Icons.forum_outlined,
                        title: '发送内容',
                        child: Column(
                          children: [
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('携带对话上下文'),
                              subtitle: const Text('关闭后仅发送本次消息和附件'),
                              value: _history,
                              onChanged: (value) =>
                                  setState(() => _history = value),
                            ),
                            const Divider(height: 1),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('使用人格与记忆'),
                              subtitle: const Text('关闭后不附加已保存的人格提示'),
                              value: _persona,
                              onChanged: (value) =>
                                  setState(() => _persona = value),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 12),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () => Navigator.pop(context, (
                      thinking: _thinking,
                      history: _history,
                      persona: _persona,
                    )),
                    icon: const Icon(Icons.check_rounded),
                    label: const Text('应用到当前对话'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _section(
    BuildContext context, {
    required IconData icon,
    required String title,
    required Widget child,
  }) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 19, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            child,
          ],
        ),
      ),
    );
  }
}

/// In-memory metadata only. Not a chat turn and never part of the saved history.
class CallTrace {
  CallTrace(this.model, this.options);
  final String model;
  final ChatPreferences options;
  final clock = Stopwatch()..start();
  final _summaryChanges = ValueNotifier<int>(0);
  ValueListenable<int> get summaryChanges => _summaryChanges;
  bool hasReasoningData = false;
  bool _requestInFlight = false;
  bool get requestInFlight => _requestInFlight;
  bool _isThinking = false;
  bool get isThinking => _isThinking;
  bool _isReplying = false;
  bool get isReplying => _isReplying;

  // Completed rounds are folded into fixed-size counters. The current round
  // gets its own slot so repeated updates can never double-count a request.
  int _requestCount = 0;
  int get requestCount => _requestCount;
  int _previousReports = 0;
  ChatUsage? _previousTotals;
  ChatUsage? _currentUsage;

  int get reportedRequests =>
      _previousReports + (_currentUsage != null ? 1 : 0);
  ChatUsage get usage => _previousTotals == null
      ? (_currentUsage ?? const ChatUsage())
      : _sum(_previousTotals!, _currentUsage ?? const ChatUsage());

  static ChatUsage _sum(ChatUsage previous, ChatUsage current) {
    // A subtotal with missing requests is not the total. Keep each field
    // unknown independently; never add cached input to provider totals.
    int? add(int? a, int? b) =>
        a == null || b == null || a > 9007199254740991 - b ? null : a + b;
    return ChatUsage(
      inputTokens: add(previous.inputTokens, current.inputTokens),
      outputTokens: add(previous.outputTokens, current.outputTokens),
      totalTokens: add(previous.totalTokens, current.totalTokens),
      cachedInputTokens: add(
        previous.cachedInputTokens,
        current.cachedInputTokens,
      ),
    );
  }

  void beginRequest() {
    if (_requestCount > 0) {
      _previousTotals = usage;
      if (_currentUsage != null) _previousReports++;
    }
    _currentUsage = null;
    _requestInFlight = true;
    _isThinking = false;
    _isReplying = false;
    _requestCount++;
    _summaryChanges.value++;
  }

  void recordUsage(ChatUsage usage) {
    if (requestCount == 0 || !usage.hasCounts) return;
    _currentUsage = usage;
    _summaryChanges.value++;
  }

  void markReplying() {
    if (!_requestInFlight || _isReplying) return;
    _isReplying = true;
    _summaryChanges.value++;
  }

  void endRequest() {
    if (!_requestInFlight) return;
    _requestInFlight = false;
    _summaryChanges.value++;
  }

  void finish() {
    if (!clock.isRunning) return;
    _requestInFlight = false;
    clock.stop();
    _summaryChanges.value++;
  }

  /// Keep the fact that a provider reasoning event arrived, never its payload.
  /// The payload may contain hidden chain-of-thought rather than a summary.
  void add(String text) {
    if (text.isEmpty || _isThinking) return;
    hasReasoningData = true;
    _isThinking = true;
    _summaryChanges.value++;
  }
}

class CallDetails extends StatefulWidget {
  const CallDetails({
    super.key,
    required this.trace,
    required this.waiting,
    this.error,
    this.onRetry,
  });
  final CallTrace trace;
  final bool waiting;
  final String? error;
  final VoidCallback? onRetry;
  @override
  State<CallDetails> createState() => _CallDetailsState();
}

class _CallDetailsState extends State<CallDetails> {
  Timer? _ticker;
  bool _expanded = false;
  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(CallDetails oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    if (widget.trace.clock.isRunning) {
      _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else {
      _ticker?.cancel();
      _ticker = null;
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final trace = widget.trace;
    final theme = Theme.of(context);
    final title = widget.waiting
        ? (trace.hasReasoningData ? '思考中' : '等待回复')
        : (trace.clock.isRunning
              ? '正在回复'
              : widget.error != null
              ? '请求失败'
              : trace.hasReasoningData
              ? '思考详情'
              : '调用详情');
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => setState(() => _expanded = !_expanded),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.auto_awesome_outlined,
                  size: 16,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    '$title · ${trace.clock.elapsed.inSeconds} 秒',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                Icon(
                  _expanded ? Icons.expand_less : Icons.expand_more,
                  size: 19,
                ),
              ],
            ),
          ),
        ),
        if (_expanded)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(10),
            constraints: const BoxConstraints(maxHeight: 200),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest.withValues(
                alpha: .45,
              ),
              borderRadius: BorderRadius.circular(14),
            ),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${trace.model} · ${trace.options.thinking.label}',
                    style: theme.textTheme.labelMedium,
                  ),
                  Text(
                    '上下文：${trace.options.history ? "开" : "关"} · 人格与记忆：${trace.options.persona ? "开" : "关"}',
                    style: theme.textTheme.bodySmall,
                  ),
                  Text(
                    '本次调用未启用工具执行器，暂无工具调用记录。',
                    style: theme.textTheme.bodySmall,
                  ),
                  if (trace.hasReasoningData) ...[
                    const Divider(),
                    Text(
                      '服务端返回了思考事件。为避免展示隐藏的内部推理内容，这里只显示状态，不保留思考文本。',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                  if (widget.error != null) ...[
                    const Divider(),
                    Text(
                      widget.error!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        if (widget.error != null && widget.onRetry != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: widget.onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('确认后重试'),
            ),
          ),
      ],
    );
  }
}
