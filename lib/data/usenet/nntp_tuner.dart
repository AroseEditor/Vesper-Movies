
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'nntp.dart';
import 'usenet_sources.dart';

enum TunePhase {
  limit,

  port,

  connections,
}

class TuneReading {
  const TuneReading({required this.port, required this.tls, required this.connections, required this.mbps});
  final int port;
  final bool tls;
  final int connections;

  final double mbps;

  @override
  String toString() => 'Port $port, $connections connections: ${mbps.toStringAsFixed(0)} Mbps';
}

class TuneProgress {
  const TuneProgress({this.phase, this.count = 0, this.port, this.tls, this.readings = const []});
  final TunePhase? phase;

  final int count;
  final int? port;
  final bool? tls;
  final List<TuneReading> readings;
}

enum TuneFailure {
  connect,

  testData,

  missingArticles,

  tooSlow,
}

sealed class TuneOutcome {
  const TuneOutcome(this.readings);

  final List<TuneReading> readings;
}

final class TuneSucceeded extends TuneOutcome {
  const TuneSucceeded({
    required this.limit,
    required this.tried,
    required this.port,
    required this.tls,
    required this.connections,
    required this.fastestConnections,
    required this.mbps,
    required this.downloadedBytes,
    required List<TuneReading> readings,
  }) : super(readings);

  final int? limit;

  final int tried;

  final int port;
  final bool tls;

  final int connections;

  final int fastestConnections;

  final double mbps;

  final int downloadedBytes;

  double get fastestMbps {
    final at = [for (final r in readings) if (r.port == port && r.tls == tls && r.connections == fastestConnections) r.mbps];
    return at.isEmpty ? 0 : at.reduce((a, b) => a + b) / at.length;
  }

  bool differsFrom(UsenetProvider p) => p.port != port || p.tls != tls || p.connections != connections;
}

final class TuneFailed extends TuneOutcome {
  const TuneFailed(this.failure, {this.result, List<TuneReading> readings = const []}) : super(readings);
  final TuneFailure failure;

  final NntpResult? result;
}

final class TuneStopped extends TuneOutcome {
  const TuneStopped([super.readings = const []]);
}

class TuneCancel {
  final _done = Completer<void>();
  bool get cancelled => _done.isCompleted;
  Future<void> get whenCancelled => _done.future;
  void cancel() {
    if (!_done.isCompleted) _done.complete();
  }
}

class TuneTiming {
  const TuneTiming({
    this.step = const Duration(milliseconds: 8000),
    this.warmup = const Duration(milliseconds: 1500),
    this.settle = const Duration(milliseconds: 2500),
    this.minStep = const Duration(milliseconds: 3000),
    this.poll = const Duration(milliseconds: 100),
    this.readTimeout = const Duration(seconds: 15),
    this.signOutWait = const Duration(seconds: 2),
    this.signIn = const Duration(seconds: 10),
    this.minDrainMs = 3000,
    this.maxDrainMs = 15000,
  });

  final Duration step;

  final Duration warmup;

  final Duration settle;

  final Duration minStep;
  final Duration poll;

  final Duration readTimeout;

  final Duration signOutWait;

  final Duration signIn;
  final int minDrainMs;
  final int maxDrainMs;
}

class NntpTuner {
  NntpTuner({this.timing = const TuneTiming(), this.testNzbUrl = defaultTestNzb, this.userAgent = 'Vesper Movies/dev', Random? random}) : _random = random ?? Random();

  final TuneTiming timing;

  final String testNzbUrl;

  final String userAgent;
  final Random _random;

  static const defaultTestNzb = 'https://sabnzbd.org/tests/test_download_1GB.nzb';
  static const probeCap = 100;
  static const maxProbe = 200;
  static const probeBatch = 8;
  static const portConnections = 8;
  static const goodEnough = .95;
  static const portWin = 1.10;
  static const gain = 1.03;
  static const ladder = [4, 8, 12, 16, 24, 32, 48, 64, 80, 100, 128, 160, 200];
  static const maxStepBytes = 262144000;
  static const minArticles = 50;
  static const missingSample = 10;
  static const testNzbMaxBytes = 4 * 1024 * 1024;

  static Future<void> _tail = Future.value();

