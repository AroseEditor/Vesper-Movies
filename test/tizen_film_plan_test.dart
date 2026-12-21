import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/mpv/player/platform/tizen_film_plan.dart';

ProbedFilm film(List<Map<String, Object?>> streams, {String format = 'matroska,webm'}) => ProbedFilm.fromJson({
  'ok': true,
  'format': format,
  'duration': 7200.0,
  'streams': [
    for (final (i, s) in streams.indexed) {'index': i, ...s},
  ],
});

Map<String, Object?> video(String codec, {int w = 1920, int h = 1080, bool cover = false, Map<String, Object?>? dovi, String? transfer, bool isDefault = true}) => {
  'type': 'video',
  'codec': codec,
  'width': w,
  'height': h,
  'cover': cover,
  'default': isDefault,
  'dovi': ?dovi,
  'color_transfer': ?transfer,
};

Map<String, Object?> audio(String codec, {int ch = 6, String lang = 'eng', bool isDefault = false, String? profile}) => {
  'type': 'audio',
  'codec': codec,
  'channels': ch,
  'lang': lang,
  'default': isDefault,
  'profile': ?profile,
};

Map<String, Object?> sub(String codec, {String lang = 'eng', bool bitmap = false, bool forced = false}) => {
  'type': 'subtitle',
  'codec': codec,
  'lang': lang,
  'text': !bitmap,
  'bitmap': bitmap,
  'forced': forced,
};

