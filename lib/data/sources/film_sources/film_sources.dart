import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../net.dart';
import '../regions.dart';
import '../sources.dart';
import '../../playback/stream_proxy.dart';
import '../../subtitles/mkv_subtitle_index.dart';
import 'common.dart';
import 'scrapers.dart';

class FilmSource {
  const FilmSource({required this.id, required this.name, required this.note, this.scraper, this.filmsOnly = false, this.showsOnly = false, this.ready});

  final String id;
  final String name;

  final String note;

  final Scraper? scraper;

  final bool filmsOnly;

  final bool showsOnly;

  final bool Function()? ready;
}

const movySource = FilmSource(id: 'movy', name: 'Movy', note: '17 servers, some in other languages');

final List<FilmSource> filmSources = [movySource, ...portedSources];

enum FilmState { untried, trying, ready, dead }

class FilmLink {
  // ignore: prefer_initializing_formals
  FilmLink._(this.source, this.name, {this.audio, MovyServer? movy, FoundStream? found}) : _movy = movy, _found = found;
  final FilmSource source;

  final String name;

  final String? audio;
  final MovyServer? _movy;
  final FoundStream? _found;

  FilmState state = FilmState.untried;

  StreamSource? stream;

  List<({String lang, String name})>? tracks;
  bool _reading = false;

  String get partyKey => _movy != null ? 'movy/${_movy.key}' : source.id;

  String get quality => switch (stream?.quality) {
    final q? when q.isNotEmpty => q,
    _ => _found == null ? '' : _label(_found.quality),
  };

  int _topLines = 0;

  int get lines {
    var best = linesOf(quality);
    for (final q in [...?_found?.qualities, ...?stream?.qualities]) {
      final l = linesOf(_label(q.label));
      if (l > best) best = l;
    }
    return best > _topLines ? best : _topLines;
  }

  static int linesOf(String quality) => quality == '4K' ? 2160 : (int.tryParse(quality.replaceAll('p', '')) ?? 0);

  String? get format {
    final f = _found;
    if (f == null) return stream == null ? null : (stream!.hls ? 'HLS' : null);
    if (f.type == 'hls') return 'HLS';
    if (f.type == 'dash') return 'DASH';
    final ext = RegExp(r'\.(mkv|mp4|webm|avi|mov|m4v)$', caseSensitive: false).firstMatch(Uri.tryParse(f.url)?.path ?? '')?[1];
    return (ext ?? 'mp4').toUpperCase();
  }
}

class FilmSourceState {
  FilmSourceState._(this.source);
  final FilmSource source;

  FilmState state = FilmState.untried;
  List<FilmLink> links = const [];

  bool get isMovy => source.scraper == null;
}

class FilmSession {
  FilmSession({required int tmdbId, required bool isTv, int? season, int? episode, required List<FilmSource> order, this.onChange, this.dash = true})
    : movy = MovySession(tmdbId: tmdbId, isTv: isTv, season: season, episode: episode),
      _query = FilmQuery(tmdbId: tmdbId, isTv: isTv, season: isTv ? (season ?? 1) : null, episode: isTv ? (episode ?? 1) : null),
      sources = [
        for (final s in order)
          if (!(isTv && s.filmsOnly) && !(!isTv && s.showsOnly)) FilmSourceState._(s),
      ] {
    for (final s in sources.where((s) => s.isMovy)) {
      s.links = [for (final m in movyServers) FilmLink._(s.source, m.name, audio: m.audio, movy: m)];
      s.state = FilmState.ready;
    }
  }

  final MovySession movy;
  final FilmQuery _query;

  final List<FilmSourceState> sources;

  final void Function()? onChange;

  final bool dash;

  final _scraping = <FilmSourceState, Future<void>>{};
  final _opening = <FilmLink, Future<StreamSource?>>{};

  Iterable<FilmLink> get links => sources.expand((s) => s.links);

  void warmUp() => movy.warmUp();

