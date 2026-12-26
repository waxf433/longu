import 'dart:math' as math;

import 'package:flutter/material.dart';

/// A small, local interaction surface shared by the room and ZIP preview.
/// Callbacks decide whether an action is recorded; dragging never records one.
class PetPreviewStage extends StatefulWidget {
  const PetPreviewStage({
    super.key,
    required this.height,
    required this.spriteSize,
    required this.sprite,
    this.onAction,
    this.character,
  });

  final double height;
  final double spriteSize;
  final Widget Function(BuildContext, (String, int)? cue) sprite;
  final ValueChanged<String>? onAction;
  final Object? character;

  @override
  State<PetPreviewStage> createState() => PetPreviewStageState();
}

class PetPreviewStageState extends State<PetPreviewStage>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(
    vsync: this,
    animationBehavior: AnimationBehavior.preserve,
  );
  (String, int)? _cue;
  int _sequence = 0;
  String? _reaction;
  Offset _offset = Offset.zero;
  bool _dragging = false;

  @override
  void didUpdateWidget(covariant PetPreviewStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.character != oldWidget.character) {
      _motion.stop();
      _cue = null;
      _reaction = null;
      _offset = Offset.zero;
      _dragging = false;
    }
  }

  /// Also used by the room's keyboard/screen reader friendly action buttons.
  void react(String action) {
    _motion.stop();
    setState(() {
      _dragging = false;
      _offset = Offset.zero;
      _cue = (action, ++_sequence);
      _reaction = action;
    });
    _motion.duration = const Duration(milliseconds: 720);
    _motion.forward(from: 0);
  }

  void _activate(String action) {
    final callback = widget.onAction;
    if (callback == null) return;
    react(action);
    callback(action);
  }

  void _startDrag() {
    final offset = _position;
    _motion.stop();
    setState(() {
      _dragging = true;
      _offset = offset;
      _reaction = null;
      _cue = ('drag', ++_sequence);
    });
  }

  void _endDrag() {
    if (!_dragging) return;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    setState(() {
      _dragging = false;
      _cue = null;
      if (reduceMotion) _offset = Offset.zero;
    });
    if (reduceMotion) return;
    _motion.duration = const Duration(milliseconds: 420);
    _motion.forward(from: 0);
  }

  Offset get _position => _dragging
      ? _offset
      : _offset * (1 - Curves.easeOutCubic.transform(_motion.value));

  static Offset _bounded(Offset offset, Size stage, double side) {
    final x = math.max(0.0, (stage.width - side) / 2);
    final y = math.max(0.0, (stage.height - side) / 2);
    return Offset(offset.dx.clamp(-x, x), offset.dy.clamp(-y, y));
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final canActivate = widget.onAction != null;
    final activate = canActivate ? () => _activate('pet') : null;
    return Semantics(
      container: true,
      label: '角色预览舞台',
      hint: canActivate ? '可轻点、双击或拖动角色' : '可拖动角色查看效果',
      button: canActivate,
      onTap: activate,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: activate,
        onDoubleTap: canActivate ? () => _activate('play') : null,
        child: SizedBox(
          height: widget.height,
          width: double.infinity,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final stage = constraints.biggest;
              final side = math.min(widget.spriteSize, stage.shortestSide);
              return AnimatedBuilder(
                animation: _motion,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  onPanStart: (_) => _startDrag(),
                  onPanUpdate: (details) {
                    if (!_dragging) return;
                    setState(() {
                      _offset = _bounded(_offset + details.delta, stage, side);
                    });
                  },
                  onPanEnd: (_) => _endDrag(),
                  onPanCancel: _endDrag,
                  child: SizedBox.square(
                    key: const ValueKey('pet-preview-sprite'),
                    dimension: side,
                    child: widget.sprite(context, reduceMotion ? null : _cue),
                  ),
                ),
                builder: (context, sprite) {
                  final reaction = _motion.isAnimating ? _reaction : null;
                  final progress = _motion.value;
                  final pulse = reaction == null || reduceMotion
                      ? 0.0
                      : math.sin(progress * math.pi);
                  final scale = side == 0
                      ? 1.0
                      : math.min(
                          stage.shortestSide / side,
                          1 + pulse * (reaction == 'feed' ? .05 : .03),
                        );
                  final lift = switch (reaction) {
                    'play' => 18.0,
                    'pet' => 8.0,
                    _ => 4.0,
                  };
                  final visualSide = side * scale;
                  final offset = _bounded(
                    _position + Offset(0, -lift * pulse),
                    stage,
                    visualSide,
                  );
                  return Stack(
                    alignment: Alignment.center,
                    children: [
                      Transform.translate(
                        offset: offset,
                        child: Transform.scale(scale: scale, child: sprite),
                      ),
                      if (reaction != null)
                        PositionedDirectional(
                          top: 8,
                          end: 8,
                          child: IgnorePointer(
                            child: ExcludeSemantics(
                              child: Icon(
                                switch (reaction) {
                                  'pet' => Icons.favorite_rounded,
                                  'feed' => Icons.restaurant_rounded,
                                  _ => Icons.auto_awesome_rounded,
                                },
                                size: 20,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}
