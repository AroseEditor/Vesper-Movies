
import 'dart:convert';

import '../app_settings.dart';
import '../catalog/tmdb.dart';
import 'addons.dart';

class LastSource {
  const LastSource({
    required this.addonId,
    required this.addonName,
    this.season,
    this.episode,
    this.infoHash,
    this.fileIdx,
    this.bingeGroup,
    this.name = '',
    this.text = '',
    this.filename,
    this.url,
    this.quality,
  });

  final String addonId;
  final String addonName;

  final int? season;
  final int? episode;
  final String? infoHash;
  final int? fileIdx;
  final String? bingeGroup;
  final String name;
  final String text;
  final String? filename;
  final String? url;
  final String? quality;

  String get label => [addonName, if (quality != null && quality != 'SD') quality].join(' · ');

  static const _most = 300;

  static String _key(Media m) => '${m.anime ? 'anime' : (m.isTv ? 'tv' : 'movie')}:${m.addonId ?? ''}:${m.id}';

  static Map<String, dynamic> _all() {
    try {
      final j = json.decode(AppSettings.lastSources.value);
      return j is Map<String, dynamic> ? j : {};
    } catch (_) {
      return {};
    }
  }

  static void remember(Media m, AddonStream s, {int? season, int? episode}) {
    final all = _all()..remove(_key(m));
    all[_key(m)] = {
      'addon': s.addon.id,
      'addonName': s.addon.name,
      'season': ?season,
      'episode': ?episode,
      'infoHash': ?s.infoHash,
      'fileIdx': ?s.fileIdx,
      'bingeGroup': ?s.bingeGroup,
      'name': s.name,
      'text': s.text.length > 400 ? s.text.substring(0, 400) : s.text,
      'filename': ?s.filename,
      if (s.url.isNotEmpty) 'url': s.url,
      'quality': s.quality,
    };
    while (all.length > _most) {
      all.remove(all.keys.first);
    }
    AppSettings.lastSources.set(json.encode(all));
  }

  static LastSource? of(Media m) {
    final j = _all()[_key(m)];
    if (j is! Map) return null;
    return LastSource(
      addonId: '${j['addon'] ?? ''}',
      addonName: '${j['addonName'] ?? ''}',
      season: (j['season'] as num?)?.toInt(),
      episode: (j['episode'] as num?)?.toInt(),
      infoHash: j['infoHash'] as String?,
      fileIdx: (j['fileIdx'] as num?)?.toInt(),
      bingeGroup: j['bingeGroup'] as String?,
      name: '${j['name'] ?? ''}',
      text: '${j['text'] ?? ''}',
      filename: j['filename'] as String?,
      url: j['url'] as String?,
      quality: j['quality'] as String?,
    );
  }

  bool from(Addon a) => a.id == addonId;

  AddonStream? find(List<AddonStream> streams, {int? season, int? episode, AddonTarget? target}) {
    final epTarget = target ?? (season != null && episode != null ? AddonTarget(type: 'series', season: season, episode: episode) : null);
    final l = [
      for (final s in streams)
        if (s.playable && s.addon.id == addonId && (epTarget == null || epTarget.matchesStream(s))) s,
    ];
    if (l.isEmpty) return null;
    final same = season == this.season && episode == this.episode;
    bool exact(AddonStream s) {
      if (infoHash != null) return s.infoHash == infoHash && s.fileIdx == fileIdx;
      if (filename != null && s.filename == filename) return true;
      if (url != null && s.url == url) return true;
      return s.name == name && s.text.startsWith(text.length > 200 ? text.substring(0, 200) : text);
    }

    if (same) {
      return l.where(exact).firstOrNull ??
          (bingeGroup == null ? null : l.where((s) => s.bingeGroup == bingeGroup && s.quality == quality).firstOrNull);
    }
    return (bingeGroup == null ? null : l.where((s) => s.bingeGroup == bingeGroup).firstOrNull) ??
        l.where((s) => s.quality == quality && s.name == name).firstOrNull ??
        l.where((s) => s.quality == quality).firstOrNull;
  }
}