  Future<void> scrape(FilmSourceState s, {bool Function()? rush}) {
    final scraper = s.source.scraper;
    if (scraper == null || s.state == FilmState.ready) return Future.value();
    return _scraping[s] ??= () async {
      s.state = FilmState.trying;
      _changed();
      List<FilmLink> links;
      if (rush == null) {
        links = await _lookUp(s, scraper, const Duration(seconds: 30));
      } else {
        _rushing++;
        try {
          links = await _lookUp(s, scraper, _rushLimit);
        } finally {
          if (--_rushing == 0) _rushOver();
        }
        if (links.isEmpty && !rush()) {
          await _afterRush();
          if (!rush()) {
            await _againTurn();
            try {
              links = await _lookUp(s, scraper, const Duration(seconds: 30));
            } finally {
              _againDone();
            }
          }
        }
      }
      s.links = links;
      s.state = links.isEmpty ? FilmState.dead : FilmState.ready;
      _scraping.remove(s);
      _changed();
    }();
  }

  Future<List<FilmLink>> _lookUp(FilmSourceState s, Scraper scraper, Duration limit) async {
    try {
      final found = await scraper(_query).timeout(limit);
      final seen = <String>{};
      final unique = [for (final f in found) if (f.url.startsWith('http') && seen.add(f.url)) f];
      return [for (var i = 0; i < unique.length; i++) FilmLink._(s.source, 'Link ${i + 1}', audio: unique[i].audio, found: unique[i])];
    } catch (_) {
      return const [];
    }
  }


  static const _rushLimit = Duration(seconds: 40);

  static const _rushWait = Duration(seconds: 10);

  static const _againAtOnce = 4;

  int _rushing = 0;
  Completer<void>? _rushEnd;
  int _againOut = 0;
  final _againQueue = <Completer<void>>[];

  void _rushOver() {
    final end = _rushEnd;
    _rushEnd = null;
    if (end != null && !end.isCompleted) end.complete();
  }

  Future<void> _afterRush() {
    if (_rushing == 0) return Future.value();
    final waited = Completer<void>();
    final clock = Timer(_rushWait, () {
      if (!waited.isCompleted) waited.complete();
    });
    (_rushEnd ??= Completer<void>()).future.then((_) {
      clock.cancel();
      if (!waited.isCompleted) waited.complete();
    });
    return waited.future;
  }

  Future<void> _againTurn() {
    if (_againOut < _againAtOnce) {
      _againOut++;
      return Future.value();
    }
    final turn = Completer<void>();
    _againQueue.add(turn);
    return turn.future;
  }

  void _againDone() {
    if (_againQueue.isNotEmpty) {
      _againQueue.removeAt(0).complete();
    } else {
      _againOut--;
    }
  }

  Future<StreamSource?> open(FilmLink l) {
    if (l.stream != null) return Future.value(l.stream);
    return _opening[l] ??= () async {
      l.state = FilmState.trying;
      _changed();
      StreamSource? got;
      try {
        final m = l._movy, f = l._found;
        if (m != null) {
          got = await movy.fetch(m);
        } else if (f != null) {
          final h = _withAgent(f.headers);
          if (f.type == 'dash' && !dash) {
          } else if (f.type == 'hls'
              ? await _hlsAnswers(f.url, h, top: (lines) => l._topLines = lines)
              : f.type == 'dash'
              ? await _dashAnswers(f.url, h)
              : await _answers(f.url, h)) {
            got = _toSource(f, l.source.name);
          }
        }
      } catch (_) {}
      l.stream = got;
      l.state = got == null ? FilmState.dead : FilmState.ready;
      _opening.remove(l);
      _changed();
      return got;
    }();
  }

  void giveUp(FilmLink l, {bool wholeSource = false}) {
    l.state = FilmState.dead;
    if (wholeSource) {
      for (final s in sources.where((s) => s.source == l.source)) {
        for (final other in s.links) {
          if (other.state != FilmState.ready || other.stream == null) other.state = FilmState.dead;
        }
      }
    }
    _changed();
  }

