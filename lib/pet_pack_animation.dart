import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'pet_preview_stage.dart';

const _actionLabels = <String, String>{
  'idle': '待机',
  'walk': '走路',
  'jump': '跳跃',
  'fall': '下落',
  'climb': '攀爬',
  'fly': '飞行',
  'drag': '拖动',
  'pet': '摸摸',
  'feed': '喂食',
  'play': '玩耍',
};

class PetPackAnimationFrame {
  const PetPackAnimationFrame({required this.image, required this.durationMs});

  final int image;
  final int durationMs;
}

/// A bounded native preview timeline. Images are PNG payloads, not decoded here.
class PetPackAnimation {
  const PetPackAnimation({
    required this.images,
    required this.frames,
    required this.action,
    required this.totalFrames,
    required this.truncated,
  });

  final List<Uint8List> images;
  final List<PetPackAnimationFrame> frames;
  final String action;
  final int totalFrames;
  final bool truncated;

  factory PetPackAnimation.fromMap(Object? value) {
    const invalid = FormatException('角色包动画数据无效');
    if (value is! Map) throw invalid;
    final action = value['action'];
    final images = value['images'];
    final frames = value['frames'];
    final totalFrames = value['totalFrames'];
    final truncated = value['truncated'];
    if (action is! String ||
        !_actionLabels.containsKey(action) ||
        images is! List ||
        images.isEmpty ||
        images.length > 64 ||
        frames is! List ||
        frames.isEmpty ||
        frames.length > 64 ||
        images.length > frames.length ||
        totalFrames is! int ||
        totalFrames < frames.length ||
        totalFrames > 256 ||
        truncated is! bool ||
        truncated != (totalFrames > frames.length)) {
      throw invalid;
    }
    var bytes = 0;
    final checkedImages = <Uint8List>[];
    for (final image in images) {
      if (image is! Uint8List || image.isEmpty || image.length > 64 * 1024) {
        throw invalid;
      }
      bytes += image.length;
      if (bytes > 2 * 1024 * 1024) throw invalid;
      checkedImages.add(image);
    }
    final checkedFrames = <PetPackAnimationFrame>[];
    for (final frame in frames) {
      if (frame is! Map) throw invalid;
      final image = frame['image'];
      final duration = frame['durationMs'];
      if (image is! int ||
          image < 0 ||
          image >= images.length ||
          duration is! int ||
          duration < 17 ||
          duration > 60000) {
        throw invalid;
      }
      checkedFrames.add(
        PetPackAnimationFrame(image: image, durationMs: duration),
      );
    }
    return PetPackAnimation(
      images: List.unmodifiable(checkedImages),
      frames: List.unmodifiable(checkedFrames),
      action: action,
      totalFrames: totalFrames,
      truncated: truncated,
    );
  }
}

/// An opt-in player with one native request in flight and no background timer.
class PetPackAnimationPreview extends StatefulWidget {
  const PetPackAnimationPreview({
    super.key,
    required this.fallbackBytes,
    required this.actions,
    required this.load,
  });

  final Uint8List fallbackBytes;
  final Map<String, int> actions;
  final Future<PetPackAnimation> Function(String action, bool facingLeft) load;

  @override
  State<PetPackAnimationPreview> createState() =>
      _PetPackAnimationPreviewState();
}

