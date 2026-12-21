import 'dart:io';

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/platform/platform_detector.dart';
import '../core/platform/webos.dart';
import 'dpad_navigator.dart';
import 'focus_navigation_intent.dart';

enum InputMode { keyboard, pointer }

class InputModeTracker extends StatefulWidget {
  final Widget child;

  const InputModeTracker({super.key, required this.child});

  static InputMode of(BuildContext context, {bool listen = true}) {
    final provider = listen
        ? context.dependOnInheritedWidgetOfExactType<_InputModeProvider>()
        : context.getInheritedWidgetOfExactType<_InputModeProvider>();
    return provider?.mode ?? InputMode.pointer;
  }

  static bool isKeyboardMode(BuildContext context, {bool listen = true}) {
    return of(context, listen: listen) == InputMode.keyboard;
  }

  static InputMode get currentMode => _instance?._mode ?? _defaultMode;

  static InputMode get _defaultMode => PlatformDetector.isTV() ? InputMode.keyboard : InputMode.pointer;

  static bool shouldBlockSystemBack(BuildContext context) {
    return Platform.isAndroid && isKeyboardMode(context);
  }

  static void reportNonPointerInput() {
    final state = _instance;
    if (state != null && state.mounted) state._setMode(InputMode.keyboard);
  }

  static _InputModeTrackerState? _instance;

  @override
  State<InputModeTracker> createState() => _InputModeTrackerState();
}

class _InputModeTrackerState extends State<InputModeTracker> {
  InputMode _mode = InputModeTracker._defaultMode;

  @override
  void initState() {
    super.initState();
    InputModeTracker._instance = this;
    _updateFocusHighlightStrategy(_mode);
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    if (identical(InputModeTracker._instance, this)) InputModeTracker._instance = null;
    super.dispose();
  }

  bool _handleKeyEvent(KeyEvent event) {
    BackKeyPressTracker.handleKeyEvent(event);

    if (eventRequestsFocusNavigation(event)) {
      _setMode(InputMode.keyboard);
    }
    return false;
  }

  void _setMode(InputMode mode) {
    if (mode == InputMode.keyboard) _pointerTravel = 0;
    if (_mode != mode) {
      setState(() => _mode = mode);
    }
    _updateFocusHighlightStrategy(mode);
  }

  void _updateFocusHighlightStrategy(InputMode mode) {
    final desiredStrategy = mode == InputMode.keyboard
        ? FocusHighlightStrategy.alwaysTraditional
        : FocusHighlightStrategy.automatic;

    if (FocusManager.instance.highlightStrategy != desiredStrategy) {
      FocusManager.instance.highlightStrategy = desiredStrategy;
    }
  }

  double _pointerTravel = 0;

  static const double magicRemoteTakesOver = 80;

  void _magicRemoteMoved(PointerEvent event) {
    if (_mode == InputMode.pointer) return;
    _pointerTravel += event.delta.distance;
    if (_pointerTravel > magicRemoteTakesOver) _setMode(InputMode.pointer);
  }

  @override
  Widget build(BuildContext context) {
    if (WebOS.isTv) {
      return Listener(
        onPointerDown: (_) => _setMode(InputMode.pointer),
        onPointerHover: _magicRemoteMoved,
        onPointerMove: _magicRemoteMoved,
        onPointerSignal: (event) {
          if (event is PointerScrollEvent) _setMode(InputMode.pointer);
        },
        behavior: HitTestBehavior.translucent,
        child: _InputModeProvider(mode: _mode, child: widget.child),
      );
    }
    if (PlatformDetector.isTV() && !PlatformDetector.isDesktopOS()) {
      return _InputModeProvider(mode: _mode, child: widget.child);
    }

    return Listener(
      onPointerDown: (_) => _setMode(InputMode.pointer),
      onPointerHover: (_) => _setMode(InputMode.pointer),
      behavior: HitTestBehavior.translucent,
      child: Stack(
        alignment: Alignment.topLeft,
        fit: StackFit.passthrough,
        children: [
          _InputModeProvider(mode: _mode, child: widget.child),
          if (_mode == InputMode.keyboard)
            const Positioned.fill(
              child: MouseRegion(
                cursor: SystemMouseCursors.none,
                opaque: false,
                hitTestBehavior: HitTestBehavior.translucent,
              ),
            ),
        ],
      ),
    );
  }
}

class _InputModeProvider extends InheritedWidget {
  final InputMode mode;

  const _InputModeProvider({required this.mode, required super.child});

  @override
  bool updateShouldNotify(_InputModeProvider oldWidget) {
    return mode != oldWidget.mode;
  }
}
