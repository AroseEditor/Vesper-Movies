import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show KeyEventResult, VoidCallback;

import 'dpad_navigator.dart';

class DpadSelectLongPressController {
  static const defaultDuration = Duration(milliseconds: 500);

  Timer? _timer;
  bool _isKeyDown = false;

  KeyEventResult handleKeyEvent(
    KeyEvent event, {
    Duration duration = defaultDuration,
    required bool Function() isOwnerActive,
    required VoidCallback onShortPress,
    required VoidCallback onLongPress,
  }) {
    if (!event.logicalKey.isSelectKey) return KeyEventResult.ignored;

    if (event is KeyDownEvent) {
      if (!_isKeyDown) {
        _isKeyDown = true;
        _timer?.cancel();
        _timer = Timer(duration, () {
          if (!isOwnerActive() || !_isKeyDown) return;
          SelectKeyUpSuppressor.suppressSelectUntilKeyUp();
          onLongPress();
        });
      }
      return KeyEventResult.handled;
    }

    if (event is KeyRepeatEvent) return KeyEventResult.handled;

    if (event is KeyUpEvent) {
      final timerWasActive = _timer?.isActive ?? false;
      _timer?.cancel();
      if (timerWasActive && _isKeyDown) onShortPress();
      _isKeyDown = false;
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  void reset() {
    _timer?.cancel();
    _isKeyDown = false;
  }

  void dispose() => reset();
}
