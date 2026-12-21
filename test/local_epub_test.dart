import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/novel/local_epub.dart';
import 'package:vyse_tv/data/novel/novel_plugins.dart';

const _container = '''<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>''';

String _opf({required bool three}) => '''<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="${three ? '3.0' : '2.0'}" unique-identifier="id">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>The  Lighthouse
      at the End</dc:title>
    <dc:creator>Mira Okafor</dc:creator>
    <dc:description>&lt;p&gt;A keeper, a &lt;b&gt;storm&lt;/b&gt; and a letter.&lt;/p&gt;</dc:description>
    <dc:subject>Fantasy</dc:subject>
    <dc:subject>Adventure</dc:subject>
    ${three ? '' : '<meta name="cover" content="cover-img"/>'}
  </metadata>
  <manifest>
    <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
    ${three ? '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>' : ''}
    <item id="cover-img" href="Images/the%20cover.jpg" media-type="image/jpeg"${three ? ' properties="cover-image"' : ''}/>
    <item id="pic" href="Images/map.png" media-type="image/png"/>
    <item id="cover" href="Text/cover.xhtml" media-type="application/xhtml+xml"/>
    <item id="c1" href="Text/ch1.xhtml" media-type="application/xhtml+xml"/>
    <item id="c2" href="Text/ch2.xhtml" media-type="application/xhtml+xml"/>
    <item id="notes" href="Text/notes.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine toc="ncx">
    <itemref idref="cover"/>
    <itemref idref="c1"/>
    <itemref idref="c2"/>
    <itemref idref="notes" linear="no"/>
  </spine>
</package>''';

const _nav = '''<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><body>
<nav epub:type="toc"><ol>
  <li><a href="Text/ch1.xhtml">1. The Keeper</a></li>
  <li><a href="Text/ch2.xhtml#start">2.  The Storm</a></li>
</ol></nav></body></html>''';

const _ncx = '''<?xml version="1.0"?>
<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/"><navMap>
  <navPoint id="a"><navLabel><text>Chapter One</text></navLabel><content src="Text/ch1.xhtml"/></navPoint>
  <navPoint id="b"><navLabel><text>Chapter Two</text></navLabel><content src="Text/ch2.xhtml#x"/></navPoint>
</navMap></ncx>''';

const _cover = '''<html xmlns="http://www.w3.org/1999/xhtml"><body>
<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 600 800">
<image width="600" height="800" xlink:href="../Images/the%20cover.jpg"/></svg></body></html>''';

const _ch1 = '''<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>One</title><style>p{color:red}</style>
<link rel="stylesheet" href="../style.css"/></head><body>
<h1>The Keeper</h1><p>The lamp had burned for forty years.</p>
<p><img src="../Images/map.png" alt="map"/></p><script>alert(1)</script>
<p><img src="../Images/missing.png"/>She climbed the stairs.</p></body></html>''';

List<int> _epub({bool three = true, bool locked = false, bool noSpine = false}) {
  final a = Archive();
  void add(String name, List<int> bytes) => a.addFile(ArchiveFile.bytes(name, bytes));
  void text(String name, String s) => add(name, utf8.encode(s));
  text('mimetype', 'application/epub+zip');
  text('META-INF/container.xml', _container);
  text('OEBPS/content.opf', noSpine ? _opf(three: three).replaceAll(RegExp(r'<itemref[^>]*/>'), '') : _opf(three: three));
  if (three) text('OEBPS/nav.xhtml', _nav);
  text('OEBPS/toc.ncx', _ncx);
  text('OEBPS/Text/cover.xhtml', _cover);
  text('OEBPS/Text/ch1.xhtml', _ch1);
  text('OEBPS/Text/ch2.xhtml', '<html><body><p>Rain.</p></body></html>');
  text('OEBPS/Text/notes.xhtml', '<html><body><p>Notes.</p></body></html>');
  add('OEBPS/Images/the cover.jpg', [0xFF, 0xD8, 0xFF, 1, 2, 3]);
  add('OEBPS/Images/map.png', [0x89, 0x50, 0x4E, 0x47, 9, 9]);
  if (locked) {
    text('META-INF/encryption.xml', '<encryption><EncryptedData><CipherData><CipherReference URI="OEBPS/Text/ch1.xhtml"/></CipherData></EncryptedData></encryption>');
  }
  return ZipEncoder().encodeBytes(a);
}

