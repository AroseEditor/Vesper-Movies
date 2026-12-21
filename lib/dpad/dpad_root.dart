import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../core/compat.dart' show tickersOn;
import '../core/platform/tizen_tv.dart' show LinuxTv;
import 'covered_route_focus_boundary.dart';
import 'dpad_navigator.dart';
import 'dpad_reveal.dart';
import 'dpad_traversal.dart';
import 'focus_chrome.dart';
import 'focus_theme.dart';
import 'input_mode_tracker.dart';
import 'key_event_utils.dart';
import 'tv_text_input.dart';

class DpadRoot extends StatefulWidget {
  const DpadRoot({super.key, required this.child, this.onBack});

  final Widget child;

  final VoidCallback? onBack;

  static const moveInterval = Duration(milliseconds: 80);

  static bool watchdog = kDebugMode;

  static void Function(String line) watchdogLog = (line) => debugPrint(line);

  @visibleForTesting
  static FocusNode? get debugRinged {
    final state = _DpadRootState._live;
    return state == null || state._ring.value == 0 ? null : state._foreign;
  }

  @visibleForTesting
  static Rect? get debugRingRect => _DpadRootState._live?._ringRect;

  @override
  State<DpadRoot> createState() => _DpadRootState();
}

Map<ShortcutActivator, VoidCallback> backBindings(VoidCallback action) => {
  for (final key in const [LogicalKeyboardKey.escape, LogicalKeyboardKey.goBack, LogicalKeyboardKey.browserBack, LogicalKeyboardKey.gameButtonB])
    SingleActivator(key, includeRepeats: false): action,
};

class DpadReturnObserver extends NavigatorObserver {
  final _from = Expando<FocusNode>('opened from');

  static int _closing = 0;
  static FocusNode? _instead;

  static void focusOnceClosed(FocusNode node) {
    final context = node.context;
    if (context == null || !context.mounted) return;
    Dpad.choose(node);
    if (_closing > 0) {
      _instead = node;
      return;
    }
    CoveredRouteFocusBoundary.requestInitialFocus(context, node);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final focus = FocusManager.instance.primaryFocus;
    final nav = navigator;
    if (focus == null || nav == null || !Dpad.isStop(focus)) return;
    if (focus.ancestors.contains(nav.focusNode)) return;
    _from[route] = focus;
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final from = _from[route];
    if (from == null) return;
    void restore() {
      if (InputModeTracker.currentMode == InputMode.keyboard && Dpad.isStop(from)) Dpad.giveFocus(from);
    }

    scheduleMicrotask(restore);
    final presses = Dpad.presses;
    if (route is TransitionRoute) {
      _closing++;
      route.completed.then((_) {
        _closing--;
        final to = _instead;
        _instead = null;
        if (to != null && (to.context?.mounted ?? false)) {
          Dpad.giveFocus(to);
          return;
        }
        if (Dpad.presses == presses) restore();
      });
    }
  }
}

class DpadBackScope extends StatefulWidget {
  const DpadBackScope({super.key, required this.onBack, required this.child});
  final bool Function() onBack;
  final Widget child;

  static final _live = <_DpadBackScopeState>[];

  static bool handle() {
    for (final scope in _live.reversed.toList()) {
      if (!scope.mounted) continue;
      if (!(ModalRoute.of(scope.context)?.isCurrent ?? true) || !tickersOn(scope.context)) continue;
      if (scope.widget.onBack()) return true;
    }
    return false;
  }

  @override
  State<DpadBackScope> createState() => _DpadBackScopeState();
}

class _DpadBackScopeState extends State<DpadBackScope> {
  @override
  void initState() {
    super.initState();
    DpadBackScope._live.add(this);
  }

