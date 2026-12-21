// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/core/nav.dart';
import 'package:vyse_tv/core/nav_sections.dart';
import 'package:vyse_tv/data/anime/anilist.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/audiobooks/audiobook_player.dart';
import 'package:vyse_tv/data/downloads/downloads.dart';
import 'package:vyse_tv/data/manga/manga_library.dart';
import 'package:vyse_tv/data/music/music_library.dart';
import 'package:vyse_tv/models/audiobook/audiobook_model.dart';
import 'package:vyse_tv/models/manga/manga.dart';
import 'package:vyse_tv/models/manga/manga_chapter.dart';
import 'package:vyse_tv/models/music/music_track.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart';
import 'package:vyse_tv/data/updates/updater.dart';
import 'package:vyse_tv/data/playback/watch_progress.dart';
import 'package:vyse_tv/main.dart' show VesperApp;
import 'package:vyse_tv/dpad/dpad_reveal.dart';
import 'package:vyse_tv/dpad/dpad_root.dart';
import 'package:vyse_tv/dpad/dpad_traversal.dart';
import 'package:vyse_tv/dpad/focusable_wrapper.dart';
import 'package:vyse_tv/dpad/input_mode_tracker.dart';
import 'package:vyse_tv/screens/home/home_page.dart' show HomePage;
import 'package:vyse_tv/screens/player/player_page.dart';
import 'package:vyse_tv/screens/shell/shell.dart';

import 'bed/fake_anilist.dart';
import 'bed/fake_net.dart';
import 'bed/fake_tmdb.dart';
import 'bed/walker.dart';

export 'bed/fake_net.dart';
export 'bed/fake_tmdb.dart';

class Screen {
  const Screen(this.name, this.size);
  final String name;
  final Size size;

  String get tag => '${name}_${size.width.toInt()}x${size.height.toInt()}';

  @override
  String toString() => tag;
}

abstract final class Screens {
  static const desktop = Screen('desktop', Size(1440, 900));
  static const laptop = Screen('laptop', Size(1280, 720));
  static const tv = Screen('tv', Size(960, 540));
  static const phone = Screen('phone', Size(390, 844));

  static const windows = [desktop, laptop];

  static const android = [tv, phone];
}

class OnScreens extends TestVariant<Screen> {
  OnScreens(this.values);

  @override
  final List<Screen> values;

  static Screen current = Screens.desktop;

  @override
  String describeValue(Screen value) => value.tag;

  @override
  Future<Object?> setUp(Screen value) async {
    current = value;
    final view = TestWidgetsFlutterBinding.instance.platformDispatcher.implicitView!;
    view.physicalSize = value.size;
    view.devicePixelRatio = 1;
    debugDefaultTargetPlatformOverride = Bed.platform;
    return null;
  }

  @override
  Future<void> tearDown(Screen value, Object? memento) async {
    debugDefaultTargetPlatformOverride = null;
    TestWidgetsFlutterBinding.instance.platformDispatcher.implicitView!.reset();
  }
}

class _Paths extends PathProviderPlatform {
  _Paths(this.dir);
  final String dir;

  @override
  Future<String?> getTemporaryPath() async => dir;
  @override
  Future<String?> getApplicationSupportPath() async => dir;
  @override
  Future<String?> getApplicationDocumentsPath() async => dir;
  @override
  Future<String?> getApplicationCachePath() async => dir;
  @override
  Future<String?> getDownloadsPath() async => dir;
}

abstract final class Bed {
  static TargetPlatform platform = TargetPlatform.windows;

  static late FakeHttp http;
  static late FakeImages images;

  static final frame = GlobalKey(debugLabel: 'bed frame');

  static const pictureDir = 'docs/dpad/pictures';

  static final watchdog = <String>[];

  static Future<void> boot({required TargetPlatform as, FakeRoute? route, bool warm = true, bool returning = true}) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    platform = as;
    DpadRoot.watchdogLog = watchdog.add;
    HttpOverrides.global = http = FakeHttp((method, uri) => route?.call(method, uri) ?? fakeTmdb(method, uri) ?? _other(method, uri));
    CachedNetworkImageProvider.defaultCacheManager = images = FakeImages();

