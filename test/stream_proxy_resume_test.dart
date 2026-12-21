import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/playback/decode_check.dart';
import 'package:vyse_tv/data/playback/stream_proxy.dart';
import 'package:vyse_tv/mpv/support/relay_log.dart';

void main() {
  late HttpServer host;
  late String base;
  final piece = List<int>.generate(300000, (i) => (i * 7 + 3) & 0xff);
  var mode = 'whole';
  final asked = <String>[];
  final held = <Socket>[];

  setUp(() async {
    mode = 'whole';
    asked.clear();
    host = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${host.port}';
    host.listen((req) async {
      final res = req.response;
      switch (req.uri.path) {
        case '/master.m3u8':
          res.write('#EXTM3U\n'
              '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aac",NAME="English",LANGUAGE="en",URI="audio-en.m3u8"\n'
              '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="ac3",NAME="English 5.1",LANGUAGE="en",URI="audio-51.m3u8"\n'
              '#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",NAME="English",LANGUAGE="en",URI="subs-en.m3u8"\n'
              '#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="cc",NAME="Signs",LANGUAGE="en",URI="subs-cc.m3u8"\n'
              '#EXT-X-STREAM-INF:BANDWIDTH=16100387,RESOLUTION=3840x2160,CODECS="avc1.640033,mp4a.40.2",FRAME-RATE=23.976,AUDIO="ac3",SUBTITLES="cc"\n'
              'v2160.m3u8\n'
              '#EXT-X-STREAM-INF:BANDWIDTH=6100000,RESOLUTION=1920x1080,CODECS="avc1.640028,mp4a.40.2",AUDIO="aac",SUBTITLES="subs"\n'
              'v1080.m3u8\n'
              '#EXT-X-I-FRAME-STREAM-INF:BANDWIDTH=90000,URI="iframes.m3u8"\n');
        case '/nosize.m3u8':
          res.write('#EXTM3U\n'
              '#EXT-X-STREAM-INF:BANDWIDTH=2000000\nlow.m3u8\n'
              '#EXT-X-STREAM-INF:BANDWIDTH=8000000\nhigh.m3u8\n');
        case '/piece':
          final range = req.headers.value(HttpHeaders.rangeHeader) ?? '';
          asked.add(range);
          final m = RegExp(r'^bytes=(\d+)-(\d*)$').firstMatch(range);
          if (m != null) {
            final from = int.parse(m[1]!), to = m[2]!.isEmpty ? piece.length - 1 : int.parse(m[2]!);
            res
              ..statusCode = HttpStatus.partialContent
              ..contentLength = to - from + 1
              ..headers.set(HttpHeaders.contentRangeHeader, 'bytes $from-$to/${piece.length}')
              ..add(piece.sublist(from, to + 1));
            break;
          }
          if (mode == 'chunked') {
            res.add(piece.sublist(0, 100000));
            break;
          }
          if (mode == 'cut' || mode == 'stall') {
            res
              ..statusCode = HttpStatus.ok
              ..contentLength = piece.length;
            final socket = await res.detachSocket(writeHeaders: true);
            socket.add(piece.sublist(0, 120000));
            await socket.flush();
            if (mode == 'cut') {
              socket.destroy();
            } else {
              held.add(socket);
            }
            return;
          }
          res
            ..contentLength = piece.length
            ..add(piece);
        default:
          res.statusCode = HttpStatus.notFound;
      }
      await res.close();
    });
  });

  tearDown(() async {
    for (final s in held) {
      s.destroy();
    }
    held.clear();
    StreamProxy.stallAfter = const Duration(seconds: 8);
    DecodeCheck.debugAnswers = null;
    await host.close(force: true);
    await StreamProxy.instance.close();
  });

  Future<String> seg(String url) async {
    final wrapped = await StreamProxy.instance.wrap('$base/master.m3u8');
    return wrapped.replaceFirst(RegExp(r'/hls/[^.]+\.m3u8'), '/seg/${base64Url.encode(utf8.encode(url)).replaceAll('=', '')}');
  }

  Future<({int status, List<int> body, String? error})> get(String url) async {
    final client = HttpClient();
    final body = <int>[];
    try {
      final res = await (await client.getUrl(Uri.parse(url))).close();
      try {
        await for (final c in res) {
          body.addAll(c);
        }
      } catch (e) {
        return (status: res.statusCode, body: body, error: '$e');
      }
      return (status: res.statusCode, body: body, error: null);
    } finally {
      client.close(force: true);
    }
  }

  group('a piece whose transfer breaks off', () {
    test('cut halfway: the rest is asked for with a range and the player gets the whole piece', () async {
      mode = 'cut';
      RelayLog.instance.start();
      final got = await get(await seg('$base/piece'));
      expect(got.error, isNull);
      expect(got.status, 200);
      expect(got.body.length, piece.length);
      expect(got.body, piece, reason: 'byte for byte, the part before the cut and the rest');
      expect(asked, ['', 'bytes=120000-299999'], reason: 'asked once more, from the byte it got to');
      expect(RelayLog.instance.resumed, 1);
      expect(RelayLog.instance.line, contains('1 piece carried on after breaking off'));
    });

    test('stalled (nothing more for a while): asked again from where it got to', () async {
      mode = 'stall';
      StreamProxy.stallAfter = const Duration(milliseconds: 400);
      final got = await get(await seg('$base/piece'));
      expect(got.error, isNull);
      expect(got.body, piece);
      expect(asked.last, 'bytes=120000-299999');
    });

    test('the player seeked away and left: the stalled piece is not asked for again, and its host connection is let go', () async {
      mode = 'stall';
      StreamProxy.stallAfter = const Duration(milliseconds: 400);
      RelayLog.instance.start();
      final client = HttpClient();
      try {
        final res = await (await client.getUrl(Uri.parse(await seg('$base/piece')))).close();
        var got = 0;
        final all = Completer<void>();
        final sub = res.listen((c) {
          got += c.length;
          if (got >= 120000 && !all.isCompleted) all.complete();
        });
        await all.future;
        StreamProxy.instance.seeked();
        await sub.cancel();
        client.close(force: true);
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(asked, [''], reason: 'no ask for the rest: the player had moved on from it');
      expect(RelayLog.instance.resumed, 0);
      expect(RelayLog.instance.dropped, 1);
      expect(RelayLog.instance.line, contains('1 piece let go after a seek'));
      final gone = held.single;
      await expectLater(gone.drain<void>().timeout(const Duration(seconds: 2)), completes);
    });

    test('a seek after the piece was asked for, with the player still reading it whole: nothing changes', () async {
      mode = 'whole';
      final wrapped = await seg('$base/piece');
      StreamProxy.instance.seeked();
      final got = await get(wrapped);
      expect(got.body, piece);
      expect(asked, ['']);
    });

    test("a range asked for by the player is carried on inside that range", () async {
      mode = 'whole';
      final client = HttpClient();
      try {
        final rq = await client.getUrl(Uri.parse(await seg('$base/piece')));
        rq.headers.set(HttpHeaders.rangeHeader, 'bytes=1000-1999');
        final res = await rq.close();
        final body = await res.fold<List<int>>([], (all, c) => all..addAll(c));
        expect(res.statusCode, 206);
        expect(body, piece.sublist(1000, 2000));
      } finally {
        client.close(force: true);
      }
    });

    test('a piece whose length the host does not say is passed on as it comes, as before', () async {
      mode = 'chunked';
      final got = await get(await seg('$base/piece'));
      expect(got.body, piece.sublist(0, 100000));
      expect(asked, [''], reason: 'nothing to carry on from: no range is asked');
    });
  });

  group("a master's qualities", () {
    test('keep CODECS and frame rate, best first', () async {
      final v = await StreamProxy.instance.variants('$base/master.m3u8');
      expect([for (final x in v) x.label], ['4K', '1080p']);
      expect(v.first.codecs, 'avc1.640033,mp4a.40.2');
      expect(v.first.frameRate, closeTo(23.976, 0.001));
      expect(v.last.codecs, 'avc1.640028,mp4a.40.2');
      expect(v.first.url, contains('#only='), reason: 'separate sound: each plays as the master narrowed to it');
    });

    test('qualities that give no size are each kept, named by their bitrate', () async {
      final v = await StreamProxy.instance.variants('$base/nosize.m3u8');
      expect([for (final x in v) x.label], ['8.0 Mbps', '2.0 Mbps']);
      expect([for (final x in v) x.lines], [0, 0]);
    });

    test('narrowed to one quality: only the sound and subtitles it names, and no I-frame playlist', () async {
      final v = await StreamProxy.instance.variants('$base/master.m3u8');
      final hd = v.firstWhere((x) => x.label == '1080p');
      final text = (await get(await StreamProxy.instance.wrap(hd.url))).body;
      final playlist = utf8.decode(text);
      expect(RegExp('#EXT-X-STREAM-INF').allMatches(playlist).length, 1);
      expect(playlist, contains('GROUP-ID="aac"'));
      expect(playlist, isNot(contains('GROUP-ID="ac3"')));
      expect(playlist, contains('GROUP-ID="subs"'));
      expect(playlist, isNot(contains('GROUP-ID="cc"')));
      expect(playlist, isNot(contains('I-FRAME')));
    });

    test('StreamProxy.narrow: a plain quality becomes the master narrowed to it; a narrowed one stays', () {
      final n = StreamProxy.narrow('$base/master.m3u8', '$base/v1080.m3u8');
      expect(n, startsWith('$base/master.m3u8#only='));
      expect(StreamProxy.narrow('$base/master.m3u8', n), n);
    });
  });

  group('DecodeCheck', () {
    const v4k = StreamVariant(url: 'a', width: 3840, height: 2160, codecs: 'avc1.640033,mp4a.40.2');
    const v1080 = StreamVariant(url: 'b', width: 1920, height: 1080, codecs: 'avc1.640028');
    const av1 = StreamVariant(url: 'c', width: 3840, height: 1606, codecs: 'av01.0.12M.10');

    test('a 4K quality no decoder takes is left out; one only its level is doubted for is marked', () async {
      final seen = <String>[];
      DecodeCheck.debugAnswers = (asked) {
        seen.addAll(asked.map((v) => v.url));
        return [for (final v in asked) v.url == 'a' ? 'level' : 'no'];
      };
      final kept = await DecodeCheck.playable(const [av1, v4k, v1080]);
      expect(seen, ['c', 'a'], reason: 'only qualities bigger than 1080p, that say their codec');
      expect([for (final v in kept) v.url], ['a', 'b']);
      expect(kept.first.decoderDoubt, isTrue);
      expect(kept.last.decoderDoubt, isFalse);
    });

    test('never all of them, and nothing changes when the device cannot be asked', () async {
      DecodeCheck.debugAnswers = (asked) => [for (final _ in asked) 'no'];
      expect([for (final v in await DecodeCheck.playable(const [v4k, av1])) v.url], ['a', 'c']);
      DecodeCheck.debugAnswers = (asked) => throw StateError('no device');
      expect([for (final v in await DecodeCheck.playable(const [v4k, v1080])) v.url], ['a', 'b']);
    });
  });
}
