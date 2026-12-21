import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/platform/device_channel.dart';
import '../../core/platform/webos.dart';
import '../../core/platform/tizen_tv.dart';

typedef ReportFact = ({String label, String value});

typedef ReportSection = ({String title, List<ReportFact> facts});

class PlaybackReport {
  PlaybackReport._(this._f);

  factory PlaybackReport.begin({
    required String title,
    required String source,
    String link = '',
    required String url,
    required String engine,
    DateTime? when,
  }) => PlaybackReport._({
    'when': (when ?? DateTime.now()).toIso8601String(),
    'title': title,
    'source': source,
    'link': link,
    'host': hostOf(url),
    'engine': engine,
  });

  factory PlaybackReport.fromJson(Map<String, Object?> json) => PlaybackReport._(Map<String, Object?>.of(json));

  final Map<String, Object?> _f;

  Map<String, Object?> toJson() => _f;


  PlaybackReport _with(Map<String, Object?> changes) {
    final next = Map<String, Object?>.of(_f);
    changes.forEach((k, v) => v == null ? next.remove(k) : next[k] = v);
    return PlaybackReport._(next);
  }

  PlaybackReport withDevice(Map<String, Object?> caps) => caps.isEmpty ? this : _with({'caps': _clean(caps)});

  PlaybackReport withUsenet(Map<String, String> facts) => facts.isEmpty ? this : _with({'usenet': facts});

  PlaybackReport withMedia3(Map<String, Object?> stats) => stats.isEmpty ? this : _with({'exo': _clean(stats)});

  PlaybackReport withMpv(Map<String, Object?> facts) => facts.isEmpty ? this : _with({'mpv': _clean(facts)});

  PlaybackReport withTv(Map<String, Object?> facts) => facts.isEmpty ? this : _with({'tv': _clean(facts)});

  PlaybackReport withAudio({String? language, String? codec, int? channels, int? sampleRate}) => _with({
    'audio': {'language': ?language, 'codec': ?codec, 'channels': ?channels, 'sampleRate': ?sampleRate},
  });

  PlaybackReport withSubtitle({String? name, String? language, String? origin}) => _with({
    'subtitle': name == null && language == null ? null : {'name': ?name, 'language': ?language, 'origin': ?origin},
  });

  PlaybackReport withSoundSettings({required bool passthrough, bool decodeForced = false}) {
    final now = {'passthrough': passthrough, 'forced': decodeForced};
    return mapEquals(_m('sound'), now) ? this : _with({'sound': now});
  }

  PlaybackReport withFirstFrame(int ms) {
    if (handedOver) return _f['mpvFrameMs'] != null ? this : _with({'mpvFrameMs': ms, if (_f['firstFrameMs'] == null) 'firstFrameMs': ms});
    return _f['firstFrameMs'] != null ? this : _with({'firstFrameMs': ms});
  }

  PlaybackReport withRebuffer() => _with({'rebuffers': ((_f['rebuffers'] as num?)?.toInt() ?? 0) + 1});

  PlaybackReport withHandOver({required String kind, String reason = '', String detail = '', int? afterMs}) => _with({
    'handOver': {'kind': kind, 'reason': scrub(reason), 'detail': scrub(detail), 'afterMs': ?afterMs},
  });

  PlaybackReport withFailure(String why) => _with({'failure': scrub(why)});

  PlaybackReport withRelay(String line) => _with({'relay': scrub(line)});

  PlaybackReport withDropped(String part, String line) => _with({'dropped': {'part': part, 'line': scrub(line)}});

  PlaybackReport withTvBasicPlayer(String why) => _with({'tvBasic': scrub(why)});

  PlaybackReport withStepDown({required String from, required String to, String why = ''}) => _with({
    'stepDown': {'from': from, 'to': to, 'why': scrub(why)},
  });

  PlaybackReport withServerBusy(String line) => _with({'busy': scrub(line)});

  PlaybackReport closed(int afterMs) => _with({'closedAfterMs': afterMs});


  String _s(String key) => (_f[key] as String?) ?? '';
  Map<String, Object?> _m(String key) => switch (_f[key]) {
    final Map<Object?, Object?> m => m.cast<String, Object?>(),
    _ => const {},
  };

  DateTime get when => DateTime.tryParse(_s('when')) ?? DateTime.fromMillisecondsSinceEpoch(0);
  String get title => _s('title');
  String get source => _s('source');
  String get host => _s('host');
  bool get onMedia3 => _s('engine') == 'media3';

