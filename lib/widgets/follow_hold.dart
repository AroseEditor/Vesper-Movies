import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart' show KeyUpEvent;
import 'package:flutter/widgets.dart';

class FollowHold {
  FollowHold({this.hold = const Duration(seconds: 5)});

  final Duration hold;
  DateTime? _until;

  bool get held {
    final until = _until;
    return until != null && DateTime.now().isBefore(until);
  }

  void touched() => _until = DateTime.now().add(hold);

  void release() => _until = null;

  Widget watch({required Widget child}) => NotificationListener<UserScrollNotification>(
    onNotification: (n) {
      if (n.direction != ScrollDirection.idle) touched();
      return false;
    },
    child: Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (event is! KeyUpEvent) touched();
        return KeyEventResult.ignored;
      },
      child: child,
    ),
  );
}
