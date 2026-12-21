
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../models/manga/manga.dart';
import '../../../models/manga/manga_chapter.dart';
import 'manga_site.dart';
import 'site_list.dart';

abstract final class SiteComics {
  static List<Manga> _noted(MangaSite s, List<Manga> l) {
    for (final m in l) {
      MangaSites.notePicture(m.coverNormal ?? '', s);
    }
    return l;
  }

  static const _width = 10;
  static int _running = 0;
  static final _queue = <Completer<void>>[];

  static Future<T> _inTurn<T>(Future<T> Function() job) async {
    if (_running >= _width) {
      final c = Completer<void>();
      _queue.add(c);
      await c.future;
    }
    _running++;
    try {
      return await job();
    } finally {
      _running--;
      if (_queue.isNotEmpty) _queue.removeAt(0).complete();
    }
  }

  static Future<List<Manga>> page(MangaSite s, String list, {int page = 1}) => _inTurn(() async => _noted(s, await s.list(list, page)));

  static Future<List<Manga>> search(MangaSite s, String query, {int page = 1}) => _inTurn(() async => _noted(s, await s.search(query, page)));

  static final _seriesCache = <String, Future<({Manga manga, List<MangaChapter> chapters})>>{};

  static Future<({Manga manga, List<MangaChapter> chapters})> series(Manga m) {
    final f = _seriesCache[m.id] ??= _load(m);
    f.then((_) {}, onError: (Object _) {
      if (_seriesCache[m.id] == f) _seriesCache.remove(m.id);
    });
    return f;
  }

  static Future<({Manga manga, List<MangaChapter> chapters})> _load(Manga m) async {
    final at = MangaSites.resolve(m.id);
    if (at == null) throw StateError("Vesper Movies doesn't have this series' site any more");
    final x = await at.site.series(m);
    MangaSites.notePicture(x.manga.coverNormal ?? '', at.site);
    MangaSites.notePicture(m.coverNormal ?? '', at.site);
    return x;
  }

  static Future<List<String>> pages(MangaChapter c) async {
    final at = MangaSites.resolve(c.id);
    if (at == null || !at.own.startsWith('ch:')) throw StateError("Vesper Movies doesn't have this chapter's site any more");
    final l = await at.site.pages(at.own.substring(3));
    for (final u in l) {
      MangaSites.notePicture(u, at.site);
    }
    return l;
  }

  @visibleForTesting
  static void debugReset() => _seriesCache.clear();
}
