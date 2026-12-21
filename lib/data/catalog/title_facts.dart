
import 'tmdb.dart';

class TitleFacts {
  TitleFacts._();

  static final _cache = <String, Future<Map<String, dynamic>>>{};

  static Future<Map<String, dynamic>> of(Media m) {
    final key = '${m.isTv ? 'tv' : 'movie'}/${m.id}';
    return _cache.putIfAbsent(key, () {
      final f = Tmdb.get('/$key', {'append_to_response': m.isTv ? 'content_ratings' : 'release_dates'});
      f.catchError((Object _) {
        _cache.remove(key);
        return const <String, dynamic>{};
      });
      return f;
    });
  }

  static bool asks(Media m) => !m.anime && !m.isAddon && m.id > 0;

  static Future<String?> language(Media m) async {
    if (!asks(m)) return null;
    try {
      final l = (await of(m))['original_language'];
      return l is String && l.isNotEmpty ? l : null;
    } catch (_) {
      return null;
    }
  }
}
