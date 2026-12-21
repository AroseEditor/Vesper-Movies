import '../media/media_browser_dialect.dart';

class MediaBrowserPaths {
  const MediaBrowserPaths({required this.dialect, required this.userId});

  final MediaBrowserDialect dialect;
  final String userId;

  String get _user => '/Users/${Uri.encodeComponent(userId)}';

  static String _id(String itemId) => Uri.encodeComponent(itemId);

  String get currentUser => dialect.requiresUserScopedItemRoutes ? _user : '/Users/Me';

  String get userConfiguration => '$_user/Configuration';

  static String displayPreferences(String displayPreferencesId) => '/DisplayPreferences/${_id(displayPreferencesId)}';

  String get resumeItems => dialect.requiresUserScopedItemRoutes ? '$_user/Items/Resume' : '/UserItems/Resume';

  String playedItem(String itemId) =>
      dialect.requiresUserScopedItemRoutes ? '$_user/PlayedItems/${_id(itemId)}' : '/UserPlayedItems/${_id(itemId)}';

  String userItemData(String itemId) => dialect.requiresUserScopedItemRoutes
      ? '$_user/Items/${_id(itemId)}/UserData'
      : '/UserItems/${_id(itemId)}/UserData';

  String favoriteItem(String itemId) => dialect.requiresUserScopedItemRoutes
      ? '$_user/FavoriteItems/${_id(itemId)}'
      : '/UserFavoriteItems/${_id(itemId)}';

  String itemRating(String itemId) =>
      dialect.requiresUserScopedItemRoutes ? '$_user/Items/${_id(itemId)}/Rating' : '/UserItems/${_id(itemId)}/Rating';

  String localTrailers(String itemId) => dialect.requiresUserScopedItemRoutes
      ? '$_user/Items/${_id(itemId)}/LocalTrailers'
      : '/Items/${_id(itemId)}/LocalTrailers';

  String specialFeatures(String itemId) => dialect.requiresUserScopedItemRoutes
      ? '$_user/Items/${_id(itemId)}/SpecialFeatures'
      : '/Items/${_id(itemId)}/SpecialFeatures';

  String hideFromResume(String itemId) => '$_user/Items/${_id(itemId)}/HideFromResume';
}
