
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/discord/discord_activity.dart';
import 'package:vyse_tv/data/discord/discord_ipc.dart';
import 'package:vyse_tv/data/discord/discord_presence.dart';
import 'package:vyse_tv/data/discord/discord_status.dart';


class FakeDiscord {
  bool running = true;

  bool silent = false;

  bool refuseNewer = false;
  String acceptId = VesperDiscord.clientId;
  int opened = 0;
  final handshakes = <Map<String, dynamic>>[];
  final activities = <Map<String, dynamic>?>[];
  final pids = <Object?>[];
  final pongs = <Map<String, dynamic>>[];
  bool pingFirst = false;
  FakePipe? pipe;

  Future<DiscordPipe?> open() async {
    if (!running) return null;
    opened++;
    return pipe = FakePipe(this);
  }

  void quit() {
    running = false;
    pipe?.end();
  }
}

class FakePipe implements DiscordPipe {
  FakePipe(this.d);
  final FakeDiscord d;
  final _inbox = BytesBuilder(copy: false);
  Completer<void>? _more;
  bool closed = false;
  bool ended = false;

  void _reply(int op, Map<String, dynamic> body) {
    _inbox.add(encodeDiscordFrame(op, body));
    _more?.complete();
    _more = null;
  }

  void end() {
    ended = true;
    _more?.complete();
    _more = null;
  }

  @override
  Future<void> write(Uint8List bytes) async {
    if (closed || ended) throw const DiscordClosed('closed');
    var at = 0;
    while (at < bytes.length) {
      final (op, len) = decodeDiscordHeader(bytes.sublist(at, at + 8));
      final body = jsonDecode(utf8.decode(bytes.sublist(at + 8, at + 8 + len))) as Map<String, dynamic>;
      at += 8 + len;
      _take(op, body);
    }
  }

  void _take(int op, Map<String, dynamic> body) {
    if (op == DiscordOp.pong) {
      d.pongs.add(body);
      return;
    }
    if (d.silent) return;
    if (op == DiscordOp.handshake) {
      d.handshakes.add(body);
      if (body['client_id'] != d.acceptId) {
        _reply(DiscordOp.close, {'code': 4000, 'message': 'Invalid Client ID'});
        end();
        return;
      }
      _reply(DiscordOp.frame, {
        'cmd': 'DISPATCH',
        'evt': 'READY',
        'data': {'v': 1, 'user': {'username': 'someone'}},
      });
      return;
    }
    if (op == DiscordOp.frame && body['cmd'] == 'SET_ACTIVITY') {
      if (d.pingFirst) _reply(DiscordOp.ping, {'n': 1});
      final args = body['args'] as Map<String, dynamic>;
      final a = args['activity'] as Map<String, dynamic>?;
      if (d.refuseNewer && a != null && a.containsKey('status_display_type')) {
        _reply(DiscordOp.frame, {
          'cmd': 'SET_ACTIVITY',
          'evt': 'ERROR',
          'nonce': body['nonce'],
          'data': {'code': 4000, 'message': 'child "activity" fails'},
        });
        return;
      }
      d.activities.add(a);
      d.pids.add(args['pid']);
      _reply(DiscordOp.frame, {'cmd': 'SET_ACTIVITY', 'nonce': 'not-yours', 'data': null});
      _reply(DiscordOp.frame, {'cmd': 'SET_ACTIVITY', 'nonce': body['nonce'], 'data': a});
    }
  }

  @override
  Future<Uint8List> read(int n) async {
    while (_inbox.length < n) {
      if (closed || ended) throw const DiscordClosed('ended');
      await (_more ??= Completer<void>()).future;
    }
    final all = _inbox.takeBytes();
    _inbox.add(Uint8List.sublistView(all, n));
    return Uint8List.fromList(all.sublist(0, n));
  }

  @override
  Future<void> close() async {
    closed = true;
    _more?.complete();
    _more = null;
  }
}


final t0 = DateTime.utc(2026, 11, 30, 20);

NowWatching film({bool paused = false, String? image = 'https://image.tmdb.org/t/p/w500/x.jpg'}) => NowWatching(
      title: 'Interstellar',
      year: '2014',
      image: image,
      link: 'https://www.themoviedb.org/movie/157336',
      position: const Duration(minutes: 72, seconds: 4),
      duration: const Duration(hours: 2, minutes: 49),
      paused: paused,
      at: t0,
    );

