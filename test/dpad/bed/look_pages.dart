import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/screens/details/details_page.dart';
import 'package:vyse_tv/screens/details/person_page.dart';
import 'package:vyse_tv/screens/player/player_page.dart';
import 'package:vyse_tv/screens/player/sources_page.dart';
import 'package:vyse_tv/widgets/dialogs/p2p_consent.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../harness.dart';
import 'phase6_pages.dart';
import 'phase7_pages.dart';
import 'phase8_pages.dart';

Future<void> lookAtPhase3(WidgetTester t) async {
  final phone = OnScreens.current.size.width < 640;
  await Bed.pumpShell(t);
  await Bed.down(t);
  await Bed.picture(t, 'phase3/home_1_first_focus');
  await Bed.down(t);
  await Bed.right(t, times: 2);
  await Bed.picture(t, 'phase3/home_2_continue_watching');
  await Bed.down(t);
  await Bed.right(t, times: 3);
  await Bed.picture(t, 'phase3/home_3_mid_row');
  await Bed.down(t, times: 2);
  await Bed.picture(t, 'phase3/home_4_posters');
  if (phone) {
    await Bed.down(t, times: 14);
    await Bed.picture(t, 'phase3/home_5_navbar');
    await Bed.right(t, times: 3);
    await Bed.ok(t);
  } else {
    await Bed.left(t, times: 8);
    await Bed.picture(t, 'phase3/home_5_navbar');
    await Bed.down(t, times: 3);
    await Bed.picture(t, 'phase3/home_6_navbar_movies');
    await Bed.ok(t);
  }
  await Bed.picture(t, 'phase3/movies_1_first_focus');
  await Bed.down(t, times: 2);
  await Bed.right(t, times: 2);
  await Bed.picture(t, 'phase3/movies_2_grid');
  await Bed.down(t, times: 3);
  await Bed.picture(t, 'phase3/movies_3_grid_lower');

  await Bed.pumpShell(t);
  await Bed.openSection(t, 'list');
  await Bed.down(t);
  await Bed.picture(t, 'phase3/list_1_first_focus');
  await Bed.down(t, times: 2);
  await Bed.right(t);
  await Bed.picture(t, 'phase3/list_2_card_button');

  await Bed.pumpShell(t);
  await Bed.openSection(t, 'history');
  await Bed.down(t, times: 3);
  await Bed.picture(t, 'phase3/history_1_row');
  await Bed.right(t, times: 2);
  await Bed.picture(t, 'phase3/history_2_row_button');
}

Future<void> lookAtPhase4(WidgetTester t) async {
  await Bed.pumpShell(t);
  await Bed.push(t, DetailsPage(media: Bed.catalogue[0]));
  await Bed.down(t);
  await Bed.picture(t, 'phase4/film_1_first_focus');
  await Bed.down(t, times: 2);
  await Bed.right(t, times: 2);
  await Bed.picture(t, 'phase4/film_2_cast');

  await Bed.pumpShell(t);
  await Bed.push(t, DetailsPage(media: Bed.catalogue[81]));
  await Bed.down(t);
  for (var i = 0; i < 8 && !Bed.focused().contains('Play E'); i++) {
    await Bed.down(t);
  }
  await Bed.right(t, times: 2);
  await Bed.settle(t, rounds: 2);
  await Bed.picture(t, 'phase4/series_1_episode_picker');

  await Bed.pumpShell(t);
  await Bed.push(t, const PersonPage(id: 500, name: 'Mara Ellison', profilePath: '/f500.jpg'));
  await Bed.down(t, times: 3);
  await Bed.picture(t, 'phase4/person_1');

  await Bed.overflows(() async {
    await Bed.pumpShell(t);
    await Bed.push(t, SourcesPage(media: Bed.catalogue[0]));
    await Bed.down(t, times: 2);
    await Bed.picture(t, 'phase4/sources_1');
  });

  await Bed.pumpShell(t);
  await Bed.openSection(t, 'search');
  t.testTextInput.enterText('night ${OnScreens.current.name}');
  await t.sendKeyEvent(LogicalKeyboardKey.enter);
  await Bed.settle(t);
  await Bed.picture(t, 'phase4/search_1_typing');
  await Bed.down(t, times: 2);
  await Bed.picture(t, 'phase4/search_2_results');

  await Bed.pumpShell(t);
  await Bed.down(t, times: 2);
  final was = AppSettings.p2pStreaming.value;
  AppSettings.p2pStreaming.value = false;
  allowP2p(FocusManager.instance.primaryFocus!.context!).ignore();
  await Bed.settle(t, rounds: 4);
  await Bed.right(t);
  await Bed.picture(t, 'phase4/dialog_p2p_allow');
  await Bed.back(t);
  AppSettings.p2pStreaming.value = was;
}

