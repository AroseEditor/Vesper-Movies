import 'dart:async';

import 'core/accent.dart';
import 'data/sync/sync_source.dart';
import 'data/lan_sync/lan_bubble_sync.dart';
import 'data/sources/addons.dart' show Addons;
import 'data/sources/badges.dart' show Badges;
import 'data/audiobooks/audiobook_player.dart' show AudiobookPlayer;
import 'data/live_tv/live_favorites.dart' show LiveFavorites;
import 'services/iptv/iptv_settings.dart' show IptvSettings;
import 'services/iptv/iptv_storage.dart' show IptvStore;
import 'services/iptv/m3u_store.dart' show M3uStore;
import 'data/discord/discord_presence.dart' show DiscordPresence;
import 'data/playback/now_playing.dart';
import 'data/usage/usage_count.dart';
import 'data/manga/manga_library.dart' show MangaFavorites, MangaHistory;
import 'data/manga/sites/site_list.dart' show MangaSites;
import 'data/merge/cross_source_merge.dart' show MergedMangaLinks, MergedNovelLinks;
import 'data/novel/local_epub.dart';
import 'data/novel/novel_library.dart' show NovelFavorites, NovelHistory, NovelReaderSettings, NovelSourcesPrefs;
import 'data/radio/radio_library.dart' show RadioLibrary;
import 'data/translation/local_model_manager.dart' show LocalModelManager;
import 'data/translation/translation_settings.dart' show AiTranslationSettings;
import 'data/app_settings.dart';
import 'data/net.dart' show EncryptedDns;
import 'data/catalog/tmdb.dart' show MyList;
import 'data/catalog/tmdb_key.dart' show TmdbKey;
import 'data/downloads/downloads.dart';
import 'data/music/music_downloads.dart' show MusicDownloads;
import 'data/usenet/usenet.dart';
import 'data/sources/torrents.dart' show Torrents;
import 'data/music/music_library.dart' show MusicLibrary;
import 'data/sources/debrid/debrid.dart' show Debrid;
import 'data/sources/film_sources/febbox_account.dart' show FebBox;
import 'data/playback/watch_progress.dart';
import 'data/trackers/tracker_hub.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import 'core/frame_timing.dart';
import 'core/selftest.dart';
import 'core/platform/smooth_motion.dart';
import 'core/interface_scale.dart';
import 'core/layout.dart';
import 'core/platform/window_background.dart';
import 'core/lean.dart';
import 'core/nav.dart' show rootNavigatorKey;
import 'core/logs/perf.dart';
import 'core/logs/stalls.dart';
import 'core/logs/start_log.dart';
import 'core/theme.dart';
import 'core/tv_theme.dart' show tvLook;
import 'dpad/dpad_root.dart';
import 'dpad/gamepad.dart';
import 'dpad/input_mode_tracker.dart';
import 'core/platform/apple_tv.dart';
import 'core/platform/computer_prefs.dart';
import 'core/platform/device_performance.dart';
import 'core/platform/platform_detector.dart' show PlatformDetector, TvDetectionService;
import 'core/platform/webos.dart';
import 'core/platform/tizen_tv.dart';
import 'core/platform/tv_secrets.dart';
import 'core/platform/webos_window.dart';
import 'screens/home/up_next.dart' show UpNext;
import 'screens/shell/intro_screen.dart';
import 'screens/shell/shell.dart' show WindowBarLayer;
import 'data/profiles/profiles.dart';
import 'widgets/common.dart' show showToast;
import 'widgets/section_chrome.dart' show NetImage;
import 'services/iptv/iptv_settings.dart';

void _hideSystemBars() => SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

void _safely(FutureOr<void> Function() step) {
  try {
    final started = step();
    if (started is Future<void>) unawaited(started.then<void>((_) {}, onError: _startFailed));
  } catch (e, s) {
    _startFailed(e, s);
  }
}

void _startFailed(Object e, StackTrace s) => StartLog.failed('a part of the start', e, s);

