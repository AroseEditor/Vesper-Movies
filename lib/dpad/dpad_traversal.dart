import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/widgets.dart';

import '../core/platform/tizen_tv.dart';
import 'dpad_reveal.dart';
import 'focus_navigation_intent.dart';
import 'input_mode_tracker.dart';

typedef DpadExit = bool Function(TraversalDirection direction);

class DpadRegionNode extends FocusScopeNode {
  DpadRegionNode({super.debugLabel, this.onExit});

  DpadExit? onExit;
}

class DpadRegion extends StatelessWidget {
  const DpadRegion({super.key, required this.node, required this.child});

  final DpadRegionNode node;
  final Widget child;

  @override
  Widget build(BuildContext context) => FocusScope(node: node, child: child);
}

class DpadRail extends StatefulWidget {
  const DpadRail({super.key, this.axis = Axis.horizontal, this.onEdge, required this.child});

  final Axis axis;

  final DpadExit? onEdge;
  final Widget child;

  @override
  State<DpadRail> createState() => DpadRailState();
}

class DpadRailState extends State<DpadRail> {
  FocusNode? remembered;

  FocusNode? enteredFrom;

  @override
  Widget build(BuildContext context) => _RailMarker(rail: this, child: widget.child);
}

class _RailMarker extends InheritedWidget {
  const _RailMarker({required this.rail, required super.child});
  final DpadRailState rail;

  @override
  bool updateShouldNotify(_RailMarker oldWidget) => false;
}

class _Stop {
  _Stop(this.node) : rect = node.rect;
  final FocusNode node;
  final Rect rect;

  DpadRailState? get rail {
    final found = node.context?.getInheritedWidgetOfExactType<_RailMarker>()?.rail;
    return found != null && found.mounted ? found : null;
  }
}

class _Seek {
  _Seek(this.from, this.direction, this.position, this.to);
  final FocusNode from;
  final TraversalDirection direction;
  ScrollPosition position;
  double to;
  int steps = 0;
}

class DpadStart extends StatefulWidget {
  const DpadStart({super.key, this.start = true, required this.child});
  final bool start;
  final Widget child;

  @override
  State<DpadStart> createState() => _DpadStartState();
}

class _DpadStartState extends State<DpadStart> {
  final _mark = FocusNode(debugLabel: 'start', canRequestFocus: false, skipTraversal: true);

  @override
  void initState() {
    super.initState();
    DpadReveal.startsPage[_mark] = widget.start;
  }

  @override
  void didUpdateWidget(DpadStart old) {
    super.didUpdateWidget(old);
    DpadReveal.startsPage[_mark] = widget.start;
  }

  @override
  void dispose() {
    _mark.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(focusNode: _mark, canRequestFocus: false, skipTraversal: true, child: widget.child);
}

class DpadLoading extends StatefulWidget {
  const DpadLoading({super.key, required this.child});
  final Widget child;

  @override
  State<DpadLoading> createState() => _DpadLoadingState();
}

class _DpadLoadingState extends State<DpadLoading> {
  static final live = <_DpadLoadingState>{};

  @override
  void initState() {
    super.initState();
    live.add(this);
  }

