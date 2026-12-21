
import 'title_facts.dart';
import 'tmdb.dart';

enum WarningLevel {
  mild,
  moderate,
  severe;

  String get label => name;
}

enum WarningKind {
  violence('VIOLENCE'),
  profanity('PROFANITY'),
  nudity('NUDITY'),
  drugs('ALCOHOL/DRUGS'),
  fear('FRIGHTENING');

  const WarningKind(this.label);
  final String label;
}

class ContentWarning {
  const ContentWarning({this.rating, this.items = const []});
  final String? rating;
  final List<(WarningKind, WarningLevel)> items;

  bool get isEmpty => (rating == null || rating!.isEmpty) && items.isEmpty;

  static final _cache = <String, Future<ContentWarning?>>{};

  static Future<ContentWarning?> of(Media m) {
    if (m.anime || m.isAddon || m.id <= 0) return Future.value();
    final key = '${m.isTv ? 'tv' : 'movie'}/${m.id}';
    return _cache.putIfAbsent(key, () async {
      try {
        final j = await TitleFacts.of(m);
        final w = fromTmdb(j, tv: m.isTv);
        return w.isEmpty ? null : w;
      } catch (_) {
        _cache.remove(key);
        return null;
      }
    });
  }

  static ContentWarning fromTmdb(Map<String, dynamic> j, {required bool tv}) {
    String? rating;
    final descriptors = <String>[];
    if (tv) {
      final all = ((j['content_ratings'] as Map?)?['results'] as List? ?? const []).cast<Map>();
      final us = all.where((r) => r['iso_3166_1'] == 'US').firstOrNull;
      rating = (us?['rating'] as String?)?.trim();
      for (final r in all) {
        descriptors.addAll(((r['descriptors'] as List?) ?? const []).whereType<String>());
      }
    } else {
      final all = ((j['release_dates'] as Map?)?['results'] as List? ?? const []).cast<Map>();
      final us = all.where((r) => r['iso_3166_1'] == 'US').firstOrNull;
      rating = ((us?['release_dates'] as List?) ?? const [])
          .cast<Map>()
          .map((d) => ((d['certification'] as String?) ?? '').trim())
          .where((c) => c.isNotEmpty)
          .firstOrNull;
      for (final r in all) {
        for (final d in ((r['release_dates'] as List?) ?? const []).cast<Map>()) {
          descriptors.addAll(((d['descriptors'] as List?) ?? const []).whereType<String>());
        }
      }
    }
    if (rating != null && (rating.isEmpty || rating == 'NR')) rating = null;
    final horror = ((j['genres'] as List?) ?? const []).cast<Map>().any((g) => '${g['name']}'.toLowerCase() == 'horror' || g['id'] == 27);
    return ContentWarning(rating: rating, items: judge(descriptors, rating, horror: horror));
  }

  static List<(WarningKind, WarningLevel)> judge(List<String> descriptors, String? rating, {bool horror = false}) {
    final tier = ratingTier(rating);
    final strongest = <WarningKind, bool>{};
    void said(WarningKind k, bool strong) => strongest[k] = (strongest[k] ?? false) || strong;
    for (final raw in descriptors) {
      final d = raw.trim().toLowerCase();
      if (d.isEmpty) continue;
      if (d.length == 1) {
        switch (d) {
          case 'v':
            said(WarningKind.violence, false);
          case 'l':
            said(WarningKind.profanity, false);
          case 'n' || 's':
            said(WarningKind.nudity, false);
          case 'd':
            said(WarningKind.drugs, false);
          case 'h':
            said(WarningKind.fear, false);
        }
        continue;
      }
      final strong = RegExp(r'extreme|strong|graphic|explicit|intense|brutal|pervasive|severe').hasMatch(d);
      if (RegExp(r'violen|injur|gore|blood|gewalt|geweld|şiddet').hasMatch(d)) said(WarningKind.violence, strong);
      if (RegExp(r'horror|fear|threat|terror|frighten|scar|angst|medo|korku|disturbing').hasMatch(d)) said(WarningKind.fear, strong);
      if (RegExp(r'language|profan|swear|coarse|obscen|linguagem|taal|sprache|küfür').hasMatch(d)) said(WarningKind.profanity, strong);
      if (RegExp(r'sex|nud|naakt|erotic|cinsel').hasMatch(d)) said(WarningKind.nudity, strong);
      if (RegExp(r'drug|alcohol|drog|smok|substance|uyuşturucu|alkol').hasMatch(d)) said(WarningKind.drugs, strong);
    }
    if (horror) said(WarningKind.fear, false);
    final out = <(WarningKind, WarningLevel)>[
      for (final e in strongest.entries) (e.key, _level(tier, e.value)),
    ];
    out.sort((a, b) => b.$2.index != a.$2.index ? b.$2.index.compareTo(a.$2.index) : a.$1.index.compareTo(b.$1.index));
    return out;
  }

  static WarningLevel _level(int? tier, bool strong) => switch (tier) {
    0 || 1 => WarningLevel.mild,
    2 || 3 => strong ? WarningLevel.severe : WarningLevel.moderate,
    4 => WarningLevel.severe,
    _ => strong ? WarningLevel.moderate : WarningLevel.mild,
  };

  static int? ratingTier(String? rating) {
    final c = (rating ?? '').trim().toUpperCase().replaceAll(' ', '');
    if (c.isEmpty || c == 'NR' || c == 'UNRATED') return null;
    const tiers = {
      'G': 0, 'TV-Y': 0, 'TV-G': 0, 'U': 0, '0': 0, 'AL': 0,
      'PG': 1, 'TV-Y7': 1, 'TV-Y7-FV': 1, 'TV-PG': 1, '6': 1, '7': 1,
      'PG-13': 2, 'TV-14': 2, '12': 2, '12A': 2, '13': 2, '14': 2, '13+': 2, '14+': 2,
      'R': 3, 'TV-MA': 3, '15': 3, '16': 3, '16+': 3, '18': 3, '18+': 3, 'MA15+': 3, 'M18': 3,
      'NC-17': 4, 'X': 4, 'R18+': 4,
    };
    return tiers[c];
  }
}
