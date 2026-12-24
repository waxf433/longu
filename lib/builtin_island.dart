// The native composer strip → usage panel pattern is adapted from dsh-island-go
// (MIT, © 2026 dsh-island contributors); see docs/licenses/dsh-island-go.txt.
import 'package:flutter/material.dart';

import 'chat_call_ui.dart';
import 'chat_client.dart';

/// A chat-local view of the latest actual model invocation. It does not query
/// other services, read chat history, or persist any usage data.
class BuiltinIslandStrip extends StatelessWidget {
  const BuiltinIslandStrip({super.key, required this.trace});

  final CallTrace? trace;

  @override
  Widget build(BuildContext context) {
    final trace = this.trace;
    if (trace == null) return const SizedBox.shrink();
    return ValueListenableBuilder<int>(
      valueListenable: trace.summaryChanges,
      builder: (context, _, _) {
        final theme = Theme.of(context);
        final colors = theme.colorScheme;
        final usage = trace.usage;
        final total = usage.totalTokens;
        final status = _status(trace);
        final usageLabel = total != null
            ? '$total tokens'
            : usage.hasCounts
            ? '查看用量'
            : '用量未知';
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Material(
              color: colors.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(24),
              child: InkWell(
                key: const ValueKey('builtin-island-strip'),
                borderRadius: BorderRadius.circular(24),
                onTap: () => showModalBottomSheet<void>(
                  context: context,
                  showDragHandle: true,
                  isScrollControlled: true,
                  useSafeArea: true,
                  builder: (context) => _UsageSummary(trace: trace),
                ),
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 9, 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(status.icon, size: 16, color: colors.primary),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          '${status.label} · $usageLabel · ${trace.model}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        Icons.keyboard_arrow_up_rounded,
                        size: 16,
                        color: colors.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

({String label, IconData icon}) _status(CallTrace trace) {
  if (!trace.clock.isRunning) {
    return (label: '最近请求', icon: Icons.insights_rounded);
  }
  if (!trace.requestInFlight) {
    return (label: '本轮处理中', icon: Icons.schedule_rounded);
  }
  if (trace.isReplying) {
    return (label: '正在回复', icon: Icons.chat_bubble_outline_rounded);
  }
  if (trace.isThinking) {
    return (label: '思考中', icon: Icons.lightbulb_outline_rounded);
  }
  return (label: '请求进行中', icon: Icons.schedule_rounded);
}

class _UsageSummary extends StatelessWidget {
  const _UsageSummary({required this.trace});

  final CallTrace trace;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .78,
        ),
        child: ValueListenableBuilder<int>(
          valueListenable: trace.summaryChanges,
          builder: (context, _, _) {
            final ChatUsage usage = trace.usage;
            String count(int? tokens) => tokens?.toString() ?? '未知';
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('用量摘要', style: theme.textTheme.titleLarge),
                  const SizedBox(height: 4),
                  Text(
                    '${_status(trace).label} · ${trace.model}',
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 12),
                  _item('模型请求', '${trace.requestCount} 次'),
                  _item(
                    '返回用量',
                    '${trace.reportedRequests} / ${trace.requestCount} 次',
                  ),
                  const Divider(),
                  _item('总 tokens', count(usage.totalTokens)),
                  _item('输入 tokens', count(usage.inputTokens)),
                  _item('输出 tokens', count(usage.outputTokens)),
                  _item('缓存输入 tokens', count(usage.cachedInputTokens)),
                  const Divider(),
                  _item('上下文占用', '未知'),
                  _item('费用', '未知'),
                  const SizedBox(height: 8),
                  Text(
                    '只显示服务商返回的计数，统计口径因服务商而异。有请求未报告某项时，该项汇总显示为未知；不估算用量和费用。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _item(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: Text(label)),
        const SizedBox(width: 8),
        Flexible(child: Text(value, textAlign: TextAlign.end)),
      ],
    ),
  );
}