  @override
  void dispose() {
    live.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

abstract final class Dpad {
  static bool isStop(FocusNode? node) {
    if (node == null || !(node.context?.mounted ?? false) || node.parent == null) return false;
    if (node is FocusScopeNode || node.skipTraversal || !node.canRequestFocus) return false;
    if (DpadReveal.ownerReveals[node] ?? false) return true;
    return node.traversalDescendants.isEmpty;
  }

  static bool isRest(FocusNode? node) =>
      isStop(node) || (node is DirectionalShortcutFocusNode && (node.context?.mounted ?? false) && node.parent != null && node.canRequestFocus);

  static Iterable<FocusNode> stopsIn(FocusScopeNode scope) => scope.traversalDescendants.where((n) => identical(n.nearestScope, scope) && isStop(n) && !n.rect.isEmpty);

  static Iterable<FocusNode> stopsUnder(FocusScopeNode scope) sync* {
    if (!scope.canRequestFocus || !scope.descendantsAreFocusable) return;
    yield* _stopsUnderChildren(scope);
  }

  static Iterable<FocusNode> _stopsUnderChildren(FocusNode node) sync* {
    for (final child in node.children) {
      if (!child.descendantsAreFocusable) continue;
      if (isStop(child) && !child.rect.isEmpty) yield child;
      if (child is FocusScopeNode) {
        if (child.canRequestFocus) yield* _stopsUnderChildren(child);
      } else {
        yield* _stopsUnderChildren(child);
      }
    }
  }

  static FocusNode? firstStop(FocusScopeNode scope, {Rect? window, bool Function(FocusNode stop)? where}) {
    final all = [for (final n in stopsUnder(scope)) if (where == null || where(n)) n];
    bool marked(FocusNode n, Expando<bool> marks) => (marks[n] ?? false) || n.ancestors.takeWhile((a) => !identical(a, scope)).any((a) => !isStop(a) && (marks[a] ?? false));
    return _topLeft(all.where((n) => marked(n, DpadReveal.startsPage)), scope, window) ??
        _topLeft(all.where((n) => marked(n, DpadReveal.startsPageElse)), scope, window) ??
        _topLeft(all, scope, window);
  }

  static Rect? windowOf(FocusNode node) {
    final context = node.context;
    final view = context == null || !context.mounted ? null : View.maybeOf(context);
    return view == null ? null : Offset.zero & (view.physicalSize / view.devicePixelRatio);
  }

  static bool loadingInView(FocusScopeNode scope, Rect window) => _loadingWhere(scope, window.overlaps);

  static bool _loadingWhere(FocusScopeNode scope, bool Function(Rect) where) {
    final top = scope.context;
    if (top is! Element || !top.mounted) return false;
    for (final p in _DpadLoadingState.live) {
      if (!p.mounted) continue;
      final box = p.context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final rect = MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
      if (rect.isEmpty || !where(rect)) continue;
      var under = false;
      var hidden = false;
      p.context.visitAncestorElements((e) {
        final w = e.widget;
        if ((w is Offstage && w.offstage) || (w is TickerMode && !w.enabled)) {
          hidden = true;
          return false;
        }
        under = identical(e, top);
        return !under;
      });
      if (under && !hidden) return true;
    }
    return false;
  }

  static FocusNode? firstShown(FocusScopeNode scope) {
    final window = windowOf(scope);
    if (window != null && loadingInView(scope, window)) return firstStop(scope, window: window);
    return firstStop(scope);
  }

  static FocusNode? _topLeft(Iterable<FocusNode> stops, FocusScopeNode scope, Rect? window) {
    FocusNode? best;
    for (final n in stops) {
      final r = n.rect;
      if (window != null && !window.overlaps(r)) continue;
      if (n.ancestors.takeWhile((a) => !identical(a, scope)).any(isStop)) continue;
      if (best == null) {
        best = n;
        continue;
      }
      final b = best.rect;
      final sameLine = (r.top - b.top).abs() < math.min(r.height, b.height) / 2;
      if (sameLine ? r.left < b.left : r.top < b.top) best = n;
    }
    return best;
  }

  static FocusNode? _provisional;

  static void placedFirst(FocusNode? node) => _provisional = node == null || (DpadReveal.startsPage[node] ?? false) ? null : node;

  static void keyPressed() {
    _provisional = null;
    presses++;
  }

  static int presses = 0;

  static void startArrived(FocusNode start) {
    final held = _provisional;
    if (held == null) return;
    if (!held.hasPrimaryFocus) {
      _provisional = null;
      return;
    }
    final scope = held.nearestScope;
    if (scope == null || !isStop(start) || !start.ancestors.contains(scope)) return;
    if (start.ancestors.takeWhile((a) => !identical(a, scope)).any(isStop)) return;
    _provisional = null;
    start.requestFocus();
  }

  static bool _startsWithin(FocusNode node, FocusNode within) =>
      (DpadReveal.startsPage[node] ?? false) || node.ancestors.takeWhile((a) => !identical(a, within)).any((a) => !isStop(a) && (DpadReveal.startsPage[a] ?? false));

  static void stopArrived(FocusNode node) {
    if (_provisional == null || _recheck) return;
    _recheck = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _recheck = false;
      final held = _provisional;
      if (held == null || InputModeTracker.currentMode != InputMode.keyboard) return;
      if (!held.hasPrimaryFocus) {
        _provisional = null;
        return;
      }
      final scope = held.nearestScope;
      final first = scope == null ? null : firstStop(scope);
      if (first == null || identical(first, held)) return;
      giveFocus(first);
      placedFirst(first);
    });
  }