  bool get onTv => _s('engine') == 'webos' || _s('engine') == 'tizen';

  String get _engineName => onTv ? "the TV's player" : (onMedia3 ? 'Media3' : 'mpv');

  Map<String, Object?> get _mpvFacts {
    if (!onTv) return _m('mpv');
    final tv = _m('tv');
    if (tv.isEmpty) return const {};
    return {
      'video-params/w': tv['videoWidth'],
      'video-params/h': tv['videoHeight'],
      'container-fps': tv['videoFps'],
      'video-bitrate': tv['videoBitrate'],
      'video-codec': tv['videoCodec'],
      'audio-codec-name': tv['audioCodec'],
      'current-tracks/audio/demux-channel-count': tv['audioChannels'],
      'current-tracks/audio/demux-samplerate': tv['audioSampleRate'],
      'tvHdr': tv['hdrType'],
      'video-params/gamma': switch (tv['transfer']) {
        16 => 'pq',
        18 => 'hlg',
        final num _ => 'sdr',
        _ => null,
      },
      'tvImmersive': tv['audioImmersive'],
      'hwdec-current': "The TV's own",
    }..removeWhere((_, v) => v == null);
  }
  bool get handedOver => _m('handOver').isNotEmpty;
  int? get firstFrameMs => (_m('exo')['firstFrameMs'] as num?)?.toInt() ?? (_f['firstFrameMs'] as num?)?.toInt();
  bool get started => firstFrameMs != null;
  bool get failed => _s('failure').isNotEmpty;

  String get summary => [if (title.isNotEmpty) title, _outcomeShort].join(' · ');

  String get outcome => _outcomeShort;

  bool sameAs(PlaybackReport other) => _s('when') == other._s('when') && title == other.title;

  String get _outcomeShort {
    if (failed) return started ? 'stopped with an error' : 'did not play';
    if (handedOver) return _f['mpvFrameMs'] != null ? 'played on mpv, after Media3' : 'handed to mpv';
    if (started) return 'played on $_engineName';
    return _f['closedAfterMs'] == null ? 'starting' : 'closed before it started';
  }

  String get engineLine {
    if (_s('engine') == 'mpv-kept') return 'mpv, since Media3 gave an earlier video up';
    final through = onTv && _str(_m('tv')['converter']) != null ? ', through the TV converter' : '';
    if (onTv && _s('tvBasic').isNotEmpty) return "The TV's basic player (${_s('tvBasic')})$through";
    if (onTv) return "The TV's own player$through";
    if (!onMedia3) return 'mpv';
    if (!handedOver) return 'Media3';
    return 'mpv, after Media3 ${_handOverWords(_m('handOver')['kind'] as String? ?? '')}';
  }

  static String _handOverWords(String kind) => switch (kind) {
    'audio' => 'could not play the sound',
    'video' => 'could not play the picture',
    'video-too-big' => "found the picture too big for this TV's decoder",
    'stream' => 'lost the stream',
    'format' => 'could not read the file',
    'stuck' => 'got stuck',
    _ => 'could not play it',
  };

  bool get _mpvKnows => _m('mpv')['video-params/w'] != null || _m('mpv')['audio-codec-name'] != null;

