import '../support/strings.dart';

import '../utils/formatters.dart';
import 'media_stream.dart' show MediaStreamKind;

export 'media_stream.dart' show MediaStreamKind;

class MediaFileInfo {
  final List<MediaFileVersion> versions;

  const MediaFileInfo({this.versions = const []});
}

class MediaFileVersion {
  final String? id;

  final String? title;

  final String? container;

  final int? bitrateKbps;

  final int? durationMs;
  final int? width;
  final int? height;
  final double? aspectRatio;

  final String? videoResolutionLabel;

  final String? videoCodec;
  final String? videoProfile;

  final String? videoFrameRateLabel;

  final String? audioCodec;
  final String? audioProfile;
  final int? audioChannels;

  final bool? optimizedForStreaming;
  final bool? has64bitOffsets;

  final String? protocol;

  final String? videoType;

  final bool? isRemote;
  final bool? isInfiniteStream;
  final bool? supportsDirectPlay;
  final bool? supportsDirectStream;
  final bool? supportsTranscoding;

  final String? eTag;

  final int? defaultAudioStreamIndex;
  final int? defaultSubtitleStreamIndex;

  final String? sourceType;

  final bool? isOptimizedVersion;

  final String? optimizationTarget;

  final DateTime? deletedAt;

  final String? transportStreamTimestamp;

  final int? displayOffsetPercent;

  final List<MediaFilePart> parts;

  final List<MediaFileAttachment> attachments;

  const MediaFileVersion({
    this.id,
    this.title,
    this.container,
    this.bitrateKbps,
    this.durationMs,
    this.width,
    this.height,
    this.aspectRatio,
    this.videoResolutionLabel,
    this.videoCodec,
    this.videoProfile,
    this.videoFrameRateLabel,
    this.audioCodec,
    this.audioProfile,
    this.audioChannels,
    this.optimizedForStreaming,
    this.has64bitOffsets,
    this.protocol,
    this.videoType,
    this.isRemote,
    this.isInfiniteStream,
    this.supportsDirectPlay,
    this.supportsDirectStream,
    this.supportsTranscoding,
    this.eTag,
    this.defaultAudioStreamIndex,
    this.defaultSubtitleStreamIndex,
    this.sourceType,
    this.isOptimizedVersion,
    this.optimizationTarget,
    this.deletedAt,
    this.transportStreamTimestamp,
    this.displayOffsetPercent,
    this.parts = const [],
    this.attachments = const [],
  });

  String? get bitrateFormatted => bitrateKbps == null ? null : ByteFormatter.formatBitrate(bitrateKbps!);

  String? get durationFormatted => formatMediaDuration(durationMs);

  String? get resolutionFormatted {
    if (width != null && height != null) return '${width}x$height';
    return videoResolutionLabel;
  }

  String? get aspectRatioFormatted => aspectRatio?.toStringAsFixed(2);

  int get totalFileSize => parts.fold(0, (sum, part) => sum + (part.fileSize ?? 0));

  String? get totalFileSizeFormatted {
    final total = totalFileSize;
    return total == 0 ? null : ByteFormatter.formatBytes(total, decimals: 2);
  }
}

class MediaFilePart {
  final String? id;
  final String? filePath;
  final int? fileSize;
  final String? container;
  final int? durationMs;
  final bool? optimizedForStreaming;
  final bool? has64bitOffsets;

  final bool? hasThumbnail;

  final String? indexes;

  final int? packetLength;

  final int? previewFailureCode;
  final int? previewRetryCount;

  final bool? exists;
  final bool? accessible;

  final String? streamKey;

  final List<MediaStreamDetails> streams;

  const MediaFilePart({
    this.id,
    this.filePath,
    this.fileSize,
    this.container,
    this.durationMs,
    this.optimizedForStreaming,
    this.has64bitOffsets,
    this.hasThumbnail,
    this.indexes,
    this.packetLength,

    this.previewFailureCode,
    this.previewRetryCount,
    this.exists,
    this.accessible,
    this.streamKey,
    this.streams = const [],
  });

  String? get fileSizeFormatted => fileSize == null ? null : ByteFormatter.formatBytes(fileSize!, decimals: 2);

