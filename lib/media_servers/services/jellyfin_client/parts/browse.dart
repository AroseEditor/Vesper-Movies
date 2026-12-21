part of '../../jellyfin_client.dart';

String _segment(String value) => Uri.encodeComponent(value);

typedef _HubRetryPolicy = ({String operation, Duration deadline});

const _HubRetryPolicy _homeHubRetry = (operation: 'Jellyfin home hubs', deadline: MediaServerTimeouts.homeHubDeadline);

const _HubRetryPolicy _libraryHubRetry = (
  operation: 'Jellyfin library hubs',
  deadline: MediaServerTimeouts.libraryHubDeadline,
);

const _HubRetryPolicy _continueWatchingRetry = (
  operation: 'Jellyfin continue watching',
  deadline: MediaServerTimeouts.homeHubDeadline,
);

const _HubRetryPolicy _libraryLookupRetry = (
  operation: 'Jellyfin library lookup',
  deadline: MediaServerTimeouts.libraryLookup,
);

List<Map<String, dynamic>> _itemsArray(Object? data) {
  if (data is Map<String, dynamic>) {
    final items = data['Items'];
    if (items is List) return items.whereType<Map<String, dynamic>>().toList();
  }
  if (data is List) return data.whereType<Map<String, dynamic>>().toList();
  return const [];
}

LibraryPage<T> _pagedItems<T>(
  Object? data, {
  required int offset,
  required List<T> Function(List<Map<String, dynamic>>) map,
  int? requestedSize,
  bool singlePage = false,
}) {
  final rawItems = _itemsArray(data);
  final rawTotal = data is Map<String, dynamic> ? data['TotalRecordCount'] : null;
  final fallbackTotal = singlePage
      ? offset + rawItems.length
      : fallbackPageTotal(offset: offset, itemCount: rawItems.length, requestedSize: requestedSize);
  return LibraryPage<T>(items: map(rawItems), totalCount: rawTotal is int ? rawTotal : fallbackTotal, offset: offset);
}

const _baseBrowseFields = 'RecursiveItemCount,ChildCount,OriginalTitle,SortName,Overview,DateCreated';

const _baseHubRowFields = 'Overview,DateCreated';

const _nextUpDateCutoffDays = 365;

String _nextUpDateCutoff() =>
    DateTime.now().toUtc().subtract(const Duration(days: _nextUpDateCutoffDays)).toIso8601String();

const _baseEpisodeRowFields = '$_baseBrowseFields,MediaSources';

String _searchItemTypesFor(MediaKind libraryKind) => switch (libraryKind) {
  MediaKind.movie => 'Movie',
  MediaKind.show => 'Series,Episode',
  MediaKind.clip => 'Video,MusicVideo',
  _ => 'Movie,Series,Episode,MusicAlbum,Audio',
};

const _personMediaItemTypes = 'Movie,Series';

const _peopleSearchCandidateLimit = 100;

const _baseFolderBrowseFields = 'UserData,PremiereDate,OriginalTitle,SortName';

const _baseFolderRowFields = 'SortName';

const _baseMusicAlbumRowFields = 'PremiereDate,OriginalTitle,SortName,DateCreated';

const _baseMusicTrackRowFields = 'UserData,PremiereDate,OriginalTitle,SortName';

const _baseQueueFields = 'UserData,PremiereDate';

const _episodeQueuePageSize = 200;

const _seriesLastPlayedConcurrency = 4;

const _seriesLastPlayedLookupLimit = 24;

const _seriesLastPlayedRequestTimeout = Duration(seconds: 3);

const _seriesLastPlayedBudget = Duration(seconds: 4);

const _childrenPageSize = 500;
const _pagedListPageSize = 200;

const _embyResumeWindowLimit = 300;

const _playableDescendantTypes = 'Movie,Episode,Audio';
const _playableFolderDescendantTypes = 'Movie,Episode,Video,MusicVideo';
const _episodeOrderQueryParameters = {
  'SortBy': 'ParentIndexNumber,IndexNumber,SortName',
  'SortOrder': 'Ascending,Ascending,Ascending',
};

const _excludeVirtualItemsQuery = {'ExcludeLocationTypes': 'Virtual'};

bool _isJellyfinFolderDto(Map<String, dynamic> item) {
  final type = (item['Type'] as String?)?.toLowerCase();
  return type == 'folder' || type == 'collectionfolder' || (type == null && item['IsFolder'] == true);
}

String _jellyfinFolderSortName(Map<String, dynamic> item) {
  final raw = item['SortName'] as String? ?? item['Name'] as String? ?? '';
  return raw.toLowerCase();
}

const _filtersTimeout = Duration(seconds: 8);

const _detailFields =
    'Overview,Genres,People,Studios,ProductionLocations,Tags,Taglines,DateCreated,DateLastSaved,'
    'PremiereDate,RecursiveItemCount,ChildCount,UserData,MediaSources,OriginalTitle,SortName,'
    'Chapters,'
    'Trickplay,'
    'ProviderIds';

