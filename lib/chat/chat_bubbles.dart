import 'dart:convert';

import 'package:flutter/material.dart';

import '../voice/voice_controller.dart' show SpeechPhase;
import 'chat_call_ui.dart' show CallDetails, CallTrace;
import 'chat_client.dart' show ChatImage;

class ChatMessageBubble extends StatelessWidget {
  const ChatMessageBubble({
    super.key,
    required this.text,
    required this.isUser,
    this.images = const [],
    this.imageCount = 0,
    this.interrupted = false,
    this.trace,
    this.error,
    this.onRetry,
    this.speechPhase = SpeechPhase.idle,
    this.onToggleSpeech,
  });

  final String text;
  final bool isUser;
  final List<ChatImage> images;
  final int imageCount;
  final bool interrupted;
  final CallTrace? trace;
  final String? error;
  final VoidCallback? onRetry;
  final SpeechPhase speechPhase;
  final VoidCallback? onToggleSpeech;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return _BubbleFrame(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      color: isUser ? scheme.primaryContainer : scheme.surfaceContainerLow,
      borderColor: scheme.outlineVariant.withValues(alpha: .45),
      children: [
        if (trace case final call?)
          CallDetails(
            key: ObjectKey(call),
            trace: call,
            waiting: false,
            error: error,
            onRetry: onRetry,
          ),
        if (images.isNotEmpty)
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final image in images)
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.memory(
                    base64Decode(image.base64Data),
                    width: 88,
                    height: 88,
                    fit: BoxFit.cover,
                  ),
                ),
            ],
          )
        else if (imageCount > 0) ...[
          Text(
            '图片未保存（$imageCount 张）',
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
          Text('恢复的图片不会重新发送', style: theme.textTheme.bodySmall),
        ],
        if (text.isNotEmpty) ...[
          if (imageCount > 0) const SizedBox(height: 7),
          SelectableText(text),
        ],
        if (interrupted) ...[
          const SizedBox(height: 6),
          Text(
            '回复中断',
            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
          ),
        ],
        if (!isUser && text.trim().isNotEmpty)
          TextButton.icon(
            onPressed: onToggleSpeech,
            icon: Icon(
              speechPhase == SpeechPhase.idle
                  ? Icons.volume_up_outlined
                  : Icons.stop_rounded,
              size: 18,
            ),
            label: Text(switch (speechPhase) {
              SpeechPhase.idle => '朗读',
              SpeechPhase.preparing => '准备朗读 · 停止',
              SpeechPhase.speaking => '正在朗读 · 停止',
            }),
          ),
      ],
    );
  }
}

/// 尚无回复正文时单独显示失败；已有部分回复时由消息本身显示调用详情。
class FailedAttemptBubble extends StatelessWidget {
  const FailedAttemptBubble({
    super.key,
    required this.trace,
    required this.error,
    required this.onRetry,
  });

  final CallTrace trace;
  final String error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return _BubbleFrame(
      alignment: Alignment.centerLeft,
      color: scheme.errorContainer.withValues(alpha: .45),
      borderColor: scheme.error.withValues(alpha: .35),
      children: [
        const Text('请求未完成'),
        const SizedBox(height: 4),
        Text(error, style: TextStyle(color: scheme.error)),
        CallDetails(
          key: ObjectKey(trace),
          trace: trace,
          waiting: false,
          error: error,
          onRetry: onRetry,
        ),
      ],
    );
  }
}

class _BubbleFrame extends StatelessWidget {
  const _BubbleFrame({
    required this.alignment,
    required this.color,
    required this.borderColor,
    required this.children,
  });

  final Alignment alignment;
  final Color color;
  final Color borderColor;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Align(
    alignment: alignment,
    child: Container(
      constraints: const BoxConstraints(maxWidth: 340),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
      decoration: BoxDecoration(
        color: color,
        border: Border.all(color: borderColor),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    ),
  );
}
