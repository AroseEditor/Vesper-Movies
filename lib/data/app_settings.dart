import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/platform/platform_detector.dart' show PlatformDetector;

class AppTheme {
  const AppTheme(this.id, this.name, this.blurb, this.color, {this.solidColor, this.solidBlurb});
  final String id;
  final String name;
  final String blurb;
  final Color color;

  final Color? solidColor;
  final String? solidBlurb;

  Color get swatch => AppSettings.solidStyle ? (solidColor ?? color) : color;
  String get about => AppSettings.solidStyle ? (solidBlurb ?? blurb) : blurb;
}

const appThemes = [
  AppTheme('vyse', 'Vyse', 'The amber of the visor', Color(0xFFFFA53A), solidColor: Color(0xFFF1F1F1), solidBlurb: 'Your system colours, or monochrome like the logo'),
  AppTheme('crimson', 'Crimson', 'Cinema red', Color(0xFFE5383B)),
  AppTheme('abyss', 'Abyss', 'Clear blue', Color(0xFF3B82F6)),
  AppTheme('amber', 'Amber', 'Warm gold', Color(0xFFF59E0B)),
  AppTheme('bloom', 'Bloom', 'Soft rose', Color(0xFFEC4899)),
  AppTheme('canopy', 'Canopy', 'Emerald', Color(0xFF10B981)),
  AppTheme('glacier', 'Glacier', 'Cyan frost', Color(0xFF06B6D4)),
  AppTheme('violet', 'Violet', 'Dusk purple', Color(0xFF8B5CF6)),
];

class Setting<T> extends ValueNotifier<T> {
  Setting(this.key, this.fallback) : super(fallback);
  final String key;
  final T fallback;

  void set(T v) {
    value = v;
    AppSettings._save(key, v);
  }
}

class AppSettings {
  static SharedPreferences? _prefs;

  static final displayName = Setting<String>('profile.name', 'Guest');
  static final avatarUrl = Setting<String?>('profile.avatar', null);
  static final avatarLabel = Setting<String?>('profile.avatarLabel', null);

  static final themeId = Setting<String>('look.theme', 'vyse');
  static AppTheme get theme => appThemes.firstWhere((t) => t.id == themeId.value, orElse: () => appThemes.first);

  static final themeMode = Setting<String>('look.mode', 'dark');

  static final themeStyle = Setting<String>('look.style', 'glow');
  static bool get solidStyle => themeStyle.value == 'solid';

  static final phoneNav = Setting<String>('look.phoneNav', 'slide');

  static final uiScale = Setting<int>('device.scale', 100);

  static final navOrder = Setting<String>('look.navOrder', '');
  static final navOff = Setting<String>('look.navOff', '');

  static final homeCards = Setting<String>('look.home.cards', 'classic');
  static final homeCardSize = Setting<String>('look.home.size', 'standard');
  static final homeHero = Setting<bool>('look.home.hero', true);
  static final homeCategories = Setting<bool>('look.home.categories', true);
  static final homeLogos = Setting<bool>('look.home.logos', true);
  static final homeAddonRows = Setting<bool>('look.home.addonRows', true);
  static final homePluginRows = Setting<bool>('look.home.pluginRows', true);

