import 'library_query.dart';
import '../services/settings_service.dart' show SettingsService, SpecialsOrdering;
import 'media_item.dart';
import 'media_kind.dart';
import 'media_server_client.dart';

Future<void> collectEpisodes(
  MediaServerClient client,
  String parentId, {
  required bool unwatchedOnly,
  required List<MediaItem> out,
  MediaItem? fallback,
  bool includeSpecials = true,
}) {
  return _collectPlayable(
    client,
    parentId,
    unwatchedOnly: unwatchedOnly,
    out: out,
    fallback: fallback,
    includeSpecials: includeSpecials,
  );
}

Future<void> collectListLeaves(
  MediaServerClient client,
  List<MediaItem> items, {
  required bool unwatchedOnly,
  required List<MediaItem> out,
}) async {
  for (final item in items) {
    switch (item.kind) {
      case MediaKind.movie:
      case MediaKind.episode:
      case MediaKind.track:
        if (unwatchedOnly && !item.isUnwatchedOrInProgress) break;
        out.add(item);
      case MediaKind.show:
      case MediaKind.season:
        await collectEpisodes(client, item.id, unwatchedOnly: unwatchedOnly, out: out, fallback: item);
      case MediaKind.album:
      case MediaKind.artist:
        for (final track in await client.fetchPlayableDescendants(item.id)) {
          if (unwatchedOnly && !track.isUnwatchedOrInProgress) continue;
          out.add(track);
        }
      default:
        break;
    }
  }
}

Future<MediaItem?> fetchFirstEpisodeForSeason(
  MediaServerClient client,
  String seasonRatingKey, {
  String? seriesId,
}) async {
  final page = await _fetchSeasonPage(client, seasonId: seasonRatingKey, seriesId: seriesId, start: 0, size: 1);
  for (final item in page.items) {
    if (item.kind == MediaKind.episode) return item;
  }
  return null;
}

bool isSpecialSeasonNumber(int? seasonNumber) => (seasonNumber ?? 0) == 0;

int defaultPlaybackSeasonIndex(List<MediaItem> seasons) {
  if (seasons.isEmpty) return 0;
  final regularSeasonIndex = seasons.indexWhere(
    (season) => season.kind == MediaKind.season && !isSpecialSeasonNumber(season.index),
  );
  if (regularSeasonIndex != -1) return regularSeasonIndex;
  final firstSeasonIndex = seasons.indexWhere((season) => season.kind == MediaKind.season);
  return firstSeasonIndex == -1 ? 0 : firstSeasonIndex;
}

MediaItem? defaultPlaybackSeason(List<MediaItem> seasons) {
  if (seasons.isEmpty) return null;
  final index = defaultPlaybackSeasonIndex(seasons);
  if (index < 0 || index >= seasons.length) return null;
  final season = seasons[index];
  return season.kind == MediaKind.season ? season : null;
}

int? firstUnwatchedSeasonIndex(List<MediaItem> seasons) {
  int? firstSpecial;
  for (var i = 0; i < seasons.length; i++) {
    final season = seasons[i];
    if (season.kind != MediaKind.season) continue;
    if (season.leafWatchTotal == null) continue;
    if (season.isWatched) continue;
    if (!isSpecialSeasonNumber(season.index)) return i;
    firstSpecial ??= i;
  }
  return firstSpecial;
}

MediaItem? firstUnwatchedEpisode(List<MediaItem> episodes) {
  for (final episode in episodes) {
    if (episode.kind != MediaKind.episode) continue;
    if (!episode.isUnwatchedOrInProgress) continue;
    return episode;
  }
  return null;
}

int compareEpisodesByWatchOrder(MediaItem a, MediaItem b) {
  final aDate = _airDateKey(a);
  final bDate = _airDateKey(b);
  if (aDate != null && bDate != null) {
    final byDate = aDate.compareTo(bDate);
    if (byDate != 0) return byDate;
  } else if (aDate == null && bDate != null) {
    return 1;
  } else if (aDate != null && bDate == null) {
    return -1;
  }
  return compareEpisodesSpecialsLast(a, b);
}

