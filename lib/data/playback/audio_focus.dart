import 'dart:async';

import 'package:flutter/foundation.dart';

class AudioFocus {
  static final owner = ValueNotifier<Object?>(null);
  static VoidCallback? _pause;

  static void claim(Object who, VoidCallback pause) {
    if (owner.value != null && !identical(owner.value, who)) _pause?.call();
    owner.value = who;
    _pause = pause;
  }

  static void release(Object who) {
    if (!identical(owner.value, who)) return;
    _pause = null;
    scheduleMicrotask(() {
      if (identical(owner.value, who)) owner.value = null;
    });
  }
}
