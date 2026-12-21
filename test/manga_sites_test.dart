import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/manga/sites/madara.dart';
import 'package:vyse_tv/data/manga/sites/manga_site.dart';
import 'package:vyse_tv/data/manga/sites/site_list.dart';
import 'package:vyse_tv/data/net.dart';

bool isPicture(List<int> b) {
  if (b.length < 12) return false;
  if (b[0] == 0xFF && b[1] == 0xD8) return true;
  if (b[0] == 0x89 && b[1] == 0x50) return true;
  if (b[0] == 0x47 && b[1] == 0x49) return true;
  if (b[0] == 0x52 && b[1] == 0x49 && b[8] == 0x57 && b[9] == 0x45) return true;
  return b[4] == 0x66 && b[5] == 0x74 && b[6] == 0x79 && b[7] == 0x70;
}

void main() {
  SharedPreferences.setMockInitialValues({});

  test('chapter numbers from titles and links', () {
    expect(chapterNumberOf('Chapter 12'), 12);
    expect(chapterNumberOf('Bölüm 3.5'), 3.5);
    expect(chapterNumberOf('Capítulo 40 - La puerta'), 40);
    expect(chapterNumberOf('Ch. 101'), 101);
    expect(chapterNumberOf('117'), 117);
    expect(chapterNumberOf('Oneshot', 'https://x.test/manga/a/chapter-7/'), 7);
    expect(chapterNumberOf('Special'), isNull);
  });

  test("Madara's protected pages open with the page's nonce", () {
    const nonce = 'a1b2c3';
    final salt = Uint8List.fromList(List.generate(8, (i) => i * 7 + 1));
    final plain = utf8.encode(json.encode(json.encode(['https://cdn.test/1.jpg', 'https://cdn.test/zannouncement-urgent.jpg', 'https://cdn.test/2.jpg'])));
    final derived = <int>[];
    var prev = <int>[];
    while (derived.length < 48) {
      prev = md5.convert([...prev, ...utf8.encode(nonce), ...salt]).bytes;
      derived.addAll(prev);
    }
    final c = PaddedBlockCipherImpl(PKCS7Padding(), CBCBlockCipher(AESEngine()))
      ..init(true, PaddedBlockCipherParameters(ParametersWithIV(KeyParameter(Uint8List.fromList(derived.sublist(0, 32))), Uint8List.fromList(derived.sublist(32, 48))), null));
    final ct = base64.encode(c.process(Uint8List.fromList(plain)));
    final hex = salt.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final script = "var chapter_data = '{\"ct\":\"$ct\",\"iv\":\"00\",\"s\":\"$hex\"}'; var wpmangaprotectornonce = '$nonce';";
    expect(protectedPages(script), ['https://cdn.test/1.jpg', 'https://cdn.test/2.jpg']);
  });

  test("a series' and a chapter's ids lead back to their site", () {
    final dex = MangaSites.byId('mangadex.org/es-la')!;
    final m = dex.manga(link: 'https://mangadex.org/title/abc', title: 'A');
    expect(MangaSites.resolve(m.id)?.site, dex);
    expect(MangaSites.resolve(m.id)?.own, 'https://mangadex.org/title/abc');
    final ch = dex.chapter(link: 'https://mangadex.org/chapter/x', title: 'Chapter 1');
    expect(MangaSites.resolve(ch.id)?.own, 'ch:https://mangadex.org/chapter/x');
    expect(MangaSites.isSite('01J76XY7E9FNDZ1DBBM6PBJPFK'), isFalse);
    expect(MangaSites.all.map((s) => s.id).toSet().length, MangaSites.all.length);
  });

  group('live (VYSE_LIVE_SOURCES=1)', () {
    final live = Platform.environment['VYSE_LIVE_SOURCES'] == '1';
    final only = Platform.environment['VYSE_ONLY']?.split(',');
    for (final s in MangaSites.all.where((s) => only == null || only.contains(s.id))) {
      test('${s.name} (${s.id}) lists, opens a series and shows its pages', () async {
        final listed = await s.list(s.lists.first, 1);
        expect(listed, isNotEmpty, reason: '${s.name}: nothing listed');
        String? why;
        for (final m in listed.take(3)) {
          final x = await s.series(m);
          if (x.chapters.isEmpty) {
            why = 'no chapters in ${m.url}';
            continue;
          }
          for (final c in {x.chapters.last, x.chapters[x.chapters.length ~/ 2], x.chapters.first}) {
            final List<String> pages;
            try {
              pages = await s.pages(c.url);
            } on SiteError catch (e) {
              why = '$e: ${c.url}';
              continue;
            }
            if (pages.isEmpty) {
              why = 'no pages in ${c.url}';
              continue;
            }
            final r = await netClient.get(Uri.parse(pages.first), headers: MangaSites.headersFor(pages.first) ?? s.imageHeaders);
            if (r.statusCode == 200 && isPicture(r.bodyBytes)) {
              // ignore: avoid_print
              print('${s.name}: ${listed.length} listed; ${m.title}: ${x.chapters.length} chapters; ${c.rawName}: ${pages.length} pages');
              return;
            }
            why = 'picture answered ${r.statusCode}: ${pages.first}';
          }
        }
        fail('${s.name}: $why');
      }, skip: !live, timeout: const Timeout(Duration(minutes: 3)));
    }
  });
}