int compareEpisodesSpecialsLast(MediaItem a, MediaItem b) {
  final aSpecial = isSpecialSeasonNumber(a.parentIndex);
  final bSpecial = isSpecialSeasonNumber(b.parentIndex);
  if (aSpecial != bSpecial) return aSpecial ? 1 : -1;
  final season = (a.parentIndex ?? 0).compareTo(b.parentIndex ?? 0);
  if (season != 0) return season;
  final episode = (a.index ?? 0).compareTo(b.index ?? 0);
  if (episode != 0) return episode;
  return a.id.compareTo(b.id);
}

String? _airDateKey(MediaItem episode) {
  final date = episode.originallyAvailableAt;
  return (date == null || date.isEmpty) ? null : date;
}

SpecialsOrdering effectiveSpecialsOrdering() =>
    SettingsService.instanceOrNull?.read(SettingsService.specialsOrdering) ?? SpecialsOrdering.respectServer;

void sortEpisodesByWatchOrder(List<MediaItem> episodes, {SpecialsOrdering? ordering}) {
  final mode = ordering ?? effectiveSpecialsOrdering();
  episodes.sort(mode == SpecialsOrdering.airDate ? compareEpisodesByWatchOrder : compareEpisodesSpecialsLast);
}

MediaItem? nextEpisodeSkippingSameFile(List<MediaItem> ordered, int currentIdx) {
  final current = ordered[currentIdx];
  for (var i = currentIdx + 1; i < ordered.length; i++) {
    if (!current.sharesFileWith(ordered[i])) return ordered[i];
  }
  return null;
}

MediaItem? previousEpisodeSkippingSameFile(List<MediaItem> ordered, int currentIdx) {
  final current = ordered[currentIdx];
  for (var i = currentIdx - 1; i >= 0; i--) {
    final candidate = ordered[i];
    if (current.sharesFileWith(candidate)) continue;
    var head = i;
    while (head > 0 && candidate.sharesFileWith(ordered[head - 1])) {
      head--;
    }
    return ordered[head];
  }
  return null;
}

int preferredSeasonIndex(
  List<MediaItem> seasons, {
  String? initialSeasonId,
  int? initialSeasonIndex,
  MediaItem? onDeckEpisode,
}) {
  if (seasons.isEmpty) return 0;
  if (initialSeasonId != null) {
    final idx = seasons.indexWhere((season) => season.kind == MediaKind.season && season.id == initialSeasonId);
    if (idx != -1) return idx;
  }

  if (initialSeasonIndex != null) {
    final idx = seasons.indexWhere((season) => season.kind == MediaKind.season && season.index == initialSeasonIndex);
    if (idx != -1) return idx;
  }

  if (onDeckEpisode != null) {
    final parentId = onDeckEpisode.parentId;
    if (parentId != null) {
      final idx = seasons.indexWhere((season) => season.kind == MediaKind.season && season.id == parentId);
      if (idx != -1) return idx;
    }

    final parentIndex = onDeckEpisode.parentIndex;
    if (parentIndex != null) {
      final idx = seasons.indexWhere((season) => season.kind == MediaKind.season && season.index == parentIndex);
      if (idx != -1) return idx;
    }
  }

  final unwatched = firstUnwatchedSeasonIndex(seasons);
  if (unwatched != null) return unwatched;

  return defaultPlaybackSeasonIndex(seasons);
}

Future<LibraryPage<MediaItem>> fetchSeasonEpisodePage(
  MediaServerClient client, {
  required MediaItem show,
  required MediaItem season,
  required int start,
  required int size,
}) async {
  final page = await _fetchSeasonPage(client, seriesId: show.id, seasonId: season.id, start: start, size: size);
  return LibraryPage<MediaItem>(
    items: normalizeSeasonEpisodes(page.items, show: show, season: season),
    totalCount: page.totalCount,
    offset: page.offset,
  );
}

