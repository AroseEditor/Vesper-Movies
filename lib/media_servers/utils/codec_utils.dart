import '../support/strings.dart';

class CodecUtils {
  CodecUtils._();

  static String getSubtitleExtension(String? codec) {
    if (codec == null) return 'srt';

    switch (codec.toLowerCase()) {
      case 'subrip':
      case 'srt':
        return 'srt';
      case 'ass':
      case 'ssa':
        return 'ass';
      case 'webvtt':
      case 'vtt':
        return 'vtt';
      case 'mov_text':
        return 'srt';
      case 'pgs':
      case 'pgssub':
      case 'hdmv_pgs_subtitle':
        return 'sup';
      case 'dvd_subtitle':
      case 'dvdsub':
      case 'vobsub':
      case 'dvb_sub':
      case 'dvb_subtitle':
        return 'sub';
      default:
        return 'srt';
    }
  }

  static bool isTextSubtitleCodec(String? codec) {
    if (codec == null) return false;
    return switch (codec.toLowerCase()) {
      'srt' || 'subrip' || 'ass' || 'ssa' || 'webvtt' || 'vtt' || 'mov_text' => true,
      _ => false,
    };
  }

  static bool isImageSubtitleCodec(String? codec) {
    if (codec == null) return false;
    return switch (codec.toLowerCase()) {
      'pgs' ||
      'pgssub' ||
      'hdmv_pgs_subtitle' ||
      'dvd_subtitle' ||
      'dvdsub' ||
      'vobsub' ||
      'dvb_sub' ||
      'dvbsub' ||
      'dvb_subtitle' => true,
      _ => false,
    };
  }

  static bool isTranscodableSubtitleCodec(String? codec) {
    return isTextSubtitleCodec(codec) || isImageSubtitleCodec(codec);
  }

  static String formatSubtitleCodec(String codec) {
    final upper = codec.toUpperCase();
    return switch (upper) {
      'SUBRIP' => 'SRT',
      'DVD_SUBTITLE' => 'DVD',
      'WEBVTT' => 'VTT',
      'HDMV_PGS_SUBTITLE' => 'PGS',
      'MOV_TEXT' => 'MOV',
      _ => upper,
    };
  }

  static String formatVideoCodec(String codec) {
    final lower = codec.toLowerCase();
    return switch (lower) {
      'h264' || 'avc1' || 'avc' => 'H.264',
      'hevc' || 'h265' || 'hev1' => 'HEVC',
      'av1' => 'AV1',
      'vp8' => 'VP8',
      'vp9' => 'VP9',
      'mpeg2video' || 'mpeg2' => 'MPEG-2',
      'mpeg4' => 'MPEG-4',
      'vc1' => 'VC-1',
      _ => codec.toUpperCase(),
    };
  }

  static String? formatAudioChannels(int? channels) {
    if (channels == null || channels <= 0) return null;
    return switch (channels) {
      1 => t.fileInfo.channelsMono,
      2 => t.videoSettings.audioOutputStereo,
      3 => '3.0',
      4 => '4.0',
      5 => '4.1',
      6 => '5.1',
      7 => '6.1',
      8 => '7.1',
      _ => '${channels}ch',
    };
  }

  static String formatAudioCodec(String codec, {String? profile}) {
    final dtsVariant = switch (profile) {
      'DTS-ES' || 'DTS 96/24' || 'DTS-HD HRA' || 'DTS-HD MA' || 'DTS Express' => profile,
      'DTS-HD MA + DTS:X' || 'DTS-HD MA + DTS:X IMAX' => 'DTS:X',
      _ => null,
    };
    if (dtsVariant != null) return dtsVariant;
    final lower = codec.toLowerCase();
    if (lower.startsWith('audio/')) {
      return switch (lower.substring('audio/'.length)) {
        'mp4a-latm' => 'AAC',
        'mpeg' || 'mpeg-l2' => 'MP3',
        'true-hd' => 'TrueHD',
        'vnd.dts' => 'DTS',
        'vnd.dts.hd' || 'vnd.dts.hd;profile=lbr' => 'DTS-HD',
        'vnd.dts.uhd;audio=p2' => 'DTS:X',
        'ac3' => 'AC3',
        'eac3' || 'eac3-joc' => 'E-AC3',
        'ac4' => 'AC4',
        'raw' || 'wav' => 'PCM',
        'alac' => 'ALAC',
        final rest => formatAudioCodec(rest),
      };
    }
    if (lower == 'mp4a.69' || lower == 'mp4a.6b') return 'MP3';
    if (lower == 'mp4a' || lower.startsWith('mp4a.')) return 'AAC';
    if (lower == 'ac-4' || lower.startsWith('ac-4.')) return 'AC4';
    return switch (lower) {
      'aac' => 'AAC',
      'ac3' || 'ac-3' => 'AC3',
      'eac3' || 'ec3' || 'ec-3' => 'E-AC3',
      'truehd' || 'mlpa' => 'TrueHD',
      'dts' || 'dca' || 'dtsc' || 'dtse' => 'DTS',
      'dtshd' || 'dts-hd' || 'dtsh' || 'dtsl' => 'DTS-HD',
      'dtsx' => 'DTS:X',
      'flac' => 'FLAC',
      'mp3' || 'mp3float' => 'MP3',
      'opus' => 'Opus',
      'vorbis' => 'Vorbis',
      'pcm_s16le' || 'pcm_s24le' || 'pcm' => 'PCM',
      _ => codec.toUpperCase(),
    };
  }
}