  String? get durationFormatted => formatMediaDuration(durationMs);

  String? get fileName {
    final path = filePath;
    if (path == null || path.isEmpty) return null;
    final separator = path.contains('\\') ? '\\' : '/';
    final segments = path.split(separator).where((segment) => segment.isNotEmpty);
    return segments.isEmpty ? path : segments.last;
  }

  Iterable<MediaStreamDetails> streamsOfKind(MediaStreamKind kind) => streams.where((s) => s.kind == kind);
}

class MediaFileAttachment {
  final int? index;
  final String? fileName;
  final String? mimeType;
  final String? codec;

  const MediaFileAttachment({this.index, this.fileName, this.mimeType, this.codec});
}

enum MediaVideoRange {
  sdr,
  hdr,
  hdr10,
  hdr10Plus,
  hlg,
  dolbyVision,
  dolbyVisionHdr10,
  dolbyVisionHlg,
  unknown;

  String? get label => switch (this) {
    MediaVideoRange.sdr => 'SDR',
    MediaVideoRange.hdr => 'HDR',
    MediaVideoRange.hdr10 => 'HDR10',
    MediaVideoRange.hdr10Plus => 'HDR10+',
    MediaVideoRange.hlg => 'HLG',
    MediaVideoRange.dolbyVision => 'Dolby Vision',
    MediaVideoRange.dolbyVisionHdr10 => 'Dolby Vision (HDR10)',
    MediaVideoRange.dolbyVisionHlg => 'Dolby Vision (HLG)',
    MediaVideoRange.unknown => null,
  };
}

class MediaDolbyVisionInfo {
  final int? profile;
  final int? level;
  final String? version;
  final int? blCompatibilityId;
  final bool? blPresent;
  final bool? elPresent;
  final bool? rpuPresent;

  final String? title;

  const MediaDolbyVisionInfo({
    this.profile,
    this.level,
    this.version,
    this.blCompatibilityId,
    this.blPresent,
    this.elPresent,
    this.rpuPresent,
    this.title,
  });

  bool get isEmpty =>
      profile == null &&
      level == null &&
      version == null &&
      blCompatibilityId == null &&
      blPresent == null &&
      elPresent == null &&
      rpuPresent == null &&
      title == null;

  String? get profileFormatted {
    if (profile == null) return title;
    final compatibility = blCompatibilityId;
    final numericProfile = compatibility == null || compatibility == 0 ? '$profile' : '$profile.$compatibility';
    return t.fileInfo.dolbyVisionProfile(profile: numericProfile);
  }
}

class MediaStreamDetails {
  final MediaStreamKind kind;

  final String? id;

  final int? index;

  final int ordinal;

  final String? title;

  final String? displayTitle;

  final String? codec;

  final String? codecTag;

  final String? profile;
  final int? level;

  final String? language;

  final String? languageCode;

  final int? bitrateKbps;

  final bool? isDefault;
  final bool? isForced;
  final bool? isSelected;
  final bool? isExternal;
  final bool? isHearingImpaired;

  final bool? isDub;
  final bool? isOriginal;

  final int? width;
  final int? height;
  final int? codedWidth;
  final int? codedHeight;
  final double? frameRate;
  final String? scanType;
  final bool? isInterlaced;
  final int? bitDepth;
  final int? refFrames;
  final String? pixelFormat;
  final String? colorSpace;
  final String? colorRange;
  final String? colorPrimaries;
  final String? colorTransfer;
  final String? chromaSubsampling;
  final String? chromaLocation;

  final String? aspectRatio;

  final String? pixelAspectRatio;
  final bool? isAnamorphic;
  final MediaVideoRange videoRange;
  final bool? hasHdr10Plus;
  final MediaDolbyVisionInfo? dolbyVision;

  final bool? isAvc;
  final int? nalLengthSize;

  final bool? hasScalingMatrix;

  final String? streamIdentifier;

  final String? comment;

  final int? rotation;

  final bool? hasDescriptions;

  final bool? headerCompression;

  final String? filePath;

  final String? timeBase;

  final int? channels;
  final String? channelLayout;
  final int? sampleRate;

