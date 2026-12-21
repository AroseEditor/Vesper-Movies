import 'package:flutter/widgets.dart';

class CoveredRouteFocusBoundary extends StatefulWidget {
  const CoveredRouteFocusBoundary({super.key, required this.child});

  final Widget child;

  static void requestInitialFocus(BuildContext context, FocusNode node) {
    final nodeContext = node.context;
    final holder = _coveredBoundaryAbove(nodeContext != null && nodeContext.mounted ? nodeContext : context);
    if (holder == null) {
      node.requestFocus();
      return;
    }
    holder._heldRequests
      ..remove(node)
      ..add(node);
  }

  static _CoveredRouteFocusBoundaryState? _coveredBoundaryAbove(BuildContext context) {
    _CoveredRouteFocusBoundaryState? covered;
    context.visitAncestorElements((element) {
      if (element is StatefulElement) {
        final state = element.state;
        if (state is _CoveredRouteFocusBoundaryState && state._covered) {
          covered = state;
          return false;
        }
      }
      return true;
    });
    return covered;
  }

  @override
  State<CoveredRouteFocusBoundary> createState() => _CoveredRouteFocusBoundaryState();
}

class _CoveredRouteFocusBoundaryState extends State<CoveredRouteFocusBoundary> {
  final _scope = FocusScopeNode(debugLabel: 'CoveredRouteFocusBoundary');
  bool _covered = false;

  List<FocusNode> _focusPathAtCover = const [];

  final _heldRequests = <FocusNode>[];

  @override
  void dispose() {
    _scope.dispose();
    super.dispose();
  }

  List<FocusNode> _focusPathBelowScope() {
    if (!_scope.hasFocus) return const [];
    return [
      for (FocusNode? node = FocusManager.instance.primaryFocus; node != null && node != _scope; node = node.parent)
        node,
    ];
  }

  bool _isAttachedBelowScope(FocusNode node) {
    for (FocusNode? ancestor = node.parent; ancestor != null; ancestor = ancestor.parent) {
      if (identical(ancestor, _scope)) return true;
    }
    return false;
  }

  FocusNode _restoreTarget(List<FocusNode> path) {
    for (final node in path) {
      if (!identical(node, path.first) && node is! FocusScopeNode) continue;
      if (_isAttachedBelowScope(node) && node.canRequestFocus) return node;
    }
    return _scope;
  }

  void _yieldFocusToCover(NavigatorState? navigator) {
    if (!mounted || !_covered) return;
    final navigatorScope = navigator?.focusNode.enclosingScope;
    if (navigatorScope == null) return;
    FocusScopeNode? routeScope = _scope.enclosingScope;
    while (routeScope != null && !identical(routeScope.enclosingScope, navigatorScope)) {
      routeScope = routeScope.enclosingScope;
    }
    routeScope?.unfocus(disposition: UnfocusDisposition.previouslyFocusedChild);
  }

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context);
    final covered = !(route?.isCurrent ?? true);
    if (!_covered && covered) {
      _focusPathAtCover = _focusPathBelowScope();
      if (_focusPathAtCover.isNotEmpty) {
        final navigator = route?.navigator;
        WidgetsBinding.instance.addPostFrameCallback((_) => _yieldFocusToCover(navigator));
      }
    } else if (_covered && !covered) {
      final path = _focusPathAtCover;
      _focusPathAtCover = const [];
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (!_scope.hasFocus) _restoreTarget(path).requestFocus();
        final held = List.of(_heldRequests);
        _heldRequests.clear();
        for (final node in held) {
          if (_isAttachedBelowScope(node)) CoveredRouteFocusBoundary.requestInitialFocus(context, node);
        }
      });
    }
    _covered = covered;
    return ExcludeFocus(
      excluding: covered,
      child: FocusScope(node: _scope, child: widget.child),
    );
  }
}