  Future<TuneOutcome> run(UsenetProvider provider, {required bool allowPrivate, required int depth, void Function(TuneProgress progress)? onProgress, TuneCancel? cancel}) {
    final before = _tail;
    final done = Completer<void>();
    _tail = done.future;
    final c = cancel ?? TuneCancel();
    return () async {
      await before;
      try {
        return await _Run(this, provider, allowPrivate: allowPrivate, depth: max(1, depth), onProgress: onProgress, cancel: c).go();
      } finally {
        done.complete();
      }
    }();
  }


  static int probeCapFor(int allowance) => min(max(probeCap, allowance), maxProbe);

  static int usableFor(int? limit, int tried) => limit == null ? tried : max(1, limit - max(1, limit ~/ 10));

  static List<(int, bool)> portsFor(int port, bool tls) {
    final out = <(int, bool)>[(port, tls)];
    for (final p in tls ? const [(563, true), (443, true)] : const [(119, false)]) {
      if (!out.contains(p)) out.add(p);
    }
    return out;
  }

  static List<int> ladderFor(int usable) => [
    for (final n in ladder)
      if (n < usable) n,
    usable,
  ];

  static bool stopsRising(List<double> rising) {
    if (rising.length < 3) return false;
    bool flat(int k) => rising[k] < gain * rising.sublist(0, k).reduce(max);
    return flat(rising.length - 1) && flat(rising.length - 2);
  }

  static Map<int, double> averages(Iterable<TuneReading> readings) {
    final sums = <int, (double, int)>{};
    for (final r in readings) {
      final s = sums[r.connections] ?? (0.0, 0);
      sums[r.connections] = (s.$1 + r.mbps, s.$2 + 1);
    }
    return {for (final e in sums.entries) e.key: e.value.$1 / e.value.$2};
  }

  static int? fastest(Iterable<TuneReading> readings) {
    final avg = averages(readings);
    if (avg.isEmpty) return null;
    final best = avg.values.reduce(max);
    if (best <= 0) return null;
    final counts = avg.keys.toList()..sort();
    return counts.firstWhere((n) => avg[n]! >= best * goodEnough);
  }

  static int recommend({required int allowance, required int fastest, required int? limit, required int tried, required Map<int, double> initial, required Map<int, double> repeats}) {
    bool faster(Map<int, double> m) {
      final a = m[allowance], f = m[fastest];
      return a != null && f != null && a < f * goodEnough;
    }

    final wanted = fastest > allowance && faster(initial) && faster(repeats) ? fastest : allowance;
    return limit == null ? wanted : min(wanted, usableFor(limit, tried));
  }

  static int drainBudgetMs(int sessions, int depth, double avgBodyBytes, double bytesPerSecond, {int minMs = 3000, int maxMs = 15000}) {
    if (sessions <= 0 || depth <= 0 || avgBodyBytes <= 0 || bytesPerSecond <= 0 || !avgBodyBytes.isFinite || !bytesPerSecond.isFinite) return minMs;
    final ms = 2 * sessions * depth * avgBodyBytes / bytesPerSecond * 1000;
    return ms.round().clamp(minMs, maxMs);
  }

  static List<String> messageIds(String nzb) {
    String text(String s) =>
        s.replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&quot;', '"').replaceAll('&apos;', "'").replaceAll('&amp;', '&');
    return [
      for (final m in RegExp(r'<segment\b[^>]*>([\s\S]*?)</segment>').allMatches(nzb))
        if (text(m.group(1)!).trim().replaceAll(RegExp(r'^<|>$'), '').trim() case final id when id.isNotEmpty) id,
    ];
  }

  Future<List<String>> fetchTestIds(TuneCancel cancel) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..userAgent = userAgent;
    unawaited(cancel.whenCancelled.then((_) => client.close(force: true)));
    try {
      final req = await client.getUrl(Uri.parse(testNzbUrl)).timeout(const Duration(seconds: 15));
      req.headers.set(HttpHeaders.userAgentHeader, userAgent);
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (res.statusCode < 200 || res.statusCode > 299) {
        unawaited(res.drain<void>().catchError((Object _) {}));
        return const [];
      }
      final body = BytesBuilder(copy: false);
      await for (final chunk in res.timeout(const Duration(seconds: 30))) {
        body.add(chunk);
        if (body.length > testNzbMaxBytes) return const [];
      }
      if (body.isEmpty) return const [];
      return messageIds(utf8.decode(body.takeBytes(), allowMalformed: true));
    } catch (_) {
      return const [];
    } finally {
      client.close(force: true);
    }
  }
}

class _Stopped implements Exception {}