    final dir = Directory('build/dpad_bed')..createSync(recursive: true);
    final stale = File('${dir.path}/downloads.json');
    if (stale.existsSync()) stale.deleteSync();
    PathProviderPlatform.instance = _Paths(dir.absolute.path);
    _quietPlugins();

    await _fonts(dir);

    SharedPreferences.setMockInitialValues(returning ? _savedState() : {});
    await AppSettings.initialize();
    await WatchProgress.initialize();
    await MyList.initialize();

    PackageInfo.setMockInitialValues(appName: 'Vesper Movies', packageName: 'com.vyse.vyse_tv', version: '1.0.0', buildNumber: '3', buildSignature: '');
    final auto = AppSettings.updateAuto.value;
    AppSettings.updateAuto.value = false;
    await Updater.instance.initialize();
    AppSettings.updateAuto.value = auto;
    if (warm) await _warm();
  }

  static final catalogue = <Media>[
    for (final tv in const [false, true])
      for (var n = 0; n < 80; n++) Media.fromJson(fakeTitle(n, tv: tv), tv: tv),
  ];

  static int _handedOut = 0;

  static Media freshTitle({bool series = false}) => catalogue[(series ? 80 : 0) + 20 + (_handedOut++ % 60)];

  static Future<void> _warm() async {
    final f = HomeFeed.instance;
    await Future.wait<Object?>([
      f.hero(), f.topMoviesToday(), f.providers(), f.popularTv(), f.nowPlaying(), f.topTvToday(), f.anime(), f.topRated(), f.upcoming(), f.trendingToday(),
      for (final g in homeGenres) f.genre(g.id),
      for (final m in catalogue) ...[f.details(m), f.logo(m), f.phoneArt(m), f.because(m)],
      for (var id = 500; id < 512; id++) f.person(id),
    ]);
  }

  static final nativeCalls = <String>[];

  static final videoCalls = <String>[];

  static final exoCalls = <String>[];

  static final tvCalls = <String>[];

  static Future<void> tvEvent(WidgetTester t, String json) async {
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
      'vyse/webos_media/0/events',
      const StandardMethodCodec().encodeSuccessEnvelope(<String, Object?>{
        'type': 'event',
        'name': 'media',
        'data': {'json': json},
      }),
      (_) {},
    );
    await t.pump();
  }

  static final exoAnswers = <String, Object?>{};

  static final deviceAnswers = <String, Object?>{};

  static Future<void> exoEvent(WidgetTester t, String name, [Map<String, Object?>? data]) async {
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
      'vyse/exo_player/events',
      const StandardMethodCodec().encodeSuccessEnvelope(<String, Object?>{'type': 'event', 'name': name, 'data': ?data}),
      (_) {},
    );
    await t.pump();
  }

  static Future<void> videoEvent(WidgetTester t, String name, [Map<String, Object?>? data]) async {
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
      'vyse/mpv_player/events',
      const StandardMethodCodec().encodeSuccessEnvelope(<String, Object?>{'type': 'event', 'name': name, 'data': ?data}),
      (_) {},
    );
    await t.pump();
  }

  static Future<void> exoProperty(WidgetTester t, String name, Object? value) async {
    final asked = exoCalls.lastWhere((c) => c.startsWith('observeProperty ') && c.contains('name: $name,'));
    final id = int.parse(RegExp(r'id: (\d+)').firstMatch(asked)![1]!);
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
      'vyse/exo_player/events',
      const StandardMethodCodec().encodeSuccessEnvelope(<Object?>[id, value]),
      (_) {},
    );
    await t.pump();
  }

  static Future<void> videoProperty(WidgetTester t, String name, Object? value) async {
    final asked = videoCalls.lastWhere((c) => c.startsWith('observeProperty ') && c.contains('name: $name,'));
    final id = int.parse(RegExp(r'id: (\d+)').firstMatch(asked)![1]!);
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
      'vyse/mpv_player/events',
      const StandardMethodCodec().encodeSuccessEnvelope(<Object?>[id, value]),
      (_) {},
    );
    await t.pump();
  }

  static final videoProperties = <String, String>{};

  static final audioCalls = <String>[];

  static Future<void> audioProperty(WidgetTester t, String core, String name, Object? value) async {
    final asked = audioCalls.lastWhere((c) => c.startsWith('$core observeProperty ') && c.contains('name: $name,'));
    final id = int.parse(RegExp(r'id: (\d+)').firstMatch(asked)![1]!);
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
      'vyse/$core/events',
      const StandardMethodCodec().encodeSuccessEnvelope(<Object?>[id, value]),
      (_) {},
    );
    await t.pump();
  }

  static void _quietPlugins() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const methods = StandardMethodCodec();
    const messages = StandardMessageCodec();
    messenger.allMessagesHandler = (channel, handler, message) {
      if (handler != null) return handler(message);
      if (channel.startsWith('flutter/')) return messenger.delegate.send(channel, message);
      if (channel.startsWith('vyse/') && message != null) {
        try {
          final call = methods.decodeMethodCall(message);
          nativeCalls.add('$channel ${call.method} ${call.arguments ?? ''}'.trim());
        } catch (_) {
          nativeCalls.add(channel);
        }
      } else {
        nativeCalls.add(channel);
      }
      if (channel.startsWith('dev.flutter.pigeon.')) return Future.value(messages.encodeMessage(<Object?>[null]));
      if ((channel.startsWith('vyse/mpv') || channel.startsWith('vyse/exo_player')) && message != null) {
        try {
          final call = methods.decodeMethodCall(message);
          if (channel == 'vyse/mpv_player') videoCalls.add('${call.method} ${call.arguments ?? ''}'.trim());
          if (channel == 'vyse/exo_player') exoCalls.add('${call.method} ${call.arguments ?? ''}'.trim());
          if (channel.startsWith('vyse/mpv_audio')) audioCalls.add('${channel.substring('vyse/'.length)} ${call.method} ${call.arguments ?? ''}'.trim());
          if (call.method == 'initialize') return Future.value(methods.encodeSuccessEnvelope(true));
          if (channel == 'vyse/exo_player' && exoAnswers.containsKey(call.method)) return Future.value(methods.encodeSuccessEnvelope(exoAnswers[call.method]));
          if (channel == 'vyse/mpv_player' && call.method == 'getProperty') {
            final name = (call.arguments as Map?)?['name'];
            if (videoProperties.containsKey(name)) return Future.value(methods.encodeSuccessEnvelope(videoProperties[name]));
          }
        } catch (_) {}
      }
      if (channel.startsWith('vyse/webos_media') && message != null) {
        try {
          final call = methods.decodeMethodCall(message);
          if (!channel.endsWith('/events')) tvCalls.add('${call.method} ${call.arguments ?? ''}'.trim());
          if (call.method == 'initialize') return Future.value(methods.encodeSuccessEnvelope(true));
        } catch (_) {}
      }
      if (channel == 'webos/exported_windows' && message != null) {
        try {
          final call = methods.decodeMethodCall(message);
          tvCalls.add('window ${call.method} ${call.arguments ?? ''}'.trim());
          if (call.method == 'create') return Future.value(methods.encodeSuccessEnvelope('window-1'));
        } catch (_) {}
      }
      if (channel == 'vyse/device' && message != null && deviceAnswers.isNotEmpty) {
        try {
          final call = methods.decodeMethodCall(message);
          if (deviceAnswers.containsKey(call.method)) return Future.value(methods.encodeSuccessEnvelope(deviceAnswers[call.method]));
        } catch (_) {}
      }
      return Future.value(methods.encodeSuccessEnvelope(null));
    };
  }

  static bool _anilist = false;

  static Future<void> withContent() async {
    _anilist = true;
    await Future.wait<Object?>([AniList.genres(), AniList.tags(), AniList.streamingSites()]);

    final dir = Directory.systemTemp.createTempSync('vyse_dpad_');
    final film = File('${dir.path}/Far Country.mkv')..writeAsBytesSync(const [0, 1, 2, 3]);
    Map<String, Object?> item(String id, String title, String state, {String? error, int received = 0, int total = 0, String? path}) => {
      'id': id,
      'title': title,
      'detail': '1080p',
      'poster': 'https://image.tmdb.org/t/p/w342/p$id.jpg',
      'kind': 'file',
      'url': 'https://files.example/$id.mkv',
      'path': path ?? '${dir.absolute.path}${Platform.pathSeparator}$title.mkv',
      'added': DateTime(2026, 11, 1).toIso8601String(),
      'state': state,
      'received': received,
      'total': total,
      'error': error,
    };
    File('${dir.path}/downloads.json').writeAsStringSync(jsonEncode([
      item('d1', 'Far Country', 'done', received: 4, total: 4, path: film.absolute.path),
      item('d2', 'Kite Season', 'paused', received: 300 << 20, total: 900 << 20),
      item('d3', 'The Lamplighter', 'failed', error: 'The file is no longer there', received: 10 << 20, total: 700 << 20),
    ]));
    final paths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(dir.absolute.path);
    await Downloads.instance.initialize();
    PathProviderPlatform.instance = paths;

    await MusicLibrary.initialize();
    for (final t in tracks.take(8)) {
      MusicLibrary.setLiked(t, true);
    }
    MusicLibrary.createPlaylist('Road trip', description: 'Made up for the tests', tracks: tracks.skip(4).take(10).toList());
    MusicLibrary.history.value = [for (final t in tracks.skip(10).take(6)) LikedSong(t, DateTime(2026, 11, 10))];
    await MangaFavorites.load();
    MangaFavorites.items.value = manga;
    AudiobookPlayer.instance.recents.value = [
      for (var i = 0; i < 2; i++) BookProgress(books[i], i, Duration(minutes: 12 + i * 9), 'Chapter ${i + 1}'),
    ];
  }

  static final tracks = <MusicTrack>[
    for (var i = 0; i < 120; i++)
      MusicTrack(
        id: 'song$i',
        title: const ['Kite Season', 'Blue Hour', 'Far Country', 'Marrow', 'Ninety East', 'Greywater', 'Last Light', 'Stillwater', 'The Fold', 'Glasshouse'][i % 10] + (i < 10 ? '' : ' (take ${i ~/ 10})'),
        artist: const ['The Lamplighters', 'Mara Ellison', 'Old Harbour'][i % 3],
        album: const ['Understory', 'Borrowed Time'][i % 2],
        coverUrl: 'https://img.music.example/cover$i.jpg',
        durationSeconds: 180 + i * 7,
      ),
  ];
  static final manga = <Manga>[
    for (var i = 0; i < 3; i++) Manga(id: 'manga$i', title: const ['Paper Lanterns', 'Iron Sparrow', 'Glass Orchard'][i], url: 'https://manga.example/series/$i'),
  ];
  static final chapters = <MangaChapter>[
    for (var i = 1; i <= 4; i++) MangaChapter(id: 'ch$i', rawName: 'Chapter $i', url: 'https://manga.example/series/0/chapter/$i'),
  ];

  static MangaChapter chapter(String name, {double? number, String? title}) =>
      MangaChapter(id: 'ch:$name', rawName: name, url: 'https://manga.example/series/0/${Uri.encodeComponent(name)}', number: number, name: title);
  static final bookChapters = <AudiobookChapter>[
    for (var i = 1; i <= 6; i++) AudiobookChapter(title: 'Chapter $i', url: 'https://books.example/0/chapter$i.mp3'),
  ];
  static final books = <Audiobook>[
    for (var i = 0; i < 3; i++)
      Audiobook(
        audioBookId: 'book$i',
        coverImage: 'https://img.books.example/cover$i.jpg',
        dynamicSlugId: 'slug$i',
        pageUrl: 'https://books.example/$i',
        source: 'made-up',
        title: const ['The Weather Station', 'Borrowed Time', 'Harbor of Stars'][i],
        uuid: 'uuid$i',
      ),
  ];

  static FakeReply? _other(String method, Uri uri) {
    if (uri.host == 'graphql.anilist.co' && _anilist) return FakeReply.json(fakeAniList());
    if (uri.host == 'fonts.gstatic.com') return FakeReply(200, File('test/dpad/fonts/Inter-Regular.ttf').readAsBytesSync(), type: 'font/ttf');
    final path = uri.path.toLowerCase();
    if (path.endsWith('.jpg') || path.endsWith('.jpeg') || path.endsWith('.png') || path.endsWith('.webp')) {
      return FakeReply(200, fakePicture('$uri'), type: 'image/png');
    }
    return null;
  }

  static Future<void> _fonts(Directory dir) async {
    final inter = File('test/dpad/fonts/Inter-Regular.ttf').readAsBytesSync();
    File('${dir.path}/Inter_regular_${sha256.convert(inter)}.ttf').writeAsBytesSync(inter);
    GoogleFonts.inter();
    await GoogleFonts.pendingFonts();
    final app = FontLoader('Inter');
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      app.addFont(Future.value(ByteData.sublistView(File('assets/fonts/Inter-$w.ttf').readAsBytesSync())));
    }
    await app.load();
    final icons = FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
    final roboto = FontLoader('Roboto');
    for (final face in ['Roboto-Regular.ttf', 'Roboto-Medium.ttf']) {
      roboto.addFont(Future.value(ByteData.sublistView(File('test/dpad/fonts/$face').readAsBytesSync())));
    }
    await roboto.load();
    final segoe = FontLoader('Segoe UI');
    for (final face in ['Roboto-Regular.ttf', 'Roboto-Medium.ttf']) {
      segoe.addFont(Future.value(ByteData.sublistView(File('test/dpad/fonts/$face').readAsBytesSync())));
    }
    await segoe.load();
  }

  static Map<String, Object> _savedState() {
    final now = DateTime.now();
    Media title(int n, {required bool tv}) => Media.fromJson(fakeTitle(n, tv: tv), tv: tv);
    final watching = [
      for (var i = 0; i < 6; i++)
        WatchEntry(
          media: title(30 + i, tv: i.isOdd),
          position: Duration(minutes: 12 + i * 7),
          duration: const Duration(minutes: 96),
          updated: now.subtract(Duration(days: i, hours: 2)),
          season: i.isOdd ? 1 : null,
          episode: i.isOdd ? 2 + i : null,
          episodeName: i.isOdd ? 'Chapter ${2 + i}' : null,
        ),
    ];
    final list = [
      for (var i = 0; i < 14; i++)
        {
          'm': {...fakeTitle(10 + i, tv: i % 3 == 0), 'title': fakeTitle(10 + i, tv: i % 3 == 0)[i % 3 == 0 ? 'name' : 'title'], 'tv': i % 3 == 0, 'date': '${2012 + i}-05-01'},
          'a': now.subtract(Duration(days: i * 3)).millisecondsSinceEpoch,
        },
    ];
    return {
      'watch.progress': jsonEncode([for (final e in watching) e.toJson()]),
      'mylist.items': jsonEncode(list),
    };
  }


  static Widget app(Widget home) => RepaintBoundary(key: frame, child: VesperApp(home: home));

  static Future<void> pumpShell(WidgetTester t) async {
    await t.pumpWidget(app(const AppShell()));
    await settle(t);
  }

  static Future<void> scrollHomeTo(WidgetTester t, Finder target) async {
    final home = find.byWidgetPredicate((w) => w.runtimeType.toString() == 'HomePage');
    final position = t.state<ScrollableState>(find.descendant(of: home, matching: find.byType(Scrollable)).first).position;
    bool built() {
      try {
        return target.evaluate().isNotEmpty;
      } catch (_) {
        return false;
      }
    }

    for (var i = 0; i < 30 && !built() && position.pixels < position.maxScrollExtent; i++) {
      position.jumpTo((position.pixels + position.viewportDimension / 2).clamp(0.0, position.maxScrollExtent));
      await realIo(t, wait: const Duration(milliseconds: 150));
      await settle(t, rounds: 2);
    }
    for (var i = 0; i < 6; i++) {
      await realIo(t, wait: const Duration(milliseconds: 150));
      await settle(t, rounds: 2);
    }
  }

  static Future<void> realIo(WidgetTester t, {bool Function()? until, Duration wait = const Duration(milliseconds: 400)}) async {
    if (until == null) {
      await t.runAsync(() => Future<void>.delayed(wait));
      await t.pump();
      return;
    }
    for (var i = 0; i < 50 && !until(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await t.pump();
    }
  }

  static bool get lookedForServers => find.textContaining('Looking for servers').evaluate().isEmpty;

  static Future<void> openSection(WidgetTester t, String id) async {
    final Finder item;
    if (OnScreens.current.size.width < 640) {
      final inBar = find.descendant(of: find.byType(BottomBar), matching: find.text(navItem(id).label));
      final more = find.descendant(of: find.byType(BottomBar), matching: find.text('More'));
      if (more.evaluate().isEmpty) {
        item = inBar;
        final bar = find.descendant(of: find.byType(BottomBar), matching: find.byType(Scrollable));
        t.state<ScrollableState>(bar).position.jumpTo(0);
        await t.pump();
        await t.scrollUntilVisible(item, 120, scrollable: bar);
      } else if (inBar.evaluate().isEmpty) {
        await t.tap(more);
        await settle(t);
        item = find.descendant(of: find.byType(BottomSheet), matching: find.text(navItem(id).label));
      } else {
        item = inBar;
      }
    } else {
      item = find.descendant(of: find.byType(SideRail), matching: find.byKey(ValueKey(id)));
    }
    await t.ensureVisible(item);
    await t.pump();
    expect(item.hitTestable(), findsOneWidget, reason: 'the navbar entry for "$id" cannot be pressed');
    await t.tap(item);
    await settle(t);
    if (id == 'servers') await realIo(t, until: () => lookedForServers);
  }

  static NavigatorState sectionNavigator(WidgetTester t) {
    final all = t.stateList<NavigatorState>(find.byType(Navigator)).toList();
    return all.lastWhere((n) => n != rootNavigatorKey.currentState);
  }

  static Future<void> push(WidgetTester t, Widget page) async {
    unawaited(sectionNavigator(t).push(ShellRoute<void>(child: page)));
    await settle(t);
  }

  static Future<void> openPlayer(WidgetTester t, {bool series = false, Media? media, PlayerEpisode? episode}) async {
    await pumpShell(t);
    unawaited(rootNavigatorKey.currentState!.push(MaterialPageRoute<void>(
      builder: (_) => PlayerPage(media: media ?? freshTitle(series: series), episode: series ? (episode ?? const PlayerEpisode(season: 1, number: 1)) : null),
    )));
    await settle(t, rounds: 6);
    expect(find.byType(PlayerPage), findsOneWidget);
  }

  static Future<void> closePlayer(WidgetTester t) async {
    for (var i = 0; i < 5 && find.byType(PlayerPage).evaluate().isNotEmpty; i++) {
      await back(t);
    }
    expect(find.byType(PlayerPage), findsNothing);
    await settle(t, rounds: 4);
  }

  static Future<void> settle(WidgetTester t, {int rounds = 8, Duration step = const Duration(milliseconds: 250)}) async {
    for (var i = 0; i < rounds; i++) {
      await _decode(t);
      await t.pump(step);
    }
    await _decode(t);
  }

  static Future<void> _decode(WidgetTester t) async {
    for (var i = 0; i < 80; i++) {
      await t.runAsync(() => Future<void>.delayed(i < 3 ? Duration.zero : const Duration(milliseconds: 3)));
      await t.pump();
      if (i >= 2 && imageCache.pendingImageCount == 0) return;
    }
  }


  static Future<void> dpadMode(WidgetTester t) async {
    InputModeTracker.reportNonPointerInput();
    await t.pump();
    await t.pump(const Duration(milliseconds: 250));
  }

  static FocusNode nodeOf(WidgetTester t, Finder finder) {
    final wrapper = find.descendant(of: finder, matching: find.byType(FocusableWrapper), matchRoot: true).first;
    return t.widget<Focus>(find.descendant(of: wrapper, matching: find.byType(Focus)).first).focusNode!;
  }

  static Future<void> focus(WidgetTester t, Finder finder) async {
    nodeOf(t, finder).requestFocus();
    await settle(t, rounds: 3);
  }

  static Future<void> press(WidgetTester t, LogicalKeyboardKey key, {int times = 1}) async {
    for (var i = 0; i < times; i++) {
      await t.sendKeyEvent(key);
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 20));
      await t.pump(const Duration(milliseconds: 300));
    }
  }

  static Future<void> down(WidgetTester t, {int times = 1}) => press(t, LogicalKeyboardKey.arrowDown, times: times);
  static Future<void> up(WidgetTester t, {int times = 1}) => press(t, LogicalKeyboardKey.arrowUp, times: times);
  static Future<void> left(WidgetTester t, {int times = 1}) => press(t, LogicalKeyboardKey.arrowLeft, times: times);
  static Future<void> right(WidgetTester t, {int times = 1}) => press(t, LogicalKeyboardKey.arrowRight, times: times);

  static Future<void> ok(WidgetTester t) async {
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(t);
  }

  static Future<void> back(WidgetTester t) async {
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t, rounds: 4);
  }

  static String focused() {
    final node = FocusManager.instance.primaryFocus;
    return node != null && Dpad.isStop(node) ? describeStop(node).$2 : 'nothing';
  }

  static Future<bool> anywhereOnHome(WidgetTester t, Finder f) async {
    final p = t.state<ScrollableState>(find.descendant(of: find.byType(HomePage), matching: find.byType(Scrollable)).first).position;
    final was = p.pixels;
    var found = false;
    for (var at = 0.0; !found; at += p.viewportDimension * .8) {
      p.jumpTo(at < p.maxScrollExtent ? at : p.maxScrollExtent);
      await settle(t, rounds: 2);
      found = f.evaluate().isNotEmpty;
      if (p.pixels >= p.maxScrollExtent) break;
    }
    p.jumpTo(was < p.maxScrollExtent ? was : p.maxScrollExtent);
    await settle(t, rounds: 2);
    return found;
  }

  static bool focusInView() {
    final node = FocusManager.instance.primaryFocus;
    if (node == null || !Dpad.isStop(node)) return false;
    final seen = DpadReveal.visibleArea(node.context!).inflate(1);
    final r = node.rect;
    return r.left >= seen.left && r.top >= seen.top && r.right <= seen.right && r.bottom <= seen.bottom;
  }


  static const baselineDir = 'docs/dpad/baseline';

  static Future<void> baseline(WidgetTester t, String name) async {
    final file = File('$baselineDir/${name}_${OnScreens.current.tag}.png');
    final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(frame));
    String? problem;
    await t.runAsync(() async {
      final image = await boundary.toImage();
      if (autoUpdateGoldenFiles) {
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        file
          ..createSync(recursive: true)
          ..writeAsBytesSync(png!.buffer.asUint8List());
        image.dispose();
        return;
      }
      if (!file.existsSync()) {
        debugPrint('no baseline for ${file.path}: nothing to compare with');
        image.dispose();
        return;
      }
      final codec = await ui.instantiateImageCodec(file.readAsBytesSync());
      final was = (await codec.getNextFrame()).image;
      if (was.width != image.width || was.height != image.height) {
        problem = '${file.path}: size is ${image.width}x${image.height}, the baseline is ${was.width}x${was.height}';
      } else {
        final a = (await image.toByteData())!.buffer.asUint8List(), b = (await was.toByteData())!.buffer.asUint8List();
        var changed = 0;
        for (var i = 0; i < a.length; i += 4) {
          if (a[i] != b[i] || a[i + 1] != b[i + 1] || a[i + 2] != b[i + 2] || a[i + 3] != b[i + 3]) changed++;
        }
        if (changed > 0) {
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          final now = File('$baselineDir/_changed/${file.uri.pathSegments.last}')
            ..createSync(recursive: true)
            ..writeAsBytesSync(png!.buffer.asUint8List());
          problem = '${file.path}: $changed pixels differ from the baseline (what it looks like now: ${now.path})';
        }
      }
      was.dispose();
      image.dispose();
    });
    if (problem != null) fail(problem!);
  }

  static Future<void> picture(WidgetTester t, String name) async {
    final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(frame));
    await t.runAsync(() async {
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      File('$pictureDir/${name}_${OnScreens.current.tag}.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }


  static Future<List<String>> overflows(Future<void> Function() body) async {
    final found = <String>[];
    final was = FlutterError.onError;
    FlutterError.onError = (details) {
      final text = details.exceptionAsString();
      if (text.contains('overflowed')) {
        final where = RegExp(r'file:///[^\s]+').firstMatch(details.toString())?.group(0) ?? '';
        found.add('$where: ${text.split('\n').first}');
      } else {
        was?.call(details);
      }
    };
    try {
      await body();
    } finally {
      FlutterError.onError = was;
    }
    return found;
  }
}
