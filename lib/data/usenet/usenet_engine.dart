
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:vyse_usenet/vyse_usenet.dart';

import '../../core/platform/tizen_tv.dart';
import '../app_settings.dart';

enum UsenetFailureScope { engine, provider, source }

class UsenetEngineError implements Exception {
  UsenetEngineError(this.message, {this.status = 0, this.kind, this.scope = UsenetFailureScope.source, this.providers});
  final String message;
  final int status;

  final String? kind;
  final UsenetFailureScope scope;

  final List<Map<String, Object?>>? providers;

  bool get releaseIsBad => const {'missing-article', 'hole-limit', 'invalid-article', 'blank-content'}.contains(kind);

  @override
  String toString() => message;
}

class UsenetSession {
  UsenetSession({required this.id, required this.url, required this.filename, required this.size, required this.subtitles, required this.startup, required this.servers});
  final String id;
  final String url;
  final String filename;
  final int size;

  final List<({String id, String filename, String lang, String url})> subtitles;

  final Map<String, Object?> startup;

  final List<String> servers;

  bool get nzbFromCache => (startup['nzbCache'] as Map?)?['lookup'] == 'hit';
}

class UsenetEngine {
  UsenetEngine._();
  static final instance = UsenetEngine._();

  static const idleSeconds = 30;

  String? _token;
  int? _port;
  Process? _process;
  UsenetLibrary? _library;
  bool _linked = false;
  Future<void>? _starting;
  Timer? _idle;

  String? _owned;
  final _servers = <String, List<String>>{};
  final _retired = <String>{};
  final _ports = <int>[];
  final _stderr = <String>[];

  void Function(List<String> servers, List<Map<String, Object?>> report, {required bool refused, String? kind, required String content})? onProviderReport;

  final _content = <String, String>{};

  static String _contentOf(Map<String, Object?> request) => request['episode'] != null ? 'show' : 'movie';

  List<String> get lastErrors => List.unmodifiable(_stderr);

  static bool get supported =>
      !kIsWeb &&
      (TizenTv.isTv
          ? TizenTv.library('libvyse_usenet.so') != null
          : (Platform.isAndroid || Platform.isWindows || Platform.isLinux || Platform.isMacOS || Platform.isIOS));

  bool get running => _port != null;

  static int get memoryMiB => switch (AppSettings.usenetProfile.value) {
    'low-memory' => 96,
    'throughput' => 224,
    _ => 144,
  };

  Future<Uri> base() async {
    await (_starting ??= _start().whenComplete(() => _starting = null));
    final port = _port;
    if (port == null) throw UsenetEngineError('Usenet engine could not start', scope: UsenetFailureScope.engine);
    return Uri.parse('http://127.0.0.1:$port');
  }