Future<LibraryPage<MediaItem>> _fetchSeasonPage(
  MediaServerClient client, {
  required String seasonId,
  required int start,
  required int size,
  String? seriesId,
}) {
  final pagingClient = client is SeasonEpisodePagingClient ? client as SeasonEpisodePagingClient : null;
  if (seriesId != null && pagingClient != null) {
    return pagingClient.fetchSeasonEpisodesPage(seriesId, seasonId, start: start, size: size);
  }
  return client.fetchChildrenPage(seasonId, start: start, size: size);
}

List<MediaItem> normalizeSeasonEpisodes(
  List<MediaItem> episodes, {
  required MediaItem show,
  required MediaItem season,
}) {
  final fallback = season.libraryId != null ? season : show;
  final fallbackIsSeason = fallback.kind == MediaKind.season;
  final fallbackGrandparentTitle = _fallbackGrandparentTitle(fallback, isShow: fallback.kind == MediaKind.show);
  return episodes
      .where((episode) => episode.kind == MediaKind.episode)
      .map(
        (episode) => episode.copyWith(
          serverId: show.serverId ?? episode.serverId ?? fallback.serverId,
          serverName: show.serverName ?? episode.serverName ?? fallback.serverName,
          libraryId: episode.libraryId ?? fallback.libraryId,
          libraryTitle: episode.libraryTitle ?? fallback.libraryTitle,
          grandparentId: show.id,
          grandparentTitle: show.title ?? episode.grandparentTitle ?? fallbackGrandparentTitle,
          parentId: episode.parentId ?? season.id,
          parentTitle: episode.parentTitle ?? (fallbackIsSeason ? fallback.title : null),
          parentIndex: episode.parentIndex ?? season.index,
        ),
      )
      .toList();
}

Future<void> _collectPlayable(
  MediaServerClient client,
  String parentId, {
  required bool unwatchedOnly,
  required List<MediaItem> out,
  MediaItem? fallback,
  bool includeSpecials = true,
}) async {
  final leaves = await client.fetchPlayableDescendants(parentId);
  final collected = <MediaItem>[];
  for (final ep in leaves) {
    if (ep.kind != MediaKind.episode) continue;
    if (!includeSpecials && isSpecialSeasonNumber(ep.parentIndex)) continue;
    if (unwatchedOnly && !ep.isUnwatchedOrInProgress) continue;
    collected.add(_withFallbackLibrary(ep, fallback));
  }
  sortEpisodesByWatchOrder(collected);
  out.addAll(collected);
}

MediaItem _withFallbackLibrary(MediaItem item, MediaItem? fallback) {
  if (fallback == null) return item;
  final fallbackIsSeason = fallback.kind == MediaKind.season;
  final fallbackIsShow = fallback.kind == MediaKind.show;
  return item.copyWith(
    serverId: item.serverId ?? fallback.serverId,
    serverName: item.serverName ?? fallback.serverName,
    libraryId: item.libraryId ?? fallback.libraryId,
    libraryTitle: item.libraryTitle ?? fallback.libraryTitle,
    parentId: item.parentId ?? (fallbackIsSeason ? fallback.id : null),
    parentTitle: item.parentTitle ?? (fallbackIsSeason ? fallback.title : null),
    grandparentId: item.grandparentId ?? _fallbackGrandparentId(fallback, isShow: fallbackIsShow),
    grandparentTitle: item.grandparentTitle ?? _fallbackGrandparentTitle(fallback, isShow: fallbackIsShow),
  );
}

String? _fallbackGrandparentId(MediaItem fallback, {required bool isShow}) {
  if (isShow) return fallback.id;
  return fallback.grandparentId ?? fallback.parentId;
}

String? _fallbackGrandparentTitle(MediaItem fallback, {required bool isShow}) {
  if (isShow) return fallback.title;
  return fallback.grandparentTitle ?? fallback.parentTitle;
}
