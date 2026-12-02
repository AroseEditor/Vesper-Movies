import 'dart:convert';

import 'package:dio/dio.dart';

import '../../../core/errors.dart';
import '../../../models/provider_kind.dart';
import '../../../models/release.dart';
import '../gofile_links_store.dart';
import '../link_source.dart';
import '../release_tags.dart';

const _websiteToken = '5f17cc12be3ac27e1d31be782c8d0fd46f7092fc74ec862efb570657eec3a697';

class GofileSource extends LinkSource {
  GofileSource(super.web);

  @override
  ProviderKind get kind => ProviderKind.gofile;

  @override
  Future<List<Release>> find(LinkQuery query, {CancelToken? cancel}) async {
    final key = gofileKeyFor(imdbId: query.imdbId, title: query.title);
    final codes = await GofileLinksStore.instance.codesFor(key);
    if (codes.isEmpty) return const [];

    final releases = <Release>[];
    for (final code in codes) {
      try {
        releases.addAll(await _filesFor(code, query, cancel));
      } on Object {
        continue;
      }
    }
    return releases;
  }

  Future<List<Release>> _filesFor(String code, LinkQuery query, CancelToken? cancel) async {
    final token = await _guestToken(cancel);
    final url =
        'https://api.gofile.io/contents/$code'
        '?page=1&pageSize=100&sortField=name&sortDirection=1';
    final body = await web.json(
      url,
      headers: {
        'Authorization': 'Bearer $token',
        'X-Website-Token': _websiteToken,
        'X-BL': 'en-US',
      },
      cancel: cancel,
    );
    final data = (body is Map ? body['data'] : null) as Map?;
    final childrenRaw = data?['children'];
    final children = childrenRaw is Map ? childrenRaw.values : const [];

    final releases = <Release>[];
    for (final child in children) {
      if (child is! Map || child['type'] != 'file') continue;
      final name = child['name'] as String? ?? '';
      if (name.isEmpty) continue;
      if (query.isEpisode && !_matchesEpisode(name, query.season, query.episode)) continue;
      final link = child['link'] as String?;
      if (link == null || link.isEmpty) continue;

      final tags = parseReleaseTags(name);
      releases.add(
        Release(
          kind: kind,
          filename: name,
          quality: tags.quality,
          codec: tags.codec,
          language: tags.language,
          rip: tags.rip,
          sizeBytes: (child['size'] as num?)?.toInt(),
          season: query.isEpisode ? query.season : null,
          episode: query.isEpisode ? query.episode : null,
          mirrors: [SourceMirror(label: 'Gofile', url: link, directFile: true)],
        ),
      );
    }
    return releases;
  }

  Future<String> _guestToken(CancelToken? cancel) async {
    final response = await web.raw(
      'https://api.gofile.io/accounts',
      method: 'POST',
      cancel: cancel,
    );
    final decoded = jsonDecode(response.data ?? '{}');
    final token = decoded is Map ? ((decoded['data'] as Map?)?['token'] as String?) : null;
    if (token == null || token.isEmpty) throw const Unavailable();
    return token;
  }

  bool _matchesEpisode(String name, int season, int episode) {
    final match = RegExp(
      r'season\D{0,3}(\d{1,2}).{0,12}episode\D{0,3}(\d{1,3})',
      caseSensitive: false,
    ).firstMatch(name);
    if (match == null) return false;
    final foundSeason = int.tryParse(match.group(1) ?? '');
    final foundEpisode = int.tryParse(match.group(2) ?? '');
    return foundSeason == season && foundEpisode == episode;
  }
}
