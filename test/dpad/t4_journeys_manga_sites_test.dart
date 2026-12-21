
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/core/platform/platform_detector.dart';
import 'package:vyse_tv/data/manga/sites/site_list.dart';
import 'package:vyse_tv/screens/manga/manga_download_page.dart';
import 'package:vyse_tv/screens/manga/manga_page.dart';
import 'package:vyse_tv/screens/manga/manga_sources_page.dart';
import 'package:vyse_tv/widgets/common.dart';
import 'package:vyse_tv/widgets/media_rows.dart' show OutlineCard;

import 'harness.dart';

const _tcbList = '''<html><body><main>
<a href="/mangas/1/one-piece"><img src="https://img.test/op.jpg" alt="One Piece"></a><a href="/mangas/1/one-piece" title="One Piece">One Piece</a>
<a href="/mangas/2/jujutsu-kaisen"><img src="https://img.test/jjk.jpg" alt="Jujutsu Kaisen"></a><a href="/mangas/2/jujutsu-kaisen" title="Jujutsu Kaisen">Jujutsu Kaisen</a>
</main></body></html>''';

FocusNode? get _focus => FocusManager.instance.primaryFocus;

String _focused() {
  final c = _focus?.context;
  if (c == null) return '';
  final texts = <String>[];
  void visit(Element e) {
    final w = e.widget;
    if (w is Text) texts.add(w.data ?? '');
    e.visitChildElements(visit);
  }

  (c as Element).visitChildElements(visit);
  final card = c.findAncestorWidgetOfExactType<OutlineCard>();
  return [?card?.label, ...texts].join(' ');
}

