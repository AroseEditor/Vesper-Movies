library;

class MediaRatingSource {
  final String source;

  final double value;

  final int? votes;

  const MediaRatingSource({required this.source, required this.value, this.votes});

  static MediaRatingSource? fromScale(String source, num? value, {required num scale, num? votes}) {
    if (value == null || value.isNaN || value <= 0 || value > scale) return null;
    if (votes != null && votes <= 0) return null;
    return MediaRatingSource(source: source, value: value * 10 / scale, votes: votes?.toInt());
  }

  Map<String, Object?> toJson() => {'source': source, 'value': value, if (votes != null) 'votes': votes};

  static MediaRatingSource? fromJson(Map<String, Object?> json) {
    final source = json['source'] as String?;
    final value = (json['value'] as num?)?.toDouble();
    if (source == null || value == null) return null;
    return MediaRatingSource(source: source, value: value, votes: json['votes'] as int?);
  }
}
