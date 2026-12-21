part of '../../jellyfin_client.dart';

mixin _JellyfinWatchStateMethods on _JellyfinClientInternals {
  @override
  Future<void> markWatched(MediaItem item) async {
    final response = await _http.post(paths.playedItem(item.id), queryParameters: {'userId': connection.userId});
    throwIfHttpError(response);

    final data = response.data;
    final positionMs = data is Map<String, dynamic> ? jellyfinTicksToMs(data['PlaybackPositionTicks']) : null;
    if (positionMs == null || positionMs <= 0) return;

    appLogger.d('JellyfinClient: ${item.id} stayed resumable after mark-played; clearing its resume position');
    await _clearResumePosition(item.id);
  }

  Future<void> _clearResumePosition(String itemId) async {
    final response = await _http.post(
      paths.userItemData(itemId),
      queryParameters: {'userId': connection.userId},
      body: {'PlaybackPositionTicks': 0},
    );
    throwIfHttpError(response);
  }

  @override
  Future<void> markUnwatched(MediaItem item) async {
    final response = await _http.delete(paths.playedItem(item.id), queryParameters: {'userId': connection.userId});
    throwIfHttpError(response);
  }

  @override
  Future<void> removeFromContinueWatching(MediaItem item) async {
    if (!dialect.supportsContinueWatchingRemoval) {
      throw UnsupportedError('${dialect.productName} does not support removing items from Continue Watching.');
    }
    final response = await _http.post(paths.hideFromResume(item.id), queryParameters: {'Hide': 'true'});
    throwIfHttpError(response);
  }

  @override
  Future<void> rate(MediaItem item, double rating) async {
    final response = rating < 0
        ? await _http.delete(paths.itemRating(item.id), queryParameters: {'userId': connection.userId})
        : await _http.post(
            paths.itemRating(item.id),
            queryParameters: {'userId': connection.userId, 'Likes': (rating >= 6.0).toString()},
          );
    throwIfHttpError(response);
  }

  @override
  Future<void> setFavorite(MediaItem item, bool isFavorite) => _setItemFavorite(item.id, isFavorite);

  Future<void> _setItemFavorite(String itemId, bool isFavorite) async {
    final path = paths.favoriteItem(itemId);
    final response = isFavorite
        ? await _http.post(path, queryParameters: {'userId': connection.userId})
        : await _http.delete(path, queryParameters: {'userId': connection.userId});
    throwIfHttpError(response);
  }
}