  @override
  void dispose() {
    DpadBackScope._live.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _DpadRootState extends State<DpadRoot> with TickerProviderStateMixin {
  static _DpadRootState? _live;

  final _policy = DpadTraversalPolicy();
  late final _actions = <Type, Action<Intent>>{DirectionalFocusIntent: _MoveAction(this)};

  late final AnimationController _ring = AnimationController(vsync: this, duration: const Duration(milliseconds: 150), animationBehavior: AnimationBehavior.preserve);

  late final Ticker _follow = createTicker(_onFollowTick);
  final _moved = ValueNotifier<int>(0);
  Duration _followUntil = Duration.zero;
  Duration _followNow = Duration.zero;

  Rect? _ringRect;
  bool _ringLook = false;

  FocusNode? _foreign;
  bool _keyboardMode = false;

  FocusNode? _lastStop;
  Rect? _lastRect;
  FocusScopeNode? _lastScope;
  Timer? _healLater;
  DateTime _lastMove = DateTime.fromMillisecondsSinceEpoch(0);

  int _healTries = 0;

  LogicalKeyboardKey? _heldArrow;
  DateTime _heldSince = DateTime.fromMillisecondsSinceEpoch(0);

  FocusNode? _okOn;

  FocusScopeNode? _lastMenu;
  bool _menuCheckDue = false;

  @override
  void initState() {
    super.initState();
    _live = this;
    FocusManager.instance.addListener(_focusChanged);
    FocusManager.instance.addEarlyKeyEventHandler(_anyKey);
  }

  KeyEventResult _anyKey(KeyEvent event) {
    if (event is KeyDownEvent) Dpad.keyPressed();
    final key = event.logicalKey;
    if (key.isSelectKey) {
      if (event is KeyDownEvent) {
        _okOn = FocusManager.instance.primaryFocus;
      } else if (event is KeyRepeatEvent) {
        final on = _okOn;
        if (on != null && !identical(FocusManager.instance.primaryFocus, on)) return KeyEventResult.handled;
      } else {
        _okOn = null;
      }
    }
    if ((key.isSelectKey || key.isContextMenuKey) && event is! KeyRepeatEvent) _enterMenuSoon();
    if (key.isDpadDirection) {
      if (event is KeyDownEvent) {
        _heldArrow = event.logicalKey;
        _heldSince = clock.now();
      } else if (event is KeyUpEvent && event.logicalKey == _heldArrow) {
        _heldArrow = null;
      }
    }
    if (event is KeyDownEvent && event.logicalKey.isSelectKey && _keyboardMode && Dpad.openKeyboard()) return KeyEventResult.handled;
    return KeyEventResult.ignored;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final was = _keyboardMode;
    _keyboardMode = InputModeTracker.isKeyboardMode(context);
    _syncRing();
    if (_keyboardMode && !was) _healSoon();
    _watch();
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_focusChanged);
    FocusManager.instance.removeEarlyKeyEventHandler(_anyKey);
    if (identical(_live, this)) _live = null;
    _healLater?.cancel();
    _follow.dispose();
    _ring.dispose();
    _moved.dispose();
    super.dispose();
  }


  void _move(TraversalDirection direction) {
    final node = FocusManager.instance.primaryFocus;
    if (node == null) return;
    final menu = Dpad.menuToEnter(node);
    if (menu != null) {
      _lastMove = clock.now();
      Dpad.enterMenu(node, menu);
      return;
    }
    final typing = node.context?.findAncestorStateOfType<EditableTextState>() != null;
    if (!_keyboardMode && Dpad.isRest(node) && !typing) {
      final context = node.context;
      if (context != null && !(DpadReveal.ownerReveals[node] ?? false)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) DpadReveal.reveal(context);
        });
      }
      return;
    }
    final now = clock.now();
    final held = _heldArrow == null ? Duration.zero : now.difference(_heldSince);
    final interval = held < const Duration(milliseconds: 1200) ? DpadRoot.moveInterval : DpadRoot.moveInterval ~/ 2;
    if (now.difference(_lastMove) < interval) return;
    _lastMove = now;
    if (held < const Duration(seconds: 3)) {
      node.focusInDirection(direction);
    } else {
      Dpad.moveBy(node, direction, 3);
    }
  }


  KeyEventResult _leaveTextBox(KeyEvent event) {
    final node = FocusManager.instance.primaryFocus;
    final editable = node?.context?.findAncestorStateOfType<EditableTextState>();
    if (node == null || editable == null) return KeyEventResult.ignored;
    if (TvTextInput.applies && (View.maybeOf(context)?.viewInsets.bottom ?? 0) > 0) return KeyEventResult.handled;
    final value = editable.textEditingValue;
    final caret = value.selection;
    final oneLine = editable.widget.maxLines == 1;
    final atStart = !caret.isValid || (caret.isCollapsed && caret.baseOffset <= 0);
    final atEnd = !caret.isValid || (caret.isCollapsed && caret.baseOffset >= value.text.length);
    final key = event.logicalKey;
    final leaves = switch (key) {
      LogicalKeyboardKey.arrowLeft => atStart,
      LogicalKeyboardKey.arrowRight => atEnd,
      LogicalKeyboardKey.arrowUp => oneLine || atStart,
      _ => oneLine || atEnd,
    };
    if (!leaves) return KeyEventResult.ignored;
    final now = clock.now();
    if (now.difference(_lastMove) < DpadRoot.moveInterval) return KeyEventResult.handled;
    final direction = switch (key) {
      LogicalKeyboardKey.arrowLeft => TraversalDirection.left,
      LogicalKeyboardKey.arrowRight => TraversalDirection.right,
      LogicalKeyboardKey.arrowUp => TraversalDirection.up,
      _ => TraversalDirection.down,
    };
    if (!Dpad.move(node, direction)) return KeyEventResult.ignored;
    _lastMove = now;
    return KeyEventResult.handled;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event.logicalKey.isDpadDirection && event.isActionable) return _leaveTextBox(event);
    if (event is KeyDownEvent &&
        (event.logicalKey == LogicalKeyboardKey.select || event.logicalKey == LogicalKeyboardKey.gameButtonA) &&
        _keyboardMode &&
        Dpad.openKeyboard(force: true)) {
      return KeyEventResult.handled;
    }
    if (!event.logicalKey.isBackKey) return KeyEventResult.ignored;
    if (event is! KeyDownEvent) return KeyEventResult.handled;
    BackKeyCoordinator.markHandled();
    final focused = FocusManager.instance.primaryFocus;
    final context = focused?.context;
    if (_keyboardMode && focused != null && context?.findAncestorStateOfType<EditableTextState>() != null && Dpad.stepOut(focused)) {
      return KeyEventResult.handled;
    }
    if (context != null) {
      final dismiss = Actions.maybeFind<DismissIntent>(context);
      if (dismiss != null && dismiss.isEnabled(const DismissIntent())) {
        Actions.invoke(context, const DismissIntent());
        return KeyEventResult.handled;
      }
    }
    widget.onBack?.call();
    return KeyEventResult.handled;
  }


  void _focusChanged() {
    _syncRing();
    _watch();
    final node = FocusManager.instance.primaryFocus;
    TvTextInput.focused(node?.context?.findAncestorStateOfType<EditableTextState>() != null);
    final box = node?.context;
    if (LinuxTv.isTv && box != null && box.findAncestorStateOfType<EditableTextState>() != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!box.mounted || FocusManager.instance.primaryFocus != node) return;
            unawaited(Scrollable.ensureVisible(box, alignment: .15, duration: const Duration(milliseconds: 180)).catchError((Object _) {}));
          }));
    }
    final menu = _lastMenu;
    if (menu != null && (node == null || !(identical(node, menu) || node.ancestors.contains(menu)))) {
      _lastMenu = null;
      final stillOpen = (menu.context?.mounted ?? false) && menu.parent != null && menu.canRequestFocus;
      final back = _keyboardMode && !stillOpen ? Dpad.menuReturn(menu) : null;
      if (back != null && !identical(back, node)) {
        Dpad.giveFocus(back);
        return;
      }
    }
    final chosen = Dpad.takeChosen(node);
    if (node != null && Dpad.isRest(node)) {
      final was = _lastStop;
      final vanished = !chosen && was != null && !identical(was, node) && !(was.context?.mounted ?? false);
      if (_keyboardMode && vanished && identical(node.nearestScope, _lastScope) && _lastRect != null) {
        final near = Dpad.nearestStop(node.nearestScope!, _lastRect!);
        if (near != null && !identical(near, node)) {
          _lastStop = near;
          Dpad.giveFocus(near);
          return;
        }
      }
      Dpad.noteFocused(node);
      _healTries = 0;
      _lastStop = node;
      _lastRect = node.rect;
      _lastScope = node.nearestScope;
      _lastMenu = Dpad.menuOf(node);
      _healLater?.cancel();
      return;
    }
    if (_keyboardMode) _healSoon();
  }

  void _enterMenuSoon() {
    if (_menuCheckDue) return;
    _menuCheckDue = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _menuCheckDue = false;
      if (!mounted || InputModeTracker.currentMode != InputMode.keyboard) return;
      final node = FocusManager.instance.primaryFocus;
      final menu = node == null ? null : Dpad.menuToEnter(node);
      if (menu != null) Dpad.enterMenu(node!, menu);
    });
  }

  static FocusScopeNode? _pageOnTop(FocusScopeNode scope) {
    final at = scope.context;
    if (at == null || !at.mounted) return null;
    final route = ModalRoute.of(at);
    final navigator = route?.navigator;
    if (route == null || route.isCurrent || navigator == null || !navigator.mounted) return null;
    for (final child in navigator.focusNode.children) {
      final c = child.context;
      if (child is! FocusScopeNode || c == null || !c.mounted || !child.canRequestFocus) continue;
      if (ModalRoute.of(c)?.isCurrent ?? false) return child;
    }
    return null;
  }

  void _healSoon() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _heal());
    WidgetsBinding.instance.scheduleFrame();
  }

  void _heal() {
    _healLater?.cancel();
    if (!mounted || !_keyboardMode) return;
    final node = FocusManager.instance.primaryFocus;
    if (node != null && Dpad.isRest(node)) return;
    if (Dpad.choosing) return;
    var scope = node is FocusScopeNode ? node : (node?.nearestScope ?? FocusManager.instance.rootScope);
    while (scope.focusedChild is FocusScopeNode) {
      scope = scope.focusedChild! as FocusScopeNode;
    }
    final top = _pageOnTop(scope);
    if (top != null) {
      scope = top;
      while (scope.focusedChild is FocusScopeNode && scope.focusedChild!.canRequestFocus) {
        scope = scope.focusedChild! as FocusScopeNode;
      }
    }
    final view = View.maybeOf(context);
    final window = view == null ? null : Offset.zero & (view.physicalSize / view.devicePixelRatio);
    final was = _lastStop;
    FocusNode? target;
    if (was != null && !(was.context?.mounted ?? false) && identical(scope, _lastScope) && _lastRect != null) {
      target = Dpad.nearestStop(scope, _lastRect!);
    }
    final replaced = target != null;
    target ??= Dpad.firstStop(scope, window: window);
    if (target == null && _healTries >= 12 && !(window != null && Dpad.loadingInView(scope, window))) target = Dpad.firstStop(scope);
    if (target == null) _healTries++;
    if (target != null) {
      _healTries = 0;
      Dpad.giveFocus(target);
      if (!replaced) Dpad.placedFirst(target);
    } else {
      _healLater = Timer(const Duration(milliseconds: 120), _heal);
    }
  }


  Stopwatch? _lostFor;
  int _lostFrames = 0;
  String _lostOn = '';

  void _watch() {
    if (!DpadRoot.watchdog || !mounted) return;
    final node = FocusManager.instance.primaryFocus;
    final lost = _keyboardMode && (node == null || !Dpad.isRest(node));
    if (lost && _lostFor == null) {
      _lostFor = Stopwatch()..start();
      _lostFrames = 0;
      _lostOn = '';
      _countLostFrame();
    } else if (!lost && _lostFor != null) {
      if (_lostFrames > 1) DpadRoot.watchdogLog('D-pad: no focus for $_lostFrames frames (${_lostFor!.elapsedMilliseconds} ms) on $_lostOn');
      _lostFor = null;
    }
  }

  void _countLostFrame() {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (_lostFor == null || !mounted) return;
      if (_lostOn.isEmpty) _lostOn = _pageOf(FocusManager.instance.primaryFocus);
      _lostFrames++;
      if (_lostFrames == 30) {
        DpadRoot.watchdogLog('D-pad: no focus for 30 frames and counting, on $_lostOn');
        return;
      }
      _countLostFrame();
      SchedulerBinding.instance.scheduleFrame();
    });
  }

  static String _pageOf(FocusNode? node) {
    final context = node?.context;
    if (node == null || context == null) return 'no page (focus is on nothing at all)';
    if (context is! Element || !context.mounted) return "a page that has gone (focus is on '${node.debugLabel}')";
    bool named(Widget w) => RegExp(r'(Page|Shell|Screen|Sheet|Dialog|Panel|Menu|Picker)$').hasMatch(w.runtimeType.toString());
    String? found;
    if (node is FocusScopeNode) {
      var budget = 3000;
      void down(Element e) {
        if (found != null || --budget < 0) return;
        if (named(e.widget)) {
          found = e.widget.runtimeType.toString();
          return;
        }
        e.visitChildren(down);
      }

      context.visitChildren(down);
    }
    if (found == null) {
      context.visitAncestorElements((e) {
        if (named(e.widget)) found = e.widget.runtimeType.toString();
        return found == null;
      });
    }
    final label = node.debugLabel;
    return '${found ?? 'a page with no name'}${label == null ? '' : " (focus is on '$label')"}';
  }


  static bool _needsRing(FocusNode node) {
    final context = node.context;
    if (context == null || node is FocusScopeNode || node.skipTraversal) return false;
    if (DpadReveal.ownerReveals[node] ?? false) return false;
    if (node.traversalDescendants.isNotEmpty) return false;
    if (context.findAncestorStateOfType<EditableTextState>() != null) return false;
    return true;
  }

  void _syncRing() {
    final node = FocusManager.instance.primaryFocus;
    final show = _keyboardMode && node != null && _needsRing(node);
    if (show) {
      final arrived = !identical(_foreign, node);
      _foreign = node;
      _ring.forward();
      _keepFollowing();
      _lookAfterFrame();
      if (arrived) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final context = node.context;
          if (mounted && identical(_foreign, node) && node.hasPrimaryFocus && context != null) DpadReveal.reveal(context);
        });
        WidgetsBinding.instance.scheduleFrame();
      }
    } else if (_foreign != null) {
      if (node != null && _keyboardMode) {
        _ring.value = 0;
        _foreign = null;
      } else {
        _ring.reverse().whenCompleteOrCancel(() {
          if (_ring.isDismissed) _foreign = null;
        });
      }
    }
  }

  void _keepFollowing() {
    _followUntil = _followNow + const Duration(milliseconds: 400);
    if (!_follow.isActive) {
      _followNow = Duration.zero;
      _followUntil = const Duration(milliseconds: 400);
      _follow.start();
    }
  }

  void _lookAfterFrame() {
    if (_ringLook) return;
    _ringLook = true;
    WidgetsBinding.instance.addPostFrameCallback(_lookAtRing);
  }

  void _lookAtRing(Duration _) {
    _ringLook = false;
    final node = _foreign;
    if (!mounted || node == null) return;
    final context = node.context;
    final object = context is Element && context.mounted ? context.renderObject : null;
    if (object is RenderBox && object.attached && object.hasSize) {
      if (_ringPlace(object) != _ringRect) _moved.value++;
    }
    _lookAfterFrame();
  }

  final _painter = GlobalKey();

  Rect _ringPlace(RenderBox object) {
    final here = _painter.currentContext?.findRenderObject();
    var transform = object.getTransformTo(null);
    if (here is RenderBox && here.attached) {
      try {
        transform = object.getTransformTo(here);
      } catch (_) {}
    }
    return MatrixUtils.transformRect(transform, Offset.zero & object.size);
  }

  void _onFollowTick(Duration elapsed) {
    _followNow = elapsed;
    _moved.value++;
    if (elapsed > _followUntil || _foreign == null) _follow.stop();
  }

  bool _onScroll(ScrollNotification notification) {
    if (_foreign != null) _keepFollowing();
    return false;
  }

  @override
  Widget build(BuildContext context) => FocusTraversalGroup(
    policy: _policy,
    child: Actions(
      actions: _actions,
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onKey,
        child: NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: CustomPaint(
            key: _painter,
            foregroundPainter: _ForeignRing(this, FocusTheme.getFocusBorderColor(context)),
            child: widget.child,
          ),
        ),
      ),
    ),
  );
}

class _MoveAction extends Action<DirectionalFocusIntent> {
  _MoveAction(this.root);
  final _DpadRootState root;

  @override
  void invoke(DirectionalFocusIntent intent) => root._move(intent.direction);
}

class _ForeignRing extends CustomPainter {
  _ForeignRing(this.state, this.color) : super(repaint: Listenable.merge([state._ring, state._moved]));

  final _DpadRootState state;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final t = Curves.easeOutCubic.transform(state._ring.value);
    final node = state._foreign;
    final context = node?.context;
    final object = context is Element && context.mounted ? context.renderObject : null;
    if (t == 0 || object is! RenderBox || !object.attached || !object.hasSize) return;
    final rect = state._ringPlace(object);
    state._ringRect = rect;
    final radius = shapeAround(object) ?? const BorderRadius.all(Radius.circular(FocusTheme.defaultBorderRadius));
    final shape = radius.toRRect(rect);
    paintFocusGlow(canvas, shape, color, t);
    paintFocusRing(canvas, shape, color, t);
  }

  @override
  bool shouldRepaint(_ForeignRing old) => old.color != color;
}
