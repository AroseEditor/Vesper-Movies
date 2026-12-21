import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/screens/player/seek_burst.dart';

void main() {
  const step = Duration(seconds: 10);
  const from = Duration(seconds: 100);

  group('SeekBurst', () {
    testWidgets('a burst of 10 skips: the first at once, then one seek to the summed target', (t) async {
      final sent = <Duration>[];
      final burst = SeekBurst(sent.add);
      var bar = from;
      for (var i = 0; i < 10; i++) {
        bar += step;
        burst.request(bar);
        await t.pump(const Duration(milliseconds: 120));
      }
      expect(bar, const Duration(seconds: 200), reason: 'the bar is on the summed target at once');
      expect(sent, [const Duration(seconds: 110)], reason: 'the nine presses after the first only move the target');
      expect(burst.pending, const Duration(seconds: 200));
      burst.landed();
      await t.pump(const Duration(milliseconds: 600));
      expect(sent, [const Duration(seconds: 110), const Duration(seconds: 200)]);
      expect(sent.where((s) => s == const Duration(seconds: 200)), hasLength(1), reason: 'one seek with the summed target');
      burst.landed();
      await t.pump(const Duration(seconds: 5));
      expect(sent, hasLength(2), reason: 'nothing after it');
      burst.cancel();
    });

    testWidgets("a TV remote's Right held for 3 s (a key repeat every 50 ms): two seeks, not sixty", (t) async {
      final sent = <Duration>[];
      final burst = SeekBurst(sent.add);
      var bar = from;
      for (var i = 0; i < 60; i++) {
        bar += step;
        burst.request(bar);
        await t.pump(const Duration(milliseconds: 50));
      }
      expect(sent, [const Duration(seconds: 110)]);
      await t.pump(const Duration(seconds: 3));
      expect(sent, [const Duration(seconds: 110), bar]);
      burst.cancel();
    });

    testWidgets('a single skip goes at once; one a second after a landed one goes at once too', (t) async {
      final sent = <Duration>[];
      final burst = SeekBurst(sent.add);
      burst.request(const Duration(seconds: 110));
      expect(sent, [const Duration(seconds: 110)], reason: 'no waiting for a skip on its own');
      await t.pump(const Duration(milliseconds: 300));
      burst.landed();
      await t.pump(const Duration(milliseconds: 700));
      burst.request(const Duration(seconds: 120));
      expect(sent, [const Duration(seconds: 110), const Duration(seconds: 120)]);
      burst.cancel();
    });

    testWidgets('never two in flight: the next waits for the first frame of the one before (or 3 s)', (t) async {
      final sent = <Duration>[];
      final burst = SeekBurst(sent.add);
      burst.request(const Duration(seconds: 110));
      await t.pump(const Duration(seconds: 1));
      burst.request(const Duration(seconds: 120));
      await t.pump(const Duration(milliseconds: 600));
      expect(sent, [const Duration(seconds: 110)], reason: 'the first is still on its way');
      burst.landed();
      expect(sent, [const Duration(seconds: 110), const Duration(seconds: 120)]);
      burst.cancel();
    });

    testWidgets('presses that come back to where the engine went send nothing more; a new video drops what waits', (t) async {
      final sent = <Duration>[];
      final burst = SeekBurst(sent.add);
      burst.request(const Duration(seconds: 110));
      burst.request(const Duration(seconds: 120));
      burst.request(const Duration(seconds: 110));
      burst.landed();
      await t.pump(const Duration(seconds: 1));
      expect(sent, [const Duration(seconds: 110)]);
      burst.request(const Duration(seconds: 300));
      burst.request(const Duration(seconds: 310));
      burst.cancel();
      await t.pump(const Duration(seconds: 4));
      expect(sent, [const Duration(seconds: 110), const Duration(seconds: 300)]);
    });
  });

  group('FrozenPictureWatch', () {
    late List<String> did;
    late bool stuck;
    late FrozenPictureWatch watch;
    setUp(() {
      did = [];
      stuck = false;
      watch = FrozenPictureWatch(
        stuckNow: (_) => stuck,
        reseek: (at) {
          did.add('seek ${at.inMilliseconds}');
          watch.sent(at);
        },
        reopen: (at) => did.add('open ${at.inMilliseconds}'),
      );
    });

    testWidgets('quiet during a burst and while the engine loads (the picture is not stuck, only late)', (t) async {
      final burst = SeekBurst((to) => watch.sent(to));
      var bar = from;
      for (var i = 0; i < 10; i++) {
        bar += step;
        burst.request(bar);
        await t.pump(const Duration(milliseconds: 120));
      }
      burst.landed();
      watch.frame();
      await t.pump(const Duration(milliseconds: 600));
      expect(watch.watching, isTrue, reason: 'the summed seek went, and is watched in its turn');
      await t.pump(const Duration(seconds: 30));
      expect(did, isEmpty);
      watch.frame();
      expect(watch.watching, isFalse);
      burst.cancel();
    });

    testWidgets('a picture that does not come back: sought again just before the spot, then opened again there, then left', (t) async {
      watch.sent(const Duration(seconds: 200));
      stuck = true;
      await t.pump(const Duration(seconds: 4));
      expect(did, isEmpty, reason: 'a picture may take a moment after a seek');
      await t.pump(const Duration(seconds: 1));
      expect(did, ['seek 199750'], reason: '5 s stuck: a fresh flush, a little before the spot');
      await t.pump(const Duration(seconds: 5));
      expect(did, ['seek 199750', 'open 199750'], reason: 'still nothing: a new decoder');
      expect(watch.tries, 2);
      await t.pump(const Duration(seconds: 20));
      expect(did, hasLength(2), reason: 'then it is left to the rest of the player');
      expect(watch.watching, isFalse);
    });

    testWidgets('a frame ends it; the next seek is watched from the start', (t) async {
      watch.sent(const Duration(seconds: 200));
      stuck = true;
      await t.pump(const Duration(seconds: 5));
      expect(did, ['seek 199750']);
      watch.frame();
      await t.pump(const Duration(seconds: 20));
      expect(did, ['seek 199750']);
      watch.sent(const Duration(seconds: 300));
      expect(watch.tries, 0);
      await t.pump(const Duration(seconds: 5));
      expect(did, ['seek 199750', 'seek 299750']);
      watch.stop();
    });

    testWidgets('an engine that never says it showed a frame is not watched for ever', (t) async {
      watch.sent(const Duration(seconds: 200));
      await t.pump(const Duration(seconds: 61));
      expect(watch.watching, isFalse);
      expect(did, isEmpty);
    });
  });
}
