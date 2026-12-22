import 'dart:async';

import 'package:flutter/material.dart';

import 'call_options.dart';
import 'home_panels.dart';
import 'model_profile_store.dart';
import 'settings_ui.dart';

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
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('调用设置', style: theme.textTheme.titleLarge),
              const SizedBox(height: 14),
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  leading: const Icon(Icons.hub_outlined),
                  title: Text(profile?.model ?? '选择模型'),
                  subtitle: profile == null
                      ? null
                      : Text('${profile.label} · ${profile.protocol}'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: widget.onPick,
                ),
              ),
              const SizedBox(height: 18),
              Text('思考模式', style: theme.textTheme.titleSmall),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final mode in api.modes)
                    ChoiceChip(
                      label: Text(mode.label),
                      selected: _thinking == mode,
                      onSelected: (_) => setState(() => _thinking = mode),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                api == ThinkingApi.automatic
                    ? '未识别到可调参数，沿用模型默认行为。'
                    : '服务商支持的模式可能不同，额外思考可能增加耗时和费用。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const Divider(height: 28),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('携带对话上下文'),
                subtitle: const Text('关闭后仅发送本次消息和附件'),
                value: _history,
                onChanged: (value) => setState(() => _history = value),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('使用人格与记忆'),
                value: _persona,
                onChanged: (value) => setState(() => _persona = value),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('计划模式'),
                trailing: const Text('预览'),
                onTap: () => showShellPreview(context, ShellPreview.plan),
              ),
              const SizedBox(height: 10),
              FilledButton(
                onPressed: () => Navigator.pop(context, (
                  thinking: _thinking,
                  history: _history,
                  persona: _persona,
                )),
                child: const Text('应用到当前对话'),
              ),
            ],
          ),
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
  final _details = StringBuffer();
  bool truncated = false;
  bool get hasDetails => _details.isNotEmpty;
  String get details => _details.toString();
  void add(String text) {
    if (truncated) return;
    final room = 32768 - _details.length;
    if (text.length <= room) {
      _details.write(text);
    } else {
      final end = room > 0 && (text.codeUnitAt(room - 1) & 0xfc00) == 0xd800
          ? room - 1
          : room;
      _details.write(text.substring(0, end));
      truncated = true;
    }
  }
}

class CallDetails extends StatefulWidget {
  const CallDetails({super.key, required this.trace, required this.waiting});
  final CallTrace trace;
  final bool waiting;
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
        ? (trace.hasDetails ? '思考中' : '等待回复')
        : (trace.clock.isRunning
              ? '正在回复'
              : trace.hasDetails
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
                  if (trace.hasDetails) ...[
                    const Divider(),
                    Text(trace.details, style: theme.textTheme.bodySmall),
                    if (trace.truncated) const Text('仅展示前 32K 字符。'),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }
}
