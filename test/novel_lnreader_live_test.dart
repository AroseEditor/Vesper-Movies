
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/sources/plugins/js_plugins.dart';

const _index = 'https://raw.githubusercontent.com/LNReader/lnreader-plugins/plugins/v3.0.0/.dist/plugins.min.json';

Future<String> _get(String url) async {
  final c = HttpClient()..userAgent = 'Mozilla/5.0';
  try {
    final req = await c.getUrl(Uri.parse(url.replaceAll('[', '%5B').replaceAll(']', '%5D'))).timeout(const Duration(seconds: 60));
    final res = await req.close().timeout(const Duration(seconds: 60));
    if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
    return await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 60));
  } finally {
    c.close(force: true);
  }
}

class _Run {
  _Run(this.id, this.lang);
  final String id, lang;
  String step = 'load', error = '';
  int popular = 0, found = 0, chapters = 0, chapterChars = 0;
  bool get ok => step == 'done';
}

void main() {
  final live = Platform.environment['VYSE_LIVE_NOVELS'] == '1';

  test('LNReader plugins work end to end', () async {
    final runtime = '${File('assets/plugins/vega_runtime.js').readAsStringSync()}\n'
        '${File(Platform.environment['VYSE_LIVE_NOVELS_RUNTIME'] ?? 'assets/plugins/novel_runtime.js').readAsStringSync()}\n';
    final only = (Platform.environment['VYSE_LIVE_NOVELS_ONLY'] ?? '').split(',').where((s) => s.isNotEmpty).toSet();
    final lang = Platform.environment['VYSE_LIVE_NOVELS_LANG'];
    final list = [
      for (final p in jsonDecode(await _get(_index)) as List)
        if ((only.isEmpty || only.contains(p['id'])) && (lang == null || p['lang'] == lang)) p as Map,
    ];

    Future<_Run> one(Map p) async {
      final r = _Run('${p['id']}', '${p['lang']}');
      final storage = <String, String>{};
      Future<Object?> ask(String script, String entry, Map<String, Object?> q) async {
        final copy = Map.of(storage);
        final res = await Isolate.run(() => executeScriptForTest(script, q, '', entry: entry, storage: copy))
            .timeout(const Duration(seconds: 90));
        final st = res['storage'];
        if (st is Map) storage..clear()..addAll({for (final e in st.entries) '${e.key}': '${e.value}'});
        if (res['error'] != null) throw StateError('${res['error']}'.split('\n').first);
        return res['value'];
      }

      try {
        final script = runtime + await _get('${p['url']}');
        r.step = 'popular';
        final pop = ((await ask(script, '__novelPopular', {'page': 1}) as Map)['items'] as List).cast<Map>();
        r.popular = pop.length;
        if (pop.isEmpty) throw StateError('no novels');
        final first = pop.first;
        r.step = 'search';
        final words = '${first['name']}'.split(RegExp(r'\s+')).take(3).join(' ');
        final found = ((await ask(script, '__novelSearch', {'query': words, 'page': 1}) as Map)['items'] as List);
        r.found = found.length;
        r.step = 'novel';
        final det = await ask(script, '__novelDetails', {'path': first['path']}) as Map;
        var chapters = (det['chapters'] as List).cast<Map>();
        if (chapters.isEmpty && det['totalPages'] is int) {
          final page = await ask(script, '__novelPage', {'path': first['path'], 'page': '1'}) as Map;
          chapters = (page['chapters'] as List).cast<Map>();
        }
        r.chapters = chapters.length;
        if (chapters.isEmpty) throw StateError('no chapters');
        r.step = 'chapter';
        final ch = await ask(script, '__novelChapter', {'path': chapters.first['path']}) as Map;
        final html = '${ch['html']}';
        r.chapterChars = html.replaceAll(RegExp(r'<[^>]+>'), '').trim().length;
        if (r.chapterChars < 200 && !html.contains('<img')) throw StateError('chapter has ${r.chapterChars} characters of text');
        r.step = 'done';
      } catch (e) {
        r.error = '$e'.replaceAll(RegExp(r'\s+'), ' ');
        if (r.error.length > 160) r.error = r.error.substring(0, 160);
      }
      return r;
    }

    final runs = <_Run>[];
    var next = 0;
    Future<void> worker() async {
      while (next < list.length) {
        final r = await one(list[next++]);
        runs.add(r);
        // ignore: avoid_print
        print('RESULT\t${r.id}\t${r.lang}\t${r.step}\t${r.popular}\t${r.found}\t${r.chapters}\t${r.chapterChars}\t${r.error}');
      }
    }

    await Future.wait([for (var i = 0; i < 12; i++) worker()]);
    runs.sort((a, b) => list.indexWhere((p) => p['id'] == a.id).compareTo(list.indexWhere((p) => p['id'] == b.id)));

    final out = StringBuffer('id\tlang\tstep\tpopular\tfound\tchapters\tchapterChars\terror\n');
    for (final r in runs) {
      out.writeln('${r.id}\t${r.lang}\t${r.step}\t${r.popular}\t${r.found}\t${r.chapters}\t${r.chapterChars}\t${r.error}');
    }
    Directory('build').createSync(recursive: true);
    File('build/novel_live.tsv').writeAsStringSync(out.toString());
    final byStep = <String, int>{};
    for (final r in runs) {
      byStep[r.step] = (byStep[r.step] ?? 0) + 1;
    }
    // ignore: avoid_print
    print('${runs.where((r) => r.ok).length} of ${runs.length} plugins work end to end; stopped at: $byStep');
  }, skip: live ? false : 'live: set VYSE_LIVE_NOVELS=1', timeout: const Timeout(Duration(minutes: 60)));
}
