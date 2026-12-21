import 'package:json_annotation/json_annotation.dart';

import '../support/strings.dart';
import '../utils/codec_utils.dart';
import '../utils/formatters.dart';
import '../utils/json_utils.dart';
import '../utils/resolution_label.dart';
import 'media_part.dart';

part 'media_version.g.dart';

int? bitrateKbpsFromBps(int? bps) {
  if (bps == null || bps <= 0) return null;
  return (bps / 1000).round();
}

@JsonSerializable(includeIfNull: false, explicitToJson: true)
class MediaVersion {
  @JsonKey(fromJson: stringOrEmpty)
  final String id;
  @JsonKey(fromJson: flexibleInt)
  final int? width;
  @JsonKey(fromJson: flexibleInt)
  final int? height;
  final String? videoResolution;
  final String? videoCodec;
  @JsonKey(fromJson: flexibleInt)
  final int? bitrate;
  final String? container;
  @JsonKey(fromJson: _partsFromJson, toJson: _partsToJson)
  final List<MediaPart> parts;

  final String? name;

  const MediaVersion({
    required this.id,
    this.width,
    this.height,
    this.videoResolution,
    this.videoCodec,
    this.bitrate,
    this.container,
    this.parts = const [],
    this.name,
  });

  factory MediaVersion.fromJson(Map<String, dynamic> json) => _$MediaVersionFromJson(json);

  Map<String, dynamic> toJson() => _$MediaVersionToJson(this);

  bool get isPlayable => parts.isEmpty || parts.any((part) => part.isPlayable);

  int? get resolutionHeight {
    final reported = height;
    if (reported != null && reported > 0) return reported;
    final named = (videoResolution ?? '').trim().toLowerCase();
    return switch (named) {
      '' => null,
      'sd' => 480,
      'hd' => 720,
      '4k' => 2160,
      '8k' => 4320,
      _ => int.tryParse(named),
    };
  }

  String get displayLabel {
    final parts = <String>[];

    if (videoResolution != null && videoResolution!.isNotEmpty) {
      parts.add(resolutionDisplayLabel(videoResolution!));
    } else if (height != null) {
      parts.add('${height}p');
    }

    if (videoCodec != null && videoCodec!.isNotEmpty) {
      parts.add(CodecUtils.formatVideoCodec(videoCodec!));
    }

    if (container != null && container!.isNotEmpty) {
      parts.add(container!.toUpperCase());
    }

    String label = parts.isNotEmpty ? parts.join(' ') : t.common.unknown;

    if (bitrate != null && bitrate! > 0) {
      label += ' (${ByteFormatter.formatBitrate(bitrate!)})';
    }

    if (name != null && name!.isNotEmpty) {
      return parts.isEmpty && (bitrate == null || bitrate! <= 0) ? name! : '$name · $label';
    }
    return label;
  }

  String get signature {
    final res = videoResolution ?? '';
    final codec = videoCodec ?? '';
    final cont = container ?? '';
    return '$res:$codec:$cont'.toLowerCase();
  }

  String get _resolutionPart => (videoResolution ?? '').toLowerCase();
  String get _codecPart => (videoCodec ?? '').toLowerCase();

  static int? findMatchingIndex(List<MediaVersion> versions, Set<String> acceptedSignatures) {
    if (versions.isEmpty || acceptedSignatures.isEmpty) return null;

    final accepted = <({String signature, String resolution, String codec})>[];
    for (final signature in acceptedSignatures) {
      final parts = signature.split(':');
      if (parts.length != 3) continue;
      accepted.add((signature: signature, resolution: parts[0], codec: parts[1]));
    }

    for (final target in accepted) {
      for (var i = 0; i < versions.length; i++) {
        if (versions[i].signature == target.signature) return i;
      }
    }
    for (final target in accepted) {
      for (var i = 0; i < versions.length; i++) {
        if (versions[i]._resolutionPart == target.resolution && versions[i]._codecPart == target.codec) return i;
      }
    }
    for (final target in accepted) {
      for (var i = 0; i < versions.length; i++) {
        if (versions[i]._resolutionPart == target.resolution) return i;
      }
    }

    return null;
  }
}

List<MediaPart> _partsFromJson(Object? raw) {
  return raw is List
      ? [
          for (final part in raw)
            if (part is Map<String, dynamic>) MediaPart.fromJson(part),
        ]
      : const [];
}

List<Map<String, dynamic>> _partsToJson(List<MediaPart> parts) => [for (final part in parts) part.toJson()];
