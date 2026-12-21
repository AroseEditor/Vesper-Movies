import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/telegram/telegram.dart';
import 'package:vyse_tv/data/telegram/telegram_service.dart' show tgThumbType;
import 'package:vyse_tv/screens/telegram/telegram_widgets.dart' show tgDate;

void main() {
  group('links to posts', () {
    test('public channel posts in every shape the apps make', () {
      const want = TgLink(username: 'somechannel', messageId: 123);
      for (final s in [
        'https://t.me/somechannel/123',
        'http://t.me/somechannel/123',
        't.me/somechannel/123',
        'https://www.t.me/somechannel/123',
        'https://t.me/s/somechannel/123',
        'https://t.me/somechannel/123?single',
        'https://t.me/somechannel/123?comment=4',
        'https://telegram.me/somechannel/123',
        'https://telegram.dog/somechannel/123',
        'https://t.me/somechannel/45/123',
        'tg://resolve?domain=somechannel&post=123',
        '  https://t.me/somechannel/123  ',
      ]) {
        expect(TgLink.parse(s), want, reason: s);
      }
    });

    test('private channel posts', () {
      expect(TgLink.parse('https://t.me/c/1234567890/77'), const TgLink(channelId: 1234567890, messageId: 77));
      expect(TgLink.parse('https://t.me/c/1234567890/5/77'), const TgLink(channelId: 1234567890, messageId: 77));
      expect(TgLink.parse('tg://privatepost?channel=1234567890&post=77'), const TgLink(channelId: 1234567890, messageId: 77));
      expect(TgLink.parse('https://t.me/c/1234567890/77')!.isPrivate, isTrue);
      expect(TgLink.parse('https://t.me/c/1234567890/77')!.url, 'https://t.me/c/1234567890/77');
    });

    test('what is not a post', () {
      for (final s in [
        '',
        'the matrix',
        'https://t.me/somechannel',
        'https://t.me/joinchat/AAAAAE',
        'https://t.me/+AbCdEf123',
        'https://t.me/proxy?server=1.2.3.4&port=443&secret=dd00',
        'https://t.me/addstickers/abc',
        'https://t.me/somechannel/abc',
        'https://t.me/somechannel/0',
        'https://example.com/somechannel/123',
        'https://t.me/c/abc/77',
        'tg://resolve?domain=somechannel',
        'magnet:?xt=urn:btih:abc',
      ]) {
        expect(TgLink.parse(s), isNull, reason: s);
      }
    });
  });

  group('proxy links', () {
    const hex = '0123456789abcdef0123456789abcdef';
    test('MTProxy links, plain, dd and ee (fake TLS) secrets, hex or base64', () {
      final p = TgProxy.parse('tg://proxy?server=proxy.example.org&port=443&secret=$hex')!;
      expect(p.kind, TgProxyKind.mtproto);
      expect(p.host, 'proxy.example.org');
      expect(p.port, 443);
      expect(p.secretBytes!.length, 16);
      expect(TgProxy.parse('https://t.me/proxy?server=1.2.3.4&port=8443&secret=dd$hex')!.secretBytes![0], 0xdd);
      final ee = TgProxy.parse('https://t.me/proxy?server=1.2.3.4&port=443&secret=ee${hex}6578616d706c652e636f6d')!;
      expect(ee.secretBytes![0], 0xee);
      expect(String.fromCharCodes(ee.secretBytes!.sublist(17)), 'example.com');
      final b64 = TgProxy.parse('tg://proxy?server=1.2.3.4&port=443&secret=7gEjRWeJq83vASNFZ4mrze9leGFtcGxlLmNvbQ')!;
      expect(b64.secretBytes![0], 0xee);
      expect(b64.secretBytes!.length, 28);
    });

    test('SOCKS5 links', () {
      final s = TgProxy.parse('tg://socks?server=10.0.0.2&port=1080&user=me&pass=p%40ss')!;
      expect(s.kind, TgProxyKind.socks5);
      expect((s.host, s.port, s.user, s.pass), ('10.0.0.2', 1080, 'me', 'p@ss'));
      final t = TgProxy.parse('socks5://me:secret@10.0.0.2:1080')!;
      expect((t.host, t.port, t.user, t.pass), ('10.0.0.2', 1080, 'me', 'secret'));
      final open = TgProxy.parse('socks5://10.0.0.2:1080')!;
      expect((open.user, open.pass), (null, null));
      expect(TgProxy.parse('https://t.me/socks?server=10.0.0.2&port=1080')!.kind, TgProxyKind.socks5);
    });

    test('the saved link reads back the same, and the label tells no secret', () {
      for (final s in ['tg://proxy?server=proxy.example.org&port=443&secret=$hex', 'tg://socks?server=10.0.0.2&port=1080&user=me&pass=p%40ss']) {
        final p = TgProxy.parse(s)!;
        final again = TgProxy.parse(p.link)!;
        expect((again.kind, again.host, again.port, again.secret, again.user, again.pass), (p.kind, p.host, p.port, p.secret, p.user, p.pass));
        expect(p.label, isNot(contains(hex)));
        expect(p.label, isNot(contains('p@ss')));
      }
    });

    test('what is not a proxy', () {
      for (final s in [
        '',
        'tg://proxy?server=1.2.3.4&port=443',
        'tg://proxy?server=1.2.3.4&port=443&secret=nothex!',
        'tg://proxy?server=1.2.3.4&port=443&secret=0123',
        'tg://proxy?port=443&secret=$hex',
        'tg://proxy?server=1.2.3.4&port=99999&secret=$hex',
        'https://example.com/proxy?server=1.2.3.4&port=443&secret=$hex',
        'socks5://10.0.0.2',
        'https://t.me/somechannel/123',
      ]) {
        expect(TgProxy.parse(s), isNull, reason: s);
      }
    });
  });

  group('byte ranges', () {
    test('every shape a player sends', () {
      expect(tgRange(null, 1000), (start: 0, end: 1000, whole: true));
      expect(tgRange('bytes=0-', 1000), (start: 0, end: 1000, whole: false));
      expect(tgRange('bytes=100-199', 1000), (start: 100, end: 200, whole: false));
      expect(tgRange('bytes=900-5000', 1000), (start: 900, end: 1000, whole: false));
      expect(tgRange('bytes=-100', 1000), (start: 900, end: 1000, whole: false));
      expect(tgRange('bytes=-5000', 1000), (start: 0, end: 1000, whole: false));
      expect(tgRange('bytes=0-99, 200-299', 1000), (start: 0, end: 100, whole: false));
      expect(tgRange('Bytes=5-9', 1000), (start: 5, end: 10, whole: false));
    });

    test('what cannot be served', () {
      expect(tgRange('bytes=1000-', 1000), isNull);
      expect(tgRange('bytes=200-100', 1000), isNull);
      expect(tgRange('bytes=abc', 1000), isNull);
      expect(tgRange('items=0-1', 1000), isNull);
      expect(tgRange('bytes=-0', 1000), isNull);
    });
  });

  group('what a video is called and what it is', () {
    test('the caption\'s first line that says something, then the file name, then a number', () {
      expect(tgTitle(caption: 'The Long Night (2024)\n1080p WEB-DL', fileName: 'x.mkv', messageId: 9), 'The Long Night (2024)');
      expect(tgTitle(caption: '#movies @somechannel\nhttps://t.me/x\nDune Part Two', fileName: '', messageId: 9), 'Dune Part Two');
      expect(tgTitle(caption: '🔥🔥🔥', fileName: 'Dune.Part.Two.2024.2160p.mkv', messageId: 9), 'Dune Part Two 2024 2160p');
      expect(tgTitle(caption: '', fileName: 'some_show_s01e02.mp4', messageId: 9), 'some show s01e02');
      expect(tgTitle(caption: '', fileName: '', messageId: 9), 'Video 9');
      expect(tgTitle(caption: 'x' * 300, fileName: '', messageId: 9).length, lessThanOrEqualTo(140));
    });

    test('the line under the title names the file only when the caption gave the title', () {
      final a = TgVideo(chatKey: 'c1', chatTitle: '', messageId: 1, size: 1, date: DateTime(2026), caption: 'Dune', fileName: 'Dune.2021.mkv');
      expect(a.subtitle, 'Dune.2021.mkv');
      final b = TgVideo(chatKey: 'c1', chatTitle: '', messageId: 1, size: 1, date: DateTime(2026), fileName: 'Dune.2021.mkv');
      expect(b.subtitle, '');
    });

    test('video files: by type, by name; never round videos, GIFs or other files', () {
      expect(tgIsVideoFile(mime: 'video/mp4', fileName: ''), isTrue);
      expect(tgIsVideoFile(mime: 'video/x-matroska', fileName: 'a.mkv'), isTrue);
      expect(tgIsVideoFile(mime: 'application/octet-stream', fileName: 'Film.2024.MKV'), isTrue);
      expect(tgIsVideoFile(mime: 'application/x-matroska', fileName: ''), isTrue);
      expect(tgIsVideoFile(mime: 'application/octet-stream', fileName: 'movie.avi'), isTrue);
      expect(tgIsVideoFile(mime: 'application/pdf', fileName: 'book.pdf'), isFalse);
      expect(tgIsVideoFile(mime: 'application/zip', fileName: 'film.mkv.zip'), isFalse);
      expect(tgIsVideoFile(mime: 'video/mp4', fileName: '', round: true), isFalse);
      expect(tgIsVideoFile(mime: 'video/mp4', fileName: '', animated: true), isFalse);
    });

    test('the file ending the player is given', () {
      expect(tgEnding('Film.MKV', ''), 'mkv');
      expect(tgEnding('', 'video/x-matroska'), 'mkv');
      expect(tgEnding('', 'video/webm'), 'webm');
      expect(tgEnding('', 'video/quicktime'), 'mov');
      expect(tgEnding('', 'video/mp4'), 'mp4');
      expect(tgEnding('notes.txt', 'video/mp4'), 'mp4');
    });

    test('quality, size, length, date', () {
      expect(tgQuality(3840, 2160), '4K');
      expect(tgQuality(1920, 1080), '1080p');
      expect(tgQuality(1920, 800), '1080p');
      expect(tgQuality(1080, 1920), '1080p');
      expect(tgQuality(1280, 720), '720p');
      expect(tgQuality(854, 480), '480p');
      expect(tgQuality(0, 0), '');
      expect(tgSize(1536 * 1024 * 1024), '1.5 GB');
      expect(tgSize(734 * 1024 * 1024), '734 MB');
      expect(tgSize(0), '');
      expect(tgDuration(const Duration(hours: 1, minutes: 42, seconds: 7)), '1:42:07');
      expect(tgDuration(const Duration(minutes: 4, seconds: 5)), '4:05');
      expect(tgDuration(null), '');
      final now = DateTime(2026, 12, 10, 15);
      expect(tgDate(DateTime(2026, 12, 10, 1), now: now), 'Today');
      expect(tgDate(DateTime(2026, 12, 9, 23), now: now), 'Yesterday');
      expect(tgDate(DateTime(2026, 3, 4), now: now), '4 Mar');
      expect(tgDate(DateTime(2024, 3, 4), now: now), '4 Mar 2024');
    });

    test('initials of a chat with no picture', () {
      expect(const TgChat(key: 'c1', kind: TgChatKind.channel, title: 'Movie Night Club').initials, 'MC');
      expect(const TgChat(key: 'c1', kind: TgChatKind.channel, title: 'films').initials, 'F');
      expect(const TgChat(key: 'c1', kind: TgChatKind.channel, title: '🎬 Cinema 4K').initials, 'C4');
      expect(const TgChat(key: 'c1', kind: TgChatKind.channel, title: '🎬').initials, '?');
    });

    test('which still picture of a file to fetch', () {
      expect(tgThumbType([('s', 90), ('m', 320), ('x', 800)]), 'm');
      expect(tgThumbType([('x', 800), ('y', 1280)]), 'x');
      expect(tgThumbType([('m', 320), ('', 0)]), 'm');
      expect(tgThumbType([]), isNull);
    });
  });

  group('two newest-first lists, merged a page at a time', () {
    Future<List<int>> Function() pages(List<List<int>> all) {
      var i = 0;
      return () async => i < all.length ? all[i++] : const <int>[];
    }

    Future<List<int>> drain(TgMerge<int> m) async {
      final out = <int>[];
      for (var guard = 0; guard < 100 && !m.done; guard++) {
        out.addAll(await m.more());
      }
      return out;
    }

    test('in order, nothing lost, nothing twice', () async {
      final m = TgMerge<int>([
        pages([
          [100, 90, 80],
          [50, 40],
          [10],
        ]),
        pages([
          [95, 60],
          [55, 45, 5],
        ]),
      ], newer: (a, b) => a > b, same: (a, b) => a == b);
      final first = await m.more();
      expect(first.first, 100);
      final all = [...first, ...await drain(m)];
      expect(all, [100, 95, 90, 80, 60, 55, 50, 45, 40, 10, 5]);
      expect(m.done, isTrue);
    });

    test('an item in both lists comes once', () async {
      final m = TgMerge<int>([
        pages([
          [30, 20, 10],
        ]),
        pages([
          [20, 15],
        ]),
      ], newer: (a, b) => a > b, same: (a, b) => a == b);
      expect(await drain(m), [30, 20, 15, 10]);
    });

    test('one empty list', () async {
      final m = TgMerge<int>([pages([]), pages([[3, 2], [1]])], newer: (a, b) => a > b, same: (a, b) => a == b);
      expect(await drain(m), [3, 2, 1]);
    });
  });

  test('a place kept for Continue watching reads back the same', () {
    final v = TgVideo(chatKey: 'c42', chatTitle: 'Films', messageId: 7, size: 123456, date: DateTime.fromMillisecondsSinceEpoch(1700000000000), fileName: 'a.mkv', caption: 'A', mime: 'video/x-matroska', duration: const Duration(minutes: 90), width: 1920, height: 1080, preview: Uint8List(3));
    final p = TgPlace(video: v, position: const Duration(minutes: 30), duration: const Duration(minutes: 90), at: DateTime.fromMillisecondsSinceEpoch(1700000500000), peer: const {'id': 42, 'h': -99});
    final back = TgPlace.fromJson(p.toJson())!;
    expect((back.video.id, back.video.title, back.video.size, back.video.quality, back.position, back.duration), (v.id, v.title, v.size, v.quality, p.position, p.duration));
    expect(back.peer, equals(p.peer));
    expect(back.fraction, closeTo(1 / 3, .001));
    expect(back.finished, isFalse);
    expect(TgPlace(video: v, position: const Duration(minutes: 89), duration: const Duration(minutes: 90), at: DateTime(2026)).finished, isTrue);
  });

  test('what went wrong, in words', () {
    expect(tgSay(const TgTrouble('Sign in first.')), 'Sign in first.');
    expect(tgSay(Exception('[FLOOD_WAIT_420] wait')), contains('7 minutes'));
    expect(tgSay(Exception('[FLOOD_WAIT_30] wait')), contains('30 seconds'));
    expect(tgSay(Exception('[PHONE_CODE_INVALID] (code 400)')), contains("isn't right"));
    expect(tgSay(Exception('[SESSION_PASSWORD_NEEDED]')), contains('SESSION_PASSWORD_NEEDED'));
    expect(tgSay(Exception('[AUTH_KEY_UNREGISTERED]')), contains('Sign in again'));
    expect(tgSay(StateError('Not connected')), contains('proxy'));
  });
}
