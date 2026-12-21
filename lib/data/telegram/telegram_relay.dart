
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random, max, min;
import 'dart:typed_data';

import 'telegram_models.dart' show tgRange;

typedef TgFetch = Future<Uint8List> Function(int offset, int limit);

class TelegramRelay {
  TelegramRelay._();
  static final instance = TelegramRelay._();

  static const piece = 1024 * 1024;

  static int ahead = 6;
  static int parallel = 4;

  static int kept = 24;

  HttpServer? _server;
  Future<HttpServer>? _starting;
  final _files = <String, _RelayFile>{};

  static final String _key = () {
    final r = Random.secure();
    return base64Url.encode(List<int>.generate(24, (_) => r.nextInt(256))).replaceAll('=', '');
  }();

  Future<HttpServer> _start() => _starting ??= () async {
        final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        s.autoCompress = false;
        s.idleTimeout = const Duration(seconds: 60);
        s.listen(_handle, onError: (Object _) {});
        return _server = s;
      }();

  Future<String> serve({required String id, required int size, required String mime, required String name, required TgFetch fetch}) async {
    final s = await _start();
    final token = base64Url.encode(utf8.encode(id)).replaceAll('=', '');
    final had = _files[token];
    if (had == null || had.size != size) {
      had?.drop();
      _files[token] = _RelayFile(size: size, mime: mime.isEmpty ? 'application/octet-stream' : mime, fetch: fetch);
    } else {
      had.fetch = fetch;
    }
    final safe = name.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_');
    return 'http://127.0.0.1:${s.port}/$_key/tg/$token/${safe.isEmpty ? 'video.mp4' : safe}';
  }

  void forget(String id) {
    final token = base64Url.encode(utf8.encode(id)).replaceAll('=', '');
    _files.remove(token)?.drop();
  }

  void forgetAll() {
    for (final f in _files.values) {
      f.drop();
    }
    _files.clear();
  }

  bool get busy => _files.isNotEmpty;

  bool serving(String id) => _files.containsKey(base64Url.encode(utf8.encode(id)).replaceAll('=', ''));

  Future<void> close() async {
    forgetAll();
    final s = _server;
    _server = null;
    _starting = null;
    await s?.close(force: true);
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      final path = req.uri.pathSegments;
      final file = path.length >= 3 && path[0] == _key && path[1] == 'tg' ? _files[path[2]] : null;
      if (file == null) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }
      if (req.method != 'GET' && req.method != 'HEAD') {
        res.statusCode = HttpStatus.methodNotAllowed;
        res.headers.set(HttpHeaders.allowHeader, 'GET, HEAD');
        await res.close();
        return;
      }
      final range = tgRange(req.headers.value(HttpHeaders.rangeHeader), file.size);
      if (range == null) {
        res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        res.headers.set(HttpHeaders.contentRangeHeader, 'bytes */${file.size}');
        await res.close();
        return;
      }
      res.statusCode = range.whole ? HttpStatus.ok : HttpStatus.partialContent;
      res.headers
        ..set(HttpHeaders.contentTypeHeader, file.mime)
        ..set(HttpHeaders.acceptRangesHeader, 'bytes')
        ..contentLength = range.end - range.start;
      if (!range.whole) res.headers.set(HttpHeaders.contentRangeHeader, 'bytes ${range.start}-${range.end - 1}/${file.size}');
      if (req.method == 'HEAD' || range.end <= range.start) {
        await res.close();
        return;
      }
      var gone = false;
      unawaited(res.done.then((_) {}, onError: (Object _) => gone = true));
      var pos = range.start;
      var sent = 0;
      while (pos < range.end && !gone && !file.dropped) {
        final Uint8List data;
        try {
          data = await file.read(pos ~/ piece);
        } catch (_) {
          if (sent == 0) {
            try {
              res.headers.clear();
              res.statusCode = HttpStatus.badGateway;
              res.contentLength = 0;
              await res.close();
            } catch (_) {
              await _cut(res);
            }
          } else {
            await _cut(res);
          }
          return;
        }
        final from = pos - (pos ~/ piece) * piece;
        if (data.length <= from) break;
        final to = min(data.length, from + (range.end - pos));
        res.add(Uint8List.sublistView(data, from, to));
        sent += to - from;
        pos += to - from;
        try {
          await res.flush();
        } catch (_) {
          return;
        }
      }
      if (pos < range.end) {
        await _cut(res);
        return;
      }
      await res.close();
    } catch (_) {
      await _cut(res);
    }
  }

  static Future<void> _cut(HttpResponse res) async {
    try {
      (await res.detachSocket(writeHeaders: false)).destroy();
    } catch (_) {
      try {
        await res.close();
      } catch (_) {}
    }
  }
}

class _RelayFile {
  _RelayFile({required this.size, required this.mime, required this.fetch});
  final int size;
  final String mime;
  TgFetch fetch;
  bool dropped = false;

  final _kept = <int, Uint8List>{};
  final _coming = <int, Future<Uint8List>>{};
  int _ahead = 0;
  int _readAt = 0;

  int get _count => (size + TelegramRelay.piece - 1) ~/ TelegramRelay.piece;

  Future<Uint8List> read(int i) async {
    _readAt = i;
    final data = await _get(i);
    _prefetch(_readAt + 1);
    return data;
  }

  Future<Uint8List> _get(int i) {
    final have = _kept.remove(i);
    if (have != null) {
      _kept[i] = have;
      return Future.value(have);
    }
    return _coming[i] ??= () async {
      try {
        final data = await fetch(i * TelegramRelay.piece, TelegramRelay.piece);
        if (!dropped) {
          _kept[i] = data;
          while (_kept.length > TelegramRelay.kept) {
            _kept.remove(_kept.keys.first);
          }
        }
        return data;
      } finally {
        _coming.remove(i);
      }
    }();
  }

  void _prefetch(int from) {
    final last = min(_count - 1, from + TelegramRelay.ahead - 1);
    for (var i = from; i <= last && _ahead < max(1, TelegramRelay.parallel); i++) {
      if (_kept.containsKey(i) || _coming.containsKey(i)) continue;
      _ahead++;
      _get(i).then(
        (_) {
          _ahead--;
          if (!dropped) _prefetch(_readAt + 1);
        },
        onError: (Object _) {
          _ahead--;
        },
      );
    }
  }

  void drop() {
    dropped = true;
    _kept.clear();
  }
}