  static bool _recheck = false;

  static FocusNode? nearestStop(FocusScopeNode scope, Rect was) {
    FocusNode? best;
    var bestD = double.infinity;
    for (final n in stopsUnder(scope)) {
      final d = (n.rect.center - was.center).distanceSquared;
      if (d < bestD) {
        bestD = d;
        best = n;
      }
    }
    return best;
  }

  static bool enter(FocusScopeNode scope, {FocusNode? prefer}) {
    if (!(scope.context?.mounted ?? false) || scope.parent == null || !scope.canRequestFocus) return false;
    if (prefer != null && isStop(prefer)) {
      giveFocus(prefer);
      return true;
    }
    var inner = scope;
    while (inner.focusedChild is FocusScopeNode && inner.focusedChild!.canRequestFocus) {
      inner = inner.focusedChild! as FocusScopeNode;
    }
    final was = inner.focusedChild;
    if (was != null && isStop(was)) {
      giveFocus(was);
    } else {
      final first = firstShown(inner) ?? firstShown(scope);
      giveFocus(first ?? scope);
      placedFirst(first);
    }
    return true;
  }

  static bool stepOut(FocusNode node) {
    for (final d in const [TraversalDirection.down, TraversalDirection.up, TraversalDirection.right, TraversalDirection.left]) {
      final scope = node.nearestScope;
      final target = scope == null ? null : _target(node, d, scope);
      if (target != null) {
        _focus(target);
        return true;
      }
    }
    return false;
  }

  static bool _isAncestor(FocusNode a, FocusNode of) {
    for (FocusNode? p = of.parent; p != null; p = p.parent) {
      if (identical(p, a)) return true;
    }
    return false;
  }

  static FocusNode? _container(FocusNode node, FocusScopeNode scope) {
    for (FocusNode? p = node.parent; p != null && !identical(p, scope); p = p.parent) {
      if (isStop(p)) return p;
    }
    return null;
  }


  static FocusScopeNode? menuOf(FocusNode node) {
    for (FocusNode? n = node; n != null; n = n.parent) {
      if (n is FocusScopeNode && isMenu(n)) return n;
    }
    return null;
  }

  static bool isMenu(FocusScopeNode scope) {
    final context = scope.context;
    if (!scope.skipTraversal || context == null || !context.mounted) return false;
    final controller = MenuController.maybeOf(context);
    if (controller == null) return false;
    final outer = scope.enclosingScope?.context;
    return outer == null || !outer.mounted || !identical(MenuController.maybeOf(outer), controller);
  }

  static FocusScopeNode? menuToEnter(FocusNode from) {
    if (menuOf(from) != null) return null;
    for (final n in FocusManager.instance.rootScope.descendants) {
      if (n is FocusScopeNode && n.canRequestFocus && isMenu(n) && (MenuController.maybeOf(n.context!)?.isOpen ?? false)) return n;
    }
    return null;
  }

  static final _openers = Expando<(FocusNode, Rect, FocusScopeNode?)>('menu opened from');

  static bool enterMenu(FocusNode from, FocusScopeNode menu) {
    var back = isStop(from) ? from : null;
    if (back == null) {
      final controller = MenuController.maybeOf(menu.context!);
      for (final n in FocusManager.instance.rootScope.descendants) {
        if (isStop(n) && menuOf(n) == null && identical(MenuController.maybeOf(n.context!), controller)) {
          back = n;
          break;
        }
      }
    }
    _openers[menu] = back == null ? null : (back, back.rect, back.nearestScope);
    return enter(menu);
  }