void main() {
  test('an EPUB 3 book: its name, author, summary, cover and chapters named by its table of contents', () {
    final kept = <String, List<int>>{};
    final book = readEpub(ZipDecoder().decodeBytes(_epub()), keepCover: (name, bytes) => kept[name] = bytes);
    expect(book.title, 'The Lighthouse at the End');
    expect(book.author, 'Mira Okafor');
    expect(book.summary, 'A keeper, a storm and a letter.');
    expect(book.genres, ['Fantasy', 'Adventure']);
    expect(book.cover, 'cover.jpg');
    expect(kept['cover.jpg'], [0xFF, 0xD8, 0xFF, 1, 2, 3]);
    expect([for (final c in book.chapters) c.name], ['Cover', '1. The Keeper', '2. The Storm']);
    expect([for (final c in book.chapters) c.file], ['OEBPS/Text/cover.xhtml', 'OEBPS/Text/ch1.xhtml', 'OEBPS/Text/ch2.xhtml']);
  });

  test('an EPUB 2 book: chapters named by its NCX list, the cover found by its pointer', () {
    final kept = <String, List<int>>{};
    final book = readEpub(ZipDecoder().decodeBytes(_epub(three: false)), keepCover: (name, bytes) => kept[name] = bytes);
    expect([for (final c in book.chapters) c.name], ['Cover', 'Chapter One', 'Chapter Two']);
    expect(book.cover, 'cover.jpg');
    expect(kept, hasLength(1));
  });

  test('a chapter comes out as its body, pictures addressed on the device, scripts and styles gone', () {
    final zip = ZipDecoder().decodeBytes(_epub());
    final asked = <String>[];
    final html = readEpubChapter(zip, 'OEBPS/Text/ch1.xhtml', (file, bytes) {
      asked.add(file);
      return 'vyse-book://b1/p-map.png';
    });
    expect(html, contains('The lamp had burned for forty years.'));
    expect(html, contains('<img src="vyse-book://b1/p-map.png"'));
    expect(html, contains('She climbed the stairs.'));
    expect(html, isNot(contains('alert(1)')));
    expect(html, isNot(contains('color:red')));
    expect(html, isNot(contains('missing.png')), reason: 'a picture that is not in the book is left out');
    expect(asked, ['OEBPS/Images/map.png']);

    final cover = readEpubChapter(zip, 'OEBPS/Text/cover.xhtml', (file, bytes) => 'vyse-book://b1/p-cover.jpg');
    expect(cover, contains('<img src="vyse-book://b1/p-cover.jpg"'));
    expect(cover, isNot(contains('<svg')));
  });

  test('what is not a readable book says why', () {
    expect(() => readEpub(ZipDecoder().decodeBytes(ZipEncoder().encodeBytes(Archive()..addFile(ArchiveFile.bytes('a.txt', [1]))))),
        throwsA(isA<EpubException>().having((e) => e.message, 'message', "That file isn't an EPUB.")));
    expect(() => readEpub(ZipDecoder().decodeBytes(_epub(locked: true))),
        throwsA(isA<EpubException>().having((e) => e.message, 'message', contains('copy-protected'))));
    expect(() => readEpub(ZipDecoder().decodeBytes(_epub(noSpine: true))),
        throwsA(isA<EpubException>().having((e) => e.message, 'message', 'That EPUB has no pages to read.')));
  });

  group('on the device', () {
    late Directory temp;

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      temp = Directory.systemTemp.createTempSync('vyse_epub_');
      LocalEpubs.debugRoot = Directory('${temp.path}${Platform.pathSeparator}epubs');
      await LocalEpubs.initialize();
    });

    tearDown(() {
      LocalEpubs.debugRoot = null;
      LocalEpubs.items.value = const [];
      try {
        temp.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('a book added is kept, listed, opened through the novel code, and removed whole', () async {
      final picked = File('${temp.path}${Platform.pathSeparator}The Lighthouse.epub')..writeAsBytesSync(_epub());
      final novel = await LocalEpubs.add(picked.path);
      expect(novel.title, 'The Lighthouse at the End');
      expect(novel.author, 'Mira Okafor');
      expect(LocalEpubs.owns(novel), isTrue);
      expect(LocalEpubs.items.value.single.id, novel.id);
      expect(novel.cover, startsWith(LocalEpubs.scheme));
      expect(LocalEpubs.fileFor(novel.cover)!.readAsBytesSync(), [0xFF, 0xD8, 0xFF, 1, 2, 3]);

      picked.deleteSync();
      expect(await NovelPlugins.sourceFor(novel), LocalEpubs.source);
      final details = await NovelPlugins.details(LocalEpubs.source, novel);
      expect([for (final c in details.chapters) c.name], ['Cover', '1. The Keeper', '2. The Storm']);

      final html = await NovelPlugins.chapterHtml(LocalEpubs.source, details.chapters[1]);
      expect(html, contains('The lamp had burned for forty years.'));
      final src = RegExp('src="(vyse-book://[^"]+)"').firstMatch(html)!.group(1)!;
      expect(LocalEpubs.fileFor(src)!.readAsBytesSync(), [0x89, 0x50, 0x4E, 0x47, 9, 9]);

      LocalEpubs.items.value = const [];
      await LocalEpubs.initialize();
      expect(LocalEpubs.items.value.single.title, 'The Lighthouse at the End');

      File(picked.path).writeAsBytesSync(_epub());
      await LocalEpubs.add(picked.path);
      expect(LocalEpubs.items.value, hasLength(1));

      await LocalEpubs.remove(novel);
      expect(LocalEpubs.items.value, isEmpty);
      expect(LocalEpubs.fileFor(novel.cover)!.existsSync(), isFalse);
      expect(() => NovelPlugins.details(LocalEpubs.source, novel), throwsA(isA<EpubException>()));
    });

    test("a file that isn't a book is not kept", () async {
      final picked = File('${temp.path}${Platform.pathSeparator}notes.epub')..writeAsBytesSync(List.filled(500, 7));
      await expectLater(LocalEpubs.add(picked.path), throwsA(isA<EpubException>()));
      expect(LocalEpubs.items.value, isEmpty);
      final root = LocalEpubs.debugRoot!;
      expect(root.existsSync() ? root.listSync() : const [], isEmpty);
    });

    test('an address that tries to leave the books folder names no file', () {
      expect(LocalEpubs.fileFor('vyse-book://b1/../../secret.txt'), isNull);
      expect(LocalEpubs.fileFor('vyse-book://../x/cover.jpg'), isNull);
      expect(LocalEpubs.fileFor('https://example.test/cover.jpg'), isNull);
    });
  });
}