  final String? spatialFormat;

  final bool? isTextSubtitle;

  final bool? supportsExternalStream;

  final String? subtitleFormat;

  final String? providerTitle;

  final int? score;

  final String? externalKey;

  final bool? isTransient;

  final String? sourceKey;

  const MediaStreamDetails({
    required this.kind,
    required this.ordinal,
    this.timeBase,
    this.externalKey,
    this.isTransient,
    this.sourceKey,
    this.comment,
    this.rotation,
    this.hasDescriptions,
    this.headerCompression,
    this.filePath,
    this.id,
    this.index,
    this.title,
    this.displayTitle,
    this.codec,
    this.codecTag,
    this.profile,
    this.level,
    this.language,
    this.languageCode,
    this.bitrateKbps,
    this.isDefault,
    this.isForced,
    this.isSelected,
    this.isExternal,
    this.isHearingImpaired,
    this.isDub,
    this.isOriginal,
    this.width,
    this.height,
    this.codedWidth,
    this.codedHeight,
    this.frameRate,
    this.scanType,
    this.isInterlaced,
    this.bitDepth,
    this.refFrames,
    this.pixelFormat,
    this.colorSpace,
    this.colorRange,
    this.colorPrimaries,
    this.colorTransfer,
    this.chromaSubsampling,
    this.chromaLocation,
    this.aspectRatio,
    this.pixelAspectRatio,
    this.isAnamorphic,
    this.videoRange = MediaVideoRange.unknown,
    this.hasHdr10Plus,
    this.dolbyVision,
    this.isAvc,
    this.nalLengthSize,
    this.hasScalingMatrix,
    this.streamIdentifier,
    this.channels,
    this.channelLayout,
    this.sampleRate,
    this.spatialFormat,
    this.isTextSubtitle,
    this.supportsExternalStream,
    this.subtitleFormat,
    this.providerTitle,
    this.score,
  });

  String? get bitrateFormatted => bitrateKbps == null ? null : ByteFormatter.formatBitrate(bitrateKbps!);

  String? get resolutionFormatted => (width != null && height != null) ? '${width}x$height' : null;

  String? get codedResolutionFormatted =>
      (codedWidth != null && codedHeight != null) ? '${codedWidth}x$codedHeight' : null;

  String? get frameRateFormatted {
    final rate = frameRate;
    if (rate == null) return null;
    final rounded = rate.roundToDouble();
    final text = (rate - rounded).abs() < 0.0005 ? rounded.toStringAsFixed(0) : rate.toStringAsFixed(3);
    return '$text fps';
  }

  String? get sampleRateFormatted {
    final rate = sampleRate;
    if (rate == null) return null;
    return rate % 1000 == 0 ? '${rate ~/ 1000} kHz' : '${(rate / 1000).toStringAsFixed(1)} kHz';
  }

  String? get bitDepthFormatted => bitDepth == null ? null : '$bitDepth bit';

  String? get channelsFormatted {
    final layout = channelLayout;
    final count = channels;
    if (layout != null && layout.isNotEmpty && count != null) return '$layout ($count ch)';
    if (layout != null && layout.isNotEmpty) return layout;
    if (count != null) return '$count ch';
    return null;
  }

  bool get isSpatialAudio {
    final format = spatialFormat;
    return format != null && format.isNotEmpty && format.toLowerCase() != 'none';
  }

  String? get spatialFormatLabel {
    if (!isSpatialAudio) return null;
    return spatialFormat!.replaceAllMapped(RegExp(r'(?<=[a-z0-9])(?=[A-Z])'), (_) => ' ');
  }

  String get headline {
    for (final candidate in [displayTitle, title, language, codec]) {
      if (candidate != null && candidate.trim().isNotEmpty) return candidate.trim();
    }
    return '#$ordinal';
  }
}

String? formatMediaDuration(int? milliseconds) {
  if (milliseconds == null) return null;
  final totalSeconds = milliseconds ~/ 1000;
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  if (hours > 0) return '${hours}h ${minutes}m ${seconds}s';
  if (minutes > 0) return '${minutes}m ${seconds}s';
  return '${seconds}s';
}