  Future<void> _start() async {
    if (_port != null) return;
    final rnd = Random.secure();
    final token = List.generate(32, (_) => rnd.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    final support = debugSupportDir ?? await getApplicationSupportDirectory();
    final cache = Directory('${support.path}${Platform.pathSeparator}usenet${Platform.pathSeparator}nzb-cache');
    if (AppSettings.usenetCacheNzb.value) {
      await cache.create(recursive: true);
    } else if (await cache.exists()) {
      try {
        await cache.delete(recursive: true);
      } catch (_) {}
    }
    final bootstrap = jsonEncode({'token': token, 'certificates': const <String>[], 'memoryMiB': memoryMiB, 'nzbCacheDir': AppSettings.usenetCacheNzb.value ? cache.path : ''});
    _stderr.clear();
    if (TizenTv.isTv) {
      final path = TizenTv.library('libvyse_usenet.so');
      if (path == null) throw UsenetEngineError('Usenet engine is missing for this device', scope: UsenetFailureScope.engine);
      final lib = _library ??= UsenetLibrary(path);
      lib.stop();
      _port = lib.start(bootstrap);
    } else if (Platform.isIOS) {
      await UsenetLinked.stop().catchError((Object _) {});
      _port = await UsenetLinked.start(bootstrap);
      _linked = true;
    } else {
      final path = await _runnable();
      final Process p;
      try {
        p = await Process.start(path, const [], environment: const {'GODEBUG': 'madvdontneed=1'});
      } catch (_) {
        throw UsenetEngineError('Usenet engine could not start', scope: UsenetFailureScope.engine);
      }
      _process = p;
      p.stdin.writeln(bootstrap);
      await p.stdin.flush();
      final lines = p.stdout.transform(utf8.decoder).transform(const LineSplitter());
      p.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen((l) {
        _stderr.add(l);
        if (_stderr.length > 20) _stderr.removeAt(0);
      }, onError: (Object _) {});
      final first = Completer<String>();
      lines.listen((l) {
        if (!first.isCompleted) first.complete(l);
      }, onError: (Object _) {}, onDone: () {
        if (!first.isCompleted) first.completeError(StateError('stopped'));
      });
      unawaited(p.exitCode.then((_) {
        if (identical(_process, p)) {
          _process = null;
          _port = null;
          _owned = null;
          _retired.clear();
        }
      }));
      try {
        final ready = jsonDecode(await first.future.timeout(const Duration(seconds: 15))) as Map;
        if (ready['protocol'] != 1) throw StateError('protocol ${ready['protocol']}');
        _port = (ready['port'] as num).toInt();
      } catch (_) {
        p.kill();
        _process = null;
        throw UsenetEngineError('Usenet engine could not start', scope: UsenetFailureScope.engine);
      }
    }
    _token = token;
    _ports.add(_port!);
    if (_ports.length > 8) _ports.removeAt(0);
  }

  Future<String> _runnable() async {
    final path = debugProgram ?? await UsenetProgram.path();
    if (path == null) throw UsenetEngineError('Usenet engine is missing for this device', scope: UsenetFailureScope.engine);
    if (Platform.isWindows || Platform.isAndroid) return path;
    final stat = await File(path).stat();
    if (stat.mode & 0x49 == 0x49) return path;
    final support = debugSupportDir ?? await getApplicationSupportDirectory();
    final copy = File('${support.path}/usenet/${UsenetProgram.fileName}');
    final source = File(path);
    if (!await copy.exists() || (await copy.length()) != await source.length()) {
      await copy.parent.create(recursive: true);
      await source.copy(copy.path);
    }
    await Process.run('chmod', ['755', copy.path]);
    return copy.path;
  }

  Future<void> stop() async {
    _idle?.cancel();
    _owned = null;
    _retired.clear();
    final p = _process, lib = _library;
    _process = null;
    _port = null;
    _token = null;
    if (p != null) {
      try {
        await p.stdin.close();
      } catch (_) {}
      unawaited(p.exitCode.timeout(const Duration(seconds: 5), onTimeout: () {
        p.kill();
        return -1;
      }));
    }
    if (lib != null) lib.stop();
    if (_linked) {
      _linked = false;
      await UsenetLinked.stop().catchError((Object _) {});
    }
  }

  void _maybeIdle([Duration after = const Duration(seconds: idleSeconds)]) {
    _idle?.cancel();
    if (_owned != null || AppSettings.usenetPrewarm.value) return;
    _idle = Timer(after, () {
      if (_owned == null && !AppSettings.usenetPrewarm.value) unawaited(stop());
    });
  }

  Future<void> prewarm() async {
    if (!supported) return;
    try {
      await base();
    } catch (_) {
      return;
    }
    if (_owned == null) _maybeIdle(const Duration(minutes: 2));
  }

  Future<void> settingsChanged() async {
    if (running && _owned == null && _ahead == null) await stop();
  }

  Future<void> backgrounded() async {
    if (_owned == null && running) await stop();
  }

  Future<void> foregrounded() async {
    if (AppSettings.usenetPrewarm.value && supported && !running) {
      try {
        await base();
      } catch (_) {}
    }
  }


  static String streamUrl(Uri base, String id, String path) {
    final prefix = '/stream/$id/';
    final name = path.startsWith(prefix) ? path.substring(prefix.length) : path.split('/').last;
    final parts = name.split('/').map(_encodeSegment).join('/');
    return '${base.toString().replaceAll(RegExp(r'/$'), '')}/stream/$id/$parts';
  }

  static String _encodeSegment(String s) {
    final out = StringBuffer();
    for (final b in utf8.encode(s)) {
      final c = String.fromCharCode(b);
      if (RegExp(r"[A-Za-z0-9_\-!.~'()*]").hasMatch(c) && b < 128) {
        out.write(c);
      } else {
        out.write('%${b.toRadixString(16).toUpperCase().padLeft(2, '0')}');
      }
    }
    return out.toString();
  }

  static final _sessionUrl = RegExp(r'^http://127\.0\.0\.1:(\d{1,5})/(stream|subtitle)/([0-9a-f]{48})/');

  String? sessionOf(String url) {
    final m = _sessionUrl.firstMatch(url);
    if (m == null || !_ports.contains(int.parse(m.group(1)!))) return null;
    return m.group(3);
  }

  bool isEngineUrl(String url) => sessionOf(url) != null;


  final _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 5)
    ..findProxy = (_) => 'DIRECT';

