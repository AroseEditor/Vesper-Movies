
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../models/manga/manga_chapter.dart';
import '../manga/plugin_comics.dart' show pagesOf, pictureHeaders;
import '../manga/sites/fixed_picture.dart' show SitePictures, untangledPng;
import '../manga/sites/manga_site.dart' show siteUA;
import '../app_settings.dart';
import '../net.dart';
import '../playback/stream_proxy.dart';
import '../subtitles/subtitles.dart' show exactLanguage;
import '../sources/torrents.dart';

enum DownloadKind { file, hls, torrent, manga, music }

enum DownloadState { queued, running, paused, done, failed }

class DownloadRequest {
  const DownloadRequest({
    required this.title,
    required this.kind,
    required this.url,
    this.detail = '',
    this.poster,
    this.headers = const {},
    this.exactHeaders = false,
    this.torrentHash,
    this.torrentFile,
    this.trackers = const [],
    this.torrentTitle,
    this.audioLanguage,
    this.subtitleLanguage,
    this.extension,
    this.meta = const {},
  });

  final String title;

  final String detail;
  final String? poster;
  final DownloadKind kind;

  final String url;
  final Map<String, String> headers;

  final bool exactHeaders;

  final String? torrentHash;

  final int? torrentFile;
  final List<String> trackers;
  final String? torrentTitle;

  final String? audioLanguage;
  final String? subtitleLanguage;

  final String? extension;

  final Map<String, Object?> meta;
}

class DownloadItem {
  DownloadItem._({
    required this.id,
    required this.title,
    required this.detail,
    required this.poster,
    required this.kind,
    required this.url,
    required this.headers,
    required this.exactHeaders,
    required this.torrentHash,
    required this.torrentFile,
    required this.trackers,
    required this.torrentTitle,
    required this.audioLanguage,
    required this.subtitleLanguage,
    required this.path,
    required this.added,
    this.meta = const {},
    this.state = DownloadState.queued,
    this.received = 0,
    this.total = 0,
    this.parts = 0,
    this.partsDone = 0,
    this.error,
    this.positionMs = 0,
    this.durationMs = 0,
  });

  final String id;
  final String title;
  final String detail;
  final String? poster;
  final DownloadKind kind;
  final String url;
  final Map<String, String> headers;
  final bool exactHeaders;
  final String? torrentHash;
  final int? torrentFile;
  final List<String> trackers;
  final String? torrentTitle;
  final String? audioLanguage;
  final String? subtitleLanguage;

  final String path;
  final DateTime added;

  final Map<String, Object?> meta;

  List<Map<String, String>> subtitles = [];

  Map<String, Object?>? get subtitleLookup => meta['lookup'] is Map ? Map<String, Object?>.from(meta['lookup'] as Map) : null;

  DownloadState state;

  int received;
  int total;

  int parts;
  int partsDone;
  String? error;

  int positionMs;
  int durationMs;

  double speed = 0;

  bool get isFolder => kind == DownloadKind.hls || kind == DownloadKind.manga;

  bool get _counted => kind == DownloadKind.hls || kind == DownloadKind.manga;

  double? get progress {
    if (state == DownloadState.done) return 1;
    if (_counted) return parts > 0 ? partsDone / parts : null;
    return total > 0 ? (received / total).clamp(0, 1) : null;
  }

  int get expected {
    if (!_counted) return total;
    return partsDone > 0 && parts > 0 ? (received / partsDone * parts).round() : 0;
  }

  int? get secondsLeft {
    final left = expected - received;
    if (state != DownloadState.running || speed < 1024 || left <= 0) return null;
    return (left / speed).round();
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'detail': detail,
    'poster': ?poster,
    'kind': kind.name,
    'url': url,
    'headers': headers,
    'exact': exactHeaders,
    'hash': ?torrentHash,
    'file': ?torrentFile,
    'trackers': trackers,
    'torrentTitle': ?torrentTitle,
    'audio': ?audioLanguage,
    'subs': ?subtitleLanguage,
    'path': path,
    'added': added.toIso8601String(),
    'state': state.name,
    'received': received,
    'total': total,
    'parts': parts,
    'partsDone': partsDone,
    'error': ?error,
    'pos': positionMs,
    'dur': durationMs,
    if (meta.isNotEmpty) 'meta': meta,
    if (subtitles.isNotEmpty) 'subFiles': subtitles,
  };

