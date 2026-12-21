import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/subtitles/subtitle_style.dart';
import 'package:vyse_tv/data/subtitles/subtitles.dart';
import 'package:vyse_tv/screens/player/player_menus.dart';

void main() {
  test('subtitleLanguages includes expanded languages and valid mappings', () {
    const expected = [
      'Vietnamese',
      'Telugu',
      'Tamil',
      'Thai',
      'Greek',
      'Hebrew',
      'Romanian',
      'Czech',
      'Hungarian',
      'Ukrainian',
      'Malay',
      'Filipino',
      'Persian',
    ];
    for (final lang in expected) {
      expect(subtitleLanguages, contains(lang));
      expect(exactLanguage(lang), isNotNull, reason: 'Missing code for $lang');
    }
  });

  test('every language offered has a code of its own, and the ones added later are there', () {
    final codes = <String, String>{};
    for (final lang in subtitleLanguages) {
      final code = exactLanguage(lang);
      expect(code, isNotNull, reason: 'No code for $lang');
      expect(code, isNot('und'), reason: 'No code for $lang');
      expect(languageName(code!), lang, reason: '$lang comes back from its code $code as another name');
      expect(codes.containsKey(code), isFalse, reason: '$lang and ${codes[code]} share the code $code');
      codes[code] = lang;
    }
    expect(subtitleLanguages.first, 'English');
    expect(subtitleLanguages.skip(1).toList(), [...subtitleLanguages.skip(1)]..sort(), reason: 'by name after English');
    for (final lang in ['Danish', 'Norwegian', 'Finnish', 'Bengali', 'Urdu', 'Bulgarian', 'Serbian', 'Portuguese (Brazil)', 'Spanish (Latin America)', 'Chinese (Traditional)']) {
      expect(subtitleLanguages, contains(lang));
    }
    expect(exactLanguage('nb'), 'no');
    expect(exactLanguage('Norwegian'), 'no');
  });

  test('subtitlesEnabled honors Off and None values safely', () {
    AppSettings.autoSubtitles.set(true);
    AppSettings.subtitleLanguage.set('English');
    expect(AppSettings.subtitlesEnabled, isTrue);
    expect(preferredLang(), 'en');

    AppSettings.subtitleLanguage.set('Off');
    expect(AppSettings.subtitlesEnabled, isFalse);
    expect(preferredLang(), 'en');

    AppSettings.subtitleLanguage.set('None');
    expect(AppSettings.subtitlesEnabled, isFalse);

    AppSettings.subtitleLanguage.set('Vietnamese');
    expect(AppSettings.subtitlesEnabled, isTrue);
    expect(preferredLang(), 'vi');

    AppSettings.autoSubtitles.set(false);
    expect(AppSettings.subtitlesEnabled, isFalse);

    AppSettings.autoSubtitles.set(true);
    AppSettings.subtitleLanguage.set('English');
  });

  test('localSubtitleTrack infers language, extension, and file URI', () {
    final vie = localSubtitleTrack(r'C:\Subs\Movie.2025.vie.srt');
    expect(vie.provider, 'Local file');
    expect(vie.format, 'srt');
    expect(vie.lang, 'vi');
    expect(vie.language, 'Vietnamese');
    expect(vie.url, startsWith('file:///'));

    final vtt = localSubtitleTrack('/tmp/captions.vtt');
    expect(vtt.format, 'vtt');
    expect(vtt.language, 'Local file');
    expect(vtt.url, startsWith('file:///'));
  });

  testWidgets('SubtitlesPane exposes Load local file and Dual subtitles controls', (tester) async {
    var localTapped = false;
    SubtitleTrack? secondaryPicked;
    const t1 = SubtitleTrack(id: '1', provider: 'OpenSubtitles', lang: 'en', language: 'English', release: 'BluRay', url: 'https://example.com/1.srt');
    const t2 = SubtitleTrack(id: '2', provider: 'OpenSubtitles', lang: 'es', language: 'Spanish', release: 'WEB', url: 'https://example.com/2.srt');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SubtitlesPane(
            fit: const PanelFit(right: 16, bottom: 16, maxBody: 460, narrow: false),
            offset: 0,
            tracks: const [t1, t2],
            loading: false,
            active: t1,
            onTrack: (_) {},
            onSync: () {},
            onLoadLocal: () => localTapped = true,
            secondaryActive: null,
            onSecondaryTrack: (t) => secondaryPicked = t,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Load local file…'), findsOneWidget);
    expect(find.text('Dual subtitles'), findsOneWidget);

    await tester.tap(find.text('Load local file…'));
    await tester.pump();
    expect(localTapped, isTrue);

    await tester.tap(find.text('Dual subtitles'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Spanish'));
    await tester.pump();
    expect(secondaryPicked?.id, '2');
  });
}
