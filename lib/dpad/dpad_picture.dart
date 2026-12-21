import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'dpad_traversal.dart';
import 'focus_navigation_intent.dart';
import 'input_mode_tracker.dart';

class DpadPicture {
  DpadPicture({String debugLabel = 'picture', required this.ownsKey, this.onChanged, this.onKeyOnControls, this.controlsAlwaysShown = false}) {
    node = DirectionalShortcutFocusNode(debugLabel: debugLabel, consumesDirectionalKeys: (key) => node.hasPrimaryFocus && ownsKey(key));
  }

  final bool Function(LogicalKeyboardKey key) ownsKey;

  final VoidCallback? onChanged;

  final VoidCallback? onKeyOnControls;

  final bool controlsAlwaysShown;

  late final DirectionalShortcutFocusNode node;

  late final DpadRegionNode windowBar = DpadRegionNode(debugLabel: 'window buttons', onExit: _leaveWindowBar);
  FocusNode? _beforeWindow;

  DpadRegionNode? _menu;
  FocusNode? _opener;
  bool _attached = false;

  void attach() {
    if (_attached) return;
    _attached = true;
    node.addListener(_nodeChanged);
    FocusManager.instance.addEarlyKeyEventHandler(_anyKey);
  }

  void _nodeChanged() {
    onChanged?.call();
    if (controlsAlwaysShown && dpad && node.hasPrimaryFocus) toControls();
  }

  void watchMode(BuildContext context) {
    if (controlsAlwaysShown && InputModeTracker.isKeyboardMode(context) && node.hasPrimaryFocus) toControls();
  }

  void dispose() {
    if (_attached) FocusManager.instance.removeEarlyKeyEventHandler(_anyKey);
    node.dispose();
    windowBar.dispose();
  }

  static bool get dpad => InputModeTracker.currentMode == InputMode.keyboard;
  static bool get typing => FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() != null;

  bool get onPicture => node.hasPrimaryFocus;
  bool get onControls => node.hasFocus && !node.hasPrimaryFocus;

  DpadRegionNode? get menu => _menu;

  KeyEventResult _anyKey(KeyEvent event) {
    if (event is! KeyUpEvent && onControls) onKeyOnControls?.call();
    return KeyEventResult.ignored;
  }

  void toPicture() {
    if (onControls && !typing) node.requestFocus();
  }

  void toControls({bool Function()? shown}) {
    if (!dpad) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (node.context == null || !node.hasPrimaryFocus) return;
      final open = _menu;
      if (open != null && open.context != null) {
        Dpad.enter(open);
        return;
      }
      if (shown != null && !shown()) return;
      final scope = node.nearestScope;
      (scope == null ? null : Dpad.firstStop(scope, where: (stop) => !stop.ancestors.contains(windowBar)))?.requestFocus();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  bool backToPicture({bool shown = false}) {
    if (_menu != null || !dpad) return false;
    if (onControls) {
      node.requestFocus();
      return true;
    }
    return shown && onPicture;
  }

  void menuIs(DpadRegionNode? now, {VoidCallback? returned}) {
    if (identical(now, _menu)) return;
    final was = _menu;
    _menu = now;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (node.context == null || !dpad || !node.hasFocus) return;
      if (now != null) {
        if (was == null) {
          final from = FocusManager.instance.primaryFocus;
          _opener = identical(from, node) ? null : from;
        }
        if (identical(_menu, now)) Dpad.enter(now);
      } else if (_menu == null) {
        final back = _opener;
        _opener = null;
        if (back != null && Dpad.isStop(back)) {
          back.requestFocus();
          returned?.call();
        } else {
          node.requestFocus();
        }
      }
    });
  }

  bool toWindowBar(TraversalDirection direction) {
    if (direction != TraversalDirection.right || windowBar.context == null) return false;
    _beforeWindow = FocusManager.instance.primaryFocus;
    return Dpad.enter(windowBar);
  }

  bool _leaveWindowBar(TraversalDirection direction) {
    if (direction != TraversalDirection.left && direction != TraversalDirection.down) return false;
    final back = _beforeWindow;
    _beforeWindow = null;
    (back != null && Dpad.isStop(back) ? back : node).requestFocus();
    return true;
  }
}