  List<ReportSection> get stream {
    final exo = handedOver && _mpvKnows ? const <String, Object?>{} : _m('exo'), mpv = _mpvFacts;
    final link = _s('link');
    final subtitle = _m('subtitle');
    final decoder = handedOver && !_mpvKnows ? null : _str(exo['videoDecoderName']) ?? _mpvDecoder(mpv);
    return [
      (title: 'Source', facts: _facts([
        ('Source', source),
        ('Link', link),
        ('Server', host),
      ])),
      (title: 'Player engine', facts: _facts([
        ('Engine', engineLine),
        ('TV converter', _str(_m('tv')['converter']) ?? ''),
        ('Video decoder', decoder == null ? '' : (decoder.startsWith('ffmpeg') ? '$decoder (in the app, software)' : decoder)),
      ])),
      (title: 'Video', facts: _facts([
        ('Codec', _videoCodec(exo, mpv)),
        ('Resolution', _resolution(exo, mpv)),
        ('Bitrate', _bitrate(exo['videoBitrate'] ?? mpv['video-bitrate'])),
        ('Frame rate', _fps(exo['videoFps'] ?? mpv['container-fps'])),
        ('On screen', onScreen),
      ])),
      (title: 'Audio', facts: _facts([
        ('Codec', _audioCodec(exo, mpv)),
        ('Channels', _channels(exo, mpv)),
        ('Sample rate', _sampleRate(exo['audioSampleRate'] ?? mpv['current-tracks/audio/demux-samplerate'] ?? mpv['audio-params/samplerate'] ?? _m('audio')['sampleRate'])),
        ('Language', _str(_m('audio')['language']) ?? ''),
        ('Heard as', heard),
      ])),
      (title: 'Subtitle', facts: subtitle.isEmpty
          ? const [(label: 'Showing', value: 'Off')]
          : _facts([
              ('Name', _str(subtitle['name']) ?? ''),
              ('Language', _str(subtitle['language']) ?? ''),
              ('From', _str(subtitle['origin']) ?? ''),
            ])),
      if (_m('usenet').isNotEmpty) (title: 'Usenet', facts: _facts([for (final e in _m('usenet').entries) (e.key, '${e.value ?? ''}')])),
    ];
  }

  List<ReportSection> get card {
    final caps = _m('caps');
    final exo = _m('exo'), mpv = _mpvFacts;
    final display = _list(caps['displayHdr']);
    final decoders = _list(caps['dvDecoders']);
    final profile = (exo['dvSourceProfile'] as num?)?.toInt() ?? (mpv['dvSourceProfile'] as num?)?.toInt() ?? _dvProfile(_str(exo['videoCodec']));
    final asked = _str(exo['dvConversionDebugMode']) ?? (caps['dvAutoMode'] == null ? null : 'AUTO');
    final inEffect = _str(exo['dvConversionMode']) ?? _str(caps['dvAutoMode']) ?? '';
    final bridge = caps['dvBridgeReady'] as bool?;
    final converting = exo['dvConversionActive'] == true;
    final path = _str(exo['dvPlaybackPath']);
    return [
      (title: 'Source and hardware', facts: _facts([
        ('Source', [source, _s('link')].where((x) => x.isNotEmpty).join(' · ')),
        ('Server', host),
        ('When', _when),
        ('Device', [_str(caps['device']) ?? '', if (_str(caps['android']) != null) 'Android ${caps['android']}', if (_str(caps['webos']) != null) 'webOS ${caps['webos']}', if (_str(caps['tizen']) != null) 'Tizen ${caps['tizen']}'].where((x) => x.isNotEmpty).join(' · ')),
        ('Display', caps.isEmpty ? '' : (display.isEmpty ? 'No HDR' : display.join(', '))),
        ('Dolby Vision decoders', caps.isEmpty ? '' : (decoders.isEmpty ? 'None' : decoders.join('\n'))),
      ])),
      (title: 'Decision', facts: _facts([
        ('Engine', engineLine),
        ('TV converter', _str(_m('tv')['converter']) ?? ''),
        ('Video decoder', _str(exo['videoDecoderName']) ?? _mpvDecoder(mpv) ?? ''),
        ('Source profile', profile == null ? '' : 'Dolby Vision $profile'),
        ('This video', path == null ? '' : _dvPath(path)),
        ('Why', path == null || path.startsWith('Native DV') || path == 'DV P8 passthrough' ? '' : _str(exo['dvPlaybackReason']) ?? ''),
        ('Profile 7 videos', asked == null ? '' : (asked.toUpperCase() == 'AUTO' ? 'Auto: ${_dvMode(inEffect)}' : '${_dvMode(asked)}, set by hand')),
        ('Conversion bridge', bridge == null ? '' : (converting ? 'In use' : (bridge ? 'Ready, not in use' : 'Not there'))),
        ('A quiet link', switch ((exo['networkPatienceMs'] as num?)?.toInt()) {
          null => '',
          0 => "Media3's own four tries, about 40 s",
          final ms => 'Asked again for ${(ms / 1000).round()} s, as mpv is',
        }),
        ('Video tracks', _str(exo['videoTrackSupport']) ?? ''),
        ('Video decoders', _str(exo['videoDecoderLimit']) ?? ''),
        ('Fetched with', switch (_str(exo['httpStack'])) {
          'Cronet' => 'Cronet (HTTP/2, QUIC)',
          final String s => s,
          null => '',
        }),
      ])),
      (title: 'Outcome', facts: _facts([
        ('HDR format', _hdr(exo, mpv)),
        ('On screen', onScreen),
        ('Heard as', heard),
        ('First frame', firstFrameMs == null ? '' : '$firstFrameMs ms'),
        ('Rebuffers', started ? '${(exo['rebuffers'] as num?)?.toInt() ?? (_f['rebuffers'] as num?)?.toInt() ?? 0}' : ''),
        ('Result', result),
        ('Left out', switch (_m('dropped')) {
          {'part': 'audio', 'line': final String line} => 'The sound · $line',
          {'part': 'video', 'line': final String line} => 'The picture · $line',
          _ => '',
        }),
        ('What Media3 said', _str(_m('handOver')['detail']) ?? _str(_m('handOver')['reason']) ?? ''),
        ('Stepped down', switch (_m('stepDown')) {
          {'from': final String from, 'to': final String to} => [
              "$from to $to: this TV's decoder would not play $from",
              ?_str(_m('stepDown')['why']),
            ].join('\n'),
          _ => '',
        }),
        ('Server busy', _s('busy').isNotEmpty ? _s('busy') : (_str(exo['serverBusy']) ?? '')),
        ('Relay on this device', _s('relay')),
      ])),
    ];
  }


