
import '../../models/manga/manga.dart';
import '../../models/manga/manga_chapter.dart';
import '../downloads/downloads.dart';
import 'manga_library.dart' show ChapterLabel, MangaArt, readingOrder;

Future<int> downloadChapters(Manga m, List<MangaChapter> chapters) => Downloads.instance.addAll([
      for (final c in chapters)
        DownloadRequest(
          title: m.title,
          kind: DownloadKind.manga,
          url: c.id,
          detail: [c.label, ?c.subtitle].join(' · '),
          poster: m.cover,
          meta: {
            'series': {'id': m.id, 'title': m.title, 'url': m.url, 'cover': ?m.cover, 'type': ?m.type},
            'chapter': {'id': c.id, 'name': c.rawName, 'url': c.url, 'number': ?c.number, 'title': ?c.name},
          },
        ),
    ]);

Map<String, List<DownloadItem>> savedSeries() {
  final out = <String, List<DownloadItem>>{};
  for (final d in Downloads.instance.items) {
    if (d.kind != DownloadKind.manga) continue;
    final s = d.meta['series'];
    out.putIfAbsent(s is Map ? '${s['id']}' : d.title, () => []).add(d);
  }
  for (final e in out.entries) {
    final chapters = [for (final d in e.value) chapterOf(d)];
    final order = readingOrder(chapters);
    e.value.sort((a, b) => order.indexWhere((c) => c.id == a.url).compareTo(order.indexWhere((c) => c.id == b.url)));
  }
  return out;
}

Manga seriesOf(DownloadItem d) {
  final s = d.meta['series'] is Map ? d.meta['series'] as Map : const {};
  final cover = s['cover'] as String? ?? d.poster;
  return Manga(
    id: '${s['id'] ?? d.url}',
    title: '${s['title'] ?? d.title}',
    url: '${s['url'] ?? ''}',
    coverNormal: cover,
    coverSmall: cover,
    type: s['type'] as String?,
  );
}

MangaChapter chapterOf(DownloadItem d) {
  final c = d.meta['chapter'] is Map ? d.meta['chapter'] as Map : const {};
  return MangaChapter(
    id: d.url,
    rawName: '${c['name'] ?? d.detail}',
    url: '${c['url'] ?? ''}',
    number: (c['number'] as num?)?.toDouble(),
    name: c['title'] as String?,
  );
}
