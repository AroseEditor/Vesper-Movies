import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/merge/cross_source_merge.dart';
import 'package:vyse_tv/data/profiles/profiles.dart';
import 'package:vyse_tv/models/manga/manga.dart';
import 'package:vyse_tv/models/manga/manga_chapter.dart';
import 'package:vyse_tv/models/novel/novel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('normalizeTitleKey and titlesMatch canonicalize variant titles cleanly', () {
    expect(normalizeTitleKey('Shadow Slave (Web Novel)'), 'shadowslave');
    expect(normalizeTitleKey('The Shadow Slave [LN]'), 'shadowslave');
    expect(titlesMatch('Solo Leveling (Light Novel)', 'solo-leveling!'), isTrue);
    expect(titlesMatch('Overlord', 'Overgeared'), isFalse);
  });

  test('mergeByTitle groups duplicate titles across sources and prefers non-empty cover', () {
    const n1 = Novel(
      id: 'nl:a:src1:/1',
      title: 'Shadow Slave (Web Novel)',
      path: '/1',
      sourceRepo: 'https://r',
      sourcePluginId: 'src1',
      sourceName: 'Source One',
      cover: '',
    );
    const n2 = Novel(
      id: 'nl:a:src2:/2',
      title: 'Shadow Slave',
      path: '/2',
      sourceRepo: 'https://r',
      sourcePluginId: 'src2',
      sourceName: 'Source Two',
      cover: 'https://img.example.com/ss.jpg',
    );
    const n3 = Novel(
      id: 'nl:a:src1:/3',
      title: 'Lord of the Mysteries',
      path: '/3',
      sourceRepo: 'https://r',
      sourcePluginId: 'src1',
      sourceName: 'Source One',
      cover: 'https://img.example.com/lotm.jpg',
    );

    final merged = mergeByTitle<Novel>(
      items: const [n1, n2, n3],
      titleOf: (n) => n.title,
      idOf: (n) => n.id,
      coverOf: (n) => n.cover,
      sourceKeyOf: (n) => '${n.sourceRepo}|${n.sourcePluginId}',
    );

    expect(merged, hasLength(2));
    expect(merged.first.primary.id, n2.id);
    expect(merged.first.alternates.map((a) => a.id), [n1.id]);
    expect(merged.first.sourceCount, 2);
  });

  test('MergedNovelLinks & MergedMangaLinks persist, sync, and align chapters across mirrors', () async {
    SharedPreferences.setMockInitialValues({});
    await MergedNovelLinks.reload();
    await MergedMangaLinks.reload();

    const pNovel = Novel(
      id: 'nl:r:novelfire:/ss',
      title: 'Shadow Slave',
      path: '/ss',
      sourceRepo: 'https://r',
      sourcePluginId: 'novelfire',
      sourceName: 'Novel Fire',
    );
    const mNovel = Novel(
      id: 'nl:r:novelbin:/ss',
      title: 'Shadow Slave',
      path: '/ss',
      sourceRepo: 'https://r',
      sourcePluginId: 'novelbin',
      sourceName: 'Novel Bin',
    );

    await MergedNovelLinks.mergeAutoMirrors(pNovel.id, const [mNovel]);
    expect(MergedNovelLinks.linksFor(pNovel.id), hasLength(1));

    final snap = await MergedNovelLinks.syncSnapshot();
    expect(snap.keys, contains(pNovel.id));
    await MergedNovelLinks.syncApply(pNovel.id, null);
    expect(MergedNovelLinks.linksFor(pNovel.id), isEmpty);

    const pManga = Manga(id: 'op1', title: 'One Piece', url: '/op1');
    const mManga = Manga(id: 'ms:mangadex.org:op', title: 'One Piece', url: '/op');
    await MergedMangaLinks.addLink(pManga.id, mManga);
    expect(MergedMangaLinks.linksFor(pManga.id), hasLength(1));

    final alignedNovelIdx = bestMatchingNovelChapterIndex(
      const [
        NovelChapter(name: 'Prologue', path: '/0', chapterNumber: 0),
        NovelChapter(name: 'Ch. 45 - Trial', path: '/45', chapterNumber: 45),
      ],
      previousName: 'Chapter 45: First Nightmare',
    );
    expect(alignedNovelIdx, 1);

    final alignedMangaIdx = bestMatchingMangaChapterIndex(
      [
        MangaChapter.fromRaw('c1', 'Chapter 1', '/1'),
        MangaChapter.fromRaw('c102', 'Chapter 102 - Encounter', '/102'),
      ],
      previousLabel: 'Ch. 102',
    );
    expect(alignedMangaIdx, 1);

    expect(Profiles.mine('novel.merged'), isTrue);
    expect(Profiles.mine('manga.merged'), isTrue);
  });
}
