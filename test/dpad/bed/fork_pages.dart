import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/nav.dart';
import 'package:vyse_tv/data/radio/radio_player.dart';
import 'package:vyse_tv/screens/novel/novel_details_page.dart';
import 'package:vyse_tv/screens/novel/novel_reader_page.dart';
import 'package:vyse_tv/screens/novel/novel_sources_page.dart';
import 'package:vyse_tv/screens/novel/novels_page.dart';
import 'package:vyse_tv/screens/profile/profile_page.dart';
import 'package:vyse_tv/screens/radio/radio_page.dart';

import '../harness.dart';
import 'fake_fork.dart';
import 'phase8_pages.dart' show movedTabs, openProfile, openSettings;

Future<void> openNovels(WidgetTester t, {String? query}) async {
  await Bed.push(t, NovelsPage(initialQuery: query));
  await Bed.realIo(t, until: () => find.textContaining('Novel Fire').evaluate().isNotEmpty);
  await Bed.settle(t);
}

Future<void> openNovelSource(WidgetTester t) async {
  await Bed.push(t, NovelsPage(source: fakeNovelSources.first));
  await Bed.realIo(t, until: () => find.text('Shadow Slave').evaluate().isNotEmpty);
  await Bed.settle(t);
}

Future<void> openNovelDetails(WidgetTester t) async {
  await Bed.push(t, NovelDetailsPage(novel: fakeNovel(index: 1)));
  await Bed.realIo(t, until: () => find.textContaining('chapters').evaluate().isNotEmpty);
  await Bed.settle(t);
}

Future<void> openNovelReader(WidgetTester t) async {
  unawaited(rootNavigatorKey.currentState!.push(ShellRoute<void>(
    child: NovelReaderPage(novel: fakeNovel(index: 1), source: fakeNovelSources.first, chapters: fakeChapters(), initialChapterIndex: 6),
  )));
  await Bed.settle(t);
  await Bed.realIo(t, until: () => find.textContaining('Paragraph 1.').evaluate().isNotEmpty);
  await Bed.settle(t);
}

Future<void> openRadio(WidgetTester t) async {
  await Bed.push(t, const RadioPage());
  await Bed.realIo(t, until: () => find.textContaining('Groove Salad').evaluate().isNotEmpty);
  await Bed.settle(t);
}

Future<void> tapOn(WidgetTester t, Finder finder) async {
  await t.tap(finder.first);
  await Bed.settle(t);
}

final Map<String, Future<void> Function(WidgetTester t)> forkLooks = {
  'novels': (t) => openNovels(t),
  'novels_search': (t) => openNovels(t, query: 'shadow'),
  'novel_source': openNovelSource,
  'novel_filters': (t) async {
    await openNovelSource(t);
    await tapOn(t, find.text('Filters'));
  },
  'novel_sources': (t) async {
    await Bed.push(t, const NovelSourcesPage());
    await Bed.settle(t);
  },
  'novel_details': openNovelDetails,
  'novel_mirrors': (t) async {
    await openNovelDetails(t);
    await tapOn(t, find.text('Find mirrors'));
    await Bed.realIo(t);
    await Bed.settle(t);
  },
  'novel_reader': openNovelReader,
  'novel_reader_chapters': (t) async {
    await openNovelReader(t);
    await tapOn(t, find.byTooltip('Chapters'));
  },
  'novel_reader_settings': (t) async {
    await openNovelReader(t);
    await tapOn(t, find.byTooltip('Reader settings'));
  },
  'novel_reader_translation': (t) async {
    await openNovelReader(t);
    await tapOn(t, find.byTooltip('AI translation'));
  },
  'radio': openRadio,
  'radio_playing': (t) async {
    showFakeStation();
    await openRadio(t);
  },
  'settings_lan': (t) => openSettingsTab(t, 'LAN Sync'),
  'settings_backup': (t) => openSettingsTab(t, 'Backup & Restore'),
  'settings_ai': (t) => openSettingsTab(t, 'AI Translation'),
};

Future<void> openSettingsTab(WidgetTester t, String tab) async {
  if (OnScreens.current.size.width >= 640) return openSettings(t, tab);
  final (to, part) = movedTabs[tab] ?? (tab, null);
  await openProfile(t);
  final row = find.descendant(of: find.byType(ProfilePage), matching: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.right)).first;
  final label = find.descendant(of: row, matching: find.text(to));
  await t.scrollUntilVisible(label, 120, scrollable: row);
  await t.pump(const Duration(milliseconds: 300));
  await t.tap(label);
  await Bed.settle(t, rounds: 4);
  if (part != null) {
    await t.tap(find.descendant(of: find.byType(ProfilePage), matching: find.text(part)).last);
    await Bed.settle(t, rounds: 4);
  }
}

Future<void> stopRadio(WidgetTester t) async {
  unawaited(RadioPlayer.instance.stop());
  await Bed.settle(t, rounds: 2);
}
