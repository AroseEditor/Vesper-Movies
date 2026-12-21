// ignore_for_file: invalid_annotation_target

import 'package:freezed_annotation/freezed_annotation.dart';
import 'ids.dart';

import '../services/settings_service.dart' show EpisodePosterMode;
import '../utils/global_key_utils.dart';
import '../utils/json_utils.dart';
import 'media_backend.dart';
import 'media_browser_dialect.dart';
import 'media_kind.dart';
import 'media_role.dart';
import 'media_version.dart';
import 'media_rating.dart';

part 'media_item.freezed.dart';
part 'media_item.g.dart';

const double _squareHeroAspectRatio = 1.39;

@Freezed(unionKey: 'backend', unionValueCase: FreezedUnionCase.none, equal: false, makeCollectionsUnmodifiable: false)
sealed class MediaItem with _$MediaItem {
  const MediaItem._();

  factory MediaItem({
    required String id,
    required MediaBackend backend,
    required MediaKind kind,
    String? title,
    String? summary,
    int? year,
    String? contentRating,
    String? parentId,
    String? parentTitle,
    int? index,
    String? thumbPath,
    String? artPath,
    int? durationMs,
    int? leafCount,
    double? rating,
    List<MediaRatingSource>? ratings,
    List<String>? genres,
    String? libraryId,
    String? libraryTitle,
    String? serverId,
    String? serverName,
    Map<String, Object?>? raw,
  }) {
    return switch (backend) {
      MediaBackend.plex => PlexMediaItem(
        id: id,
        kind: kind,
        title: title,
        summary: summary,
        year: year,
        contentRating: contentRating,
        parentId: parentId,
        parentTitle: parentTitle,
        index: index,
        thumbPath: thumbPath,
        artPath: artPath,
        durationMs: durationMs,
        leafCount: leafCount,
        rating: rating,
        ratings: ratings,
        genres: genres,
        libraryId: libraryId,
        libraryTitle: libraryTitle,
        serverId: serverId,
        serverName: serverName,
        raw: raw,
      ),
      MediaBackend.jellyfin || MediaBackend.emby => JellyfinMediaItem(
        dialect: backend.dialect!,
        id: id,
        kind: kind,
        title: title,
        summary: summary,
        year: year,
        contentRating: contentRating,
        parentId: parentId,
        parentTitle: parentTitle,
        index: index,
        thumbPath: thumbPath,
        artPath: artPath,
        durationMs: durationMs,
        leafCount: leafCount,
        rating: rating,
        ratings: ratings,
        genres: genres,
        libraryId: libraryId,
        libraryTitle: libraryTitle,
        serverId: serverId,
        serverName: serverName,
        raw: raw,
      ),
    };
  }