  String get onScreen => _picture().$1;

  String get heard => _sound().$1;

  String? get lesser {
    final lines = [?_picture().$2, ?_sound().$2];
    return lines.isEmpty ? null : lines.join('\n');
  }

  (String, String?) _picture() {
    final exo = handedOver && _mpvKnows ? const <String, Object?>{} : _m('exo'), mpv = _mpvFacts, caps = _m('caps');
    final format = _hdr(exo, mpv);
    if (onTv) return (format, null);
    if (format.isEmpty || caps.isEmpty) return ('', null);
    final display = _list(caps['displayHdr']);
    final dvScreen = display.contains('Dolby Vision');
    final noHdr = display.isEmpty;
    if (!format.startsWith('Dolby Vision')) {
      if (format == 'SDR') return ('SDR', null);
      return noHdr ? ('SDR, mapped by the TV', '$format shown as SDR · this screen has no HDR') : (format, null);
    }
    final under = noHdr ? 'SDR, mapped by the TV from its HDR10 layer' : 'HDR10, its HDR10 layer';
    final whyNot = dvScreen ? 'no Dolby Vision decoder here plays it' : 'this screen has no Dolby Vision';
    if (exo.isEmpty) {
      final gamma = _str(mpv['video-params/gamma']);
      switch (_str(mpv['dvRoute'])) {
        case 'dv-decoder':
          return dvScreen ? ('Dolby Vision', null) : ("Converted by the TV's Dolby Vision decoder", null);
        case 'dv-decoder-p81':
          return ('Dolby Vision, profile 7 converted to 8.1', null);
        case 'reshaped':
          return ('Dolby Vision colours, decoded in software by mpv', 'Dolby Vision is decoded in software here · it may stutter');
        case 'base-layer':
          return gamma == 'pq' || gamma == 'hlg'
              ? (under, 'Dolby Vision shown as ${noHdr ? 'SDR' : 'HDR10'} · $whyNot')
              : ('Its base layer, without Dolby Vision', 'Dolby Vision is not shown · $whyNot');
      }
      return ('', null);
    }
    final path = _str(exo['dvPlaybackPath']);
    if (path == null) return ('', null);
    if (path == 'HDR fallback' || path == 'P7 -> HEVC') return (under, 'Dolby Vision shown as ${noHdr ? 'SDR' : 'HDR10'} · $whyNot');
    if (path == 'P7 -> P8.1') return ('Dolby Vision, profile 7 converted to 8.1', null);
    return dvScreen ? ('Dolby Vision', null) : ("Converted by the TV's Dolby Vision decoder", null);
  }

  static const _pcmOut = {2, 3, 4, 21, 22, 0x10000000, 0x50000000, 0x60000000};
  static const _encodedOut = {
    5: 'Dolby Digital',
    6: 'Dolby Digital Plus',
    18: 'Dolby Digital Plus with Atmos',
    7: 'DTS',
    8: 'DTS-HD',
    14: 'TrueHD',
    17: 'AC-4',
    30: 'DTS:X',
  };