  static DownloadItem? fromJson(Map<String, dynamic> j) {
    try {
      final kind = DownloadKind.values.byName(j['kind'] as String);
      var state = DownloadState.values.byName(j['state'] as String);
      if (state == DownloadState.running || state == DownloadState.queued) state = DownloadState.paused;
      return DownloadItem._(
        id: j['id'] as String,
        title: j['title'] as String,
        detail: (j['detail'] ?? '') as String,
        poster: j['poster'] as String?,
        kind: kind,
        url: j['url'] as String,
        headers: {for (final e in ((j['headers'] ?? const {}) as Map).entries) '${e.key}': '${e.value}'},
        exactHeaders: j['exact'] == true,
        torrentHash: j['hash'] as String?,
        torrentFile: (j['file'] as num?)?.toInt(),
        trackers: [for (final t in (j['trackers'] ?? const []) as List) '$t'],
        torrentTitle: j['torrentTitle'] as String?,
        audioLanguage: j['audio'] as String?,
        subtitleLanguage: j['subs'] as String?,
        path: j['path'] as String,
        added: DateTime.tryParse('${j['added']}') ?? DateTime.now(),
        state: state,
        received: (j['received'] as num?)?.toInt() ?? 0,
        total: (j['total'] as num?)?.toInt() ?? 0,
        parts: (j['parts'] as num?)?.toInt() ?? 0,
        partsDone: (j['partsDone'] as num?)?.toInt() ?? 0,
        error: j['error'] as String?,
        positionMs: (j['pos'] as num?)?.toInt() ?? 0,
        durationMs: (j['dur'] as num?)?.toInt() ?? 0,
        meta: j['meta'] is Map ? Map<String, Object?>.from(j['meta'] as Map) : const {},
      )..subtitles = [
          for (final f in (j['subFiles'] as List? ?? const []))
            if (f is Map) {for (final e in f.entries) '${e.key}': '${e.value}'},
        ];
    } catch (_) {
      return null;
    }
  }
}

class DownloadRefused implements Exception {
  const DownloadRefused(this.message);
  final String message;
  @override
  String toString() => message;
}

class _Job {
  bool stopped = false;
  HttpClient? client;
  void stop() {
    stopped = true;
    try {
      client?.close(force: true);
    } catch (_) {}
  }
}

class Downloads extends ChangeNotifier {
  Downloads._();
  static final instance = Downloads._();

  static Future<({String url, Map<String, String> headers})?> Function(DownloadItem item)? resolveMusic;

  static const _atOnce = 2;

  final List<DownloadItem> _items = [];
  final _jobs = <String, _Job>{};
  Directory? _root;
  File? _index;
  bool _loaded = false;
  Timer? _tick;
  DateTime _saved = DateTime.fromMillisecondsSinceEpoch(0);

  List<DownloadItem> get items => List.unmodifiable(_items);

  int get running => _items.where((d) => d.state == DownloadState.running || d.state == DownloadState.queued).length;

  String? _rootFor;
  bool _pinned = false;

  Future<Directory> root() async {
    final want = AppSettings.downloadFolder.value;
    if (_root != null && (_pinned || _rootFor == want)) return _root!;
    final d = _root = await _findRoot(want);
    _rootFor = want.isEmpty || d.path == want ? want : null;
    return d;
  }

  static Future<bool> reachable(String folder) async => folder.isEmpty || await _writable(Directory(folder)) != null;

  static Future<Directory?> _writable(Directory d) async {
    try {
      await d.create(recursive: true);
      final probe = File('${d.path}${Platform.pathSeparator}.vyse-write-test');
      await probe.writeAsString('ok');
      await probe.delete();
      return d;
    } catch (_) {
      return null;
    }
  }

