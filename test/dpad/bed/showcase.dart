import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/lean.dart';
import 'package:vyse_tv/core/theme.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/screens/details/details_page.dart';
import 'package:vyse_tv/screens/details/person_page.dart';
import 'package:vyse_tv/screens/home/home_page.dart';
import 'package:vyse_tv/screens/search/search_page.dart';

import '../harness.dart';
import 'phase6_pages.dart' as six;
import 'phase7_pages.dart' as seven;
import 'phase8_pages.dart' as eight;
import 'scene_art.dart';

const _only = String.fromEnvironment('ONLY');

Future<void> bootShowcase(TargetPlatform as) async {
  await Bed.boot(as: as);
  CachedNetworkImageProvider.defaultCacheManager = Bed.images = SceneImages();
  await Bed.withContent();
}

Future<void> _page(WidgetTester t, String id) async {
  await Bed.pumpShell(t);
  await Bed.openSection(t, id);
  await Bed.settle(t, rounds: 4);
}

Future<void> _scrollHome(WidgetTester t, double by) async {
  final p = t.state<ScrollableState>(find.descendant(of: find.byType(HomePage), matching: find.byType(Scrollable)).first).position;
  p.jumpTo(by.clamp(0.0, p.maxScrollExtent));
  await Bed.settle(t, rounds: 5);
}

Future<void> _in(WidgetTester t, Future<void> Function() body, {String? mode, String? style, String? theme, int? scale}) async {
  addTearDown(() {
    AppSettings.themeMode.set('dark');
    AppSettings.themeStyle.set('glow');
    AppSettings.themeId.set('vyse');
    AppSettings.uiScale.set(100);
    VesperColors.use(schemeFor(Brightness.dark));
  });
  if (mode != null) AppSettings.themeMode.set(mode);
  if (style != null) AppSettings.themeStyle.set(style);
  if (theme != null) AppSettings.themeId.set(theme);
  if (scale != null) AppSettings.uiScale.set(scale);
  await body();
}

final showcase = <String, Future<void> Function(WidgetTester t)>{
  'home_1': Bed.pumpShell,
  'home_2_rows': (t) async {
    await Bed.pumpShell(t);
    await _scrollHome(t, OnScreens.current.size.height * .78);
  },
  'home_3_pointed_at': (t) async {
    await Bed.pumpShell(t);
    await _scrollHome(t, OnScreens.current.size.height * .78);
    if (OnScreens.current.size.width < 1000) return;
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(Offset(OnScreens.current.size.width * .42, OnScreens.current.size.height * .5));
    await Bed.settle(t, rounds: 6);
  },
  'film': (t) async {
    await Bed.pumpShell(t);
    await Bed.push(t, DetailsPage(media: Bed.catalogue[0]));
    await Bed.settle(t, rounds: 4);
  },
  'series': (t) async {
    await Bed.pumpShell(t);
    await Bed.push(t, DetailsPage(media: Bed.catalogue[81]));
    await Bed.settle(t, rounds: 4);
  },
  'person': (t) async {
    await Bed.pumpShell(t);
    await Bed.push(t, const PersonPage(id: 500, name: 'Mara Ellison', profilePath: '/f500.jpg'));
    await Bed.settle(t, rounds: 4);
  },
  'search_1': (t) => _page(t, 'search'),
  'search_2_results': (t) async {
    await Bed.pumpShell(t);
    await Bed.push(t, SearchPage(query: 'night ${OnScreens.current.name}'));
    await Bed.settle(t, rounds: 8);
  },
  'discover': (t) => _page(t, 'discover'),
  'anime': six.phase6Pages['Anime']!,
  'list': (t) => _page(t, 'list'),
  'history': (t) => _page(t, 'history'),
  'downloads': (t) => _page(t, 'downloads'),
  'live': (t) => _page(t, 'live'),
  'servers': (t) => _page(t, 'servers'),
  'music': seven.phase7Pages['Music, with a song on']!,
  'music_player': seven.phase7Pages['Music, the full player']!,
  'manga': seven.phase7Pages['Manga']!,
  'manga_series': seven.phase7Pages['Manga, a series']!,
  'audiobooks': seven.phase7Pages['Audiobooks']!,
  'novels': (t) => _page(t, 'novels'),
  'radio': (t) => _page(t, 'radio'),
  'light_home': (t) => _in(t, mode: 'light', () => Bed.pumpShell(t)),
  'light_film': (t) => _in(t, mode: 'light', () async {
    await Bed.pumpShell(t);
    await Bed.push(t, DetailsPage(media: Bed.catalogue[0]));
    await Bed.settle(t, rounds: 4);
  }),
  'light_settings': (t) => _in(t, mode: 'light', () => eight.openSettings(t, 'Appearance')),
  'solid_home': (t) => _in(t, style: 'solid', theme: 'violet', () => Bed.pumpShell(t)),
  'solid_film': (t) => _in(t, style: 'solid', theme: 'violet', () async {
    await Bed.pumpShell(t);
    await Bed.push(t, DetailsPage(media: Bed.catalogue[0]));
    await Bed.settle(t, rounds: 4);
  }),
  'size_75_series': (t) => _in(t, scale: 75, () async {
    await Bed.pumpShell(t);
    await Bed.push(t, DetailsPage(media: Bed.catalogue[81]));
    await Bed.settle(t, rounds: 4);
  }),
  'size_150_home': (t) => _in(t, scale: 150, () => Bed.pumpShell(t)),
  'size_150_series': (t) => _in(t, scale: 150, () async {
    await Bed.pumpShell(t);
    await Bed.push(t, DetailsPage(media: Bed.catalogue[81]));
    await Bed.settle(t, rounds: 4);
  }),
  'settings': (t) => eight.openSettings(t, 'Appearance'),
  'settings_look': (t) => eight.openSettings(t, 'Appearance', part: 'Look'),
  'settings_subtitles': (t) => eight.openSettings(t, 'Subtitles'),
  'player': (t) async {
    await Bed.openPlayer(t);
    await Bed.dpadMode(t);
    await Bed.down(t);
  },
  'player_menu': (t) async {
    await Bed.openPlayer(t);
    await t.sendKeyEvent(LogicalKeyboardKey.keyC);
    await Bed.settle(t, rounds: 3);
  },
};

void showcaseTests(TargetPlatform as, List<Screen> screens) {
  setUpAll(() => bootShowcase(as));
  for (final e in showcase.entries) {
    if (_only.isNotEmpty && !_only.split(',').any((o) => e.key.startsWith(o))) continue;
    testWidgets(e.key, (t) async {
      final tv = OnScreens.current == Screens.tv;
      if (tv) Lean.debugOn = true;
      addTearDown(() => Lean.debugOn = null);
      final over = await Bed.overflows(() async {
        await e.value(t);
        if (tv && !e.key.startsWith('player')) {
          await Bed.dpadMode(t);
          await Bed.down(t);
        }
        await Bed.picture(t, 'showcase/${e.key}');
      });
      debugPrint('SHOT ${e.key} ${OnScreens.current.tag}${over.isEmpty ? '' : '  OVERFLOWS ${over.toSet().join(' | ')}'}');
      if (e.key.startsWith('player')) await Bed.closePlayer(t);
      if (e.key.startsWith('music') || e.key.startsWith('audio')) await seven.quiet(t);
      expect(over, isEmpty);
    }, variant: OnScreens(screens));
  }
}
