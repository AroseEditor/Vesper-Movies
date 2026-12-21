import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/dpad/dpad_extras.dart';
import 'package:vyse_tv/dpad/focus_navigation_intent.dart';
import 'package:vyse_tv/dpad/input_mode_tracker.dart';
import 'package:vyse_tv/screens/player/player_chrome.dart';
import 'package:vyse_tv/screens/player/player_page.dart';
import 'package:vyse_tv/widgets/common.dart';

import 'harness.dart';

bool _typing() => FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() != null;
String _label() => FocusManager.instance.primaryFocus?.debugLabel ?? '';

class _Room extends StatefulWidget {
  const _Room(this.tile, {this.chat = false});
  final Widget Function(bool full, VoidCallback onExpand) tile;

  final bool chat;
  @override
  State<_Room> createState() => _RoomState();
}

class _RoomState extends State<_Room> {
  bool full = false;

  final _player = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final tile = KeyedSubtree(key: _player, child: widget.tile(full, () => setState(() => full = !full)));
    if (full) return Scaffold(body: tile);
    return Scaffold(
      body: Row(
        children: [
          SizedBox(
            width: 300,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 1; i <= 3; i++)
                  Pressable(onTap: () {}, builder: (_, _, _) => SizedBox(height: 60, child: Center(child: Text('Row $i')))),
              ],
            ),
          ),
          Expanded(child: Center(child: SizedBox(width: 640, height: 360, child: tile))),
          if (widget.chat) const SizedBox(width: 240, child: Align(alignment: Alignment.bottomCenter, child: TextField(autofocus: true))),
        ],
      ),
    );
  }
}

void main() {
  setUpAll(() => Bed.boot(as: TargetPlatform.windows));
  final screen = OnScreens([Screens.laptop]);

  group('pieces of a room by themselves', () {
    testWidgets('a message: a stop whose menu opens with OK, over the message', (t) async {
      final opened = <Offset>[];
      await t.pumpWidget(Bed.app(Scaffold(
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (var i = 0; i < 3; i++)
              DpadMenuStop(onMenu: opened.add, child: SizedBox(width: 300, height: 40, child: Text('Message ${i + 1}'))),
          ]),
        ),
      )));
      await t.pump(const Duration(milliseconds: 300));
      await Bed.dpadMode(t);
      await Bed.focus(t, find.byType(DpadMenuStop).first);
      await Bed.down(t);
      expect(Bed.focusInView(), isTrue);
      await Bed.ok(t);
      expect(opened, hasLength(1));
      final second = t.getRect(find.text('Message 2'));
      expect(second.inflate(4).contains(opened.single), isTrue, reason: 'the menu opens over the message focus is on');
      await t.tapAt(t.getCenter(find.text('Message 1')));
      await t.pump(const Duration(milliseconds: 300));
      expect(opened, hasLength(1));
    }, variant: screen);

    testWidgets('the film tile: one stop in the room; its controls show while focus is there; OK fills the window', (t) async {
      final media = Bed.freshTitle();
      await t.pumpWidget(Bed.app(_Room((full, onExpand) => PlayerPage(key: const ValueKey('film'), media: media, embedded: true, expanded: full, onExpand: onExpand))));
      await Bed.settle(t, rounds: 6);
      _RoomState room() => t.state<_RoomState>(find.byType(_Room));
      expect(InputModeTracker.currentMode, InputMode.pointer);
      await Bed.dpadMode(t);
      await Bed.focus(t, find.widgetWithText(Pressable, 'Row 2'));
      await Bed.right(t);
      expect(_label(), 'room player tile', reason: 'Right from the list lands on the tile');
      await Bed.picture(t, 'phase9/piece_film_tile_1_focused');
      await t.pump(const Duration(seconds: 6));
      final dockShut = t.widget<ExcludeFocus>(find.ancestor(of: find.byType(PlayKey), matching: find.byType(ExcludeFocus)).first).excluding;
      expect(dockShut, isFalse, reason: 'its controls stay up while focus is on the tile');
      await Bed.right(t);
      expect(Bed.focused(), contains('PlayKey'), reason: 'Right steps onto its controls, at Play');
      await Bed.picture(t, 'phase9/piece_film_tile_2_on_play');
      await Bed.up(t);
      expect(Bed.focused(), contains('PlayerRail'), reason: 'Up from its buttons is its own seek bar, not the page above');
      await Bed.down(t);
      expect(Bed.focused(), contains('PlayKey'));
      for (var i = 0; i < 6 && _label() != 'room player tile'; i++) {
        await Bed.left(t);
      }
      expect(_label(), 'room player tile', reason: 'Left off its first button is back on the tile');
      await Bed.left(t);
      expect(Bed.focused(), contains('Row'), reason: 'and Left again returns to the list');
      await Bed.right(t);
      expect(_label(), 'room player tile');
      await Bed.ok(t);
      await Bed.settle(t, rounds: 3);
      expect(room().full, isTrue, reason: 'OK on the tile fills the window');
      expect(_label(), isNot('room player tile'), reason: 'with focus resting on the picture');
      expect(FocusManager.instance.primaryFocus is DirectionalShortcutFocusNode, isTrue);
      for (var i = 0; i < 3 && room().full; i++) {
        await Bed.back(t);
        await Bed.settle(t, rounds: 2);
      }
      expect(room().full, isFalse, reason: 'Back returns to the room');
      expect(_label(), 'room player tile', reason: 'R6: with the ring on the tile it filled the window from');
      await t.pumpWidget(const SizedBox());
      await Bed.settle(t, rounds: 4);
    }, variant: screen);

    testWidgets('the film tile: it never takes the keyboard from the chat box, with a mouse or with a D-pad', (t) async {
      final media = Bed.freshTitle();
      await t.pumpWidget(Bed.app(_Room(chat: true, (full, onExpand) => PlayerPage(key: const ValueKey('film'), media: media, embedded: true, expanded: full, onExpand: onExpand))));
      await Bed.settle(t, rounds: 6);
      expect(find.byType(PlayKey), findsOneWidget);
      expect(InputModeTracker.currentMode, InputMode.pointer);
      expect(_typing(), isTrue, reason: 'a room opened with a film on: the caret is in the chat box, as it always was');
      await t.pumpWidget(const SizedBox());
      await Bed.settle(t, rounds: 4);

      await t.pumpWidget(Bed.app(const Scaffold(body: SizedBox())));
      await Bed.dpadMode(t);
      final other = Bed.freshTitle();
      await t.pumpWidget(Bed.app(_Room(chat: true, (full, onExpand) => PlayerPage(key: const ValueKey('film 2'), media: other, embedded: true, expanded: full, onExpand: onExpand))));
      await Bed.settle(t, rounds: 6);
      expect(InputModeTracker.currentMode, InputMode.keyboard);
      expect(_typing(), isTrue, reason: 'with a D-pad too: Play on the tile is where stepping into it lands, not where the page starts');
      await t.pumpWidget(const SizedBox());
      await Bed.settle(t, rounds: 4);
    }, variant: screen);
  });
}