void main() {
  late FakeRoute route;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    route = Bed.http.route;
    Bed.http.route = (method, uri) {
      if (uri.host == 'tcbonepiecechapters.com' && uri.path == '/projects') return FakeReply(200, utf8.encode(_tcbList), type: 'text/html');
      if (uri.host == 'img.test') return route(method, uri);
      if (uri.host != 'api.themoviedb.org' && !uri.host.contains('test')) return FakeReply.notFound;
      return route(method, uri);
    };
    MangaSites.pinned.value = const ['tcbonepiecechapters.com'];
    MangaSites.adult.value = false;
  });
  tearDown(() {
    Bed.http.route = route;
    MangaSites.pinned.value = const ['mangadex.org', 'mangapark.cc', 'asurascans.com'];
  });

  group('on a TV', () {
    setUpAll(() async {
      await Bed.boot(as: TargetPlatform.android);
      await TvDetectionService.getInstance(forceTv: true);
    });
    final tv = OnScreens([Screens.tv]);

    testWidgets('Sources: Down goes through the sites, Right reaches a pin and OK pins it, OK on a site opens its page and Back comes back to it', (t) async {
      await Bed.pumpShell(t);
      await Bed.push(t, const MangaSourcesPage());
      await Bed.dpadMode(t);
      for (var i = 0; i < 6 && !_focused().contains('·'); i++) {
        await Bed.down(t);
      }
      final row = _focused();
      expect(row, contains('·'), reason: 'on a site row ("name · address · language"): $row');
      expect(row, contains('TCB Scans'), reason: 'the pinned site is first');
      await Bed.down(t);
      final second = _focused();
      expect(second, isNot(row), reason: 'Down moves on to the next site');
      await Bed.right(t);
      expect(_focus?.context?.findAncestorWidgetOfExactType<Pressable>()?.tooltip, 'Put first on the Manga page', reason: "Right reaches the site's pin");
      final before = [...MangaSites.pinned.value];
      await Bed.ok(t);
      expect(MangaSites.pinned.value.length, before.length + 1, reason: 'OK on its pin pinned it');
      await Bed.left(t);
      await Bed.ok(t);
      expect(find.byType(MangaPage), findsOneWidget, reason: "OK on a site opens the site's page");
      await Bed.picture(t, 'manga_sites/site_page_tv');
      for (var i = 0; i < 8 && !_focused().contains('Back'); i++) {
        await Bed.up(t);
      }
      await Bed.right(t);
      expect(_focused(), contains('Pinned'), reason: "Right from Back reaches the site's Pin (pinned a moment ago)");
      await Bed.ok(t);
      expect(MangaSites.pinned.value.length, before.length, reason: 'OK there unpins it');
      await Bed.back(t);
      expect(find.byType(MangaPage), findsNothing);
      expect(_focus?.context?.findAncestorWidgetOfExactType<MangaSourcesPage>(), isNotNull, reason: 'back on Sources');
      await Bed.picture(t, 'manga_sites/sources_tv');
    }, variant: tv);

    testWidgets("the Manga tab: a site's slider, its cards reached with arrows; Sources is reached from the top", (t) async {
      await Bed.pumpShell(t);
      await Bed.push(t, const MangaPage());
      for (var i = 0; i < 40 && find.text('One Piece').evaluate().isEmpty; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await Bed.settle(t, rounds: 1);
      }
      expect(find.text('TCB Scans · Series'), findsOneWidget, reason: "the pinned site's slider");
      expect(find.text('One Piece'), findsOneWidget);
      await Bed.dpadMode(t);
      bool inSlider() => ['One Piece', 'Jujutsu Kaisen', 'See all'].any(_focused().contains);
      for (var i = 0; i < 10 && !inSlider(); i++) {
        await Bed.down(t);
      }
      expect(inSlider(), isTrue, reason: 'Down reaches the slider (on the card in line with where it came from)');
      for (var i = 0; i < 4 && !_focused().contains('One Piece'); i++) {
        await Bed.left(t);
      }
      expect(_focused(), contains('One Piece'), reason: 'Left goes back along it to its first card');
      await Bed.right(t);
      expect(_focused(), contains('Jujutsu Kaisen'), reason: 'Right goes along it');
      await Bed.right(t);
      expect(_focused(), contains('See all'), reason: 'and on to See all');
      await Bed.picture(t, 'manga_sites/manga_tab_tv');
      for (var i = 0; i < 12 && !_focused().contains('Sources') && !_focused().contains('Back'); i++) {
        await Bed.up(t);
      }
      if (_focused().contains('Back')) await Bed.right(t);
      expect(_focused(), contains('Sources'), reason: 'Up reaches the top, and Sources is there (Right from Back, on a page opened over another)');
      await Bed.left(t);
      expect(_focused(), contains('Back'), reason: 'Left goes back to Back');
      await Bed.right(t);
      await Bed.ok(t);
      expect(find.byType(MangaSourcesPage), findsOneWidget, reason: 'OK opens it');
      await Bed.back(t);
    }, variant: tv);
  });

  group('on a computer, with a keyboard', () {
    setUpAll(() => Bed.boot(as: TargetPlatform.windows));
    final desktop = OnScreens([Screens.desktop]);

    testWidgets('Download: OK picks and unpicks a chapter, the buttons say how many', (t) async {
      final site = MangaSites.byId('tcbonepiecechapters.com')!;
      final m = site.manga(link: 'https://tcbonepiecechapters.com/mangas/1/one-piece', title: 'One Piece');
      final chapters = [
        for (var i = 1; i <= 6; i++) site.chapter(link: 'https://tcbonepiecechapters.com/chapters/$i', title: 'Chapter $i', number: i.toDouble()),
      ];
      await Bed.pumpShell(t);
      await Bed.push(t, MangaDownloadPage(manga: m, chapters: chapters));
      expect(find.text('All 6 chapters'), findsOneWidget);
      await Bed.dpadMode(t);
      for (var i = 0; i < 8 && !_focused().contains('Chapter 6'); i++) {
        await Bed.down(t);
      }
      expect(_focused(), contains('Chapter 6'), reason: 'Down reaches the chapters (newest first)');
      await Bed.ok(t);
      expect(find.text('Download 1 picked'), findsOneWidget, reason: 'OK picked it');
      await Bed.right(t);
      await Bed.ok(t);
      expect(find.text('Download 2 picked'), findsOneWidget, reason: 'Right, OK: another');
      await Bed.ok(t);
      expect(find.text('Download 1 picked'), findsOneWidget, reason: 'OK again unpicks it');
      await Bed.picture(t, 'manga_sites/download_picker');
    }, variant: desktop);
  });
}
