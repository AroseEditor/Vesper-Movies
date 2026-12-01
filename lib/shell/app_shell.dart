import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/update_check.dart';
import '../core/update_dialog.dart';
import '../design/colors.dart';
import 'bottom_dock.dart';
import 'destinations.dart';
import 'input_mode.dart';
import 'rail_visibility.dart';
import 'top_nav_bar.dart';

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  final FocusScopeNode _railScope = FocusScopeNode(debugLabel: 'rail');
  final FocusScopeNode _bodyScope = FocusScopeNode(debugLabel: 'body');
  final List<FocusNode> _railNodes = [
    for (final destination in AppDestination.values) FocusNode(debugLabel: destination.label),
  ];

  @override
  void dispose() {
    _railScope.dispose();
    _bodyScope.dispose();
    for (final node in _railNodes) {
      node.dispose();
    }
    super.dispose();
  }

  void _focusRail() {
    final index = widget.navigationShell.currentIndex;
    if (index >= 0 && index < _railNodes.length) {
      _railNodes[index].requestFocus();
    } else {
      _railScope.requestFocus();
    }
  }

  // The nav bar is horizontal (top), so the handoff between it and the body
  // happens on the vertical axis.
  KeyEventResult _bodyKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.arrowUp) {
      return KeyEventResult.ignored;
    }
    final focused = FocusManager.instance.primaryFocus;
    if (focused == null || !focused.focusInDirection(TraversalDirection.up)) {
      _focusRail();
    }
    return KeyEventResult.handled;
  }

  KeyEventResult _railKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.arrowDown) {
      return KeyEventResult.ignored;
    }
    _bodyScope.requestFocus();
    return KeyEventResult.handled;
  }

  void _back(InputMode mode) {
    if (mode.isTv && !_railScope.hasFocus) {
      _focusRail();
      return;
    }
    if (widget.navigationShell.currentIndex != 0) {
      _select(0);
      return;
    }
    SystemNavigator.pop();
  }

  void _select(int index) {
    widget.navigationShell.goBranch(
      index,
      initialLocation: index == widget.navigationShell.currentIndex,
    );
  }

  bool _updateNoticeShown = false;

  void _announceUpdate(UpdateInfo? info) {
    if (_updateNoticeShown || info == null || !info.isNewer || !mounted) return;
    _updateNoticeShown = true;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 10),
        backgroundColor: VesperColors.surfaceRaised,
        content: Text('Vesper ${info.latest} is available.'),
        action: SnackBarAction(
          label: 'Get it',
          textColor: VesperColors.accent,
          onPressed: () => showUpdateDialog(context, info),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mode = ref.watch(inputModeProvider);
    final railHidden = ref.watch(railHiddenProvider);
    ref.listen(updateCheckProvider, (_, next) => _announceUpdate(next.value));

    FocusManager.instance.highlightStrategy = mode.isTv
        ? FocusHighlightStrategy.alwaysTraditional
        : FocusHighlightStrategy.automatic;

    final orientation = MediaQuery.orientationOf(context);
    final usesTopBar =
        !railHidden &&
        (mode.isTv || mode.isDesktop || (mode.isTouch && orientation == Orientation.landscape));
    final usesBottomDock = !railHidden && mode.isTouch && orientation == Orientation.portrait;

    final body = widget.navigationShell;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: VesperColors.canvas,
      ),
      child: InputModeScope(
        mode: mode,
        child: PopScope(
          canPop: !mode.isTv && widget.navigationShell.currentIndex == 0,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _back(mode);
          },
          child: Scaffold(
            backgroundColor: VesperColors.canvas,
            body: Stack(
              children: [
                Positioned.fill(
                  child: Padding(
                    padding: EdgeInsets.only(top: usesTopBar ? TopNavBar.height : 0),
                    child: FocusScope(
                      node: _bodyScope,
                      child: Focus(
                        canRequestFocus: false,
                        skipTraversal: true,
                        onKeyEvent: usesTopBar ? _bodyKey : null,
                        child: body,
                      ),
                    ),
                  ),
                ),
                if (usesTopBar)
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    child: Focus(
                      canRequestFocus: false,
                      skipTraversal: true,
                      onKeyEvent: _railKey,
                      child: TopNavBar(
                        currentIndex: widget.navigationShell.currentIndex,
                        onSelect: _select,
                        scope: _railScope,
                        itemNodes: _railNodes,
                        showClock: mode.isTv,
                      ),
                    ),
                  )
                else if (usesBottomDock)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: BottomDock(
                      currentIndex: widget.navigationShell.currentIndex,
                      onSelect: _select,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