  @FreezedUnionValue('plex')
  @JsonSerializable(includeIfNull: false, explicitToJson: true)
  const factory MediaItem.plex({
    @JsonKey(readValue: readStringField, defaultValue: '') required String id,
    @JsonKey(fromJson: _mediaKindFromJson, toJson: _mediaKindToJson) required MediaKind kind,
    String? guid,
    String? title,
    String? titleSort,
    String? summary,
    String? tagline,
    String? originalTitle,

    String? editionTitle,
    String? studio,
    @JsonKey(fromJson: flexibleInt) int? year,
    String? originallyAvailableAt,
    String? contentRating,
    String? parentId,
    String? parentTitle,
    String? parentThumbPath,
    @JsonKey(fromJson: flexibleInt) int? parentIndex,
    @JsonKey(fromJson: flexibleInt) int? index,
    String? grandparentId,
    String? grandparentTitle,
    String? grandparentThumbPath,
    String? grandparentArtPath,
    List<String>? grandparentBackdropPaths,
    String? thumbPath,
    String? artPath,
    List<String>? backdropPaths,
    String? clearLogoPath,
    String? backgroundSquarePath,
    @JsonKey(fromJson: flexibleInt) int? durationMs,
    @JsonKey(fromJson: flexibleInt) int? viewOffsetMs,
    @JsonKey(fromJson: flexibleInt) int? viewCount,
    @JsonKey(fromJson: flexibleInt) int? lastViewedAt,
    @JsonKey(fromJson: flexibleInt) int? leafCount,
    @JsonKey(fromJson: flexibleInt) int? viewedLeafCount,
    @JsonKey(fromJson: flexibleInt) int? childCount,
    @JsonKey(fromJson: flexibleInt) int? addedAt,
    @JsonKey(fromJson: flexibleInt) int? updatedAt,
    @JsonKey(fromJson: flexibleDouble) double? rating,
    @JsonKey(fromJson: flexibleDouble) double? userRating,

    @JsonKey(fromJson: _mediaItemRatingsFromJson) List<MediaRatingSource>? ratings,
    bool? isFavorite,
    @JsonKey(fromJson: _mediaItemStringList) List<String>? genres,
    @JsonKey(fromJson: _mediaItemStringList) List<String>? directors,
    @JsonKey(fromJson: _mediaItemStringList) List<String>? writers,
    @JsonKey(fromJson: _mediaItemStringList) List<String>? producers,
    @JsonKey(fromJson: _mediaItemStringList) List<String>? countries,
    @JsonKey(fromJson: _mediaItemStringList) List<String>? collections,
    @JsonKey(fromJson: _mediaItemStringList) List<String>? labels,
    @JsonKey(fromJson: _mediaItemStringList) List<String>? styles,
    @JsonKey(fromJson: _mediaItemStringList) List<String>? moods,
    @JsonKey(fromJson: _mediaItemRolesFromJson) List<MediaRole>? roles,

    @JsonKey(fromJson: _mediaItemVersionsFromJson) List<MediaVersion>? mediaVersions,
    String? libraryId,
    String? libraryTitle,
    String? trailerKey,
    @JsonKey(fromJson: flexibleInt) int? playlistItemId,
    @JsonKey(fromJson: flexibleInt) int? playQueueItemId,

    String? subtype,
    String? serverId,
    String? serverName,

    String? backendFolderKey,
    @JsonKey(fromJson: _mediaItemRawFromJson) Map<String, Object?>? raw,
  }) = PlexMediaItem;

  @FreezedUnionValue('jellyfin')
  @JsonSerializable(includeIfNull: false, explicitToJson: true)
  const factory MediaItem.jellyfin({
    @JsonKey(includeToJson: false, includeFromJson: false)
    @Default(MediaBrowserDialect.jellyfin)
    MediaBrowserDialect dialect,
    @JsonKey(readValue: readStringField, defaultValue: '') required String id,
    @JsonKey(fromJson: _mediaKindFromJson, toJson: _mediaKindToJson) required MediaKind kind,
    String? guid,
    String? title,
    String? titleSort,
    String? summary,
    String? tagline,
    String? originalTitle,
    String? studio,
    @JsonKey(fromJson: flexibleInt) int? year,
    String? originallyAvailableAt,
    String? contentRating,
    String? parentId,
    String? parentTitle,
    String? parentThumbPath,
    @JsonKey(fromJson: flexibleInt) int? parentIndex,
    @JsonKey(fromJson: flexibleInt) int? index,
    String? grandparentId,
    String? grandparentTitle,
    String? grandparentThumbPath,
    String? grandparentArtPath,
    List<String>? grandparentBackdropPaths,
    String? thumbPath,
    String? artPath,
    List<String>? backdropPaths,
    String? clearLogoPath,
    String? backgroundSquarePath,
    @JsonKey(fromJson: flexibleInt) int? durationMs,
    @JsonKey(fromJson: flexibleInt) int? viewOffsetMs,
    @JsonKey(fromJson: flexibleInt) int? viewCount,
    @JsonKey(fromJson: flexibleInt) int? lastViewedAt,
    @JsonKey(fromJson: flexibleInt) int? leafCount,
    @JsonKey(fromJson: flexibleInt) int? viewedLeafCount,
    @JsonKey(fromJson: flexibleInt) int? childCount,
    @JsonKey(fromJson: flexibleInt) int? addedAt,
    @JsonKey(fromJson: flexibleInt) int? updatedAt,
    @JsonKey(fromJson: flexibleDouble) double? rating,
    @JsonKey(fromJson: flexibleDouble) double? userRating,

    @JsonKey(fromJson: _mediaItemRatingsFromJson) List<MediaRatingSource>? ratings,
    bool? isFavorite,
    @JsonKey(fromJson: _mediaItemStringList) List<String>? genres,
    @JsonKey(fromJson: _mediaItemStringList) List<String>? directors,
    @JsonKey(fromJson: _mediaItemStringList) List<String>? writers,
    @JsonKey(fromJson: _mediaItemStringList) List<String>? producers,
    @JsonKey(fromJson: _mediaItemStringList) List<String>? countries,
    @JsonKey(fromJson: _mediaItemStringList) List<String>? collections,
    @JsonKey(fromJson: _mediaItemStringList) List<String>? labels,
    @JsonKey(fromJson: _mediaItemStringList) List<String>? styles,
    @JsonKey(fromJson: _mediaItemStringList) List<String>? moods,
    @JsonKey(fromJson: _mediaItemRolesFromJson) List<MediaRole>? roles,

    @JsonKey(fromJson: _mediaItemVersionsFromJson) List<MediaVersion>? mediaVersions,
    String? libraryId,
    String? libraryTitle,

    String? playlistItemId,
    String? serverId,
    String? serverName,

    String? backendFolderKey,
    @JsonKey(fromJson: _mediaItemRawFromJson) Map<String, Object?>? raw,
  }) = JellyfinMediaItem;

