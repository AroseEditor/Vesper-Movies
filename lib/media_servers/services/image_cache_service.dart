
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../../core/platform/apple_tv.dart';

class PlexImageCacheManager extends CacheManager with ImageCacheManager {
  PlexImageCacheManager._() : super(AppleTv.cacheConfig('vyseMediaServerArtwork', stalePeriod: const Duration(days: 14), maxNrOfCacheObjects: 3000));

  static final PlexImageCacheManager instance = PlexImageCacheManager._();
}

String redactArtworkUrl(String url) =>
    url.replaceAllMapped(RegExp(r'([?&](?:X-Plex-Token|api_key|ApiKey|X-Emby-Token)=)[^&]+', caseSensitive: false), (m) => '${m[1]}REDACTED');
