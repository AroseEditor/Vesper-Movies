import '../media/media_file_info.dart';
import '../media/media_source_info.dart';
import '../media/media_version.dart' show bitrateKbpsFromBps;
import '../utils/json_utils.dart';
import 'plex_constants.dart';

enum FileInfoStreamType { video, audio, subtitle }

typedef JellyfinStreamFields = ({
  String? type,
  int index,
  String? codec,
  String? language,
  String? languageCode,
  String? title,
  String? displayTitle,
  bool isDefault,
  bool isForced,
  bool isExternalFile,
  bool usesExternalDelivery,
  bool isExternal,
  String? deliveryUrl,
  int? channels,
  double? frameRate,
});

JellyfinStreamFields parseJellyfinStreamFields(Map<String, dynamic> s, {int fallbackIndex = 0}) {
  final deliveryMethod = (s['DeliveryMethod'] as String?)?.toLowerCase();
  final isExternalFile = s['IsExternal'] == true;
  final usesExternalDelivery = deliveryMethod == 'external';
  return (
    type: (s['Type'] as String?)?.toLowerCase(),
    index: flexibleInt(s['Index']) ?? fallbackIndex,
    codec: s['Codec'] as String?,
    language: s['DisplayLanguage'] as String? ?? s['Language'] as String?,
    languageCode: s['Language'] as String?,
    title: s['Title'] as String?,
    displayTitle: s['DisplayTitle'] as String?,
    isDefault: flexibleBool(s['IsDefault']),
    isForced: flexibleBool(s['IsForced']),
    isExternalFile: isExternalFile,
    usesExternalDelivery: usesExternalDelivery,
    isExternal: isExternalFile || usesExternalDelivery,
    deliveryUrl: s['DeliveryUrl'] as String?,
    channels: flexibleInt(s['Channels']),
    frameRate: flexibleDouble(s['RealFrameRate']) ?? flexibleDouble(s['AverageFrameRate']),
  );
}

class FileInfoStreams {
  final Map<String, dynamic>? videoStream;
  final List<MediaAudioTrack> audioTracks;
  final List<MediaSubtitleTrack> subtitleTracks;

  const FileInfoStreams({required this.videoStream, required this.audioTracks, required this.subtitleTracks});

  static const empty = FileInfoStreams(videoStream: null, audioTracks: [], subtitleTracks: []);
}

abstract class FileInfoStreamReader {
  FileInfoStreamType? typeOf(Map<String, dynamic> stream);

  MediaAudioTrack toAudioTrack(Map<String, dynamic> stream, int autoIndex);

  MediaSubtitleTrack toSubtitleTrack(Map<String, dynamic> stream, int autoIndex);
}

typedef MalformedStreamHandler = void Function(Object error, StackTrace stackTrace, Map<String, dynamic> stream);

FileInfoStreams walkStreams(
  List<dynamic>? streams,
  FileInfoStreamReader reader, {
  MalformedStreamHandler? onMalformed,
}) {
  if (streams == null || streams.isEmpty) return FileInfoStreams.empty;
  final audioTracks = <MediaAudioTrack>[];
  final subtitleTracks = <MediaSubtitleTrack>[];
  Map<String, dynamic>? videoStream;
  var audioIndex = 0;
  var subtitleIndex = 0;
  for (final raw in streams) {
    if (raw is! Map<String, dynamic>) continue;
    try {
      final type = reader.typeOf(raw);
      if (type == null) continue;
      switch (type) {
        case FileInfoStreamType.video:
          videoStream ??= raw;
        case FileInfoStreamType.audio:
          audioIndex++;
          audioTracks.add(reader.toAudioTrack(raw, audioIndex));
        case FileInfoStreamType.subtitle:
          subtitleIndex++;
          subtitleTracks.add(reader.toSubtitleTrack(raw, subtitleIndex));
      }
    } catch (error, stackTrace) {
      if (onMalformed == null) rethrow;
      onMalformed(error, stackTrace, raw);
    }
  }
  return FileInfoStreams(videoStream: videoStream, audioTracks: audioTracks, subtitleTracks: subtitleTracks);
}

class PlexFileInfoStreamReader implements FileInfoStreamReader {
  const PlexFileInfoStreamReader();

  @override
  FileInfoStreamType? typeOf(Map<String, dynamic> stream) {
    final t = flexibleInt(stream['streamType']);
    return switch (t) {
      PlexStreamType.video => FileInfoStreamType.video,
      PlexStreamType.audio => FileInfoStreamType.audio,
      PlexStreamType.subtitle => FileInfoStreamType.subtitle,
      _ => null,
    };
  }