Future<void> lookAtPhase5(WidgetTester t) async {
  final phone = OnScreens.current.size.width < 640;
  await Bed.openPlayer(t);
  await Bed.down(t);
  await Bed.picture(t, 'phase5/player_1_controls');
  await Bed.up(t);
  await Bed.picture(t, 'phase5/player_2_seek_bar');
  await Bed.up(t, times: 3);
  await Bed.picture(t, 'phase5/player_3_top');
  await t.sendKeyEvent(LogicalKeyboardKey.keyS);
  await Bed.settle(t, rounds: 3);
  await Bed.picture(t, 'phase5/player_4_menu_sources');
  await Bed.back(t);
  await t.sendKeyEvent(LogicalKeyboardKey.keyC);
  await Bed.settle(t, rounds: 3);
  await Bed.picture(t, 'phase5/player_5_menu_subtitles');
  await Bed.up(t);
  await Bed.ok(t);
  await Bed.settle(t, rounds: 3);
  await Bed.picture(t, 'phase5/player_6_subtitle_sync');
  await Bed.closePlayer(t);

  await Bed.openPlayer(t, series: true);
  await Bed.down(t);
  await t.sendKeyEvent(LogicalKeyboardKey.keyE);
  await Bed.settle(t, rounds: 4);
  await Bed.picture(t, 'phase5/player_7_episodes');
  await Bed.down(t, times: 3);
  await Bed.picture(t, 'phase5/player_8_episodes_down');
  await Bed.closePlayer(t);

  if (phone) return;
  await Bed.openPlayer(t);
  await t.sendKeyEvent(LogicalKeyboardKey.keyM);
  await Bed.settle(t, rounds: 5);
  await Bed.down(t);
  await Bed.left(t, times: 25);
  for (var i = 0; i < 20 && !Bed.focused().contains('_RailFloating'); i++) {
    await Bed.down(t);
  }
  await Bed.ok(t);
  await Bed.picture(t, 'phase5/mini_1_focus');
  MiniPlayer.close();
  await Bed.settle(t, rounds: 3);
}

Future<void> lookAtPhase6(WidgetTester t) async {
  for (final page in phase6Pages.entries) {
    await page.value(t);
    final name = page.key.toLowerCase().replaceAll(RegExp('[^a-z0-9]+'), '_');
    await Bed.down(t);
    await Bed.picture(t, 'phase6/${name}_1');
    await Bed.down(t, times: 2);
    await Bed.right(t);
    await Bed.picture(t, 'phase6/${name}_2');
    t.takeException();
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> lookAtPhase7(WidgetTester t) async {
  for (final page in phase7Pages.entries) {
    if (cannotBeBuiltHere(page.key)) continue;
    Future<void> look() async {
      await page.value(t);
      final name = page.key.toLowerCase().replaceAll(RegExp('[^a-z0-9]+'), '_');
      await Bed.dpadMode(t);
      await Bed.settle(t, rounds: 2);
      if (page.key.contains('reader')) await Bed.ok(t);
      await Bed.down(t);
      await Bed.picture(t, 'phase7/${name}_1');
      await Bed.down(t, times: 2);
      await Bed.right(t);
      await Bed.picture(t, 'phase7/${name}_2');
      await quiet(t);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(milliseconds: 100));
    }

    final barTooWide = page.key == 'Music, with a song on' && OnScreens.current.size.width >= 1100 && OnScreens.current.size.width < 1340;
    if (barTooWide) {
      await Bed.overflows(look);
    } else {
      await look();
    }
  }
}

Future<void> lookAtPhase8(WidgetTester t) async {
  for (final page in phase8Pages.entries) {
    await page.value(t);
    final name = page.key.toLowerCase().replaceAll(RegExp('[^a-z0-9]+'), '_');
    await Bed.picture(t, 'phase8/${name}_1_tab');
    await (OnScreens.current.size.width < 640 ? Bed.down(t) : Bed.right(t));
    await Bed.down(t, times: 2);
    await Bed.picture(t, 'phase8/${name}_2');
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(milliseconds: 100));
  }
}

