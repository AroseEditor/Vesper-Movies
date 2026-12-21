
import 'dart:async';

import '../../data/lan_sync/lan_bubble_sync.dart';
import '../../data/app_settings.dart';
import '../../data/audiobooks/audiobook_player.dart';
import '../../data/catalog/tmdb.dart' show MyList;
import '../../data/live_tv/live_favorites.dart';
import '../../data/manga/manga_library.dart' show MangaFavorites, MangaHistory;
import '../../data/manga/sites/site_list.dart' show MangaSites;
import '../../data/merge/cross_source_merge.dart' show MergedMangaLinks, MergedNovelLinks;
import '../../data/novel/novel_library.dart' show NovelFavorites, NovelHistory, NovelReaderSettings, NovelSourcesPrefs;
import '../../data/radio/radio_library.dart' show RadioLibrary;
import '../../data/radio/radio_player.dart' show RadioPlayer;
import '../../data/translation/translation_settings.dart' show AiTranslationSettings;
import '../../data/music/music_library.dart';
import '../../data/music/music_player.dart';
import '../../data/playback/watch_progress.dart';
import '../../data/profiles/profiles.dart';
import '../../data/trackers/tracker_hub.dart';
import '../home/up_next.dart';
import '../player/player_page.dart' show MiniPlayer;

Future<void> switchProfile(String id) async {
  if (id == Profiles.active.value) return;
  MiniPlayer.close();
  await Future.wait([
    MusicPlayer.stopIfAny().catchError((Object _) {}),
    AudiobookPlayer.stopIfAny().catchError((Object _) {}),
    RadioPlayer.stopIfAny().catchError((Object _) {}),
  ]);
  LanBubbleSync.pause();
  try {
    await Profiles.swapTo(id);
    AppSettings.reload();
    await Future.wait([
      WatchProgress.reload(),
      UpNext.reload(),
      MyList.reload(),
      MusicLibrary.reload(),
      MangaFavorites.reload(),
      MangaSites.reload(),
      NovelFavorites.reload(),
      NovelSourcesPrefs.reload(),
      NovelReaderSettings.reload(),
      MergedNovelLinks.reload(),
      MergedMangaLinks.reload(),
      RadioLibrary.reload(),
      AiTranslationSettings.reload(),
      LiveFavorites.reload(),
      AudiobookPlayer.reloadRecents(),
      TrackerHub.reload(),
    ].map((f) => f.catchError((Object _) {})));
    MangaHistory.reload();
    NovelHistory.reload();
  } finally {
    await LanBubbleSync.resume();
  }
}
