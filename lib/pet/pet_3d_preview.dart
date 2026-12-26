import 'dart:async';

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, mapEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/services.dart';

const _viewType = 'com.longu.ll/pet3d';

/// Android renders the model. The enclosing preview stage owns all gestures,
/// and its sequence number distinguishes repeated taps from camera updates.
class Pet3DPreview extends StatefulWidget {
  const Pet3DPreview({
    super.key,
    required this.yaw,
    required this.cue,
    required this.fallback,
    this.onUnavailable,
  });

  final double yaw;
  final (String, int)? cue;
  final Widget fallback;
  final VoidCallback? onUnavailable;

  @override
  State<Pet3DPreview> createState() => _Pet3DPreviewState();
}

class _Pet3DPreviewState extends State<Pet3DPreview>
    with WidgetsBindingObserver {
  ScrollPosition? _scroll;
  MethodChannel? _channel;
  Map<String, Object>? _lastUpdate;
  bool _resumed = true;
  bool _routeVisible = true;
  bool _reduceMotion = false;
  bool _inViewport = true;
  bool _visibilityPending = false;
  bool _ready = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _resumed = state == null || state == AppLifecycleState.resumed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    _routeVisible =
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.isCurrentOf(context) ?? true);
    final scroll = Scrollable.maybeOf(context)?.position;
    if (scroll != _scroll) {
      _scroll?.removeListener(_scheduleVisibility);
      _scroll = scroll;
      _scroll?.addListener(_scheduleVisibility);
    }
    _scheduleVisibility();
    unawaited(_sync());
  }

  // SingleChildScrollView keeps off-screen children alive. Pause this native
  // renderer too, but don't send a platform message for each scroll pixel.
  void _scheduleVisibility() {
    if (_visibilityPending || _failed || _scroll == null) return;
    _visibilityPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visibilityPending = false;
      if (!mounted) return;
      final box = context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) return;
      final viewport = RenderAbstractViewport.maybeOf(box);
      if (viewport == null) return;
      final bounds = MatrixUtils.transformRect(
        box.getTransformTo(viewport),
        box.paintBounds,
      );
      final visible = viewport.paintBounds.overlaps(bounds);
      if (visible == _inViewport) return;
      _inViewport = visible;
      unawaited(_sync());
    });
  }

  @override
  void didUpdateWidget(Pet3DPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.yaw != widget.yaw || oldWidget.cue != widget.cue) {
      unawaited(_sync());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumed = state == AppLifecycleState.resumed;
    unawaited(_sync());
  }

  Map<String, Object> get _params {
    final visible = _resumed && _routeVisible && _inViewport;
    final cue = _reduceMotion ? null : widget.cue;
    return {
      'yaw': widget.yaw.isFinite ? widget.yaw.clamp(-180.0, 180.0) : 0.0,
      'action': cue?.$1 ?? 'idle',
      'sequence': cue?.$2 ?? 0,
      'paused': !visible || _reduceMotion,
      // Paused playback still permits a single manual camera update while visible.
      if (visible && _reduceMotion) 'still': true,
    };
  }

  void _created(int id) {
    if (!mounted || _failed) return;
    _channel?.setMethodCallHandler(null);
    final channel = MethodChannel('$_viewType/$id');
    _channel = channel;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'ready' || call.method == 'unavailable') {
        _status(channel, call.method == 'ready');
      }
    });
    _lastUpdate = null;
    unawaited(_sync());
  }

  void _status(MethodChannel channel, bool ready) {
    if (!mounted || _failed || channel != _channel) return;
    if (!ready) {
      setState(() => _failed = true);
      widget.onUnavailable?.call();
    } else if (!_ready) {
      setState(() => _ready = true);
    }
  }

  Future<void> _sync() async {
    final channel = _channel;
    if (channel == null || _failed) return;
    final params = _params;
    if (mapEquals(params, _lastUpdate)) return;
    _lastUpdate = params;
    final Object? result;
    try {
      result = await channel.invokeMethod<Object?>('update', params);
    } catch (_) {
      _status(channel, false);
      return;
    }
    if (result != 'pending') _status(channel, result == true);
  }

  @override
  void dispose() {
    _channel?.setMethodCallHandler(null);
    _scroll?.removeListener(_scheduleVisibility);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed || kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return widget.fallback;
    }
    return IgnorePointer(
      child: ExcludeSemantics(
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (!_ready) widget.fallback,
            AndroidView(
              viewType: _viewType,
              creationParamsCodec: const StandardMessageCodec(),
              creationParams: _params,
              onPlatformViewCreated: _created,
            ),
          ],
        ),
      ),
    );
  }
}