  MediaBackend get backend => switch (this) {
    PlexMediaItem() => MediaBackend.plex,
    JellyfinMediaItem(:final dialect) => dialect.backend,
  };

  factory MediaItem.fromJson(Map<String, dynamic> json) {
    return switch (MediaBackend.fromString(json['backend'] as String?)) {
      MediaBackend.plex => _$PlexMediaItemFromJson(json),
      MediaBackend.jellyfin => _$JellyfinMediaItemFromJson(json),
      MediaBackend.emby => _$JellyfinMediaItemFromJson(json).copyWith(dialect: MediaBrowserDialect.emby),
    };
  }

  Map<String, dynamic> toJson() {
    return switch (this) {
      final PlexMediaItem item => {'backend': MediaBackend.plex.id, ..._$PlexMediaItemToJson(item)},
      final JellyfinMediaItem item => {'backend': item.dialect.backend.id, ..._$JellyfinMediaItemToJson(item)},
    };
  }

  String get globalKey => serverId != null ? buildGlobalKey(ServerId(serverId!), id) : id;

  String? get libraryGlobalKey =>
      serverId != null && libraryId != null ? buildGlobalKey(ServerId(serverId!), libraryId!) : null;

  String? get seriesGlobalKey {
    final seriesId = switch (kind) {
      MediaKind.episode => grandparentId,
      MediaKind.season => grandparentId ?? parentId,
      _ => null,
    };
    if (seriesId == null) return null;
    return serverId != null ? buildGlobalKey(ServerId(serverId!), seriesId) : seriesId;
  }

  List<String> get parentChain => [?parentId, ?grandparentId];

  Set<String> get allPartFiles => {
    for (final version in mediaVersions ?? const <MediaVersion>[])
      for (final part in version.parts)
        if (part.file != null && part.file!.isNotEmpty) part.file!,
  };

  bool sharesFileWith(MediaItem other, {String? playedPartId}) {
    if (other.serverId != serverId) return false;
    final otherFiles = other.allPartFiles;
    if (otherFiles.isEmpty) return false;
    if (playedPartId != null) {
      final playedFile = _filePathForPart(playedPartId);
      if (playedFile != null) return otherFiles.contains(playedFile);
    }
    return allPartFiles.any(otherFiles.contains);
  }

  String? _filePathForPart(String partId) {
    for (final version in mediaVersions ?? const <MediaVersion>[]) {
      for (final part in version.parts) {
        if (part.id == partId) return (part.file?.isEmpty ?? true) ? null : part.file;
      }
    }
    return null;
  }

  int get recencySortKey => lastViewedAt ?? addedAt ?? 0;

  bool get hasActiveProgress {
    if (durationMs == null || viewOffsetMs == null) return false;
    return viewOffsetMs! > 0 && viewOffsetMs! < durationMs!;
  }

  bool get isUnwatchedOrInProgress => !isWatched || hasActiveProgress;

  int? get leafWatchTotal {
    if (!kind.usesLeafWatchCounts) return null;
    final total = leafCount ?? (kind == MediaKind.season ? childCount : null);
    return total != null && total > 0 ? total : null;
  }