  @override
  MediaAudioTrack toAudioTrack(Map<String, dynamic> stream, int _) {
    return MediaAudioTrack(
      id: flexibleInt(stream['id']) ?? (throw const FormatException('Plex audio stream is missing a numeric id')),
      index: flexibleInt(stream['index']),
      codec: stream['codec'] as String?,
      language: stream['language'] as String?,
      languageCode: stream['languageCode'] as String?,
      title: stream['title'] as String?,
      displayTitle: stream['displayTitle'] as String?,
      channels: flexibleInt(stream['channels']),
      selected: flexibleBool(stream['selected']),
      isDefault: flexibleBool(stream['default']),
    );
  }

  @override
  MediaSubtitleTrack toSubtitleTrack(Map<String, dynamic> stream, int _) {
    return MediaSubtitleTrack(
      id: flexibleInt(stream['id']) ?? (throw const FormatException('Plex subtitle stream is missing a numeric id')),
      index: flexibleInt(stream['index']),
      codec: stream['codec'] as String?,
      language: stream['language'] as String?,
      languageCode: stream['languageCode'] as String?,
      title: stream['title'] as String?,
      displayTitle: stream['displayTitle'] as String?,
      selected: flexibleBool(stream['selected']),
      forced: flexibleBool(stream['forced']),
      key: stream['key'] as String?,
    );
  }
}

class JellyfinFileInfoStreamReader implements FileInfoStreamReader {
  const JellyfinFileInfoStreamReader();

  @override
  FileInfoStreamType? typeOf(Map<String, dynamic> stream) {
    final type = (stream['Type'] as String?)?.toLowerCase();
    return switch (type) {
      'video' => FileInfoStreamType.video,
      'audio' => FileInfoStreamType.audio,
      'subtitle' => FileInfoStreamType.subtitle,
      _ => null,
    };
  }

  @override
  MediaAudioTrack toAudioTrack(Map<String, dynamic> s, int autoIndex) {
    final f = parseJellyfinStreamFields(s, fallbackIndex: autoIndex);
    return MediaAudioTrack(
      id: f.index,
      index: f.index,
      codec: f.codec,
      language: f.language,
      languageCode: f.languageCode,
      title: f.title,
      displayTitle: f.displayTitle,
      channels: f.channels,
      selected: f.isDefault,
      isDefault: f.isDefault,
      external: f.isExternal,
    );
  }

  @override
  MediaSubtitleTrack toSubtitleTrack(Map<String, dynamic> s, int autoIndex) {
    final f = parseJellyfinStreamFields(s, fallbackIndex: autoIndex);
    return MediaSubtitleTrack(
      id: f.index,
      index: f.index,
      codec: f.codec,
      language: f.language,
      languageCode: f.languageCode,
      title: f.title,
      displayTitle: f.displayTitle,
      selected: f.isDefault,
      forced: f.isForced,
      key: f.isExternal ? f.deliveryUrl : null,
      external: f.isExternalFile,
      usesExternalDelivery: f.usesExternalDelivery,
    );
  }
}


MediaStreamKind plexStreamKind(Map<String, dynamic> s) => switch (flexibleInt(s['streamType'])) {
  PlexStreamType.video => MediaStreamKind.video,
  PlexStreamType.audio => MediaStreamKind.audio,
  PlexStreamType.subtitle => MediaStreamKind.subtitle,
  PlexStreamType.lyrics => MediaStreamKind.lyric,
  _ => MediaStreamKind.unknown,
};

MediaStreamKind jellyfinStreamKind(Map<String, dynamic> s) => switch ((s['Type'] as String?)?.toLowerCase()) {
  'video' => MediaStreamKind.video,
  'audio' => MediaStreamKind.audio,
  'subtitle' => MediaStreamKind.subtitle,
  'embeddedimage' => MediaStreamKind.image,
  'lyric' => MediaStreamKind.lyric,
  'data' => MediaStreamKind.data,
  _ => MediaStreamKind.unknown,
};

