import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'voice_controller.dart';

/// A foreground, turn-based AI conversation. No telephony or background mic.
class VoiceCall extends StatefulWidget {
  const VoiceCall({
    super.key,
    required this.voice,
    required this.speech,
    required this.send,
    required this.cancel,
    required this.avatar,
    required this.destination,
  });
  final VoiceController voice;
  final SpeechPlayback speech;
  final Future<String?> Function(String) send;
  final VoidCallback cancel;
  final Widget avatar;
  final String destination;

  @override
  State<VoiceCall> createState() => _VoiceCallState();
}

class _VoiceCallState extends State<VoiceCall> with WidgetsBindingObserver {
  static const _audio = MethodChannel('com.longu.ll/voice');
  final _clock = Stopwatch()..start();
  late final Timer _timer;
  bool _speaker = true;
  bool _routing = false;
  bool _recording = false;
  bool _waiting = false;
  bool _foreground = true;
  bool _ended = false;
  int _generation = 0;
  String? _draft;
  String? _answer;
  String? _notice;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _foreground && !_ended) setState(() {});
    });
    widget.speech.addListener(_speechState);
  }

  void _speechState() {
    if (mounted && !_ended) setState(() {});
  }

  bool _valid(int epoch) => mounted && !_ended && epoch == _generation;
  Future<void> _release() async {
    try {
      await _audio.invokeMethod<void>('releaseCallOutput');
    } catch (_) {
      /* No native route on web. */
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) {
      unawaited(widget.speech.stop());
      unawaited(_release());
    }
  }

  Future<bool> _route(bool speaker) async {
    if (_routing || _ended || !_foreground) return false;
    final epoch = _generation;
    setState(() => _routing = true);
    var ok = false;
    try {
      ok =
          await _audio
              .invokeMethod<bool>('setCallOutput', {'speaker': speaker})
              .timeout(const Duration(seconds: 3)) ==
          true;
    } catch (_) {
      ok = false;
    }
    if (!_valid(epoch)) {
      await _release();
      return false;
    }
    setState(() {
      _routing = false;
      if (ok) {
        _speaker = speaker;
        _notice = null;
      } else {
        _notice = '无法切换到${speaker ? "免提" : "听筒"}，请检查设备和当前音频占用。';
      }
    });
    if (!ok || !_foreground) await _release();
    return ok && _foreground && _valid(epoch);
  }

  Future<void> _listen() async {
    if (_recording || _waiting || _routing || _ended) return;
    final epoch = ++_generation;
    setState(() {
      _recording = true;
      _notice = null;
    });
    try {
      await widget.speech.stop();
      await _release();
      if (!_valid(epoch) || !_foreground) return;
      final result = await widget.voice.recognize().timeout(
        const Duration(minutes: 2),
      );
      if (!_valid(epoch)) return;
      if (result != null && result.trim().isNotEmpty) {
        setState(() => _draft = result.trim());
      }
    } catch (_) {
      if (_valid(epoch)) {
        unawaited(widget.voice.cancelRecognition());
        setState(() => _notice = '无法使用系统语音识别，请检查手机上的语音服务。');
      }
    } finally {
      if (_valid(epoch)) setState(() => _recording = false);
    }
  }

  Future<void> _send() async {
    final text = _draft;
    if (text == null || _waiting || _recording || _routing || _ended) return;
    final epoch = ++_generation;
    setState(() {
      _waiting = true;
      _notice = null;
      _answer = null;
    });
    try {
      final reply = await widget.send(text);
      if (!_valid(epoch)) return;
      if (reply == null || reply.isEmpty) {
        setState(() => _notice = '没有收到完整回复，请检查模型配置。');
        return;
      }
      setState(() {
        _draft = null;
        _answer = reply;
      });
      if (!_foreground || !await _route(_speaker) || !_valid(epoch)) return;
      setState(() => _waiting = false);
      await widget.speech.play(this, reply);
      if (_valid(epoch) && widget.speech.error != null) {
        setState(() => _notice = widget.speech.error);
      }
    } catch (_) {
      if (_valid(epoch)) setState(() => _notice = '语音对话未完成，请稍后重试。');
    } finally {
      if (_valid(epoch)) {
        setState(() => _waiting = false);
        unawaited(_release());
      }
    }
  }

  void _finish() {
    if (_ended) return;
    _ended = true;
    ++_generation;
    _timer.cancel();
    widget.speech.removeListener(_speechState);
    if (_recording) unawaited(widget.voice.cancelRecognition());
    if (_waiting) widget.cancel();
    unawaited(widget.speech.stop());
    unawaited(_release());
  }

  @override
  void dispose() {
    _finish();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Widget _button(
    String label,
    IconData icon,
    VoidCallback? onTap, {
    bool selected = false,
    bool red = false,
  }) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Material(
        shape: CircleBorder(
          side: BorderSide(color: Colors.white.withValues(alpha: .16)),
        ),
        color: red
            ? const Color(0xFFFF453A)
            : selected
            ? Colors.white
            : Colors.white.withValues(alpha: .16),
        clipBehavior: Clip.antiAlias,
        child: IconButton(
          tooltip: label,
          onPressed: onTap,
          icon: Icon(icon),
          iconSize: 29,
          color: selected ? const Color(0xFF172138) : Colors.white,
          disabledColor: Colors.white38,
          constraints: const BoxConstraints.tightFor(width: 66, height: 66),
        ),
      ),
      const SizedBox(height: 8),
      Text(label, style: const TextStyle(fontSize: 13, color: Colors.white)),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final elapsed = _clock.elapsed;
    final time =
        '${elapsed.inMinutes.toString().padLeft(2, '0')}:${(elapsed.inSeconds % 60).toString().padLeft(2, '0')}';
    final speaking = widget.speech.active;
    final state = _recording
        ? '正在识别…'
        : _waiting
        ? '等待回答…'
        : widget.speech.phase == SpeechPhase.preparing
        ? '准备朗读…'
        : speaking
        ? '正在朗读'
        : _draft != null
        ? '确认识别结果'
        : '轻点说话';
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _finish();
      },
      child: Scaffold(
        body: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(-.45, -.66),
              radius: 1.48,
              colors: [Color(0xFF526485), Color(0xFF28334C), Color(0xFF0F1523)],
            ),
          ),
          child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 530),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 24),
                  child: Column(
                    children: [
                      Expanded(
                        child: ListView(
                          padding: const EdgeInsets.symmetric(vertical: 18),
                          children: [
                            const Text(
                              'AI 语音对话',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Colors.white70,
                                fontSize: 15,
                              ),
                            ),
                            const SizedBox(height: 24),
                            Center(
                              child: Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Colors.white12,
                                  border: Border.all(color: Colors.white24),
                                ),
                                child: ClipOval(child: widget.avatar),
                              ),
                            ),
                            const SizedBox(height: 18),
                            const Text(
                              '龙骨',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 34,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '$time  ·  $state',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 17,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              widget.destination,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.white70),
                            ),
                            const SizedBox(height: 24),
                            if (_draft != null || _answer != null)
                              Padding(
                                padding: const EdgeInsets.all(12),
                                child: Text(
                                  _draft ?? _answer!,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 18,
                                    height: 1.5,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            if (_notice != null)
                              Text(
                                _notice!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Color(0xFFFFD2B8),
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (_draft != null && !_waiting)
                        Wrap(
                          spacing: 12,
                          children: [
                            TextButton(
                              onPressed: _recording
                                  ? null
                                  : () => setState(() => _draft = null),
                              child: const Text(
                                '取消',
                                style: TextStyle(color: Colors.white),
                              ),
                            ),
                            FilledButton(
                              onPressed: _recording || _routing ? null : _send,
                              child: const Text('发送并朗读'),
                            ),
                          ],
                        ),
                      const SizedBox(height: 10),
                      Text(
                        _draft == null
                            ? '点说话打开系统识别，可能联网。确认后才发送。'
                            : '按当前聊天设置发送，不包含输入框草稿或待发图片。',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 20),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          _button(
                            _speaker ? '免提' : '听筒',
                            _speaker
                                ? Icons.volume_up_rounded
                                : Icons.hearing_rounded,
                            _routing || _recording
                                ? null
                                : () => _route(!_speaker),
                            selected: _speaker,
                          ),
                          _button('挂断', Icons.call_end_rounded, () {
                            _finish();
                            Navigator.pop(context);
                          }, red: true),
                          _button(
                            speaking ? '停止' : '说话',
                            speaking ? Icons.stop_rounded : Icons.mic_rounded,
                            _waiting || _recording || _routing
                                ? null
                                : speaking
                                ? widget.speech.stop
                                : _listen,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