NowWatching episode({bool paused = false}) => NowWatching(
      title: 'Breaking Bad',
      year: '2008',
      image: 'https://image.tmdb.org/t/p/w500/bb.jpg',
      link: 'https://www.themoviedb.org/tv/1396',
      show: true,
      season: 2,
      episode: 5,
      episodeName: 'Breakage',
      position: const Duration(minutes: 21, seconds: 4),
      duration: const Duration(minutes: 47),
      paused: paused,
      at: t0,
    );

Map<String, dynamic> act(PresenceSnapshot s, {bool titles = true, DateTime? now}) => discordActivity(s, titles: titles, now: now ?? t0);

PresenceSnapshot snap({
  NowWatching? video,
  NowChannel? channel,
  NowSong? song,
  NowBook? book,
  NowReading? reading,
  String section = 'home',
  bool settings = false,
}) =>
    PresenceSnapshot(started: t0.subtract(const Duration(minutes: 30)), section: section, inSettings: settings, video: video, channel: channel, song: song, book: book, reading: reading);

Iterable<String> texts(Map<String, dynamic> a) sync* {
  for (final k in ['details', 'state']) {
    if (a[k] is String) yield a[k] as String;
  }
  final assets = a['assets'] as Map<String, dynamic>;
  for (final k in ['large_text', 'small_text']) {
    if (assets[k] is String) yield assets[k] as String;
  }
}

