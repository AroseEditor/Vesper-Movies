import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/telegram/telegram_relay.dart';

void main() {
  const piece = TelegramRelay.piece;
  final rnd = Random(7);
  final file = Uint8List.fromList(List<int>.generate(piece * 3 + piece ~/ 2, (_) => rnd.nextInt(256)));
  final asked = <(int, int)>[];
  var failing = false;

  Future<Uint8List> fetch(int offset, int limit) async {
    asked.add((offset, limit));
    await Future<void>.delayed(const Duration(milliseconds: 5));
    if (failing) throw const SocketException('Telegram is not there');
    return Uint8List.sublistView(file, offset, min(file.length, offset + limit));
  }

  final http = HttpClient();
  late String url;

  setUp(() async {
    asked.clear();
    failing = false;
    url = await TelegramRelay.instance.serve(id: 'c1/7', size: file.length, mime: 'video/x-matroska', name: 'A Film (2024).mkv', fetch: fetch);
  });

  tearDown(() => TelegramRelay.instance.forget('c1/7'));
  tearDownAll(() async {
    http.close(force: true);
    await TelegramRelay.instance.close();
  });

  Future<(int, Map<String, String>, Uint8List)> get(String u, {String? range, String method = 'GET'}) async {
    final rq = await http.openUrl(method, Uri.parse(u));
    if (range != null) rq.headers.set(HttpHeaders.rangeHeader, range);
    final rs = await rq.close();
    final body = BytesBuilder();
    await for (final chunk in rs) {
      body.add(chunk);
    }
    final headers = <String, String>{};
    rs.headers.forEach((k, v) => headers[k] = v.join(','));
    return (rs.statusCode, headers, body.toBytes());
  }

  test('the address: loopback, a key, the file ending a player looks at', () {
    expect(url, startsWith('http://127.0.0.1:'));
    expect(url, endsWith('.mkv'));
    expect(Uri.parse(url).pathSegments.length, 4);
    expect(url, isNot(contains(' ')));
  });

  test('HEAD says the size and that ranges work', () async {
    final (status, h, body) = await get(url, method: 'HEAD');
    expect(status, 200);
    expect(h['content-length'], '${file.length}');
    expect(h['accept-ranges'], 'bytes');
    expect(h['content-type'], 'video/x-matroska');
    expect(h.containsKey('access-control-allow-origin'), isFalse, reason: 'no web page may read it');
    expect(body, isEmpty);
  });

  test('the whole file, byte for byte', () async {
    final (status, h, body) = await get(url);
    expect(status, 200);
    expect(h['content-length'], '${file.length}');
    expect(body, file);
  });

  test('a seek: a range across two pieces, exactly', () async {
    final from = piece - 1000, to = piece + 5000;
    final (status, h, body) = await get(url, range: 'bytes=$from-$to');
    expect(status, 206);
    expect(h['content-range'], 'bytes $from-$to/${file.length}');
    expect(body, Uint8List.sublistView(file, from, to + 1));
  });

  test('the end of the file (where an MKV keeps its index)', () async {
    final (status, h, body) = await get(url, range: 'bytes=-4096');
    expect(status, 206);
    expect(body, Uint8List.sublistView(file, file.length - 4096));
    final (s2, _, b2) = await get(url, range: 'bytes=${file.length - 10}-');
    expect(s2, 206);
    expect(b2, Uint8List.sublistView(file, file.length - 10));
  });

  test('pieces asked of Telegram keep to its rules', () async {
    await get(url, range: 'bytes=${piece * 2 + 77}-${piece * 2 + 99}');
    await get(url);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(asked, isNotEmpty);
    for (final (offset, limit) in asked) {
      expect(offset % piece, 0, reason: 'starts on a megabyte');
      expect(limit, piece, reason: 'one megabyte at most, never across one');
    }
    expect(asked.map((a) => a.$1).toSet().length, asked.length);
  });

  test('read-ahead: the pieces after the one read are on their way', () async {
    await get(url, range: 'bytes=0-10');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(asked.map((a) => a.$1 ~/ piece).toSet(), containsAll([0, 1, 2, 3]));
  });

  test('a range past the end: 416', () async {
    final (status, h, _) = await get(url, range: 'bytes=${file.length}-');
    expect(status, 416);
    expect(h['content-range'], 'bytes */${file.length}');
  });

  test('without the key, or after the player closed: 404', () async {
    final parts = Uri.parse(url).pathSegments;
    final wrong = url.replaceFirst(parts[0], 'not-the-key');
    expect((await get(wrong)).$1, 404);
    TelegramRelay.instance.forget('c1/7');
    expect((await get(url)).$1, 404);
  });

  test('Telegram unreachable before anything was sent: 502, not an empty video', () async {
    failing = true;
    final (status, _, body) = await get(url, range: 'bytes=0-100');
    expect(status, 502);
    expect(body, isEmpty);
  });

  test('serving the same video again keeps what was fetched', () async {
    await get(url, range: 'bytes=0-10');
    final before = asked.length;
    final again = await TelegramRelay.instance.serve(id: 'c1/7', size: file.length, mime: 'video/x-matroska', name: 'A Film (2024).mkv', fetch: fetch);
    expect(again, url);
    await get(again, range: 'bytes=0-10');
    expect(asked.where((a) => a.$1 == 0).length, 1, reason: 'piece 0 came once ($before asks before)');
  });
}