  static FocusNode? menuReturn(FocusScopeNode menu) {
    final from = _openers[menu];
    if (from == null) return null;
    final (opener, rect, scope) = from;
    if (isStop(opener)) return opener;
    if (scope == null || !(scope.context?.mounted ?? false) || scope.parent == null) return null;
    return nearestStop(scope, rect);
  }

  static bool move(FocusNode from, TraversalDirection direction) {
    final menu = menuToEnter(from);
    if (menu != null) return enterMenu(from, menu);
    final scope = from.nearestScope;
    if (scope == null) return false;
    final target = _target(from, direction, scope);
    if (target != null) {
      _focus(target);
      return true;
    }
    if (_seek(from, direction)) return true;
    return _exit(from, direction, scope);
  }


  static _Seek? _seeking;

  static FocusNode? _foundNothingFrom;
  static TraversalDirection? _foundNothingWay;
  static int _foundNothingIn = -1;

  static bool _seek(FocusNode from, TraversalDirection direction) {
    final was = _seeking;
    if (was != null && identical(was.from, from) && was.direction == direction) return true;
    if (identical(_foundNothingFrom, from) && _foundNothingWay == direction && _foundNothingIn == presses) return false;
    final context = from.context, scope = from.nearestScope;
    if (context == null || scope == null) return false;
    final here = from.rect;
    if (direction != TraversalDirection.up && _loadingWhere(scope, (r) => _isCandidate(here, r, direction))) {
      return false;
    }
    final step = DpadReveal.scrollOn(context, direction);
    if (step == null) return false;
    final seek = _seeking = _Seek(from, direction, step.$1, step.$2);
    _seekFrame(seek);
    return true;
  }

  static void _seekFrame(_Seek seek) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!identical(_seeking, seek)) return;
      final from = seek.from, context = from.context;
      final scope = from.nearestScope;
      if (!from.hasPrimaryFocus || !isStop(from) || scope == null || context == null) {
        _seeking = null;
        return;
      }
      final target = _target(from, seek.direction, scope);
      if (target != null) {
        _seeking = null;
        _focus(target);
        return;
      }
      final p = seek.position;
      if (p.hasPixels && (p.pixels - seek.to).abs() > 0.5 && p.isScrollingNotifier.value) {
        _seekFrame(seek);
        return;
      }
      final step = ++seek.steps < 8 ? DpadReveal.scrollOn(context, seek.direction) : null;
      if (step != null) {
        seek
          ..position = step.$1
          ..to = step.$2;
        _seekFrame(seek);
        return;
      }
      _seeking = null;
      _foundNothingFrom = from;
      _foundNothingWay = seek.direction;
      _foundNothingIn = presses;
      DpadReveal.reveal(context);
      _exit(from, seek.direction, scope);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  static bool moveBy(FocusNode from, TraversalDirection direction, int steps) {
    if (menuToEnter(from) != null) return move(from, direction);
    final scope = from.nearestScope;
    if (scope == null) return false;
    var at = from;
    for (var i = 0; i < steps; i++) {
      final next = _target(at, direction, scope);
      if (next == null) break;
      at = next;
    }
    if (identical(at, from)) return move(from, direction);
    _focus(at);
    return true;
  }

  static void _focus(FocusNode target) {
    final rail = _Stop(target).rail;
    if (rail != null) rail.remembered = target;
    giveFocus(target);
  }