class _Failed implements Exception {
  _Failed(this.failure, [this.result]);
  final TuneFailure failure;
  final NntpResult? result;
}

typedef _Opened = ({NntpSession? session, NntpResult? failure});

class _Run {
  _Run(this.tuner, this.provider, {required this.allowPrivate, required this.depth, required this.onProgress, required this.cancel});
  final NntpTuner tuner;
  final UsenetProvider provider;
  final bool allowPrivate;
  final int depth;
  final void Function(TuneProgress)? onProgress;
  final TuneCancel cancel;

  TuneTiming get t => tuner.timing;

  late List<InternetAddress> _addresses;
  List<String> _ids = const [];
  int _counter = 0;
  final _readings = <TuneReading>[];
  int _downloaded = 0;

  TuneFailure? _stepFailure;
  NntpResult? _stepResult;

  bool get _cancelled => cancel.cancelled;

  void _checkCancel() {
    if (_cancelled) throw _Stopped();
  }

  void _report(TunePhase? phase, int count, {int? port, bool? tls}) =>
      onProgress?.call(TuneProgress(phase: phase, count: count, port: port, tls: tls, readings: List.unmodifiable(_readings)));

  final _sleepers = <Completer<void>>{};

  Future<void> _sleep(Duration d) async {
    if (d <= Duration.zero || _cancelled) return;
    final done = Completer<void>();
    _sleepers.add(done);
    final timer = Timer(d, () {
      if (!done.isCompleted) done.complete();
    });
    await done.future;
    timer.cancel();
    _sleepers.remove(done);
  }

  void _wakeSleepers() {
    for (final s in [..._sleepers]) {
      if (!s.isCompleted) s.complete();
    }
  }

  NntpTarget _target(int port, bool tls) => NntpTarget(host: provider.host, port: port, tls: tls, username: provider.username, password: provider.password);

  String _nextId() => _ids[_counter++ % _ids.length];

  Future<TuneOutcome> go() async {
    unawaited(cancel.whenCancelled.then((_) => _wakeSleepers()));
    try {
      return await _go();
    } on _Stopped {
      return TuneStopped(List.unmodifiable(_readings));
    } on _Failed catch (f) {
      return TuneFailed(f.failure, result: f.result, readings: List.unmodifiable(_readings));
    }
  }

  Future<TuneOutcome> _go() async {
    _report(null, 0);
    try {
      _addresses = await dialableAddresses(provider.host, allowPrivate: allowPrivate);
    } on NntpFailure catch (f) {
      throw _Failed(TuneFailure.connect, f.result);
    }
    _checkCancel();
    final testIds = tuner.fetchTestIds(cancel);

    final allowance = provider.connections;
    final (limit, tried) = await _probeLimit(_target(provider.port, provider.tls), NntpTuner.probeCapFor(allowance));
    await _sleep(t.settle);
    _checkCancel();

    _ids = await testIds;
    _checkCancel();
    if (_ids.length < NntpTuner.minArticles) throw _Failed(TuneFailure.testData);
    _counter = tuner._random.nextInt(_ids.length);
    final usable = NntpTuner.usableFor(limit, tried);

    for (final (port, tls) in NntpTuner.portsFor(provider.port, provider.tls)) {
      final r = await _measure(TunePhase.port, port, tls, min(NntpTuner.portConnections, usable));
      if (r == null && _stepFailure == TuneFailure.missingArticles) throw _Failed(TuneFailure.missingArticles);
    }
    final lastFailure = _stepFailure, lastResult = _stepResult;
    final working = [for (final r in _readings) if (r.mbps > 0) r];
    if (working.isEmpty) throw _Failed(lastFailure ?? TuneFailure.tooSlow, lastFailure == TuneFailure.connect ? lastResult : null);
    final count = working.map((r) => r.connections).reduce(min);
    final comparable = <(int, bool), TuneReading>{};
    for (final w in working) {
      final key = (w.port, w.tls);
      if (w.connections == count) {
        comparable.putIfAbsent(key, () => w);
        continue;
      }
      final again = await _measure(TunePhase.port, w.port, w.tls, count);
      if (again != null && again.connections == count) comparable[key] = again;
    }
    final saved = (provider.port, provider.tls);
    var chosen = saved;
    if (comparable.containsKey(saved) || !working.any((r) => (r.port, r.tls) == saved)) {
      final best = comparable.values.reduce((a, b) => b.mbps > a.mbps ? b : a);
      final mine = comparable[saved];
      chosen = mine != null && best.mbps < mine.mbps * NntpTuner.portWin ? saved : (best.port, best.tls);
    }
    final (port, tls) = chosen;

    final rising = <double>[];
    for (final n in NntpTuner.ladderFor(usable)) {
      final r = await _measure(TunePhase.connections, port, tls, n);
      rising.add(r?.mbps ?? 0);
      if (r == null && _stepFailure == TuneFailure.connect) break;
      if (NntpTuner.stopsRising(rising)) break;
    }
    List<TuneReading> onPort() => [for (final r in _readings) if (r.port == port && r.tls == tls) r];
    if (allowance <= usable && !onPort().any((r) => r.connections == allowance)) {
      await _measure(TunePhase.connections, port, tls, allowance);
    }

    final initial = NntpTuner.averages(onPort());
    final candidate = NntpTuner.fastest(onPort());
    if (candidate == null) throw _Failed(TuneFailure.tooSlow);
    final repeats = <int, double>{};
    if (candidate > allowance && initial.containsKey(allowance)) {
      for (final n in [allowance, candidate]) {
        final r = await _measure(TunePhase.connections, port, tls, n);
        if (r != null && r.connections == n) repeats[n] = r.mbps;
      }
    }
    final last = onPort();
    final fastestFinal = NntpTuner.fastest(last);
    if (fastestFinal == null) throw _Failed(TuneFailure.tooSlow);
    final recommended = NntpTuner.recommend(allowance: allowance, fastest: fastestFinal, limit: limit, tried: tried, initial: initial, repeats: repeats);
    final avg = NntpTuner.averages(last);
    final below = (avg.keys.where((n) => n < recommended).toList()..sort()).lastOrNull;
    final mbps = avg[recommended] ?? (below != null ? avg[below] : null) ?? avg[fastestFinal]!;
    return TuneSucceeded(
      limit: limit,
      tried: tried,
      port: port,
      tls: tls,
      connections: recommended,
      fastestConnections: fastestFinal,
      mbps: mbps,
      downloadedBytes: _downloaded,
      readings: List.unmodifiable(_readings),
    );
  }

