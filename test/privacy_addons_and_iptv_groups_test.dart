import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/core/nav_sections.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/live_tv/live_favorites.dart';
import 'package:vyse_tv/data/sources/debrid/debrid.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.initialize();
    LiveFavorites.debugReset();
  });

  test('Privacy toggles gate Live TV nav and Debrid cleanly', () {
    expect(NavLayout.visible.any((n) => n.id == 'live'), isTrue);

    AppSettings.disableLiveTvSources.set(true);
    expect(NavLayout.visible.any((n) => n.id == 'live'), isFalse);

    AppSettings.disableLiveTvSources.set(false);
    expect(NavLayout.visible.any((n) => n.id == 'live'), isTrue);

    AppSettings.debridProvider.set(DebridProvider.realDebrid.id);
    AppSettings.debridOn.set(true);
    Debrid.keyed.value = {DebridProvider.realDebrid};
    expect(Debrid.active, isTrue);

    AppSettings.disableTorrentDebrid.set(true);
    expect(Debrid.active, isFalse);

    AppSettings.disableTorrentDebrid.set(false);
    Debrid.keyed.value = const {};
    AppSettings.debridProvider.set('');
  });

  test('Debrid syncSnapshot returns empty unless syncDebridKeys opt-in is enabled', () async {
    AppSettings.syncDebridKeys.set(false);
    expect(await Debrid.syncSnapshot(), isEmpty);
  });

  test('LiveFavorites supports custom groups and round-trips JSON', () {
    const ch1 = FavoriteChannel(key: 'p1|1', title: 'beIN Sports 1', url: 'https://example.com/1.m3u8');
    const ch2 = FavoriteChannel(key: 'p1|2', title: 'BBC World', url: 'https://example.com/2.m3u8');

    LiveFavorites.toggleChannel(ch1);
    LiveFavorites.toggleChannel(ch2);
    expect(LiveFavorites.groups, ['General']);

    LiveFavorites.setGroup('p1|1', 'Sports');
    LiveFavorites.setGroup('p1|2', 'News & Documentary');

    expect(LiveFavorites.groups, containsAll(['Sports', 'News & Documentary']));
    final restored = FavoriteChannel.fromJson(LiveFavorites.saved.value.firstWhere((c) => c.key == 'p1|1').toJson());
    expect(restored?.group, 'Sports');
  });

  test('Spoiler guard and Copy/Download privacy flags default off and persist', () {
    expect(AppSettings.hideSpoilers.value, isFalse);
    expect(AppSettings.hideCopyAndDownload.value, isFalse);
    expect(AppSettings.addonsAutoUpdate.value, isTrue);

    AppSettings.hideSpoilers.set(true);
    AppSettings.hideCopyAndDownload.set(true);
    AppSettings.addonsAutoUpdate.set(false);

    expect(AppSettings.hideSpoilers.value, isTrue);
    expect(AppSettings.hideCopyAndDownload.value, isTrue);
    expect(AppSettings.addonsAutoUpdate.value, isFalse);

    AppSettings.hideSpoilers.set(false);
    AppSettings.hideCopyAndDownload.set(false);
    AppSettings.addonsAutoUpdate.set(true);
  });
}