mixin _JellyfinBrowseMethods on _JellyfinClientInternals {

  List<MediaLibrary>? _loadedLibraryViews;

  Future<List<MediaLibrary>>? _inFlightLibraries;

  @override
  Future<List<MediaLibrary>> fetchLibraries() {
    final inFlight = _inFlightLibraries;
    if (inFlight != null) return inFlight;

    final request = _fetchLibraries().then((libraries) {
      _loadedLibraryViews = libraries;
      return libraries;
    });
    _inFlightLibraries = request;
    return request.whenComplete(() {
      if (identical(_inFlightLibraries, request)) _inFlightLibraries = null;
    });
  }

  Future<List<MediaLibrary>> _fetchLibraries({AbortController? abort}) async {
    final response = await _http.get('/Users/${_segment(connection.userId)}/Views', abort: abort);
    abort?.throwIfAborted();
    throwIfHttpError(response);
    final items = _itemsArray(response.data);
    return items
        .where((view) {
          final ct = (view['CollectionType'] as String?)?.toLowerCase();
          return ct != 'boxsets' && ct != 'playlists';
        })
        .map((view) => JellyfinMappers.library(view, serverId: serverId, serverName: serverName, dialect: dialect))
        .whereType<MediaLibrary>()
        .toList();
  }

  Future<LibraryPage<MediaItem>> _fetchLibraryContent(
    String libraryId,
    LibraryQuery query, {
    AbortController? abort,
  }) async {
    final fields = switch (query.kind) {
      MediaKind.album => _musicAlbumRowFields,
      MediaKind.track => _musicTrackRowFields,
      _ => _browseFields,
    };
    final translator = JellyfinLibraryQueryTranslator(userId: connection.userId, parentId: libraryId, fields: fields);
    final params = translator.toQueryParameters(query);
    if (query.kind == MediaKind.album) {
      params['EnableUserData'] = 'false';
    }

    final isArtistQuery = query.kind == MediaKind.artist;
    final endpoint = isArtistQuery ? '/Artists/AlbumArtists' : '/Items';
    if (isArtistQuery) {
      params.remove('IncludeItemTypes');
      params.remove('Recursive');
    }

    final response = await _http.get(endpoint, queryParameters: params, abort: abort);
    throwIfHttpError(response);
    final data = response.data;
    final items = _itemsArray(data);
    final rawTotal = data is Map<String, dynamic> ? data['TotalRecordCount'] : null;
    final totalUnreliable = isArtistQuery && rawTotal == 0 && items.isNotEmpty;
    final total = rawTotal is int && !totalUnreliable
        ? rawTotal
        : fallbackPageTotal(offset: query.offset, itemCount: items.length, requestedSize: query.limit);
    return LibraryPage<MediaItem>(items: _mapItems(items), totalCount: total, offset: query.offset);
  }

  @override
  Future<LibraryFilterResult> fetchLibraryFiltersWithValues(String libraryId, {MediaKind? libraryKind}) async {
    const booleanOperators = [LibraryFilterOperator.is_, LibraryFilterOperator.isNot];
    const valueOperators = [LibraryFilterOperator.is_];
    final filters = <MediaFilter>[
      MediaFilter(
        filter: MediaFilterField.unwatched,
        filterType: MediaFilterType.boolean,
        key: 'jellyfin:unwatched',
        title: libraryKind?.isMusic == true
            ? t.libraries.filterCategories.unplayed
            : t.libraries.filterCategories.unwatched,
        type: 'filter',
        operators: booleanOperators,
      ),
      MediaFilter(
        filter: MediaFilterField.favorite,
        filterType: MediaFilterType.boolean,
        key: 'jellyfin:favorite',
        title: t.libraries.filterCategories.favorites,
        type: 'filter',
        operators: valueOperators,
      ),
    ];
    final data = await _safeFetchFilterPayload(libraryId);
    if (data == null) return LibraryFilterResult(filters: filters, cachedValues: const {});
    List<String> stringList(Object? raw) {
      if (raw is! List) return const [];
      return raw.whereType<String>().where((s) => s.isNotEmpty).toList();
    }

    List<String> yearList(Object? raw) {
      if (raw is! List) return const [];
      return raw
          .map(
            (year) => switch (year) {
              final num value => value.toInt().toString(),
              final String value => value,
              _ => '',
            },
          )
          .where((year) => year.isNotEmpty)
          .toList();
    }

    final raw = <String, List<String>>{
      'genre': stringList(data['Genres']),
      'contentRating': stringList(data['OfficialRatings']),
      'tag': stringList(data['Tags']),
      'year': yearList(data['Years']),
    };

    const order = ['genre', 'year', 'contentRating', 'tag'];
    final titles = {
      'genre': t.libraries.filterCategories.genre,
      'year': t.libraries.filterCategories.year,
      'contentRating': t.libraries.filterCategories.contentRating,
      'tag': t.libraries.filterCategories.tag,
    };
    final values = <String, List<MediaFilterValue>>{};
    for (final key in order) {
      final entries = raw[key];
      if (entries == null || entries.isEmpty) continue;
      filters.add(
        MediaFilter(
          filter: key,
          filterType: key == MediaFilterField.year ? MediaFilterType.integer : MediaFilterType.tag,
          key: 'jellyfin:$key',
          title: titles[key] ?? key,
          type: 'filter',
          operators: valueOperators,
        ),
      );
      final sorted = List<String>.from(entries);
      if (key == 'year') {
        sorted.sort((a, b) => (int.tryParse(b) ?? 0).compareTo(int.tryParse(a) ?? 0));
      } else {
        sorted.sort();
      }
      values[key] = sorted.map((v) => MediaFilterValue(key: v, title: v)).toList();
    }
    return LibraryFilterResult(filters: filters, cachedValues: values);
  }

  @override
  Future<List<LibraryGenre>> fetchLibraryGenres(String libraryId, {required MediaKind libraryKind}) async {
    final rows = await _fetchItemsArray('/Genres', {
      'UserId': connection.userId,
      'ParentId': libraryId,
      'Recursive': 'true',
      'IncludeItemTypes': ?switch (libraryKind) {
        MediaKind.movie => 'Movie',
        MediaKind.show => 'Series',
        _ => null,
      },
      'SortBy': 'SortName',
      'EnableImageTypes': 'Primary',
      'ImageTypeLimit': '1',
      'EnableTotalRecordCount': 'false',
    });
    final genres = <LibraryGenre>[];
    for (final row in rows) {
      final id = row['Id'];
      final name = row['Name'];
      if (name is! String || name.isEmpty) continue;
      final imageTags = row['ImageTags'];
      final primaryTag = imageTags is Map<String, dynamic> ? imageTags['Primary'] : null;
      genres.add(
        LibraryGenre(
          title: name,
          filterValue: name,
          artPath: id is String && id.isNotEmpty && primaryTag is String && primaryTag.isNotEmpty
              ? '/Items/${_segment(id)}/Images/Primary?tag=${Uri.encodeComponent(primaryTag)}'
              : null,
        ),
      );
    }
    return genres;
  }

  Future<Map<String, dynamic>?> _safeFetchFilterPayload(String libraryId) async {
    if (!dialect.supportsAggregateItemFilters) {
      return _safeFetchFilterFacets(libraryId);
    }

    try {
      final response = await _http.get(
        '/Items/Filters',
        queryParameters: {'userId': connection.userId, 'ParentId': libraryId},
        timeout: _filtersTimeout,
      );
      throwIfHttpError(response);
      final data = response.data;
      return data is Map<String, dynamic> ? data : null;
    } on MediaServerHttpException catch (e, st) {
      if (!e.isTransient) rethrow;
      appLogger.w('JellyfinClient: /Items/Filters timed out (filters disabled)', error: e, stackTrace: st);
      return null;
    }
  }

  Future<Map<String, dynamic>> _safeFetchFilterFacets(String libraryId) async {
    Future<List<String>> facet(String endpoint) async {
      try {
        return await _fetchFilterFacet(endpoint, libraryId);
      } on MediaServerHttpException catch (e, st) {
        if (!e.isTransient) rethrow;
        appLogger.w('MediaBrowserClient: $endpoint filter facet unreachable (facet empty)', error: e, stackTrace: st);
        return const [];
      }
    }

    final facets = await Future.wait([facet('/Genres'), facet('/OfficialRatings'), facet('/Tags'), facet('/Years')]);
    return {'Genres': facets[0], 'OfficialRatings': facets[1], 'Tags': facets[2], 'Years': facets[3]};
  }

  @override
  Future<List<String>> _fetchFilterFacet(String endpoint, String? libraryId) async {
    final response = await _http.get(
      endpoint,
      queryParameters: {'UserId': connection.userId, 'ParentId': ?libraryId, 'Recursive': 'true'},
    );
    throwIfHttpError(response);
    final data = response.data;
    if (data is! Map<String, dynamic>) return const [];
    final items = data['Items'];
    if (items is! List) return const [];
    final names = <String>[];
    for (final item in items) {
      if (item is! Map<String, dynamic>) continue;
      final name = item['Name'];
      if (name is String && name.isNotEmpty) names.add(name);
    }
    return names;
  }

  @override
  Future<List<MediaSort>> fetchSortOptions(String libraryId, {String? libraryType}) async {
    final sorts = [
      MediaSort(key: 'title', descKey: 'title:desc', title: t.libraries.sortLabels.title, defaultDirection: 'asc'),
      MediaSort(
        key: 'rating',
        descKey: 'rating:desc',
        title: t.libraries.sortLabels.communityRating,
        defaultDirection: 'desc',
      ),
      MediaSort(
        key: 'criticRating',
        descKey: 'criticRating:desc',
        title: t.libraries.sortLabels.criticRating,
        defaultDirection: 'desc',
      ),
      MediaSort(
        key: 'addedAt',
        descKey: 'addedAt:desc',
        title: t.libraries.sortLabels.dateAdded,
        defaultDirection: 'desc',
      ),
      MediaSort(
        key: 'lastViewedAt',
        descKey: 'lastViewedAt:desc',
        title: t.libraries.sortLabels.datePlayed,
        defaultDirection: 'desc',
      ),
      MediaSort(
        key: 'viewCount',
        descKey: 'viewCount:desc',
        title: t.libraries.sortLabels.playCount,
        defaultDirection: 'desc',
      ),
      MediaSort(
        key: 'productionYear',
        descKey: 'productionYear:desc',
        title: t.libraries.sortLabels.productionYear,
        defaultDirection: 'desc',
      ),
      MediaSort(
        key: 'runtime',
        descKey: 'runtime:desc',
        title: t.libraries.sortLabels.runtime,
        defaultDirection: 'desc',
      ),
      MediaSort(
        key: 'officialRating',
        descKey: 'officialRating:desc',
        title: t.libraries.sortLabels.officialRating,
        defaultDirection: 'asc',
      ),
      MediaSort(
        key: 'originallyAvailableAt',
        descKey: 'originallyAvailableAt:desc',
        title: t.libraries.sortLabels.premiereDate,
        defaultDirection: 'desc',
      ),
      MediaSort(
        key: 'startDate',
        descKey: 'startDate:desc',
        title: t.libraries.sortLabels.startDate,
        defaultDirection: 'asc',
      ),
      MediaSort(
        key: 'airTime',
        descKey: 'airTime:desc',
        title: t.libraries.sortLabels.airTime,
        defaultDirection: 'asc',
      ),
      MediaSort(key: 'studio', descKey: 'studio:desc', title: t.libraries.sortLabels.studio, defaultDirection: 'asc'),
      MediaSort(key: 'random', title: t.libraries.sortLabels.random, defaultDirection: 'asc'),
    ];

    if (libraryType?.toLowerCase() == 'show') {
      sorts.insert(
        4,
        MediaSort(
          key: 'episode.addedAt',
          descKey: 'episode.addedAt:desc',
          title: t.libraries.sortLabels.lastEpisodeDateAdded,
          defaultDirection: 'desc',
        ),
      );
    }

    return sorts;
  }

  @override
  Future<LibraryPage<MediaItem>> fetchLibraryPagedContent(
    String libraryId, {
    required LibraryQuery query,
    MediaKind? libraryKind,
    AbortController? abort,
  }) async {
    final effective =
        (query.kind == null && query.includeKinds.isEmpty && libraryKind != null && libraryKind != MediaKind.unknown)
        ? query.copyWith(kind: libraryKind)
        : query;
    return _fetchLibraryContent(libraryId, effective, abort: abort);
  }

  @override
  Future<void> refreshLibraryMetadata(String libraryId) async {
    final response = await _http.post(
      '/Items/${_segment(libraryId)}/Refresh',
      queryParameters: {
        'metadataRefreshMode': 'FullRefresh',
        'imageRefreshMode': 'Default',
        'replaceAllMetadata': 'false',
        'replaceAllImages': 'false',
      },
    );
    throwIfHttpError(response);
  }

  @override
  Future<void> scanLibrary(String libraryId) async {
    final response = await _http.post(
      '/Items/${_segment(libraryId)}/Refresh',
      queryParameters: {
        'Recursive': 'true',
        'metadataRefreshMode': 'Default',
        'imageRefreshMode': 'Default',
        'replaceAllMetadata': 'false',
        'replaceAllImages': 'false',
      },
    );
    throwIfHttpError(response);
  }

  @override
  Future<({MediaItem? item, MediaItem? onDeckEpisode})> fetchItemWithOnDeck(
    String id, {
    void Function(MediaItem item)? onItemReady,
  }) async {
    final item = await fetchItem(id);
    if (item == null) return (item: null, onDeckEpisode: null);
    onItemReady?.call(item);
    final stamped = isOfflineMode ? item : await _withLibraryFromAncestors(item);
    if (item.kind != MediaKind.show) return (item: stamped, onDeckEpisode: null);
    final nextUp = await _safeFetchItemsArray('/Shows/NextUp', {
      'seriesId': id,
      'userId': connection.userId,
      'Limit': '1',
      'Fields': _episodeRowFields,
      if (sendNextUpRewatching) 'EnableRewatching': 'true',
      ...jellyfinImageQueryParameters,
    });
    final onDeckEpisode = nextUp.isEmpty ? null : _mapItem(nextUp.first);
    return (item: stamped, onDeckEpisode: onDeckEpisode);
  }

  final Map<String, Future<MediaItem?>> _inFlightItems = {};

  @override
  Future<MediaItem?> fetchItem(String id) {
    final existing = _inFlightItems[id];
    if (existing != null) return existing;

    late final Future<MediaItem?> request;
    request = _fetchItemOnce(id).whenComplete(() {
      if (identical(_inFlightItems[id], request)) _inFlightItems.remove(id);
    });
    _inFlightItems[id] = request;
    return request;
  }

  Future<MediaItem?> fetchItemFreshCacheFirst(String id) async {
    final endpoint = '/Users/${_segment(connection.userId)}/Items/${_segment(id)}';
    try {
      final cached = await cache.getIfFresh(ServerId(cacheServerId), endpoint, maxAge: playbackMetadataCacheFreshness);
      if (cached != null) {
        final item = _mapItem(cached);
        if (item != null) return item;
      }
    } catch (e, st) {
      appLogger.w('JellyfinClient.fetchItemFreshCacheFirst cache read failed', error: e, stackTrace: st);
    }
    return fetchItem(id);
  }

  Future<MediaItem?> _fetchItemOnce(String id) async {
    final endpoint = '/Users/${_segment(connection.userId)}/Items/${_segment(id)}';
    if (isOfflineMode) {
      final cached = await cache.get(ServerId(cacheServerId), endpoint);
      if (cached is Map<String, dynamic>) return _mapItem(cached);
      return null;
    }
    try {
      final response = await _http.get(endpoint, queryParameters: {'Fields': _detailFields});
      throwIfHttpError(response);
      final data = response.data;
      if (data is! Map<String, dynamic>) return null;
      try {
        await cache.put(ServerId(cacheServerId), endpoint, data);
      } catch (e, st) {
        appLogger.w('JellyfinClient.fetchItem cache write failed', error: e, stackTrace: st);
      }
      return _mapItem(data);
    } on MediaServerHttpException catch (e) {
      if (e.statusCode == 404) return null;
      if (e.statusCode != null || e.isCancellation) rethrow;
      appLogger.w('JellyfinClient.fetchItem network call failed', error: e);
      final cached = await _cachedItemFallback(endpoint);
      if (cached != null) return cached;
      rethrow;
    } catch (e) {
      appLogger.w('JellyfinClient.fetchItem network call failed', error: e);
      final cached = await _cachedItemFallback(endpoint);
      if (cached != null) return cached;
      rethrow;
    }
  }

  Future<MediaItem?> _cachedItemFallback(String endpoint) async {
    try {
      final cached = await cache.get(ServerId(cacheServerId), endpoint);
      if (cached is Map<String, dynamic>) return _mapItem(cached);
    } catch (e, st) {
      appLogger.w('JellyfinClient.fetchItem cache fallback failed', error: e, stackTrace: st);
    }
    return null;
  }

  @override
  Future<List<MediaItem>> fetchChildren(String parentId) => _fetchChildrenInternal(parentId);

  Future<List<MediaItem>> _fetchChildrenInternal(
    String parentId, {
    void Function(List<MediaItem> itemsSoFar)? onPage,
  }) async {
    final seasonsKey = '/Shows/$parentId/Seasons?userId=${connection.userId}';
    final childrenKey = '/Items?ParentId=$parentId&userId=${connection.userId}';

    if (isOfflineMode) {
      final cachedSeasons = await cache.get(ServerId(cacheServerId), seasonsKey);
      if (cachedSeasons != null) {
        final items = _itemsArray(cachedSeasons);
        if (items.isNotEmpty) return _mapItems(items);
      }
      final cachedChildren = await cache.get(ServerId(cacheServerId), childrenKey);
      if (cachedChildren != null) {
        return _mapItems(_itemsArray(cachedChildren));
      }
      return const [];
    }

    try {
      final seasons = await _http.get(
        '/Shows/${_segment(parentId)}/Seasons',
        queryParameters: {'userId': connection.userId, 'Fields': _browseFields, ...jellyfinImageQueryParameters},
      );
      if (seasons.statusCode == 200) {
        final data = seasons.data;
        final items = _itemsArray(data);
        if (items.isNotEmpty && data is Map<String, dynamic>) {
          await cache.put(ServerId(cacheServerId), seasonsKey, data);
          return _mapItems(items);
        }
      }
    } on MediaServerHttpException {
    }
    final allRaw = await drainPages<Map<String, dynamic>>(
      (start, size) async {
        final response = await _http.get(
          '/Items',
          queryParameters: {
            'userId': connection.userId,
            'ParentId': parentId,
            'Fields': _episodeRowFields,
            'StartIndex': '$start',
            'Limit': '$size',
            ..._episodeOrderQueryParameters,
            ...jellyfinImageQueryParameters,
          },
        );
        throwIfHttpError(response);
        return _pagedItems(response.data, offset: start, requestedSize: size, map: (rows) => rows);
      },
      pageSize: _childrenPageSize,
      stopOnShortPage: true,
      onPage: onPage == null ? null : (raw) => onPage(_mapItems(raw)),
    );
    try {
      await cache.put(ServerId(cacheServerId), childrenKey, {'Items': allRaw, 'TotalRecordCount': allRaw.length});
    } catch (e, st) {
      appLogger.w('JellyfinClient.fetchChildren cache write failed', error: e, stackTrace: st);
    }
    return _mapItems(allRaw);
  }

  @override
  Future<LibraryPage<MediaItem>> fetchChildrenPage(
    String parentId, {
    int? start,
    int? size,
    AbortController? abort,
  }) async {
    final offset = start ?? 0;
    final pageSize = size ?? _pagedListPageSize;
    final seasonsKey = '/Shows/$parentId/Seasons?userId=${connection.userId}';
    final childrenKey = '/Items?ParentId=$parentId&userId=${connection.userId}';

    if (isOfflineMode) {
      final cachedSeasons = await cache.get(ServerId(cacheServerId), seasonsKey);
      if (cachedSeasons != null) {
        final allSeasons = _mapItems(_itemsArray(cachedSeasons));
        if (allSeasons.isNotEmpty) {
          final safeOffset = offset.clamp(0, allSeasons.length).toInt();
          final end = (safeOffset + pageSize).clamp(0, allSeasons.length).toInt();
          return LibraryPage<MediaItem>(
            items: allSeasons.sublist(safeOffset, end),
            totalCount: allSeasons.length,
            offset: offset,
          );
        }
      }
      final cached = await cache.get(ServerId(cacheServerId), childrenKey);
      final all = cached == null ? const <MediaItem>[] : _mapItems(_itemsArray(cached));
      final safeOffset = offset.clamp(0, all.length).toInt();
      final end = (safeOffset + pageSize).clamp(0, all.length).toInt();
      final pageItems = all.sublist(safeOffset, end);
      return LibraryPage<MediaItem>(items: pageItems, totalCount: all.length, offset: offset);
    }

    try {
      final seasons = await _http.get(
        '/Shows/${_segment(parentId)}/Seasons',
        queryParameters: {
          'userId': connection.userId,
          'StartIndex': offset.toString(),
          'Limit': pageSize.toString(),
          'EnableTotalRecordCount': 'true',
          'Fields': _browseFields,
          ...jellyfinImageQueryParameters,
        },
        abort: abort,
      );
      if (seasons.statusCode == 200) {
        final data = seasons.data;
        final items = _itemsArray(data);
        final rawTotal = data is Map<String, dynamic> ? data['TotalRecordCount'] : null;
        if (items.isNotEmpty || (rawTotal is int && rawTotal > 0)) {
          return _pagedItems(data, offset: offset, requestedSize: pageSize, map: _mapItems);
        }
      }
    } on MediaServerHttpException {
    }

    final response = await _http.get(
      '/Items',
      queryParameters: {
        'userId': connection.userId,
        'ParentId': parentId,
        'StartIndex': offset.toString(),
        'Limit': pageSize.toString(),
        'EnableTotalRecordCount': 'true',
        'Fields': _episodeRowFields,
        ..._episodeOrderQueryParameters,
        ...jellyfinImageQueryParameters,
      },
      abort: abort,
    );
    throwIfHttpError(response);
    return _pagedItems(response.data, offset: offset, requestedSize: pageSize, map: _mapItems);
  }

  Future<LibraryPage<MediaItem>> fetchSeasonEpisodesPage(
    String seriesId,
    String seasonId, {
    int? start,
    int? size,
    AbortController? abort,
  }) async {
    if (isOfflineMode) {
      return fetchChildrenPage(seasonId, start: start, size: size, abort: abort);
    }

    final offset = start ?? 0;
    final pageSize = size ?? _pagedListPageSize;
    final response = await _http.get(
      '/Shows/${_segment(seriesId)}/Episodes',
      queryParameters: {
        'userId': connection.userId,
        'SeasonId': seasonId,
        'StartIndex': offset.toString(),
        'Limit': pageSize.toString(),
        'EnableTotalRecordCount': 'true',
        'IsMissing': 'false',
        'IsVirtualUnaired': 'false',
        'Fields': _episodeRowFields,
        ...jellyfinImageQueryParameters,
      },
      abort: abort,
    );
    throwIfHttpError(response);
    return _pagedItems(response.data, offset: offset, requestedSize: pageSize, map: _mapItems);
  }

  @override
  Future<List<MediaItem>> fetchLibraryFolders(String libraryId, {void Function(List<MediaItem> itemsSoFar)? onPage}) =>
      _fetchFolderChildren(libraryId, onPage: onPage);

  @override
  Future<List<MediaItem>> fetchFolderChildren(
    MediaItem folder, {
    String? libraryId,
    String? libraryTitle,
    void Function(List<MediaItem> itemsSoFar)? onPage,
  }) {
    if (folder.kind == MediaKind.show || folder.kind == MediaKind.season) {
      return _fetchChildrenInternal(folder.id, onPage: onPage);
    }
    return _fetchFolderChildren(folder.id, onPage: onPage);
  }

  Future<List<Map<String, dynamic>>> _pageFolderQuery(
    String parentId,
    Map<String, String> typeParams,
    String fields, {
    void Function(List<Map<String, dynamic>> rowsSoFar)? onRawPage,
  }) {
    return drainPages<Map<String, dynamic>>(
      (start, size) async {
        final response = await _http.get(
          '/Items',
          queryParameters: {
            'userId': connection.userId,
            'ParentId': parentId,
            'Recursive': 'false',
            'StartIndex': '$start',
            'Limit': '$size',
            'EnableTotalRecordCount': 'true',
            'SortBy': 'SortName',
            'SortOrder': 'Ascending',
            'Fields': fields,
            ...typeParams,
            ...jellyfinImageQueryParameters,
          },
        );
        throwIfHttpError(response);
        return _pagedItems(response.data, offset: start, requestedSize: size, map: (rows) => rows);
      },
      pageSize: _childrenPageSize,
      stopOnShortPage: true,
      onPage: onRawPage,
    );
  }

  Future<List<MediaItem>> _fetchFolderChildren(
    String parentId, {
    void Function(List<MediaItem> itemsSoFar)? onPage,
  }) async {
    final cacheKey = '/Items?ParentId=$parentId&Recursive=false&userId=${connection.userId}';
    if (isOfflineMode) {
      final cached = await cache.get(ServerId(cacheServerId), cacheKey);
      return cached == null ? const [] : _mapItems(_itemsArray(cached));
    }

    List<Map<String, dynamic>>? folderRows;
    final foldersFuture = _pageFolderQuery(parentId, {
      'IncludeItemTypes': 'Folder,CollectionFolder',
      'EnableUserData': 'false',
    }, _folderRowFields).then((rows) => folderRows = rows);

    final mediaFuture = _pageFolderQuery(
      parentId,
      {'ExcludeItemTypes': 'Folder,CollectionFolder'},
      _folderBrowseFields,
      onRawPage: onPage == null
          ? null
          : (rowsSoFar) {
              final folders = folderRows;
              if (folders == null) return;
              onPage(List<MediaItem>.unmodifiable(_mapItems([...folders, ...rowsSoFar])));
            },
    );

    final results = await Future.wait([foldersFuture, mediaFuture]);
    final allRaw = <Map<String, dynamic>>[...results[0], ...results[1]];

    allRaw.sort((a, b) {
      final folderRank = (_isJellyfinFolderDto(a) ? 0 : 1).compareTo(_isJellyfinFolderDto(b) ? 0 : 1);
      if (folderRank != 0) return folderRank;
      return _jellyfinFolderSortName(a).compareTo(_jellyfinFolderSortName(b));
    });

    try {
      await cache.put(ServerId(cacheServerId), cacheKey, {'Items': allRaw, 'TotalRecordCount': allRaw.length});
    } catch (e, st) {
      appLogger.w('JellyfinClient.fetchFolderChildren cache write failed', error: e, stackTrace: st);
    }
    return _mapItems(allRaw);
  }

  @override
  Future<List<MediaItem>> fetchPlayableDescendants(String parentId, {AbortController? abort}) async {
    final items = await _fetchAllPlayableDescendants(
      parentId,
      includeItemTypes: _playableDescendantTypes,
      abort: abort,
    );
    abort?.throwIfAborted();
    if (items.isNotEmpty) return items;
    return _fetchAllPlayableDescendants(parentId, includeItemTypes: 'Audio', byAlbumArtist: true, abort: abort);
  }

  Future<List<MediaItem>> fetchPlayableFolderDescendants(String parentId, {AbortController? abort}) {
    return _fetchAllPlayableDescendants(parentId, includeItemTypes: _playableFolderDescendantTypes, abort: abort);
  }

  Future<List<MediaItem>> fetchRandomLibraryVideos(
    String libraryId, {
    required int limit,
    AbortController? abort,
  }) async {
    final page = await _fetchPlayableDescendantsPage(
      libraryId,
      start: 0,
      size: limit,
      abort: abort,
      includeItemTypes: _playableFolderDescendantTypes,
      randomOrder: true,
    );
    return page.items;
  }

  Future<List<MediaItem>> _fetchAllPlayableDescendants(
    String parentId, {
    required String includeItemTypes,
    bool byAlbumArtist = false,
    AbortController? abort,
  }) {
    return drainPages<MediaItem>(
      (start, size) => _fetchPlayableDescendantsPage(
        parentId,
        start: start,
        size: size,
        abort: abort,
        includeItemTypes: includeItemTypes,
        byAlbumArtist: byAlbumArtist,
      ),
      pageSize: _pagedListPageSize,
      abort: abort,
    );
  }

  @override
  Future<LibraryPage<MediaItem>> fetchPlayableDescendantsPage(
    String parentId, {
    int? start,
    int? size,
    AbortController? abort,
  }) {
    return _fetchPlayableDescendantsPage(
      parentId,
      start: start,
      size: size,
      abort: abort,
      includeItemTypes: _playableDescendantTypes,
    );
  }

  Future<LibraryPage<MediaItem>> _fetchPlayableDescendantsPage(
    String parentId, {
    int? start,
    int? size,
    AbortController? abort,
    required String includeItemTypes,
    bool byAlbumArtist = false,
    bool randomOrder = false,
  }) async {
    final offset = start ?? 0;
    final pageSize = size ?? _pagedListPageSize;
    final response = await _http.get(
      '/Items',
      queryParameters: {
        'userId': connection.userId,
        if (byAlbumArtist) 'AlbumArtistIds': parentId else 'ParentId': parentId,
        'Recursive': 'true',
        'IncludeItemTypes': includeItemTypes,
        if (randomOrder) 'SortBy': 'Random',
        'StartIndex': offset.toString(),
        'Limit': pageSize.toString(),
        'Fields': _episodeRowFields,
        ..._excludeVirtualItemsQuery,
        ...jellyfinImageQueryParameters,
      },
      abort: abort,
    );
    throwIfHttpError(response);
    return _pagedItems(response.data, offset: offset, requestedSize: pageSize, map: _mapItems);
  }

  @override
  Future<List<MediaItem>?> fetchClientSideEpisodeQueue(String seriesId, {AbortController? abort}) async {
    final all = await drainPages<MediaItem>(
      (start, size) async {
        final response = await _http.get(
          '/Shows/${_segment(seriesId)}/Episodes',
          queryParameters: {
            'userId': connection.userId,
            'Fields': _queueFields,
            'StartIndex': '$start',
            'Limit': '$size',
            'IsMissing': 'false',
            'IsVirtualUnaired': 'false',
            ..._episodeOrderQueryParameters,
            ...jellyfinImageQueryParameters,
          },
          abort: abort,
        );
        abort?.throwIfAborted();
        throwIfHttpError(response);
        return _pagedItems(response.data, offset: start, requestedSize: size, map: _mapItems);
      },
      pageSize: _episodeQueuePageSize,
      abort: abort,
      stopOnShortPage: true,
    );

    abort?.throwIfAborted();
    final ordering = effectiveSpecialsOrdering();
    if (ordering != SpecialsOrdering.respectServer) {
      sortEpisodesByWatchOrder(all, ordering: ordering);
    }
    return all;
  }

  @override
  Future<List<MediaItem>> searchItems(
    String query, {
    int limit = 100,
    AbortController? abort,
    Set<String> excludedLibraryIds = const {},
  }) async {
    final libraries = await _searchLibraryViews(abort: abort);
    final visible = [
      for (final library in libraries)
        if (!excludedLibraryIds.contains(library.id) && library.kind != MediaKind.photo) library,
    ];
    if (visible.isEmpty) return const [];

    const concurrency = 3;
    final deduplicated = <String, MediaItem>{};
    for (var start = 0; start < visible.length; start += concurrency) {
      abort?.throwIfAborted();
      final batch = visible.skip(start).take(concurrency);
      final results = await Future.wait([
        for (final library in batch) _searchLibrary(library, query, limit: limit, abort: abort),
      ]);
      for (final items in results) {
        for (final item in items) {
          deduplicated.putIfAbsent(item.id, () => item);
        }
      }
    }
    return deduplicated.values.toList();
  }

  Future<List<MediaItem>> _searchLibrary(
    MediaLibrary library,
    String query, {
    required int limit,
    AbortController? abort,
  }) async {
    final itemFutures = library.kind == MediaKind.artist
        ? <Future<List<Map<String, dynamic>>>>[
            _fetchItemsArray('/Items', {
              'userId': connection.userId,
              'SearchTerm': query,
              'Recursive': 'true',
              'Limit': limit.toString(),
              'IncludeItemTypes': 'MusicAlbum',
              'ParentId': library.id,
              'Fields': _musicAlbumRowFields,
              'EnableUserData': 'false',
              'EnableTotalRecordCount': 'false',
              ...jellyfinImageQueryParameters,
            }, abort: abort),
            _fetchItemsArray('/Items', {
              'userId': connection.userId,
              'SearchTerm': query,
              'Recursive': 'true',
              'Limit': limit.toString(),
              'IncludeItemTypes': 'Audio',
              'ParentId': library.id,
              'Fields': _musicTrackRowFields,
              'EnableTotalRecordCount': 'false',
              ...jellyfinImageQueryParameters,
            }, abort: abort),
          ]
        : library.kind == MediaKind.movie && dialect.searchesMovieLibrariesByMediaType
        ? <Future<List<Map<String, dynamic>>>>[
            _fetchItemsArray('/Items', {
              'userId': connection.userId,
              'SearchTerm': query,
              'Recursive': 'true',
              'Limit': limit.toString(),
              'MediaTypes': 'Video',
              'ParentId': library.id,
              'Fields': _browseFields,
              'EnableTotalRecordCount': 'false',
              ...jellyfinImageQueryParameters,
            }, abort: abort).then(
              (rows) => [
                for (final row in rows)
                  if (row['Type'] == 'Movie') row,
              ],
            ),
          ]
        : <Future<List<Map<String, dynamic>>>>[
            _fetchItemsArray('/Items', {
              'userId': connection.userId,
              'SearchTerm': query,
              'Recursive': 'true',
              'Limit': limit.toString(),
              'IncludeItemTypes': _searchItemTypesFor(library.kind),
              'ParentId': library.id,
              'Fields': _browseFields,
              'EnableTotalRecordCount': 'false',
              ...jellyfinImageQueryParameters,
            }, abort: abort),
          ];
    final artistsFuture = library.kind == MediaKind.artist
        ? _safeFetchItemsArray('/Artists', {
            'userId': connection.userId,
            'searchTerm': query,
            'Limit': limit.toString(),
            'parentId': library.id,
            'EnableTotalRecordCount': 'false',
            ...jellyfinImageQueryParameters,
          }, abort: abort)
        : Future<List<Map<String, dynamic>>>.value(const []);

    final results = await Future.wait([...itemFutures, artistsFuture]);
    abort?.throwIfAborted();
    return [
      for (final item in _mapItems([for (final result in results) ...result]))
        item.copyWith(libraryId: library.id, libraryTitle: library.title),
    ];
  }

  Future<List<MediaLibrary>> _searchLibraryViews({AbortController? abort}) async {
    var libraries = _loadedLibraryViews;
    if (libraries == null) {
      libraries = await _fetchLibraries(abort: abort);
      _loadedLibraryViews ??= libraries;
    }
    abort?.throwIfAborted();
    return libraries;
  }

  @override
  Future<List<MediaPerson>> searchPeople(
    String query, {
    int limit = defaultPeopleSearchLimit,
    AbortController? abort,
    Set<String> excludedLibraryIds = const {},
  }) async {
    List<MediaLibrary>? checkedLibraries;
    if (excludedLibraryIds.isNotEmpty) {
      final titleLibraries = [
        for (final library in await _searchLibraryViews(abort: abort))
          if (library.kind != MediaKind.artist && library.kind != MediaKind.photo) library,
      ];
      final visible = [
        for (final library in titleLibraries)
          if (!excludedLibraryIds.contains(library.id)) library,
      ];
      if (visible.isEmpty) return const [];
      if (visible.length < titleLibraries.length) checkedLibraries = visible;
    }

    final viaItems = dialect.searchesPeopleThroughItems;
    final rows = await _fetchItemsArray(viaItems ? '/Items' : '/Persons', {
      'userId': connection.userId,
      'SearchTerm': query,
      if (viaItems) ...{'IncludeItemTypes': 'Person', 'Recursive': 'true'},
      'PersonTypes': 'Actor,Director',
      'Limit': '$_peopleSearchCandidateLimit',
      'EnableImageTypes': 'Primary',
      'ImageTypeLimit': '1',
      'EnableUserData': 'false',
      'EnableTotalRecordCount': 'false',
    }, abort: abort);
    final ranked = rankPeopleSearchResults([for (final row in rows) ?_personFromJson(row)], query, limit: limit);

    const concurrency = 3;
    final found = <MediaPerson>[];
    for (var start = 0; start < ranked.length; start += concurrency) {
      abort?.throwIfAborted();
      final batch = ranked.skip(start).take(concurrency).toList(growable: false);
      final hasMedia = await Future.wait([
        for (final person in batch) _personHasVisibleMedia(person.id, libraries: checkedLibraries, abort: abort),
      ]);
      for (var index = 0; index < batch.length; index++) {
        if (hasMedia[index]) found.add(batch[index]);
      }
    }
    return found;
  }

  MediaPerson? _personFromJson(Map<String, dynamic> json) {
    final id = json['Id'];
    final name = json['Name'];
    if (id is! String || id.isEmpty || name is! String || name.trim().isEmpty) return null;
    final imageTags = json['ImageTags'];
    final primaryTag = imageTags is Map<String, dynamic> ? imageTags['Primary'] : null;
    return MediaPerson(
      id: id,
      name: name,
      thumbPath: primaryTag is String && primaryTag.isNotEmpty
          ? _absolutizeImagePath('/Items/${_segment(id)}/Images/Primary?tag=${Uri.encodeComponent(primaryTag)}')
          : null,
      backend: backend,
      serverId: serverId,
      serverName: serverName,
    );
  }

  Future<bool> _personHasVisibleMedia(
    String personId, {
    required List<MediaLibrary>? libraries,
    AbortController? abort,
  }) async {
    if (libraries == null) return _personHasMedia(personId, abort: abort);
    for (final library in libraries) {
      if (await _personHasMedia(personId, parentId: library.id, abort: abort)) return true;
    }
    return false;
  }

  Future<bool> _personHasMedia(String personId, {String? parentId, AbortController? abort}) async {
    final items = await _fetchItemsArray('/Items', {
      'userId': connection.userId,
      'PersonIds': personId,
      'IncludeItemTypes': _personMediaItemTypes,
      'Recursive': 'true',
      'ParentId': ?parentId,
      'Limit': '1',
      'CollapseBoxSetItems': 'false',
      'EnableTotalRecordCount': 'false',
      'EnableImages': 'false',
      'EnableUserData': 'false',
    }, abort: abort);
    return items.isNotEmpty;
  }

  @override
  Future<List<MediaItem>?> findByExternalIds(
    ExternalIds ids, {
    required MediaKind kind,
    List<String> titles = const [],
    int? year,
    String? plexGuid,
    ExternalSeasonRef? season,
  }) async {
    final itemType = switch (kind) {
      MediaKind.movie => 'Movie',
      MediaKind.show => 'Series',
      _ => null,
    };
    if (itemType == null || !ids.hasAny || titles.isEmpty) return null;

    final seasonIndex = season?.agreedSeason;
    final shouldGateSeason = kind == MediaKind.show && seasonIndex != null && seasonIndex > 1;
    final skipYearWindow = season?.isSequel ?? false;

    final years = year != null && !skipYearWindow ? '${year - 1},$year,${year + 1}' : null;
    final pages = await Future.wait([
      for (var index = 0; index < titles.length; index++)
        _fetchItemsArray('/Items', {
          'userId': connection.userId,
          'SearchTerm': titles[index],
          'Recursive': 'true',
          'Limit': '50',
          'IncludeItemTypes': itemType,
          'Fields': 'ProviderIds,$_browseFields',
          'years': ?(index == 0 ? years : null),
          ...jellyfinImageQueryParameters,
        }, retry: _libraryLookupRetry),
    ]);
    final seen = <String>{};
    final matches = [
      for (final page in pages)
        for (final item in _mapItems(ExternalIds.jellyfinCandidatesMatching(page, ids)))
          if (seen.add(item.id)) item,
    ];
    if (matches.isEmpty) return const [];

    final kept = shouldGateSeason ? await _keepMatchesWithSeason(matches, seasonIndex) : matches;
    return Future.wait([for (final item in kept) _withLibraryFromAncestors(item)]);
  }

  Future<List<MediaItem>> _keepMatchesWithSeason(List<MediaItem> items, int seasonIndex) async {
    final kept = await Future.wait([
      for (final item in items)
        fetchChildren(
          item.id,
        ).then((children) => children.any((child) => child.kind == MediaKind.season && child.index == seasonIndex)),
    ]);
    return [
      for (var index = 0; index < items.length; index++)
        if (kept[index]) items[index],
    ];
  }

  Future<MediaItem> _withLibraryFromAncestors(MediaItem item) => _stampAncestorLibrary(item, _libraryAncestor(item.id));

  @override
  Future<MediaItem> stampLibrary(MediaItem item) => _withLibraryFromAncestors(item);

  Future<MediaItem> _stampAncestorLibrary(MediaItem item, Future<({String? id, String? title})?>? ancestor) async {
    final library = await ancestor;
    if (library == null) return item;
    return item.copyWith(libraryId: library.id, libraryTitle: library.title);
  }

  Future<({String? id, String? title})?> _libraryAncestor(String itemId) async {
    try {
      final response = await _http.get(
        '/Items/${_segment(itemId)}/Ancestors',
        queryParameters: {'userId': connection.userId},
      );
      throwIfHttpError(response);
      final data = response.data;
      if (data is List) {
        for (final ancestor in data.whereType<Map<String, dynamic>>()) {
          if (ancestor['Type'] == 'CollectionFolder') {
            return (id: ancestor['Id'] as String?, title: ancestor['Name'] as String?);
          }
        }
      }
    } catch (e) {
      appLogger.d('Jellyfin ancestors lookup failed for $itemId', error: e);
    }
    return null;
  }

  @override
  Future<LibraryPage<MediaItem>> fetchPersonMediaPage(
    String personId, {
    int? start,
    int? size,
    AbortController? abort,
  }) async {
    final offset = start ?? 0;
    final pageSize = size ?? _pagedListPageSize;
    final response = await _http.get(
      '/Items',
      queryParameters: {
        'userId': connection.userId,
        'PersonIds': personId,
        'IncludeItemTypes': _personMediaItemTypes,
        'Recursive': 'true',
        'StartIndex': offset.toString(),
        'Limit': pageSize.toString(),
        'Fields': _browseFields,
        'SortBy': 'PremiereDate,ProductionYear,SortName',
        'SortOrder': 'Descending,Descending,Ascending',
        'CollapseBoxSetItems': 'false',
        ...jellyfinImageQueryParameters,
      },
      abort: abort,
    );
    throwIfHttpError(response);
    return _pagedItems(response.data, offset: offset, requestedSize: pageSize, map: _mapItems);
  }

  @override
  Future<MediaPersonDetails> fetchPersonDetails(String personId, {AbortController? abort}) async {
    if (isOfflineMode) return MediaPersonDetails.empty;
    final response = await _http.get(
      '/Users/${_segment(connection.userId)}/Items/${_segment(personId)}',
      queryParameters: {'Fields': 'Overview,ProductionLocations'},
      abort: abort,
    );
    throwIfHttpError(response);
    final data = response.data;
    return data is Map<String, dynamic> ? JellyfinMappers.personDetails(data) : MediaPersonDetails.empty;
  }

  @override
  Future<List<MediaItem>> fetchContinueWatching({int? count = 20, Set<String> excludedLibraryIds = const {}}) async {
    if (excludedLibraryIds.isEmpty) {
      final rows = await _continueWatchingRows(count: count);
      return _mergeContinueWatchingAndNextUp(resume: rows.resume, nextUp: rows.nextUp, limit: count);
    }

    var libraries = _loadedLibraryViews;
    if (libraries == null) {
      libraries = await _fetchLibraries();
      _loadedLibraryViews ??= libraries;
    }
    final visible = [
      for (final library in libraries)
        if (!excludedLibraryIds.contains(library.id) && library.kind != MediaKind.artist) library,
    ];
    const concurrency = 3;
    final resume = <MediaItem>[];
    final nextUp = <MediaItem>[];
    for (var start = 0; start < visible.length; start += concurrency) {
      final batch = await Future.wait([
        for (final library in visible.skip(start).take(concurrency))
          _continueWatchingRows(count: count, library: library),
      ]);
      for (final rows in batch) {
        resume.addAll(rows.resume);
        nextUp.addAll(rows.nextUp);
      }
    }
    return _mergeContinueWatchingAndNextUp(resume: resume, nextUp: nextUp, limit: count);
  }

  Future<({List<MediaItem> resume, List<MediaItem> nextUp})> _continueWatchingRows({
    int? count,
    MediaLibrary? library,
  }) async {
    final parentId = library?.id;
    List<MediaItem> stamped(List<MediaItem> items) => library == null
        ? items
        : [for (final item in items) item.copyWith(libraryId: library.id, libraryTitle: library.title)];

    if (!dialect.resumeReturnsOnlyStartedItems) {
      final split = _splitEmbyResumeRows(
        await _fetchItemsArray(
          paths.resumeItems,
          _embyResumeWindowQuery(parentId: parentId),
          retry: _continueWatchingRetry,
        ),
      );
      return (
        resume: stamped(_mapItems(split.resume)),
        nextUp: stamped(_mapItems(await _stampEmbyNextUpRows(split.nextUp, parentId: parentId))),
      );
    }

    final results = await Future.wait([
      _fetchItemsArray(
        paths.resumeItems,
        _resumeItemsQuery(limit: count, parentId: parentId),
        retry: _continueWatchingRetry,
      ),
      _safeFetchItemsArray(
        '/Shows/NextUp',
        _nextUpQuery(limit: count, parentId: parentId),
        retry: _continueWatchingRetry,
      ),
    ]);

    return (
      resume: stamped(_mapItems(results.first)),
      nextUp: stamped(await _attachSeriesLastPlayed(_mapItems(results[1]))),
    );
  }

  @override
  Future<List<MediaHub>> fetchGlobalHubs({
    int limit = defaultHubPreviewLimit,
    bool includePlaybackHubs = true,
    HubFetchDiagnostics? diagnostics,
  }) async {
    return _playbackHubSet(
      idPrefix: 'home',
      limit: limit,
      includePlaybackHubs: includePlaybackHubs,
      includeNextUp: true,
      retry: _homeHubRetry,
      latestItemTypes: 'Movie,Series,Episode',
      continueTitle: t.discover.continueWatching,
      nextUpTitle: t.discover.nextUp,
      recentTitle: t.discover.recentlyAdded,
      diagnostics: diagnostics,
    );
  }

  @override
  Future<List<MediaHub>> fetchLibraryHubs(
    String libraryId, {
    required String libraryName,
    int limit = defaultHubPreviewLimit,
    bool includePlaybackHubs = true,
    MediaKind? libraryKind,
    HubFetchDiagnostics? diagnostics,
  }) async {
    if (libraryKind == MediaKind.artist) {
      return _fetchMusicLibraryHubs(
        libraryId,
        libraryName: libraryName,
        limit: limit,
        includePlaybackHubs: includePlaybackHubs,
        diagnostics: diagnostics,
      );
    }

    return _playbackHubSet(
      library: (id: libraryId, name: libraryName),
      idPrefix: 'library.$libraryId',
      limit: limit,
      includePlaybackHubs: includePlaybackHubs,
      includeNextUp: libraryKind == null || libraryKind == MediaKind.show,
      retry: _libraryHubRetry,
      continueTitle: t.discover.continueWatchingIn(library: libraryName),
      nextUpTitle: t.discover.nextUpIn(library: libraryName),
      recentTitle: t.discover.recentlyAddedIn(library: libraryName),
      diagnostics: diagnostics,
    );
  }

  Future<List<MediaHub>> _playbackHubSet({
    required String idPrefix,
    required int limit,
    required bool includePlaybackHubs,
    required bool includeNextUp,
    required _HubRetryPolicy retry,
    required String continueTitle,
    required String nextUpTitle,
    required String recentTitle,
    ({String id, String name})? library,
    String? latestItemTypes,
    HubFetchDiagnostics? diagnostics,
  }) async {
    final parentId = library?.id;
    final mapItem = library == null ? _mapItem : _libraryRowMapper(library.id, library.name);
    final latestFuture = _safeFetchItemsArray(
      _latestItemsPath,
      {
        'Limit': limit.toString(),
        'ParentId': ?parentId,
        'Fields': _hubRowFields,
        'IncludeItemTypes': ?latestItemTypes,
        ...jellyfinImageQueryParameters,
      },
      retry: retry,
      diagnostics: diagnostics,
    );

    MediaHub hub(String suffix, String title, String type, List<Map<String, dynamic>> items) =>
        JellyfinMappers.syntheticHub(
          mapItem: mapItem,
          identifier: '$idPrefix.$suffix',
          title: title,
          type: type,
          items: items,
          previewLimit: limit,
          serverId: serverId,
          serverName: serverName,
        );

    if (!includePlaybackHubs) {
      final latest = await latestFuture;
      return [hub('recent', recentTitle, 'mixed', latest)].where((h) => h.items.isNotEmpty).toList();
    }

    final Future<List<Map<String, dynamic>>> resumeRowsFuture;
    final Future<List<Map<String, dynamic>>> nextUpRowsFuture;
    if (dialect.resumeReturnsOnlyStartedItems) {
      resumeRowsFuture = _safeFetchItemsArray(
        paths.resumeItems,
        _resumeItemsQuery(limit: limit, parentId: parentId),
        retry: retry,
        diagnostics: diagnostics,
      );
      nextUpRowsFuture = includeNextUp
          ? _safeFetchItemsArray(
              '/Shows/NextUp',
              _nextUpQuery(limit: limit, parentId: parentId),
              retry: retry,
              diagnostics: diagnostics,
            )
          : Future.value(const <Map<String, dynamic>>[]);
    } else {
      final splitFuture = _safeFetchItemsArray(
        paths.resumeItems,
        _embyResumeWindowQuery(parentId: parentId),
        retry: retry,
        diagnostics: diagnostics,
      ).then(_splitEmbyResumeRows);
      resumeRowsFuture = splitFuture.then((split) => split.resume);
      nextUpRowsFuture = includeNextUp
          ? splitFuture.then((split) => _stampEmbyNextUpRows(split.nextUp, parentId: parentId))
          : Future.value(const <Map<String, dynamic>>[]);
    }

    final results = await Future.wait([latestFuture, resumeRowsFuture, nextUpRowsFuture]);

    return [
      hub('continue', continueTitle, 'mixed', results[1].take(limit).toList(growable: false)),
      hub('nextup', nextUpTitle, 'episode', results[2].take(limit).toList(growable: false)),
      hub('recent', recentTitle, 'mixed', results.first),
    ].where((h) => h.items.isNotEmpty).toList();
  }

  MediaItem? Function(Map<String, dynamic>) _libraryRowMapper(String libraryId, String libraryName) =>
      (json) => _mapItem(json)?.copyWith(libraryId: libraryId, libraryTitle: libraryName);

  Future<List<MediaHub>> _fetchMusicLibraryHubs(
    String libraryId, {
    required String libraryName,
    required int limit,
    required bool includePlaybackHubs,
    HubFetchDiagnostics? diagnostics,
  }) async {
    final mapItem = _libraryRowMapper(libraryId, libraryName);
    final latestFuture = _safeFetchItemsArray(
      _latestItemsPath,
      _latestAlbumsQuery(limit: limit, parentId: libraryId),
      retry: _libraryHubRetry,
      diagnostics: diagnostics,
    );

    MediaHub latestAlbumsHub(List<Map<String, dynamic>> items) => JellyfinMappers.syntheticHub(
      mapItem: mapItem,
      identifier: 'library.$libraryId.latestalbums',
      title: t.discover.latestAlbumsIn(library: libraryName),
      type: 'album',
      items: items,
      previewLimit: limit,
      serverId: serverId,
      serverName: serverName,
    );

    if (!includePlaybackHubs) {
      return [latestAlbumsHub(await latestFuture)].where((hub) => hub.items.isNotEmpty).toList();
    }
    final results = await Future.wait([
      latestFuture,
      _safeFetchItemsArray(
        '/Items',
        _playedTracksQuery(sortBy: 'DatePlayed', limit: limit, parentId: libraryId),
        retry: _libraryHubRetry,
        diagnostics: diagnostics,
      ),
      _safeFetchItemsArray(
        '/Items',
        _playedTracksQuery(sortBy: 'PlayCount', limit: limit, parentId: libraryId),
        retry: _libraryHubRetry,
        diagnostics: diagnostics,
      ),
    ]);

    return [
      latestAlbumsHub(results.first),
      JellyfinMappers.syntheticHub(
        mapItem: mapItem,
        identifier: 'library.$libraryId.recentlyplayed',
        title: t.discover.recentlyPlayedIn(library: libraryName),
        type: 'track',
        items: results[1],
        previewLimit: limit,
        serverId: serverId,
        serverName: serverName,
      ),
      JellyfinMappers.syntheticHub(
        mapItem: mapItem,
        identifier: 'library.$libraryId.mostplayed',
        title: t.discover.mostPlayedIn(library: libraryName),
        type: 'track',
        items: results[2],
        previewLimit: limit,
        serverId: serverId,
        serverName: serverName,
      ),
    ].where((h) => h.items.isNotEmpty).toList();
  }

  @override
  Future<List<MediaItem>> fetchMoreHubItems(String hubId, {int? limit}) async {
    try {
      final page = await fetchMoreHubItemsPage(hubId, start: 0, size: limit ?? 50);
      return page.items;
    } catch (e, st) {
      if (e is MediaServerHttpException && e.isCancellation) rethrow;
      appLogger.w('JellyfinClient: failed to fetch hub items for $hubId (treating as empty)', error: e, stackTrace: st);
      return const [];
    }
  }

  @override
  Future<LibraryPage<MediaItem>> fetchMoreHubItemsPage(
    String hubId, {
    int? start,
    int? size,
    AbortController? abort,
  }) async {
    final offset = start ?? 0;
    final pageSize = size ?? 50;
    final effectiveLimit = pageSize.toString();
    String? parentId;
    if (hubId.startsWith('library.')) {
      final rest = hubId.substring('library.'.length);
      final dot = rest.lastIndexOf('.');
      if (dot > 0) parentId = rest.substring(0, dot);
    }
    final tail = hubId.split('.').last;
    switch (tail) {
      case 'recent':
        return _safeFetchMediaPage(
          '/Items',
          {
            'userId': connection.userId,
            'ParentId': ?parentId,
            'Recursive': 'true',
            'StartIndex': offset.toString(),
            'Limit': effectiveLimit,
            'EnableTotalRecordCount': 'true',
            'IncludeItemTypes': 'Movie,Series,Episode,Video,MusicVideo,Photo',
            'SortBy': 'DateCreated,SortName,ProductionYear',
            'SortOrder': 'Descending,Descending,Descending',
            'Fields': _hubRowFields,
            ..._excludeVirtualItemsQuery,
            ...jellyfinImageQueryParameters,
          },
          offset: offset,
          requestedSize: pageSize,
          abort: abort,
        );
      case 'latestalbums':
        if (offset > 0) return LibraryPage<MediaItem>(items: const [], totalCount: offset, offset: offset);
        return _safeFetchMediaPage(
          _latestItemsPath,
          _latestAlbumsQuery(limit: pageSize, parentId: parentId),
          offset: offset,
          requestedSize: pageSize,
          singlePage: true,
          abort: abort,
        );
      case 'continue':
        if (!dialect.resumeReturnsOnlyStartedItems) {
          final resume = _splitEmbyResumeRows(
            await _fetchItemsArray(paths.resumeItems, _embyResumeWindowQuery(parentId: parentId), abort: abort),
          ).resume;
          final window = resume.skip(offset).take(pageSize).toList(growable: false);
          return LibraryPage<MediaItem>(items: _mapItems(window), totalCount: resume.length, offset: offset);
        }
        return _safeFetchMediaPage(
          paths.resumeItems,
          _resumeItemsQuery(
            limit: pageSize,
            parentId: parentId,
            start: offset,
            totalCount: true,
            videoOnly: parentId == null,
          ),
          offset: offset,
          requestedSize: pageSize,
          abort: abort,
        );
      case 'nextup':
        if (dialect.supportsGlobalNextUp) {
          return _safeFetchMediaPage(
            '/Shows/NextUp',
            _nextUpQuery(limit: pageSize, parentId: parentId, start: offset, totalCount: true),
            offset: offset,
            requestedSize: pageSize,
            abort: abort,
          );
        }
        final split = _splitEmbyResumeRows(
          await _fetchItemsArray(paths.resumeItems, _embyResumeWindowQuery(parentId: parentId), abort: abort),
        );
        final rows = await _stampEmbyNextUpRows(split.nextUp, parentId: parentId, abort: abort);
        final window = rows.skip(offset).take(pageSize).toList(growable: false);
        return LibraryPage<MediaItem>(items: _mapItems(window), totalCount: rows.length, offset: offset);
      case 'recentlyplayed':
      case 'mostplayed':
        return _safeFetchMediaPage(
          '/Items',
          _playedTracksQuery(
            sortBy: tail == 'mostplayed' ? 'PlayCount' : 'DatePlayed',
            limit: pageSize,
            parentId: parentId,
            start: offset,
            totalCount: true,
          ),
          offset: offset,
          requestedSize: pageSize,
          abort: abort,
        );
      default:
        return LibraryPage<MediaItem>(items: const [], totalCount: 0, offset: offset);
    }
  }

  Future<LibraryPage<MediaItem>> _safeFetchMediaPage(
    String path,
    Map<String, dynamic> queryParameters, {
    required int offset,
    required int requestedSize,
    bool singlePage = false,
    AbortController? abort,
  }) async {
    try {
      final response = await _http.get(path, queryParameters: queryParameters, abort: abort);
      throwIfHttpError(response);
      return _pagedItems(
        response.data,
        offset: offset,
        requestedSize: requestedSize,
        singlePage: singlePage,
        map: _mapItems,
      );
    } catch (e, st) {
      appLogger.w('JellyfinClient: $path failed', error: e, stackTrace: st);
      rethrow;
    }
  }

  @override
  Future<List<MediaHub>> fetchRelatedHubs(String id, {int count = 10}) async {
    final response = await _http.get(
      '/Items/${_segment(id)}/Similar',
      queryParameters: {
        'userId': connection.userId,
        'Limit': count.toString(),
        'Fields': _browseFields,
        ...jellyfinImageQueryParameters,
      },
    );
    throwIfHttpError(response);
    return [
      JellyfinMappers.syntheticHub(
        mapItem: _mapItem,
        identifier: 'item.$id.similar',
        title: t.discover.moreLikeThis,
        type: 'mixed',
        items: _itemsArray(response.data),
        serverId: serverId,
        serverName: serverName,
      ),
    ].where((h) => h.items.isNotEmpty).toList();
  }

  @override
  Future<List<MediaItem>> fetchExtras(String id) async {
    if (isOfflineMode) return const [];

    final results = await Future.wait([
      _safeFetchItemsArray(paths.localTrailers(id), {'userId': connection.userId, ...jellyfinImageQueryParameters}),
      _safeFetchItemsArray(paths.specialFeatures(id), {'userId': connection.userId, ...jellyfinImageQueryParameters}),
    ]);

    return _playableExtrasFromRaw(results.expand((items) => items));
  }

  List<MediaItem> _playableExtrasFromRaw(Iterable<Map<String, dynamic>> rawExtras) {
    final extras = <MediaItem>[];
    final seenIds = <String>{};

    for (final raw in rawExtras) {
      final item = _mapItem(raw);
      if (item == null || !item.kind.isVideo || !seenIds.add(item.id)) continue;
      extras.add(item);
    }

    return extras;
  }

  Future<List<MediaItem>> _attachSeriesLastPlayed(List<MediaItem> nextUp) async {
    final pendingSeriesIds = <String>{
      for (final item in nextUp)
        if (item.kind == MediaKind.episode && item.lastViewedAt == null && item.grandparentId != null)
          item.grandparentId!,
    };
    if (pendingSeriesIds.isEmpty) return nextUp;

    final seriesIds = pendingSeriesIds.take(_seriesLastPlayedLookupLimit).toList(growable: false);
    final lastPlayedBySeries = <String, int>{};
    final budgetAbort = AbortController();
    final deadline = Timer(_seriesLastPlayedBudget, budgetAbort.abort);
    try {
      for (var start = 0; start < seriesIds.length; start += _seriesLastPlayedConcurrency) {
        if (budgetAbort.isAborted) break;
        final batch = seriesIds.skip(start).take(_seriesLastPlayedConcurrency);
        final lookups = Future.wait(batch.map((id) => _fetchSeriesLastPlayed(id, budgetAbort)));
        final played = await Future.any([lookups, budgetAbort.trigger.then((_) => const <(String, int?)>[])]);
        lookups.ignore();
        for (final (seriesId, playedAt) in played) {
          if (playedAt != null) lastPlayedBySeries[seriesId] = playedAt;
        }
      }
    } finally {
      deadline.cancel();
      budgetAbort.abort();
    }
    if (lastPlayedBySeries.isEmpty) return nextUp;

    return [
      for (final item in nextUp)
        if (item.lastViewedAt == null && lastPlayedBySeries[item.grandparentId] != null)
          item.copyWith(lastViewedAt: lastPlayedBySeries[item.grandparentId])
        else
          item,
    ];
  }

  Map<String, String> _embyResumeWindowQuery({String? parentId}) =>
      _resumeItemsQuery(limit: _embyResumeWindowLimit, parentId: parentId);

  String get _latestItemsPath => '/Users/${_segment(connection.userId)}/Items/Latest';

  Map<String, String> _resumeItemsQuery({
    int? limit,
    String? parentId,
    int? start,
    bool totalCount = false,
    bool videoOnly = true,
  }) => {
    'userId': connection.userId,
    'ParentId': ?parentId,
    'StartIndex': ?start?.toString(),
    'Limit': ?limit?.toString(),
    'Fields': _hubRowFields,
    if (videoOnly) 'MediaTypes': 'Video',
    'Recursive': 'true',
    'EnableTotalRecordCount': totalCount ? 'true' : 'false',
    ...jellyfinImageQueryParameters,
  };

  Map<String, String> _nextUpQuery({int? limit, String? parentId, int? start, bool totalCount = false}) => {
    'userId': connection.userId,
    'ParentId': ?parentId,
    'StartIndex': ?start?.toString(),
    'Limit': ?limit?.toString(),
    'Fields': _hubRowFields,
    'EnableResumable': 'false',
    'NextUpDateCutoff': _nextUpDateCutoff(),
    if (sendNextUpRewatching) 'EnableRewatching': 'true',
    'EnableTotalRecordCount': totalCount ? 'true' : 'false',
    ...jellyfinImageQueryParameters,
  };

  Map<String, String> _latestAlbumsQuery({required int limit, String? parentId}) => {
    'Limit': limit.toString(),
    'ParentId': ?parentId,
    'Fields': _musicAlbumRowFields,
    'EnableUserData': 'false',
    ...jellyfinImageQueryParameters,
  };

  Map<String, String> _playedTracksQuery({
    required String sortBy,
    required int limit,
    String? parentId,
    int? start,
    bool totalCount = false,
  }) => {
    'userId': connection.userId,
    'ParentId': ?parentId,
    'IncludeItemTypes': 'Audio',
    'Recursive': 'true',
    'Filters': 'IsPlayed',
    'SortBy': sortBy,
    'SortOrder': 'Descending',
    'StartIndex': ?start?.toString(),
    'Limit': limit.toString(),
    'Fields': _musicTrackRowFields,
    'EnableTotalRecordCount': totalCount ? 'true' : 'false',
    ...jellyfinImageQueryParameters,
  };

  ({List<Map<String, dynamic>> resume, List<Map<String, dynamic>> nextUp}) _splitEmbyResumeRows(
    List<Map<String, dynamic>> rows,
  ) {
    final resume = <Map<String, dynamic>>[];
    final nextUp = <Map<String, dynamic>>[];
    for (final row in rows) {
      final userData = row['UserData'];
      final positionMs = jellyfinTicksToMs(userData is Map<String, dynamic> ? userData['PlaybackPositionTicks'] : null);
      if (positionMs != null && positionMs > 0) {
        resume.add(row);
      } else if (row['Type'] == 'Episode') {
        nextUp.add(row);
      }
    }
    return (resume: resume, nextUp: nextUp);
  }

  Future<List<Map<String, dynamic>>> _stampEmbyNextUpRows(
    List<Map<String, dynamic>> rows, {
    String? parentId,
    AbortController? abort,
  }) async {
    if (rows.isEmpty) return rows;
    final recentSeries = _withinNextUpCutoff(
      await _fetchRecentlyPlayedSeriesIds(parentId: parentId, abort: abort),
      _nextUpDateCutoff(),
    );
    final lastPlayedBySeries = {for (final (seriesId, lastPlayed) in recentSeries) seriesId: lastPlayed};
    return [
      for (final row in rows)
        if (lastPlayedBySeries.containsKey(row['SeriesId']))
          if (lastPlayedBySeries[row['SeriesId']] case final lastPlayed?)
            {
              ...row,
              'UserData': {
                ...?(row['UserData'] is Map<String, dynamic> ? row['UserData'] as Map<String, dynamic> : null),
                'LastPlayedDate': lastPlayed,
              },
            }
          else
            row,
    ];
  }

  List<(String, String?)> _withinNextUpCutoff(List<(String, String?)> series, String? cutoff) {
    final threshold = cutoff == null ? null : DateTime.tryParse(cutoff);
    if (threshold == null) return series;
    return [
      for (final entry in series)
        if (entry.$2 == null || !(DateTime.tryParse(entry.$2!)?.isBefore(threshold) ?? false)) entry,
    ];
  }

  Future<List<(String, String?)>> _fetchRecentlyPlayedSeriesIds({String? parentId, AbortController? abort}) async {
    final rows = await _safeFetchItemsArray(
      '/Items',
      {
        'userId': connection.userId,
        'ParentId': ?parentId,
        'Recursive': 'true',
        'IncludeItemTypes': 'Episode',
        'Filters': 'IsPlayed',
        'SortBy': 'DatePlayed',
        'SortOrder': 'Descending',
        'Limit': (_seriesLastPlayedLookupLimit * 8).toString(),
        'Fields': _withDialectRowFields('SeriesId'),
        'EnableImages': 'false',
        'EnableTotalRecordCount': 'false',
      },
      timeout: _seriesLastPlayedRequestTimeout,
      abort: abort,
      allowEndpointFailover: false,
    );

    final lastPlayedBySeries = <String, String?>{};
    for (final row in rows) {
      final seriesId = row['SeriesId'];
      if (seriesId is! String || seriesId.isEmpty || lastPlayedBySeries.containsKey(seriesId)) continue;
      final userData = row['UserData'];
      lastPlayedBySeries[seriesId] = userData is Map ? userData['LastPlayedDate'] as String? : null;
      if (lastPlayedBySeries.length >= _seriesLastPlayedLookupLimit) break;
    }
    return [for (final entry in lastPlayedBySeries.entries) (entry.key, entry.value)];
  }

  Future<(String, int?)> _fetchSeriesLastPlayed(String seriesId, AbortController budgetAbort) async {
    try {
      final raw = await _safeFetchItemsArray(
        '/Items',
        {
          'userId': connection.userId,
          'ParentId': seriesId,
          'IncludeItemTypes': 'Episode',
          'Recursive': 'true',
          'SortBy': 'DatePlayed',
          'SortOrder': 'Descending',
          'Fields': 'UserData',
          'Limit': '1',
          'EnableImages': 'false',
          'EnableTotalRecordCount': 'false',
        },
        abort: budgetAbort,
        timeout: _seriesLastPlayedRequestTimeout,
        allowEndpointFailover: false,
      );
      return (seriesId, _mapItems(raw).firstOrNull?.lastViewedAt);
    } on MediaServerHttpException {
      return (seriesId, null);
    }
  }

  List<MediaItem> _mergeContinueWatchingAndNextUp({
    required List<MediaItem> resume,
    required List<MediaItem> nextUp,
    required int? limit,
  }) {
    if (limit != null && limit <= 0) return const [];

    final merged = <MediaItem>[];
    final seenIds = <String>{};
    final seenSeriesIds = <String>{};

    for (final item in [...resume, ...nextUp]) {
      if (!seenIds.add(item.id)) continue;
      final seriesId = item.kind == MediaKind.episode ? item.grandparentId : null;
      if (seriesId != null && !seenSeriesIds.add(seriesId)) continue;
      merged.add(item);
    }

    final ordered = [for (var i = 0; i < merged.length; i++) (item: merged[i], index: i)];
    ordered.sort((a, b) {
      final byRecency = b.item.recencySortKey.compareTo(a.item.recencySortKey);
      return byRecency != 0 ? byRecency : a.index.compareTo(b.index);
    });
    final result = [for (final entry in ordered) entry.item];

    if (limit != null && result.length > limit) return result.sublist(0, limit);
    return result;
  }

  Future<MediaServerResponse> _getItemsResponse(
    String path,
    Map<String, dynamic> queryParameters,
    _HubRetryPolicy? retry, {
    AbortController? abort,
    Duration? timeout,
    bool allowEndpointFailover = true,
  }) {
    if (retry == null) {
      return _http.get(
        path,
        queryParameters: queryParameters,
        abort: abort,
        timeout: timeout,
        allowEndpointFailover: allowEndpointFailover,
      );
    }
    abort?.throwIfAborted();
    return retryTransientMediaServerCall(
      operation: retry.operation,
      deadline: retry.deadline,
      call: (timeout, attemptAbort) => _http.get(
        path,
        queryParameters: queryParameters,
        timeout: timeout,
        abort: attemptAbort,
        allowEndpointFailover: false,
      ),
    );
  }

  Future<List<Map<String, dynamic>>> _fetchItemsArray(
    String path,
    Map<String, dynamic> queryParameters, {
    _HubRetryPolicy? retry,
    AbortController? abort,
  }) async {
    final response = await _getItemsResponse(path, queryParameters, retry, abort: abort);
    abort?.throwIfAborted();
    throwIfHttpError(response);
    return _itemsArray(response.data);
  }

  @override
  Future<List<Map<String, dynamic>>> _safeFetchItemsArray(
    String path,
    Map<String, dynamic> queryParameters, {
    _HubRetryPolicy? retry,
    AbortController? abort,
    HubFetchDiagnostics? diagnostics,
    Duration? timeout,
    bool allowEndpointFailover = true,
  }) async {
    try {
      final response = await _getItemsResponse(
        path,
        queryParameters,
        retry,
        abort: abort,
        timeout: timeout,
        allowEndpointFailover: allowEndpointFailover,
      );
      abort?.throwIfAborted();
      throwIfHttpError(response);
      final data = response.data;
      if (data is List) {
        return data.whereType<Map<String, dynamic>>().toList();
      }
      return _itemsArray(data);
    } catch (e, st) {
      if (e is MediaServerHttpException && e.isCancellation) rethrow;
      diagnostics?.recordFailure(e);
      appLogger.w('JellyfinClient: $path failed (treating as empty)', error: e, stackTrace: st);
      return const [];
    }
  }
}