  Future<(int?, int)> _probeLimit(NntpTarget target, int cap) async {
    final held = <NntpSession>[];
    int? limit;
    try {
      while (held.length < cap) {
        _checkCancel();
        _report(TunePhase.limit, held.length);
        final batch = await _openMany(target, min(NntpTuner.probeBatch, cap - held.length));
        held.addAll([for (final o in batch) if (o.session != null) o.session!]);
        final failures = [for (final o in batch) if (o.failure != null) o.failure!];
        if (failures.isEmpty) continue;
        if (held.isEmpty) throw _Failed(TuneFailure.connect, failures.first);
        final retry = (await _openMany(target, 1)).single;
        if (retry.session != null) {
          held.add(retry.session!);
          continue;
        }
        if (retry.failure == NntpResult.refused && failures.contains(NntpResult.refused)) limit = held.length;
        break;
      }
    } finally {
      await _signOut(held);
    }
    return (limit, limit != null ? limit + 1 : held.length);
  }

  Future<List<_Opened>> _openMany(NntpTarget target, int n) async {
    _checkCancel();
    final abort = NntpAbort();
    unawaited(cancel.whenCancelled.then((_) => abort.abort()));
    final opened = await Future.wait([
      for (var i = 0; i < n; i++)
        NntpSession.open(target, _addresses, budget: t.signIn, readTimeout: t.signIn, abort: abort).then<_Opened>(
          (s) => (session: s, failure: null),
          onError: (Object e) => (session: null, failure: e is NntpFailure ? e.result : NntpResult.unreachable),
        ),
    ]);
    if (_cancelled) {
      await _signOut([for (final o in opened) if (o.session != null) o.session!]);
      throw _Stopped();
    }
    return opened;
  }

  Future<void> _signOut(List<NntpSession> sessions) async {
    if (sessions.isEmpty) return;
    for (final s in sessions) {
      s.trySend('QUIT');
    }
    final clock = Stopwatch()..start();
    await Future.wait([
      for (final s in sessions)
        () async {
          final left = t.signOutWait - clock.elapsed;
          if (left > Duration.zero) {
            s.readTimeout = left;
            try {
              await s.line();
            } catch (_) {}
          }
          s.close();
        }(),
    ]);
  }

