import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/platform/platform_detector.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/playback/player_engine.dart';
import 'package:vyse_tv/data/sources/film_sources/common.dart';
import 'package:vyse_tv/data/sources/film_sources/film_sources.dart';
import 'package:vyse_tv/data/sources/film_sources/source_settings.dart';
import 'package:vyse_tv/mpv/mpv.dart';

import 'harness.dart';

void main() {
  setUpAll(() async {
    await Bed.boot(as: TargetPlatform.android);
    await TvDetectionService.getInstance(forceTv: true);
  });
  late FakeRoute route;
  setUp(() {
    PlayerEngine.debugOffered = true;
    Player.debugExoOnAnyPlatform = true;
    AppSettings.playerEngine.set('');
    debugFilmSources = [
      FilmSource(id: 'first', name: 'First', note: '', scraper: (_) async => const [FoundStream(url: 'http://files.test/first.mkv', type: 'mkv')]),
      FilmSource(id: 'second', name: 'Second', note: '', scraper: (_) async => const [FoundStream(url: 'http://files.test/second.mkv', type: 'mkv')]),
    ];
    route = Bed.http.route;
    Bed.http.route = (method, uri) => uri.host == 'files.test' ? const FakeReply(206, [0, 0, 0, 0], type: 'video/x-matroska') : route(method, uri);
  });
  tearDown(() {
    PlayerEngine.debugOffered = null;
    Player.debugExoOnAnyPlatform = false;
    AppSettings.playerEngine.set('');
    debugFilmSources = null;
    Bed.http.route = route;
  });
  final tv = OnScreens([Screens.tv]);

  List<String> opened() => [
    for (final c in Bed.exoCalls)
      if (c.startsWith('open ')) RegExp(r'files\.test/(\w+)\.mkv').firstMatch(c)?[1] ?? c,
  ];

  testWidgets('Media3 hands a film to mpv 20 seconds in: mpv gets its own 25 seconds, and the note says what Media3 could not play', (t) async {
    Bed.exoCalls.clear();
    await Bed.openPlayer(t);
    expect(opened(), ['first'], reason: 'the first source that answers plays, on Media3');

    await t.pump(const Duration(seconds: 18));
    await Bed.exoEvent(t, 'backend-switched', {'kind': 'audio', 'reason': 'Audio track present but no decoder available (audio/true-hd)'});
    expect(find.text("Media3 can't play this sound (TrueHD) · using mpv"), findsOneWidget);

    await t.pump(const Duration(seconds: 10));
    expect(opened(), ['first'], reason: 'mpv is still opening it: the link is not given up on');
    expect(find.textContaining("didn't play"), findsNothing);

    await t.pump(const Duration(seconds: 16));
    await Bed.settle(t, rounds: 4);
    expect(opened(), ['first', 'second'], reason: 'a link mpv cannot start either is still moved on from');
    await Bed.closePlayer(t);
  }, variant: tv);

  testWidgets('once mpv has the film open after a hand-over, nothing moves on from it', (t) async {
    Bed.exoCalls.clear();
    await Bed.openPlayer(t);
    expect(opened(), ['first']);
    await t.pump(const Duration(seconds: 10));
    await Bed.exoEvent(t, 'backend-switched', {'kind': 'stream', 'reason': 'Source error'});
    expect(find.text('The stream stalled on Media3 · trying mpv'), findsOneWidget);
    await t.pump(const Duration(seconds: 12));
    await Bed.exoProperty(t, 'duration', 7260.0);
    await t.pump(const Duration(seconds: 40));
    await Bed.settle(t, rounds: 2);
    expect(opened(), ['first']);
    await Bed.closePlayer(t);
  }, variant: tv);

  testWidgets('a link that never gets going on Media3 is still moved on from after 25 seconds', (t) async {
    Bed.exoCalls.clear();
    await Bed.openPlayer(t);
    expect(opened(), ['first']);
    await t.pump(const Duration(seconds: 22));
    expect(opened(), ['first']);
    await t.pump(const Duration(seconds: 3));
    await Bed.settle(t, rounds: 4);
    expect(opened(), ['first', 'second']);
    await Bed.closePlayer(t);
  }, variant: tv);

  test('the hand-over note names the part Media3 could not play', () {
    String note(String kind, [String reason = '']) => PlayerEngine.handOverNote((kind: kind, reason: reason));
    expect(note('audio', 'Audio track present but no decoder available (audio/true-hd, audio/ac3)'), "Media3 can't play this sound (TrueHD, Dolby Digital) · using mpv");
    expect(note('audio', 'Audio track present but no decoder available (audio/vnd.dts.hd)'), "Media3 can't play this sound (DTS-HD) · using mpv");
    expect(note('audio', 'AudioTrack init failed 0 Config(48000, 6396, 44100)'), "Media3 can't play this sound · using mpv");
    expect(note('video', 'Video track present but no decoder available (video/dolby-vision)'), "Media3 can't play this picture (Dolby Vision) · using mpv");
    expect(note('video', 'Decoder hang: c2.mtk.hevc.decoder accepted input but produced no output'), "Media3 can't play this picture · using mpv");
    expect(note('stream', 'Source error'), 'The stream stalled on Media3 · trying mpv');
    expect(note('format'), "Media3 can't read this file · using mpv");
    expect(note('stuck', 'Playback stalled while buffering for 12000ms'), 'Media3 got stuck · using mpv');
    expect(note('error'), "Media3 can't play this one · using mpv");
    expect(PlayerEngine.handOverNote(null), "Media3 can't play this one · using mpv", reason: 'an older plugin says nothing more');
    expect(note('audio', 'Audio track present but no decoder available (audio/x-unknown)'), "Media3 can't play this sound · using mpv");
  });
  testWidgets('the mpv that Media3 hands a video to is asked to decode in hardware, from the start', (t) async {
    Bed.exoCalls.clear();
    await Bed.openPlayer(t);
    final hwdec = Bed.exoCalls.where((c) => c.startsWith('setMpvProperty') && c.contains('name: hwdec'));
    expect(hwdec, isNotEmpty, reason: 'queued with the plugin as the player starts');
    expect(hwdec.last, contains('value: mediacodec,mediacodec-copy'), reason: 'the same as the mpv engine asks for');
    final init = Bed.exoCalls.indexWhere((c) => c.startsWith('initialize'));
    expect(Bed.exoCalls.indexOf(hwdec.first), greaterThan(init), reason: 'after the plugin is up, so nothing drops it');
    await Bed.closePlayer(t);
  }, variant: tv);
}