  static Future<Directory> _findRoot(String chosen) async {
    if (chosen.isNotEmpty) {
      final d = await _writable(Directory(chosen));
      if (d != null) return d;
    }
    Future<Directory?> make(Future<Directory?> Function() base, {String? sub}) async {
      try {
        final b = await base();
        if (b == null) return null;
        final d = Directory(sub == null ? b.path : '${b.path}${Platform.pathSeparator}$sub');
        await d.create(recursive: true);
        final probe = File('${d.path}${Platform.pathSeparator}.vyse-write-test');
        await probe.writeAsString('ok');
        await probe.delete();
        return d;
      } catch (_) {
        return null;
      }
    }

    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      final d = await make(getDownloadsDirectory, sub: 'Vesper Movies');
      if (d != null) return d;
    }
    if (Platform.isAndroid) {
      final d = await make(getExternalStorageDirectory, sub: 'Downloads');
      if (d != null) return d;
    }
    return await make(getApplicationDocumentsDirectory, sub: 'Downloads') ?? await make(getApplicationSupportDirectory, sub: 'Downloads') ?? Directory.systemTemp;
  }

  @visibleForTesting
  void useFolder(Directory dir) {
    _root = dir;
    _pinned = true;
    _index = File('${dir.path}${Platform.pathSeparator}downloads.json');
    _loaded = true;
  }

  Future<void> initialize() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final dir = await getApplicationSupportDirectory();
      _index = File('${dir.path}${Platform.pathSeparator}downloads.json');
      if (await _index!.exists()) {
        final list = json.decode(await _index!.readAsString()) as List;
        for (final j in list) {
          final d = DownloadItem.fromJson((j as Map).cast<String, dynamic>());
          if (d != null) _items.add(d);
        }
      }
    } catch (_) {}
    for (final d in _items.where((d) => d.state == DownloadState.done).toList()) {
      final there = d.isFolder ? await File('${d.path}${Platform.pathSeparator}index.m3u8').exists() : await File(d.path).exists();
      if (!there) _items.remove(d);
    }
    notifyListeners();
  }

  Future<void> _save({bool force = false}) async {
    final now = DateTime.now();
    if (!force && now.difference(_saved) < const Duration(seconds: 5)) return;
    _saved = now;
    final f = _index;
    if (f == null) return;
    try {
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(json.encode([for (final d in _items) d.toJson()]));
      await tmp.rename(f.path);
    } catch (_) {}
  }

  void _changed({bool save = false}) {
    notifyListeners();
    if (save) unawaited(_save(force: true));
  }


  Future<DownloadItem> add(DownloadRequest r) async {
    await initialize();
    final uri = Uri.tryParse(r.url.split('#').first);
    if (r.kind == DownloadKind.manga) return _addChapter(r);
    if (r.kind == DownloadKind.music) return _addMusic(r);
    if (r.kind != DownloadKind.torrent && (uri == null || (uri.scheme != 'http' && uri.scheme != 'https'))) {
      throw const DownloadRefused("This source can't be downloaded. Pick another one from Sources and try again.");
    }
    if (r.kind == DownloadKind.file && RegExp(r'\.mpd($|\?)', caseSensitive: false).hasMatch(r.url)) {
      throw const DownloadRefused("This source can't be downloaded. Pick another one from Sources and try again.");
    }
    if (r.kind == DownloadKind.torrent && (r.torrentHash == null || r.torrentFile == null)) {
      throw const DownloadRefused("This torrent can't be downloaded from here.");
    }
    final same = _items.where((d) => d.title == r.title && d.detail == r.detail && d.state != DownloadState.failed).firstOrNull;
    if (same != null) {
      throw DownloadRefused(same.state == DownloadState.done ? "It's already in Downloads." : "It's already downloading.");
    }
    final dir = await root();
    final name = _safeName([r.title, if (r.detail.isNotEmpty) r.detail.split(' · ').first].join(' '));
    final String path;
    if (r.kind == DownloadKind.hls) {
      path = await _free(dir, name, null);
    } else {
      final ext = (r.extension ?? RegExp(r'\.([A-Za-z0-9]{2,4})$').firstMatch(uri?.path ?? '')?[1] ?? 'mp4').toLowerCase();
      path = await _free(dir, name, const {'mp4', 'mkv', 'webm', 'avi', 'mov', 'm4v', 'ts', 'wmv', 'flv', 'mp3', 'm4a', 'flac'}.contains(ext) ? ext : 'mp4');
    }
    final d = DownloadItem._(
      id: '${DateTime.now().microsecondsSinceEpoch}',
      title: r.title,
      detail: r.detail,
      poster: r.poster,
      kind: r.kind,
      url: r.url,
      headers: r.headers,
      exactHeaders: r.exactHeaders,
      torrentHash: r.torrentHash?.toLowerCase(),
      torrentFile: r.torrentFile,
      trackers: r.trackers,
      torrentTitle: r.torrentTitle,
      audioLanguage: r.audioLanguage,
      subtitleLanguage: r.subtitleLanguage,
      path: path,
      added: DateTime.now(),
      meta: r.meta,
    );
    _items.insert(0, d);
    _changed(save: true);
    _pump();
    return d;
  }

  Future<DownloadItem> _addChapter(DownloadRequest r) async {
    final same = _items.where((d) => d.kind == DownloadKind.manga && d.url == r.url).firstOrNull;
    if (same != null) {
      if (same.state == DownloadState.failed || same.state == DownloadState.paused) resume(same);
      return same;
    }
    final series = r.meta['series'] is Map ? r.meta['series'] as Map : const {};
    final dir = Directory('${(await root()).path}${Platform.pathSeparator}Manga${Platform.pathSeparator}${_safeName('${series['title'] ?? r.title}')}');
    final d = DownloadItem._(
      id: '${DateTime.now().microsecondsSinceEpoch}${_items.length}',
      title: r.title,
      detail: r.detail,
      poster: r.poster,
      kind: DownloadKind.manga,
      url: r.url,
      headers: const {},
      exactHeaders: false,
      torrentHash: null,
      torrentFile: null,
      trackers: const [],
      torrentTitle: null,
      audioLanguage: null,
      subtitleLanguage: null,
      path: await _free(dir, _safeName(r.detail.isEmpty ? r.title : r.detail.split(' · ').first), null),
      added: DateTime.now(),
      meta: r.meta,
    );
    _items.insert(0, d);
    _changed(save: true);
    _pump();
    return d;
  }

  Future<DownloadItem> _addMusic(DownloadRequest r) async {
    final same = _items.where((d) => d.kind == DownloadKind.music && d.url == r.url).firstOrNull;
    if (same != null) {
      if (same.state == DownloadState.failed || same.state == DownloadState.paused) resume(same);
      return same;
    }
    final dir = Directory('${(await root()).path}${Platform.pathSeparator}Music');
    final name = _safeName([r.title, if (r.detail.isNotEmpty) r.detail].join(' - '));
    final ext = const {'m4a', 'webm', 'mp3', 'opus', 'aac', 'flac', 'mp4'}.contains((r.extension ?? '').toLowerCase())
        ? r.extension!.toLowerCase()
        : 'm4a';
    final d = DownloadItem._(
      id: '${DateTime.now().microsecondsSinceEpoch}${_items.length}',
      title: r.title,
      detail: r.detail,
      poster: r.poster,
      kind: DownloadKind.music,
      url: r.url,
      headers: r.headers,
      exactHeaders: false,
      torrentHash: null,
      torrentFile: null,
      trackers: const [],
      torrentTitle: null,
      audioLanguage: null,
      subtitleLanguage: null,
      path: await _free(dir, name, ext),
      added: DateTime.now(),
      meta: r.meta,
    );
    _items.insert(0, d);
    _changed(save: true);
    _pump();
    return d;
  }

  Future<int> addAll(List<DownloadRequest> requests) async {
    await initialize();
    var added = 0;
    for (final r in requests) {
      if (r.kind == DownloadKind.music) {
        if (_items.any((d) => d.kind == DownloadKind.music && d.url == r.url && d.state != DownloadState.failed)) continue;
        await _addMusic(r);
        added++;
        continue;
      }
      if (_items.any((d) => d.kind == DownloadKind.manga && d.url == r.url && d.state != DownloadState.failed)) continue;
      await _addChapter(r);
      added++;
    }
    return added;
  }

  DownloadItem? savedMusic(String trackId) =>
      _items.where((d) => d.kind == DownloadKind.music && d.url == trackId && d.state == DownloadState.done).firstOrNull;

  DownloadItem? savedChapter(String chapterId) =>
      _items.where((d) => d.kind == DownloadKind.manga && d.url == chapterId && d.state == DownloadState.done).firstOrNull;

  Future<List<String>?> chapterPages(String chapterId) async {
    await initialize();
    final d = savedChapter(chapterId);
    if (d == null) return null;
    try {
      final list = json.decode(await File('${d.path}${Platform.pathSeparator}pages.json').readAsString()) as List;
      final pages = [for (final n in list) '${d.path}${Platform.pathSeparator}$n'];
      return pages.isEmpty ? null : pages;
    } catch (_) {
      return null;
    }
  }

  static String _safeName(String s) {
    var n = s.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    n = n.replaceAll(RegExp(r'[. ]+$'), '');
    if (n.length > 90) n = n.substring(0, 90).trim();
    return n.isEmpty ? 'Download' : n;
  }

  Future<String> _free(Directory dir, String name, String? ext) async {
    for (var i = 1; ; i++) {
      final base = i == 1 ? name : '$name ($i)';
      final p = '${dir.path}${Platform.pathSeparator}$base${ext == null ? '' : '.$ext'}';
      final taken = _items.any((d) => d.path == p) || await FileSystemEntity.type(p) != FileSystemEntityType.notFound || (ext != null && await File('$p.part').exists());
      if (!taken) return p;
    }
  }

  void pause(DownloadItem d) {
    if (d.state != DownloadState.running && d.state != DownloadState.queued) return;
    _jobs.remove(d.id)?.stop();
    d
      ..state = DownloadState.paused
      ..speed = 0;
    _release(d);
    _changed(save: true);
    _pump();
  }

  void resume(DownloadItem d) {
    if (d.state != DownloadState.paused && d.state != DownloadState.failed) return;
    d
      ..state = DownloadState.queued
      ..error = null;
    _changed(save: true);
    _pump();
  }

  Future<void> saveSubtitle(DownloadItem d, String content, {required String lang, required String language}) async {
    if (d.kind == DownloadKind.manga || content.trim().isEmpty) return;
    final ext = content.trimLeft().startsWith('WEBVTT') ? 'vtt' : (content.contains('[Script Info]') ? 'ass' : 'srt');
    final code = lang.split('-').first.toLowerCase().replaceAll(RegExp('[^a-z]'), '');
    final tag = code.isEmpty ? 'sub' : code;
    final sep = Platform.pathSeparator;
    final String path;
    if (d.isFolder) {
      await Directory(d.path).create(recursive: true);
      path = '${d.path}${sep}subtitle.$tag.$ext';
    } else {
      final dot = d.path.lastIndexOf('.');
      final base = dot > d.path.lastIndexOf(sep) ? d.path.substring(0, dot) : d.path;
      path = '$base.$tag.$ext';
    }
    try {
      await File(path).writeAsString(content);
    } catch (_) {
      return;
    }
    d.subtitles = [
      for (final s in d.subtitles)
        if (s['lang'] != tag && s['path'] != path) s,
      {'path': path, 'lang': tag, 'language': language},
    ];
    _changed(save: true);
  }

  Future<void> remove(DownloadItem d) async {
    _jobs.remove(d.id)?.stop();
    _items.remove(d);
    _release(d);
    _changed(save: true);
    _pump();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    try {
      if (d.isFolder) {
        final dir = Directory(d.path);
        if (await dir.exists()) await dir.delete(recursive: true);
      } else {
        for (final p in [d.path, '${d.path}.part', for (final s in d.subtitles) ?s['path']]) {
          final f = File(p);
          if (await f.exists()) await f.delete();
        }
      }
    } catch (_) {}
  }

  void remember(DownloadItem d, Duration position, Duration duration) {
    d
      ..positionMs = position.inMilliseconds
      ..durationMs = duration.inMilliseconds;
    unawaited(_save());
  }

  void _release(DownloadItem d) {
    final h = d.torrentHash;
    if (h != null && !_items.any((o) => !identical(o, d) && o.torrentHash == h && o.state == DownloadState.running)) {
      unawaited(Torrents.downloadDone(h));
    }
  }

  void _pump() {
    var room = _atOnce - _jobs.length;
    for (final d in _items.reversed.where((d) => d.state == DownloadState.queued).toList()) {
      if (room <= 0) break;
      room--;
      unawaited(_start(d));
    }
    if (_jobs.isEmpty) {
      _tick?.cancel();
      _tick = null;
    } else {
      _tick ??= Timer.periodic(const Duration(milliseconds: 600), (_) => _measure());
    }
  }

  final _last = <String, int>{};

  void _measure() {
    for (final d in _items.where((d) => d.state == DownloadState.running)) {
      final before = _last[d.id] ?? d.received;
      final now = (d.received - before) / .6;
      d.speed = d.speed == 0 ? now : d.speed * .7 + now * .3;
      _last[d.id] = d.received;
    }
    notifyListeners();
    unawaited(_save());
  }

  Future<void> _start(DownloadItem d) async {
    final job = _Job();
    _jobs[d.id] = job;
    d
      ..state = DownloadState.running
      ..error = null
      ..speed = 0;
    _last[d.id] = d.received;
    _changed(save: true);
    try {
      for (var attempt = 1; ; attempt++) {
        try {
          if (d.kind == DownloadKind.hls) {
            await _hls(d, job);
          } else if (d.kind == DownloadKind.manga) {
            await _chapter(d, job);
          } else if (d.kind == DownloadKind.music) {
            await _music(d, job);
          } else {
            await _file(d, job);
          }
          break;
        } on DownloadRefused {
          rethrow;
        } catch (e) {
          if (job.stopped || attempt >= 5) rethrow;
          await Future<void>.delayed(Duration(seconds: 2 * attempt));
          if (job.stopped) rethrow;
        }
      }
      if (job.stopped) return;
      d
        ..state = DownloadState.done
        ..speed = 0;
    } catch (e) {
      if (job.stopped) return;
      d
        ..state = DownloadState.failed
        ..speed = 0
        ..error = _reason(e);
    } finally {
      if (identical(_jobs[d.id], job)) _jobs.remove(d.id);
      _last.remove(d.id);
      if (!job.stopped) {
        _release(d);
        _changed(save: true);
        _pump();
      }
    }
  }

  static String _reason(Object e) => switch (e) {
    DownloadRefused(:final message) => message,
    FileSystemException(:final osError) when osError?.errorCode == 28 || osError?.errorCode == 112 => "There's no room left on this device.",
    FileSystemException() => "Couldn't write the file to this device.",
    TimeoutException() => 'It stopped answering. Try again.',
    SocketException() || HandshakeException() || HttpException() => "Couldn't reach it. The link may have run out: download it again from the player.",
    StateError(:final message) => message,
    _ => "It couldn't be downloaded. Try again, or pick another source.",
  };


  Future<void> _music(DownloadItem d, _Job job) async {
    final resolver = resolveMusic;
    if (resolver == null) throw const DownloadRefused('Music downloads are not initialized yet.');
    final resolved = await resolver(d);
    if (job.stopped) return;
    if (resolved == null || resolved.url.isEmpty) {
      throw const DownloadRefused("Couldn't find a downloadable audio stream for this song.");
    }
    await _file(d, job, overrideUrl: resolved.url, overrideHeaders: resolved.headers);
  }

  Future<void> _file(DownloadItem d, _Job job, {String? overrideUrl, Map<String, String>? overrideHeaders}) async {
    final torrent = d.kind == DownloadKind.torrent;
    final url = overrideUrl ??
        (torrent ? await Torrents.holdForDownload(d.torrentHash!, d.torrentFile!, trackers: d.trackers, title: d.torrentTitle) : d.url);
    final reqHeaders = overrideHeaders ?? d.headers;
    if (job.stopped) return;
    final part = File('${d.path}.part');
    await part.parent.create(recursive: true);
    var have = await part.exists() ? await part.length() : 0;
    final client = torrent ? HttpClient() : resilientHttpClient();
    client.connectionTimeout = const Duration(seconds: 20);
    job.client = client;
    try {
      final rq = await client.getUrl(Uri.parse(url));
      reqHeaders.forEach(rq.headers.set);
      if (!torrent && !reqHeaders.keys.any((k) => k.toLowerCase() == 'user-agent')) {
        rq.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36');
      }
      rq.headers.removeAll(HttpHeaders.acceptEncodingHeader);
      if (have > 0) rq.headers.set(HttpHeaders.rangeHeader, 'bytes=$have-');
      var res = await rq.close().timeout(Duration(seconds: torrent ? 120 : 30));
      if (res.statusCode == HttpStatus.requestedRangeNotSatisfiable && have > 0) {
        await res.drain<void>();
        await part.delete();
        have = 0;
        final again = await client.getUrl(Uri.parse(url));
        reqHeaders.forEach(again.headers.set);
        again.headers.removeAll(HttpHeaders.acceptEncodingHeader);
        res = await again.close().timeout(Duration(seconds: torrent ? 120 : 30));
      }
      if (res.statusCode == HttpStatus.ok) {
        have = 0;
      } else if (res.statusCode != HttpStatus.partialContent) {
        await res.drain<void>().catchError((Object _) {});
        throw HttpException('HTTP ${res.statusCode}');
      }
      final type = (res.headers.contentType?.mimeType ?? '').toLowerCase();
      if (type.contains('mpegurl') || type == 'text/html') {
        await res.drain<void>().catchError((Object _) {});
        throw const DownloadRefused("This link isn't a video file. Pick another source and try again.");
      }
      final whole = RegExp(r'/(\d+)$').firstMatch(res.headers.value(HttpHeaders.contentRangeHeader) ?? '')?[1];
      d
        ..received = have
        ..total = whole != null ? int.parse(whole) : (res.contentLength >= 0 ? have + res.contentLength : 0);
      final sink = part.openWrite(mode: have > 0 ? FileMode.append : FileMode.write);
      var unflushed = 0;
      try {
        await for (final chunk in res.timeout(Duration(minutes: torrent ? 10 : 2))) {
          if (job.stopped) break;
          sink.add(chunk);
          d.received += chunk.length;
          unflushed += chunk.length;
          if (unflushed >= 4 << 20) {
            await sink.flush();
            unflushed = 0;
          }
        }
      } finally {
        await sink.flush().catchError((Object _) {});
        await sink.close().catchError((Object _) {});
      }
      if (job.stopped) return;
      if (d.total > 0 && d.received < d.total) throw const HttpException('ended early');
      await part.rename(d.path);
      if (d.total == 0) d.total = d.received;
    } finally {
      client.close(force: true);
      job.client = null;
    }
  }


  Future<void> _chapter(DownloadItem d, _Job job) async {
    final sep = Platform.pathSeparator;
    final dir = Directory(d.path);
    await dir.create(recursive: true);
    final pages = await pagesOf(MangaChapter(id: d.url, rawName: d.detail, url: ''));
    if (pages.isEmpty) throw const DownloadRefused('This chapter has no pages to download (it may be locked on its site).');
    d.parts = pages.length;
    final have = <String, String>{};
    await for (final f in dir.list()) {
      if (f is! File) continue;
      final name = f.uri.pathSegments.last;
      if (name != 'pages.json' && !name.endsWith('.part')) have[name.split('.').first] = name;
    }
    final names = List<String?>.filled(pages.length, null);
    var next = 0, got = 0;
    Future<void> worker() async {
      while (next < pages.length && !job.stopped) {
        final i = next++;
        final base = (i + 1).toString().padLeft(3, '0');
        final kept = have[base];
        if (kept != null) {
          names[i] = kept;
          d.partsDone = ++got;
          continue;
        }
        final url = pages[i];
        final r = await netClient.get(Uri.parse(url), headers: {'User-Agent': siteUA, ...?pictureHeaders(url)}).timeout(const Duration(seconds: 45));
        if (r.statusCode != 200 || r.bodyBytes.length < 64) throw HttpException('page ${i + 1} answered ${r.statusCode}');
        var bytes = r.bodyBytes;
        var ext = _pictureEnding(bytes);
        final fix = SitePictures.fixFor(url);
        if (fix != null) {
          bytes = await untangledPng(bytes, fix);
          ext = 'png';
        }
        if (job.stopped) return;
        final name = '$base.$ext';
        await File('${d.path}$sep$name').writeAsBytes(bytes, flush: true);
        names[i] = name;
        d.received += bytes.length;
        d.partsDone = ++got;
      }
    }

    await Future.wait([for (var w = 0; w < 3; w++) worker()]);
    if (job.stopped) return;
    await File('${d.path}${sep}pages.json').writeAsString(json.encode(names));
    d.total = d.received;
  }

  static String _pictureEnding(List<int> b) {
    if (b.length > 12) {
      if (b[0] == 0x89 && b[1] == 0x50) return 'png';
      if (b[0] == 0x47 && b[1] == 0x49) return 'gif';
      if (b[0] == 0x52 && b[1] == 0x49 && b[8] == 0x57 && b[9] == 0x45) return 'webp';
      if (b[4] == 0x66 && b[5] == 0x74 && b[6] == 0x79 && b[7] == 0x70) return 'avif';
    }
    return 'jpg';
  }

  Future<void> _hls(DownloadItem d, _Job job) async {
    final proxy = StreamProxy.instance;
    final source = d.url.split('#').first;
    if (d.exactHeaders || d.headers.isNotEmpty) proxy.useHeaders(source, d.headers, exact: d.exactHeaders);
    final dir = Directory(d.path);
    await dir.create(recursive: true);
    final planFile = File('${dir.path}${Platform.pathSeparator}plan.json');
    List<List<String>> plan;
    if (await planFile.exists()) {
      plan = [for (final p in json.decode(await planFile.readAsString()) as List) [for (final s in p as List) '$s']];
    } else {
      final b = _HlsPlan(proxy, dir, audio: d.audioLanguage, subtitles: d.subtitleLanguage);
      await b.build(d.url);
      plan = b.pieces;
      await planFile.writeAsString(json.encode(plan));
    }
    if (job.stopped) return;
    d
      ..parts = plan.length
      ..partsDone = 0
      ..received = 0;
    final waiting = <List<String>>[];
    for (final p in plan) {
      final f = File('${dir.path}${Platform.pathSeparator}${p[1].replaceAll('/', Platform.pathSeparator)}');
      if (await f.exists()) {
        d
          ..partsDone += 1
          ..received += await f.length();
      } else {
        waiting.add(p);
      }
    }
    notifyListeners();
    var next = 0;
    Object? failure;
    Future<void> worker() async {
      while (!job.stopped && failure == null) {
        if (next >= waiting.length) return;
        final p = waiting[next++];
        try {
          await _piece(proxy, dir, p[0], p[1], d, job);
          d.partsDone += 1;
        } catch (e) {
          failure ??= e;
        }
      }
    }

    await Future.wait([for (var i = 0; i < 4; i++) worker()]);
    if (job.stopped) return;
    if (failure != null) throw failure!;
    d.total = d.received;
  }

  Future<void> _piece(StreamProxy proxy, Directory dir, String url, String rel, DownloadItem d, _Job job) async {
    final file = File('${dir.path}${Platform.pathSeparator}${rel.replaceAll('/', Platform.pathSeparator)}');
    final part = File('${file.path}.part');
    for (var attempt = 1; ; attempt++) {
      var got = 0;
      try {
        final res = await proxy.fetch(url);
        if (res.statusCode != HttpStatus.ok && res.statusCode != HttpStatus.partialContent) {
          await res.drain<void>().catchError((Object _) {});
          throw HttpException('HTTP ${res.statusCode}');
        }
        final gz = (res.headers.value(HttpHeaders.contentEncodingHeader) ?? '').contains('gzip');
        final sink = part.openWrite();
        try {
          await for (final chunk in (gz ? res.cast<List<int>>().transform(gzip.decoder) : res).timeout(const Duration(seconds: 45))) {
            if (job.stopped) break;
            sink.add(chunk);
            got += chunk.length;
            d.received += chunk.length;
          }
        } finally {
          await sink.flush().catchError((Object _) {});
          await sink.close().catchError((Object _) {});
        }
        if (job.stopped) {
          d.received -= got;
          await part.delete().catchError((Object _) => part);
          return;
        }
        await part.rename(file.path);
        return;
      } catch (e) {
        d.received -= got;
        await part.delete().catchError((Object _) => part);
        if (job.stopped || attempt >= 4) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 700 * attempt));
      }
    }
  }
}

