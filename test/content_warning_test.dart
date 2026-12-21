import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/catalog/content_warning.dart';

Map<String, dynamic> _film(String us, Map<String, List<String>> descriptors, {List<String> genres = const []}) => {
  'genres': [for (final g in genres) {'name': g}],
  'release_dates': {
    'results': [
      {'iso_3166_1': 'US', 'release_dates': [{'certification': us, 'descriptors': <String>[]}]},
      for (final e in descriptors.entries) {'iso_3166_1': e.key, 'release_dates': [{'certification': 'x', 'descriptors': e.value}]},
    ],
  },
};

String _say(ContentWarning w) => [w.rating, for (final (k, l) in w.items) '${k.label} ${l.label}'].join(', ');

void main() {
  test('Insidious: Out of the Further (PG-13, "strong violent content, bloody images, terror and some strong language")', () {
    final w = ContentWarning.fromTmdb(_film('PG-13', {
      'DE': ['Threat', 'Violence'],
      'NL': ['Fear', 'Violence'],
      'TR': ['Violence / Horror'],
      'ZA': ['H', 'L', 'V'],
    }, genres: ['Horror', 'Thriller']), tv: false);
    expect(_say(w), 'PG-13, VIOLENCE moderate, PROFANITY moderate, FRIGHTENING moderate');
  });

  test('a board that says "Extreme" makes it severe; "Negative examples" says nothing', () {
    final w = ContentWarning.fromTmdb(_film('R', {
      'BR': ['Drugs', 'Extreme Violence', 'Inappropriate Language'],
      'TR': ['Negative examples', 'Violence / Horror'],
    }), tv: false);
    expect(w.items.first, (WarningKind.violence, WarningLevel.severe));
    expect(_say(w), 'R, VIOLENCE severe, PROFANITY moderate, ALCOHOL/DRUGS moderate, FRIGHTENING moderate');
  });

  test('nothing a board said: the rating alone, no guesses', () {
    final w = ContentWarning.fromTmdb(_film('PG-13', {}), tv: false);
    expect(_say(w), 'PG-13');
    expect(ContentWarning.fromTmdb(_film('', {}), tv: false).isEmpty, isTrue);
  });

  test('a show: its US TV rating and the descriptors boards gave it', () {
    final w = ContentWarning.fromTmdb({
      'content_ratings': {
        'results': [
          {'iso_3166_1': 'US', 'rating': 'TV-MA', 'descriptors': <String>[]},
          {'iso_3166_1': 'DE', 'rating': '16', 'descriptors': ['Language', 'Sexuality', 'Drugs']},
        ],
      },
    }, tv: true);
    expect(_say(w), 'TV-MA, PROFANITY moderate, NUDITY moderate, ALCOHOL/DRUGS moderate');
  });
}