  static final homeNames = Setting<bool>('look.home.names', defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  static final franchise = Setting<bool>('look.franchise', true);

  static final unreleased = Setting<String>('look.unreleased', 'browse');

  static final myListGrid = Setting<bool>('list.grid', true);
  static final myListSort = Setting<int>('list.sort', 0);

  static final animeAdult = Setting<bool>('anime.adult', false);

  static final animeAudio = Setting<String>('anime.audio', '');

  static final addons = Setting<String>('addons.list', '[]');
  static final showAdultHomeCatalogs = Setting<bool>('addons.adultHome', true);

  static const bool defaultUserSourcesOnly = bool.fromEnvironment('USER_SOURCES_ONLY');
  static final userSourcesOnly = Setting<bool>('sources.userOnly', defaultUserSourcesOnly);

  static final streamingMode = Setting<bool>('play.streaming', true);
  static final autoNext = Setting<bool>('play.autoNext', true);
  static final autoplayBest = Setting<bool>('play.autoplayBest', false);
  static final autoplayOrder = Setting<String>('play.autoplayOrder', '');
  static final autoplayRest = Setting<bool>('play.autoplayRest', true);
  static final hideCamStreams = Setting<bool>('play.hideCam', false);
  static final autoSourceSwap = Setting<bool>('play.autoSourceSwap', true);
  static final reportedBadStreams = Setting<String>('play.badStreams', '[]');
  static final autoSubtitles = Setting<bool>('play.autoSubs', true);
  static bool get subtitlesEnabled {
    if (!autoSubtitles.value) return false;
    final lang = subtitleLanguage.value.trim().toLowerCase();
    return lang.isNotEmpty && lang != 'off' && lang != 'none';
  }
  static final avoidSoftwareAv1 = Setting<bool>('play.avoidSoftAv1', true);
  static final seekSeconds = Setting<int>('play.seek', 10);

  static final preferredQuality = Setting<String>('play.quality', 'best');

  static final autoNextSeconds = Setting<int>('play.autoNextSeconds', 10);

  static final audioLanguage = Setting<String>('play.audioLang', '');

  static final audioServers = Setting<bool>('play.audioServers', true);

  static final downloadFolder = Setting<String>('device.downloadFolder', '');

  static final smoothMotion = Setting<bool>('device.smoothMotion', true);

  static final videoBrightness = Setting<int>('device.brightness', 100);

  static final contentWarning = Setting<bool>('look.contentWarning', true);

  static final lastSources = Setting<String>('device.lastSources', '{}');
  static final skipButtonsOff = Setting<String>('play.skipOff', '');
  static final p2pStreaming = Setting<bool>('play.p2p', false);

  static final sourceOrder = Setting<String>('sources.order', '');
  static final sourcesOff = Setting<String>('sources.off', 'framextv');
  static final sourcesAllAtOnce = Setting<bool>('device.sourcesAllAtOnce', true);

  static final trackAniList = Setting<bool>('trackers.anilist', true);
  static final trackAniListManga = Setting<bool>('trackers.anilistManga', true);
  static final trackRewatches = Setting<bool>('trackers.rewatches', false);
  static final simklScrobble = Setting<bool>('trackers.simkl', true);
  static final simklList = Setting<bool>('trackers.simkl.list', true);
  static final simklHistory = Setting<bool>('trackers.simkl.history', false);
  static final traktScrobble = Setting<bool>('trackers.trakt', true);
  static final traktList = Setting<bool>('trackers.trakt.list', true);
  static final traktHistory = Setting<bool>('trackers.trakt.history', false);

  static final subtitleLanguage = Setting<String>('subs.lang', 'English');
  static final autoSyncSubtitles = Setting<bool>('subs.autoSync', true);
  static final subtitleSyncAi = Setting<bool>('device.subs.syncAi', false);
  static final subtitleSyncMemory = Setting<String>('device.subs.syncMemory', '{}');
  static final subtitleSize = Setting<int>('subs.size', PlatformDetector.isTV() ? 44 : 28);
  static final subtitleColor = Setting<int>('subs.color', 0xFFFFFFFF);
  static final subtitleBackground = Setting<int>('subs.bg', 75);
  static final subtitleFont = Setting<String>('subs.font', '');
  static final subtitleBold = Setting<bool>('subs.bold', true);
  static final subtitleItalic = Setting<bool>('subs.italic', false);
  static final subtitleBackColor = Setting<int>('subs.bgColor', 0xFF000000);
  static final subtitleOutline = Setting<int>('subs.outline', 25);
  static final subtitleOutlineColor = Setting<int>('subs.outlineColor', 0xFF000000);
  static final subtitleShadow = Setting<int>('subs.shadow', 10);
  static final subtitleShadowColor = Setting<int>('subs.shadowColor', 0xA0000000);
  static final subtitleBlur = Setting<int>('subs.blur', 0);
  static final subtitleSpacing = Setting<int>('subs.spacing', 0);
  static final subtitleTop = Setting<bool>('subs.top', false);
  static final subtitleLift = Setting<int>('subs.lift', 0);
  static final subtitleOnPicture = Setting<bool>('subs.onPicture', false);
  static final subtitleAss = Setting<String>('subs.ass', 'scale');

  static final audioDelayMs = Setting<int>('device.audioDelay', 0);
  static bool get passthroughStartsOn => defaultTargetPlatform == TargetPlatform.android && PlatformDetector.isTV();
  static final audioPassthrough = Setting<bool>('device.passthrough', passthroughStartsOn);
  static final audioChannels = Setting<String>('device.channels', 'original');
  static final hdrOutput = Setting<bool>('device.hdr', true);
  static final matchRefreshRate = Setting<bool>('device.matchRefresh', false);
  static final playerEngine = Setting<String>('device.engine', '');
  static final mpvHandOver = Setting<bool>('device.handOver', true);
  static final tvConverter = Setting<bool>('device.tvConverter', true);
  static final videoDecoding = Setting<String>('device.videoDecoding', 'auto');
  static final leanMotion = Setting<String>('device.lean', '');
  static final frameTiming = Setting<bool>('device.frameTiming', false);
  static final renderer = Setting<String>('device.renderer', '');
  static final pictureShape = Setting<String>('device.shape', 'fit');
  static final playSideways = Setting<bool>('device.playSideways', true);
  static final autoPip = Setting<bool>('device.autoPip', true);
  static final preferExternalPlayer = Setting<bool>('device.externalPlayer', false);
  static final externalPlayerName = Setting<String>('device.externalPlayerName', '');
  static final volumeLevelling = Setting<bool>('play.levelling', false);
  static final upscaler = Setting<String>('play.upscaler', 'none');
  static final ambientLight = Setting<bool>('play.ambient', false);

  static final musicAutoplay = Setting<bool>('music.autoplay', true);

  static final debridProvider = Setting<String>('device.debrid.provider', '');
  static final debridOn = Setting<bool>('device.debrid.on', true);

  static final updateAuto = Setting<bool>('device.update.auto', true);
  static final updateSkipped = Setting<String>('device.update.skipped', '');

  static final addonsRefreshed = Setting<int>('device.addons.refreshed', 0);
  static final addonsAutoUpdate = Setting<bool>('addons.autoUpdate', true);
  static final syncDebridKeys = Setting<bool>('sync.debridKeys', false);
  static final hideSpoilers = Setting<bool>('look.hideSpoilers', false);
  static final hideCopyAndDownload = Setting<bool>('play.hideCopyDownload', false);
  static final disableTorrentDebrid = Setting<bool>('play.disableTorrents', false);
  static final disableLiveTvSources = Setting<bool>('live.disabled', false);

  static final torrentMemory = Setting<int>('device.torrent.memory', 0);
  static final torrentPreload = Setting<int>('device.torrent.preload', 0);
  static final torrentConnections = Setting<int>('device.torrent.connections', 0);
  static final torrentUpload = Setting<bool>('device.torrent.upload', true);
  static final torrentTrackers = Setting<String>('play.trackers', '');
  static final publicTrackers = Setting<bool>('play.publicTrackers', true);

  static final usenetAllowPrivate = Setting<bool>('device.usenet.allowPrivateNetwork', false);
  static final usenetSearchUserAgent = Setting<String>('device.usenet.searchUserAgent', '');
  static final usenetDownloadUserAgent = Setting<String>('device.usenet.downloadUserAgent', '');
  static final usenetFallback = Setting<bool>('device.usenet.fallback', false);
  static final usenetFallbackMax = Setting<int>('device.usenet.fallbackMax', 5);
  static final usenetHoleFilling = Setting<bool>('device.usenet.holeFilling', false);
  static final usenetMaxMissing = Setting<int>('device.usenet.maxMissing', 5);
  static final usenetMaxConsecutiveMissing = Setting<int>('device.usenet.maxConsecutiveMissing', 2);
  static final usenetPrefetch = Setting<bool>('device.usenet.prefetch', false);
  static final usenetCacheNzb = Setting<bool>('device.usenet.cacheNzb', true);
  static final usenetFastMkv = Setting<bool>('device.usenet.fastMkv', true);
  static final usenetFastNzb = Setting<bool>('device.usenet.fastNzb', true);
  static final usenetPrewarm = Setting<bool>('device.usenet.prewarm', false);
  static final usenetProfile = Setting<String>('device.usenet.profile', 'balanced');
  static final usenetReadAhead = Setting<int>('device.usenet.readAhead', 0);
  static final usenetMaxConnections = Setting<int>('device.usenet.maxConnections', 0);

  static final dns = Setting<String>('device.dns', '');
  static final dnsUrl = Setting<String>('device.dns.url', '');

  static final discord = Setting<bool>('device.discord', true);
  static final discordTitles = Setting<bool>('device.discord.titles', true);

  static final gamepad = Setting<bool>('device.gamepad', true);

  static final usageCount = Setting<bool>('device.usageCount', true);

  static List<Setting<Object?>> get _all => [
        displayName, avatarUrl, avatarLabel, themeId, themeMode, themeStyle, phoneNav, uiScale, navOrder, navOff,
        homeCards, homeCardSize, homeHero, homeCategories, homeLogos, homeNames, homeAddonRows, homePluginRows, franchise, unreleased,
        addons, userSourcesOnly, showAdultHomeCatalogs, streamingMode, autoNext, autoplayBest, autoplayOrder, autoplayRest, hideCamStreams, autoSourceSwap, reportedBadStreams, autoSubtitles, avoidSoftwareAv1, seekSeconds, skipButtonsOff, p2pStreaming, sourceOrder, sourcesOff, sourcesAllAtOnce, trackAniList, trackAniListManga, trackRewatches, simklScrobble, simklList, simklHistory,
        traktScrobble, traktList, traktHistory,
        subtitleLanguage, autoSyncSubtitles, subtitleSyncAi, subtitleSyncMemory, subtitleSize, subtitleColor,
        subtitleBackground, subtitleFont, subtitleBold, subtitleItalic, subtitleBackColor, subtitleOutline, subtitleOutlineColor,
        subtitleShadow, subtitleShadowColor, subtitleBlur, subtitleSpacing, subtitleTop, subtitleLift, subtitleOnPicture, subtitleAss,
        audioDelayMs, audioPassthrough, audioChannels, hdrOutput, matchRefreshRate, playerEngine, mpvHandOver, tvConverter, videoDecoding, leanMotion, frameTiming, renderer, pictureShape, playSideways, autoPip, preferExternalPlayer, externalPlayerName, volumeLevelling,
        upscaler, ambientLight, musicAutoplay, debridProvider, debridOn, syncDebridKeys, addonsAutoUpdate, updateAuto, updateSkipped, addonsRefreshed,
        hideSpoilers, hideCopyAndDownload, disableTorrentDebrid, disableLiveTvSources,
        torrentMemory, torrentPreload, torrentConnections, torrentUpload, torrentTrackers, publicTrackers, myListGrid, myListSort, animeAdult, animeAudio,
        usenetAllowPrivate, usenetSearchUserAgent, usenetDownloadUserAgent, usenetFallback, usenetFallbackMax, usenetHoleFilling, usenetMaxMissing,
        usenetMaxConsecutiveMissing, usenetPrefetch, usenetCacheNzb, usenetFastMkv, usenetFastNzb, usenetPrewarm, usenetProfile, usenetReadAhead, usenetMaxConnections,
        dns, dnsUrl, discord, discordTitles, gamepad, usageCount,
        preferredQuality, autoNextSeconds, audioLanguage, audioServers, downloadFolder, smoothMotion, videoBrightness, contentWarning, lastSources,
      ];

  static Future<void> initialize() async {
    final p = _prefs = await SharedPreferences.getInstance();
    for (final s in _all) {
      final v = p.get(s.key);
      if (v != null && (s.fallback == null || v.runtimeType == s.fallback.runtimeType)) s.value = v;
    }
  }

  static void reload() {
    final p = _prefs;
    if (p == null) return;
    for (final s in _all) {
      final v = p.get(s.key);
      s.value = v != null && (s.fallback == null || v.runtimeType == s.fallback.runtimeType) ? v : s.fallback;
    }
  }

  static Set<String> get keys => {for (final s in _all) s.key};

  static void _save(String key, Object? v) {
    final p = _prefs;
    if (p == null) return;
    switch (v) {
      case null:
        p.remove(key);
      case bool b:
        p.setBool(key, b);
      case int i:
        p.setInt(key, i);
      case String s:
        p.setString(key, s);
    }
  }


  static List<Setting<Object?>> get synced =>
      _all.where((s) => !s.key.startsWith('profile.') && !s.key.startsWith('device.')).toList();
  static final Listenable anySynced = Listenable.merge(synced);

  static Future<Map<String, Map<String, dynamic>>> syncSnapshot() async => {for (final s in synced) s.key: {'v': s.value}};

  static Future<void> syncApply(String key, Map<String, dynamic>? data) async {
    if (data == null) return;
    final s = synced.where((x) => x.key == key).firstOrNull;
    if (s == null) return;
    var v = data['v'];
    if (v is double && s.fallback is int) v = v.toInt();
    try {
      s.set(v);
    } catch (_) {
    }
  }

  static void resetPreferences() {
    for (final s in _all) {
      if (s == displayName || s == avatarUrl || s == avatarLabel || s == addons) continue;
      s.set(s.fallback);
    }
  }
}
