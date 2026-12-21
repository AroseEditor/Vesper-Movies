int? flexibleInt(Object? v) => switch (v) {
  final num n => n.toInt(),
  final String s => int.tryParse(s),
  _ => null,
};

int flexibleIntOrZero(Object? v) => flexibleInt(v) ?? 0;

String stringOrEmpty(Object? v) => (v ?? '').toString();

bool flexibleBool(Object? v) => switch (v) {
  final bool b => b,
  final int n => n == 1,
  final String s => s == '1' || s.toLowerCase() == 'true',
  _ => false,
};

bool? flexibleBoolNullable(Object? v) => switch (v) {
  final bool b => b,
  final int n => n == 1,
  final String s => s == '1' || s.toLowerCase() == 'true',
  _ => null,
};

double? flexibleDouble(Object? v) => switch (v) {
  final num n => n.toDouble(),
  final String s => double.tryParse(s),
  _ => null,
};

Object? readStringField(Map json, String key) => json[key]?.toString();

List<dynamic>? flexibleList(Object? v) => switch (v) {
  null => null,
  final List l => l,
  _ => <dynamic>[v],
};

List<Map<String, dynamic>> flexibleMapList(Object? value) {
  return [
    for (final item in flexibleList(value) ?? const <dynamic>[])
      if (item is Map<String, dynamic>) item,
  ];
}

Map<String, dynamic>? firstFlexibleMap(Object? value) {
  for (final item in flexibleList(value) ?? const <dynamic>[]) {
    if (item is Map<String, dynamic>) return item;
  }
  return null;
}

List<T> parseFlexibleJsonList<T>(Object? value, T Function(Map<String, dynamic> json) parse) {
  final result = <T>[];
  for (final json in flexibleMapList(value)) {
    try {
      result.add(parse(json));
    } catch (_) {
    }
  }
  return result;
}

T? parseFlexibleJsonObject<T>(Object? value, T Function(Map<String, dynamic> json) parse) {
  final json = firstFlexibleMap(value);
  if (json == null) return null;
  try {
    return parse(json);
  } catch (_) {
    return null;
  }
}

List<String>? flexibleStringList(Object? v) {
  final list = flexibleList(v);
  if (list == null) return null;
  final result = [
    for (final e in list)
      if (e is String) e,
  ];
  return result.isEmpty ? null : result;
}

List<String>? flexibleCsvStringList(Object? v) {
  final strings = flexibleStringList(v);
  if (strings == null) return null;
  final result = [
    for (final s in strings)
      for (final part in s.split(','))
        if (part.trim().isNotEmpty) part.trim(),
  ];
  return result.isEmpty ? null : result;
}

List<String>? stringListFromRaw(Object? raw, {String? mapKey, bool stringify = false, bool nullIfEmpty = false}) {
  if (raw is! List) return null;
  final result = <String>[];
  for (final value in raw) {
    final source = mapKey != null && value is Map ? value[mapKey] : value;
    final string = stringify
        ? source?.toString()
        : source is String
        ? source
        : null;
    if (string != null) result.add(string);
  }
  if (result.isEmpty && nullIfEmpty) return null;
  return result;
}

List<T>? nullIfEmptyList<T>(List<T> values) => values.isEmpty ? null : values;

String? firstNonBlank(Iterable<String?> values) {
  for (final value in values) {
    final trimmed = value?.trim();
    if (trimmed != null && trimmed.isNotEmpty) return trimmed;
  }
  return null;
}