Future<void> main() async {
  final selfTest = SelfTest.asked;
  if (selfTest != null) await SelfTest.run(selfTest);
  VesperBinding.ensureInitialized();
  try {
    await _prepare();
  } catch (e, s) {
    StartLog.failed('the start', e, s);
  }
  NetImage.headersFor = MangaSites.headersFor;
  NetImage.localFile = LocalEpubs.fileFor;
  runApp(const VesperApp());
  Gamepad.instance.start();
  if (WebOS.isTv) WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(WebosWindow.keepBackKey()));
  confirmRendererOnceDrawn();
  startPerfLog();
  StallLog.start();
  Timer(const Duration(seconds: 6), DiscordPresence.startForApp);
  _tellOfRepair();
}

Future<void> _prepare() async {
  ComputerPrefs.install();
  if (LinuxTv.isTv) TvSecrets.install();
  AppleTv.install();
  await Profiles.prepare();
  if (!kIsWeb && (defaultTargetPlatform == TargetPlatform.android || LinuxTv.isTv || AppleTv.isTv)) {
    await Future.wait([
      TvDetectionService.getInstance().then((_) {}, onError: (Object _) {}),
      DevicePerformance.getInstance().then((_) {}, onError: (Object _) {}),
    ]);
  }
  if (!kIsWeb && !AppleTv.isTv && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS)) {
    _hideSystemBars();
    SystemChrome.setSystemUIChangeCallback((barsShowing) async {
      if (barsShowing) Future.delayed(const Duration(seconds: 3), _hideSystemBars);
    });
    AppLifecycleListener(onResume: _hideSystemBars);
  }
  await StartLog.step('the Live TV settings', IptvSettings.initialize);
  await StartLog.step('the settings', AppSettings.initialize);
  _safely(SmoothMotion.start);
  _safely(EncryptedDns.start);
  _safely(NetImage.installCache);
  _safely(Lean.decide);
  await StartLog.step('the torrent engine', Torrents.initialize);
  _safely(Downloads.instance.initialize);
  _safely(Addons.start);
  _safely(Badges.start);
  await Future.wait([
    for (final step in <Future<Object?>>[
    WatchProgress.initialize(),
    UpNext.initialize(),
    MyList.initialize(),
    MusicLibrary.initialize(),
    NovelFavorites.reload(),
    LocalEpubs.initialize(),
    NovelSourcesPrefs.reload(),
    NovelReaderSettings.reload(),
    MergedNovelLinks.reload(),
    MergedMangaLinks.reload(),
    RadioLibrary.reload(),
    AiTranslationSettings.reload(),
    LocalModelManager.instance.refresh(),
    Debrid.initialize(),
    FebBox.initialize(),
    TmdbKey.initialize(),
    Usenet.initialize(),
    ])
      step.then<void>((_) {}, onError: _startFailed),
  ]);
  _safely(NowPlaying.start);
  _safely(UsageCount.start);
  _safely(MusicDownloads.ensureWired);
  final syncSources = <SyncSource>[
    SyncSource(
      kind: 'progress',
      snapshot: WatchProgress.syncSnapshot,
      apply: WatchProgress.syncApply,
      changes: WatchProgress.entries,
      timeOf: (d) => (d['u'] as num?)?.toInt(),
      merge: WatchProgress.syncMerge,
    ),
    SyncSource(
      kind: 'mylist',
      snapshot: MyList.syncSnapshot,
      apply: MyList.syncApply,
      changes: MyList.items,
      timeOf: (d) => (d['a'] as num?)?.toInt(),
    ),
    SyncSource(
      kind: 'settings',
      snapshot: AppSettings.syncSnapshot,
      apply: AppSettings.syncApply,
      changes: AppSettings.anySynced,
      remoteWinsFirst: true,
    ),
    SyncSource(kind: 'manga_fav', snapshot: MangaFavorites.syncSnapshot, apply: MangaFavorites.syncApply, changes: MangaFavorites.items),
    SyncSource(
      kind: 'manga_read',
      snapshot: MangaHistory.syncSnapshot,
      apply: MangaHistory.syncApply,
      changes: MangaHistory.revision,
      timeOf: (d) => (d['t'] as num?)?.toInt(),
    ),
    SyncSource(
      kind: 'manga_sites',
      snapshot: MangaSites.syncSnapshot,
      apply: MangaSites.syncApply,
      changes: MangaSites.changes,
      remoteWinsFirst: true,
    ),
    SyncSource(kind: 'novel_fav', snapshot: NovelFavorites.syncSnapshot, apply: NovelFavorites.syncApply, changes: NovelFavorites.items),
    SyncSource(
      kind: 'novel_read',
      snapshot: NovelHistory.syncSnapshot,
      apply: NovelHistory.syncApply,
      changes: NovelHistory.revision,
      timeOf: (d) => (d['t'] as num?)?.toInt(),
    ),
    SyncSource(
      kind: 'novel_prefs',
      snapshot: NovelSourcesPrefs.syncSnapshot,
      apply: NovelSourcesPrefs.syncApply,
      changes: NovelSourcesPrefs.changes,
      remoteWinsFirst: true,
    ),
    SyncSource(kind: 'live_fav', snapshot: LiveFavorites.syncSnapshot, apply: LiveFavorites.syncApply, changes: LiveFavorites.changes),
    SyncSource(
      kind: 'iptv_settings',
      snapshot: IptvSettings.syncSnapshot,
      apply: IptvSettings.syncApply,
      changes: IptvSettings.changeNotifier,
      remoteWinsFirst: true,
    ),
    SyncSource(kind: 'iptv_portals', snapshot: IptvStore.syncSnapshot, apply: IptvStore.syncApply, changes: IptvStore.changes),
    SyncSource(kind: 'iptv_m3u', snapshot: M3uStore.syncSnapshot, apply: M3uStore.syncApply, changes: M3uStore.changes),
    SyncSource(kind: 'radio_fav', snapshot: RadioLibrary.syncSnapshot, apply: RadioLibrary.syncApply, changes: RadioLibrary.favorites),
    SyncSource(kind: 'radio_custom', snapshot: RadioLibrary.syncCustomSnapshot, apply: RadioLibrary.syncCustomApply, changes: RadioLibrary.custom),
    SyncSource(kind: 'radio_recents', snapshot: RadioLibrary.syncRecentsSnapshot, apply: RadioLibrary.syncRecentsApply, changes: RadioLibrary.recents),
    SyncSource(kind: 'novel_merged', snapshot: MergedNovelLinks.syncSnapshot, apply: MergedNovelLinks.syncApply, changes: MergedNovelLinks.revision),
    SyncSource(kind: 'manga_merged', snapshot: MergedMangaLinks.syncSnapshot, apply: MergedMangaLinks.syncApply, changes: MergedMangaLinks.revision),
    SyncSource(
      kind: 'audiobooks',
      snapshot: AudiobookPlayer.syncSnapshot,
      apply: AudiobookPlayer.syncApply,
      changes: AudiobookPlayer.syncRevision,
    ),
    SyncSource(
      kind: 'debrid_keys',
      snapshot: Debrid.syncSnapshot,
      apply: Debrid.syncApply,
      changes: Debrid.syncRevision,
      timeOf: (d) => (d['u'] as num?)?.toInt(),
    ),
    ...MusicLibrary.syncSources,
  ];
  unawaited(LanBubbleSync.initialize(syncSources));
  unawaited(TrackerHub.initialize());

  final cache = PaintingBinding.instance.imageCache;
  if (isDesktopNative || kIsWeb) {
    cache.maximumSizeBytes = 768 << 20;
    cache.maximumSize = 3000;
    if (isDesktopNative) {
      SystemChannels.skia.invokeMethod<void>('Skia.setResourceCacheMaxBytes', 1024 << 20);
    }
  } else if (DevicePerformance.isReduced) {
    cache.maximumSize = 400;
    cache.maximumSizeBytes = 64 << 20;
  } else if (PlatformDetector.isTV()) {
    cache.maximumSize = 500;
    cache.maximumSizeBytes = 128 << 20;
  } else {
    cache.maximumSizeBytes = 256 << 20;
  }

  if (isDesktopNative) {
    await windowManager.ensureInitialized();
    final options = WindowOptions(
      title: 'Vesper Movies',
      size: const Size(1440, 900),
      minimumSize: const Size(400, 640),
      center: true,
      backgroundColor: VesperColors.bg,
      titleBarStyle: TitleBarStyle.hidden,
    );
    windowManager.waitUntilReadyToShow(options, () async {
      await windowManager.show();
      await windowManager.focus();
      if (isMacNative) macFullScreen.value = await windowManager.isFullScreen();
    });
    if (isMacNative) windowManager.addListener(_MacFullScreenWatch());
    if (hasCustomWindowButtons) windowManager.addListener(_FullScreenWatch());
  }
}

