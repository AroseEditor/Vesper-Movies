import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/catalog/tmdb.dart';
import 'package:vyse_tv/data/playback/watch_progress.dart';
import 'package:vyse_tv/data/trackers/tracker_hub.dart';
import 'package:vyse_tv/widgets/watched_marks.dart';

void main() {
  test('TrackerHub.extractAniListToken extracts raw token or redirect URL fragment/query', () {
    expect(TrackerHub.extractAniListToken('  abc.def.ghi  '), 'abc.def.ghi');
    expect(
      TrackerHub.extractAniListToken('http://127.0.0.1:47853/anilist#access_token=tok123&token_type=Bearer&expires_in=31536000'),
      'tok123',
    );
    expect(
      TrackerHub.extractAniListToken('https://anilist.co/api/v2/oauth/pin?access_token=pin456'),
      'pin456',
    );
    expect(TrackerHub.extractAniListToken('   '), '');
  });

  testWidgets('WatchedCardBadge shows check badge when film or series episodes are marked watched', (t) async {
    SharedPreferences.setMockInitialValues({});
    await WatchProgress.initialize();

    const film = Media(id: 101, title: 'Sample Movie', isTv: false);
    const show = Media(id: 202, title: 'Sample Show', isTv: true);

    await t.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              WatchedCardBadge(media: film),
              WatchedCardBadge(media: show),
            ],
          ),
        ),
      ),
    );
    expect(find.byIcon(Icons.check_rounded), findsNothing);

    WatchProgress.markFilm(film, watched: true, runtime: 120);
    WatchProgress.markEpisodes(show, const [(season: 1, number: 1, name: 'Pilot', runtime: 45)], watched: true);
    await t.pump();

    expect(find.byIcon(Icons.check_rounded), findsNWidgets(2));
  });
}
