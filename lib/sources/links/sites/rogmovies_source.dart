import 'package:dio/dio.dart';
import 'package:html/dom.dart';

import '../../../models/provider_kind.dart';
import '../../../models/release.dart';
import '../link_source.dart';
import '../site_domains.dart';
import '../web.dart';

class RogMoviesSource extends LinkSource {
  RogMoviesSource(super.web);

  @override
  ProviderKind get kind => ProviderKind.rogmovies;

  String get _base => SiteDomains.of('rogmovies');

  static final _label = RegExp(r'G-Direct|V-Cloud|V-Drive|Single|Episode', caseSensitive: false);

  @override
  Future<List<Release>> find(LinkQuery query, {CancelToken? cancel}) async {
    final imdb = query.imdbId;
    var hits = imdb == null
        ? const []
        : [
            for (final hit in await _search(imdb, cancel))
              if (hit is Map &&
                  hit['document'] is Map &&
                  '${(hit['document'] as Map)['imdb_id']}' == imdb)
                hit,
          ];
    if (hits.isEmpty) {
      hits = [
        for (final hit in await _search(query.title, cancel))
          if (hit is Map &&
              hit['document'] is Map &&
              strictTitle(
                query.title,
                cleanText('${(hit['document'] as Map)['post_title'] ?? ''}'),
                year: query.isEpisode ? null : query.year,
              ))
            hit,
      ];
    }

    final perHit = await Future.wait([
      for (final hit in hits.take(4)) _fromHit(hit, imdb, query, cancel),
    ]);
    return dedupeReleases(perHit.expand((r) => r).toList());
  }

  Future<List<Release>> _fromHit(
    dynamic hit,
    String? imdb,
    LinkQuery query,
    CancelToken? cancel,
  ) async {
    if (hit is! Map || hit['document'] is! Map) return const [];
    final document = hit['document'] as Map;
    final permalink = '${document['permalink'] ?? ''}';
    final listed = '${document['imdb_id'] ?? ''}';
    if (permalink.isEmpty || (imdb != null && listed.isNotEmpty && listed != imdb)) return const [];
    try {
      final page = await web.get(absoluteUrl(permalink, _base), cancel: cancel);
      final onPage = RegExp(r'imdb\.com/title/(tt\d+)').firstMatch(page.body)?.group(1);
      if (imdb != null && onPage != null && onPage != imdb) return const [];
      return query.isEpisode
          ? await _episode(page.document, query, cancel)
          : _movie(page.document, query);
    } on Object {
      return const [];
    }
  }

  Future<List<dynamic>> _search(String term, CancelToken? cancel) async {
    final data = await web.json(
      '$_base/ts-search.php?q=${Uri.encodeQueryComponent(term)}&page=1',
      cancel: cancel,
    );
    final hits = data is Map ? data['hits'] : null;
    return hits is List ? hits : const [];
  }

  List<Release> _movie(Document document, LinkQuery query) {
    final releases = <Release>[];
    for (final heading in document.querySelectorAll('h3, h4, h5')) {
      final label = cleanText(heading.text);
      if (!RegExp(r'\d{3,4}p', caseSensitive: false).hasMatch(label)) continue;
      for (final anchor in heading.nextElementSibling?.querySelectorAll('a') ?? const <Element>[]) {
        final href = anchor.attributes['href'] ?? '';
        if (!href.startsWith('http') || !_label.hasMatch(anchor.text)) continue;
        releases.add(release(label, href, query: query, referer: '$_base/'));
      }
    }
    return releases;
  }

  Future<List<Release>> _episode(Document document, LinkQuery query, CancelToken? cancel) async {
    final seasonTag = RegExp(
      'Season\\s*0*${query.season}\\b|S${episodeSlug(query.season)}\\b',
      caseSensitive: false,
    );
    final jobs = <Future<List<Release>>>[];
    for (final heading in document.querySelectorAll('h3, h4, h5')) {
      final label = cleanText(heading.text);
      if (!seasonTag.hasMatch(label)) continue;
      for (final anchor in heading.nextElementSibling?.querySelectorAll('a') ?? const <Element>[]) {
        if (!_label.hasMatch(anchor.text)) continue;
        final href = anchor.attributes['href'];
        if (href == null || !href.startsWith('http')) continue;
        jobs.add(_episodeLink(href, label, query, cancel));
      }
    }
    final results = await Future.wait(jobs);
    return results.expand((r) => r).toList();
  }

  Future<List<Release>> _episodeLink(
    String href,
    String label,
    LinkQuery query,
    CancelToken? cancel,
  ) async {
    final releases = <Release>[];
    try {
      final list = await web.get(href, cancel: cancel);
      for (final entry in list.document.querySelectorAll('h4')) {
        final entryText = entry.text;
        if (!entryText.contains('Episode') ||
            !RegExp('\\b0*${query.episode}\\b').hasMatch(entryText)) {
          continue;
        }
        for (final link in entry.nextElementSibling?.querySelectorAll('a') ?? const <Element>[]) {
          final target = link.attributes['href'] ?? '';
          if (target.startsWith('http') && isHostLink(target)) {
            releases.add(release(label, target, query: query, referer: '$_base/'));
          }
        }
      }
    } on Object {
      return releases;
    }
    return releases;
  }
}