class _PetPackAnimationPreviewState extends State<PetPackAnimationPreview>
    with WidgetsBindingObserver {
  String? _action;
  bool _facingLeft = false;
  bool _wantPlaying = false;
  bool _inFlight = false;
  bool _loading = false;
  bool _failed = false;
  bool _tickerEnabled = true;
  bool _resumed = true;
  int _revision = 0;
  int _frame = 0;
  PetPackAnimation? _animation;
  Timer? _timer;

  List<String> get _actions => [
    for (final action in _actionLabels.keys)
      if ((widget.actions[action] ?? 0) > 0) action,
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _resumed = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    _action = _initialAction();
    _request();
  }

  String? _initialAction() {
    final actions = _actions;
    return actions.contains('idle') ? 'idle' : actions.firstOrNull;
  }

  @override
  void didUpdateWidget(covariant PetPackAnimationPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_actions.contains(_action)) {
      _action = _initialAction();
      _request();
    } else if (widget.load != oldWidget.load) {
      _request();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    if (!_tickerEnabled) {
      _wantPlaying = false;
      _stopTimer();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    setState(() {
      _resumed = state == AppLifecycleState.resumed;
      // Returning to the app always requires another explicit play gesture.
      if (!_resumed) _wantPlaying = false;
      _stopTimer();
    });
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
  }

  void _request() {
    _stopTimer();
    _revision++;
    _animation = null;
    _frame = 0;
    _failed = false;
    _loading = _action != null;
    if (!_inFlight && _action != null) unawaited(_loadLatest());
  }

  Future<void> _loadLatest() async {
    final revision = _revision;
    final action = _action!;
    final facingLeft = _facingLeft;
    _inFlight = true;
    try {
      final result = await widget.load(action, facingLeft);
      if (!mounted || revision != _revision) return;
      setState(() {
        _animation = result;
        _loading = false;
      });
      _scheduleFrame();
    } catch (_) {
      if (!mounted || revision != _revision) return;
      setState(() {
        _failed = true;
        _loading = false;
      });
    } finally {
      _inFlight = false;
      if (mounted && revision != _revision && _action != null) {
        unawaited(_loadLatest());
      }
    }
  }

  void _scheduleFrame() {
    _stopTimer();
    final animation = _animation;
    if (!mounted ||
        !_wantPlaying ||
        !_resumed ||
        !_tickerEnabled ||
        animation == null ||
        animation.frames.length < 2) {
      return;
    }
    _timer = Timer(
      Duration(milliseconds: animation.frames[_frame].durationMs),
      () {
        if (!mounted) return;
        setState(() => _frame = (_frame + 1) % animation.frames.length);
        // One timer per displayed frame: delayed callbacks never catch up in bulk.
        _scheduleFrame();
      },
    );
  }

  void _playFromStage(String requested) {
    final action = _actions.contains(requested) ? requested : _action;
    if (action == null) return;
    setState(() {
      _wantPlaying = !MediaQuery.disableAnimationsOf(context);
      if (action != _action) {
        _action = action;
        _request();
      } else {
        _frame = 0;
      }
    });
    _scheduleFrame();
  }

  @override
  void deactivate() {
    _wantPlaying = false;
    _stopTimer();
    super.deactivate();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopTimer();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final animation = _animation;
    final bytes = animation == null
        ? widget.fallbackBytes
        : animation.images[animation.frames[_frame].image];
    final actions = _actions;
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PetPreviewStage(
            height: 120,
            spriteSize: 104,
            onAction: _action == null ? null : _playFromStage,
            sprite: (context, _) => Image(
              image: ResizeImage(
                MemoryImage(bytes),
                width: 96,
                height: 96,
                policy: ResizeImagePolicy.fit,
              ),
              fit: BoxFit.contain,
              gaplessPlayback: true,
              excludeFromSemantics: true,
              errorBuilder: (context, error, stackTrace) =>
                  const Center(child: Icon(Icons.pets, size: 64)),
            ),
          ),
          const SizedBox(height: 8),
          if (actions.isNotEmpty)
            DropdownButtonFormField<String>(
              key: ValueKey('pet-animation-action-$_action'),
              initialValue: _action,
              isExpanded: true,
              decoration: const InputDecoration(labelText: '预览动作'),
              items: [
                for (final action in actions)
                  DropdownMenuItem(
                    value: action,
                    child: Text(_actionLabels[action]!),
                  ),
              ],
              onChanged: (action) {
                if (action == null || action == _action) return;
                setState(() {
                  _action = action;
                  _request();
                });
              },
            )
          else
            const Text('暂无可预览动作'),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final left in [true, false])
                ChoiceChip(
                  label: Text(left ? '向左' : '向右'),
                  selected: _facingLeft == left,
                  onSelected: (_) {
                    if (_facingLeft == left) return;
                    setState(() {
                      _facingLeft = left;
                      _request();
                    });
                  },
                ),
              TextButton.icon(
                onPressed: _action == null
                    ? null
                    : () {
                        setState(() => _wantPlaying = !_wantPlaying);
                        _scheduleFrame();
                      },
                icon: Icon(_wantPlaying ? Icons.pause : Icons.play_arrow),
                label: Text(_wantPlaying ? '暂停' : '播放'),
              ),
              if (actions.contains('feed'))
                TextButton.icon(
                  onPressed: () => _playFromStage('feed'),
                  icon: const Icon(Icons.restaurant_outlined),
                  label: const Text('试试喂食'),
                ),
            ],
          ),
          if (_loading) const Text('正在加载动画…'),
          if (_failed) ...[
            const Text('动画预览加载失败，请重试'),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setState(_request),
                child: const Text('重试'),
              ),
            ),
          ],
          if (animation != null) ...[
            Text('第 ${_frame + 1} / ${animation.frames.length} 帧'),
            if (animation.truncated)
              Text(
                '预览前 ${animation.frames.length} 帧，共 ${animation.totalFrames} 帧',
              ),
          ],
        ],
      ),
    );
  }
}
