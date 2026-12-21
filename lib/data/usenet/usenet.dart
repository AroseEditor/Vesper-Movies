
import 'dart:async';

import 'package:flutter/widgets.dart';

import '../app_settings.dart';
import 'newznab.dart';
import 'usenet_engine.dart';
import 'usenet_play.dart';
import 'usenet_release.dart';
import 'usenet_search.dart';
import 'usenet_sources.dart';
import 'usenet_stats.dart';

class Usenet {
  Usenet._();

  static bool _started = false;

  static Future<void> initialize() async {
    if (_started) return;
    _started = true;
    await UsenetSourcesStore.load().timeout(const Duration(seconds: 5), onTimeout: () {});
    await UsenetReleases.load();
    unawaited(Newznab.instance.load());
    _connectStatistics();
    AppLifecycleListener(
      onHide: () {
        UsenetPlay.cancelPrefetch();
        unawaited(UsenetEngine.instance.backgrounded());
        unawaited(UsenetStats.instance.flush());
      },
      onShow: () => unawaited(UsenetEngine.instance.foregrounded()),
    );
    if (AppSettings.usenetPrewarm.value) unawaited(UsenetEngine.instance.foregrounded());
    void restart() => unawaited(UsenetEngine.instance.settingsChanged().then((_) => UsenetEngine.instance.foregrounded()));
    AppSettings.usenetProfile.addListener(restart);
    AppSettings.usenetCacheNzb.addListener(restart);
  }

  static void _connectStatistics() {
    final stats = UsenetStats.instance;
    Newznab.onRequest = stats.indexerRequest;
    UsenetSearch.onSearch = stats.indexerSearch;
    UsenetEngine.instance.onProviderReport = (servers, report, {required refused, kind, required content}) =>
        stats.providerReport(servers, report, refused: refused, failureKind: kind, contentKind: content);
    UsenetPlay.onOpened = (s, session) {
      final nzb = s.nzbUrl;
      if (nzb != null && !session.nzbFromCache) stats.grab(nzb);
    };
    UsenetPlay.onPlayed = (s) {
      if (s.nzbUrl case final nzb?) stats.played(nzb);
    };
    UsenetPlay.onUnplayable = (s, kind) {
      if (s.nzbUrl case final nzb?) stats.unavailable(nzb, kind);
    };
    void known() => stats.knownProviders(UsenetSourcesStore.current.value.providers);
    known();
    UsenetSourcesStore.current.addListener(known);
  }

  static Future<void> reset() async {
    UsenetPlay.cancelPrefetch();
    await UsenetEngine.instance.stop();
    await UsenetSourcesStore.clear();
    await Newznab.instance.clear();
    await UsenetReleases.clear();
    await UsenetStats.instance.clearAll();
    await UsenetDiagnostics.instance.clear();
    UsenetSearch.instance.forget();
  }
}
