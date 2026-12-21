import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/core/nav.dart';
import 'package:vyse_tv/data/manga/manga_library.dart';
import 'package:vyse_tv/screens/manga/manga_reader_page.dart';

import 'dpad/harness.dart';


List<String> _asText(int n) => [for (var i = 1; i <= n; i++) '$i']..sort();

String _url(String chapter, String name) => 'https://manga.example/${Uri.encodeComponent(chapter)}/$name.jpg';

Future<void> _open(
  WidgetTester t, {
  required ReaderMode mode,
  int pages = 12,
  int index = 1,
  int startPage = 0,
  TextDirection dir = TextDirection.ltr,
  dynamic chapters,
  Future<List<String>> Function(String chapterId)? source,
}) async {
  MangaReaderPage.debugPages = (c) => source?.call(c.id) ?? Future.value([for (final n in _asText(pages)) _url(c.id, n)]);
  addTearDown(() => MangaReaderPage.debugPages = null);
  await (await SharedPreferences.getInstance()).setString('manga.readerMode', mode.name);
  await t.pumpWidget(Bed.app(const Scaffold(body: SizedBox.expand())));
  await Bed.settle(t, rounds: 2);
  unawaited(rootNavigatorKey.currentState!.push(MaterialPageRoute<void>(
    builder: (_) => Directionality(
      textDirection: dir,
      child: MangaReaderPage(manga: Bed.manga[0], chapters: chapters ?? Bed.chapters, index: index, startPage: startPage),
    ),
  )));
  await Bed.settle(t, rounds: 6);
  expect(find.byType(MangaReaderPage), findsOneWidget);
}

Future<void> _leave(WidgetTester t) async {
  for (var i = 0; i < 3 && find.byType(MangaReaderPage).evaluate().isNotEmpty; i++) {
    await Bed.back(t);
  }
  expect(find.byType(MangaReaderPage), findsNothing);
  await t.pump(const Duration(seconds: 4));
}

int? _shown(WidgetTester t) {
  final middle = _pageArea(t).center;
  final images = find.descendant(of: find.byType(PageView), matching: find.byType(Image));
  final pictures = [
    for (final e in images.evaluate())
      if ((e.renderObject! as RenderBox).paintBounds.shift((e.renderObject! as RenderBox).localToGlobal(Offset.zero)).contains(middle))
        (((e.widget as Image).image as ResizeImage).imageProvider as CachedNetworkImageProvider).url,
  ];
  if (pictures.isEmpty) return null;
  expect(pictures, hasLength(1), reason: 'one page over the middle of the screen, at rest');
  final file = Uri.parse(pictures.single).pathSegments.last;
  return int.parse(file.substring(0, file.indexOf('.')));
}

void _at(WidgetTester t, String chapter, int page, int of, {bool paged = true, String? reason}) {
  expect(find.text('$chapter  ·  $page / $of'), findsOneWidget, reason: reason);
  if (paged) expect(_shown(t), page, reason: 'the number shown is the page on the screen${reason == null ? '' : ' ($reason)'}');
}

Rect _pageArea(WidgetTester t) => Offset.zero & (t.view.physicalSize / t.view.devicePixelRatio);

Future<void> _tap(WidgetTester t, {required bool next}) async {
  final r = _pageArea(t);
  await t.tapAt(Offset(r.left + r.width * (next ? .88 : .12), r.top + r.height * .55));
  await Bed.settle(t, rounds: 3);
}

Future<void> _swipe(WidgetTester t, {required bool next}) async {
  await t.drag(find.byType(PageView), Offset(_pageArea(t).width * (next ? -.6 : .6), 0));
  await Bed.settle(t, rounds: 3);
}

Future<void> _key(WidgetTester t, {required bool next}) async {
  await (next ? Bed.right(t) : Bed.left(t));
  await Bed.settle(t, rounds: 2);
}