  Future<FilmLink?> firstHit({String? first, FilmLink? after, required bool Function() stop}) async {
    if (first != null && after == null) {
      final hit = await _tryKey(first, stop);
      if (hit != null || stop()) return hit;
    }
    var started = after == null;
    for (final s in sources) {
      if (!started && s.source != after!.source) continue;
      if (s.state == FilmState.dead && started) continue;
      await scrape(s);
      if (stop()) return null;
      var tried = 0;
      for (final l in s.links) {
        if (!started) {
          started = l == after;
          continue;
        }
        if ((s.isMovy && l.audio != null) || l.state == FilmState.dead) continue;
        if (!s.isMovy && tried++ >= 3) break;
        final got = await open(l);
        if (stop()) return null;
        if (got != null) return l;
      }
      started = true;
    }
    return null;
  }

  Future<FilmLink?> firstHitAll({required bool Function() stop}) {
    final won = Completer<FilmLink?>();
    void finish(FilmLink? l) {
      if (!won.isCompleted) won.complete(stop() ? null : l);
    }

    Future<void> lane(FilmSourceState s) async {
      await scrape(s, rush: stop);
      if (won.isCompleted || stop()) return finish(null);
      var tried = 0;
      for (final l in s.links) {
        if ((s.isMovy && l.audio != null) || l.state == FilmState.dead) continue;
        if (!s.isMovy && tried++ >= 3) break;
        final got = await open(l);
        if (won.isCompleted || stop()) return finish(null);
        if (got != null) return finish(l);
      }
    }

    final lanes = [for (final s in sources) if (s.state != FilmState.dead) lane(s)];
    unawaited(Future.wait(lanes).then((_) => finish(null), onError: (Object _) => finish(null)));
    return won.future;
  }

  Future<FilmLink?> bestHitAll({required bool Function() stop, int? lines, int enough = 20, Duration wait = const Duration(seconds: 5)}) {
    final won = Completer<FilmLink?>();
    final ready = <FilmLink>[];
    var late = wait <= Duration.zero;
    Timer? clock;
    FilmLink? best() => ready.isEmpty ? null : ready.reduce((a, b) => _score(b, lines) > _score(a, lines) ? b : a);
    void finish(FilmLink? l) {
      clock?.cancel();
      if (!won.isCompleted) won.complete(stop() ? null : l);
    }

    void answered(FilmLink l) {
      if (won.isCompleted) return;
      if (!ready.contains(l)) ready.add(l);
      if (late || ready.length >= enough) finish(best());
    }

    for (final l in links) {
      if (l.stream != null && l.state == FilmState.ready && !(l._movy != null && l.audio != null)) ready.add(l);
    }
    if (ready.isNotEmpty && (late || ready.length >= enough)) {
      finish(best());
      return won.future;
    }
    if (!late) {
      clock = Timer(wait, () {
        late = true;
        if (ready.isNotEmpty) finish(best());
      });
    }

    Future<void> lane(FilmSourceState s) async {
      await scrape(s, rush: stop);
      if (won.isCompleted || stop()) return finish(null);
      final own = [for (final l in s.links) if (!(s.isMovy && l.audio != null) && l.state != FilmState.dead) l];
      if (!s.isMovy) {
        final at = {for (var i = 0; i < own.length; i++) own[i]: i};
        own.sort((a, b) {
          final d = _score(b, lines) - _score(a, lines);
          return d != 0 ? d : at[a]! - at[b]!;
        });
      }
      var tried = 0;
      for (final l in own) {
        if (l.state == FilmState.dead) continue;
        if (!s.isMovy && tried++ >= 3) break;
        final got = await open(l);
        if (won.isCompleted || stop()) return finish(null);
        if (got != null) return answered(l);
      }
    }

    final lanes = [for (final s in sources) if (s.state != FilmState.dead) lane(s)];
    unawaited(Future.wait(lanes).then((_) => finish(best()), onError: (Object _) => finish(best())));
    return won.future;
  }

  static int _score(FilmLink l, int? want) {
    final lines = l.lines;
    if (want == null) return lines > 0 ? lines : 600;
    if (lines == 0) return 500000;
    return lines <= want ? 1000000 + lines : 100000 - lines;
  }