  Future<(int, Map<String, String>, String)> _call(String method, String path, {Object? body, required Duration timeout, void Function(HttpClientRequest req)? sent}) async {
    final b = await base();
    try {
      final req = await _http.openUrl(method, b.resolve(path)).timeout(timeout);
      sent?.call(req);
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $_token');
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      final res = await req.close().timeout(timeout);
      final text = await res.transform(utf8.decoder).join().timeout(timeout, onTimeout: () => throw UsenetEngineError('Usenet engine response was interrupted'));
      final headers = <String, String>{};
      res.headers.forEach((k, v) => headers[k.toLowerCase()] = v.where((x) => x.trim().isNotEmpty).firstOrNull?.trim() ?? '');
      return (res.statusCode, headers, text);
    } on UsenetEngineError {
      rethrow;
    } on TimeoutException {
      rethrow;
    } catch (_) {
      throw UsenetEngineError('Usenet engine connection failed', scope: UsenetFailureScope.engine);
    }
  }

  static List<Map<String, Object?>>? _report(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final j = jsonDecode(raw);
      final list = j is Map ? j['providers'] : null;
      return [if (list is List) for (final p in list.whereType<Map>()) p.cast<String, Object?>()];
    } catch (_) {
      return null;
    }
  }

  Future<UsenetSession> open(Map<String, Object?> request, {Duration timeout = const Duration(seconds: 120), bool ahead = false}) async {
    if (!ahead) await abortAhead();
    _idle?.cancel();
    final previous = _owned;
    final servers = [for (final s in (request['servers'] as List? ?? const [])) '$s'];
    final mine = (token: Object(), req: <HttpClientRequest>[], done: Completer<void>());
    if (ahead) _ahead = mine;
    bool calledOff() => ahead && !identical(_ahead, mine);
    try {
      final body = {...request, 'keepSessionId': previous ?? ''};
      var (status, headers, text) = await _call('POST', '/sessions', body: body, timeout: timeout, sent: mine.req.add);
      for (var i = 0; status == 409 && !ahead && i < 8; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        (status, headers, text) = await _call('POST', '/sessions', body: body, timeout: timeout);
      }
      if (calledOff()) throw UsenetEngineError('Usenet stream could not be opened');
      if (status != 200) {
        final kind = headers['x-usenet-failure'];
        final providers = _report(headers['x-usenet-providers']);
        if (providers != null) onProviderReport?.call(servers, providers, refused: true, kind: kind, content: _contentOf(request));
        final body = text.trim();
        throw UsenetEngineError(
          body.isEmpty ? 'Usenet engine returned HTTP $status' : (body.length > 240 ? body.substring(0, 240) : body),
          status: status,
          kind: kind,
          scope: kind == 'configuration' ? UsenetFailureScope.engine : (kind == 'provider' ? UsenetFailureScope.provider : UsenetFailureScope.source),
          providers: providers,
        );
      }
      final j = jsonDecode(text);
      final id = j is Map ? '${j['id'] ?? ''}' : '';
      final path = j is Map ? '${j['path'] ?? ''}' : '';
      if (!RegExp(r'^[0-9a-f]{48}$').hasMatch(id) || !path.startsWith('/stream/$id/') || j['filename'] is! String || j['size'] is! num) {
        throw UsenetEngineError('Usenet stream could not be opened');
      }
      final b = await base();
      final session = UsenetSession(
        id: id,
        url: streamUrl(b, id, path),
        filename: j['filename'] as String,
        size: (j['size'] as num).toInt(),
        servers: servers,
        subtitles: [
          for (final s in (j['subtitles'] as List? ?? const []).whereType<Map>())
            if (s['path'] is String)
              (id: '${s['id'] ?? ''}', filename: '${s['filename'] ?? ''}', lang: '${s['lang'] ?? 'und'}', url: b.resolve(s['path'] as String).toString()),
        ],
        startup: (j['startup'] as Map?)?.cast<String, Object?>() ?? const {},
      );
      _retired.clear();
      _servers.removeWhere((k, _) => k != previous && k != id);
      _content.removeWhere((k, _) => k != previous && k != id);
      _servers[id] = servers;
      _content[id] = _contentOf(request);
      _owned = id;
      if (previous != null && previous != id) _retire(previous);
      return session;
    } catch (e) {
      if (calledOff()) throw UsenetEngineError('Usenet stream could not be opened');
      if (ahead) {
        if (_owned == null) _maybeIdle(const Duration(minutes: 2));
      } else if (previous == null || _owned != previous || !running) {
        unawaited(stop());
      } else {
        _maybeIdle();
      }
      if (e is UsenetEngineError) rethrow;
      if (e is TimeoutException) throw UsenetEngineError('Usenet source preparation timed out');
      throw UsenetEngineError('Usenet stream could not be opened');
    } finally {
      if (identical(_ahead, mine)) _ahead = null;
      if (!mine.done.isCompleted) mine.done.complete();
    }
  }

  ({Object token, List<HttpClientRequest> req, Completer<void> done})? _ahead;

  Future<void> abortAhead() async {
    final a = _ahead;
    if (a == null) return;
    _ahead = null;
    for (final r in a.req) {
      r.abort();
    }
    await a.done.future.timeout(const Duration(seconds: 3), onTimeout: () {});
  }

  Future<void> release(String id) async {
    if (_owned == id) _owned = null;
    if (!running) return;
    try {
      final (status, _, text) = await _call('DELETE', '/sessions/${Uri.encodeComponent(id)}', timeout: const Duration(seconds: 2));
      final report = status == 200 ? _report(text) : null;
      final servers = _servers.remove(id), content = _content.remove(id) ?? 'movie';
      if (report != null && servers != null) onProviderReport?.call(servers, report, refused: false, content: content);
    } catch (_) {
      await stop();
      return;
    }
    _maybeIdle();
  }

  void _retire(String id) {
    _retired.add(id);
    unawaited(() async {
      for (final wait in const [0, 1, 2]) {
        if (wait > 0) await Future<void>.delayed(Duration(seconds: wait));
        if (!_retired.contains(id) || !running) return;
        try {
          final (status, _, text) = await _call('DELETE', '/sessions/${Uri.encodeComponent(id)}', timeout: const Duration(seconds: 2));
          if (status != 200 && status != 204) continue;
          _retired.remove(id);
          final report = status == 200 ? _report(text) : null;
          final servers = _servers.remove(id), content = _content.remove(id) ?? 'movie';
          if (report != null && servers != null) onProviderReport?.call(servers, report, refused: false, content: content);
          return;
        } catch (_) {}
      }
    }());
  }

  Future<Map<String, Object?>?> diagnostics(String id, {Duration timeout = const Duration(milliseconds: 800)}) async {
    if (!running) return null;
    try {
      final (status, _, text) = await _call('GET', '/sessions/${Uri.encodeComponent(id)}/diagnostics', timeout: timeout);
      if (status != 200) return null;
      return (jsonDecode(text) as Map).cast<String, Object?>();
    } catch (_) {
      return null;
    }
  }

  List<String> serversOf(String id) => _servers[id] ?? const [];

  String? get owned => _owned;

  @visibleForTesting
  static String? debugProgram;
  @visibleForTesting
  static Directory? debugSupportDir;
}