MediaStreamDetails plexStreamDetails(Map<String, dynamic> s, int ordinal) {
  final kind = plexStreamKind(s);
  final dolbyVision = _plexDolbyVision(s);
  return MediaStreamDetails(
    kind: kind,
    ordinal: ordinal,
    id: s['id']?.toString(),
    index: flexibleInt(s['index']),
    title: _text(s['title']),
    displayTitle: _text(s['extendedDisplayTitle']) ?? _text(s['displayTitle']),
    codec: _text(s['codec']),
    codecTag: _text(s['codecID']),
    profile: _text(s['profile']),
    level: flexibleInt(s['level']),
    language: _text(s['language']),
    languageCode: _text(s['languageCode']) ?? _text(s['languageTag']),
    bitrateKbps: flexibleInt(s['bitrate']),
    isDefault: flexibleBoolNullable(s['default']),
    isForced: flexibleBoolNullable(s['forced']),
    isSelected: flexibleBoolNullable(s['selected']),
    isExternal: _plexIsExternal(s),
    isHearingImpaired: flexibleBoolNullable(s['hearingImpaired']),
    isDub: flexibleBoolNullable(s['dub']),
    isOriginal: flexibleBoolNullable(s['original']),
    width: flexibleInt(s['width']),
    height: flexibleInt(s['height']),
    codedWidth: flexibleInt(s['codedWidth']),
    codedHeight: flexibleInt(s['codedHeight']),
    frameRate: flexibleDouble(s['frameRate']),
    scanType: _text(s['scanType']),
    isInterlaced: _plexInterlaced(s),
    bitDepth: flexibleInt(s['bitDepth']),
    refFrames: flexibleInt(s['refFrames']),
    colorSpace: _text(s['colorSpace']),
    colorRange: _text(s['colorRange']),
    colorPrimaries: _text(s['colorPrimaries']),
    colorTransfer: _text(s['colorTrc']),
    chromaSubsampling: _text(s['chromaSubsampling']),
    chromaLocation: _text(s['chromaLocation']),
    pixelAspectRatio: _text(s['pixelAspectRatio']),
    isAnamorphic: flexibleBoolNullable(s['anamorphic']),
    videoRange: kind == MediaStreamKind.video ? _plexVideoRange(s, dolbyVision) : MediaVideoRange.unknown,
    dolbyVision: dolbyVision,
    hasScalingMatrix: flexibleBoolNullable(s['hasScalingMatrix']),
    streamIdentifier: _text(s['streamIdentifier']),
    channels: flexibleInt(s['channels']),
    channelLayout: _text(s['audioChannelLayout']),
    sampleRate: flexibleInt(s['samplingRate']),
    subtitleFormat: _text(s['format']),
    providerTitle: _text(s['providerTitle']),
    score: flexibleInt(s['score']),
    externalKey: _text(s['key']),
    isTransient: flexibleBoolNullable(s['transient']),
    sourceKey: _text(s['sourceKey']),
    comment: _text(s['comment']),
    hasDescriptions: flexibleBoolNullable(s['descriptions']),
    headerCompression: flexibleBoolNullable(s['headerCompression']),
  );
}

MediaStreamDetails jellyfinStreamDetails(Map<String, dynamic> s, int ordinal) {
  final kind = jellyfinStreamKind(s);
  final interlaced = flexibleBoolNullable(s['IsInterlaced']);
  return MediaStreamDetails(
    kind: kind,
    ordinal: ordinal,
    index: flexibleInt(s['Index']),
    title: _text(s['Title']),
    displayTitle: _text(s['DisplayTitle']),
    codec: _text(s['Codec']),
    codecTag: _text(s['CodecTag']),
    profile: _text(s['Profile']),
    level: flexibleInt(s['Level']),
    language: _text(s['DisplayLanguage']) ?? _text(s['Language']),
    languageCode: _text(s['Language']),
    bitrateKbps: bitrateKbpsFromBps(flexibleInt(s['BitRate'])),
    isDefault: flexibleBoolNullable(s['IsDefault']),
    isForced: flexibleBoolNullable(s['IsForced']),
    isExternal: flexibleBoolNullable(s['IsExternal']),
    isHearingImpaired: flexibleBoolNullable(s['IsHearingImpaired']),
    width: flexibleInt(s['Width']),
    height: flexibleInt(s['Height']),
    frameRate: flexibleDouble(s['RealFrameRate']) ?? flexibleDouble(s['AverageFrameRate']),
    scanType: interlaced == null ? null : (interlaced ? 'interlaced' : 'progressive'),
    isInterlaced: interlaced,
    bitDepth: flexibleInt(s['BitDepth']),
    refFrames: flexibleInt(s['RefFrames']),
    pixelFormat: _text(s['PixelFormat']),
    colorSpace: _text(s['ColorSpace']),
    colorRange: _text(s['ColorRange']),
    colorPrimaries: _text(s['ColorPrimaries']),
    colorTransfer: _text(s['ColorTransfer']),
    aspectRatio: _text(s['AspectRatio']),
    isAnamorphic: flexibleBoolNullable(s['IsAnamorphic']),
    videoRange: kind == MediaStreamKind.video ? _jellyfinVideoRange(s) : MediaVideoRange.unknown,
    hasHdr10Plus: flexibleBoolNullable(s['Hdr10PlusPresentFlag']),
    dolbyVision: _jellyfinDolbyVision(s),
    isAvc: flexibleBoolNullable(s['IsAVC']),
    nalLengthSize: flexibleInt(s['NalLengthSize']),
    channels: flexibleInt(s['Channels']),
    channelLayout: _text(s['ChannelLayout']),
    sampleRate: flexibleInt(s['SampleRate']),
    spatialFormat: _text(s['AudioSpatialFormat']),
    isTextSubtitle: flexibleBoolNullable(s['IsTextSubtitleStream']),
    supportsExternalStream: flexibleBoolNullable(s['SupportsExternalStream']),
    score: flexibleInt(s['Score']),
    timeBase: _text(s['TimeBase']),
    externalKey: _text(s['DeliveryUrl']),
    comment: _text(s['Comment']),
    rotation: flexibleInt(s['Rotation']),
    filePath: _text(s['Path']),
  );
}