void main() {
  group('frames', () {
    test('header is op and length, little-endian, then the JSON', () {
      final f = encodeDiscordFrame(DiscordOp.handshake, {'v': 1, 'client_id': '42'});
      expect(f.sublist(0, 4), [0, 0, 0, 0]);
      final body = utf8.encode('{"v":1,"client_id":"42"}');
      expect(f.sublist(4, 8), [body.length, 0, 0, 0]);
      expect(f.sublist(8), body);
      final (op, len) = decodeDiscordHeader(encodeDiscordFrame(DiscordOp.frame, {'a': 'é' * 200}));
      expect(op, 1);
      expect(len, utf8.encode(jsonEncode({'a': 'é' * 200})).length);
      expect(len, greaterThan(255));
    });

    test('endpoints: Windows pipes as Discord writes them, Unix sockets in every folder Discord uses', () {
      final win = discordEndpoints(windows: true);
      expect(win.first, r'\\?\pipe\discord-ipc-0');
      expect(win.last, r'\\?\pipe\discord-ipc-9');
      expect(win, hasLength(10));
      final unix = discordEndpoints(windows: false, env: {'XDG_RUNTIME_DIR': '/run/user/1000', 'TMPDIR': '/var/folders/ab/T/'});
      expect(unix.first, '/run/user/1000/discord-ipc-0');
      expect(unix, contains('/run/user/1000/app/com.discordapp.Discord/discord-ipc-0'));
      expect(unix, contains('/run/user/1000/snap.discord/discord-ipc-0'));
      expect(unix, contains('/run/user/1000/.flatpak/dev.vencord.Vesktop/xdg-run/discord-ipc-0'));
      expect(unix, contains('/var/folders/ab/T/discord-ipc-0'));
      expect(unix, contains('/tmp/discord-ipc-9'));
      expect(unix.toSet().length, unix.length);
      expect(unix.lastIndexWhere((p) => p.endsWith('-0')), lessThan(unix.indexWhere((p) => p.endsWith('-1'))));
    });

    test('Windows pipe reader: reads whole frames however the bytes come, and says when it ended', () async {
      final dir = await Directory.systemTemp.createTemp('vyse_discord');
      try {
        final file = File('${dir.path}/frames');
        await file.writeAsBytes([...encodeDiscordFrame(1, {'evt': 'READY'}), ...encodeDiscordFrame(1, {'n': 2})]);
        final pipe = FileDiscordPipe(await file.open());
        final (op, len) = decodeDiscordHeader(await pipe.read(8));
        expect(op, 1);
        expect(jsonDecode(utf8.decode(await pipe.read(len))), {'evt': 'READY'});
        final (_, len2) = decodeDiscordHeader(await pipe.read(8));
        expect(jsonDecode(utf8.decode(await pipe.read(len2))), {'n': 2});
        await expectLater(pipe.read(8), throwsA(isA<DiscordClosed>()));
        await pipe.close();
      } finally {
        await dir.delete(recursive: true);
      }
    });
  });

  group('handshake and SET_ACTIVITY', () {
    test('handshake v1 with the application id, READY back', () async {
      final d = FakeDiscord();
      final rpc = await DiscordRpc.connect(VesperDiscord.clientId, open: d.open);
      expect(rpc, isNotNull);
      expect(d.handshakes.single, {'v': 1, 'client_id': VesperDiscord.clientId});
      await rpc!.close();
    });

    test('Discord not running, a wrong id, or no answer: no connection, no error', () async {
      final off = FakeDiscord()..running = false;
      expect(await DiscordRpc.connect(VesperDiscord.clientId, open: off.open), isNull);
      final wrong = FakeDiscord()..acceptId = 'someone else';
      expect(await DiscordRpc.connect(VesperDiscord.clientId, open: wrong.open), isNull);
      final hung = FakeDiscord()..silent = true;
      expect(await DiscordRpc.connect(VesperDiscord.clientId, open: hung.open, timeout: const Duration(milliseconds: 200)), isNull);
      expect(hung.pipe!.closed, isTrue);
      expect(await DiscordRpc.connect(VesperDiscord.clientId, open: () => throw const SocketException('nope')), isNull);
    });

    test('SET_ACTIVITY carries our pid, waits for its own nonce, answers a PING on the way', () async {
      final d = FakeDiscord()..pingFirst = true;
      final rpc = (await DiscordRpc.connect(VesperDiscord.clientId, open: d.open))!;
      await rpc.setActivity({'details': 'Browsing Home'});
      await rpc.setActivity(null);
      expect(d.activities, [
        {'details': 'Browsing Home'},
        null,
      ]);
      expect(d.pids.first, pid);
      expect(d.pongs, hasLength(2));
      await rpc.close();
    });

    test('a refused activity is DiscordRefused and the connection stays; a closed pipe is DiscordClosed', () async {
      final d = FakeDiscord()..refuseNewer = true;
      final rpc = (await DiscordRpc.connect(VesperDiscord.clientId, open: d.open))!;
      await expectLater(rpc.setActivity({'status_display_type': 2}), throwsA(isA<DiscordRefused>()));
      expect(rpc.isOpen, isTrue);
      await rpc.setActivity({'details': 'ok'});
      d.quit();
      await expectLater(rpc.setActivity({'details': 'gone'}), throwsA(isA<DiscordClosed>()));
      expect(rpc.isOpen, isFalse);
    });

    test('over a real socket: frames split and joined arrive whole', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final got = <Map<String, dynamic>>[];
      server.listen((client) {
        final buf = BytesBuilder();
        client.listen((data) {
          buf.add(data);
          while (buf.length >= 8) {
            final all = buf.toBytes();
            final (op, len) = decodeDiscordHeader(all);
            if (all.length < 8 + len) break;
            final body = jsonDecode(utf8.decode(all.sublist(8, 8 + len))) as Map<String, dynamic>;
            buf.clear();
            buf.add(all.sublist(8 + len));
            got.add(body);
            final reply = op == DiscordOp.handshake
                ? encodeDiscordFrame(DiscordOp.frame, {'cmd': 'DISPATCH', 'evt': 'READY', 'data': {'v': 1}})
                : encodeDiscordFrame(DiscordOp.frame, {'cmd': 'SET_ACTIVITY', 'nonce': body['nonce']});
            final half = reply.length ~/ 2;
            for (var i = 0; i < half; i++) {
              client.add([reply[i]]);
            }
            client.add(reply.sublist(half));
          }
        });
      });
      final rpc = await DiscordRpc.connect(VesperDiscord.clientId, open: () async => SocketDiscordPipe(await Socket.connect(InternetAddress.loopbackIPv4, server.port)));
      expect(rpc, isNotNull);
      await rpc!.setActivity({'details': 'Reading One Piece'});
      expect(got.first['client_id'], VesperDiscord.clientId);
      expect((got.last['args'] as Map)['activity'], {'details': 'Reading One Piece'});
      await rpc.close();
      await server.close();
    });

    test('over a Unix socket (macOS, Linux)', () async {
      final dir = await Directory.systemTemp.createTemp('vyse_ipc');
      final path = '${dir.path}/discord-ipc-0';
      final server = await ServerSocket.bind(InternetAddress(path, type: InternetAddressType.unix), 0);
      server.listen((client) {
        client.listen((data) {
          final (op, _) = decodeDiscordHeader(data);
          if (op == DiscordOp.handshake) client.add(encodeDiscordFrame(DiscordOp.frame, {'evt': 'READY'}));
        });
      });
      expect(FileSystemEntity.typeSync(path, followLinks: false), FileSystemEntityType.unixDomainSock);
      final rpc = await DiscordRpc.connect(VesperDiscord.clientId,
          open: () async => SocketDiscordPipe(await Socket.connect(InternetAddress(path, type: InternetAddressType.unix), 0)));
      expect(rpc, isNotNull);
      await rpc!.close();
      await server.close();
      await dir.delete(recursive: true);
    }, skip: Platform.isWindows ? 'Unix sockets: macOS and Linux' : false);
  });

  group('what each state says', () {
    test('a film: Watching, title (year), the poster linking to its page, a progress bar', () {
      final a = act(snap(video: film()));
      expect(a['type'], 3);
      expect(a['status_display_type'], 2);
      expect(a['details'], 'Interstellar (2014)');
      expect(a['details_url'], 'https://www.themoviedb.org/movie/157336');
      expect(a['state'], 'Movie');
      final start = t0.subtract(const Duration(minutes: 72, seconds: 4)).millisecondsSinceEpoch;
      expect(a['timestamps'], {'start': start, 'end': start + const Duration(hours: 2, minutes: 49).inMilliseconds});
      expect(a['assets'], {
        'large_image': 'https://image.tmdb.org/t/p/w500/x.jpg',
        'large_text': 'Interstellar (2014)',
        'large_url': 'https://www.themoviedb.org/movie/157336',
        'small_image': VesperDiscord.icon,
        'small_text': 'Vesper Movies',
        'small_url': VesperDiscord.site,
      });
      expect(a['buttons'], [
        {'label': 'Get Vesper Movies', 'url': VesperDiscord.site},
        {'label': 'Join the Vesper Movies Discord', 'url': VesperDiscord.invite},
      ]);
      for (final b in (a['buttons'] as List).cast<Map<String, dynamic>>()) {
        expect((b['label'] as String).length, inInclusiveRange(1, 32));
      }
    });

    test('paused: says so and where, and no clock runs', () {
      final a = act(snap(video: film(paused: true)));
      expect(a['state'], 'Paused · 1:12:04 of 2:49:00');
      expect(a.containsKey('timestamps'), isFalse);
      final e = act(snap(video: episode(paused: true)));
      expect(e['state'], 'Paused · S2 · E5 · 21:04 of 47:00');
    });

    test('an episode: the show, then "S2 · E5 · name"', () {
      final a = act(snap(video: episode()));
      expect(a['details'], 'Breaking Bad');
      expect(a['state'], 'S2 · E5 · Breakage');
      expect((a['assets'] as Map)['large_text'], 'Breaking Bad · Season 2, Episode 5');
    });

    test('anime: episodes without a season; an anime film; an adult one never by name', () {
      final ep = NowWatching(title: 'Frieren', anime: true, show: true, season: 0, episode: 12, episodeName: 'A Real Hero', image: 'https://s4.anilist.co/x.jpg', link: 'https://anilist.co/anime/154587', at: t0);
      expect(act(snap(video: ep))['state'], 'Episode 12 · A Real Hero');
      final movie = NowWatching(title: 'Your Name.', year: '2016', anime: true, at: t0);
      expect(act(snap(video: movie))['state'], 'Anime film');
      final adult = NowWatching(title: 'Something 18+', anime: true, show: true, episode: 1, adult: true, image: 'https://s4.anilist.co/y.jpg', link: 'https://anilist.co/anime/1', at: t0);
      final a = act(snap(video: adult));
      expect(jsonEncode(a), isNot(contains('Something')));
      expect(jsonEncode(a), isNot(contains('anilist')));
      expect(a['details'], 'Watching anime');
      expect(a['status_display_type'], 0);
    });

    test('Show titles off: what kind of thing, never which, and no pictures but the icon', () {
      for (final v in [film(), episode()]) {
        final a = act(snap(video: v), titles: false);
        final s = jsonEncode(a);
        expect(s, isNot(contains('Interstellar')));
        expect(s, isNot(contains('Breaking')));
        expect(s, isNot(contains('tmdb')));
        expect((a['assets'] as Map)['large_image'], VesperDiscord.icon);
        expect(a['status_display_type'], 0);
      }
      expect(act(snap(video: film()), titles: false)['details'], 'Watching a movie');
      expect(act(snap(video: episode()), titles: false)['details'], 'Watching a show');
      expect(act(snap(video: film(paused: true)), titles: false)['state'], 'Paused');
      final song = NowSong(title: 'Bohemian Rhapsody', artist: 'Queen', at: t0);
      expect(act(snap(song: song), titles: false)['details'], 'Listening to music');
      expect(jsonEncode(act(snap(song: song), titles: false)), isNot(contains('Queen')));
    });

    test('Live TV: the channel, "Live TV", time since tuning in; a home-server logo is not sent', () {
      final c = NowChannel(name: 'BBC One', logo: discordImage('http://192.168.1.4:8080/logo.png'), since: t0.subtract(const Duration(minutes: 5)), at: t0);
      final a = act(snap(channel: c));
      expect(a['type'], 3);
      expect(a['details'], 'BBC One');
      expect(a['state'], 'Live TV');
      expect(a['timestamps'], {'start': t0.subtract(const Duration(minutes: 5)).millisecondsSinceEpoch});
      expect((a['assets'] as Map)['large_image'], VesperDiscord.icon);
      expect(act(snap(channel: NowChannel(name: 'BBC One', since: t0, at: t0, paused: true)))['state'], 'Live TV · Paused');
    });

    test('a song: Listening, song / artist, album on the picture, a bar; paused long ago is no longer it', () {
      final s = NowSong(title: 'Bohemian Rhapsody', artist: 'Queen', album: 'A Night at the Opera', image: 'https://lh3.googleusercontent.com/abc=w544-h544', position: const Duration(minutes: 1), duration: const Duration(minutes: 5, seconds: 55), at: t0);
      final a = act(snap(song: s));
      expect(a['type'], 2);
      expect(a['status_display_type'], 2);
      expect(a['details'], 'Bohemian Rhapsody');
      expect(a['state'], 'Queen');
      expect((a['assets'] as Map)['large_text'], 'A Night at the Opera');
      expect((a['timestamps'] as Map)['end'] - (a['timestamps'] as Map)['start'], const Duration(minutes: 5, seconds: 55).inMilliseconds);
      final paused = NowSong(title: 'Bohemian Rhapsody', artist: 'Queen', paused: true, pausedAt: t0.subtract(const Duration(minutes: 2)), at: t0);
      expect(act(snap(song: paused))['state'], 'Paused · Queen');
      final stale = NowSong(title: 'Bohemian Rhapsody', artist: 'Queen', paused: true, pausedAt: t0.subtract(const Duration(minutes: 11)), at: t0);
      expect(act(snap(song: stale, section: 'music'))['details'], 'Browsing Music');
    });

    test('an audiobook: the book, "Chapter 3 of 19 · author", the chapter as a bar', () {
      final b = NowBook(title: 'The Hobbit', author: 'J.R.R. Tolkien', chapter: 2, chapters: 19, chapterTitle: 'Chapter 3', image: 'https://covers.example.org/hobbit.jpg', position: const Duration(minutes: 3), duration: const Duration(minutes: 40), at: t0);
      final a = act(snap(book: b));
      expect(a['type'], 2);
      expect(a['details'], 'The Hobbit');
      expect(a['state'], 'Chapter 3 of 19 · J.R.R. Tolkien');
      expect((a['assets'] as Map)['large_text'], 'The Hobbit by J.R.R. Tolkien');
      final named = NowBook(title: 'The Hobbit', chapter: 4, chapters: 19, chapterTitle: 'Riddles in the Dark', at: t0);
      expect((act(snap(book: named))['assets'] as Map)['large_text'], 'Riddles in the Dark');
      expect(act(snap(book: NowBook(title: 'The Hobbit', chapter: 2, chapters: 19, paused: true, pausedAt: t0, at: t0)))['state'], 'Paused · Chapter 3 of 19');
      expect(act(snap(book: b, song: NowSong(title: 'x y', paused: true, pausedAt: t0, at: t0)))['details'], 'The Hobbit');
    });

    test('manga: Playing Vesper Movies, "Reading <title>", chapter and page; adult ones never by name', () {
      final r = NowReading(title: 'One Piece', chapter: 'Chapter 1084', page: 12, pages: 18, image: 'https://uploads.mangadex.org/covers/x.jpg', since: t0);
      final a = act(snap(reading: r));
      expect(a['type'], 0);
      expect(a['status_display_type'], 0);
      expect(a['details'], 'Reading One Piece');
      expect(a['state'], 'Chapter 1084 · Page 12 of 18');
      final adult = act(snap(reading: NowReading(title: 'Secret', chapter: 'Chapter 1', page: 1, adult: true, since: t0)));
      expect(adult['details'], 'Reading manga');
      expect(jsonEncode(adult), isNot(contains('Secret')));
    });

    test('browsing: which part of the app, Playing Vesper Movies, time since it opened', () {
      expect(act(snap(section: 'home'))['details'], 'Browsing Home');
      expect(act(snap(section: 'tv'))['details'], 'Browsing TV Shows');
      expect(act(snap(section: 'live'))['details'], 'Browsing Live TV');
      expect(act(snap(section: 'search'))['details'], 'Searching');
      expect(act(snap(section: 'music', settings: true))['details'], 'In Settings');
      final a = act(snap());
      expect(a['type'], 0);
      expect(a['status_display_type'], 0);
      expect(a.containsKey('state'), isFalse);
      expect(a['timestamps'], {'start': t0.subtract(const Duration(minutes: 30)).millisecondsSinceEpoch});
      expect(a['assets'], {'large_image': VesperDiscord.icon, 'large_text': 'Vesper Movies', 'large_url': VesperDiscord.site});
    });

    test('what comes first: a video, then Live TV, then audio, then manga, then browsing', () {
      final c = NowChannel(name: 'BBC One', since: t0, at: t0);
      final s = NowSong(title: 'Song', artist: 'Artist', at: t0);
      final r = NowReading(title: 'One Piece', since: t0);
      expect(act(snap(video: film(), channel: c, song: s, reading: r))['details'], 'Interstellar (2014)');
      expect(act(snap(channel: c, song: s, reading: r))['details'], 'BBC One');
      expect(act(snap(song: s, reading: r))['details'], 'Song');
      expect(act(snap(reading: r))['details'], 'Reading One Piece');
    });

    test('Discord\'s text limits: 2 to 128 characters everywhere, cut cleanly', () {
      final long = NowWatching(title: 'A' * 300, show: true, season: 1, episode: 1, episodeName: 'B' * 300, at: t0);
      final one = NowWatching(title: 'M', year: '', at: t0);
      for (final a in [act(snap(video: long)), act(snap(video: one)), act(snap(video: film())), act(snap())]) {
        for (final t in texts(a)) {
          expect(t.length, inInclusiveRange(2, 128), reason: t);
        }
      }
      expect(act(snap(video: long))['details'], endsWith('…'));
      expect(fitDiscordText('${'a' * 126}😀😀'), '${'a' * 126}…');
      expect(fitDiscordText('  '), isNull);
    });

    test('pictures: only public https images; links only https', () {
      expect(discordImage('https://image.tmdb.org/t/p/w500/x.jpg'), isNotNull);
      expect(discordImage('http://image.tmdb.org/x.jpg'), isNull);
      expect(discordImage('https://192.168.1.10/poster.jpg'), isNull);
      expect(discordImage('https://myserver.local/poster.jpg'), isNull);
      expect(discordImage('https://10-0-0-2.abc.plex.direct:32400/photo'), isNull);
      expect(discordImage('https://jelly.example.com/Items/1/Images/Primary?api_key=abc'), isNull);
      expect(discordImage('https://cdn.example.com/a.jpg?X-Plex-Token=abc'), isNull);
      expect(discordImage('https://user:pw@cdn.example.com/a.jpg'), isNull);
      expect(discordImage('https://cdn.example.com:8443/a.jpg'), isNull);
      expect(discordImage('https://cdn.example.com/${'x' * 300}.jpg'), isNull);
    });

    test('the basic activity for an older Discord drops only the newer fields', () {
      final full = act(snap(video: film()));
      final basic = basicDiscordActivity(full);
      expect(basic.containsKey('status_display_type'), isFalse);
      expect(basic.containsKey('details_url'), isFalse);
      expect((basic['assets'] as Map).containsKey('large_url'), isFalse);
      expect((basic['assets'] as Map)['large_image'], (full['assets'] as Map)['large_image']);
      expect(basic['details'], full['details']);
      expect(full.containsKey('details_url'), isTrue);
    });

    test('the same activity a few seconds on is no change; a seek or a pause is', () {
      final a = act(snap(video: film()));
      final later = act(snap(video: NowWatching(title: 'Interstellar', year: '2014', image: film().image, link: film().link, position: const Duration(minutes: 72, seconds: 14), duration: const Duration(hours: 2, minutes: 49), at: t0.add(const Duration(seconds: 11)))));
      expect(sameDiscordActivity(a, later), isTrue);
      final seeked = act(snap(video: NowWatching(title: 'Interstellar', year: '2014', image: film().image, link: film().link, position: const Duration(minutes: 90), duration: const Duration(hours: 2, minutes: 49), at: t0)));
      expect(sameDiscordActivity(a, seeked), isFalse);
      expect(sameDiscordActivity(a, act(snap(video: film(paused: true)))), isFalse);
      expect(sameDiscordActivity(null, null), isTrue);
      expect(sameDiscordActivity(a, null), isFalse);
    });
  });

  group('the sender', () {
    late DateTime now;
    late ValueNotifier<PresenceSnapshot> state;
    late ValueNotifier<bool> on, titles;
    late FakeDiscord d;
    late DiscordPresence p;

    DiscordPresence make({Duration gap = const Duration(seconds: 4)}) => DiscordPresence(
          snapshot: () => state.value,
          changes: state,
          on: on,
          titles: titles,
          connect: () => DiscordRpc.connect(VesperDiscord.clientId, open: d.open),
          now: () => now,
          gap: gap,
        );

    void setUpSender() {
      now = t0;
      state = ValueNotifier(snap());
      on = ValueNotifier(true);
      titles = ValueNotifier(true);
      d = FakeDiscord();
    }

    Future<void> wait(WidgetTester t, Duration d) async {
      const step = Duration(milliseconds: 100);
      for (var left = d; left > Duration.zero; left -= step) {
        now = now.add(step);
        await t.pump(step);
      }
    }

    testWidgets('connects and shows the state at once, then only real changes', (t) async {
      setUpSender();
      p = make()..start();
      await wait(t, const Duration(seconds: 1));
      expect(d.activities.single!['details'], 'Browsing Home');
      await wait(t, const Duration(seconds: 25));
      expect(d.activities, hasLength(1));
      state.value = snap(section: 'tv');
      await wait(t, const Duration(seconds: 1));
      expect(d.activities.last!['details'], 'Browsing TV Shows');
      await p.stop();
    });

    testWidgets('a burst of changes: at most one update every 4 s, the newest wins, never over 5 in 20 s', (t) async {
      setUpSender();
      p = make()..start();
      await wait(t, const Duration(seconds: 1));
      final sentAt = <DateTime>[];
      var seen = d.activities.length;
      for (var i = 0; i < 100; i++) {
        state.value = snap(section: i.isEven ? 'movies' : 'tv', settings: i % 3 == 0);
        await wait(t, const Duration(milliseconds: 400));
        if (d.activities.length != seen) {
          seen = d.activities.length;
          sentAt.add(now);
        }
      }
      for (var i = 4; i < sentAt.length; i++) {
        expect(sentAt[i].difference(sentAt[i - 4]), greaterThanOrEqualTo(const Duration(seconds: 16)));
      }
      for (var i = 1; i < sentAt.length; i++) {
        expect(sentAt[i].difference(sentAt[i - 1]), greaterThanOrEqualTo(const Duration(seconds: 4)));
      }
      await wait(t, const Duration(seconds: 6));
      expect(d.activities.last!['details'], discordActivity(state.value, titles: true, now: now)['details']);
      await p.stop();
    });

    testWidgets('a film: play, pause and a seek are sent; the bar running on is not', (t) async {
      setUpSender();
      state.value = snap(video: film());
      p = make()..start();
      await wait(t, const Duration(seconds: 1));
      expect(d.activities.last!['details'], 'Interstellar (2014)');
      final n = d.activities.length;
      state.value = snap(video: NowWatching(title: 'Interstellar', year: '2014', image: film().image, link: film().link, position: const Duration(minutes: 72, seconds: 15), duration: const Duration(hours: 2, minutes: 49), at: t0.add(const Duration(seconds: 11))));
      await wait(t, const Duration(seconds: 5));
      expect(d.activities, hasLength(n));
      state.value = snap(video: film(paused: true));
      await wait(t, const Duration(seconds: 5));
      expect(d.activities.last!['state'], startsWith('Paused'));
      expect(d.activities.last!.containsKey('timestamps'), isFalse);
      state.value = snap(video: NowWatching(title: 'Interstellar', year: '2014', position: const Duration(minutes: 100), duration: const Duration(hours: 2, minutes: 49), at: now));
      await wait(t, const Duration(seconds: 5));
      expect((d.activities.last!['timestamps'] as Map)['start'], now.subtract(const Duration(seconds: 5)).subtract(const Duration(minutes: 100)).millisecondsSinceEpoch);
      await p.stop();
    });

    testWidgets('Discord not open: looks again quietly, and shows the state once it is', (t) async {
      setUpSender();
      d.running = false;
      p = make()..start();
      await wait(t, const Duration(seconds: 40));
      expect(d.opened, 0);
      expect(p.linked.value, isFalse);
      d.running = true;
      await wait(t, const Duration(seconds: 16));
      expect(d.opened, 1);
      expect(p.linked.value, isTrue);
      expect(d.activities.single!['details'], 'Browsing Home');
      await p.stop();
    });

    testWidgets('Discord quits and comes back: reconnects and shows the state again', (t) async {
      setUpSender();
      p = make()..start();
      await wait(t, const Duration(seconds: 1));
      expect(d.activities, hasLength(1));
      d.quit();
      state.value = snap(section: 'music');
      await wait(t, const Duration(seconds: 6));
      expect(p.linked.value, isFalse);
      d.running = true;
      await wait(t, const Duration(seconds: 20));
      expect(d.opened, 2);
      expect(d.activities.last!['details'], 'Browsing Music');
      await p.stop();
    });

    testWidgets('Show on Discord off: the status is cleared and Discord let go; on again: back', (t) async {
      setUpSender();
      p = make()..start();
      await wait(t, const Duration(seconds: 1));
      on.value = false;
      await wait(t, const Duration(seconds: 2));
      expect(d.activities.last, isNull);
      expect(d.pipe!.closed, isTrue);
      expect(p.linked.value, isFalse);
      await wait(t, const Duration(seconds: 40));
      expect(d.opened, 1);
      on.value = true;
      await wait(t, const Duration(seconds: 2));
      expect(d.opened, 2);
      expect(d.activities.last!['details'], 'Browsing Home');
      await p.stop();
      expect(d.activities.last, isNull);
    });

    testWidgets('Show titles off: the next update has no names', (t) async {
      setUpSender();
      state.value = snap(video: episode());
      p = make()..start();
      await wait(t, const Duration(seconds: 1));
      expect(d.activities.last!['details'], 'Breaking Bad');
      titles.value = false;
      await wait(t, const Duration(seconds: 5));
      expect(d.activities.last!['details'], 'Watching a show');
      expect(jsonEncode(d.activities.last), isNot(contains('Breaking')));
      await p.stop();
    });

    testWidgets('an older Discord that refuses the newer fields gets the basic activity', (t) async {
      setUpSender();
      d.refuseNewer = true;
      state.value = snap(video: film());
      p = make()..start();
      await wait(t, const Duration(seconds: 1));
      expect(d.activities.single!['details'], 'Interstellar (2014)');
      expect(d.activities.single!.containsKey('status_display_type'), isFalse);
      state.value = snap(video: episode());
      await wait(t, const Duration(seconds: 5));
      expect(d.activities, hasLength(2));
      expect(d.activities.last!['details'], 'Breaking Bad');
      await p.stop();
    });
  });

  group('the pages\' reports', () {
    test('the latest owner shows; each takes its own off', () {
      final slot = PresenceSlot<NowReading>();
      final a = Object(), b = Object();
      slot.show(a, NowReading(title: 'A', since: t0));
      slot.show(b, NowReading(title: 'B', since: t0));
      expect(slot.value!.title, 'B');
      slot.show(a, NowReading(title: 'A2', since: t0));
      expect(slot.value!.title, 'A2');
      slot.hide(a);
      expect(slot.value!.title, 'B');
      slot.hide(b);
      expect(slot.value, isNull);
    });

    test('only on a computer', () {
      expect(DiscordStatus.here, defaultTargetPlatform == TargetPlatform.windows || defaultTargetPlatform == TargetPlatform.macOS || defaultTargetPlatform == TargetPlatform.linux);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(DiscordStatus.here, isFalse);
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      expect(DiscordStatus.here, isTrue);
      debugDefaultTargetPlatformOverride = null;
    });
  });
}
