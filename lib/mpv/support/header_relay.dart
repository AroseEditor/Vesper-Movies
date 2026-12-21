
import 'dart:async';
import 'dart:io';

import 'relay_log.dart';

class HeaderRelay {
  HeaderRelay._();
  static final instance = HeaderRelay._();

  HttpServer? _server;
  Future<HttpServer>? _starting;
  final _targets = <String, _Target>{};
  var _next = 0;
  _Target? _latest;

  final _client = HttpClient()
    ..autoUncompress = false
    ..idleTimeout = const Duration(seconds: 30)
    ..connectionTimeout = const Duration(seconds: 15);

  Future<HttpServer> _start() => _starting ??= () async {
    final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    s.listen(_handle);
    return _server = s;
  }();

  Future<String> wrap(String url, Map<String, String> headers) async {
    final s = await _start();
    final uri = Uri.parse(url);
    RelayLog.instance.start();
    final token = '${++_next}';
    final target = _latest = _targets[token] = _Target(uri, Map.of(headers));
    while (_targets.length > 32) {
      _targets.remove(_targets.keys.first);
    }
    return 'http://127.0.0.1:${s.port}/r/$token${target.path}';
  }

  ({Uri uri, _Target target, bool itself})? _addressOf(Uri asked) {
    final seg = asked.pathSegments;
    if (seg.isNotEmpty && seg[0] == 'r') {
      final target = seg.length >= 2 ? _targets[seg[1]] : null;
      if (target == null) return null;
      final under = asked.path.substring('/r/${seg[1]}'.length);
      final path = under.isEmpty ? '/' : under;
      if (path == target.path) return (uri: target.uri, target: target, itself: true);
      final at = target.base.resolve(_steps(from: target.path, to: path));
      return (uri: asked.hasQuery ? at.replace(query: asked.query) : at, target: target, itself: false);
    }
    final latest = _latest;
    if (latest == null) return null;
    final base = latest.base;
    return (
      uri: Uri(scheme: base.scheme, userInfo: base.userInfo, host: base.host, port: base.hasPort ? base.port : null, path: asked.path, query: asked.hasQuery ? asked.query : null),
      target: latest,
      itself: false,
    );
  }

  static String _steps({required String from, required String to}) {
    final folder = from.split('/')..removeLast();
    final there = to.split('/');
    var same = 0;
    while (same < folder.length && same < there.length - 1 && folder[same] == there[same]) {
      same++;
    }
    final up = folder.length - same;
    return '${up == 0 ? './' : '../' * up}${there.sublist(same).join('/')}';
  }

  static const _forward = {'range', 'if-range', 'accept', 'accept-language'};

  static const _back = {
    'content-type',
    'content-length',
    'content-range',
    'accept-ranges',
    'content-encoding',
    'last-modified',
    'etag',
    'cache-control',
    'content-disposition',
  };

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    final log = RelayLog.instance;
    log.files++;
    String host = '';
    try {
      final found = _addressOf(req.uri);
      host = found?.uri.host ?? '';
      if (found == null || (req.method != 'GET' && req.method != 'HEAD')) {
        res.statusCode = found == null ? HttpStatus.notFound : HttpStatus.methodNotAllowed;
        await res.close();
        return;
      }
      final target = found.target;
      final out = await _client.openUrl(req.method, found.uri);
      out.followRedirects = true;
      out.maxRedirects = 8;
      req.headers.forEach((name, values) {
        if (_forward.contains(name.toLowerCase())) out.headers.set(name, values.join(', '));
      });
      target.headers.forEach((name, value) => out.headers.set(name, value));
      final up = await out.close();
      if (found.itself && up.redirects.isNotEmpty) {
        var at = target.uri;
        for (final r in up.redirects) {
          at = at.resolveUri(r.location);
        }
        target.base = at;
      }
      if (up.statusCode >= 400) log.trouble('file', 'HTTP ${up.statusCode}', host: host);
      res.statusCode = up.statusCode;
      up.headers.forEach((name, values) {
        if (_back.contains(name.toLowerCase())) res.headers.set(name, values.join(', '));
      });
      res.contentLength = up.contentLength;
      if (req.method == 'HEAD') {
        await up.drain<void>();
        await res.close();
        return;
      }
      await res.addStream(up);
      await res.close();
    } catch (e) {
      if (e is! HttpException || !e.message.contains('Connection closed')) log.trouble('file', e.runtimeType.toString(), host: host);
      try {
        res.statusCode = HttpStatus.badGateway;
      } catch (_) {}
      try {
        await res.close();
      } catch (_) {}
    }
  }

  Future<void> debugReset() async {
    await _server?.close(force: true);
    _server = null;
    _starting = null;
    _targets.clear();
    _latest = null;
  }
}

class _Target {
  _Target(this.uri, this.headers) : base = uri;

  final Uri uri;
  final Map<String, String> headers;

  String get path => uri.path.isEmpty ? '/' : uri.path;

  Uri base;
}
