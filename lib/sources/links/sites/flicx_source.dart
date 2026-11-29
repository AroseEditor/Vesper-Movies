import 'package:dio/dio.dart';

import '../../../models/provider_kind.dart';
import '../../../models/release.dart';
import '../link_source.dart';
import '../web.dart';

const _base = 'https://fli.cx';
const _probeTimeout = Duration(seconds: 4);
const _streamHeaders = {'Referer': '$_base/', 'Origin': _base, 'User-Agent': webUserAgent};

String? _quality(Object? raw) {
  if (raw is! String) return null;
  final value = raw.trim().toLowerCase();
  if (value == '4k' || value == 'uhd') return '2160p';
  return RegExp(r'^\d{3,4}p$').hasMatch(value) ? value : null;
}

class _Candidate {
  const _Candidate({
    required this.url,
    required this.name,
    required this.dedicated,
    required this.quality,
  });

  final String url;
  final String name;
  final bool dedicated;
  final String? quality;
}

class FliCxSource extends LinkSource {
  FliCxSource(super.web);

  @override
  ProviderKind get kind => ProviderKind.fliCx;

  @override
  Future<List<Release>> find(LinkQuery query, {CancelToken? cancel}) async {
    final imdbId = query.imdbId;
    if (imdbId == null || imdbId.isEmpty || query.isEpisode) return const [];

    final data = await web.json('$_base/api/sources/$imdbId', referer: '$_base/', cancel: cancel);
    if (data is! Map) return const [];
    final sources = data['sources'];
    if (sources is! List) return const [];

    final candidates = <_Candidate>[];
    for (final entry in sources) {
      if (entry is! Map || entry['has'] != true || entry['kind'] != 'hls') continue;
      final src = '${entry['src'] ?? ''}';
      if (src.isEmpty) continue;
      candidates.add(
        _Candidate(
          url: src.startsWith('http') ? src : '$_base$src',
          name: '${entry['name'] ?? 'Flicx'}',
          dedicated: entry['group'] == 'dedicated',
          quality: _quality(entry['quality']),
        ),
      );
    }

    final alive = await Future.wait([
      for (final candidate in candidates)
        candidate.dedicated ? Future.value(true) : _probe(candidate.url, cancel),
    ]);

    final releases = <Release>[];
    for (var i = 0; i < candidates.length; i++) {
      if (!alive[i]) continue;
      final candidate = candidates[i];
      releases.add(
        Release(
          kind: kind,
          filename: candidate.dedicated ? 'Flicx ${candidate.name}' : 'Flicx · ${candidate.name}',
          quality: candidate.quality,
          mirrors: [
            SourceMirror(
              label: candidate.name,
              url: candidate.url,
              headers: _streamHeaders,
              directFile: true,
            ),
          ],
        ),
      );
    }
    return releases;
  }

  Future<bool> _probe(String url, CancelToken? cancel) async {
    try {
      final response = await web
          .raw(url, headers: const {'Referer': '$_base/', 'Range': 'bytes=0-512'}, cancel: cancel)
          .timeout(_probeTimeout);
      final status = response.statusCode ?? 0;
      return status >= 200 && status < 400;
    } on Object {
      return false;
    }
  }
}