  double? get leafWatchFraction {
    final total = leafWatchTotal;
    final viewed = viewedLeafCount;
    if (total == null || viewed == null) return null;
    if (viewed <= 0) return 0;
    if (viewed >= total) return 1;
    return viewed / total;
  }

  bool get isPartiallyWatched {
    final fraction = leafWatchFraction;
    return fraction != null && fraction > 0 && fraction < 1;
  }

  bool get isWatched {
    final fraction = leafWatchFraction;
    if (fraction != null) return fraction >= 1;
    return viewCount != null && viewCount! > 0;
  }

  int? get unwatchedCount {
    if (!kind.usesLeafWatchCounts) return null;

    final total = leafWatchTotal;
    final viewed = viewedLeafCount;
    if (total != null && viewed != null) {
      if (viewed <= 0) return total;
      if (viewed >= total) return 0;
      return total - viewed;
    }

    final userData = raw?['UserData'];
    final unwatched = userData is Map<String, dynamic> ? flexibleInt(userData['UnplayedItemCount']) : null;
    return unwatched != null && unwatched >= 0 ? unwatched : null;
  }

  MediaItem withWatchedFlag(bool isWatched) {
    final total = leafWatchTotal;
    final viewedLeaf = total != null ? (isWatched ? total : 0) : (kind.usesLeafWatchCounts ? viewedLeafCount : null);
    return copyWith(viewCount: isWatched ? 1 : 0, viewedLeafCount: viewedLeaf);
  }

  String get displayTitle {
    if ((kind == MediaKind.episode || kind == MediaKind.season) && grandparentTitle != null) {
      return grandparentTitle!;
    }
    if (kind == MediaKind.season && parentTitle != null) {
      return parentTitle!;
    }
    return title ?? '';
  }

  String? get displaySubtitle {
    if (kind == MediaKind.episode || kind == MediaKind.season) {
      if (grandparentTitle != null || (kind == MediaKind.season && parentTitle != null)) {
        return title;
      }
    }
    return null;
  }

  int? get trackNumber => kind == MediaKind.track ? index : null;

  int? get discNumber => kind == MediaKind.track ? parentIndex : null;

  String? get albumTitle => switch (kind) {
    MediaKind.track => parentTitle,
    MediaKind.album => title,
    _ => null,
  };

  int? get albumYear => kind == MediaKind.track || kind == MediaKind.album ? year : null;

  String? get albumArtistTitle => switch (kind) {
    MediaKind.track => grandparentTitle,
    MediaKind.album => parentTitle,
    _ => null,
  };

  String? get trackArtistTitle => kind == MediaKind.track ? (originalTitle ?? albumArtistTitle) : null;

  String? get editionTitle => null;

  bool get _isPlexHomeVideo {
    if (this case PlexMediaItem(subtype: 'clip', kind: MediaKind.movie)) return true;
    return false;
  }

  String? posterThumb({EpisodePosterMode mode = EpisodePosterMode.seriesPoster, bool mixedHubContext = false}) {
    if (kind == MediaKind.episode) {
      switch (mode) {
        case EpisodePosterMode.episodeThumbnail:
          return thumbPath;
        case EpisodePosterMode.seasonPoster:
          return parentThumbPath ?? grandparentThumbPath ?? thumbPath;
        case EpisodePosterMode.seriesPoster:
          return grandparentThumbPath ?? thumbPath;
      }
    } else if (kind == MediaKind.season) {
      if (mixedHubContext && mode == EpisodePosterMode.episodeThumbnail) {
        return artPath ?? thumbPath;
      }
      if (grandparentThumbPath != null) {
        return grandparentThumbPath;
      }
    }

    if (kind == MediaKind.clip || _isPlexHomeVideo) return thumbPath ?? artPath;

    if (mixedHubContext &&
        mode == EpisodePosterMode.episodeThumbnail &&
        (kind == MediaKind.movie || kind == MediaKind.show)) {
      return artPath ?? thumbPath;
    }

    return thumbPath;
  }

  String? posterThumbFallback({EpisodePosterMode mode = EpisodePosterMode.seriesPoster, bool mixedHubContext = false}) {
    final String? fallback;
    if (kind == MediaKind.track) {
      fallback = parentThumbPath;
    } else if (kind == MediaKind.episode && mode == EpisodePosterMode.seasonPoster) {
      fallback = grandparentThumbPath ?? thumbPath;
    } else {
      return null;
    }
    return fallback != null && fallback != posterThumb(mode: mode, mixedHubContext: mixedHubContext) ? fallback : null;
  }

