
import '../../../data/subtitles/subtitles.dart' show exactLanguage;

class FilmStream {
  const FilmStream({
    required this.index,
    required this.type,
    required this.codec,
    this.profile,
    this.width = 0,
    this.height = 0,
    this.fps = 0,
    this.bitDepth = 8,
    this.transfer,
    this.doviProfile,
    this.cover = false,
    this.channels = 0,
    this.layout = '',
    this.sampleRate = 0,
    this.text = false,
    this.bitmap = false,
    this.isDefault = false,
    this.forced = false,
    this.hearingImpaired = false,
    this.language = '',
    this.title = '',
  });

  factory FilmStream.fromJson(Map<String, Object?> j) {
    int i(String k) => (j[k] as num?)?.toInt() ?? 0;
    final dovi = j['dovi'];
    return FilmStream(
      index: i('index'),
      type: j['type'] as String? ?? '',
      codec: j['codec'] as String? ?? '',
      profile: j['profile'] as String?,
      width: i('width'),
      height: i('height'),
      fps: (j['fps'] as num?)?.toDouble() ?? 0,
      bitDepth: j['bit_depth'] == null ? 8 : i('bit_depth'),
      transfer: j['color_transfer'] as String?,
      doviProfile: dovi is Map ? (dovi['profile'] as num?)?.toInt() : null,
      cover: j['cover'] == true,
      channels: i('channels'),
      layout: j['layout'] as String? ?? '',
      sampleRate: i('sample_rate'),
      text: j['text'] == true,
      bitmap: j['bitmap'] == true,
      isDefault: j['default'] == true,
      forced: j['forced'] == true,
      hearingImpaired: j['hearing_impaired'] == true,
      language: j['lang'] as String? ?? '',
      title: j['title'] as String? ?? '',
    );
  }

  final int index;
  final String type;
  final String codec;
  final String? profile;
  final int width, height;
  final double fps;
  final int bitDepth;
  final String? transfer;
  final int? doviProfile;
  final bool cover;
  final int channels;
  final String layout;
  final int sampleRate;
  final bool text, bitmap;
  final bool isDefault, forced, hearingImpaired;
  final String language;
  final String title;

  bool get isVideo => type == 'video';
  bool get isAudio => type == 'audio';
  bool get isSubtitle => type == 'subtitle';

  String get lang => languageCode(language);

  static String languageCode(String raw) {
    final l = raw.trim();
    if (l.isEmpty || l == 'und' || l == 'unknown') return '';
    return exactLanguage(l) ?? l.toLowerCase();
  }
}

class ProbedFilm {
  const ProbedFilm({required this.format, required this.duration, this.bitRate = 0, this.size = -1, required this.streams});

  factory ProbedFilm.fromJson(Map<String, Object?> j) => ProbedFilm(
    format: j['format'] as String? ?? '',
    duration: (j['duration'] as num?)?.toDouble() ?? 0,
    bitRate: (j['bit_rate'] as num?)?.toInt() ?? 0,
    size: (j['size'] as num?)?.toInt() ?? -1,
    streams: [
      for (final s in (j['streams'] as List? ?? const []))
        if (s is Map) FilmStream.fromJson(s.cast<String, Object?>()),
    ],
  );

  final String format;
  final double duration;
  final int bitRate;
  final int size;
  final List<FilmStream> streams;

  Iterable<FilmStream> get audio => streams.where((s) => s.isAudio);
  Iterable<FilmStream> get subtitles => streams.where((s) => s.isSubtitle && (s.text || s.bitmap));
  FilmStream? stream(int index) => streams.where((s) => s.index == index).firstOrNull;
}

class FilmPlan {
  const FilmPlan({
    required this.video,
    required this.audio,
    required this.audioToAc3,
    required this.ac3Channels,
    required this.subtitles,
    required this.stripDovi,
    required this.notes,
    required this.warnings,
  });

  final FilmStream video;
  final FilmStream? audio;
  final bool audioToAc3;
  final int ac3Channels;

  final List<int> subtitles;
  final bool stripDovi;

  final List<String> notes;

  final List<String> warnings;

  Map<String, Object?> toJson({required String name, required Duration readTimeout}) => {
    'video': video.index,
    'audio': audio?.index ?? -1,
    'audio_mode': audioToAc3 ? 'ac3' : 'copy',
    if (audioToAc3) 'audio_channels': ac3Channels,
    'strip_dovi': stripDovi,
    'subtitles': subtitles,
    'segment': FilmPlans.segmentSeconds,
    'timeout_ms': readTimeout.inMilliseconds,
    'name': name,
  };

