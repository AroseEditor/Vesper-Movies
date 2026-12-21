import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/music/music_library.dart';
import 'package:vyse_tv/data/music/music_player.dart';
import 'package:vyse_tv/data/playback/now_playing.dart';
import 'package:vyse_tv/models/music/music_track.dart';

import 'harness.dart';

MusicTrack _song(String id) => MusicTrack.fromJson({
  'id': id,
  'title': 'Song $id',
  'artist': 'Someone',
  'album': 'An album',
  'coverUrl': 'https://lh3.googleusercontent.com/x$id=w60-h60-l90-rj',
  'durationSeconds': 200,
});

MusicAddress _address(String id) => (
  url: 'https://media.test/$id.webm?expire=${DateTime.now().add(const Duration(hours: 6)).millisecondsSinceEpoch ~/ 1000}',
  userAgent: null,
);

const _channel = MethodChannel('vyse/now_playing');

MusicPlayer get player => MusicPlayer.instance;

void main() {
  setUpAll(() => Bed.boot(as: TargetPlatform.android, warm: false));

  final said = <MethodCall>[];

  setUp(() {
    said.clear();
    NowPlaying.debugReset();
    MusicPlayer.debugLookup = (s) async => _address(s.id);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      said.add(call);
      return null;
    });
  });

  tearDown(() async {
    await player.stop();
    MusicPlayer.debugLookup = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
  });

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 500));
    }
  }

  Future<void> press(WidgetTester t, String method, [Object? argument]) async {
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
      _channel.name,
      _channel.codec.encodeMethodCall(MethodCall(method, argument)),
      (_) {},
    );
    await settle(t);
  }

  Map<String, Object?> lastUpdate() => (said.lastWhere((c) => c.method == 'update').arguments as Map).cast<String, Object?>();

  testWidgets('a queue playing: the phone is told the song, the queue, its cover and its buttons', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      NowPlaying.start();
      player.playQueue([_song('n1'), _song('n2'), _song('n3')]).ignore();
      await settle(t);
      final u = lastUpdate();
      expect(u['kind'], 'music');
      expect(u['index'], 0);
      expect(u['canNext'], isTrue);
      expect(u['liked'], isFalse);
      expect(u['repeat'], 0);
      final withItems = said.where((c) => c.method == 'update' && (c.arguments as Map).containsKey('items')).toList();
      expect(withItems, isNotEmpty);
      final items = ((withItems.last.arguments as Map)['items'] as List).cast<Map<Object?, Object?>>();
      expect(items.map((i) => i['title']), ['Song n1', 'Song n2', 'Song n3']);
      expect(items.first['artist'], 'Someone');
      expect(items.first['durationMs'], 200000);
      expect(items.first['art'], contains('=w512-h512'), reason: 'a cover big enough for the lock screen');
      said.clear();
      player.cycleRepeat();
      await settle(t);
      expect(lastUpdate()['repeat'], 2, reason: 'the whole queue repeats');
      expect(lastUpdate().containsKey('items'), isFalse, reason: 'the same queue: not sent again');
      player.addToQueue(_song('n4'));
      await settle(t);
      final grown = (lastUpdate()['items'] as List?)?.cast<Map<Object?, Object?>>();
      expect(grown?.map((i) => i['title']), ['Song n1', 'Song n2', 'Song n3', 'Song n4']);
      player.cycleRepeat();
      player.cycleRepeat();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Shuffle on a playlist opens with any of its songs, not always its first', (t) async {
    final songs = [for (var i = 0; i < 12; i++) _song('s$i')];
    final first = <String>{};
    for (var round = 0; round < 10; round++) {
      player.playQueue(songs, shuffled: true).ignore();
      expect(player.shuffle, isTrue);
      expect(player.index, 0);
      expect({for (final s in player.queue) s.id}, {for (final s in songs) s.id}, reason: 'every song is still there, once');
      expect(player.queue, hasLength(songs.length));
      first.add(player.queue.first.id);
      await settle(t);
    }
    expect(first.length, greaterThan(1), reason: 'opened with: $first');

    await player.stop();
    player.playQueue(songs, start: 4).ignore();
    await settle(t);
    player.toggleShuffle();
    expect(player.queue.first.id, 's4');
    expect(player.index, 0);
    player.toggleShuffle();
    expect([for (final s in player.queue) s.id], [for (final s in songs) s.id], reason: 'shuffle off: the list in its own order again');
    expect(player.index, 4);
  });

  testWidgets('on a Windows computer the song goes to Windows too, and its buttons come back', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      expect(NowPlaying.supported, isTrue);
      NowPlaying.start();
      player.playQueue([_song('w1'), _song('w2')]).ignore();
      await settle(t);
      final u = lastUpdate();
      expect(u['index'], 0);
      expect(u['canNext'], isTrue);
      final withItems = said.where((c) => c.method == 'update' && (c.arguments as Map).containsKey('items')).toList();
      expect(((withItems.last.arguments as Map)['items'] as List).map((i) => (i as Map)['title']), ['Song w1', 'Song w2']);
      await press(t, 'next');
      expect(lastUpdate()['index'], 1);
      await press(t, 'pause');
      expect(lastUpdate()['playing'], isFalse);
      await player.stop();
      await settle(t);
      expect(said.last.method, 'clear', reason: 'nothing playing: taken out of the box');
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets("the phone's buttons: next, a song picked from the queue, like, repeat, shuffle", (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      NowPlaying.start();
      player.playQueue([_song('b1'), _song('b2'), _song('b3')]).ignore();
      await settle(t);
      await press(t, 'next');
      expect(player.current?.id, 'b2');
      expect(lastUpdate()['index'], 1);
      await press(t, 'skipTo', 0);
      expect(player.current?.id, 'b1');
      await press(t, 'like');
      expect(MusicLibrary.isLiked('b1'), isTrue);
      expect(lastUpdate()['liked'], isTrue);
      await press(t, 'like');
      expect(MusicLibrary.isLiked('b1'), isFalse);
      await press(t, 'repeat', 2);
      expect(player.repeat, LoopMode.all);
      await press(t, 'repeat', 1);
      expect(player.repeat, LoopMode.one);
      await press(t, 'repeat', 0);
      expect(player.repeat, LoopMode.off);
      await press(t, 'shuffle', true);
      expect(player.shuffle, isTrue);
      await press(t, 'shuffle', false);
      expect(player.shuffle, isFalse);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('stopped: the notification goes', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      NowPlaying.start();
      player.playQueue([_song('s1')]).ignore();
      await settle(t);
      expect(said.where((c) => c.method == 'update'), isNotEmpty);
      await player.stop();
      await settle(t);
      expect(said.last.method, 'clear');
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('a Mac and a Linux computer show nothing outside the app (their players have no such side here)', (t) async {
    for (final computer in [TargetPlatform.macOS, TargetPlatform.linux]) {
      debugDefaultTargetPlatformOverride = computer;
      try {
        NowPlaying.debugReset();
        said.clear();
        expect(NowPlaying.supported, isFalse);
        NowPlaying.start();
        player.playQueue([_song('w1')]).ignore();
        await settle(t);
        expect(said, isEmpty, reason: '$computer');
        await player.stop();
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    }
  });
}