  Future<TuneReading?> _measure(TunePhase phase, int port, bool tls, int n) async {
    _stepFailure = null;
    _stepResult = null;
    _checkCancel();
    _report(phase, n, port: port, tls: tls);
    final opened = await _openMany(_target(port, tls), n);
    final sessions = [for (final o in opened) if (o.session != null) o.session!];
    if (sessions.isEmpty) {
      _stepFailure = TuneFailure.connect;
      _stepResult = opened.first.failure;
      await _sleep(t.settle);
      _checkCancel();
      return null;
    }
    final step = _Step(sessions, depth, _nextId, t.readTimeout)..start();
    TuneReading? reading;
    var bps = 0.0;
    try {
      await _sleep(t.warmup);
      if (!_cancelled) {
        final startBytes = step.received;
        final clock = Stopwatch()..start();
        while (true) {
          await _sleep(t.poll);
          if (_cancelled) break;
          final e = clock.elapsed;
          if (e >= t.step || (e >= t.minStep && step.received - startBytes >= NntpTuner.maxStepBytes) || step.alive == 0) break;
        }
        clock.stop();
        if (!_cancelled) {
          final seconds = clock.elapsedMicroseconds / 1e6;
          final bytes = step.received - startBytes;
          bps = seconds > 0 ? bytes / seconds : 0;
          if (step.answered >= NntpTuner.missingSample && step.missing * 2 > step.answered) {
            _stepFailure = TuneFailure.missingArticles;
          } else if (bytes <= 0 || seconds <= 0) {
            _stepFailure = TuneFailure.tooSlow;
          } else {
            reading = TuneReading(port: port, tls: tls, connections: sessions.length, mbps: bytes * 8 / 1e6 / seconds);
            _readings.add(reading);
            _report(phase, n, port: port, tls: tls);
          }
        }
      }
    } finally {
      final stoppedBefore = _cancelled;
      final budget = stoppedBefore
          ? t.minDrainMs
          : NntpTuner.drainBudgetMs(sessions.length, depth, step.received / max(1, step.bodies), bps, minMs: t.minDrainMs, maxMs: t.maxDrainMs);
      final (spent, clean) = await step.end(Duration(milliseconds: budget), stoppedBefore ? null : cancel);
      _downloaded += step.received;
      final rest = clean ? t.settle - spent : t.settle;
      await _sleep(rest);
    }
    _checkCancel();
    return reading;
  }
}

class _Step {
  _Step(this.sessions, this.depth, this.next, this.readTimeout);
  final List<NntpSession> sessions;
  final int depth;
  final String Function() next;
  final Duration readTimeout;

  int received = 0, bodies = 0, answered = 0, missing = 0, alive = 0;
  bool _ending = false;
  final _workers = <Future<void>>[];

  void start() {
    for (final s in sessions) {
      s.readTimeout = readTimeout;
      alive++;
      _workers.add(_work(s).whenComplete(() => alive--));
    }
  }

  Future<void> _work(NntpSession s) async {
    var quitting = false;
    try {
      s.sendAll([for (var i = 0; i < depth; i++) 'BODY <${next()}>']);
      while (true) {
        final line = await s.line();
        answered++;
        final code = line.length >= 3 ? int.tryParse(line.substring(0, 3)) : null;
        if (code == 222) {
          await s.drainBody(onBytes: (n) => received += n);
          bodies++;
        } else if (code == 430 || code == 423) {
          missing++;
        } else {
          return;
        }
        if (quitting) continue;
        if (_ending) {
          s.send('QUIT');
          quitting = true;
        } else {
          s.send('BODY <${next()}>');
        }
      }
    } catch (_) {
    }
  }

  Future<(Duration, bool)> end(Duration budget, TuneCancel? cancel) async {
    _ending = true;
    final clock = Stopwatch()..start();
    var clean = false;
    final waited = Completer<void>();
    void stop() {
      if (!waited.isCompleted) waited.complete();
    }

    final timer = Timer(budget, stop);
    unawaited(Future.wait(_workers).then((_) {
      if (!waited.isCompleted) clean = true;
      stop();
    }));
    if (cancel != null) unawaited(cancel.whenCancelled.then((_) => stop()));
    await waited.future;
    timer.cancel();
    final spent = clock.elapsed;
    for (final s in sessions) {
      s.close();
    }
    await Future.wait([for (final w in _workers) w.timeout(const Duration(seconds: 1), onTimeout: () {})]);
    return (spent, clean);
  }
}