  FilmPlan withAudio(FilmStream? a, {required bool stereo}) => FilmPlans._withAudio(this, a, stereo: stereo);
}

class FilmDecision {
  const FilmDecision.convert(FilmPlan this.plan) : why = null;
  const FilmDecision.asItIs(String this.why) : plan = null;

  final FilmPlan? plan;
  final String? why;
}

abstract final class FilmPlans {
  static const segmentSeconds = 2.0;

  static const carriedVideo = {'h264', 'hevc', 'mpeg2video', 'vc1'};

  static const copiedAudio = {'aac', 'ac3', 'eac3', 'mp3', 'mp2'};

  static const convertedAudio = {
    'dts', 'truehd', 'mlp', 'flac', 'alac', 'opus', 'vorbis', 'wmav2',
    'pcm_s16le', 'pcm_s16be', 'pcm_s24le', 'pcm_s24be', 'pcm_s32le', 'pcm_f32le', 'pcm_bluray', 'pcm_dvd',
  };

  static const maxPictureTracks = 3;

  static bool convertible(String address) {
    final u = Uri.tryParse(address);
    if (u == null || !(u.isScheme('http') || u.isScheme('https'))) return false;
    final path = u.path.toLowerCase();
    if (path.endsWith('.m3u8') || path.endsWith('.m3u') || path.endsWith('.mpd') || path.endsWith('.ism') || path.contains('.ism/')) return false;
    final query = u.query.toLowerCase();
    if (query.contains('.m3u8') || query.contains('format=m3u8') || query.contains('.mpd')) return false;
    return true;
  }

  static String nameOf(String address, {String? hint}) {
    if (hint != null && hint.trim().isNotEmpty) return hint.split(RegExp(r'[\\/]')).last;
    final u = Uri.tryParse(address);
    if (u == null) return '';
    final last = u.pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? '';
    return last;
  }

  static FilmDecision decide(
    ProbedFilm film, {
    int? audioStream,
    int? pictureSubtitle,
    String subtitleLanguage = '',
    bool stereo = false,
    bool fullHdPanel = false,
  }) {
    final videos = film.streams.where((s) => s.isVideo && !s.cover).toList();
    if (videos.isEmpty) return const FilmDecision.asItIs('no picture in the file');
    final video = videos.where((s) => s.isDefault && carriedVideo.contains(s.codec)).firstOrNull ?? videos.where((s) => carriedVideo.contains(s.codec)).firstOrNull;
    if (video == null) return FilmDecision.asItIs('${_codecName(videos.first.codec)} pictures play as they are');

    final notes = <String>[];
    final warnings = <String>[];

    final dv = video.doviProfile;
    final strip = dv != null && video.codec == 'hevc';
    if (strip) {
      if (dv == 5) {
        warnings.add('Dolby Vision profile 5 has no HDR10 picture under it: this TV, which has no Dolby Vision, shows it in the wrong colours');
      } else {
        notes.add("Dolby Vision's layer left out: the TV shows the ${video.transfer == 'arib-std-b67' ? 'HLG' : (video.transfer == 'smpte2084' ? 'HDR10' : 'base')} picture");
      }
    }
    if (fullHdPanel && (video.width > 1920 || video.height > 1088)) {
      warnings.add("A ${video.height >= 2000 ? '4K' : '${video.height}p'} picture on a TV that shows up to 1080p: if no picture comes, pick a 1080p source");
    }

    final want = FilmStream.languageCode(subtitleLanguage);
    final pictures = <int>[
      if (pictureSubtitle != null && film.stream(pictureSubtitle)?.bitmap == true) pictureSubtitle,
      for (final s in film.subtitles)
        if (s.bitmap && s.index != pictureSubtitle && (s.forced || (want.isNotEmpty && s.lang == want))) s.index,
    ];
    final subtitles = [
      for (final s in film.subtitles)
        if (s.text) s.index,
      ...pictures.take(maxPictureTracks),
    ]..sort();

    final base = FilmPlan(
      video: video,
      audio: null,
      audioToAc3: false,
      ac3Channels: 0,
      subtitles: subtitles,
      stripDovi: strip,
      notes: notes,
      warnings: warnings,
    );
    final chosen = audioStream == null ? null : film.stream(audioStream);
    final audio = (chosen != null && chosen.isAudio && playable(chosen) ? chosen : null) ?? defaultAudio(film);
    if (audio == null && film.audio.isNotEmpty) {
      warnings.add("No sound this TV can play (${film.audio.map((a) => _codecName(a.codec)).toSet().join(', ')}): the picture plays without it");
    }
    return FilmDecision.convert(base.withAudio(audio, stereo: stereo));
  }