void _tellOfRepair() {
  final repair = ComputerPrefs.repair;
  if (repair == null) return;
  final what = switch (repair.kind) {
    PrefsRepairKind.salvaged => "Vesper Movies's settings file was damaged. What could be read from it was kept.",
    PrefsRepairKind.fromCopy => "Vesper Movies's settings file was damaged. An earlier copy of it was put back.",
    PrefsRepairKind.startedNew => "Vesper Movies's settings file was damaged and couldn't be read, so Vesper Movies started as new.",
  };
  var tries = 0;
  Timer.periodic(const Duration(seconds: 3), (t) {
    final context = rootNavigatorKey.currentContext;
    if (++tries < 3 || context == null) {
      if (tries > 20) t.cancel();
      return;
    }
    t.cancel();
    try {
      showToast(context, Text(what), icon: Icons.build_circle_outlined, stay: const Duration(seconds: 10));
    } catch (_) {}
  });
}

class VesperApp extends StatelessWidget {
  const VesperApp({super.key, this.home = const IntroScreen()});

  final Widget home;

  @override
  Widget build(BuildContext context) => InputModeTracker(
        child: SystemColors(
          builder: (light, dark) => ListenableBuilder(
            listenable: Listenable.merge([AppSettings.themeId, AppSettings.themeMode, AppSettings.themeStyle]),
            builder: (context, _) => MaterialApp(
              title: 'Vesper Movies',
              navigatorKey: rootNavigatorKey,
              navigatorObservers: [WindowBarLayer.pages],
              debugShowCheckedModeBanner: false,
              theme: buildVyseTheme(brightness: Brightness.light, system: light),
              darkTheme: buildVyseTheme(brightness: Brightness.dark, system: dark),
              themeMode: switch (tvLook ? 'dark' : AppSettings.themeMode.value) {
                'light' => ThemeMode.light,
                'system' => ThemeMode.system,
                _ => ThemeMode.dark,
              },
              scrollBehavior: const VesperScrollBehavior(),
              home: home,
              builder: (context, child) {
                if (VesperColors.use(Theme.of(context).colorScheme)) {
                  WidgetsBinding.instance.addPostFrameCallback((_) => rebuildForTheme());
                }
                WindowBackground.follow(VesperColors.bg);
                return FrameTimingReadout(
                  child: InterfaceScale(
                    child: _TvTextSize(
                      child: MacFullScreenScope(child: withThemeAccent(DpadRoot(onBack: () => rootNavigatorKey.currentState?.maybePop(), child: WindowBarLayer(child: child ?? const SizedBox.shrink())))),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );
}

class _TvTextSize extends StatelessWidget {
  const _TvTextSize({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!LinuxTv.isTv) return child;
    return MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling), child: child);
  }
}

class _MacFullScreenWatch with WindowListener {
  @override
  void onWindowEnterFullScreen() => macFullScreen.value = true;

  @override
  void onWindowLeaveFullScreen() => macFullScreen.value = false;
}

class _FullScreenWatch with WindowListener {
  @override
  void onWindowEnterFullScreen() => windowFullScreen.value = true;

  @override
  void onWindowLeaveFullScreen() => windowFullScreen.value = false;
}
