import 'package:json_annotation/json_annotation.dart';

import 'library_query.dart';

part 'media_filter.g.dart';

enum FilterEditorKind {
  toggle,

  valueList,

  number,

  date,

  text,
}

enum MediaFilterUnit {
  none(1, null),

  duration(60000, 'min'),

  fileSize(1000000000, 'GB');

  const MediaFilterUnit(this.scale, this.suffix);

  final int scale;

  final String? suffix;

  static MediaFilterUnit fromPlexSubType(Object? subType) => switch (subType) {
    'duration' => duration,
    'fileSize' => fileSize,
    _ => none,
  };
}

abstract final class MediaFilterType {
  static const boolean = 'boolean';
  static const integer = 'integer';
  static const date = 'date';
  static const string = 'string';
  static const tag = 'tag';
}

abstract final class MediaFilterField {
  static const unwatched = 'unwatched';
  static const favorite = 'favorite';
  static const genre = 'genre';
  static const year = 'year';
  static const contentRating = 'contentRating';
  static const tag = 'tag';

  static const file = 'file';
}

@JsonSerializable()
class MediaFilter {
  @JsonKey(defaultValue: '')
  final String filter;

  @JsonKey(defaultValue: 'string')
  final String filterType;

  @JsonKey(defaultValue: '')
  final String key;

  @JsonKey(defaultValue: '')
  final String title;

  @JsonKey(defaultValue: 'filter')
  final String type;

  @JsonKey(includeFromJson: false, includeToJson: false)
  final MediaFilterUnit unit;

  @JsonKey(includeFromJson: false, includeToJson: false)
  final List<LibraryFilterOperator> operators;

  MediaFilter({
    required this.filter,
    required this.filterType,
    required this.key,
    required this.title,
    required this.type,
    List<LibraryFilterOperator>? operators,
    this.unit = MediaFilterUnit.none,
  }) : operators = operators ?? defaultOperatorsFor(filterType);

  factory MediaFilter.fromJson(Map<String, dynamic> json) => _$MediaFilterFromJson(json);

  Map<String, dynamic> toJson() => _$MediaFilterToJson(this);

  bool get hasValueList => key.isNotEmpty;

  bool get isBoolean => filterType == MediaFilterType.boolean;

  bool get supportsExclusion => operators.any((op) => op.isNegated);

  FilterEditorKind get editorKind {
    if (isBoolean) return FilterEditorKind.toggle;
    if (hasValueList) return FilterEditorKind.valueList;
    return switch (filterType) {
      MediaFilterType.integer => FilterEditorKind.number,
      MediaFilterType.date => FilterEditorKind.date,
      _ => FilterEditorKind.text,
    };
  }

  static List<LibraryFilterOperator> defaultOperatorsFor(String filterType) {
    return switch (filterType) {
      MediaFilterType.boolean => const [LibraryFilterOperator.is_, LibraryFilterOperator.isNot],
      MediaFilterType.integer => const [
        LibraryFilterOperator.is_,
        LibraryFilterOperator.isNot,
        LibraryFilterOperator.atLeast,
        LibraryFilterOperator.atMost,
      ],
      MediaFilterType.date => const [LibraryFilterOperator.atLeast, LibraryFilterOperator.atMost],
      _ => const [LibraryFilterOperator.is_, LibraryFilterOperator.isNot],
    };
  }
}

@JsonSerializable(includeIfNull: false)
class MediaFilterValue {
  @JsonKey(defaultValue: '')
  final String key;
  @JsonKey(defaultValue: '')
  final String title;
  final String? type;

  MediaFilterValue({required this.key, required this.title, this.type});

  factory MediaFilterValue.fromJson(Map<String, dynamic> json) => _$MediaFilterValueFromJson(json);

  Map<String, dynamic> toJson() => _$MediaFilterValueToJson(this);
}

String libraryFilterValueId(String key, String filterName) {
  if (key.contains('?')) {
    final queryString = key.substring(key.indexOf('?') + 1);
    return Uri.splitQueryString(queryString)[filterName] ?? key;
  }
  final raw = key.startsWith('/') ? key.split('/').last : key;
  return _decodeValueId(raw);
}

String _decodeValueId(String raw) {
  if (!raw.contains('%')) return raw;
  try {
    return Uri.decodeComponent(raw);
  } on ArgumentError {
    return raw;
  }
}
