import 'dart:async';

import 'package:flutter/services.dart';

/// Best-effort status only. Does not start a pet, ask for permissions, store
/// project data or affect the task controller when the platform is unavailable.
class PetTaskFeedback {
  PetTaskFeedback({this.channel = const MethodChannel('com.longu.ll/pet')});

  final MethodChannel channel;
  String? _last;

  void update(String? status) {
    if (status == null || status == _last) return;
    _last = status;
    unawaited(_show(status));
  }

  Future<void> _show(String status) async {
    try {
      await channel.invokeMethod<void>('showPetTaskStatus', status);
    } on MissingPluginException {
      // Web and older Android hosts do not have a floating companion bridge.
    } on PlatformException {
      // Feedback is non-critical and is never retried.
    }
  }
}
