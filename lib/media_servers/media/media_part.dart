import 'package:json_annotation/json_annotation.dart';

import '../utils/json_utils.dart';
import 'media_stream.dart';

part 'media_part.g.dart';

@JsonSerializable(includeIfNull: false)
class MediaPart {
  @JsonKey(fromJson: stringOrEmpty)
  final String id;

  final String? streamPath;

  final String? file;

  @JsonKey(fromJson: flexibleInt)
  final int? sizeBytes;
  final String? container;
  @JsonKey(fromJson: flexibleInt)
  final int? durationMs;
  final bool? accessible;
  final bool? exists;
  @JsonKey(includeFromJson: false, includeToJson: false)
  final List<MediaStream> streams;

  const MediaPart({
    required this.id,
    this.streamPath,
    this.file,
    this.sizeBytes,
    this.container,
    this.durationMs,
    this.accessible,
    this.exists,
    this.streams = const [],
  });

  factory MediaPart.fromJson(Map<String, dynamic> json) => _$MediaPartFromJson(json);

  Map<String, dynamic> toJson() => _$MediaPartToJson(this);

  bool get isPlayable => accessible != false && exists != false;
}
