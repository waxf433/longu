import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

const _motionDirectory = 'assets/pets/dafeiyu_motion';
const _actionFiles = {
  'pet': 'wave',
  'feed': 'feed',
  'play': 'play',
  'drag': 'drag',
  'idle': 'idle',
};

/// Plays one bundled action on demand; a failed/missing load keeps the still.
class PetBuiltinPreview extends StatefulWidget {
  const PetBuiltinPreview({
    super.key,
    required this.cue,
    required this.fit,
    required this.fallback,
  });

  final (String, int)? cue;
  final BoxFit fit;
  final Widget fallback;

  @override
  State<PetBuiltinPreview> createState() => _PetBuiltinPreviewState();
}

class _PetBuiltinPreviewState extends State<PetBuiltinPreview>
    with WidgetsBindingObserver {
  AssetBundle? _bundle;
  Map<String, List<(String, int)>> _actions = const {};
  List<(String, int)>? _frames;
  int _frame = 0;
  bool _visible = true;
  bool _resumed = true;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _resumed = lifecycle == null || lifecycle == AppLifecycleState.resumed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bundle = DefaultAssetBundle.of(context);
    if (!identical(_bundle, bundle)) {
      _bundle = bundle;
      _actions = const {};
      _stop();
      unawaited(_load(bundle));
    }
    _visible = TickerMode.valuesOf(context).enabled;
    if (!_visible) _stop();
  }

  @override
  void didUpdateWidget(covariant PetBuiltinPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.cue != oldWidget.cue) _playCue();
  }

  Future<void> _load(AssetBundle bundle) async {
    try {
      final manifest = jsonDecode(
        await bundle.loadString('$_motionDirectory/manifest.json'),
      );
      if (!mounted || !identical(_bundle, bundle) || manifest is! Map) return;
      final actions = <String, List<(String, int)>>{};
      final validFilename = RegExp(r'^[a-z]+-[0-9]{2,3}\.webp$');
      for (final entry in _actionFiles.entries) {
        final values = manifest[entry.value];
        if (values is! List || values.isEmpty || values.length > 64) continue;
        final frames = <(String, int)>[];
        var total = 0;
        for (final value in values) {
          if (value is! Map) break;
          final file = value['file'];
          final ms = value['durationMs'];
          if (file is! String ||
              !validFilename.hasMatch(file) ||
              ms is! int ||
              ms < 17 ||
              ms > 1000) {
            break;
          }
          total += ms;
          frames.add((file, ms));
        }
        if (frames.length == values.length &&
            (entry.key == 'idle' || total <= 6000)) {
          actions[entry.key] = frames;
        }
      }
      setState(() {
        _actions = actions;
        _playCue();
      });
    } catch (_) {
      // This preview is optional; the original still remains available.
    }
  }

  void _playCue() {
    _stop();
    if (!_visible || !_resumed) return;
    _frames = _actions[widget.cue?.$1];
    _scheduleNext();
  }

  void _scheduleNext() {
    final frames = _frames;
    if (frames == null ||
        (widget.cue?.$1 == 'drag' && _frame == frames.length - 1)) {
      return;
    }
    _timer = Timer(Duration(milliseconds: frames[_frame].$2), () {
      setState(() {
        if (++_frame == frames.length) _stop();
      });
      _scheduleNext();
    });
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    _frames = null;
    _frame = 0;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumed = state == AppLifecycleState.resumed;
    if (!_resumed) setState(_stop);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final frame = _frames?[_frame] ?? _actions['idle']?.firstOrNull;
    if (frame == null) return widget.fallback;
    return Image.asset(
      '$_motionDirectory/${frame.$1}',
      fit: widget.fit,
      gaplessPlayback: true,
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) => widget.fallback,
    );
  }
}