  Future<FilmLink?> firstHitLike({required FilmLink after, required String quality, required bool Function() stop}) async {
    if (quality.isEmpty || quality == 'Auto') return firstHit(after: after, stop: stop);
    final at = sources.indexWhere((s) => s.source == after.source);
    final order = [...sources.skip(at + 1), ...sources.take(at < 0 ? 0 : at)].where((s) => s.state != FilmState.dead).toList();
    await Future.wait([for (final s in order) scrape(s)]).timeout(const Duration(seconds: 12), onTimeout: () => const []);
    if (stop()) return null;
    for (final s in order) {
      var tried = 0;
      for (final l in s.links) {
        if (l == after || l.state == FilmState.dead || (s.isMovy && l.audio != null) || l.quality != quality) continue;
        if (tried++ >= 3) break;
        final got = await open(l);
        if (stop()) return null;
        if (got != null) return l;
      }
    }
    return firstHit(after: after, stop: stop);
  }

  Future<FilmLink?> firstHitIn(String language, {required bool Function() stop}) async {
    final order = sources.where((s) => s.state != FilmState.dead).toList();
    await Future.wait([for (final s in order) scrape(s)]).timeout(const Duration(seconds: 10), onTimeout: () => const []);
    if (stop()) return null;
    for (final s in order) {
      var tried = 0;
      for (final l in s.links) {
        if (l.state == FilmState.dead || !sameLanguage(l.audio, language)) continue;
        if (tried++ >= 3) break;
        final got = await open(l);
        if (stop()) return null;
        if (got != null) return l;
      }
    }
    return null;
  }

  Future<FilmLink?> _tryKey(String key, bool Function() stop) async {
    final movyName = key.startsWith('movy/') ? key.substring(5) : null;
    final s = sources.where((s) => movyName != null ? s.isMovy : s.source.id == key).firstOrNull;
    if (s == null) return null;
    await scrape(s);
    if (stop()) return null;
    var tried = 0;
    for (final l in s.links) {
      if (movyName != null ? l._movy?.key != movyName : tried++ >= 3) continue;
      final got = await open(l);
      if (stop()) return null;
      if (got != null) return l;
    }
    return null;
  }

  void _changed() => onChange?.call();

  Future<void> readAudio(FilmLink l) async {
    final f = l._found;
    if (f == null || l.tracks != null || l._reading || l.state == FilmState.dead || l.source.id == '111477') return;
    l._reading = true;
    try {
      l.tracks = switch (l.format) {
        'HLS' => await fetchRaw(f.url, headers: f.headers, timeout: _probeTimeout).then((r) => r.statusCode < 300 ? hlsAudioTracks(r.body) : const []),
        'MKV' => await MkvSubtitleIndex.audioTracks(f.url, headers: f.headers) ?? const [],
        _ => const [],
      };
    } catch (_) {
      l.tracks = const [];
    } finally {
      l._reading = false;
    }
    _changed();
  }

  Future<void> readAudios({int most = 30, bool Function(FilmLink l)? skip}) async {
    final todo = [
      for (final s in sources)
        for (final l in s.links)
          if (l._found != null && l.tracks == null && !l._reading && l.state != FilmState.dead && (skip == null || !skip(l))) l,
    ].take(most).toList();
    for (var i = 0; i < todo.length; i += 4) {
      await Future.wait([for (final l in todo.skip(i).take(4)) readAudio(l)]);
    }
  }
}

const _probeTimeout = Duration(seconds: 8);

List<({String lang, String name})> hlsAudioTracks(String playlist) => [
  for (final line in const LineSplitter().convert(playlist))
    if (line.startsWith('#EXT-X-MEDIA:') && line.contains('TYPE=AUDIO'))
      (lang: RegExp(r'LANGUAGE="([^"]*)"').firstMatch(line)?[1] ?? '', name: RegExp(r'NAME="([^"]*)"').firstMatch(line)?[1] ?? ''),
];

