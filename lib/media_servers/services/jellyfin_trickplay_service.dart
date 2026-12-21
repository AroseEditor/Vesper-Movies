import 'dart:async';

import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/painting.dart' show ImageProvider;

import '../media/media_source_info.dart';
import 'image_cache_service.dart';
import 'jellyfin_client.dart';
import 'scrub_preview_source.dart';

typedef TrickplaySheetImageBuilder = ImageProvider Function(String url);

typedef TrickplaySheetCacheWarmer = Future<void> Function(String url);

ImageProvider _defaultSheetImageBuilder(String url) =>
    CachedNetworkImageProvider(url, cacheManager: PlexImageCacheManager.instance);

Future<void> _defaultSheetCacheWarmer(String url) => PlexImageCacheManager.instance.getFileStream(url).drain<void>();

class JellyfinTrickplayService implements ScrubPreviewSource {
  final JellyfinClient _client;
  final String _itemId;
  final String? _mediaSourceId;
  final TrickplayInfo _info;
  final TrickplaySheetImageBuilder _sheetImageBuilder;
  final TrickplaySheetCacheWarmer? _sheetCacheWarmer;

  int? _lastSheetIndex;
  bool _disposed = false;

  final Map<int, ImageProvider> _providerCache = {};

  JellyfinTrickplayService._({
    required JellyfinClient client,
    required String itemId,
    required String? mediaSourceId,
    required TrickplayInfo info,
    required TrickplaySheetImageBuilder sheetImageBuilder,
    required TrickplaySheetCacheWarmer? sheetCacheWarmer,
  }) : _client = client,
       _itemId = itemId,
       _mediaSourceId = mediaSourceId,
       _info = info,
       _sheetImageBuilder = sheetImageBuilder,
       _sheetCacheWarmer = sheetCacheWarmer;

  static JellyfinTrickplayService? create({
    required JellyfinClient client,
    required String itemId,
    required String? mediaSourceId,
    required Map<int, TrickplayInfo> manifest,
    int targetTooltipWidth = 160,
    TrickplaySheetImageBuilder? sheetImageBuilder,
    TrickplaySheetCacheWarmer? sheetCacheWarmer,
  }) {
    if (manifest.isEmpty) return null;
    final widths = manifest.keys.toList()..sort();
    final preferred = widths.firstWhere((w) => w >= targetTooltipWidth, orElse: () => widths.last);
    final info = manifest[preferred];
    if (info == null) return null;
    return JellyfinTrickplayService._(
      client: client,
      itemId: itemId,
      mediaSourceId: mediaSourceId,
      info: info,
      sheetImageBuilder: sheetImageBuilder ?? _defaultSheetImageBuilder,
      sheetCacheWarmer: sheetCacheWarmer ?? (sheetImageBuilder == null ? _defaultSheetCacheWarmer : null),
    );
  }

  TrickplayTileLocation? tileLocationFor(Duration time) {
    if (_disposed) return null;
    final info = _info;
    if (info.thumbnailCount <= 0 || info.interval <= 0) return null;

    final rawIndex = time.inMilliseconds ~/ info.interval;
    final thumbnailIndex = rawIndex.clamp(0, info.thumbnailCount - 1);
    final tilesPerSheet = info.tileWidth * info.tileHeight;
    if (tilesPerSheet <= 0) return null;
    final sheetIndex = thumbnailIndex ~/ tilesPerSheet;
    final tileInSheet = thumbnailIndex - sheetIndex * tilesPerSheet;
    final tileColumn = tileInSheet % info.tileWidth;
    final tileRow = tileInSheet ~/ info.tileWidth;

    return TrickplayTileLocation(
      sheetIndex: sheetIndex,
      tileColumn: tileColumn,
      tileRow: tileRow,
      sheetColumns: info.tileWidth,
      sheetRows: info.tileHeight,
      sourceTileSize: Size(info.width.toDouble(), info.height.toDouble()),
    );
  }

  String sheetUrlFor(int sheetIndex) =>
      _client.buildTrickplayTileUrl(_itemId, _info.width, sheetIndex, mediaSourceId: _mediaSourceId);

  @override
  bool get isAvailable => !_disposed && _info.thumbnailCount > 0;

  @override
  ScrubFrame? getFrame(Duration time) {
    final loc = tileLocationFor(time);
    if (loc == null) return null;
    final sheet = _providerFor(loc.sheetIndex);
    _maybePrefetchAdjacent(loc.sheetIndex);
    return SheetScrubFrame(
      sheet: sheet,
      tileColumn: loc.tileColumn,
      tileRow: loc.tileRow,
      sheetColumns: loc.sheetColumns,
      sheetRows: loc.sheetRows,
      sourceTileSize: loc.sourceTileSize,
    );
  }

  ImageProvider _providerFor(int sheetIndex) =>
      _providerCache.putIfAbsent(sheetIndex, () => _sheetImageBuilder(sheetUrlFor(sheetIndex)));

  void _maybePrefetchAdjacent(int currentSheet) {
    final last = _lastSheetIndex;
    if (currentSheet == last) return;
    _lastSheetIndex = currentSheet;
    final tilesPerSheet = _info.tileWidth * _info.tileHeight;
    if (tilesPerSheet <= 0) return;
    final lastSheetIndex = (_info.thumbnailCount - 1) ~/ tilesPerSheet;

    final int? candidate;
    if (last == null || currentSheet > last) {
      candidate = currentSheet + 1 <= lastSheetIndex ? currentSheet + 1 : null;
    } else {
      candidate = currentSheet - 1 >= 0 ? currentSheet - 1 : null;
    }
    if (candidate != null && _sheetCacheWarmer != null) {
      unawaited(_warmSheetCache(sheetUrlFor(candidate)));
    }
  }

  Future<void> _warmSheetCache(String url) async {
    final warmer = _sheetCacheWarmer;
    if (warmer == null) return;
    try {
      await warmer(url);
    } catch (_) {
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _lastSheetIndex = null;
    _providerCache.clear();
  }
}

class TrickplayTileLocation {
  final int sheetIndex;
  final int tileColumn;
  final int tileRow;
  final int sheetColumns;
  final int sheetRows;
  final Size sourceTileSize;
  const TrickplayTileLocation({
    required this.sheetIndex,
    required this.tileColumn,
    required this.tileRow,
    required this.sheetColumns,
    required this.sheetRows,
    required this.sourceTileSize,
  });
}
