import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../data/app_settings.dart';

enum GamepadButton {
  up,
  down,
  left,
  right,
  a,
  b,
  x,
  y,
  lb,
  rb,
  lt,
  rt,
  start,
  select;

  bool get isDirection => index <= GamepadButton.right.index;

  GamepadButton? get opposite => switch (this) {
    GamepadButton.up => GamepadButton.down,
    GamepadButton.down => GamepadButton.up,
    GamepadButton.left => GamepadButton.right,
    GamepadButton.right => GamepadButton.left,
    _ => null,
  };

  Duration? get repeatEvery => isDirection
      ? const Duration(milliseconds: 40)
      : (this == GamepadButton.lt || this == GamepadButton.rt ? const Duration(milliseconds: 100) : null);

  LogicalKeyboardKey get key => switch (this) {
    GamepadButton.up => LogicalKeyboardKey.arrowUp,
    GamepadButton.down => LogicalKeyboardKey.arrowDown,
    GamepadButton.left => LogicalKeyboardKey.arrowLeft,
    GamepadButton.right => LogicalKeyboardKey.arrowRight,
    GamepadButton.a => LogicalKeyboardKey.gameButtonA,
    GamepadButton.b => LogicalKeyboardKey.gameButtonB,
    GamepadButton.x => LogicalKeyboardKey.gameButtonX,
    GamepadButton.y || GamepadButton.start => LogicalKeyboardKey.mediaPlayPause,
    GamepadButton.select => LogicalKeyboardKey.contextMenu,
    GamepadButton.lb => LogicalKeyboardKey.mediaTrackPrevious,
    GamepadButton.rb => LogicalKeyboardKey.mediaTrackNext,
    GamepadButton.lt => LogicalKeyboardKey.mediaRewind,
    GamepadButton.rt => LogicalKeyboardKey.mediaFastForward,
  };

  PhysicalKeyboardKey get physicalKey => switch (this) {
    GamepadButton.up => PhysicalKeyboardKey.arrowUp,
    GamepadButton.down => PhysicalKeyboardKey.arrowDown,
    GamepadButton.left => PhysicalKeyboardKey.arrowLeft,
    GamepadButton.right => PhysicalKeyboardKey.arrowRight,
    GamepadButton.a => PhysicalKeyboardKey.gameButtonA,
    GamepadButton.b => PhysicalKeyboardKey.gameButtonB,
    GamepadButton.x => PhysicalKeyboardKey.gameButtonX,
    GamepadButton.y || GamepadButton.start => PhysicalKeyboardKey.mediaPlayPause,
    GamepadButton.select => PhysicalKeyboardKey.contextMenu,
    GamepadButton.lb => PhysicalKeyboardKey.mediaTrackPrevious,
    GamepadButton.rb => PhysicalKeyboardKey.mediaTrackNext,
    GamepadButton.lt => PhysicalKeyboardKey.mediaRewind,
    GamepadButton.rt => PhysicalKeyboardKey.mediaFastForward,
  };
}

class GamepadStick {
  GamepadStick({this.pressAt = .55, this.releaseAt = .35, this.takeOver = 1.5});

  final double pressAt;

  final double releaseAt;

  final double takeOver;

  GamepadButton? _held;

  GamepadButton? get held => _held;

  (GamepadButton?, GamepadButton?) move(double x, double y) {
    final held = _held;
    if (held != null) {
      final sideways = held == GamepadButton.left || held == GamepadButton.right;
      final sign = held == GamepadButton.right || held == GamepadButton.up ? 1.0 : -1.0;
      final along = (sideways ? x : y) * sign;
      final across = (sideways ? y : x).abs();
      final overtaken = across >= pressAt && across > along * takeOver;
      if (along >= releaseAt && !overtaken) return (null, null);
    }
    final ax = x.abs(), ay = y.abs();
    GamepadButton? now;
    if ((ax > ay ? ax : ay) >= pressAt) {
      now = ax >= ay ? (x > 0 ? GamepadButton.right : GamepadButton.left) : (y > 0 ? GamepadButton.up : GamepadButton.down);
    }
    if (now == held) return (null, null);
    _held = now;
    return (held, now);
  }

  GamepadButton? reset() {
    final was = _held;
    _held = null;
    return was;
  }
}

enum _Edge { down, repeat, up }

class Gamepad with WidgetsBindingObserver {
  Gamepad({@visibleForTesting void Function(KeyEvent event)? send}) : _send = send ?? _intoTheApp;

  static final instance = Gamepad();

  static const channel = MethodChannel('vyse/gamepad');

  static const repeatAfter = Duration(milliseconds: 400);

  final connected = ValueNotifier<String?>(null);

  final void Function(KeyEvent event) _send;
  final _stick = GamepadStick();

  final _holds = <GamepadButton, Set<String>>{};
  final _repeats = <GamepadButton, Timer>{};
  bool _started = false;

