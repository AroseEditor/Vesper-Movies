import 'dart:ui' show KeyEventDeviceType;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/dpad/dpad_root.dart';
import 'package:vyse_tv/dpad/focusable_wrapper.dart';
import 'package:vyse_tv/dpad/gamepad.dart';
import 'package:vyse_tv/dpad/input_mode_tracker.dart';

typedef _Sent = (Type, LogicalKeyboardKey);

void main() {
  group('GamepadStick', () {
    test('inside the dead zone nothing goes down, however it wobbles', () {
      final stick = GamepadStick();
      expect(stick.move(.2, .1), (null, null));
      expect(stick.move(-.5, .3), (null, null));
      expect(stick.move(.1, -.54), (null, null));
      expect(stick.held, isNull);
    });

    test('a direction goes down well out, and comes up only once the stick is well back', () {
      final stick = GamepadStick();
      expect(stick.move(.6, .1), (null, GamepadButton.right));
      expect(stick.move(.4, 0), (null, null));
      expect(stick.move(.56, 0), (null, null));
      expect(stick.move(.36, 0), (null, null));
      expect(stick.held, GamepadButton.right);
      expect(stick.move(.3, 0), (GamepadButton.right, null));
      expect(stick.held, isNull);
      expect(stick.move(0, -.9), (null, GamepadButton.down));
      expect(stick.move(.1, -.2), (GamepadButton.down, null));
      expect(stick.move(-.1, .7), (null, GamepadButton.up));
    });

    test('the axis a push set off along is kept across the diagonal until the other clearly leads', () {
      final stick = GamepadStick();
      expect(stick.move(.7, .2), (null, GamepadButton.right));
      expect(stick.move(.65, .75), (null, null));
      expect(stick.move(.6, .85), (null, null));
      expect(stick.held, GamepadButton.right);
      expect(stick.move(.5, .9), (GamepadButton.right, GamepadButton.up));
      expect(stick.move(.8, .7), (null, null));
      expect(stick.held, GamepadButton.up);
    });

    test('a push from the middle takes the axis that is further out', () {
      final stick = GamepadStick();
      expect(stick.move(.6, .62), (null, GamepadButton.up));
      stick.reset();
      expect(stick.move(-.62, .6), (null, GamepadButton.left));
    });

    test('flicked to the other side: one comes up and the other goes down at once', () {
      final stick = GamepadStick();
      expect(stick.move(-.8, 0), (null, GamepadButton.left));
      expect(stick.move(.8, 0), (GamepadButton.left, GamepadButton.right));
      expect(stick.reset(), GamepadButton.right);
      expect(stick.held, isNull);
      expect(stick.move(.8, 0), (null, GamepadButton.right), reason: 'after a reset, held again from scratch');
    });
  });

  group('Gamepad', () {
    late List<KeyEvent> sent;
    late Gamepad pad;

    List<_Sent> edges() => [for (final e in sent) (e.runtimeType, e.logicalKey)];

    setUp(() {
      sent = [];
      pad = Gamepad(send: sent.add);
      AppSettings.gamepad.value = true;
    });

    tearDown(() {
      pad.letGoOfAll();
      AppSettings.gamepad.value = true;
    });

    testWidgets('A is OK: one key down however long it is held, and up as it is let go', (t) async {
      pad.press(GamepadButton.a, down: true);
      await t.pump(const Duration(seconds: 2));
      expect(edges(), [(KeyDownEvent, LogicalKeyboardKey.gameButtonA)]);
      expect(sent.single.deviceType, KeyEventDeviceType.gamepad);
      pad.press(GamepadButton.a, down: false);
      expect(edges().last, (KeyUpEvent, LogicalKeyboardKey.gameButtonA));
      expect(pad.held, isEmpty);
    });

    testWidgets('every button is the key the kit and the players already answer', (t) async {
      for (final button in GamepadButton.values) {
        pad.press(button, down: true);
        pad.press(button, down: false);
      }
      expect([for (final e in sent.whereType<KeyDownEvent>()) e.logicalKey], [
        LogicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowLeft,
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.gameButtonA,
        LogicalKeyboardKey.gameButtonB,
        LogicalKeyboardKey.gameButtonX,
        LogicalKeyboardKey.mediaPlayPause,
        LogicalKeyboardKey.mediaTrackPrevious,
        LogicalKeyboardKey.mediaTrackNext,
        LogicalKeyboardKey.mediaRewind,
        LogicalKeyboardKey.mediaFastForward,
        LogicalKeyboardKey.mediaPlayPause,
        LogicalKeyboardKey.contextMenu,
      ]);
      expect(sent.whereType<KeyUpEvent>(), hasLength(GamepadButton.values.length));
    });

    testWidgets('a held arrow repeats like a held key, and stops the moment it is let go', (t) async {
      pad.press(GamepadButton.down, down: true);
      await t.pump(const Duration(milliseconds: 399));
      expect(sent.whereType<KeyRepeatEvent>(), isEmpty, reason: 'nothing before the first repeat is due');
      await t.pump(const Duration(milliseconds: 1));
      expect(sent.whereType<KeyRepeatEvent>(), hasLength(1));
      await t.pump(const Duration(milliseconds: 200));
      expect(sent.whereType<KeyRepeatEvent>(), hasLength(6), reason: 'then every 40 ms');
      pad.press(GamepadButton.down, down: false);
      final count = sent.length;
      await t.pump(const Duration(seconds: 1));
      expect(sent, hasLength(count));
      expect(edges().last, (KeyUpEvent, LogicalKeyboardKey.arrowDown));
    });

    testWidgets('a held trigger seeks ten times a second; a shoulder presses once', (t) async {
      pad.press(GamepadButton.rt, down: true);
      pad.press(GamepadButton.rb, down: true);
      await t.pump(const Duration(milliseconds: 1400));
      final repeats = sent.whereType<KeyRepeatEvent>().toList();
      expect(repeats.every((e) => e.logicalKey == LogicalKeyboardKey.mediaFastForward), isTrue);
      expect(repeats, hasLength(11));
      pad.letGoOfAll();
      expect(pad.held, isEmpty);
    });

    testWidgets('two opposite arrows are never down together', (t) async {
      pad.press(GamepadButton.left, down: true);
      pad.press(GamepadButton.right, down: true);
      expect(edges(), [
        (KeyDownEvent, LogicalKeyboardKey.arrowLeft),
        (KeyUpEvent, LogicalKeyboardKey.arrowLeft),
        (KeyDownEvent, LogicalKeyboardKey.arrowRight),
      ]);
      pad.press(GamepadButton.left, down: false);
      expect(sent, hasLength(3));
      pad.press(GamepadButton.right, down: false);
    });

    testWidgets('the D-pad and the stick pushed the same way are one press, up once both let go', (t) async {
      pad.press(GamepadButton.up, down: true);
      pad.moveStick(0, .9);
      expect(edges(), [(KeyDownEvent, LogicalKeyboardKey.arrowUp)]);
      pad.press(GamepadButton.up, down: false);
      expect(sent, hasLength(1), reason: 'the stick still holds it');
      pad.moveStick(0, .1);
      expect(edges().last, (KeyUpEvent, LogicalKeyboardKey.arrowUp));
      expect(pad.held, isEmpty);
    });

    testWidgets('the runners\' messages', (t) async {
      pad.handle('button', {'name': 'b', 'down': true});
      pad.handle('button', {'name': 'b', 'down': false});
      pad.handle('button', {'name': 'turbo', 'down': true});
      pad.handle('button', 'b');
      pad.handle('stick', {'x': -.9, 'y': .05});
      expect(edges(), [
        (KeyDownEvent, LogicalKeyboardKey.gameButtonB),
        (KeyUpEvent, LogicalKeyboardKey.gameButtonB),
        (KeyDownEvent, LogicalKeyboardKey.arrowLeft),
      ]);
      pad.handle('connected', 'Xbox controller');
      expect(pad.connected.value, 'Xbox controller');
      expect(pad.held, {GamepadButton.left}, reason: 'a second controller coming changes nothing held');
      pad.handle('reset', null);
      expect(edges().last, (KeyUpEvent, LogicalKeyboardKey.arrowLeft));
      pad.handle('stick', {'x': -.9, 'y': 0});
      expect(edges().last, (KeyDownEvent, LogicalKeyboardKey.arrowLeft), reason: 'pressed afresh after the reset');
      pad.handle('connected', null);
      expect(pad.connected.value, isNull);
      expect(pad.held, isEmpty);
      expect(edges().last, (KeyUpEvent, LogicalKeyboardKey.arrowLeft));
    });

    testWidgets('Android\'s own keys for Y, Start and the shoulders become the players\' keys', (t) async {
      const physical = PhysicalKeyboardKey.gameButtonY;
      KeyEvent down(LogicalKeyboardKey key) => KeyDownEvent(physicalKey: physical, logicalKey: key, timeStamp: Duration.zero);
      KeyEvent repeat(LogicalKeyboardKey key) => KeyRepeatEvent(physicalKey: physical, logicalKey: key, timeStamp: Duration.zero);
      KeyEvent up(LogicalKeyboardKey key) => KeyUpEvent(physicalKey: physical, logicalKey: key, timeStamp: Duration.zero);

      expect(pad.nativeKey(down(LogicalKeyboardKey.gameButtonY)), isTrue);
      expect(sent, isEmpty, reason: 'it goes in after HardwareKeyboard has handed this one round');
      await t.pump();
      expect(pad.nativeKey(repeat(LogicalKeyboardKey.gameButtonY)), isTrue);
      expect(pad.nativeKey(up(LogicalKeyboardKey.gameButtonY)), isTrue);
      expect(pad.nativeKey(down(LogicalKeyboardKey.gameButtonRight1)), isTrue);
      expect(pad.nativeKey(up(LogicalKeyboardKey.gameButtonRight1)), isTrue);
      await t.pump();
      expect(edges(), [
        (KeyDownEvent, LogicalKeyboardKey.mediaPlayPause),
        (KeyUpEvent, LogicalKeyboardKey.mediaPlayPause),
        (KeyDownEvent, LogicalKeyboardKey.mediaTrackNext),
        (KeyUpEvent, LogicalKeyboardKey.mediaTrackNext),
      ]);
      expect(pad.nativeKey(down(LogicalKeyboardKey.gameButtonA)), isFalse);
      expect(pad.nativeKey(down(LogicalKeyboardKey.arrowUp)), isFalse);
      expect(pad.nativeKey(down(LogicalKeyboardKey.gameButtonLeft2)), isTrue);
      await t.pump();
      pad.handle('button', {'name': 'lt', 'down': true});
      pad.handle('button', {'name': 'lt', 'down': false});
      expect(pad.held, {GamepadButton.lt});
      expect(pad.nativeKey(up(LogicalKeyboardKey.gameButtonLeft2)), isTrue);
      await t.pump();
      expect(pad.held, isEmpty);
      expect(sent.where((e) => e.logicalKey == LogicalKeyboardKey.mediaRewind && e is KeyDownEvent), hasLength(1));
    });

    testWidgets('with controllers off in Settings nothing new goes down, and what is held still comes up', (t) async {
      pad.press(GamepadButton.right, down: true);
      AppSettings.gamepad.value = false;
      pad.press(GamepadButton.a, down: true);
      pad.moveStick(0, 1);
      expect(pad.nativeKey(const KeyDownEvent(physicalKey: PhysicalKeyboardKey.gameButtonY, logicalKey: LogicalKeyboardKey.gameButtonY, timeStamp: Duration.zero)), isFalse);
      pad.press(GamepadButton.right, down: false);
      await t.pump();
      expect(edges(), [(KeyDownEvent, LogicalKeyboardKey.arrowRight), (KeyUpEvent, LogicalKeyboardKey.arrowRight)]);
    });

    testWidgets('the app going to the background lets go of everything', (t) async {
      pad.press(GamepadButton.lt, down: true);
      pad.moveStick(.9, 0);
      pad.didChangeAppLifecycleState(AppLifecycleState.inactive);
      expect(pad.held, isEmpty);
      expect(sent.whereType<KeyUpEvent>().map((e) => e.logicalKey).toSet(), {LogicalKeyboardKey.mediaRewind, LogicalKeyboardKey.arrowRight});
      final count = sent.length;
      await t.pump(const Duration(seconds: 1));
      expect(sent, hasLength(count), reason: 'no repeats after');
    });
  });

  testWidgets('the keys go into the app as a keyboard\'s do: HardwareKeyboard, then the focused control', (t) async {
    AppSettings.gamepad.value = true;
    final pad = Gamepad();
    addTearDown(pad.letGoOfAll);
    final seen = <_Sent>[];
    final node = FocusNode();
    addTearDown(node.dispose);
    await t.pumpWidget(Focus(
      focusNode: node,
      autofocus: true,
      onKeyEvent: (_, event) {
        seen.add((event.runtimeType, event.logicalKey));
        return KeyEventResult.handled;
      },
      child: const SizedBox(),
    ));
    await t.pump();
    expect(node.hasPrimaryFocus, isTrue);

    pad.press(GamepadButton.a, down: true);
    expect(HardwareKeyboard.instance.logicalKeysPressed, contains(LogicalKeyboardKey.gameButtonA));
    pad.press(GamepadButton.a, down: false);
    pad.moveStick(0, -1);
    await t.pump(const Duration(milliseconds: 450));
    pad.moveStick(0, 0);
    expect(seen, [
      (KeyDownEvent, LogicalKeyboardKey.gameButtonA),
      (KeyUpEvent, LogicalKeyboardKey.gameButtonA),
      (KeyDownEvent, LogicalKeyboardKey.arrowDown),
      (KeyRepeatEvent, LogicalKeyboardKey.arrowDown),
      (KeyRepeatEvent, LogicalKeyboardKey.arrowDown),
      (KeyUpEvent, LogicalKeyboardKey.arrowDown),
    ]);
    expect(HardwareKeyboard.instance.physicalKeysPressed, isEmpty, reason: 'nothing left held down');
  });

  testWidgets('a controller drives the D-pad kit: the stick and the D-pad move focus, A presses, B goes back', (t) async {
    AppSettings.gamepad.value = true;
    final pad = Gamepad();
    addTearDown(pad.letGoOfAll);
    var backs = 0;
    final pressed = <String>[];
    Widget box(String name) => Padding(
      padding: const EdgeInsets.all(5),
      child: FocusableWrapper(
        semanticLabel: name,
        excludeChildSemantics: false,
        onSelect: () => pressed.add(name),
        child: SizedBox(width: 100, height: 60, child: Text(name)),
      ),
    );
    await t.pumpWidget(InputModeTracker(
      child: MaterialApp(
        builder: (context, app) => DpadRoot(onBack: () => backs++, child: app!),
        home: Scaffold(
          body: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(mainAxisSize: MainAxisSize.min, children: [box('one'), box('two')]),
            box('three'),
          ]),
        ),
      ),
    ));
    String focused() => FocusManager.instance.primaryFocus?.debugLabel ?? 'nothing';
    Future<void> settle() async {
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 20));
      await t.pump(const Duration(milliseconds: 250));
    }

    Future<void> flick(double x, double y) async {
      pad.moveStick(x, y);
      pad.moveStick(0, 0);
      await settle();
    }

    Future<void> click(GamepadButton button) async {
      pad.press(button, down: true);
      pad.press(button, down: false);
      await settle();
    }

    expect(InputModeTracker.currentMode, InputMode.pointer);
    await flick(.9, .1);
    expect(InputModeTracker.currentMode, InputMode.keyboard, reason: 'the controller is a remote');
    expect(focused(), 'one', reason: 'the first push shows where the page starts, as any remote\'s does');
    await flick(.9, .1);
    expect(focused(), 'two');
    await click(GamepadButton.down);
    expect(focused(), 'three');
    await click(GamepadButton.a);
    expect(pressed, ['three']);
    await click(GamepadButton.b);
    expect(backs, 1);
    expect(HardwareKeyboard.instance.physicalKeysPressed, isEmpty);
  });
}
