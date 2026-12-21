import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/music/music_library.dart';
import 'package:vyse_tv/data/music/yt_music.dart';
import 'package:vyse_tv/screens/music/playlist_import.dart';
import 'package:vyse_tv/widgets/common.dart' show Pressable;

import 'bed/fake_yt_music.dart';
import 'bed/phase7_pages.dart';
import 'harness.dart';

void main() {
  setUpAll(() async {
    await Bed.boot(as: TargetPlatform.android);
    await Bed.withContent();
  });
  final screens = OnScreens(Screens.android);

  setUp(() {
    YtMusic.instance.debugForget();
    YtMusic.debugHttp = FakeYtMusic(songs: 250).call;
  });
  tearDown(() => YtMusic.debugHttp = null);

  Future<void> paste(WidgetTester t, String text) async {
    await t.enterText(find.byType(TextField).first, text);
    await Bed.settle(t);
  }

  bool focusIn<T extends Widget>() => FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<T>() != null;

  testWidgets('a pasted playlist link: the playlist, saved with the remote, then offered as an update', (t) async {
    for (final p in MusicLibrary.importedFrom(fakePlaylistId)) {
      MusicLibrary.deletePlaylist(p.id);
    }
    await phase7Pages['Music']!(t);
    await paste(t, 'https://music.youtube.com/playlist?list=$fakePlaylistId&si=abc');
    expect(find.byType(PlaylistImportView), findsOneWidget);
    expect(find.text('Road Songs'), findsOneWidget);
    expect(find.text('Night Driver'), findsOneWidget, reason: 'its owner');
    expect(find.text('250 songs'), findsOneWidget);
    expect(find.text('Song 0'), findsOneWidget);

    await Bed.dpadMode(t);
    await Bed.focus(t, find.widgetWithText(Pressable, 'Save to my playlists'));
    await Bed.ok(t);
    expect(find.byType(AlertDialog), findsOneWidget, reason: 'OK on Save asks for the name');
    final box = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
    expect(t.widget<TextField>(box).controller!.text, 'Road Songs', reason: "YouTube's name, to keep or change");
    for (var i = 0; i < 6 && !focusIn<FilledButton>() && !focusIn<TextButton>(); i++) {
      await Bed.down(t);
    }
    if (!focusIn<FilledButton>()) await Bed.right(t);
    expect(focusIn<FilledButton>(), isTrue, reason: 'Save is reached with the arrows');
    await Bed.ok(t);
    expect(find.byType(AlertDialog), findsNothing);

    final mine = MusicLibrary.importedFrom(fakePlaylistId);
    expect(mine, hasLength(1));
    expect(mine.single.name, 'Road Songs');
    expect(mine.single.tracks, hasLength(250), reason: 'every page, not the first hundred');
    expect(MusicLibrary.playlists.map((p) => p.id), contains(mine.single.id), reason: 'in the library like any other');
    await Bed.settle(t, rounds: 4);
    expect(find.text('Update my copy'), findsOneWidget, reason: 'kept before: the button updates it');
    expect(find.text('Save to my playlists'), findsNothing);

    await Bed.focus(t, find.widgetWithText(Pressable, 'Update my copy'));
    await Bed.ok(t);
    expect(find.text('Update your copy'), findsOneWidget);
    await t.tap(find.widgetWithText(FilledButton, 'Update'));
    await Bed.settle(t, rounds: 4);
    expect(MusicLibrary.importedFrom(fakePlaylistId).map((p) => p.id), [mine.single.id]);
  }, variant: screens);

  testWidgets("a private playlist's link: a clear message, not search results", (t) async {
    await phase7Pages['Music']!(t);
    await paste(t, 'https://www.youtube.com/playlist?list=PLsomeoneselsesecretlist000000000');
    expect(find.text("This playlist is private or doesn't exist"), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  }, variant: screens);
}
