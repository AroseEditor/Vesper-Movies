import '../app_settings.dart';
import 'tmdb.dart';

enum UnreleasedMode {
  browse('Hidden while browsing', "Not on Home, Discover or catalog rows. Search still finds them, and Coming soon lists them"),

  everywhere('Hidden everywhere', 'Not on Home, Discover, catalog rows or in Search. Coming soon still lists them'),

  show('Shown', 'Every title shows wherever it comes up, out or not');

  const UnreleasedMode(this.label, this.blurb);
  final String label;
  final String blurb;
}

abstract final class Unreleased {
  static UnreleasedMode get mode =>
      UnreleasedMode.values.firstWhere((m) => m.name == AppSettings.unreleased.value, orElse: () => UnreleasedMode.browse);

  static bool notOut(Media m, {DateTime? now}) {
    final date = m.date.trim();
    if (date.isEmpty) return !m.anime && !m.isAddon;
    final t = now ?? DateTime.now();
    if (date.length < 10) {
      final year = int.tryParse(date.length >= 4 ? date.substring(0, 4) : date);
      return year != null && year > t.year;
    }
    final today = '${t.year.toString().padLeft(4, '0')}-${_two(t.month)}-${_two(t.day)}';
    return date.substring(0, 10).compareTo(today) > 0;
  }

  static List<Media> browsing(List<Media> l, {UnreleasedMode? mode, DateTime? now}) =>
      (mode ?? Unreleased.mode) == UnreleasedMode.show ? l : [for (final m in l) if (!notOut(m, now: now)) m];

  static List<Media> searching(List<Media> l, {UnreleasedMode? mode, DateTime? now}) =>
      (mode ?? Unreleased.mode) == UnreleasedMode.everywhere ? [for (final m in l) if (!notOut(m, now: now)) m] : l;
}

String _two(int n) => n.toString().padLeft(2, '0');
