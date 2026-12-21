import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/subtitles/auto_sync.dart';
import 'package:vyse_tv/data/subtitles/word_sync.dart';

List<(double, double, String)> film(int seed) {
  final r = math.Random(seed);
  const vocab = [
    'the', 'we', 'you', 'they', 'it', 'is', 'was', 'have', 'go', 'come', 'back', 'home', 'ship', 'station', 'planet', 'water',
    'time', 'father', 'daughter', 'signal', 'gravity', 'engine', 'dust', 'corn', 'farm', 'launch', 'orbit', 'dock', 'black',
    'hole', 'data', 'message', 'years', 'hours', 'murph', 'cooper', 'brand', 'mann', 'tars', 'case', 'robot', 'mission',
    'plan', 'save', 'world', 'leave', 'stay', 'never', 'always', 'promise', 'listen', 'look', 'there', 'here', 'now', 'right',
  ];
  final out = <(double, double, String)>[];
  var t = 30.0;
  for (var i = 0; i < 400; i++) {
    final n = 3 + r.nextInt(7);
    final text = [for (var k = 0; k < n; k++) vocab[r.nextInt(vocab.length)]].join(' ');
    final length = .3 * n + r.nextDouble();
    out.add((t, t + length, text));
    t += length + 2 + r.nextDouble() * 20;
  }
  return out;
}

HeardWords hear(List<(double, double, String)> cues, double from, double to, double Function(double) filmAt, {int seed = 1, double missed = .2}) {
  final r = math.Random(seed);
  final words = <SpokenWord>[];
  for (final (s, e, text) in cues) {
    final w = text.split(' ');
    for (var k = 0; k < w.length; k++) {
      final at = filmAt(s + (e - s) * k / w.length) + (r.nextDouble() - .5) * .3;
      if (at < from || at > to) continue;
      if (r.nextDouble() < missed) continue;
      words.add(SpokenWord(at, at + .25, r.nextDouble() < .1 ? 'mumble' : w[k], .8));
    }
  }
  words.sort((a, b) => a.start.compareTo(b.start));
  return HeardWords(from, to, words, language: 'en');
}

double filmTime(SyncMap m, double c) {
  var at = c * m.parts.first.$2 + m.parts.first.$3;
  for (final (from, speed, shift) in m.parts) {
    if (c * speed + shift >= from) at = c * speed + shift;
  }
  return at;
}

void main() {
  final cues = film(7);
  final spots = [600.0, 1900.0, 3300.0, 4700.0];

  test('a shift is found to a tenth of a second', () {
    double truth(double c) => c + 6.4;
    final heard = [for (final (i, s) in spots.indexed) hear(cues, s, s + 45, truth, seed: i)];
    final v = fitToWords(heard, cues);
    expect(v.kind, AutoSyncKind.fits, reason: v.why);
    for (final (s, _, _) in cues.where((c) => c.$1 > 500 && c.$1 < 5000)) {
      expect(filmTime(v.map!, s), closeTo(truth(s), .15));
    }
  });

  test('another frame rate (25 against 23.976) is found', () {
    double truth(double c) => c * 25 / 23.976 - 2;
    final heard = [for (final (i, s) in spots.indexed) hear(cues, s, s + 45, truth, seed: i + 10)];
    final v = fitToWords(heard, cues);
    expect(v.kind, AutoSyncKind.fits, reason: v.why);
    expect(v.map!.parts.first.$2, closeTo(25 / 23.976, 1e-6));
    for (final (s, _, _) in cues.where((c) => c.$1 > 500 && c.$1 < 4500)) {
      expect(filmTime(v.map!, s), closeTo(truth(s), .2));
    }
  });

  test('a scene the file lacks splits the map in two', () {
    double truth(double c) => c < 2600 ? c + 1 : c + 4.5;
    final heard = [for (final (i, s) in spots.indexed) hear(cues, s, s + 45, truth, seed: i + 20)];
    final v = fitToWords(heard, cues);
    expect(v.kind, AutoSyncKind.fits, reason: v.why);
    expect(v.map!.parts, hasLength(2), reason: '${v.map}');
    expect(filmTime(v.map!, 700), closeTo(701, .2));
    expect(filmTime(v.map!, 4000), closeTo(4004.5, .2));
  });

  test("another film's words fit nothing", () {
    final other = film(99);
    final heard = [for (final (i, s) in spots.indexed) hear(other, s, s + 45, (c) => c, seed: i + 30)];
    final v = fitToWords(heard, cues);
    expect(v.kind, isNot(AutoSyncKind.fits), reason: '${v.map} ${v.why}');
  });

  test('a file in another language is timed through one in the film\'s language', () {
    final r = math.Random(5);
    final spanish = <(double, double, String)>[];
    for (final (s, e, _) in cues) {
      final j = (r.nextDouble() - .5) * .2;
      if (r.nextDouble() < .1 && e - s > 1.2) {
        final m = (s + e) / 2;
        spanish.add((s + 3 + j, m + 3, 'hola que tal'));
        spanish.add((m + 3.1, e + 3, 'muy bien gracias'));
      } else {
        spanish.add((s + 3 + j, e + 3 + j, 'hola que tal amigo'));
      }
    }
    final heard = [for (final (i, s) in spots.indexed) hear(cues, s, s + 45, (c) => c + 6.4, seed: i + 50)];
    expect(fitToWords(heard, spanish).kind, isNot(AutoSyncKind.fits), reason: 'its words are not the film\'s');
    final v = fitThroughBridge(heard, cues, spanish);
    expect(v.kind, AutoSyncKind.fits, reason: v.why);
    for (final (s, _, _) in spanish.where((c) => c.$1 > 100 && c.$1 < 5500)) {
      expect(v.map!.filmAt(s), closeTo(s + 3.4, .3));
    }
  });

  test('one stretch checked ahead finds a new shift near the old one, or says nothing', () {
    final map = const SyncMap([(-1e9, 1.0, 2.0)]);
    final moved = hear(cues, 3000, 3030, (c) => c + 5.0, seed: 41, missed: .1);
    expect(checkWords(moved, cues, map), closeTo(5.0, .15));
    final same = hear(cues, 3000, 3030, (c) => c + 2.0, seed: 42, missed: .1);
    expect(checkWords(same, cues, map), closeTo(2.0, .15));
    final other = hear(film(99), 3000, 3030, (c) => c, seed: 43);
    expect(checkWords(other, cues, map), isNull);
  });
}