void main() {
  setUpAll(() => Bed.boot(as: TargetPlatform.android, warm: false));


  group('chapters', () {
    List<String> names(List<dynamic> l) => [for (final c in l) c.rawName as String];

    test('the source numbers them, newest first: oldest first', () {
      final order = readingOrder([for (var i = 3; i >= 1; i--) Bed.chapter('Chapter $i', number: i.toDouble())]);
      expect(names(order), ['Chapter 1', 'Chapter 2', 'Chapter 3']);
    });

    test('no numbers from the source, newest first (as the built-in source lists Episode, #, No., Page, Mission...): oldest first', () {
      for (final word in ['Episode ', '# ', 'No. ', 'Page ', 'Mission ', 'Communication ', 'home. ', 'Smoke ']) {
        final order = readingOrder([for (final n in ['12', '11', '10.5', '10', '2', '1']) Bed.chapter('$word$n')]);
        expect(names(order), [for (final n in ['1', '2', '10', '10.5', '11', '12']) '$word$n'], reason: word);
        expect(order.first.label, '${word}1', reason: 'the name is kept as the source gave it');
      }
    });

    test('numbers that start again (Dragon Ball, then Dragon Ball Z): the source\'s list, the right way round', () {
      final order = readingOrder([
        for (final n in ['Dragon Ball Z 2', 'Dragon Ball Z 1', 'Dragon Ball 3', 'Dragon Ball 2', 'Dragon Ball 1']) Bed.chapter(n),
      ]);
      expect(names(order), ['Dragon Ball 1', 'Dragon Ball 2', 'Dragon Ball 3', 'Dragon Ball Z 1', 'Dragon Ball Z 2']);
    });

    test('a chapter with no number, or another kind of number, keeps its place among its neighbours', () {
      final order = readingOrder([Bed.chapter('Chapter 3', number: 3), Bed.chapter('Special'), Bed.chapter('Chapter 2', number: 2), Bed.chapter('Chapter 1', number: 1)]);
      expect(names(order), ['Chapter 1', 'Chapter 2', 'Special', 'Chapter 3']);
      final side = readingOrder([Bed.chapter('Chapter 12', number: 12), Bed.chapter('Side Story 3'), Bed.chapter('Chapter 11', number: 11), Bed.chapter('Chapter 10', number: 10)]);
      expect(names(side), ['Chapter 10', 'Chapter 11', 'Side Story 3', 'Chapter 12']);
    });

    test('numbered by the source but listed out of order: in its numbers\' order', () {
      final order = readingOrder([for (final i in [2, 5, 1, 4, 3]) Bed.chapter('Chapter $i', number: i.toDouble())]);
      expect(names(order), ['Chapter 1', 'Chapter 2', 'Chapter 3', 'Chapter 4', 'Chapter 5']);
    });

    test('already oldest first, or with nothing to go by: left as it is', () {
      expect(names(readingOrder([for (var i = 1; i <= 4; i++) Bed.chapter('Episode $i')])), ['Episode 1', 'Episode 2', 'Episode 3', 'Episode 4']);
      expect(names(readingOrder([Bed.chapter('Prologue'), Bed.chapter('The Bridge'), Bed.chapter('Finale')])), ['Prologue', 'The Bridge', 'Finale']);
    });

    test('a chapter\'s number from its name', () {
      double? n(String name, {String? title}) => chapterNumber(Bed.chapter(name, title: title));
      expect(n('Vol. 2 Ch. 15.5'), 15.5);
      expect(n('Season 2 Episode 5'), 5);
      expect(n('Chapter 5: The 100 Men'), 5);
      expect(n('12 - The Bridge'), 12);
      expect(n('Dragon Ball Z 325'), 325);
      expect(n('# 327'), 327);
      expect(n('Oneshot'), isNull);
      expect(n('Oneshot', title: 'Chapter 7'), 7);
      expect(chapterNumber(Bed.chapter('Episode 9', number: 4)), 4, reason: "the source's own number first");
    });

    test('saved progress finds its chapter by name when the list was read the other way round', () {
      final order = readingOrder([for (var i = 340; i >= 1; i--) Bed.chapter('Episode $i')]);
      expect(MangaProgress(Bed.manga[0], 0, 5, 'Episode 340').indexIn(order), 339);
      expect(MangaProgress(Bed.manga[0], 2, 0, 'Episode 3').indexIn(order), 2, reason: 'the place saved, when it is the chapter saved');
      expect(MangaProgress(Bed.manga[0], 7, 0, null).indexIn(order), 7, reason: 'no name saved: the place');
      expect(MangaProgress(Bed.manga[0], 7, 0, 'Gone').indexIn(order), 7, reason: 'no chapter of that name: the place');
    });
  });


  group('pages', () {
    test('sorted as text (1, 10, 11, 2...): by their numbers', () {
      final pages = [for (final n in _asText(12)) _url('c', n)];
      expect(pageOrder(pages), [for (var i = 1; i <= 12; i++) _url('c', '$i')]);
    });

    test('backwards (the built-in source\'s naming, 0601-016.png first): by their numbers', () {
      String p(int i) => 'https://hot.example/manga/One-Piece/0601-${'$i'.padLeft(3, '0')}.png?t=99';
      expect(pageOrder([for (var i = 16; i >= 1; i--) p(i)]), [for (var i = 1; i <= 16; i++) p(i)]);
    });

    test('in order already, or anything less certain: as they came', () {
      final inOrder = [for (var i = 0; i < 8; i++) 'https://manga.example/c/p$i.jpg'];
      expect(pageOrder(inOrder), inOrder);
      final hashed = ['https://cdn.example/x1-b765e86d.png', 'https://cdn.example/x2-0a3f.png', 'https://cdn.example/x3-77c1e2.png'];
      expect(pageOrder(hashed), hashed, reason: 'names that do not count 1, 2, 3 at one place');
      final gap = ['https://manga.example/c/4.jpg', 'https://manga.example/c/1.jpg', 'https://manga.example/c/2.jpg'];
      expect(pageOrder(gap), gap, reason: 'a page missing: not sure enough to move any');
      final mixed = ['https://manga.example/c/2.jpg', 'https://manga.example/c/credits.jpg', 'https://manga.example/c/1.jpg'];
      expect(pageOrder(mixed), mixed);
    });
  });


  for (final dir in TextDirection.values) {
    testWidgets('page mode (${dir.name}): a tap on the right third, Right and a swipe to the left go on; the left third, Left and a swipe to the right go back', (t) async {
      await _open(t, mode: ReaderMode.paged, dir: dir);
      _at(t, 'Chapter 2', 1, 12, reason: 'pages sorted as text by the site come in their order');
      await _tap(t, next: true);
      _at(t, 'Chapter 2', 2, 12, reason: 'tap, right third');
      await _key(t, next: true);
      _at(t, 'Chapter 2', 3, 12, reason: 'Right');
      await _swipe(t, next: true);
      _at(t, 'Chapter 2', 4, 12, reason: 'swipe to the left');
      await _swipe(t, next: false);
      _at(t, 'Chapter 2', 3, 12, reason: 'swipe to the right');
      await _key(t, next: false);
      _at(t, 'Chapter 2', 2, 12, reason: 'Left');
      await _tap(t, next: false);
      _at(t, 'Chapter 2', 1, 12, reason: 'tap, left third');
      await _leave(t);
    });
  }

  testWidgets('page mode: past the last page the next chapter at its first page; back from there, the chapter before at its last page', (t) async {
    await _open(t, mode: ReaderMode.paged, pages: 3);
    await _key(t, next: true);
    await _key(t, next: true);
    _at(t, 'Chapter 2', 3, 3);
    await _tap(t, next: true);
    expect(find.text('End of Chapter 2'), findsOneWidget);
    expect(find.text('Next: Chapter 3'), findsOneWidget);
    await _tap(t, next: true);
    _at(t, 'Chapter 3', 1, 3, reason: 'on from the end card: the next chapter, at its first page');
    await _key(t, next: false);
    _at(t, 'Chapter 2', 3, 3, reason: 'back from the first page: the page before it, the last of the chapter before');
    await _swipe(t, next: false);
    _at(t, 'Chapter 2', 2, 3);
    await _leave(t);
  });

  testWidgets('page mode: while the next chapter comes, a turn does nothing (it used to read as past the end, and skip a chapter)', (t) async {
    final ch3 = Completer<List<String>>();
    await _open(t, mode: ReaderMode.paged, pages: 2, startPage: 1, source: (id) => id == 'ch3' ? ch3.future : Future.value([_url(id, '1'), _url(id, '2')]));
    _at(t, 'Chapter 2', 2, 2);
    await _key(t, next: true);
    await _key(t, next: true);
    expect(find.byType(PageView), findsNothing, reason: "no pages while it comes (the chapter before's stayed, under the new one's name)");
    await _tap(t, next: true);
    await _key(t, next: true);
    await _key(t, next: false);
    ch3.complete([_url('ch3', '1'), _url('ch3', '2')]);
    await Bed.settle(t, rounds: 3);
    _at(t, 'Chapter 3', 1, 2, reason: 'still Chapter 3, at its first page, and the bar counts its pages as soon as they come');
    await _leave(t);
  });

  testWidgets('scroll mode: Right and Left go a page on and back; at the ends, the next chapter at its first page and the chapter before at its last', (t) async {
    await _open(t, mode: ReaderMode.scroll, pages: 4);
    _at(t, 'Chapter 2', 1, 4, paged: false);
    await _key(t, next: true);
    _at(t, 'Chapter 2', 2, 4, paged: false);
    await _key(t, next: true);
    _at(t, 'Chapter 2', 3, 4, paged: false);
    await _key(t, next: false);
    _at(t, 'Chapter 2', 2, 4, paged: false);
    await _key(t, next: false);
    _at(t, 'Chapter 2', 1, 4, paged: false);
    await _key(t, next: false);
    await Bed.settle(t, rounds: 3);
    _at(t, 'Chapter 1', 4, 4, paged: false, reason: 'Left at the top of the first page: the chapter before, at its last page');
    for (var i = 0; i < 4 && find.textContaining('Chapter 1').evaluate().isNotEmpty; i++) {
      await _key(t, next: true);
    }
    await Bed.settle(t, rounds: 3);
    _at(t, 'Chapter 2', 1, 4, paged: false, reason: 'Right on the end card: the next chapter, at its first page');
    await _leave(t);
  });

  testWidgets('a series whose chapters have no numbers is read from its first chapter on', (t) async {
    final order = readingOrder([for (var i = 3; i >= 1; i--) Bed.chapter('Episode $i')]);
    await _open(t, mode: ReaderMode.paged, pages: 2, chapters: order, index: 0);
    _at(t, 'Episode 1', 1, 2);
    await _key(t, next: true);
    await _key(t, next: true);
    expect(find.text('Next: Episode 2'), findsOneWidget, reason: 'next is the next episode (it was the one before)');
    await _key(t, next: true);
    _at(t, 'Episode 2', 1, 2);
    await _key(t, next: false);
    _at(t, 'Episode 1', 2, 2);
    await _leave(t);
  });
}