class _HlsPlan {
  _HlsPlan(this._proxy, this._dir, {String? audio, String? subtitles}) : _audio = _lang(audio), _subs = _lang(subtitles);
  final StreamProxy _proxy;
  final Directory _dir;
  final String? _audio;
  final String? _subs;

  final pieces = <List<String>>[];

  static String? _lang(String? s) => s == null || s.trim().isEmpty ? null : (exactLanguage(s.trim()) ?? s.trim().toLowerCase());

  static final _uri = RegExp(r'''URI=["']([^"']+)["']''');
  static String? _attr(String line, String name) => RegExp('$name=(?:"([^"]*)"|([^,]*))').firstMatch(line)?.let((m) => m[1] ?? m[2]);

  Future<void> build(String url) async {
    final only = url.contains('#only=') ? Uri.decodeComponent(url.substring(url.indexOf('#only=') + 6)) : null;
    final source = url.split('#').first;
    final text = await _proxy.fetchText(source);
    if (!text.contains('#EXTM3U')) throw const DownloadRefused("This source can't be downloaded. Pick another one from Sources and try again.");
    if (!text.contains('#EXT-X-STREAM-INF')) {
      await _media(source, text, '', 'index.m3u8');
      return;
    }
    final base = Uri.parse(source);
    final lines = const LineSplitter().convert(text).map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
    ({String inf, String url, int height, int rate})? pick;
    for (var i = 0; i < lines.length - 1; i++) {
      if (!lines[i].startsWith('#EXT-X-STREAM-INF')) continue;
      final next = lines.skip(i + 1).firstWhere((l) => !l.startsWith('#'), orElse: () => '');
      if (next.isEmpty) continue;
      final v = (
        inf: lines[i],
        url: base.resolve(next).toString(),
        height: int.tryParse(RegExp(r'RESOLUTION=\d+x(\d+)').firstMatch(lines[i])?[1] ?? '') ?? 0,
        rate: int.tryParse(RegExp(r'[^-]BANDWIDTH=(\d+)').firstMatch(lines[i])?[1] ?? '') ?? 0,
      );
      if (only != null) {
        if (v.url == only) pick = v;
      } else if (pick == null || v.height > pick.height || (v.height == pick.height && v.rate > pick.rate)) {
        pick = v;
      }
    }
    if (pick == null) throw const DownloadRefused("This source can't be downloaded. Pick another one from Sources and try again.");
    final audioGroup = _attr(pick.inf, 'AUDIO'), subGroup = _attr(pick.inf, 'SUBTITLES');
    final media = [for (final l in lines) if (l.startsWith('#EXT-X-MEDIA:')) l];
    List<String> ofGroup(String type, String? group) =>
        [for (final l in media) if (_attr(l, 'TYPE') == type && (group == null || _attr(l, 'GROUP-ID') == group)) l];
    bool speaks(String line, String? want) {
      if (want == null) return false;
      final lang = _attr(line, 'LANGUAGE'), name = (_attr(line, 'NAME') ?? '').replaceFirst(RegExp(r'^\d+\.\s*'), '');
      return (lang != null && (exactLanguage(lang) ?? lang.toLowerCase()) == want) || (exactLanguage(name) ?? name.toLowerCase()) == want;
    }

    final sounds = ofGroup('AUDIO', audioGroup);
    final keepSound = <String>{
      ...sounds.where((l) => _attr(l, 'DEFAULT') == 'YES').take(1),
      ...sounds.where((l) => speaks(l, _audio)).take(1),
    };
    if (keepSound.isEmpty && sounds.isNotEmpty) keepSound.add(sounds.first);
    final keepSubs = ofGroup('SUBTITLES', subGroup).where((l) => speaks(l, _subs)).take(1).toSet();

    final out = StringBuffer('#EXTM3U\n');
    for (final l in lines) {
      if (l.startsWith('#EXT-X-VERSION') || l.startsWith('#EXT-X-INDEPENDENT-SEGMENTS')) out.writeln(l);
    }
    var a = 0, s = 0;
    for (final l in media) {
      final audio = keepSound.contains(l), subs = keepSubs.contains(l);
      if (!audio && !subs) continue;
      final u = _uri.firstMatch(l)?[1];
      if (u == null) {
        out.writeln(l);
        continue;
      }
      final folder = audio ? 'a${a++}' : 's${s++}';
      final remote = base.resolve(u).toString();
      await _media(remote, await _proxy.fetchText(remote), '$folder/', '$folder/index.m3u8');
      var line = l.replaceFirst(_uri, 'URI="$folder/index.m3u8"');
      if (audio && keepSound.length == 1 && !line.contains('DEFAULT=YES')) {
        line = line.contains('DEFAULT=') ? line.replaceFirst(RegExp('DEFAULT=(NO|"NO")'), 'DEFAULT=YES') : '$line,DEFAULT=YES';
      }
      out.writeln(line);
    }
    var inf = pick.inf;
    if (keepSubs.isEmpty) inf = inf.replaceFirst(RegExp(r',?SUBTITLES="[^"]*"'), '');
    out
      ..writeln(inf)
      ..writeln('v/index.m3u8');
    await _media(pick.url, await _proxy.fetchText(pick.url), 'v/', 'v/index.m3u8');
    await File('${_dir.path}${Platform.pathSeparator}index.m3u8').writeAsString(out.toString());
  }

