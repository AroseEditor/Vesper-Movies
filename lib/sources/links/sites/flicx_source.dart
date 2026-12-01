import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../../models/provider_kind.dart';
import '../../../models/release.dart';
import '../../cloudflare/cf_browser_proxy.dart';
import '../link_source.dart';
import '../web.dart';

const _base = 'https://fli.cx';
const _probeTimeout = Duration(milliseconds: 1200);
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
    if (imdbId == null || imdbId.isEmpty) return const [];

    final cookieFuture = CfBrowserProxy.instance.clearanceCookieHeader(_base, 'fli.cx');

    final path = query.isEpisode
        ? '$_base/api/sources/$imdbId?s=${query.season}&e=${query.episode}'
        : '$_base/api/sources/$imdbId';
    Object? data;
    try {
      data = await web.json(path, referer: '$_base/', cancel: cancel);
    } on Object catch (error) {
      debugPrint('flicx fetch failed for $path: $error, retrying once');
      await Future<void>.delayed(const Duration(milliseconds: 400));
      try {
        data = await web.json(path, referer: '$_base/', cancel: cancel);
      } on Object catch (retryError) {
        debugPrint('flicx retry failed for $path: $retryError');
        rethrow;
      }
    }
    debugPrint('flicx path=$path dataType=${data.runtimeType}');
    if (data is! Map) return const [];
    final sources = data['sources'];
    debugPrint('flicx sources=${sources is List ? sources.length : sources}');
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

    final cookie = await cookieFuture.timeout(const Duration(seconds: 6), onTimeout: () => null);
    final streamHeaders = cookie == null ? _streamHeaders : {..._streamHeaders, 'Cookie': cookie};

    final alive = await Future.wait([
      for (final candidate in candidates)
        candidate.dedicated ? Future.value(true) : _probe(candidate.url, cancel, cookie),
    ]);
    debugPrint('flicx alive=${alive.where((a) => a).length}/${alive.length}');

    final releases = <Release>[];
    for (var i = 0; i < candidates.length; i++) {
      if (!alive[i]) continue;
      final candidate = candidates[i];
      releases.add(
        Release(
          kind: kind,
          filename: candidate.dedicated ? 'Flicx ${candidate.name}' : 'Flicx · ${candidate.name}',
          quality: candidate.quality,
          dedicated: candidate.dedicated,
          mirrors: [
            SourceMirror(
              label: candidate.name,
              url: candidate.url,
              headers: streamHeaders,
              directFile: true,
            ),
          ],
        ),
      );
    }
    return releases;
  }

  Future<bool> _probe(String url, CancelToken? cancel, String? cookie) async {
    try {
      final response = await web
          .raw(
            url,
            headers: {'Referer': '$_base/', 'Range': 'bytes=0-512', 'Cookie': ?cookie},
            cancel: cancel,
          )
          .timeout(_probeTimeout);
      final status = response.statusCode ?? 0;
      final body = (response.data ?? '').trimLeft();
      if (status >= 200 && status < 400 && body.startsWith('#EXTM3U')) return true;
    } on Object {
      // fall through to the browser-backed retry below
    }

    final viaBrowser = await CfBrowserProxy.instance.fetchText(_base, url);
    return viaBrowser != null && viaBrowser.trimLeft().startsWith('#EXTM3U');
  }
}
