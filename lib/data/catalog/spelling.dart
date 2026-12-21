import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../net.dart' show netClient;
import 'tmdb.dart';

abstract final class Spelling {
  @visibleForTesting
  static http.Client? client;
  static http.Client get _http => client ?? netClient;

  static const wait = Duration(milliseconds: 2500);

  static const _agent = {'User-Agent': 'Vesper Movies (search spelling)', 'Accept': 'application/json'};

  static final _known = <String, Future<List<String>>>{};

  static Future<List<String>> suggest(String query) {
    final q = query.trim();
    if (norm(q).length < 3) return Future.value(const []);
    return _known[q.toLowerCase()] ??= _suggest(q).then((l) => l, onError: (Object _) => const <String>[]);
  }

  static Future<List<String>> _suggest(String q) async {
    final heard = await Future.wait([_google(q), _wikipedia(q)]);
    var found = rank(q, [...heard[0], ...heard[1]]);
    if (found.isEmpty && heard[0].isEmpty && heard[1].isEmpty) found = rank(q, await _duckDuckGo(q));
    return found;
  }

  static List<String> rank(String query, Iterable<String> suggestions) {
    final nq = norm(query);
    final most = allowed(nq);
    final seen = <String>{};
    final kept = <(String, int, int)>[];
    var i = 0;
    for (final s in suggestions) {
      final t = s.trim();
      final n = norm(t);
      i++;
      if (n.isEmpty || n.startsWith(nq) || !seen.add(n)) continue;
      final d = distance(nq, n);
      if (d <= most) kept.add((t, d, i));
    }
    kept.sort((a, b) => a.$2 != b.$2 ? a.$2.compareTo(b.$2) : a.$3.compareTo(b.$3));
    return [for (final k in kept.take(3)) k.$1];
  }

  static int allowed(String normalized) => (normalized.length / 4).ceil().clamp(1, 4);

  static String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

  static int distance(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;
    var before = List<int>.filled(b.length + 1, 0);
    var prev = List<int>.generate(b.length + 1, (j) => j);
    var cur = List<int>.filled(b.length + 1, 0);
    for (var i = 1; i <= a.length; i++) {
      cur[0] = i;
      for (var j = 1; j <= b.length; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        var v = math.min(math.min(prev[j] + 1, cur[j - 1] + 1), prev[j - 1] + cost);
        if (i > 1 && j > 1 && a.codeUnitAt(i - 1) == b.codeUnitAt(j - 2) && a.codeUnitAt(i - 2) == b.codeUnitAt(j - 1)) {
          v = math.min(v, before[j - 2] + 1);
        }
        cur[j] = v;
      }
      final spare = before;
      before = prev;
      prev = cur;
      cur = spare;
    }
    return prev[b.length];
  }

  static Future<List<String>> _list(Uri uri, List<String> Function(Object? json) read) async {
    try {
      final res = await _http.get(uri, headers: _agent).timeout(wait);
      if (res.statusCode != 200) return const [];
      return read(jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true)));
    } catch (_) {
      return const [];
    }
  }

  static List<String> _strings(Object? v) => v is List ? [for (final s in v) if (s is String) s] : const [];

  static Future<List<String>> _google(String q) => _list(
    Uri.https('suggestqueries.google.com', '/complete/search', {'client': 'firefox', 'hl': 'en', 'ie': 'utf-8', 'oe': 'utf-8', 'q': q}),
    (j) => j is List && j.length > 1 ? _strings(j[1]) : const [],
  );

  static Future<List<String>> _wikipedia(String q) => _list(
    Uri.https('en.wikipedia.org', '/w/api.php', {
      'action': 'query',
      'list': 'search',
      'srsearch': q,
      'srinfo': 'suggestion',
      'srprop': '',
      'srlimit': '1',
      'format': 'json',
    }),
    (j) {
      if (j is! Map) return const [];
      final info = (j['query'] as Map?)?['searchinfo'];
      final s = info is Map ? info['suggestion'] : null;
      return s is String && s.isNotEmpty ? [s] : const [];
    },
  );

  static Future<List<String>> _duckDuckGo(String q) => _list(
    Uri.https('duckduckgo.com', '/ac/', {'type': 'list', 'q': q}),
    (j) => j is List && j.length > 1 ? _strings(j[1]) : const [],
  );

  static Future<String?> fromTmdb(String query) async {
    final q = query.trim();
    final words = q.split(RegExp(r'\s+'));
    final nq = norm(q);
    final most = allowed(nq);
    for (final cut in const [2, 3, 4]) {
      final last = words.last;
      if (last.length - cut < 3) break;
      final shorter = [...words.take(words.length - 1), last.substring(0, last.length - cut)].join(' ');
      try {
        final found = await Tmdb.list('/search/multi', query: {'query': shorter, 'include_adult': 'false'}).timeout(wait);
        final close = [
          for (final m in found)
            if (distance(nq, norm(m.title)) <= most) m,
        ]..sort((a, b) => b.voteCount.compareTo(a.voteCount));
        if (close.isNotEmpty) return close.first.title;
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  @visibleForTesting
  static void debugReset() {
    _known.clear();
    client = null;
  }
}
