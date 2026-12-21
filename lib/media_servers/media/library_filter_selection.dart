import 'dart:convert';

import '../../core/logs/app_logger.dart';
import 'library_query.dart';

extension LibraryFilterSelection on List<LibraryFilter> {
  List<LibraryFilter> clausesFor(String field) => where((clause) => clause.field == field).toList();

  LibraryFilter? clauseFor(String field) {
    for (final clause in this) {
      if (clause.field == field) return clause;
    }
    return null;
  }

  List<LibraryFilter> withField(String field, List<LibraryFilter> clauses) {
    final result = <LibraryFilter>[];
    var inserted = false;
    for (final existing in this) {
      if (existing.field != field) {
        result.add(existing);
        continue;
      }
      if (!inserted) {
        result.addAll(clauses);
        inserted = true;
      }
    }
    if (!inserted) result.addAll(clauses);
    return result;
  }
}

String encodeLibraryFilterSelection(List<LibraryFilter> filters) =>
    json.encode(filters.map((clause) => clause.toStorageJson()).toList());

List<LibraryFilter> decodeLibraryFilterSelection(String jsonString) {
  if (jsonString.isEmpty) return const [];
  Object? decoded;
  try {
    decoded = json.decode(jsonString);
  } catch (e) {
    appLogger.w('Discarding unreadable library filter selection: $e');
    return const [];
  }
  if (decoded is List) {
    return decoded.map(LibraryFilter.fromStorageJson).whereType<LibraryFilter>().toList();
  }
  if (decoded is Map) {
    final migrated = <LibraryFilter>[];
    for (final entry in decoded.entries) {
      final field = entry.key;
      final value = entry.value;
      if (field is! String || field.isEmpty || value == null) continue;
      final values = value.toString().split(',').where((v) => v.isNotEmpty).toList();
      if (values.isEmpty) continue;
      migrated.add(LibraryFilter(field: field, values: values));
    }
    return migrated;
  }
  return const [];
}
