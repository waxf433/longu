import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// The learning state is intentionally independent of model and chat settings.
class PetLearningCard extends StatefulWidget {
  const PetLearningCard({
    super.key,
    this.refreshToken,
    this.channel = const MethodChannel('com.longu.ll/pet'),
  });

  final Object? refreshToken;
  final MethodChannel channel;

  @override
  State<PetLearningCard> createState() => _PetLearningCardState();
}

class _PetLearningCardState extends State<PetLearningCard> {
  bool? _enabled;
  bool _busy = false;
  bool _hasLearned = false;
  String _preferred = '';
  String? _notice;

  @override
  void initState() {
    super.initState();
    _request('petLearningState');
  }

  @override
  void didUpdateWidget(PetLearningCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.refreshToken != oldWidget.refreshToken && !_busy) {
      _request('petLearningState');
    }
  }

  Future<void> _request(String method, [bool? enabled]) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      final state = await widget.channel.invokeMapMethod<String, Object?>(
        method,
        enabled,
      );
      if (!mounted) return;
      if (state == null) throw MissingPluginException('Pet learning');
      final active = state['enabled'];
      if (active is! bool) throw const FormatException('Invalid state');
      setState(() {
        _enabled = active;
        _hasLearned = active && state['hasLearned'] == true;
        _preferred = active
            ? switch (state['preferredAction']) {
                'play' => '更爱玩耍：平时稍多跳动',
                'pet' => '更爱摸摸：平时稍安静',
                'feed' => '更爱喂食：平时稍安静',
                _ => '还没有形成稳定偏好',
              }
            : '';
      });
    } on MissingPluginException {
      if (mounted) setState(() => _notice = '当前环境不支持本机学习。');
    } catch (_) {
      if (mounted) {
        setState(() {
          _enabled = null;
          _notice = '未能确认学习设置，请重新读取。';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmClear({required bool disable}) async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(disable ? '关闭学习并清除偏好？' : '清除学习记录？'),
        content: const Text('只清除桌宠学到的动作偏好，保留外观、互动次数、对话与任务历史。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认清除'),
          ),
        ],
      ),
    );
    if (!mounted || approved != true) return;
    if (disable) {
      await _request('setPetLearningEnabled', false);
    } else {
      await _request('resetPetLearning');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card.outlined(
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            secondary: Icon(
              Icons.psychology_outlined,
              color: theme.colorScheme.primary,
            ),
            title: const Text('本机动作学习'),
            subtitle: const Text('只从摸摸、喂食、玩耍调整活动倾向，不读聊天或任务。'),
            value: _enabled == true,
            onChanged: _busy || _enabled == null
                ? null
                : (enabled) => enabled
                      ? _request('setPetLearningEnabled', true)
                      : _confirmClear(disable: true),
          ),
          if (_enabled == true || _notice != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_enabled == true) Text(_preferred),
                  if (_hasLearned && _enabled == true)
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => _confirmClear(disable: false),
                      child: const Text('清除学习记录'),
                    ),
                  if (_notice case final notice?) Text(notice),
                  if (_notice != null && _enabled == null)
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => _request('petLearningState'),
                      child: const Text('重新读取'),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
