import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/sources/regions.dart';

void main() {
  test('languages as sources write them, as tags', () {
    expect(regionOf('Hindi'), 'IN');
    expect(regionOf('Hindi Dubbed'), 'IN');
    expect(regionOf('Tamil'), 'IN');
    expect(regionOf('Malayalam'), 'IN');
    expect(regionOf('Malay'), 'MY');
    expect(regionOf('Arabic'), 'AR');
    expect(regionOf('Latino'), 'MX');
    expect(regionOf('Castellano'), 'ES');
    expect(regionOf('ko'), 'KR');
    expect(regionOf('cn'), 'CN');
    expect(regionOf('English sub'), isNull);
    expect(regionOf('Original'), isNull);
  });

  test("a source's tags: what its links say, the title's own language for the rest", () {
    expect(regionsOf([null, 'Hindi', 'English sub', null], original: 'en'), ['US', 'IN']);
    expect(regionsOf([null, null], original: 'ko'), ['KR']);
    expect(regionsOf(['Swahili'], original: 'en'), isEmpty);
    expect(regionsOf([null], original: null), isEmpty);
    expect(regionsLabel(['US', 'IN', 'FR', 'ES', 'DE'], most: 3), '[US] [IN] [FR] +2');
  });

  test('the same language, whatever way it is written; Hindi is not Tamil', () {
    expect(sameLanguage('Hindi Dubbed', 'Hindi'), isTrue);
    expect(sameLanguage('hi', 'Hindi'), isTrue);
    expect(sameLanguage('Tamil', 'Hindi'), isFalse);
    expect(sameLanguage(null, 'Hindi'), isFalse);
  });
}