  static String _layout(int? channels) => switch (channels) {
    null || 0 => 'PCM',
    1 => 'mono',
    2 => 'stereo',
    6 => '5.1',
    8 => '7.1',
    final n => '$n channels',
  };

  (String, String?) _sound() {
    final exo = handedOver && _mpvKnows ? const <String, Object?>{} : _m('exo'), mpv = _mpvFacts;
    if (onTv) {
      if (mpv.isEmpty) return ('', null);
      final immersive = _str(mpv['tvImmersive']);
      final atmos = immersive != null && !const {'none', 'off', 'false', '0'}.contains(immersive.toLowerCase());
      return ("As the TV's sound settings send it${atmos ? ' · immersive ($immersive)' : ''}", null);
    }
    final settings = _m('sound');
    final whyDecoded = settings['passthrough'] == false
        ? 'Passthrough is off'
        : (settings['forced'] == true ? 'levelling or Stereo is on' : "the TV's sound output does not take it");
    final atmos = exo['audioMimeType'] == 'audio/eac3-joc' || (_str(mpv['current-tracks/audio/codec-profile'])?.contains('Atmos') ?? false);
    final out = (exo['audioOutputEncoding'] as num?)?.toInt();
    if (out != null) {
      if (_pcmOut.contains(out)) {
        final to = _layout((exo['audioOutputChannels'] as num?)?.toInt());
        return ('Decoded here to $to', atmos ? 'Atmos decoded to $to · $whyDecoded' : null);
      }
      final name = out == 13 ? _audioCodec(exo, mpv) : (out == 6 && atmos ? 'Dolby Digital Plus, Atmos inside' : _encodedOut[out]);
      return (name == null || name.isEmpty ? 'Passed through to the TV or receiver' : 'Passed through as $name', null);
    }
    final format = _str(mpv['audio-params/format']);
    if (format == null) return ('', null);
    if (format.startsWith('spdif-')) {
      final codec = format.substring(6);
      final name = {'eac3': atmos ? 'Dolby Digital Plus, Atmos inside' : 'Dolby Digital Plus', 'ac3': 'Dolby Digital', 'dts-hd': 'DTS-HD'}[codec] ?? _audioNames[codec] ?? codec.toUpperCase();
      return ('Passed through as $name', null);
    }
    final to = _str(mpv['audio-out-params/hr-channels']) ?? _str(mpv['audio-params/hr-channels']) ?? 'PCM';
    return ('Decoded here to $to', atmos ? 'Atmos decoded to $to · $whyDecoded' : null);
  }

  String get result {
    final over = _m('handOver');
    final after = (over['afterMs'] as num?)?.toInt();
    final handed = over.isEmpty
        ? ''
        : 'Media3 ${_handOverWords(over['kind'] as String? ?? '')}${after == null ? '' : ' after ${_seconds(after)}'} and handed it to mpv';
    if (failed) return ['${started ? 'Stopped' : 'Did not play'}: ${_s('failure')}', handed].where((x) => x.isNotEmpty).join('. ');
    if (over.isNotEmpty) return _f['mpvFrameMs'] != null ? '$handed, which played it' : '$handed, which has not shown a picture';
    if (started) return 'Played on $_engineName';
    final closed = (_f['closedAfterMs'] as num?)?.toInt();
    return closed == null ? 'Has not shown a picture yet' : 'Closed after ${_seconds(closed)} with no picture';
  }

  String get text => [
    'Vesper Movies playback report',
    if (title.isNotEmpty) title,
    for (final s in [...stream, ...card]) ...['', s.title.toUpperCase(), for (final f in s.facts) '${f.label}: ${f.value}'],
  ].join('\n');


  static List<ReportFact> _facts(List<(String, String)> all) => [
    for (final (label, value) in all)
      if (value.trim().isNotEmpty) (label: label, value: value.trim()),
  ];

  static String? _str(Object? v) => switch (v) {
    final String s when s.trim().isNotEmpty => s.trim(),
    _ => null,
  };

  static List<String> _list(Object? v) => v is List ? [for (final x in v) '$x'] : const [];

  static double? _num(Object? v) => switch (v) {
    final num n => n.toDouble(),
    final String s => double.tryParse(s),
    _ => null,
  };

  String get _when {
    final t = when;
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }

  static String _seconds(int ms) => ms < 10000 ? '${(ms / 1000).toStringAsFixed(1)} s' : '${(ms / 1000).round()} s';

  static String _dvMode(String mode) => switch (mode.toUpperCase()) {
    'AUTO' => 'Auto',
    'DISABLED' => 'played as they are',
    'DV81' => 'converted to profile 8.1',
    'HEVC_STRIP' => 'played as HDR10',
    '' => 'not known',
    _ => mode,
  };

  static String _dvPath(String path) => switch (path) {
    'P7 -> P8.1' => 'Converted to profile 8.1',
    'P7 -> HEVC' => 'Dolby Vision taken out, played as HDR10',
    'HDR fallback' => 'Played as HDR10, by the HEVC decoder',
    'DV P8 passthrough' => 'Played as it is, by the Dolby Vision decoder',
    _ when path.startsWith('Native DV') => 'Played as it is, by the Dolby Vision decoder',
    _ => path,
  };

  static int? _dvProfile(String? codecs) {
    final m = RegExp(r'dv(?:he|h1|av|a1)\.(\d{2})').firstMatch(codecs?.toLowerCase() ?? '');
    return m == null ? null : int.tryParse(m[1]!);
  }

  static const _videoMimes = {
    'video/hevc': 'HEVC',
    'video/avc': 'H.264',
    'video/av01': 'AV1',
    'video/x-vnd.on2.vp9': 'VP9',
    'video/x-vnd.on2.vp8': 'VP8',
    'video/mpeg2': 'MPEG-2',
    'video/mp4v-es': 'MPEG-4',
    'video/wvc1': 'VC-1',
  };

  static String _mpvVideoCodec(String name) {
    final n = name.toLowerCase();
    for (final (has, label) in const [('hevc', 'HEVC'), ('h.265', 'HEVC'), ('h265', 'HEVC'), ('h264', 'H.264'), ('h.264', 'H.264'), ('av1', 'AV1'), ('vp9', 'VP9'), ('vp8', 'VP8'), ('mpeg2', 'MPEG-2'), ('mpeg-2', 'MPEG-2'), ('vc1', 'VC-1'), ('vc-1', 'VC-1'), ('mpeg4', 'MPEG-4')]) {
      if (n.contains(has)) return label;
    }
    return name.split(RegExp(r' [(/]')).first;
  }

  String _hdr(Map<String, Object?> exo, Map<String, Object?> mpv) {
    final tv = _str(mpv['tvHdr']);
    if (tv != null) {
      final t = tv.toLowerCase().replaceAll(RegExp('[^a-z0-9+]'), '');
      if (t.contains('dolby') || t == 'dv') return 'Dolby Vision';
      if (t.contains('hdr10+') || t.contains('hdr10plus')) return 'HDR10+';
      if (t.contains('hdr10') || t == 'hdr') return 'HDR10';
      if (t.contains('hlg')) return 'HLG';
      if (t.isEmpty || t == 'none' || t == 'sdr') return 'SDR';
      return tv;
    }
    if (onTv && mpv['video-params/gamma'] == null) return '';
    final profile = (exo['dvSourceProfile'] as num?)?.toInt() ?? (mpv['dvSourceProfile'] as num?)?.toInt() ?? _dvProfile(_str(exo['videoCodec']));
    if (exo['videoMimeType'] == 'video/dolby-vision' || profile != null) {
      final asHdr10 = _str(exo['dvPlaybackPath']) == 'HDR fallback' || _str(exo['dvConversionMode']) == 'HEVC_STRIP' && exo['dvConversionActive'] == true;
      return asHdr10 ? 'Dolby Vision, shown as HDR10' : 'Dolby Vision';
    }
    final transfer = (exo['colorTransfer'] as num?)?.toInt();
    final gamma = _str(mpv['video-params/gamma']);
    if (transfer == 6 || gamma == 'pq') return 'HDR10';
    if (transfer == 7 || gamma == 'hlg') return 'HLG';
    return exo.isEmpty && mpv.isEmpty ? '' : 'SDR';
  }