  bool usesWideAspectRatio(EpisodePosterMode mode, {bool mixedHubContext = false}) {
    if (kind == MediaKind.clip || _isPlexHomeVideo) return true;
    if (kind == MediaKind.episode && mode == EpisodePosterMode.episodeThumbnail) {
      return true;
    }
    if (mixedHubContext &&
        mode == EpisodePosterMode.episodeThumbnail &&
        (kind == MediaKind.movie || kind == MediaKind.show || kind == MediaKind.season)) {
      return true;
    }
    return false;
  }

  CardShape cardShape(EpisodePosterMode mode, {bool mixedHubContext = false}) {
    if (kind.isMusic) return CardShape.square;
    return usesWideAspectRatio(mode, mixedHubContext: mixedHubContext) ? CardShape.wide : CardShape.poster;
  }

  List<String> get resolvedBackdropPaths {
    final paths = backdropPaths;
    if (paths != null && paths.isNotEmpty) return paths;
    final primary = artPath;
    return primary == null || primary.isEmpty ? const [] : [primary];
  }

  List<String> get resolvedGrandparentBackdropPaths {
    final paths = grandparentBackdropPaths;
    if (paths != null && paths.isNotEmpty) return paths;
    final primary = grandparentArtPath;
    return primary == null || primary.isEmpty ? const [] : [primary];
  }

  List<String> get heroBackdropPaths {
    if (kind == MediaKind.episode) {
      final inherited = resolvedGrandparentBackdropPaths;
      return inherited.isNotEmpty ? inherited : resolvedBackdropPaths;
    }
    final own = resolvedBackdropPaths;
    return own.isNotEmpty ? own : resolvedGrandparentBackdropPaths;
  }

  List<String> heroRotationPaths({required double containerAspectRatio}) {
    if (containerAspectRatio < _squareHeroAspectRatio) {
      final square = backgroundSquarePath;
      if (square != null && square.isNotEmpty) return [square];
    }
    return heroBackdropPaths;
  }

  List<String> heroArtCandidates({required double containerAspectRatio}) {
    final own = resolvedBackdropPaths;
    final inherited = resolvedGrandparentBackdropPaths;
    final isNearSquare = containerAspectRatio < _squareHeroAspectRatio;
    final preferred = switch (kind) {
      MediaKind.episode when isNearSquare => <String?>[backgroundSquarePath, ...inherited, ...own],
      MediaKind.episode => <String?>[...inherited, ...own, backgroundSquarePath],
      _ when isNearSquare => <String?>[backgroundSquarePath, ...own, ...inherited],
      _ => <String?>[...own, ...inherited, backgroundSquarePath],
    };

    final candidates = <String>[];
    for (final path in preferred) {
      if (path == null || path.isEmpty || candidates.contains(path)) continue;
      candidates.add(path);
    }
    return candidates;
  }
}

enum CardShape { poster, wide, square }

MediaKind _mediaKindFromJson(Object? raw) => MediaKind.fromString(raw as String?);

String _mediaKindToJson(MediaKind kind) => kind.id;

List<String>? _mediaItemStringList(Object? raw) => stringListFromRaw(raw, stringify: true);

List<MediaRole>? _mediaItemRolesFromJson(Object? raw) {
  return raw is List
      ? [
          for (final role in raw)
            if (role is Map<String, dynamic>) MediaRole.fromJson(role),
        ]
      : null;
}

List<MediaVersion>? _mediaItemVersionsFromJson(Object? raw) {
  return raw is List
      ? [
          for (final version in raw)
            if (version is Map<String, dynamic>) MediaVersion.fromJson(version),
        ]
      : null;
}

List<MediaRatingSource>? _mediaItemRatingsFromJson(Object? raw) {
  return raw is List
      ? [
          for (final rating in raw)
            if (rating is Map<String, Object?>) ?MediaRatingSource.fromJson(rating),
        ]
      : null;
}

Map<String, Object?>? _mediaItemRawFromJson(Object? raw) => raw is Map ? Map<String, Object?>.from(raw) : null;