  @visibleForTesting
  Set<GamepadButton> get held => _holds.keys.toSet();

  void start() {
    if (_started) return;
    _started = true;
    channel.setMethodCallHandler((call) async => handle(call.method, call.arguments));
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(nativeKey);
    AppSettings.gamepad.addListener(_settingChanged);
    _settingChanged();
  }

  void _settingChanged() {
    final on = AppSettings.gamepad.value;
    if (!on) {
      connected.value = null;
      scheduleMicrotask(letGoOfAll);
    }
    unawaited(channel.invokeMethod<void>('enable', on).catchError((Object _) {}));
  }

  @visibleForTesting
  void handle(String method, Object? args) {
    switch (method) {
      case 'button':
        if (args is! Map) return;
        final button = GamepadButton.values.asNameMap()[args['name']];
        if (button != null) press(button, down: args['down'] == true);
      case 'stick':
        if (args is! Map) return;
        final x = args['x'], y = args['y'];
        if (x is num && y is num) moveStick(x.toDouble(), y.toDouble());
      case 'connected':
        final name = args is String && args.trim().isNotEmpty ? args.trim() : null;
        connected.value = AppSettings.gamepad.value ? name : null;
        if (name == null) letGoOfAll();
      case 'reset':
        letGoOfAll();
    }
  }

  void press(GamepadButton button, {required bool down, String by = 'pad'}) {
    if (!down) {
      final holds = _holds[button];
      if (holds == null || !holds.remove(by) || holds.isNotEmpty) return;
      _up(button);
      return;
    }
    if (!AppSettings.gamepad.value) return;
    final opposite = button.opposite;
    if (opposite != null && _holds.containsKey(opposite)) _up(opposite);
    final holds = _holds.putIfAbsent(button, () => <String>{});
    final first = holds.isEmpty;
    holds.add(by);
    if (!first) return;
    _key(button, _Edge.down);
    final every = button.repeatEvery;
    if (every == null) return;
    _repeats[button] = Timer(repeatAfter, () {
      _key(button, _Edge.repeat);
      _repeats[button] = Timer.periodic(every, (_) => _key(button, _Edge.repeat));
    });
  }

  void moveStick(double x, double y) {
    if (!AppSettings.gamepad.value) return;
    final (cameUp, wentDown) = _stick.move(x, y);
    if (cameUp != null) press(cameUp, down: false, by: 'stick');
    if (wentDown != null) press(wentDown, down: true, by: 'stick');
  }

  void letGoOfAll() {
    _stick.reset();
    for (final button in _holds.keys.toList()) {
      _up(button);
    }
  }

  void _up(GamepadButton button) {
    _holds.remove(button);
    _repeats.remove(button)?.cancel();
    _key(button, _Edge.up);
  }

  void _key(GamepadButton button, _Edge edge) {
    final physical = button.physicalKey, logical = button.key;
    final at = Duration(milliseconds: DateTime.now().millisecondsSinceEpoch);
    const pad = ui.KeyEventDeviceType.gamepad;
    _send(switch (edge) {
      _Edge.down => KeyDownEvent(physicalKey: physical, logicalKey: logical, timeStamp: at, deviceType: pad),
      _Edge.repeat => KeyRepeatEvent(physicalKey: physical, logicalKey: logical, timeStamp: at, deviceType: pad),
      _Edge.up => KeyUpEvent(physicalKey: physical, logicalKey: logical, timeStamp: at, deviceType: pad),
    });
  }

  static void _intoTheApp(KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    final isDown = keyboard.physicalKeysPressed.contains(event.physicalKey);
    if (event is KeyDownEvent ? isDown : !isDown) return;
    keyboard.handleKeyEvent(event);
    // ignore: deprecated_member_use
    ServicesBinding.instance.keyEventManager.keyMessageHandler?.call(KeyMessage(<KeyEvent>[event], null));
  }

  static final _nativeButtons = <LogicalKeyboardKey, GamepadButton>{
    LogicalKeyboardKey.gameButtonY: GamepadButton.y,
    LogicalKeyboardKey.gameButtonStart: GamepadButton.start,
    LogicalKeyboardKey.gameButtonSelect: GamepadButton.select,
    LogicalKeyboardKey.gameButtonLeft1: GamepadButton.lb,
    LogicalKeyboardKey.gameButtonRight1: GamepadButton.rb,
    LogicalKeyboardKey.gameButtonLeft2: GamepadButton.lt,
    LogicalKeyboardKey.gameButtonRight2: GamepadButton.rt,
  };

  @visibleForTesting
  bool nativeKey(KeyEvent event) {
    final button = _nativeButtons[event.logicalKey];
    if (button == null || !AppSettings.gamepad.value) return false;
    if (event is KeyDownEvent) scheduleMicrotask(() => press(button, down: true, by: 'key'));
    if (event is KeyUpEvent) scheduleMicrotask(() => press(button, down: false, by: 'key'));
    return true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) letGoOfAll();
  }
}