  String _videoCodec(Map<String, Object?> exo, Map<String, Object?> mpv) {
    final mime = _str(exo['videoMimeType']), name = _str(mpv['video-codec']);
    if (mime == null && name == null) return '';
    final profile = (exo['dvSourceProfile'] as num?)?.toInt() ?? (mpv['dvSourceProfile'] as num?)?.toInt() ?? _dvProfile(_str(exo['videoCodec']));
    final base = mime == 'video/dolby-vision' ? '' : (mime != null ? (_videoMimes[mime] ?? mime.replaceFirst('video/', '')) : _mpvVideoCodec(name!));
    final hdr = _hdr(exo, mpv);
    if (hdr.startsWith('Dolby Vision')) return [if (profile == null) 'Dolby Vision' else 'Dolby Vision, profile $profile', if (base.isNotEmpty) base].join(' · ');
    return [base, hdr].where((x) => x.isNotEmpty).join(' · ');
  }

  String _resolution(Map<String, Object?> exo, Map<String, Object?> mpv) {
    final w = _num(exo['videoWidth'] ?? mpv['video-params/w'] ?? mpv['videoWidth'])?.round() ?? 0;
    final h = _num(exo['videoHeight'] ?? mpv['video-params/h'] ?? mpv['videoHeight'])?.round() ?? 0;
    if (w <= 0 || h <= 0) return '';
    final name = w >= 3000 ? '4K' : (w >= 1800 ? '1080p' : (w >= 1200 ? '720p' : (w >= 800 ? '480p' : '')));
    return '$w × $h${name.isEmpty ? '' : ' ($name)'}';
  }

  static String _bitrate(Object? bps) {
    final b = _num(bps) ?? 0;
    if (b <= 0) return '';
    return b >= 1e6 ? '${(b / 1e6).toStringAsFixed(1)} Mbps' : '${(b / 1e3).round()} kbps';
  }

  static String _fps(Object? fps) {
    final f = _num(fps) ?? 0;
    if (f <= 1) return '';
    return '${f == f.roundToDouble() ? f.round() : f.toStringAsFixed(3)} fps';
  }

  static const _audioNames = {
    'audio/eac3': 'E-AC-3',
    'audio/eac3-joc': 'E-AC-3, Atmos',
    'audio/ac3': 'AC-3',
    'audio/ac4': 'AC-4',
    'audio/true-hd': 'TrueHD',
    'audio/vnd.dts': 'DTS',
    'audio/vnd.dts.hd': 'DTS-HD',
    'audio/vnd.dts.hd;profile=lbr': 'DTS Express',
    'audio/vnd.dts.uhd;profile=p2': 'DTS:X',
    'audio/mp4a-latm': 'AAC',
    'audio/mpeg': 'MP3',
    'audio/mpeg-l2': 'MP2',
    'audio/flac': 'FLAC',
    'audio/opus': 'Opus',
    'audio/vorbis': 'Vorbis',
    'audio/alac': 'ALAC',
    'audio/raw': 'PCM',
    'eac3': 'E-AC-3',
    'ac3': 'AC-3',
    'ac4': 'AC-4',
    'truehd': 'TrueHD',
    'dts': 'DTS',
    'aac': 'AAC',
    'mp3': 'MP3',
    'mp2': 'MP2',
    'flac': 'FLAC',
    'opus': 'Opus',
    'vorbis': 'Vorbis',
    'alac': 'ALAC',
  };

  String _audioCodec(Map<String, Object?> exo, Map<String, Object?> mpv) {
    final said = _str(exo['audioMimeType']) ?? _str(mpv['audio-codec-name']) ?? _str(_m('audio')['codec']);
    if (said == null) return '';
    final key = said.toLowerCase();
    return _audioNames[key] ?? (key.startsWith('pcm') ? 'PCM' : said.replaceFirst('audio/', '').toUpperCase());
  }

  String _channels(Map<String, Object?> exo, Map<String, Object?> mpv) {
    final n = _num(exo['audioChannels'] ?? mpv['current-tracks/audio/demux-channel-count'] ?? _m('audio')['channels'])?.round();
    return switch (n) {
      null || 0 => _str(mpv['audio-params/hr-channels']) ?? '',
      1 => 'Mono',
      2 => 'Stereo',
      6 => '5.1',
      8 => '7.1',
      _ => '$n channels',
    };
  }

  static String _sampleRate(Object? hz) {
    final r = _num(hz) ?? 0;
    if (r <= 0) return '';
    final k = r / 1000;
    return '${k == k.roundToDouble() ? k.round() : k.toStringAsFixed(1)} kHz';
  }

  static String? _mpvDecoder(Map<String, Object?> mpv) => switch (_str(mpv['hwdec-current'])) {
    null => null,
    'no' => 'Software',
    final String d => d,
  };


