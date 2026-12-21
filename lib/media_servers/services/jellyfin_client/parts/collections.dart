part of '../../jellyfin_client.dart';

mixin _JellyfinCollectionMethods on _JellyfinClientInternals {
  static const int _collectionsPageSize = 36;
  static const int _membershipBoxSetPageSize = 200;

  @override
  Future<LibraryPage<MediaItem>> fetchCollectionsPage(
    String libraryId, {
    int? start,
    int? size,
    AbortController? abort,
  }) async {
    final s = start ?? 0;
    final pageSize = size ?? _collectionsPageSize;
    final response = await _http.get(
      '/Items',
      queryParameters: {
        'userId': connection.userId,
        'IncludeItemTypes': 'BoxSet',
        'Recursive': 'true',
        'StartIndex': s.toString(),
        'Limit': pageSize.toString(),
        'SortBy': 'SortName',
        'SortOrder': 'Ascending',
        'Fields': _browseFields,
        ...jellyfinImageQueryParameters,
      },
      abort: abort,
    );
    throwIfHttpError(response);
    return _pagedItems(response.data, offset: s, requestedSize: pageSize, map: _mapItems);
  }

  @override
  Future<LibraryPage<MediaItem>> fetchCollectionPage(
    String collectionId, {
    int? start,
    int? size,
    AbortController? abort,
    String? libraryId,
    String? libraryTitle,
  }) async {
    final s = start ?? 0;
    final response = await _http.get(
      '/Items',
      queryParameters: {
        'userId': connection.userId,
        'ParentId': collectionId,
        'StartIndex': s.toString(),
        if (size != null) 'Limit': size.toString(),
        'Fields': _browseFields,
        ...jellyfinImageQueryParameters,
      },
      abort: abort,
    );
    throwIfHttpError(response);
    return _pagedItems(response.data, offset: s, requestedSize: size, map: _mapItems);
  }

  @override
  Future<List<CollectionMembership>> fetchCollectionMemberships(Set<String> itemIds, {AbortController? abort}) async {
    if (itemIds.isEmpty) return const [];
    final boxSets = await drainPages(
      (start, size) => fetchCollectionsPage('', start: start, size: size, abort: abort),
      pageSize: _membershipBoxSetPageSize,
      abort: abort,
    );
    final memberships = <CollectionMembership>[];
    for (final boxSet in boxSets) {
      final response = await _http.get(
        '/Items',
        queryParameters: {
          'userId': connection.userId,
          'ParentId': boxSet.id,
          'EnableImages': 'false',
          'EnableUserData': 'false',
          'EnableTotalRecordCount': 'false',
        },
        abort: abort,
      );
      throwIfHttpError(response);
      final memberIds = [
        for (final child in _itemsArray(response.data))
          if (child['Id'] case final String id when itemIds.contains(id)) id,
      ];
      if (memberIds.isNotEmpty) memberships.add((collection: boxSet, memberIds: memberIds));
    }
    return memberships;
  }

  @override
  Future<String?> createCollection({
    required String libraryId,
    required String title,
    required List<MediaItem> items,
    MediaKind? itemKind,
  }) async {
    final response = await _http.post(
      '/Collections',
      queryParameters: {
        'Name': title,
        if (items.isNotEmpty) 'Ids': items.map((i) => i.id).join(','),
        if (libraryId.isNotEmpty) 'ParentId': libraryId,
      },
    );
    throwIfHttpError(response);
    final data = response.data;
    return data is Map<String, dynamic> ? data['Id'] as String? : null;
  }

  @override
  Future<bool> addToCollection({required String collectionId, required List<MediaItem> items}) async {
    if (items.isEmpty) return true;
    final response = await _http.post(
      '/Collections/${_segment(collectionId)}/Items',
      queryParameters: {'Ids': items.map((i) => i.id).join(',')},
    );
    throwIfHttpError(response);
    return true;
  }

  @override
  Future<bool> removeFromCollection({required String collectionId, required MediaItem item}) async {
    final response = await _http.delete(
      '/Collections/${_segment(collectionId)}/Items',
      queryParameters: {'Ids': item.id},
    );
    throwIfHttpError(response);
    return true;
  }

  @override
  Future<bool> deleteCollection(MediaItem collection) async {
    final response = await _http.delete('/Items/${_segment(collection.id)}');
    throwIfHttpError(response);
    return true;
  }

  @override
  Future<bool> deleteMediaItem(MediaItem item) async {
    final response = await _http.delete('/Items/${_segment(item.id)}');
    throwIfHttpError(response);
    return true;
  }

  Future<bool?> fetchDeletePermission(MediaItem item) async {
    final abort = AbortController();
    try {
      final response = await _http
          .get(
            '/Items',
            queryParameters: {
              'ids': item.id,
              'userId': connection.userId,
              'Fields': 'CanDelete',
              'EnableImages': 'false',
              'EnableUserData': 'false',
              'EnableTotalRecordCount': 'false',
            },
            timeout: MediaServerTimeouts.jellyfinDeletePermission,
            abort: abort,
            allowEndpointFailover: false,
          )
          .namedTimeout(MediaServerTimeouts.jellyfinDeletePermission, operation: 'jellyfin delete permission');
      throwIfHttpError(response);
      final items = _itemsArray(response.data);
      if (items.isEmpty) return false;
      return items.first['CanDelete'] as bool?;
    } on TimeoutException catch (e) {
      abort.abort();
      throw MediaServerHttpException.from(e);
    }
  }
}