  Future<void> _media(String url, String text, String folder, String file) async {
    if (!text.contains('#EXTM3U')) throw const DownloadRefused("This source can't be downloaded. Pick another one from Sources and try again.");
    if (!text.contains('#EXT-X-ENDLIST')) throw const DownloadRefused("Live streams can't be downloaded.");
    final base = Uri.parse(url);
    final fragmented = text.contains('#EXT-X-MAP');
    final names = <String, String>{};
    var seg = 0, init = 0, key = 0;
    String local(String u, String Function() make) {
      final remote = base.resolve(u).toString();
      return names.putIfAbsent(remote, () {
        final name = make();
        pieces.add([remote, '$folder$name']);
        return name;
      });
    }

    String ending(String u) {
      final e = RegExp(r'\.([A-Za-z0-9]{2,5})$').firstMatch(Uri.tryParse(u)?.path ?? '')?[1]?.toLowerCase();
      return const {'ts', 'm4s', 'mp4', 'm4a', 'm4v', 'aac', 'mp3', 'ac3', 'ec3', 'vtt', 'webvtt'}.contains(e) ? e! : (fragmented ? 'm4s' : 'ts');
    }

    final out = StringBuffer();
    for (final raw in const LineSplitter().convert(text)) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#EXT-X-MAP:')) {
        final u = _uri.firstMatch(line)?[1];
        out.writeln(u == null ? line : line.replaceFirst(_uri, 'URI="${local(u, () => 'init${init++}.mp4')}"'));
      } else if (line.startsWith('#EXT-X-KEY:') || line.startsWith('#EXT-X-SESSION-KEY:')) {
        final u = _uri.firstMatch(line)?[1];
        out.writeln(u == null || u.startsWith('data:') ? line : line.replaceFirst(_uri, 'URI="${local(u, () => 'key${key++}.key')}"'));
      } else if (line.startsWith('#')) {
        out.writeln(line);
      } else {
        out.writeln(local(line, () => 'seg${(seg++).toString().padLeft(5, '0')}.${ending(line)}'));
      }
    }
    final f = File('${_dir.path}${Platform.pathSeparator}${file.replaceAll('/', Platform.pathSeparator)}');
    await f.parent.create(recursive: true);
    await f.writeAsString(out.toString());
  }
}

extension _Let<T extends Object> on T {
  R let<R>(R Function(T) f) => f(this);
}