MediaFileAttachment jellyfinAttachment(Map<String, dynamic> a) {
  return MediaFileAttachment(
    index: flexibleInt(a['Index']),
    fileName: _text(a['FileName']),
    mimeType: _text(a['MimeType']),
    codec: _text(a['Codec']) ?? _text(a['CodecTag']),
  );
}

String? _text(Object? value) {
  if (value == null) return null;
  final text = value.toString().trim();
  return text.isEmpty ? null : text;
}

bool? _plexIsExternal(Map<String, dynamic> s) {
  if (flexibleInt(s['streamType']) != PlexStreamType.subtitle) return null;
  final key = s['key'];
  return key is String && key.isNotEmpty;
}

bool? _plexInterlaced(Map<String, dynamic> s) {
  final scanType = _text(s['scanType'])?.toLowerCase();
  return scanType == null ? null : scanType != 'progressive';
}

MediaDolbyVisionInfo? _plexDolbyVision(Map<String, dynamic> s) {
  if (!flexibleBool(s['DOVIPresent'])) return null;
  return MediaDolbyVisionInfo(
    profile: flexibleInt(s['DOVIProfile']),
    level: flexibleInt(s['DOVILevel']),
    version: _text(s['DOVIVersion']),
    blCompatibilityId: flexibleInt(s['DOVIBLCompatID']),
    blPresent: flexibleBoolNullable(s['DOVIBLPresent']),
    elPresent: flexibleBoolNullable(s['DOVIELPresent']),
    rpuPresent: flexibleBoolNullable(s['DOVIRPUPresent']),
  );
}

MediaDolbyVisionInfo? _jellyfinDolbyVision(Map<String, dynamic> s) {
  final major = flexibleInt(s['DvVersionMajor']);
  final minor = flexibleInt(s['DvVersionMinor']);
  final info = MediaDolbyVisionInfo(
    profile: flexibleInt(s['DvProfile']),
    level: flexibleInt(s['DvLevel']),
    version: major == null ? null : '$major.${minor ?? 0}',
    blCompatibilityId: flexibleInt(s['DvBlSignalCompatibilityId']),
    blPresent: flexibleBoolNullable(s['BlPresentFlag']),
    elPresent: flexibleBoolNullable(s['ElPresentFlag']),
    rpuPresent: flexibleBoolNullable(s['RpuPresentFlag']),
    title: _text(s['VideoDoViTitle']),
  );
  return info.isEmpty ? null : info;
}

MediaVideoRange _plexVideoRange(Map<String, dynamic> s, MediaDolbyVisionInfo? dolbyVision) {
  if (dolbyVision != null) {
    final compatibility = dolbyVision.blCompatibilityId;
    if (compatibility == 4) return MediaVideoRange.dolbyVisionHlg;
    if (dolbyVision.profile == 7 || compatibility == 1 || compatibility == 6) {
      return MediaVideoRange.dolbyVisionHdr10;
    }
    return MediaVideoRange.dolbyVision;
  }
  return switch (_text(s['colorTrc'])?.toLowerCase()) {
    'smpte2084' => MediaVideoRange.hdr10,
    'arib-std-b67' => MediaVideoRange.hlg,
    null => MediaVideoRange.unknown,
    _ => MediaVideoRange.sdr,
  };
}

MediaVideoRange _jellyfinVideoRange(Map<String, dynamic> s) {
  final type = _text(s['VideoRangeType'])?.toLowerCase();
  if (type != null && type != 'unknown') {
    if (type.startsWith('dovi')) {
      if (type.contains('hlg')) return MediaVideoRange.dolbyVisionHlg;
      if (type.contains('hdr10')) return MediaVideoRange.dolbyVisionHdr10;
      return MediaVideoRange.dolbyVision;
    }
    return switch (type) {
      'sdr' => MediaVideoRange.sdr,
      'hdr10' => MediaVideoRange.hdr10,
      'hdr10plus' => MediaVideoRange.hdr10Plus,
      'hlg' => MediaVideoRange.hlg,
      _ => MediaVideoRange.hdr,
    };
  }
  return switch (_text(s['VideoRange'])?.toLowerCase()) {
    'sdr' => MediaVideoRange.sdr,
    'hdr' => MediaVideoRange.hdr,
    _ => MediaVideoRange.unknown,
  };
}