void main() {
  group('which addresses go through the converter', () {
    test('a film file, on this TV or on the web', () {
      expect(FilmPlans.convertible('http://127.0.0.1:8090/stream/Film.mkv?link=abc&index=1&play'), isTrue);
      expect(FilmPlans.convertible('https://cdn.example/a/Film.2024.2160p.mkv'), isTrue);
      expect(FilmPlans.convertible('https://debrid.example/dl/1234'), isTrue);
    });

    test('a stream the TV plays as one, and a file on the TV, do not', () {
      expect(FilmPlans.convertible('https://h/live/index.m3u8?t=1'), isFalse);
      expect(FilmPlans.convertible('https://h/manifest.mpd'), isFalse);
      expect(FilmPlans.convertible('https://h/play?format=m3u8&id=2'), isFalse);
      expect(FilmPlans.convertible('/opt/usr/home/film.mkv'), isFalse);
      expect(FilmPlans.convertible('file:///opt/usr/home/film.mkv'), isFalse);
    });

    test("the file's name: a torrent's file, a link's last part", () {
      expect(FilmPlans.nameOf('http://127.0.0.1:8090/stream/The%20Film.mkv?link=a&index=0&play'), 'The Film.mkv');
      expect(FilmPlans.nameOf('https://cdn.example/x/y.mp4'), 'y.mp4');
      expect(FilmPlans.nameOf('https://cdn.example/x', hint: 'Season 1/Episode.mkv'), 'Episode.mkv');
    });
  });

  group('the picture', () {
    test('H.264 and HEVC go as they are; a poster attached to the file is not the film', () {
      final d = FilmPlans.decide(film([video('mjpeg', cover: true), video('hevc'), audio('aac', isDefault: true)]));
      expect(d.plan!.video.index, 1);
      expect(d.plan!.stripDovi, isFalse);
    });

    test("AV1 and VP9 can't go in the converter's pieces: played as they are", () {
      final d = FilmPlans.decide(film([video('av1'), audio('opus')]));
      expect(d.plan, isNull);
      expect(d.why, contains('AV1'));
      expect(FilmPlans.decide(film([audio('aac')])).plan, isNull);
    });

    test("Dolby Vision's layer is left out, and profile 5 is said to show wrong", () {
      final p7 = FilmPlans.decide(film([video('hevc', dovi: {'profile': 7}, transfer: 'smpte2084'), audio('truehd', ch: 8, isDefault: true)])).plan!;
      expect(p7.stripDovi, isTrue);
      expect(p7.notes.join(), contains('HDR10'));
      expect(p7.warnings, isEmpty);
      final p5 = FilmPlans.decide(film([video('hevc', dovi: {'profile': 5}), audio('eac3')])).plan!;
      expect(p5.stripDovi, isTrue);
      expect(p5.warnings.single, contains('wrong colours'));
    });

    test('a 4K picture on a TV known to be Full HD is said, never refused', () {
      final p = FilmPlans.decide(film([video('hevc', w: 3840, h: 2160), audio('aac')]), fullHdPanel: true).plan!;
      expect(p.warnings.single, contains('4K'));
      expect(FilmPlans.decide(film([video('hevc', w: 3840, h: 2160), audio('aac')])).plan!.warnings, isEmpty);
    });
  });

  group('the sound', () {
    test("DTS and TrueHD become Dolby Digital 5.1; what the TV plays is copied", () {
      final dts = FilmPlans.decide(film([video('h264'), audio('dts', profile: 'DTS-HD MA', isDefault: true)])).plan!;
      expect(dts.audioToAc3, isTrue);
      expect(dts.ac3Channels, 6);
      expect(dts.notes.single, 'Sound: DTS-HD MA 5.1 becomes Dolby Digital 5.1');
      final json = dts.toJson(name: 'f.mkv', readTimeout: const Duration(seconds: 90));
      expect(json['audio_mode'], 'ac3');
      expect(json['audio_channels'], 6);
      expect(json['timeout_ms'], 90000);
      expect(json['name'], 'f.mkv');
      final thd = FilmPlans.decide(film([video('hevc'), audio('truehd', ch: 8)])).plan!;
      expect((thd.audioToAc3, thd.ac3Channels), (true, 6));
      for (final codec in ['aac', 'ac3', 'eac3', 'mp3']) {
        final p = FilmPlans.decide(film([video('h264'), audio(codec)])).plan!;
        expect(p.audioToAc3, isFalse, reason: codec);
        expect(p.toJson(name: '', readTimeout: Duration.zero).containsKey('audio_channels'), isFalse);
      }
    });

    test('stereo and mono stay so; Settings on Stereo folds 5.1 to two', () {
      expect(FilmPlans.decide(film([video('h264'), audio('flac', ch: 2)])).plan!.ac3Channels, 2);
      expect(FilmPlans.decide(film([video('h264'), audio('pcm_s16le', ch: 1)])).plan!.ac3Channels, 1);
      expect(FilmPlans.decide(film([video('h264'), audio('dts')]), stereo: true).plan!.ac3Channels, 2);
    });

    test("the film's default track, else the first the TV can be given", () {
      final f = film([video('h264'), audio('aac', lang: 'fre'), audio('dts', lang: 'eng', isDefault: true), audio('wmapro', lang: 'ger')]);
      expect(FilmPlans.decide(f).plan!.audio!.index, 2);
      final g = film([video('h264'), audio('wmapro', isDefault: true), audio('ac3', lang: 'spa')]);
      expect(FilmPlans.decide(g).plan!.audio!.index, 2);
    });

    test("a Dolby Digital track beside the DTS-HD, in the same language, is played as it is", () {
      final f = film([
        video('hevc'),
        audio('dts', profile: 'DTS-HD MA', ch: 8, isDefault: true),
        {...audio('ac3', ch: 6), 'title': 'Commentary'},
        audio('ac3', ch: 2),
        audio('eac3', ch: 6, lang: 'fre'),
        audio('ac3', ch: 6),
      ]);
      final p = FilmPlans.decide(f).plan!;
      expect((p.audio!.index, p.audioToAc3), (5, false), reason: 'not the commentary, not the stereo one, not the French');
      final g = film([video('hevc'), audio('dts', ch: 6, isDefault: true), audio('ac3', ch: 2)]);
      expect(FilmPlans.decide(g).plan!.audioToAc3, isTrue);
      expect(FilmPlans.decide(f, audioStream: 1).plan!.audio!.index, 1);
    });

    test('a track asked for is used, unless the TV can be given none of it', () {
      final f = film([video('h264'), audio('aac', isDefault: true), audio('truehd', lang: 'ita'), audio('wmapro')]);
      final p = FilmPlans.decide(f, audioStream: 2).plan!;
      expect((p.audio!.index, p.audioToAc3), (2, true));
      expect(FilmPlans.decide(f, audioStream: 3).plan!.audio!.index, 1);
    });

    test('a film with no sound the TV can be given plays without, and says so', () {
      final p = FilmPlans.decide(film([video('h264'), audio('wmapro')])).plan!;
      expect(p.audio, isNull);
      expect(p.toJson(name: '', readTimeout: Duration.zero)['audio'], -1);
      expect(p.warnings.single, startsWith('No sound'));
    });

    test('another sound track keeps the rest of the plan', () {
      final f = film([video('hevc', dovi: {'profile': 8}), audio('eac3', isDefault: true), audio('dts', lang: 'fre'), sub('subrip')]);
      final p = FilmPlans.decide(f).plan!;
      final q = p.withAudio(f.stream(2), stereo: false);
      expect((q.audio!.index, q.audioToAc3, q.stripDovi), (2, true, true));
      expect(q.subtitles, [3]);
      expect(q.notes.where((n) => n.startsWith('Sound')).single, contains('DTS'));
      expect(q.withAudio(f.stream(1), stereo: false).notes.where((n) => n.startsWith('Sound')), isEmpty);
    });
  });

  group('the subtitle tracks read for the app', () {
    test('every track of lines; pictures only those asked for, forced, or in your language', () {
      final f = film([
        video('h264'),
        audio('aac'),
        sub('subrip'),
        sub('ass', lang: 'fre'),
        sub('hdmv_pgs_subtitle', bitmap: true),
        sub('hdmv_pgs_subtitle', lang: 'fre', bitmap: true),
        sub('dvd_subtitle', lang: 'ger', bitmap: true, forced: true),
        sub('hdmv_pgs_subtitle', lang: 'spa', bitmap: true),
      ]);
      expect(FilmPlans.decide(f, subtitleLanguage: 'English').plan!.subtitles, [2, 3, 4, 6]);
      expect(FilmPlans.decide(f).plan!.subtitles, [2, 3, 6]);
      expect(FilmPlans.decide(f, subtitleLanguage: 'English', pictureSubtitle: 7).plan!.subtitles, [2, 3, 4, 6, 7]);
    });

    test('never more than three picture tracks at once, the one asked for first', () {
      final f = film([
        video('h264'),
        for (var i = 0; i < 5; i++) sub('hdmv_pgs_subtitle', bitmap: true, forced: true),
        sub('hdmv_pgs_subtitle', lang: 'kor', bitmap: true),
      ]);
      expect(FilmPlans.decide(f, pictureSubtitle: 6).plan!.subtitles, [1, 2, 6]);
    });
  });

  group("a line's text", () {
    test("an ASS event's text field, without its styling", () {
      expect(FilmPlans.lineText('ass', r'12,0,Default,,0,0,0,,{\an8}Hello, {\i1}world{\i0}\Nsecond line'), 'Hello, world\nsecond line');
      expect(FilmPlans.lineText('ass', r'3,0,Sign,,0,0,0,,{\p1}m 0 0 l 100 0 100 100{\p0}'), '');
    });

    test("a SubRip line's tags and entities", () {
      expect(FilmPlans.lineText('subrip', '<i>Wait</i> &amp; <font color="#fff">see</font>\r\n  next  '), 'Wait & see\nnext');
      expect(FilmPlans.lineText('mov_text', 'plain'), 'plain');
    });
  });

  group("Samsung's Full HD sets by their names", () {
    test('HD and Full HD: the year straight before a 4 or 5 series', () {
      expect(FilmPlans.fullHdModel('UE43T5300'), isTrue);
      expect(FilmPlans.fullHdModel('UN32M4500BFXZA'), isTrue);
      expect(FilmPlans.fullHdModel('ue40j5200'), isTrue);
    });

    test('4K: a U after the year; QLED, The Frame and unknown names say nothing', () {
      expect(FilmPlans.fullHdModel('UE43TU7100'), isFalse);
      expect(FilmPlans.fullHdModel('UE55AU7100UXXU'), isFalse);
      expect(FilmPlans.fullHdModel('QE55Q60A'), isNull);
      expect(FilmPlans.fullHdModel('QE55LS03A'), isNull);
      expect(FilmPlans.fullHdModel('21_KANTSU2E'), isNull);
      expect(FilmPlans.fullHdModel('UE48H6400'), isNull);
      expect(FilmPlans.fullHdModel(null), isNull);
    });
  });
}