  static final _address = RegExp(r'''[a-zA-Z][a-zA-Z0-9+.-]*://[^\s,;)\]}"']+''');

  static String hostOf(String url) {
    final u = Uri.tryParse(url.trim());
    if (u == null || !u.hasScheme || u.scheme == 'file' || u.scheme == 'content' || u.scheme == 'magnet') return '';
    return u.host;
  }

  static String scrub(String text) => text.replaceAllMapped(_address, (m) {
    final host = hostOf(m[0]!);
    return host.isEmpty ? '(address)' : host;
  });

  static Map<String, Object?> _clean(Map<Object?, Object?> raw) => {
    for (final e in raw.entries)
      if (e.key is String)
        e.key as String: switch (e.value) {
          final String s => scrub(s),
          final num n => n,
          final bool b => b,
          final List<Object?> l => [for (final x in l) x is String ? scrub(x) : (x is num || x is bool ? x : '$x')],
          final Map<Object?, Object?> m => _clean(m),
          _ => null,
        },
  }..removeWhere((_, v) => v == null);


  static const keepCount = 5;

  static const _key = 'device.recentPlaybacks';

  static const _oldKey = 'device.lastPlayback';

  static final recent = ValueNotifier<List<PlaybackReport>>(const []);

  static final last = ValueNotifier<PlaybackReport?>(null);
  static Future<void>? _loading;

  static Future<void> load() => _loading ??= _read();

  static Future<void> _read() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      final old = raw == null ? prefs.getString(_oldKey) : null;
      final kept = [
        if (raw != null)
          for (final j in jsonDecode(raw) as List) PlaybackReport.fromJson((j as Map).cast<String, Object?>()),
        if (old != null) PlaybackReport.fromJson((jsonDecode(old) as Map).cast<String, Object?>()),
      ];
      final all = [...recent.value];
      for (final r in kept) {
        if (!all.any((x) => x.sameAs(r))) all.add(r);
      }
      _show(all);
    } catch (_) {
    }
  }

  static void _show(List<PlaybackReport> all) {
    final list = List<PlaybackReport>.unmodifiable(all.take(keepCount));
    recent.value = list;
    last.value = list.isEmpty ? null : list.first;
  }

  static Future<void> keep(PlaybackReport report) async {
    _show([report, ...recent.value.where((r) => !r.sameAs(report))]);
    await load();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode([for (final r in recent.value) r.toJson()]));
      await prefs.remove(_oldKey);
    } catch (_) {
    }
  }

  static Future<Map<String, Object?>> device() => _device ??= () async {
    if (WebOS.isTv) return _tvDevice();
    if (TizenTv.isTv) return _samsungDevice();
    try {
      final caps = await deviceChannel.invokeMethod<Map<Object?, Object?>>('getPlaybackCapabilities');
      return caps?.cast<String, Object?>() ?? const <String, Object?>{};
    } catch (_) {
      return const <String, Object?>{};
    }
  }();
  static Future<Map<String, Object?>>? _device;

  static Future<Map<String, Object?>> _tvDevice() async {
    try {
      final info = await const MethodChannel('webos_plugin').invokeMapMethod<String, Object?>('device_info/getDeviceInfo') ?? const {};
      if (info.isEmpty) return const {};
      final model = info['modelName'];
      final version = info['version'] ?? info['sdkVersion'];
      return {
        'device': ['LG', if (model is String && model.isNotEmpty) model, if (info['oled'] == true) 'OLED'].join(' '),
        if (version is String && version.isNotEmpty) 'webos': version,
        'displayHdr': [if (info['hdr10'] == true) 'HDR10', if (info['dolbyVision'] == true) 'Dolby Vision'],
        if (info['dolbyAtmos'] is bool) 'atmos': info['dolbyAtmos'],
      };
    } catch (_) {
      return const {};
    }
  }

  static Map<String, Object?> _samsungDevice() {
    final version = Platform.environment['TIZEN_API_VERSION'];
    final model = TizenTv.modelName;
    return {'device': ['Samsung TV', ?model].join(' '), if (version != null && version.isNotEmpty) 'tizen': version};
  }

  @visibleForTesting
  static void debugReset() {
    _device = null;
    _loading = null;
    recent.value = const [];
    last.value = null;
  }
}