  static bool get _softKeyboard => !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS || LinuxTv.isTv);
  static FocusNode? _quietBox;

  static FocusNode? _chosen;

  static bool takeChosen(FocusNode? node) {
    final was = node != null && identical(_chosen, node);
    _chosen = null;
    return was;
  }

  static FocusNode? _coming;
  static DateTime _comingAt = DateTime(2000);

  static bool get choosing {
    final c = _coming;
    if (c == null) return false;
    if (c.hasPrimaryFocus || !c.canRequestFocus || !(c.context?.mounted ?? false) || clock.now().difference(_comingAt) > const Duration(seconds: 2)) {
      _coming = null;
      return false;
    }
    return true;
  }

  static void choose(FocusNode node) {
    _chosen = node;
    _coming = node;
    _comingAt = clock.now();
  }

  static void giveFocus(FocusNode node) {
    _chosen = node;
    final editable = _softKeyboard && InputModeTracker.currentMode == InputMode.keyboard ? node.context?.findAncestorStateOfType<EditableTextState>() : null;
    if (editable != null) {
      final text = editable.widget.controller;
      if (!text.selection.isValid) text.selection = TextSelection.collapsed(offset: text.text.length);
    }
    node.requestFocus();
    if (editable == null) return;
    node.consumeKeyboardToken();
    _quietBox = node;
  }

  static bool openKeyboard({bool force = false}) {
    final node = FocusManager.instance.primaryFocus;
    if (!_softKeyboard || node == null) return false;
    if (!force && !identical(node, _quietBox)) return false;
    final editable = node.context?.findAncestorStateOfType<EditableTextState>();
    if (editable == null) return false;
    _quietBox = null;
    editable.requestKeyboard();
    return true;
  }

  static void noteFocused(FocusNode node) {
    if (!isStop(node)) return;
    final rail = _Stop(node).rail;
    if (rail != null) rail.remembered = node;
  }

  static bool _exit(FocusNode from, TraversalDirection direction, FocusScopeNode scope) {
    final rail = _Stop(from).rail;
    final along = rail != null && _isAlong(rail.widget.axis, direction);
    if (along && (rail.widget.onEdge?.call(direction) ?? false)) return true;
    for (FocusScopeNode? s = scope; s != null; s = s.enclosingScope) {
      if (isMenu(s)) return false;
      if (s is DpadRegionNode && (s.onExit?.call(direction) ?? false)) return true;
    }
    return false;
  }

  static bool _isAlong(Axis axis, TraversalDirection d) =>
      axis == Axis.horizontal ? (d == TraversalDirection.left || d == TraversalDirection.right) : (d == TraversalDirection.up || d == TraversalDirection.down);

  static FocusNode? _target(FocusNode from, TraversalDirection direction, FocusScopeNode scope, {bool stepIn = true}) {
    final here = _Stop(from);
    final horizontal = direction == TraversalDirection.left || direction == TraversalDirection.right;
    final all = [for (final n in stopsIn(scope)) if (!identical(n, from)) _Stop(n)];
    final outer = _container(from, scope);
    final rail = here.rail;

    if (stepIn && direction == TraversalDirection.right) {
      final inside = [for (final s in all) if (identical(_container(s.node, scope), from)) s];
      if (inside.isNotEmpty) {
        for (final s in inside) {
          if (_startsWithin(s.node, from)) return s.node;
        }
        inside.sort((a, b) => a.rect.left.compareTo(b.rect.left));
        return inside.first.node;
      }
    }

    if (outer != null && horizontal) {
      final siblings = [for (final s in all) if (identical(_container(s.node, scope), outer)) s];
      final best = _best(here.rect, siblings, direction, beamOnly: true);
      if (best != null) return best.node;
      if (direction == TraversalDirection.left) return outer;
      return _target(outer, direction, scope, stepIn: false);
    }

    if (outer != null) {
      final lines = [for (final s in all) if (identical(_container(s.node, scope), outer) && !_sameLine(here.rect, s.rect, Axis.horizontal)) s];
      final best = _best(here.rect, lines, direction, beamOnly: false);
      if (best != null) return best.node;
    }

    Iterable<_Stop> candidates = all.where((s) => !_isAncestor(from, s.node) && !_isAncestor(s.node, from));
    if (outer != null) {
      candidates = candidates.where((s) => !identical(s.node, outer) && !_isAncestor(outer, s.node));
    }

    if (rail != null && _isAlong(rail.widget.axis, direction)) {
      final own = [for (final s in candidates) if (identical(s.rail, rail)) s];
      final best = _best(here.rect, own, direction, beamOnly: false);
      if (best != null) return best.node;
      if (horizontal) {
        final beside = [for (final s in candidates) if (s.rail == null) s];
        return _best(here.rect, beside, direction, beamOnly: true)?.node;
      }
    }

    if (rail != null) candidates = candidates.where((s) => !identical(s.rail, rail) || !_sameLine(here.rect, s.rect, rail.widget.axis));

    bool listBeside(_Stop s) =>
        !horizontal &&
        s.rail != null &&
        !identical(s.rail, rail) &&
        _isAlong(s.rail!.widget.axis, direction) &&
        !_beamsOverlap(here.rect, s.rect, direction) &&
        !_beamsOverlap(here.rect, _railBox(s.rail!) ?? s.rect, direction);
    final top = [for (final s in candidates) if (_container(s.node, scope) == null && !listBeside(s)) s];
    final nested = [for (final s in candidates) if (_container(s.node, scope) != null) s];
    _Stop? best;
    if (outer != null && !horizontal) best = _best(here.rect, nested, direction, beamOnly: true);
    best ??= _best(here.rect, top, direction, beamOnly: horizontal);
    if (best == null && horizontal) best = _listBeside(here, top, direction, rail);
    if (best == null && horizontal && rail != null && !_isAlong(rail.widget.axis, direction)) {
      final back = rail.enteredFrom;
      if (back != null && isStop(back) && identical(back.nearestScope, scope) && _isCandidate(here.rect, back.rect, direction)) return back;
      final box = rail.context.findRenderObject();
      if (box is RenderBox && box.hasSize) {
        best = _best(MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size), top, direction, beamOnly: true);
      }
    }
    if (best == null) return null;

    final into = best.rail;
    if (into != null && !identical(into, rail) && !_isAlong(into.widget.axis, direction)) {
      into.enteredFrom = from;
      for (final s in top) {
        if (identical(s.rail, into) && ((DpadReveal.startsPageElse[s.node] ?? false) || (DpadReveal.entersRail[s.node] ?? false))) return s.node;
      }
      final was = into.remembered;
      if (was != null &&
          was.context != null &&
          isStop(was) &&
          identical(was.nearestScope, scope) &&
          (into.widget.axis == Axis.vertical || _beamsOverlap(here.rect, was.rect, direction))) {
        return was;
      }
    }
    return best.node;
  }

  static _Stop? _listBeside(_Stop from, List<_Stop> stops, TraversalDirection direction, DpadRailState? own) {
    final spans = <DpadRailState, Rect>{};
    for (final s in stops) {
      final r = s.rail;
      if (r == null || identical(r, own) || _isAlong(r.widget.axis, direction) || spans.containsKey(r)) continue;
      spans[r] = _railBox(r) ?? s.rect;
    }
    DpadRailState? list;
    for (final level in const [true, false]) {
      for (final e in spans.entries) {
        if (!_isCandidate(from.rect, e.value, direction) || (level && !_beamsOverlap(from.rect, e.value, direction))) continue;
        if (list == null || _isBetter(from.rect, e.value, spans[list]!, direction)) list = e.key;
      }
      if (list != null) break;
    }
    if (list == null) return null;
    _Stop? best;
    var bestD = double.infinity;
    for (final s in stops) {
      if (!identical(s.rail, list)) continue;
      final d = (s.rect.center - from.rect.center).distanceSquared;
      if (d < bestD) {
        bestD = d;
        best = s;
      }
    }
    return best;
  }

  static Rect? _railBox(DpadRailState rail) {
    final box = rail.context.findRenderObject();
    return box is RenderBox && box.hasSize && box.attached ? MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size) : null;
  }

  static bool _sameLine(Rect a, Rect b, Axis axis) {
    final overlap = axis == Axis.horizontal ? math.min(a.bottom, b.bottom) - math.max(a.top, b.top) : math.min(a.right, b.right) - math.max(a.left, b.left);
    final least = axis == Axis.horizontal ? math.min(a.height, b.height) : math.min(a.width, b.width);
    return overlap > least / 2;
  }


  static _Stop? _best(Rect from, Iterable<_Stop> stops, TraversalDirection d, {required bool beamOnly}) {
    _Stop? best;
    for (final s in stops) {
      if (!_isCandidate(from, s.rect, d)) continue;
      if (beamOnly && !_beamsOverlap(from, s.rect, d)) continue;
      if (best == null || _isBetter(from, s.rect, best.rect, d)) best = s;
    }
    return best;
  }

  static bool _horizontal(TraversalDirection d) => d == TraversalDirection.left || d == TraversalDirection.right;

  static bool _isCandidate(Rect from, Rect to, TraversalDirection d) => switch (d) {
    TraversalDirection.left => (from.right > to.right || from.left >= to.right) && from.left > to.left,
    TraversalDirection.right => (from.left < to.left || from.right <= to.left) && from.right < to.right,
    TraversalDirection.up => (from.bottom > to.bottom || from.top >= to.bottom) && from.top > to.top,
    TraversalDirection.down => (from.top < to.top || from.bottom <= to.top) && from.bottom < to.bottom,
  };

  static bool _beamsOverlap(Rect from, Rect to, TraversalDirection d) =>
      _horizontal(d) ? (to.bottom > from.top && to.top < from.bottom) : (to.right > from.left && to.left < from.right);

  static bool _isBeyond(Rect from, Rect to, TraversalDirection d) => switch (d) {
    TraversalDirection.left => from.left >= to.right,
    TraversalDirection.right => from.right <= to.left,
    TraversalDirection.up => from.top >= to.bottom,
    TraversalDirection.down => from.bottom <= to.top,
  };

  static double _major(Rect from, Rect to, TraversalDirection d) => math.max(0, switch (d) {
    TraversalDirection.left => from.left - to.right,
    TraversalDirection.right => to.left - from.right,
    TraversalDirection.up => from.top - to.bottom,
    TraversalDirection.down => to.top - from.bottom,
  });

  static double _majorToFarEdge(Rect from, Rect to, TraversalDirection d) => math.max(1, switch (d) {
    TraversalDirection.left => from.left - to.left,
    TraversalDirection.right => to.right - from.right,
    TraversalDirection.up => from.top - to.top,
    TraversalDirection.down => to.bottom - from.bottom,
  });

  static double _minor(Rect from, Rect to, TraversalDirection d) => _horizontal(d)
      ? (from.center.dy >= to.top && from.center.dy <= to.bottom ? 0 : (from.center.dy - to.center.dy).abs())
      : (from.center.dx >= to.left && from.center.dx <= to.right ? 0 : (from.center.dx - to.center.dx).abs());

  static bool _beamBeats(Rect from, Rect a, Rect b, TraversalDirection d) {
    final aIn = _beamsOverlap(from, a, d), bIn = _beamsOverlap(from, b, d);
    if (bIn || !aIn) return false;
    if (!_isBeyond(from, b, d)) return true;
    if (_horizontal(d)) return true;
    return _major(from, a, d) < _majorToFarEdge(from, b, d);
  }

  static bool _isBetter(Rect from, Rect a, Rect b, TraversalDirection d) {
    if (_beamBeats(from, a, b, d)) return true;
    if (_beamBeats(from, b, a, d)) return false;
    double weighed(Rect r) {
      final major = _major(from, r, d), minor = _minor(from, r, d);
      return 13 * major * major + minor * minor;
    }

    return weighed(a) < weighed(b);
  }
}

class DpadTraversalPolicy extends ReadingOrderTraversalPolicy {
  DpadTraversalPolicy() : super(requestFocusCallback: _plainRequest);

  static void _plainRequest(FocusNode node, {ScrollPositionAlignmentPolicy? alignmentPolicy, double? alignment, Duration? duration, Curve? curve}) => node.requestFocus();

  @override
  // ignore: must_call_super
  bool inDirection(FocusNode currentNode, TraversalDirection direction) {
    if (!Dpad.isStop(currentNode)) {
      final scope = currentNode is FocusScopeNode ? currentNode : currentNode.nearestScope;
      if (scope == null) return false;
      final first = Dpad.firstShown(scope);
      if (first == null) return Dpad._exit(currentNode, direction, scope);
      first.requestFocus();
      return true;
    }
    return Dpad.move(currentNode, direction);
  }
}