int hlsTopLines(String playlist) {
  var best = 0;
  for (final m in RegExp(r'RESOLUTION=(\d+)x(\d+)').allMatches(playlist)) {
    final w = int.parse(m[1]!), h = int.parse(m[2]!);
    final byWidth = (w * 9 / 16).round();
    final lines = byWidth > h ? byWidth : h;
    if (lines > best) best = lines;
  }
  return best;
}

String? _firstUri(String playlist) =>
    const LineSplitter().convert(playlist).map((l) => l.trim()).where((l) => l.isNotEmpty && !l.startsWith('#')).firstOrNull;

Future<bool> _dashAnswers(String url, Map<String, String> h) async {
  final r = await fetchRaw(url, headers: h, timeout: _probeTimeout);
  return r.statusCode < 300 && r.body.contains('<MPD');
}

Future<bool> _hlsAnswers(String url, Map<String, String> h, {void Function(int lines)? top}) async {
  var base = Uri.parse(url);
  var r = await fetchRaw(url, headers: h, timeout: _probeTimeout);
  if (r.statusCode >= 300 || !r.body.contains('#EXTM3U')) return false;
  if (r.body.contains('#EXT-X-STREAM-INF')) {
    final tallest = hlsTopLines(r.body);
    if (tallest > 0) top?.call(tallest);
    final variant = _firstUri(r.body);
    if (variant == null) return false;
    base = base.resolve(variant);
    r = await fetchRaw('$base', headers: h, timeout: _probeTimeout);
    if (r.statusCode >= 300 || !r.body.contains('#EXTM3U')) return false;
  }
  final piece = _firstUri(r.body);
  return piece != null && await _answers('${base.resolve(piece)}', h);
}

Future<bool> _answers(String url, Map<String, String> h) async {
  final rq = http.Request('GET', Uri.parse(url))..headers.addAll({...h, 'Range': 'bytes=0-1023'});
  final res = await netClient.send(rq).timeout(_probeTimeout);
  await _drain(res.stream);
  return res.statusCode == 200 || res.statusCode == 206 || res.statusCode == 429;
}

const _probeBytes = 64 * 1024;

Future<void> _drain(Stream<List<int>> body) async {
  final done = Completer<void>();
  var got = 0;
  late final StreamSubscription<List<int>> sub;
  sub = body.listen(
    (chunk) {
      got += chunk.length;
      if (got >= _probeBytes && !done.isCompleted) {
        done.complete();
        unawaited(sub.cancel());
      }
    },
    onError: (Object _) {
      if (!done.isCompleted) done.complete();
    },
    onDone: () {
      if (!done.isCompleted) done.complete();
    },
    cancelOnError: true,
  );
  try {
    await done.future.timeout(_probeTimeout);
  } on TimeoutException {
    unawaited(sub.cancel());
  }
}

Map<String, String> _withAgent(Map<String, String> h) =>
    h.keys.any((k) => k.toLowerCase() == 'user-agent') ? h : {...h, 'User-Agent': sdkUA};

String _label(String q) {
  final s = q.toLowerCase();
  if (s.contains('4k') || s.contains('2160')) return '4K';
  for (final n in ['1440', '1080', '720', '480', '360']) {
    if (s.contains(n)) return '${n}p';
  }
  return '';
}

StreamSource _toSource(FoundStream f, String name) {
  final headers = _withAgent(f.headers);
  String? pick(String key) => headers.entries.where((e) => e.key.toLowerCase() == key).firstOrNull?.value;
  final hls = f.type == 'hls';
  if (hls) {
    StreamProxy.instance.useHeaders(f.url, f.headers);
    for (final q in f.qualities) {
      StreamProxy.instance.useHeaders(q.url, f.headers);
    }
  }
  return StreamSource(
    url: f.url,
    server: name,
    quality: _label(f.quality),
    referrer: pick('referer') ?? '',
    userAgent: pick('user-agent') ?? sdkUA,
    headers: headers,
    hls: hls,
    qualities: f.qualities,
    playsUrlFirst: f.qualities.isNotEmpty,
    subtitles: f.subtitles,
  );
}