  static bool playable(FilmStream a) => copiedAudio.contains(a.codec) || convertedAudio.contains(a.codec);

  static FilmStream? defaultAudio(ProbedFilm film) {
    final first = film.audio.where((a) => a.isDefault && playable(a)).firstOrNull ?? film.audio.where(playable).firstOrNull;
    if (first == null || copiedAudio.contains(first.codec)) return first;
    final want = first.channels > 6 ? 6 : first.channels;
    final asItIs = film.audio.where(
      (a) => copiedAudio.contains(a.codec) && a.lang == first.lang && a.channels >= want && !a.hearingImpaired && !_aside.hasMatch(a.title),
    );
    for (final codec in const ['eac3', 'ac3', 'aac', 'mp3', 'mp2']) {
      final a = asItIs.where((a) => a.codec == codec).firstOrNull;
      if (a != null) return a;
    }
    return first;
  }

  static final _aside = RegExp(r'comment|descri|narrat|\bAD\b|director', caseSensitive: false);

  static FilmPlan _withAudio(FilmPlan p, FilmStream? a, {required bool stereo}) {
    final notes = [
      for (final n in p.notes)
        if (!n.startsWith(_soundNote)) n,
    ];
    var toAc3 = false;
    var channels = 0;
    if (a != null && !copiedAudio.contains(a.codec)) {
      toAc3 = true;
      channels = stereo ? (a.channels == 1 ? 1 : 2) : (a.channels > 2 ? 6 : (a.channels <= 0 ? 2 : a.channels));
      notes.add('$_soundNote${_soundName(a)} becomes Dolby Digital ${switch (channels) {
        6 => '5.1',
        1 => 'mono',
        _ => 'stereo',
      }}');
    }
    return FilmPlan(
      video: p.video,
      audio: a,
      audioToAc3: toAc3,
      ac3Channels: channels,
      subtitles: p.subtitles,
      stripDovi: p.stripDovi,
      notes: notes,
      warnings: p.warnings,
    );
  }

  static const _soundNote = 'Sound: ';

  static String _soundName(FilmStream a) {
    final profile = a.profile ?? '';
    final name = a.codec == 'dts' && profile.isNotEmpty ? profile : _codecName(a.codec);
    final ch = switch (a.channels) {
      8 => '7.1',
      6 => '5.1',
      2 => 'stereo',
      1 => 'mono',
      0 => '',
      final n => '$n channels',
    };
    return ch.isEmpty ? name : '$name $ch';
  }

  static String _codecName(String codec) => switch (codec) {
    'dts' => 'DTS',
    'truehd' => 'TrueHD',
    'mlp' => 'MLP',
    'flac' => 'FLAC',
    'alac' => 'ALAC',
    'opus' => 'Opus',
    'vorbis' => 'Vorbis',
    'wmav2' => 'WMA',
    'aac' => 'AAC',
    'ac3' => 'Dolby Digital',
    'eac3' => 'Dolby Digital Plus',
    'hevc' => 'HEVC',
    'h264' => 'H.264',
    'av1' => 'AV1',
    'vp9' => 'VP9',
    'vp8' => 'VP8',
    'mpeg4' => 'MPEG-4',
    final c when c.startsWith('pcm') => 'PCM',
    final c => c.toUpperCase(),
  };

  static String lineText(String codec, String raw) {
    var t = raw;
    if (codec == 'ass' || codec == 'ssa') {
      var commas = 0, at = -1;
      for (var i = 0; i < t.length; i++) {
        if (t.codeUnitAt(i) == 0x2C && ++commas == 8) {
          at = i;
          break;
        }
      }
      if (at >= 0) t = t.substring(at + 1);
      if (RegExp(r'\{[^}]*\\p[1-9]').hasMatch(t)) return '';
    }
    final plain = t
        .replaceAll('\r', '')
        .replaceAll(RegExp(r'\{[^}]*\}'), '')
        .replaceAll(RegExp(r'</?[A-Za-z0-9:.][^>\n]*>'), '')
        .replaceAll(r'\N', '\n')
        .replaceAll(r'\n', '\n')
        .replaceAll(r'\h', ' ')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>');
    return plain.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).join('\n');
  }

  static bool? fullHdModel(String? model) {
    if (model == null) return null;
    final m = RegExp(r'^(?:UE|UN|UA|UH|UM|UK)\d{2}([A-Z])(U?)(\d)\d{3}').firstMatch(model.trim().toUpperCase());
    if (m == null) return null;
    if (m[2] == 'U') return false;
    final series = int.parse(m[3]!);
    return series <= 5 ? true : null;
  }
}
